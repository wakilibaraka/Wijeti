import AppKit
import Foundation
import WijetiCore

/// Watches the desktop context and applies the scene a rule or Space binding names.
///
/// The context is read on three signals — a slow timer (time windows), app activation (the
/// frontmost app), and a Space change — and evaluated by `SceneAutomationDriver`, which is what
/// keeps a rule from re-applying on every tick. Nothing here draws: applying a scene is
/// `HostApp.applyScenePreset`, the same call the Studio and the menu bar use.
@MainActor
public final class DesktopContextMonitor {
    private let host: HostApp
    private let rulesStore: SceneAutomationStore
    private let spaceStore: SpaceSceneMapStore
    private let presetStore: WholeMacScenePresetStore
    private let spaceProvider: ActiveSpaceIDProvider

    private var driver = SceneAutomationDriver()
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var isStarted = false
    private var lastSpaceID: Int?

    /// How often the time-based rules are re-checked. A minute is the resolution of a rule's
    /// window, so a faster poll would only repeat work.
    private let pollInterval: TimeInterval

    public init(host: HostApp, pollInterval: TimeInterval = 60) {
        self.host = host
        self.pollInterval = pollInterval
        let settings = host.settingsDirectoryURL
        rulesStore = SceneAutomationStore(url: settings.appendingPathComponent(SceneAutomationStore.fileName))
        spaceStore = SpaceSceneMapStore(url: settings.appendingPathComponent(SpaceSceneMap.fileName))
        presetStore = WholeMacScenePresetStore(
            url: settings.appendingPathComponent(WholeMacScenePresetStore.fileName)
        )
        spaceProvider = ActiveSpaceIDProvider()
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        lastSpaceID = spaceProvider.currentSpaceID()

        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        })
        observers.append(workspace.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.spaceChanged() }
        })

        // An edit in Settings (or another process writing the file) applies at once, not on the
        // next minute-long poll.
        observers.append(NotificationCenter.default.addObserver(
            forName: SceneAutomationStore.didChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        })

        let timer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        }
        timer.tolerance = 5
        self.timer = timer

        // One pass at launch, so a rule whose context already holds is applied without waiting.
        evaluate()
        if !rulesStore.load().rules.isEmpty {
            NSLog("automation: %d rule(s) loaded", rulesStore.load().rules.count)
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        isStarted = false
    }

    /// A Space change applies its explicit binding; an unbound Space keeps the current scene, so
    /// the global scene is not overwritten by merely switching Spaces.
    private func spaceChanged() {
        let previous = lastSpaceID
        let current = spaceProvider.currentSpaceID()
        lastSpaceID = current
        guard let current else { return }
        let map = spaceStore.load()
        guard let sceneID = map.scene(for: current) else {
            NSLog("space: %@ has no scene binding", String(current))
            return
        }
        // The same Space can post again after a display wake; do not re-apply.
        guard previous != current else { return }
        guard let preset = presetStore.allPresets().first(where: { $0.id == sceneID }) else {
            NSLog("space: scene %@ is missing", sceneID)
            return
        }
        host.applyScenePreset(preset)
        NSLog("space: %d → “%@”", current, preset.name)
    }

    /// One rule pass. A context with no rules is the common case and costs one file read.
    public func evaluate() {
        let rules = rulesStore.load()
        guard !rules.rules.isEmpty else { return }
        let context = DesktopContext(
            date: Date(),
            frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            spaceID: spaceProvider.currentSpaceID(),
            displayCount: NSScreen.screens.count,
            isCalmDesktop: host.isCalmDesktop
        )
        driver.noteContext(context, rules: rules)
        guard let decision = driver.decide(context: context, rules: rules) else { return }
        guard let preset = presetStore.allPresets().first(where: { $0.id == decision.sceneID }) else {
            NSLog("automation: rule “%@” names a missing scene %@", decision.rule.name, decision.sceneID)
            return
        }
        host.applyScenePreset(preset)
        NSLog("automation: %@ → “%@”", decision.rule.name, preset.name)
    }
}
