import Foundation

/// One observation of the desktop the automation rules judge.
///
/// Built by the macOS layer (frontmost app, active Space, display count, Calm Desktop) and
/// evaluated entirely in core, so a rule can be tested without a screen, a Space or a clock.
public struct DesktopContext: Equatable, Sendable {
    public var date: Date
    /// Bundle identifier of the frontmost app, when the system reports one.
    public var frontmostBundleID: String?
    /// The active Space, when the platform can supply a stable id.
    public var spaceID: Int?
    public var displayCount: Int
    public var isCalmDesktop: Bool

    public init(
        date: Date = Date(),
        frontmostBundleID: String? = nil,
        spaceID: Int? = nil,
        displayCount: Int = 1,
        isCalmDesktop: Bool = false
    ) {
        self.date = date
        self.frontmostBundleID = frontmostBundleID
        self.spaceID = spaceID
        self.displayCount = displayCount
        self.isCalmDesktop = isCalmDesktop
    }

    /// Minutes since midnight in the given calendar, which is what a time window compares.
    public func minuteOfDay(in calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

/// A window of the day, in minutes since midnight. A start after the end wraps over midnight
/// (`22:00–06:00`), and an equal pair means "all day" rather than an empty window.
public struct SceneAutomationHourRange: Codable, Equatable, Sendable {
    public var startMinute: Int
    public var endMinute: Int

    public init(startMinute: Int, endMinute: Int) {
        self.startMinute = min(max(startMinute, 0), 1439)
        self.endMinute = min(max(endMinute, 0), 1439)
    }

    public func contains(minute: Int) -> Bool {
        guard startMinute != endMinute else { return true }
        guard startMinute < endMinute else {
            return minute >= startMinute || minute < endMinute
        }
        return minute >= startMinute && minute < endMinute
    }
}

/// Binds a scene preset to a context. An empty rule matches every context, so a rule list can
/// end with a default look; rules are evaluated in array order and the first match wins.
public struct SceneAutomationRule: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var scenePresetID: String
    public var isEnabled: Bool
    /// `nil` means "any time of day".
    public var hourRange: SceneAutomationHourRange?
    /// Bundle identifiers of apps that satisfy the rule. Empty means "any app".
    public var apps: [String]
    /// A Space id the rule requires. `nil` means "any Space".
    public var spaceID: Int?
    /// Minimum connected displays. `nil` means "any display count".
    public var minimumDisplays: Int?

    public init(
        id: String = UUID().uuidString,
        name: String,
        scenePresetID: String,
        isEnabled: Bool = true,
        hourRange: SceneAutomationHourRange? = nil,
        apps: [String] = [],
        spaceID: Int? = nil,
        minimumDisplays: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.scenePresetID = scenePresetID
        self.isEnabled = isEnabled
        self.hourRange = hourRange
        self.apps = apps
        self.spaceID = spaceID
        self.minimumDisplays = minimumDisplays
    }

    /// Hand-written files leave fields out: `apps` and `isEnabled` are not required by the plan's
    /// example, and a strict decode would silently turn the whole file into "no rules".
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        scenePresetID = try container.decode(String.self, forKey: .scenePresetID)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? scenePresetID
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        hourRange = try container.decodeIfPresent(SceneAutomationHourRange.self, forKey: .hourRange)
        apps = try container.decodeIfPresent([String].self, forKey: .apps) ?? []
        spaceID = try container.decodeIfPresent(Int.self, forKey: .spaceID)
        minimumDisplays = try container.decodeIfPresent(Int.self, forKey: .minimumDisplays)
    }

    public func matches(_ context: DesktopContext, calendar: Calendar = .current) -> Bool {
        guard isEnabled else { return false }
        if let hourRange, !hourRange.contains(minute: context.minuteOfDay(in: calendar)) {
            return false
        }
        if !apps.isEmpty {
            let front = context.frontmostBundleID?.lowercased()
            guard let front, apps.contains(where: { $0.lowercased() == front }) else { return false }
        }
        if let spaceID, context.spaceID != spaceID { return false }
        if let minimumDisplays, context.displayCount < minimumDisplays { return false }
        return true
    }
}

