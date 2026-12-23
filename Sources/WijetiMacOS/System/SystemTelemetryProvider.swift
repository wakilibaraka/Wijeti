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
    /// CPU ticks, RAM and thermal pressure share one sampler per consumer, so two displays never
    /// steal each other's delta.
    private let systemMetrics = SystemMetricsSampler()

    /// Every local read for one tick.
    ///
    /// `includeGPU` is the idle-cost switch: the IOKit GPU query runs only when a GPU card or HUD
    /// module is actually on screen, so a desktop without one never touches the driver.
    /// `includeTelemetry` gates the expensive full read (process list, disk lookup, SMC fan, RAM,
    /// CPU, thermal); `includeNetwork` lets a Network Speed card read counters without paying for
    /// the rest.
    func read(
        now: Date = Date(),
        includeGPU: Bool = false,
        includeTelemetry: Bool = true,
        includeNetwork: Bool = true
    ) -> SystemTelemetryReading {
        let readsNetwork = includeTelemetry || includeNetwork
        let rates: (down: Double?, up: Double?) = readsNetwork ? network.rates(now: now) : (nil, nil)
        let metrics = includeTelemetry ? systemMetrics.sample() : nil
        let disk: (free: Double?, total: Double?) = includeTelemetry ? Self.diskCapacity() : (nil, nil)
        return SystemTelemetryReading(
            cpuLoad: metrics?.cpuLoad,
            ramUsedFraction: metrics?.ramUsedFraction,
            topMemoryApps: includeTelemetry ? Self.topMemoryApps() : [],
            diskFreeGigabytes: disk.free,
            diskTotalGigabytes: disk.total,
            networkDownBytesPerSecond: rates.down,
            networkUpBytesPerSecond: rates.up,
            thermalPressure: metrics?.thermalPressure ?? .unknown,
            fanRPM: includeTelemetry ? FanSpeedReader.shared.currentRPM() : nil,
            gpuUtilization: includeGPU ? Self.gpuUtilization() : nil
        )
    }

    /// One GPU utilization read, for callers that already decided a GPU consumer is visible.
    nonisolated static func gpuUtilization() -> Double? {
        GPUSampler.readUtilization()
    }

    // MARK: - CPU / RAM

    /// Active + wired + compressed pages over physical memory — what Activity Monitor calls
    /// "Memory Used", rather than free-page arithmetic that reads low on a healthy Mac.
    nonisolated static func ramUsedFraction() -> Double? {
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

    private static let bytesPerGigabyte = 1_073_741_824.0

    /// Free space as Finder counts it: `volumeAvailableCapacityForImportantUsage` includes
    /// purgeable space the system can reclaim. `.systemFreeSize` stays as the fallback.
    nonisolated static func diskCapacity(
        for url: URL = URL(fileURLWithPath: NSHomeDirectory()),
        fileManager: FileManager = .default
    ) -> (free: Double?, total: Double?) {
        let values = try? url.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey,
        ])
        let attributes = try? fileManager.attributesOfFileSystem(forPath: url.path)
        let freeSize = (attributes?[.systemFreeSize] as? NSNumber)?.int64Value
        let totalSize = (attributes?[.systemSize] as? NSNumber)?.int64Value
        return capacity(
            importantAvailable: values?.volumeAvailableCapacityForImportantUsage,
            freeSize: freeSize,
            total: values?.volumeTotalCapacity.map(Int64.init) ?? totalSize
        )
    }

    /// Pure selection rule, pinned by the disk threshold test: important-usage availability wins
    /// whenever the volume reports it, otherwise the plain free-size attribute is used.
    nonisolated static func capacity(
        importantAvailable: Int64?, freeSize: Int64?, total: Int64?
    ) -> (free: Double?, total: Double?) {
        let freeBytes = importantAvailable ?? freeSize
        return (
            freeBytes.map { Double(max(0, $0)) / bytesPerGigabyte },
            total.map { Double(max(0, $0)) / bytesPerGigabyte }
        )
    }

}

// MARK: - CPU ticks

/// Cumulative processor ticks, summed across cores. The pure evaluate split below turns two
/// samples into a utilization fraction; `host_processor_info` is the only syscall here.
struct CPUTicks: Equatable, Sendable {
    var user: UInt64
    var system: UInt64
    var idle: UInt64
    var nice: UInt64

    var total: UInt64 { user + system + idle + nice }
    var busy: UInt64 { user + system + nice }
}

/// Processor-time sampler, like `NetworkRateSampler`: each consumer keeps its own baseline.
final class CPUSampler {
    private var last: CPUTicks?

    /// A 0…1 fraction of processor time spent busy since the previous sample. `nil` on the first
    /// sample, when no time has elapsed, or when the counters wrapped.
    func utilization() -> Double? {
        guard let current = Self.ticks() else { return nil }
        return evaluate(current: current)
    }

    func evaluate(current: CPUTicks) -> Double? {
        defer { last = current }
        guard let previous = last else { return nil }
        return Self.evaluate(previous: previous, current: current)
    }

    static func evaluate(previous: CPUTicks, current: CPUTicks) -> Double? {
        guard current.total > previous.total, current.busy >= previous.busy else { return nil }
        let totalDelta = current.total - previous.total
        let busyDelta = current.busy - previous.busy
        guard totalDelta > 0 else { return nil }
        return min(max(Double(busyDelta) / Double(totalDelta), 0), 1)
    }

    static func ticks() -> CPUTicks? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let status = host_processor_info(
            mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount
        )
        guard status == KERN_SUCCESS, let info, cpuCount > 0 else { return nil }
        defer {
            let size = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }
        let states = Int(CPU_STATE_MAX)
        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0
        var nice: UInt64 = 0
        for cpu in 0..<Int(cpuCount) {
            let base = cpu * states
            guard base + states <= Int(infoCount) else { break }
            user += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            system += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            idle += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
            nice += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
        }
        return CPUTicks(user: user, system: system, idle: idle, nice: nice)
    }
}

/// One sampler for CPU, RAM and thermal pressure. The desktop card and the HUD each own one, and
/// a HUD that has none of those modules never calls it.
final class SystemMetricsSampler {
    private let cpu = CPUSampler()

    func sample() -> (cpuLoad: Double?, ramUsedFraction: Double?, thermalPressure: ThermalPressure) {
        (
            cpu.utilization(),
            SystemTelemetryProvider.ramUsedFraction(),
            ThermalPressure(ProcessInfo.processInfo.thermalState)
        )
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
