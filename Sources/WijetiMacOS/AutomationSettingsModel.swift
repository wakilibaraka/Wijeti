import AppKit
import Foundation
import WijetiCore

/// Backs the Settings → Automation panel.
///
/// Edits go through `SceneAutomationStore`, which posts `didChangeNotification`; the running
/// `DesktopContextMonitor` listens for that, so a toggle applies without a relaunch, and the panel
/// reloads when another surface changes the file.
@MainActor
public final class AutomationSettingsModel: ObservableObject {
    @Published public private(set) var rules: [SceneAutomationRule] = []
    @Published public private(set) var scenes: [WholeMacScenePreset] = []
    @Published public private(set) var status = ""

    private let store: SceneAutomationStore
    private let presetStore: WholeMacScenePresetStore

    public init(settingsDirectory: URL) {
        store = SceneAutomationStore(
            url: settingsDirectory.appendingPathComponent(SceneAutomationStore.fileName)
        )
        presetStore = WholeMacScenePresetStore(
            url: settingsDirectory.appendingPathComponent(WholeMacScenePresetStore.fileName)
        )
        reload()
    }

    public func reload() {
        rules = store.load().rules
        scenes = presetStore.allPresets()
    }

    public func setEnabled(_ ruleID: String, enabled: Bool) {
        guard var rule = rules.first(where: { $0.id == ruleID }) else { return }
        rule.isEnabled = enabled
        do {
            try store.add(rule)
            reload()
            status = enabled ? "Enabled “\(rule.name)”" : "Disabled “\(rule.name)”"
            NSLog("automation panel: %@ %@", ruleID, enabled ? "enabled" : "disabled")
        } catch {
            status = "Could not save the rule: \(error.localizedDescription)"
        }
    }

    public func remove(_ ruleID: String) {
        guard let rule = rules.first(where: { $0.id == ruleID }) else { return }
        do {
            try store.remove(id: ruleID)
            reload()
            status = "Removed “\(rule.name)”"
            NSLog("automation panel: removed %@", ruleID)
        } catch {
            status = "Could not remove the rule: \(error.localizedDescription)"
        }
    }

    public func sceneName(for sceneID: String) -> String {
        scenes.first(where: { $0.id == sceneID })?.name
            ?? WijetiL10n.localized(.automationMissingScene)
    }

    /// One line describing when a rule fires, in the panel's own vocabulary.
    public func conditionSummary(for rule: SceneAutomationRule) -> String {
        var parts: [String] = []
        if let range = rule.hourRange {
            parts.append(WijetiL10n.localized(.automationConditionTime, [
                "start": Self.clock(range.startMinute),
                "end": Self.clock(range.endMinute),
            ]))
        }
        if !rule.apps.isEmpty {
            let names = rule.apps.map(Self.appName).joined(separator: ", ")
            parts.append(WijetiL10n.localized(.automationConditionApp, ["app": names]))
        }
        if let space = rule.spaceID {
            parts.append(WijetiL10n.localized(.automationConditionSpace, ["space": String(space)]))
        }
        if let displays = rule.minimumDisplays {
            parts.append(WijetiL10n.localized(.automationConditionDisplays, ["count": String(displays)]))
        }
        return parts.isEmpty ? WijetiL10n.localized(.automationAnyContext) : parts.joined(separator: " · ")
    }

    /// The links the panel offers, each one already supported by `WijetiURLRouter`.
    public var actionLinks: [(title: String, url: String)] {
        let scene = scenes.first?.id ?? "fuji-919"
        return [
            ("wijeti://scene/\(scene)", "wijeti://scene/\(scene)"),
            ("wijeti://calm/on", "wijeti://calm/on"),
            ("wijeti://playback/pause", "wijeti://playback/pause"),
            ("wijeti://playback/resume", "wijeti://playback/resume"),
            ("wijeti://playback/next", "wijeti://playback/next"),
            ("wijeti://refresh", "wijeti://refresh"),
            ("wijeti://lock/on", "wijeti://lock/on"),
        ]
    }

    public func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        status = WijetiL10n.localized(.automationCopied)
    }

    private static func clock(_ minute: Int) -> String {
        String(format: "%02d:%02d", (minute / 60) % 24, minute % 60)
    }

    private static func appName(_ bundleID: String) -> String {
        let last = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
        return last.prefix(1).uppercased() + last.dropFirst()
    }
}