/// The rules file: `Automations.json` next to `ScenePresets.json`.
public struct SceneAutomationRuleSet: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public var version: Int
    public var rules: [SceneAutomationRule]

    public init(version: Int = SceneAutomationRuleSet.currentVersion,
                rules: [SceneAutomationRule] = []) {
        self.version = version
        self.rules = rules
    }

    /// First enabled, matching rule. A disabled rule that would match is skipped rather than
    /// ending the search, so the next rule still gets its turn.
    public func resolve(_ context: DesktopContext, calendar: Calendar = .current) -> SceneAutomationRule? {
        rules.first { $0.matches(context, calendar: calendar) }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version)
            ?? SceneAutomationRuleSet.currentVersion
        rules = try container.decodeIfPresent([SceneAutomationRule].self, forKey: .rules) ?? []
    }
}

/// Reads and writes the rules file. A missing or unreadable file is an empty rule list, not an
/// error the launch has to handle: no rules means no automation.
public final class SceneAutomationStore {
    public static let fileName = "Automations.json"
    /// Posted after a save, so a running monitor re-evaluates immediately instead of waiting for
    /// its next poll and the Settings panel sees edits made elsewhere.
    public static let didChangeNotification = Notification.Name("com.wijeti.sceneAutomationDidChange")
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func load() -> SceneAutomationRuleSet {
        guard let data = try? Data(contentsOf: url) else { return SceneAutomationRuleSet() }
        return (try? JSONDecoder().decode(SceneAutomationRuleSet.self, from: data))
            ?? SceneAutomationRuleSet()
    }

    public func save(_ set: SceneAutomationRuleSet) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(set).write(to: url, options: .atomic)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    public func add(_ rule: SceneAutomationRule) throws {
        var set = load()
        if let index = set.rules.firstIndex(where: { $0.id == rule.id }) {
            set.rules[index] = rule
        } else {
            set.rules.append(rule)
        }
        try save(set)
    }

    public func remove(id: String) throws {
        var set = load()
        set.rules.removeAll { $0.id == id }
        try save(set)
    }
}

/// Applies the first matching rule's scene, remembering which rule last acted so the same rule
/// does not re-apply on every tick and a manual pick is not undone by a poll.
public struct SceneAutomationDriver: Equatable, Sendable {
    public private(set) var lastAppliedRuleID: String?
    public private(set) var lastAppliedSceneID: String?

    public init(lastAppliedRuleID: String? = nil, lastAppliedSceneID: String? = nil) {
        self.lastAppliedRuleID = lastAppliedRuleID
        self.lastAppliedSceneID = lastAppliedSceneID
    }

    /// The scene to apply now, or `nil` when nothing should change.
    ///
    /// - A context with no matching rule changes nothing.
    /// - A matching rule that already acted changes nothing, so a manual pick under the same
    ///   context stays put.
    /// - A different matching rule (or the first match after launch) returns its scene.
    public mutating func decide(
        context: DesktopContext,
        rules: SceneAutomationRuleSet,
        calendar: Calendar = .current
    ) -> (rule: SceneAutomationRule, sceneID: String)? {
        guard let rule = rules.resolve(context, calendar: calendar) else { return nil }
        guard rule.id != lastAppliedRuleID else { return nil }
        lastAppliedRuleID = rule.id
        lastAppliedSceneID = rule.scenePresetID
        return (rule, rule.scenePresetID)
    }

    /// A context change that no longer matches the rule that acted resets the memory, so the
    /// same rule can fire again the next time its context returns.
    public mutating func noteContext(_ context: DesktopContext, rules: SceneAutomationRuleSet,
                                     calendar: Calendar = .current) {
        guard let lastAppliedRuleID else { return }
        guard let rule = rules.rules.first(where: { $0.id == lastAppliedRuleID }) else {
            self.lastAppliedRuleID = nil
            return
        }
        if !rule.matches(context, calendar: calendar) {
            self.lastAppliedRuleID = nil
        }
    }
}
