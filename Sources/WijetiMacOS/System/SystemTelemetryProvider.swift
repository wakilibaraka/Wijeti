import AppKit
import Darwin
import Foundation
import IOKit
import WijetiCore

/// Measures the numbers the System Telemetry card shows.
///
/// Everything here is a best-effort local read: no shell commands, no privileged helpers. A metric
/// the machine does not expose stays `nil` and the card prints "—", which is the difference between
/// "no fan" and "0 rpm".
@MainActor
final class SystemTelemetryProvider {
    /// The interface counters, kept per consumer so a rate is a delta rather than a lifetime total.
    private let network = NetworkRateSampler()

    /// Every local read for one tick.
    ///
    /// `includeGPU` is the idle-cost switch: the IOKit GPU query runs only when a GPU card or HUD
    /// module is actually on screen, so a desktop without one never touches the driver.
    func read(now: Date = Date(), includeGPU: Bool = false) -> SystemTelemetryReading {
        let disk = Self.diskCapacity()
        let rates = network.rates(now: now)
        return SystemTelemetryReading(
            cpuLoad: Self.cpuLoad(),
            ramUsedFraction: Self.ramUsedFraction(),
            topMemoryApps: Self.topMemoryApps(),
            diskFreeGigabytes: disk.free,
            diskTotalGigabytes: disk.total,
            networkDownBytesPerSecond: rates.down,
            networkUpBytesPerSecond: rates.up,
            thermalPressure: ThermalPressure(ProcessInfo.processInfo.thermalState),
            fanRPM: FanSpeedReader.shared.currentRPM(),
            gpuUtilization: includeGPU ? Self.gpuUtilization() : nil
        )
    }

    /// One GPU utilization read, for callers that already decided a GPU consumer is visible.
    nonisolated static func gpuUtilization() -> Double? {
        GPUSampler.readUtilization()
    }

    // MARK: - CPU / RAM

    private static func cpuLoad() -> Double? {
        var load = [Double](repeating: 0, count: 1)
        guard getloadavg(&load, 1) == 1 else { return nil }
        return min(1, load[0] / Double(ProcessInfo.processInfo.activeProcessorCount))
    }

    /// Active + wired + compressed pages over physical memory — what Activity Monitor calls
    /// "Memory Used", rather than free-page arithmetic that reads low on a healthy Mac.
    private static func ramUsedFraction() -> Double? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var pageSize: vm_size_t = 0
        guard host_page_size(host, &pageSize) == KERN_SUCCESS else { return nil }

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        )
        let status = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(host, HOST_VM_INFO64, rebound, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }

        let usedPages = Double(stats.active_count + stats.wire_count + stats.compressor_page_count)
        let used = usedPages * Double(pageSize)
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        guard total > 0 else { return nil }
        return min(max(used / total, 0), 1)
    }

    /// The three heaviest foreground apps by physical footprint.
    ///
    /// `ri_phys_footprint` is the number Activity Monitor's memory column is drawn from; it needs no
    /// entitlement for processes this user owns, and a process we cannot read is simply skipped.
    private static func topMemoryApps() -> [TopMemoryApp] {
        NSWorkspace.shared.runningApplications
            .compactMap { app -> TopMemoryApp? in
                guard app.activationPolicy != .prohibited,
                      app.processIdentifier > 0 else { return nil }
                var info = rusage_info_v4()
                // RUSAGE_INFO_V4, spelled numerically: the constant is a C macro Swift does not import.
                // `proc_pid_rusage` takes the C `rusage_info_t` handle, which is a void pointer;
                // the buffer behind it is the `rusage_info_v4` above.
                let status = withUnsafeMutablePointer(to: &info) { pointer in
                    proc_pid_rusage(
                        app.processIdentifier,
                        Int32(4),
                        UnsafeMutableRawPointer(pointer).assumingMemoryBound(to: rusage_info_t?.self)
                    )
                }
                guard status == 0, info.ri_phys_footprint > 0 else { return nil }
                return TopMemoryApp(
                    name: app.localizedName ?? app.bundleIdentifier ?? "pid \(app.processIdentifier)",
                    bytes: Double(info.ri_phys_footprint)
                )
            }
            .sorted { $0.bytes > $1.bytes }
    }

    // MARK: - Storage

    private static func diskCapacity() -> (free: Double?, total: Double?) {
        guard let attributes = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
        else { return (nil, nil) }
        func gigabytes(_ key: FileAttributeKey) -> Double? {
            guard let value = attributes[key] as? NSNumber else { return nil }
            return value.doubleValue / 1_073_741_824
        }
        return (gigabytes(.systemFreeSize), gigabytes(.systemSize))
    }

}

