import Foundation

/// How loudly a telemetry row should read.
///
/// The card tints a value rather than hiding it: the number is the useful part, and the colour is
/// the warning. Ordered so a caller can escalate (`max`) without comparing raw values.
public enum WidgetStressLevel: String, Codable, Equatable, Sendable, Comparable {
    case normal
    case warning
    case critical

    public var severity: Int {
        switch self {
        case .normal: return 0
        case .warning: return 1
        case .critical: return 2
        }
    }

    public static func < (lhs: WidgetStressLevel, rhs: WidgetStressLevel) -> Bool {
        lhs.severity < rhs.severity
    }

    public var title: String {
        switch self {
        case .normal: return "Normal"
        case .warning: return "High"
        case .critical: return "Critical"
        }
    }
}

/// macOS's thermal pressure, mirrored into core so a card can be tested without a running Mac.
public enum ThermalPressure: String, Codable, Equatable, Sendable, CaseIterable {
    case nominal
    case fair
    case serious
    case critical
    case unknown

    public init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .unknown
        }
    }

    public var title: String {
        switch self {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        case .unknown: return "—"
        }
    }
}

/// One process's resident footprint, as the card lists it.
public struct TopMemoryApp: Equatable, Sendable, Identifiable {
    public var name: String
    /// Physical footprint in bytes.
    public var bytes: Double

    public var id: String { name }

    public init(name: String, bytes: Double) {
        self.name = name
        self.bytes = bytes
    }
}

/// Everything the host measured for one tick of the System Telemetry card.
///
/// Plain values: the readers live in `WijetiMacOS`, the numbers and the thresholds live here, so
/// the warning behaviour can be pinned by tests on a machine with no fans and no network.
public struct SystemTelemetryReading: Equatable, Sendable {
    public var cpuLoad: Double?
    public var ramUsedFraction: Double?
    public var topMemoryApps: [TopMemoryApp]
    public var diskFreeGigabytes: Double?
    public var diskTotalGigabytes: Double?
    public var networkDownBytesPerSecond: Double?
    public var networkUpBytesPerSecond: Double?
    public var thermalPressure: ThermalPressure
    public var fanRPM: Double?
    /// GPU utilization, 0…1, or `nil` when this Mac's driver exposes no such counter.
    ///
    /// Never coerced to zero: "this machine has no GPU metric" and "the GPU is idle" are
    /// different answers, and the card prints them differently.
    public var gpuUtilization: Double?

    public init(
        cpuLoad: Double? = nil,
        ramUsedFraction: Double? = nil,
        topMemoryApps: [TopMemoryApp] = [],
        diskFreeGigabytes: Double? = nil,
        diskTotalGigabytes: Double? = nil,
        networkDownBytesPerSecond: Double? = nil,
        networkUpBytesPerSecond: Double? = nil,
        thermalPressure: ThermalPressure = .unknown,
        fanRPM: Double? = nil,
        gpuUtilization: Double? = nil
    ) {
        self.cpuLoad = cpuLoad
        self.ramUsedFraction = ramUsedFraction
        self.topMemoryApps = topMemoryApps
        self.diskFreeGigabytes = diskFreeGigabytes
        self.diskTotalGigabytes = diskTotalGigabytes
        self.networkDownBytesPerSecond = networkDownBytesPerSecond
        self.networkUpBytesPerSecond = networkUpBytesPerSecond
        self.thermalPressure = thermalPressure
        self.fanRPM = fanRPM
        self.gpuUtilization = gpuUtilization
    }

    /// The fraction of the volume already used, which is what the bar draws.
    public var diskUsedFraction: Double? {
        guard let free = diskFreeGigabytes, let total = diskTotalGigabytes, total > 0 else {
            return nil
        }
        return min(max(1 - free / total, 0), 1)
    }

    /// Only the processes worth naming, largest first.
    public var heaviestApps: [TopMemoryApp] {
        topMemoryApps.sorted { $0.bytes > $1.bytes }
    }
}

/// The lines that turn a measurement into a warning.
///
/// The thresholds are named rather than inlined because they are quoted in the card's help text
/// and asserted by tests; changing one should be one edit that both surfaces follow.
public enum TelemetryThresholds {
    /// RAM in use, as a fraction of physical memory.
    public static let ramWarning = 0.85
    public static let ramCritical = 0.95
    /// Free space, as a fraction of the volume the home folder lives on.
    public static let diskFreeWarning = 0.10
    public static let diskFreeCritical = 0.05
    /// GPU utilization. A busy GPU is normal, so the card stays quiet until it is pinned:
    /// the number is the information, and there is no "critical" tone to invent for it.
    public static let gpuSaturated = 0.95

    public static func ramLevel(_ used: Double?) -> WidgetStressLevel {
        guard let used else { return .normal }
        if used >= ramCritical { return .critical }
        if used >= ramWarning { return .warning }
        return .normal
    }

    public static func diskLevel(freeFraction: Double?) -> WidgetStressLevel {
        guard let freeFraction else { return .normal }
        if freeFraction <= diskFreeCritical { return .critical }
        if freeFraction <= diskFreeWarning { return .warning }
        return .normal
    }

    public static func thermalLevel(_ pressure: ThermalPressure) -> WidgetStressLevel {
        switch pressure {
        case .serious: return .warning
        case .critical: return .critical
        case .nominal, .fair, .unknown: return .normal
        }
    }

    /// Only a pinned GPU earns a tone; anything under `gpuSaturated` reads as normal.
    public static func gpuLevel(_ utilization: Double?) -> WidgetStressLevel {
        guard let utilization, utilization.isFinite else { return .normal }
        return utilization >= gpuSaturated ? .warning : .normal
    }
}

/// Number formatting the card and its tests share, so "1.4 GB" means the same thing everywhere.
public enum TelemetryFormat {
    public static func bytes(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return "—" }
        let units = ["B", "KB", "MB", "GB", "TB"]
        var amount = value
        var unit = 0
        while amount >= 1024, unit < units.count - 1 {
            amount /= 1024
            unit += 1
        }
        // One decimal from KB up reads as a measurement; bytes are whole.
        return unit == 0
            ? "\(Int(amount.rounded())) B"
            : String(format: "%.1f %@", amount, units[unit])
    }

    public static func bytesPerSecond(_ value: Double?) -> String {
        guard value != nil else { return "—" }
        // "512 B" → "512 B/s" and "1.5 MB" → "1.5 MB/s" under one rule.
        return bytes(value) + "/s"
    }

    public static func gigabytes(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return "—" }
        return String(format: "%.0f GB", value)
    }

    public static func percent(_ fraction: Double?) -> String {
        guard let fraction, fraction.isFinite else { return "—" }
        return "\(Int((min(max(fraction, 0), 1) * 100).rounded()))%"
    }

    public static func fan(_ rpm: Double?) -> String? {
        guard let rpm, rpm.isFinite, rpm > 0 else { return nil }
        return "\(Int(rpm.rounded())) rpm"
    }

    /// `↓ 1.2 MB/s   ↑ 340 KB/s` — the order the card prints the pair.
    public static func network(down: Double?, up: Double?) -> String {
        "↓ \(bytesPerSecond(down))   ↑ \(bytesPerSecond(up))"
    }
}

/// What the card says about itself when a metric is missing.
///
/// Unavailable and zero are different: a Mac with no fan must read "—", never "0 rpm".
public enum TelemetryPlaceholder {
    public static let missing = "—"
}
