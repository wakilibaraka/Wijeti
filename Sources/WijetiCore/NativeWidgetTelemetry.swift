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

// MARK: - Per-instance telemetry rows

/// One row of the System Telemetry card. Stored on `WidgetInstance`, so duplicates keep their
/// own row choice without a new store.
public enum TelemetryRow: String, Codable, CaseIterable, Sendable {
    case ram
    case topApps
    case cpu
    case disk
    case network
    case thermal
    case fan

    public var title: String {
        switch self {
        case .ram: return "RAM"
        case .topApps: return "Top apps"
        case .cpu: return "CPU"
        case .disk: return "Storage"
        case .network: return "Network"
        case .thermal: return "Thermal"
        case .fan: return "Fan"
        }
    }

    /// Rows that have a value on this Mac. A missing fan or an empty app list cannot be filled,
    /// so it is hidden instead of printing a permanent dash.
    public static func availableRows(
        hasRAM: Bool, hasTopApps: Bool, hasCPU: Bool, hasDisk: Bool,
        hasNetwork: Bool, hasThermal: Bool, hasFan: Bool
    ) -> Set<TelemetryRow> {
        var rows: Set<TelemetryRow> = []
        if hasRAM { rows.insert(.ram) }
        if hasTopApps { rows.insert(.topApps) }
        if hasCPU { rows.insert(.cpu) }
        if hasDisk { rows.insert(.disk) }
        if hasNetwork { rows.insert(.network) }
        if hasThermal { rows.insert(.thermal) }
        if hasFan { rows.insert(.fan) }
        return rows
    }

    /// The rows to draw, in card order. `nil` means "every row that can be filled"; a configured
    /// list can hide rows further but can never bring back an unavailable one.
    public static func visibleRows(
        configured: [TelemetryRow]?, available: Set<TelemetryRow>
    ) -> [TelemetryRow] {
        let requested = Set(configured ?? TelemetryRow.allCases)
        return TelemetryRow.allCases.filter { requested.contains($0) && available.contains($0) }
    }
}

// MARK: - Short history

/// A small ring buffer of one reading per minute for the telemetry card's sparkline and peak.
///
/// Kept in Core with no clock or screen dependency: tests feed synthetic minutes and assert the
/// wrap, peak and "high for N min" streak directly.
public struct TelemetryMinuteHistory: Equatable, Sendable {
    public struct Sample: Equatable, Sendable {
        public var minute: Int
        public var value: Double

        public init(minute: Int, value: Double) {
            self.minute = minute
            self.value = value
        }
    }

    public let capacity: Int
    private var storage: [Sample] = []
    private var start = 0
    private var storedCount = 0

    public init(capacity: Int = 60) {
        self.capacity = max(1, capacity)
        storage.reserveCapacity(self.capacity)
    }

    public var count: Int { storedCount }

    /// Oldest first.
    public var samples: [Sample] {
        (0..<storedCount).map { storage[(start + $0) % storage.count] }
    }

    public var values: [Double] { samples.map(\.value) }

    /// Records a reading. A second reading in the same minute replaces that minute's value; a
    /// non-finite value is ignored. Clock rollback does not disturb the ordered buffer.
    public mutating func record(_ value: Double?, at date: Date) {
        guard let value, value.isFinite else { return }
        let clamped = min(max(value, 0), 1)
        let minute = Int(floor(date.timeIntervalSince1970 / 60))
        if let index = lastIndex {
            if storage[index].minute == minute {
                storage[index].value = clamped
                return
            }
            if minute < storage[index].minute { return }
        }
        let sample = Sample(minute: minute, value: clamped)
        if storedCount < capacity {
            storage.append(sample)
            storedCount += 1
        } else {
            storage[start] = sample
            start = (start + 1) % capacity
        }
    }

    private var lastIndex: Int? {
        guard storedCount > 0 else { return nil }
        return (start + storedCount - 1) % storage.count
    }

    public var peak: Double? {
        samples.map(\.value).max()
    }

    /// Consecutive most-recent minutes at or above `threshold`. Missing minutes break the streak.
    public func highStreak(atOrAbove threshold: Double) -> Int {
        let items = samples
        guard let last = items.last else { return 0 }
        var expected = last.minute
        var streak = 0
        for item in items.reversed() {
            guard item.minute == expected, item.value >= threshold else { break }
            streak += 1
            expected -= 1
        }
        return streak
    }

    public func minutes(atOrAbove threshold: Double) -> Int {
        samples.filter { $0.value >= threshold }.count
    }
}

/// Caption shared by the telemetry card and its tests.
public enum TelemetryHistorySummary {
    public static func trailingHighMinutes(_ values: [Double], atOrAbove threshold: Double) -> Int {
        var minutes = 0
        for value in values.reversed() {
            guard value >= threshold else { break }
            minutes += 1
        }
        return minutes
    }

    /// `nil` until there are at least two minute samples to draw a trend from.
    public static func caption(history: [Double]) -> String? {
        let recent = Array(history.suffix(60))
        guard recent.count >= 2, let peak = recent.max() else { return nil }
        let high = trailingHighMinutes(recent, atOrAbove: TelemetryThresholds.ramWarning)
        if high >= 2 {
            return "High for \(high) min · peak \(TelemetryFormat.percent(peak))"
        }
        return "Peak \(TelemetryFormat.percent(peak)) this hour"
    }
}

// MARK: - Opt-in critical alert timing

/// The metrics the opt-in alert watches. Duration logic lives here, next to the thresholds.
public enum TelemetryAlertMetric: String, Codable, CaseIterable, Sendable {
    case ram
    case disk

    public var title: String {
        switch self {
        case .ram: return "RAM"
        case .disk: return "Storage"
        }
    }
}

/// Fires once when a metric has stayed in the critical band for `holdDuration`, then stays quiet
/// until the metric leaves critical and crosses again.
public struct TelemetryCriticalAlertTracker: Equatable, Sendable {
    public var holdDuration: TimeInterval
    private var criticalSince: [TelemetryAlertMetric: Date] = [:]
    private var fired: Set<TelemetryAlertMetric> = []

    public init(holdDuration: TimeInterval) {
        self.holdDuration = max(0, holdDuration)
    }

    @discardableResult
    public mutating func update(
        ramLevel: WidgetStressLevel, diskLevel: WidgetStressLevel, at date: Date
    ) -> [TelemetryAlertMetric] {
        update(levels: [.ram: ramLevel, .disk: diskLevel], at: date)
    }

    @discardableResult
    public mutating func update(
        levels: [TelemetryAlertMetric: WidgetStressLevel], at date: Date
    ) -> [TelemetryAlertMetric] {
        var newlyFired: [TelemetryAlertMetric] = []
        for metric in TelemetryAlertMetric.allCases {
            guard levels[metric] == .critical else {
                criticalSince[metric] = nil
                fired.remove(metric)
                continue
            }
            guard !fired.contains(metric) else { continue }
            if let since = criticalSince[metric] {
                if date.timeIntervalSince(since) >= holdDuration {
                    fired.insert(metric)
                    newlyFired.append(metric)
                }
            } else {
                criticalSince[metric] = date
            }
        }
        return newlyFired
    }
}