/// A bytes-per-second delta between two reads of the interface counters.
///
/// Split out of `SystemTelemetryProvider` so the HUD's Network module can sample throughput
/// without also reading CPU, fans and the disk — and without the provider's main-actor isolation.
/// Each consumer keeps its own sampler, because a shared counter would make two readers steal each
/// other's interval.
final class NetworkRateSampler {
    private var last: (down: UInt64, up: UInt64, at: Date)?
    /// The last rate that had a usable interval. Two consumers on one clock (a desktop card and a
    /// library preview) can read within the same second; the later one gets this instead of `nil`,
    /// which is how a card stopped saying "Measuring…" forever while a preview walked the catalog.
    private var lastRate: (down: Double, up: Double)?

    /// Cumulative bytes across the live interfaces, loopback excluded.
    static func totals() -> (down: UInt64, up: UInt64) {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return (0, 0) }
        defer { freeifaddrs(pointer) }

        var down: UInt64 = 0
        var up: UInt64 = 0
        for interface in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(interface.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            guard let address = interface.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_LINK),
                  let data = interface.pointee.ifa_data else { continue }
            let stats = data.assumingMemoryBound(to: if_data.self).pointee
            down += UInt64(stats.ifi_ibytes)
            up += UInt64(stats.ifi_obytes)
        }
        return (down, up)
    }

    /// Bytes per second since the previous read. A counter that wrapped or an interface that went
    /// away reports 0 for that interval rather than a negative or absurd rate.
    func rates(now: Date = Date()) -> (down: Double?, up: Double?) {
        evaluate(totals: Self.totals(), now: now)
    }

    /// The pure half: a counter sample plus a clock, no syscall, so the interval rules are
    /// testable on any machine.
    func evaluate(totals: (down: UInt64, up: UInt64), now: Date) -> (down: Double?, up: Double?) {
        guard let previous = last else {
            last = (totals.down, totals.up, now)
            return (nil, nil)
        }
        let interval = now.timeIntervalSince(previous.at)
        guard interval > 0.2 else {
            // Too soon to divide. Keep the older baseline *and* answer with the last good rate.
            return lastRate.map { ($0.down, $0.up) } ?? (nil, nil)
        }
        last = (totals.down, totals.up, now)
        let downDelta = totals.down >= previous.down ? totals.down - previous.down : 0
        let upDelta = totals.up >= previous.up ? totals.up - previous.up : 0
        let rate = (down: Double(downDelta) / interval, up: Double(upDelta) / interval)
        lastRate = rate
        return rate
    }
}

/// Reads GPU utilization from the graphics driver, with no root and no entitlements.
///
/// `PerformanceStatistics` is published by the accelerator driver as a plain dictionary:
/// Apple Silicon reports `Device Utilization %`, Intel drivers report `GPU Activity(%)`. A Mac
/// that exposes neither answers `nil`, and the card says so instead of drawing a fabricated 0%.
///
/// Temperature is deliberately absent. There is no documented standard-user sensor source whose
/// units and availability hold across M1–M4 and Intel Macs, so the card omits it rather than
/// printing `0 °C` or a made-up number.
enum GPUSampler {
    /// The utilization keys drivers are known to publish, most specific first.
    static let utilizationKeys = ["Device Utilization %", "GPU Activity(%)", "GPU Activity %"]

    /// Pure mapping from a `PerformanceStatistics` dictionary to a 0…1 fraction.
    static func utilization(from statistics: [String: Any]) -> Double? {
        for key in utilizationKeys {
            guard let number = statistics[key] as? NSNumber else { continue }
            let percent = number.doubleValue
            guard percent.isFinite, percent >= 0 else { continue }
            return min(percent / 100, 1)
        }
        return nil
    }

    /// One IOKit walk over the accelerator services. `IOAccelerator` covers the integrated and
    /// discrete drivers; `AGXAccelerator` is the Apple Silicon class the same property lives on.
    static func readUtilization() -> Double? {
        for className in ["IOAccelerator", "AGXAccelerator"] {
            guard let matching = IOServiceMatching(className) else { continue }
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS
            else { continue }
            defer { IOObjectRelease(iterator) }

            var service = IOIteratorNext(iterator)
            while service != 0 {
                if let property = IORegistryEntryCreateCFProperty(
                    service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0
                )?.takeRetainedValue(),
                   let statistics = property as? [String: Any],
                   let fraction = utilization(from: statistics) {
                    IOObjectRelease(service)
                    return fraction
                }
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
        }
        return nil
    }
}
