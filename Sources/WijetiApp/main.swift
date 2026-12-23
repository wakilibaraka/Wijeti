import AppKit
import CoreLocation
import Foundation
import WijetiCore
import WijetiMacOS

struct Options {
    var serverDirectory: URL?
    var presetsDirectory: URL?
    var widgetDirectory: URL?
    var settingsDirectory: URL?
    var port: Int?
    var pollInterval: TimeInterval = 1.0
    var snapshotDirectory: URL?
    /// `--snapshot-delay <seconds>`: wait before `--snapshot-dir` draws. A web-rendered layer
    /// needs its page to settle; native cards are ready in a second.
    var snapshotDelay: TimeInterval = 5
    var exitAfterSnapshot = false
    var installPresets = false
    var showPreferences = false
    var showLibrary = false
    /// `--take-over`: run the prompt's Take Over action for every offered surface (wallpaper,
    /// desktop widgets, lock screen) and keep running, so the hand-off can be applied and checked
    /// without a mouse.
    var takeOver = false
    /// `--lock-screen-preview`: draw the lock surface for a few seconds without locking the
    /// session, so its window level and private-space pin can be checked live.
    var lockScreenPreview = false
    /// `--show-dynamic-studio`: open the library on Desktop → Dynamic Creator, for UI review.
    var showDynamicStudio = false
    /// `--show-lock-studio`: open the lock screen studio, for captures and for trying the design
    /// without walking through Settings first.
    var showLockStudio = false
    /// `--dynamic-studio-samples`: with the studio flag, seed four temporary gradient frames.
    var dynamicStudioSamples = false
    /// `--dynamic-live-test`: seed samples and apply them live for a runtime check.
    var dynamicLiveTest = false
    /// `--verify-presets <dir>`: preview every bundled preset, write report + PNGs, exit.
    var verifyPresetsDirectory: URL?
    /// `--preview-preset <id>`: preselect a preset when the library opens.
    var previewPresetID: String?
    /// `--capture-ui <dir>`: render the library and settings windows to PNGs, then exit.
    var captureUIDirectory: URL?
    /// `--restore-presets`: run the library's Restore Bundled Widgets action, log what it did
    /// and exit. Lets a packaged build prove its recovery path without a mouse.
    var restorePresets = false
    /// `--apply-scene <id>`: apply one bundled theme pack at launch, so a packaged run can show
    /// what the pack actually paints without clicking its tile.
    var scenePresetID: String?
    /// `--edit-layout`: open Edit Desktop Layout once the widgets are planned, for captures and
    /// for checking the overlay without pressing ⌘E.
    var editLayout = false
    /// `--interactive-widgets`: turn the Interactive Widgets switch on for this run, so a packaged
    /// test can click a widget's own button without touching the menu bar.
    var widgetsInteractive = false
    /// `--click-widget x,y`: click that point, in the foreground widget window's top-left
    /// coordinates, once the first snapshot is written. Used to prove a widget button responds.
    var clickWidget: CGPoint?
    /// `--drop-widgets <dir>`: feed every item in that folder to the library's drop handler, the
    /// same code the window's `.onDrop` runs, so the install path can be exercised without a mouse.
    var dropWidgetsDirectory: URL?
    /// `--frame-poll-report <file>`: run the warning's frame poll once and write what each page
    /// drew, so the count can be checked against a page with several widgets.
    var framePollReport: URL?
    /// `--warn-log <file>`: append where the warning decided to sit (dock band, work area,
    /// resolved origin, gap), so the clearance is checkable without a screenshot.
    var warnLog: URL?
    /// `--drag-smoke <file>`: run one modifier-drag through the coordinator's real path and write
    /// what moved to `<file>`, so a packaged build can prove the gesture without a mouse.
    var dragSmokeReport: URL?
    /// `--music-smoke <file>`: drive the live Music module's real drag and resize handlers and
    /// write the resulting window frames and saved geometry to `<file>`.
    var musicSmokeReport: URL?
    /// `--url <wijeti://…>`: route one action through the same handler the URL scheme uses, so a
    /// packaged run can prove the dispatch without registering the dev build with LaunchServices.
    var launchURL: URL?
    /// `--url-sequence <url1,url2,…>` + `--url-interval <seconds>`: route several actions with a
    /// gap, so one packaged run can show a video scene followed by a depth scene.
    var urlSequence: [URL] = []
    var urlInterval: TimeInterval = 6
    var exitAfterURLSequence = false
    /// `--automation-toggle <ruleID>=<on|off>`: toggle one rule through the Settings model, the
    /// same code a switch in the panel runs, so a packaged run can prove the live pickup.
    var automationToggle: (ruleID: String, enabled: Bool)?
    /// `--drop-self-test`: deliver a synthetic image drop to every installed widget folder and
    /// log the accept/reject outcome, exercising the real delivery path without a browser.
    var dropSelfTest = false

    init(arguments: [String]) {
        var index = 0
        while index < arguments.count {
            let flag = arguments[index]
            let value: String? = index + 1 < arguments.count ? arguments[index + 1] : nil
            // Boolean flags consume only themselves; value flags consume the next
            // argument too. (Advancing blindly by 2 made `--flag --other-flag` drop
            // the second flag.)
            var consumedValue = false
            switch flag {
            case "--server-dir" where value != nil:
                serverDirectory = URL(fileURLWithPath: value!)
                consumedValue = true
            case "--presets-dir" where value != nil:
                // Canonical for the same reason the widget directory is: this path is the root
                // the preview server derives widget ids against, so a symlinked library would
                // preview under a different id than the library lists it under.
                presetsDirectory = URL(fileURLWithPath: value!).canonicalPathURL
                consumedValue = true
            case "--widgets" where value != nil:
                widgetDirectory = URL(fileURLWithPath: value!).canonicalPathURL
                consumedValue = true
            case "--settings" where value != nil:
                settingsDirectory = URL(fileURLWithPath: value!)
                consumedValue = true
            case "--port" where value != nil:
                port = Int(value!)
                consumedValue = true
            case "--poll-interval" where value != nil:
                pollInterval = Double(value!) ?? 1.0
                consumedValue = true
            case "--snapshot-dir" where value != nil:
                snapshotDirectory = URL(fileURLWithPath: value!)
                consumedValue = true
            case "--verify-presets" where value != nil:
                verifyPresetsDirectory = URL(fileURLWithPath: value!)
                consumedValue = true
            case "--preview-preset" where value != nil:
                previewPresetID = value!
                consumedValue = true
            case "--capture-ui" where value != nil:
                captureUIDirectory = URL(fileURLWithPath: value!)
                consumedValue = true
            case "--restore-presets":
                restorePresets = true
            case "--apply-scene" where value != nil:
                scenePresetID = value
                consumedValue = true
            case "--edit-layout":
                editLayout = true
            case "--interactive-widgets":
                widgetsInteractive = true
            case "--click-widget" where value != nil:
                let parts = (value ?? "").split(separator: ",").compactMap { Double($0) }
                if parts.count == 2, parts.allSatisfy(\.isFinite) { clickWidget = CGPoint(x: parts[0], y: parts[1]) }
                consumedValue = true
            case "--drop-widgets" where value != nil:
                dropWidgetsDirectory = URL(fileURLWithPath: value!)
                consumedValue = true
            case "--frame-poll-report" where value != nil:
                framePollReport = URL(fileURLWithPath: value!)
                consumedValue = true
            case "--warn-log" where value != nil:
                warnLog = URL(fileURLWithPath: value!)
                consumedValue = true
            case "--drag-smoke" where value != nil:
                dragSmokeReport = URL(fileURLWithPath: value!)
                consumedValue = true
            case "--music-smoke" where value != nil:
                musicSmokeReport = URL(fileURLWithPath: value!)
                consumedValue = true
            case "--url" where value != nil:
                launchURL = URL(string: value!)
                consumedValue = true
            case "--url-sequence" where value != nil:
                urlSequence = value!.split(separator: ",").compactMap { URL(string: String($0)) }
                consumedValue = true
            case "--url-interval" where value != nil:
                urlInterval = TimeInterval(value!) ?? 6
                consumedValue = true
            case "--exit-after-url-sequence":
                exitAfterURLSequence = true
            case "--automation-toggle" where value != nil:
                let parts = value!.split(separator: "=", maxSplits: 1).map(String.init)
                if parts.count == 2 {
                    automationToggle = (parts[0], parts[1].lowercased() == "on" || parts[1] == "1")
                }
                consumedValue = true
            case "--drop-self-test":
                dropSelfTest = true
            case "--snapshot-delay" where value != nil:
                snapshotDelay = TimeInterval(value ?? "") ?? 5
                consumedValue = true
            case "--exit-after-snapshot":
                exitAfterSnapshot = true
            case "--install-presets":
                installPresets = true
            case "--show-preferences":
                showPreferences = true
            case "--show-library":
                showLibrary = true
            case "--take-over":
                takeOver = true
            case "--lock-screen-preview":
                lockScreenPreview = true
            case "--show-lock-studio":
                showLockStudio = true
            case "--show-dynamic-studio":
                showDynamicStudio = true
            case "--dynamic-studio-samples":
                showDynamicStudio = true
                dynamicStudioSamples = true
            case "--dynamic-live-test":
                showDynamicStudio = true
                dynamicStudioSamples = true
                dynamicLiveTest = true
            default:
                break
            }
            index += consumedValue ? 2 : 1
        }
    }
}

/// The delegate builds every UI object, and those are all main-actor isolated, so the
/// whole delegate is main-actor isolated too. AppKit calls these on the main thread.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let options: Options
    private let host: HostApp
    private let tray: TrayMenuController
    private let library: WidgetLibraryWindow
    private var snapshotWork: DispatchWorkItem?
    private var snapshotStarted = false
    private var appliedState = false
    private var didDropWidgets = false
    private var pendingPreferences = false
    private var pendingLibrary = false
    private var studioHiddenForLayoutEdit = false
    private var onboarding: OnboardingWindowController
    private var presetVerifier: PresetVerifier?
    private var verifyStarted = false
    private var uiCaptureStarted = false
    /// Kept for the life of the app: the dispatch sources only stay installed while it lives.
    private var terminationSignals: TerminationSignalHandler?
    /// Global wallpaper shortcuts; nil until launch registers them.
    private var hotKeys: GlobalHotKeyController?
    /// App-level dispatcher for `wijeti://` actions (Shortcuts, Raycast, `open`).
    private lazy var urlActions = makeURLActions()
    /// Applies scene automation rules and per-Space bindings while the app runs.
    private var contextMonitor: DesktopContextMonitor?

    init(options: Options) {
        self.options = options

        // Packaged: the server lives in Contents/Resources/release. From `swift run`
        // there is no bundle, so fall back to the repository's server/release.
        let bundledServer = Bundle.main.resourceURL?
            .appendingPathComponent("release", isDirectory: true)
        let fallbackServer: URL
        if let bundledServer, FileManager.default.fileExists(atPath: bundledServer.path) {
            fallbackServer = bundledServer
        } else {
            fallbackServer = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()  // WijetiApp
                .deletingLastPathComponent()  // Sources
                .deletingLastPathComponent()  // package root
                .appendingPathComponent("server/release", isDirectory: true)
        }

        let platform = AppKitPlatform(
            serverResources: options.serverDirectory ?? fallbackServer,
            presetsDirectory: options.presetsDirectory
        )
        let host = HostApp(
            platform: platform,
            widgetDirectory: options.widgetDirectory ?? platform.widgetDirectory,
            settingsDirectory: options.settingsDirectory ?? platform.preferencesDirectory,
            port: options.port,
            loginShell: AppDefaults.current.bool(forKey: "loginShell"),
            pollInterval: options.pollInterval
        )
        self.host = host
        host.coordinator.onHideWidget = { [weak host] id in host?.setHidden(true, for: id) }

        tray = TrayMenuController(host: host)
        library = WidgetLibraryWindow(
            model: WidgetLibraryModel(host: host, presetsDirectory: platform.presetsDirectory)
        )
        onboarding = OnboardingWindowController(
            host: host,
            allowsCompletedOnboarding: options.captureUIDirectory != nil
        )
        ScriptingBridge.shared.host = host
        // A track change in Music, Spotify or any other player arrives as a MediaRemote event, so
        // the menu bar redraws in about a second without polling.
        host.startNowPlayingEventStream()

        super.init()

        host.coordinator.onEditingLayoutChange = { [weak self] editing in
            guard let self else { return }
            if editing {
                if self.library.window?.isVisible == true {
                    self.studioHiddenForLayoutEdit = true
                    self.library.window?.orderOut(nil)
                }
            } else if self.studioHiddenForLayoutEdit {
                self.studioHiddenForLayoutEdit = false
                self.library.show()
            }
        }
        host.coordinator.onRequestAddWidgetFromEditor = { [weak self] in
            guard let self else { return }
            self.studioHiddenForLayoutEdit = false
            self.host.coordinator.setEditingLayout(false)
            self.library.openAddWidgetSheet()
        }

        tray.onShowPreferences = { [weak self] in self?.library.focusHomeSettings() }
        tray.onOpenLibrary = { [weak self] in self?.library.show() }
        tray.onOpenWidgetsLibrary = { [weak self] in
            self?.library.show()
            self?.library.model.selectedSection = .allWidgets
        }
        tray.onAddWidgets = { [weak self] in self?.library.addWidgets() }
        tray.onQuit = { NSApp.terminate(nil) }
        // The Welcome Tour button inside Home Settings & onboarding flow.
        host.onShowOnboarding = { [weak self] in self?.onboarding.show(force: true) }
        host.onServerStopped = { [weak self] in
            self?.tray.refreshStatus()
            self?.tray.refreshStatusItem()
            if self?.library.window?.isVisible == true {
                self?.library.model.preferencesModel.reload()
            }
        }
        host.onServerStarted = { [weak self] _ in
            self?.tray.refreshStatus()
            self?.tray.refreshStatusItem()
            if self?.library.window?.isVisible == true {
                self?.library.model.preferencesModel.reload()
            }
        }
        host.onStateChange = { [weak self] (fetched: WidgetStateResponse) in
            guard let self else { return }
            self.appliedState = true
            // The tray used to claim `onStateChange` for itself, which displaced this handler
            // entirely. Keeping the menu in sync is now this handler's job.
            self.tray.refreshStatus()
            // The library's contents come from the server, whose first state can land after
            // the window was already opened. Refresh it only while it is actually on screen.
            if self.library.window?.isVisible == true {
                self.library.model.refreshInstalledFromHost()
                self.library.model.preferencesModel.reload()
            }
            // The window can only be populated once the server has scanned its widget
            // directory — the first poll can land before that, so wait for a state that
            // actually carries widgets.
            if self.pendingLibrary || self.pendingPreferences, !fetched.widgets.isEmpty {
                self.pendingPreferences = false
                if self.pendingLibrary {
                    self.pendingLibrary = false
                    self.library.show()
                    self.libraryDidShow()
                } else {
                    self.library.focusHomeSettings()
                }
            }
            if let dropDirectory = self.options.dropWidgetsDirectory, !self.didDropWidgets {
                self.didDropWidgets = true
                self.dropWidgets(from: dropDirectory)
            }
            self.scheduleSnapshotIfNeeded()
        }
    }

    /// Runs the exact import path the library window's drop handler uses.
    private func dropWidgets(from directory: URL) {
        let manager = FileManager.default
        guard let urls = try? manager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            NSLog("drop: nothing to read at %@", directory.path)
            return
        }
        guard !urls.isEmpty else {
            NSLog("drop: %@ is empty", directory.path)
            return
        }
        NSLog("drop: handing %d item(s) to the library import path", urls.count)
        library.model.importDropped(urls.sorted { $0.lastPathComponent < $1.lastPathComponent })
    }

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        installSignalHandler()

        // A force-killed or crashed earlier instance can leave its helpers reparented to
        // launchd. Reap only orphaned helpers of this bundle before starting new ones.
        let reaped = HelperProcessReaper.reap(
            serverResources: host.platform.serverResourcesDirectory,
            adapterPath: Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl")
        )
        if !reaped.isEmpty {
            NSLog("reaped %d orphaned helper process(es): %@", reaped.count,
                  reaped.map(String.init).joined(separator: ", "))
        }

        // `--restore-presets` is the headless form of the Library's Restore Bundled Widgets
        // action: it repairs whatever `--presets-dir` points at, reports the outcome and quits.
        if options.restorePresets {
            library.model.restoreBundledLibrary()
            NSLog(
                "restore-presets: %@ (library=%@, presets=%d, problem=%@)",
                library.model.status,
                library.model.libraryDirectoryDisplayPath,
                library.model.catalog.presets.count,
                library.model.catalogProblem ?? "none"
            )
            NSApp.terminate(nil)
            return
        }

        // `--install-presets` is the scriptable equivalent of the tray item's
        // "Install Bundled Widgets": copy the bundled presets and quit.
        if options.installPresets {
            host.installPresets()
            NSApp.terminate(nil)
            return
        }

        installMainMenu()
        tray.install()
        NSLog("Wijeti starting; widgets: %@", host.widgetDirectoryURL.path)
        // The library is only as good as this path: if it resolves somewhere without a
        // Catalog.json the window opens empty, which is indistinguishable from "no bundled
        // widgets" unless the resolved path and count are on the record.
        NSLog(
            "widget library: %@ (%d bundled preset(s))",
            host.platform.presetsDirectory.path,
            PresetCatalog.load(from: host.platform.presetsDirectory).presets.count
        )
        NSLog(
            "options: snapshotDir=%@ exitAfterSnapshot=%@ captureUI=%@",
            options.snapshotDirectory?.path ?? "-",
            options.exitAfterSnapshot ? "yes" : "no",
            options.captureUIDirectory?.path ?? "-"
        )
        host.start()
        if options.widgetsInteractive { host.coordinator.setWidgetsInteractive(true) }

        // The weather card says "Set your location" when Open-Meteo has no coordinates, even
        // when Location is already granted. Fill them once on launch; without this the card
        // looks like a stale permission prompt until Settings is opened.
        Task { @MainActor in
            let sources = DataSourceSettings()
            guard !sources.hasOpenMeteoLocation else { return }
            let status = CLLocationManager().authorizationStatus
            guard status == .authorized || status == .authorizedAlways else { return }
            if await sources.useCurrentLocation() {
                NSLog("weather: filled Open-Meteo coordinates from the granted location")
            }
        }

        if options.editLayout {
            // The overlay needs the widgets planned, which happens on the first state poll.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !self.host.isEditingLayout else { return }
                    self.host.toggleLayoutEditing()
                }
            }
        }
        if let log = options.warnLog {
            WarningToastDecision.log = log.path
        }
        if let report = options.framePollReport {
            // The desktop needs its widgets planned, which happens on the first state poll.
            DispatchQueue.main.asyncAfter(deadline: .now() + 14) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.host.coordinator.frameReport { text in
                        try? (text + "\n").write(to: report, atomically: true, encoding: .utf8)
                        NSLog("frame poll: %@", text.replacingOccurrences(of: "\n", with: " | "))
                    }
                }
            }
        }
        if let report = options.dragSmokeReport {
            // The desktop needs its widgets planned, which happens on the first state poll.
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let line = self.host.coordinator.smokeDrag(by: CGSize(width: -160, height: -120))
                    try? line.write(to: report, atomically: true, encoding: .utf8)
                    NSLog("drag smoke: %@", line)
                }
            }
        }
        if let report = options.musicSmokeReport {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let line = self.host.smokeMusic(by: CGSize(width: 120, height: -40))
                    try? (line + "\n").write(to: report, atomically: true, encoding: .utf8)
                    NSLog("music smoke: %@", line)
                }
            }
        }
        if options.lockScreenPreview {
            // The surface only draws while the session reports itself locked. The preview skips
            // that one test and nothing else, so what it proves — rendering at lock level, pinned
            // into the private space — is the same path a real lock uses.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                self?.host.lockScreen.previewForLiveCheck()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 18) { [weak self] in
                self?.host.lockScreen.endPreview()
                NSLog("lockscreen: preview ended")
            }
        }

        // ⌃⌥⌘Space / ← / → work even when Wijeti is not frontmost. Registration can fail when
        // another app owns a combination; that is logged rather than treated as fatal, and the
        // menu bar controls stay available.
        let hotKeys = GlobalHotKeyController()
        hotKeys.install(GlobalHotKeyController.defaultBindings(
            togglePause: { [weak self] in self?.host.toggleWallpaperPause() },
            previous: { [weak self] in self?.host.previousWallpaperVideo() },
            next: { [weak self] in self?.host.nextWallpaperVideo() },
            peekStart: { [weak self] in self?.host.coordinator.beginPeek() },
            peekEnd: { [weak self] in self?.host.coordinator.endPeek() }
        ))
        self.hotKeys = hotKeys
        if !hotKeys.conflicts.isEmpty {
            NSLog("global hotkey conflicts: %@", hotKeys.conflicts.joined(separator: ", "))
        }

        // First-launch onboarding, before anything else. It is the intro surface, so it
        // should be the first thing the user sees, and it clears itself on dismiss.
        onboarding.show()

        // Scene automation and per-Space bindings. With no Automations.json and no Space
        // bindings the monitor reads two small files once a minute and changes nothing.
        let monitor = DesktopContextMonitor(host: host)
        monitor.start()
        contextMonitor = monitor

        if let toggle = options.automationToggle {
            // Exactly the panel's action: the store posts didChangeNotification, the monitor
            // observes it and re-evaluates without waiting for its poll or a relaunch.
            let panel = AutomationSettingsModel(settingsDirectory: host.settingsDirectoryURL)
            panel.setEnabled(toggle.ruleID, enabled: toggle.enabled)
            NSLog("automation panel: %@ → %@", toggle.ruleID, toggle.enabled ? "on" : "off")
        }

        if options.dropSelfTest {
            runDropSelfTest()
        }

        if let launchURL = options.launchURL {
            let handled = urlActions.handle(launchURL)
            NSLog("url: launch action %@ (%@)", launchURL.absoluteString, handled ? "handled" : "unknown")
        }

        if !options.urlSequence.isEmpty {
            let urls = options.urlSequence
            let interval = options.urlInterval
            let exitWhenDone = options.exitAfterURLSequence
            for (index, url) in urls.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + interval * Double(index + 1)) { [weak self] in
                    guard let self else { return }
                    let handled = self.urlActions.handle(url)
                    NSLog("url: sequence %d/%d %@ (%@)",
                          index + 1, urls.count, url.absoluteString, handled ? "handled" : "unknown")
                    if exitWhenDone, index == urls.count - 1 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { NSApp.terminate(nil) }
                    }
                }
            }
        }

        if options.showLockStudio {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.host.lockScreenStudio.show()
            }
        }

        if options.showDynamicStudio {
            let seedSamples = options.dynamicStudioSamples
            let liveTest = options.dynamicLiveTest
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.library.showDynamicCreator()
                if seedSamples {
                    self?.library.loadDynamicStudioSamples()
                }
                if liveTest {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        self?.library.applyDynamicStudioLive()
                    }
                }
            }
        }
        // First launch only. The onboarding guard is the completion flag, which is only written
        // on dismiss — so at this point "onboarding is on screen" and "the flag is unset" are
        // the same question.
        if !AppDefaults.current.bool(forKey: OnboardingWindowController.didCompleteKey) {
            tray.pulseIcon()
        }

        // `--capture-ui` is a one-shot dev flag: show both windows, draw them to PNGs, exit.
        // It takes precedence over `--show-library`, which it implies.
        if options.captureUIDirectory != nil {
            runUICapture()
            return
        }

        pendingLibrary = options.showLibrary
        pendingPreferences = options.showPreferences
        if pendingPreferences || pendingLibrary {
            // Fallback for an empty widget directory: show the window anyway rather than
            // waiting forever for a state that will never list anything.
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                guard let self, self.pendingPreferences || self.pendingLibrary else { return }
                let showLibrary = self.pendingLibrary
                self.pendingPreferences = false
                self.pendingLibrary = false
                if showLibrary {
                    self.library.show()
                    self.libraryDidShow()
                } else {
                    self.library.focusHomeSettings()
                }
            }
        }
    }

    /// Right after the library window is up: honour `--preview-preset`, and kick off
    /// the `--verify-presets` walk once layout has settled.
    private func libraryDidShow() {
        if let id = options.previewPresetID {
            library.selectPreset(id: id)
        }
        guard options.verifyPresetsDirectory != nil, !verifyStarted else { return }
        verifyStarted = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.runPresetVerification()
        }
    }

    /// Walks every bundled preset through the preview pane, writes `report.txt` plus a
    /// PNG per preset and of the whole window, then exits. Dev/CI flag.
    private func runPresetVerification() {
        guard let directory = options.verifyPresetsDirectory else { return }
        let ids = library.bundledPresetIDs()
        guard !ids.isEmpty else {
            NSLog("verify: catalog is empty, nothing to check")
            NSApp.terminate(nil)
            return
        }
        let verifier = PresetVerifier(library: library, outputDirectory: directory)
        presetVerifier = verifier
        verifier.run(presetIDs: ids) { allPassed in
            NSLog("preset verification %@", allPassed ? "passed" : "had failures")
            NSApp.terminate(nil)
        }
    }

    /// Quitting must never depend on what the UI happens to be doing. Answering `terminateNow`
    /// skips the sheets and modal loops that can otherwise hold a quit open forever.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Stop the media change stream first: a quit watchdog can end the process before
        // `applicationWillTerminate` runs, and an orphaned adapter would keep listening.
        host.stopNowPlayingEventStream()
        ProcessTermination.begin()
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        snapshotWork?.cancel()
        contextMonitor?.stop()
        hotKeys?.uninstall()
        library.shutdown()
        host.stop()
        // Both servers were just asked to stop, but their SIGKILL escalation is on a timer and
        // the app exits before it. Killing the registered children here is what guarantees
        // nothing survives to hold 41416 or the preview ports 41516+.
        ChildProcessRegistry.shared.terminateAll()
        AppDefaults.discardIsolatedSuite()
    }

    // MARK: - Drop self-test

    /// Delivers one image to every installed widget folder through `WidgetDropDelivery` — the same
    /// object the page's drop channel calls — and logs which accepted and which refused.
    private func runDropSelfTest() {
        let delivery = WidgetDropDelivery(
            widgetDirectory: host.widgetDirectoryURL,
            dropsDirectory: host.settingsDirectoryURL.appendingPathComponent("WidgetDrops", isDirectory: true)
        )
        let manager = FileManager.default
        let folders = ((try? manager.contentsOfDirectory(
            at: host.widgetDirectoryURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        for folder in folders {
            let widgetID = WidgetImporter.widgetID(for: folder, root: host.widgetDirectoryURL)
            let payload = WidgetDropPayload(widgetID: widgetID, files: [
                .init(name: "drop-test.png", mime: "image/png", data: png),
            ])
            let outcome = delivery.deliver(payload)
            NSLog("drop-self-test: %@ (%@) — %@", folder.lastPathComponent, widgetID,
                  Self.describe(outcome))
        }
    }

    private static func describe(_ outcome: WidgetDropOutcome) -> String {
        switch outcome {
        case .delivered(let paths, _): return "staged " + paths.joined(separator: ", ")
        case .rejected(let reason): return "rejected: " + reason
        }
    }

    // MARK: - URL actions

    /// Entry point for `open "wijeti://…"`, Shortcuts and any other process that opens the URL.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.isFileURL {
                guard url.pathExtension.lowercased() == ThemeBundleManifest.fileExtension else {
                    NSLog("open: unsupported file %@", url.path)
                    continue
                }
                NSLog("open: theme %@", url.lastPathComponent)
                library.show()
                library.model.installThemeFile(url)
            } else {
                urlActions.handle(url)
            }
        }
    }

    private func makeURLActions() -> URLActionHandler {
        URLActionHandler(
            openLibrary: { [weak self] category in
                guard let self else { return }
                self.library.show()
                if let category, !category.isEmpty {
                    self.library.model.selectedSection = .category(category)
                } else {
                    self.library.model.selectedSection = .allWidgets
                }
            },
            addWidget: { [weak self] id in
                guard let self else { return }
                self.library.show()
                if id.isEmpty || !self.library.selectPreset(id: id) {
                    self.library.openAddWidgetSheet()
                }
            },
            openWallpaperFolder: { [weak self] path in
                guard let self else { return }
                self.library.show()
                self.library.model.selectedSection = .wallpapers
                if let path, !path.isEmpty {
                    NSLog("url: wallpaper folder %@ — the Wallpaper pane is open", path)
                }
            },
            applyScene: { [weak self] id in
                guard let self else { return }
                self.library.model.applyScenePreset(id)
            },
            setCalmDesktop: { [weak self] enabled in
                self?.host.setCalmDesktop(enabled)
            },
            playback: { [weak self] command in
                guard let self else { return }
                switch command {
                case .pause: self.host.setWallpaperPaused(true)
                case .resume: self.host.setWallpaperPaused(false)
                case .next: self.host.nextWallpaperVideo()
                case .previous: self.host.previousWallpaperVideo()
                }
            },
            refreshWidgets: { [weak self] in self?.host.refreshWidgets() },
            reloadWidgets: { [weak self] in self?.host.reloadWidgets() },
            setWidgetsLocked: { [weak self] locked in self?.host.setWidgetsLocked(locked) },
            setWidgetsInteractive: { [weak self] enabled in self?.host.setWidgetsInteractive(enabled) },
            setLayoutEditing: { [weak self] enabled in self?.host.setEditingLayout(enabled) }
        )
    }

    // MARK: - AppleScript

    /// Backs `<cocoa key="widgets"/>` in Wijeti.sdef: `every widget` resolves to these.
    @objc func widgets() -> [WijetiWidget] {
        host.widgetIDs.map { WijetiWidget(id: $0) }
    }

    /// Tells AppKit to forward the `widgets` key to this delegate, exactly as
    /// `-[UBAppDelegate application:delegateHandlesKey:]` does. It is an optional
    /// `@objc` protocol method rather than an override, so it is implemented without
    /// `override` and answers `false` for every key we do not own.
    func application(_ sender: NSApplication, delegateHandlesKey key: String) -> Bool {
        key == "widgets"
    }

    @objc func openLibrary() {
        library.show()
    }

    // MARK: - Main menu

    /// A minimal main menu.
    ///
    /// Wijeti is an accessory app (`LSUIElement`) and has never had a menu bar, so the key
    /// equivalents on the status-bar menu did nothing until the user opened that menu. AppKit
    /// routes key equivalents through `NSApp.mainMenu` whether or not the bar is drawn, so
    /// installing one is what makes `Cmd-R` reload widgets from any window.
    private func installMainMenu() {
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "Settings…",
            action: #selector(showPreferences(_:)),
            keyEquivalent: ","
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Close Window",
            action: #selector(closeKeyWindow(_:)),
            keyEquivalent: "w"
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit Wijeti",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        let appItem = NSMenuItem()
        appItem.submenu = appMenu

        let widgetsMenu = NSMenu(title: "Widgets")
        widgetsMenu.addItem(
            withTitle: "Widget Library",
            action: #selector(showLibrary(_:)),
            keyEquivalent: "l"
        )
        addMenuItem(
            to: widgetsMenu,
            title: "Lock Screen Studio…",
            action: #selector(showLockStudio(_:)),
            key: "l",
            modifiers: [.command, .shift]
        )
        addMenuItem(
            to: widgetsMenu,
            title: "Edit Desktop Layout",
            action: #selector(toggleLayoutEditing(_:)),
            key: "e",
            modifiers: [.command]
        )
        addMenuItem(
            to: widgetsMenu,
            title: "Lock All Widgets",
            action: #selector(toggleLockAllWidgets(_:)),
            key: "",
            modifiers: []
        )
        widgetsMenu.addItem(
            withTitle: "Open Widgets Folder",
            action: #selector(openWidgetFolder(_:)),
            keyEquivalent: "o"
        )
        widgetsMenu.addItem(.separator())
        addMenuItem(
            to: widgetsMenu,
            title: "Refresh All Widgets",
            action: #selector(refreshAllWidgets(_:)),
            key: "r",
            modifiers: [.command, .shift]
        )
        addMenuItem(
            to: widgetsMenu,
            title: "Reload Widgets",
            action: #selector(reloadAllWidgets(_:)),
            key: "r",
            modifiers: [.command]
        )
        widgetsMenu.addItem(.separator())
        // Shift-modified on purpose: plain Cmd-A is Select All and Cmd-H is Hide App, and the
        // menu bar is not visible in an accessory app to explain why they stopped working.
        addMenuItem(
            to: widgetsMenu,
            title: "Show All Widgets",
            action: #selector(showAllWidgets(_:)),
            key: "a",
            modifiers: [.command, .shift]
        )
        addMenuItem(
            to: widgetsMenu,
            title: "Hide All Widgets",
            action: #selector(hideAllWidgets(_:)),
            key: "h",
            modifiers: [.command, .shift]
        )
        let widgetsItem = NSMenuItem()
        widgetsItem.submenu = widgetsMenu

        let main = NSMenu()
        main.addItem(appItem)
        main.addItem(widgetsItem)
        NSApp.mainMenu = main
        NSLog(
            "main menu installed: %@",
            main.items.map(\.title).filter { !$0.isEmpty }.joined(separator: ", ")
        )
    }

    private func addMenuItem(
        to menu: NSMenu,
        title: String,
        action: Selector,
        key: String,
        modifiers: NSEvent.ModifierFlags
    ) {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
    }

    // Menu item targets stay `nil` so AppKit resolves them through the responder chain, which
    // ends here at the app delegate — the same route the status menu already relies on.
    @objc private func showPreferences(_ sender: Any?) { library.focusHomeSettings() }
    @objc private func showLibrary(_ sender: Any?) { library.show() }
    @objc private func showLockStudio(_ sender: Any?) { host.lockScreenStudio.show() }
    @objc private func toggleLayoutEditing(_ sender: Any?) { host.toggleLayoutEditing() }
    @objc private func toggleLockAllWidgets(_ sender: Any?) { host.toggleLockAllWidgets() }
    @objc private func openWidgetFolder(_ sender: Any?) { host.revealWidgetDirectory() }
    @objc private func closeKeyWindow(_ sender: Any?) { NSApp.keyWindow?.performClose(nil) }
    @objc private func refreshAllWidgets(_ sender: Any?) { host.refreshWidgets() }
    @objc private func reloadAllWidgets(_ sender: Any?) { host.reloadWidgets() }
    @objc private func showAllWidgets(_ sender: Any?) { host.enableAllVisibleNow() }
    @objc private func hideAllWidgets(_ sender: Any?) { host.disableAllNow() }

    // MARK: - UI capture (`--capture-ui`)

    /// Shows the library, settings and onboarding windows, renders them to PNGs in light and
    /// dark appearance and at regular and compact widths, then quits. `cacheDisplay` reads the
    /// view hierarchy rather than the display, so this needs no Screen Recording grant — unlike
    /// `screencapture`.
    ///
    /// Capturing each window in both appearances and at a tiled width is what makes the design
    /// review evidence rather than an assertion: the same view code has to read correctly on a
    /// system surface, in dark mode, and in a half-screen window.
    private func runUICapture() {
        guard let directory = options.captureUIDirectory, !uiCaptureStarted else { return }
        uiCaptureStarted = true
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        library.show()
        onboarding.show()
        if let sceneID = options.scenePresetID {
            library.model.applyScenePreset(sceneID)
            NSLog("ui capture: applied scene %@", sceneID)
        }
        NSLog("ui capture: windows shown, drawing in 3s")
        // Let the split view settle and the preview server come up before drawing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self else { return }
            NSLog("ui capture: library chrome — %@", self.library.chromeSummary)

            var captures: [(name: String, image: NSImage?)] = []
            // Let SwiftUI lay out and draw after an appearance or size change before reading
            // the view hierarchy back.
            func settle(_ seconds: TimeInterval = 0.7) {
                RunLoop.current.run(until: Date().addingTimeInterval(seconds))
            }

            let regularSize = self.library.window?.contentLayoutRect.size ?? NSSize(width: 1180, height: 760)
            // Named appearances rather than `nil`: the machine's own setting decides what
            // `nil` resolves to, so a dark-mode Mac would produce two dark passes and no
            // light one. `.aqua` and `.darkAqua` pin each pass to what it claims to be.
            let appearances: [(suffix: String, appearance: NSAppearance?)] = [
                (suffix: "light", appearance: NSAppearance(named: .aqua)),
                (suffix: "dark", appearance: NSAppearance(named: .darkAqua)),
            ]
            for appearance in appearances {
                NSApp.appearance = appearance.appearance
                settle()

                // Regular width: Home Command Center + Menu Bar Popover.
                self.library.model.selectedSection = .home
                settle(0.5)
                captures.append(("library-\(appearance.suffix).png", self.library.snapshotWindowImage()))
                captures.append(("menubar-popover-\(appearance.suffix).png", self.tray.snapshotPopoverForCapture(appearance: appearance.appearance)))
                captures.append(("onboarding-\(appearance.suffix).png", self.onboarding.snapshotWindowImage()))

                let sections: [(name: String, section: WidgetLibraryModel.StudioSection)] = [
                    ("wallpapers", .wallpapers),
                    ("lock", .lockScreen),
                    ("dynamic", .dynamicCreator),
                    ("widgets", .allWidgets),
                    ("installed", .installedWidgets),
                    ("home", .home),
                ]
                for entry in sections {
                    self.library.model.selectedSection = entry.section
                    settle(0.7)
                    captures.append((
                        "library-\(entry.name)-\(appearance.suffix).png",
                        self.library.snapshotWindowImage()
                    ))
                }

                // Home System & Settings Bento section (⌘, and left-rail Settings target).
                self.library.focusHomeSettings()
                settle(1.0)
                captures.append((
                    "library-home-settings-\(appearance.suffix).png",
                    self.library.snapshotWindowImage()
                ))

                // A half-screen tile: test compact Widget Gallery and Preview panes.
                self.library.model.selectedSection = .allWidgets
                self.library.window?.setContentSize(AppMetrics.libraryMinimum)
                settle(2)
                NSLog("ui capture: compact library layout — %@", self.library.previewFrameSummary)
                let selected = self.library.model.selectedPreset
                self.library.model.selectedPreset = nil
                settle(0.8)
                captures.append(("library-compact-\(appearance.suffix).png", self.library.snapshotWindowImage()))
                if let selected {
                    self.library.model.select(selected)
                    settle(1.5)
                    NSLog("ui capture: compact preview layout — %@", self.library.previewFrameSummary)
                    captures.append(("library-compact-preview-\(appearance.suffix).png", self.library.snapshotWindowImage()))
                }

                self.library.model.selectedSection = .home
                self.library.model.inspectorTab = .scene
                self.library.window?.setContentSize(regularSize)
                settle(0.5)
            }

            NSApp.appearance = nil
            var written = 0
            for capture in captures {
                guard let image = capture.image else {
                    NSLog("ui capture: nothing to draw for %@", capture.name)
                    continue
                }
                if WindowSnapshot.writePNG(
                    image,
                    to: directory.appendingPathComponent(capture.name)
                ) {
                    written += 1
                }
            }
            NSLog("ui capture: wrote %d of %d", written, captures.count)
            NSApp.terminate(nil)
        }
    }

    // MARK: - Snapshot verification

    /// `--snapshot-dir` renders every widget window to a PNG: automated proof that widgets
    /// painted, without needing Screen Recording permission.
    private func scheduleSnapshotIfNeeded() {
        guard let directory = options.snapshotDirectory, !snapshotStarted, appliedState else { return }
        snapshotStarted = true
        NSLog("snapshot: scheduled in %.0fs — %@", options.snapshotDelay, directory.path)
        let work = DispatchWorkItem { [weak self] in self?.writeSnapshots(to: directory) }
        snapshotWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + options.snapshotDelay, execute: work)
    }

    private func writeSnapshots(to directory: URL, suffix: String = "") {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let windows = host.coordinator.allWindows
        let canvases = host.coordinator.nativeCanvasWindows
        guard !windows.isEmpty || !canvases.isEmpty else {
            NSLog("snapshot requested but no widget windows are open")
            if options.exitAfterSnapshot { NSApp.terminate(nil) }
            return
        }

        NSLog("snapshot: rendering %d widget window(s) and %d native canvas(es)", windows.count, canvases.count)
        let group = DispatchGroup()
        var written = 0
        for window in windows {
            group.enter()
            window.snapshot { image in
                defer { group.leave() }
                let name = "\(window.layer.rawValue)-screen\(window.screen)\(suffix).png"
                let url = directory.appendingPathComponent(name)
                guard let image, let tiff = image.tiffRepresentation,
                      let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:])
                else {
                    NSLog("snapshot failed for %@", name)
                    return
                }
                do {
                    try png.write(to: url)
                    written += 1
                    NSLog("wrote snapshot %@", url.path)
                } catch {
                    NSLog("snapshot write failed: %@", error.localizedDescription)
                }
            }
        }

        // Native canvases are desktop windows without a web view, so they have to be drawn
        // through their own controller; a layer rendered natively used to snapshot as nothing.
        for canvas in canvases {
            guard let image = canvas.controller.snapshotImage(),
                  let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else {
                NSLog("snapshot failed for %@", canvas.snapshotName)
                continue
            }
            do {
                let url = directory.appendingPathComponent(canvas.snapshotName.replacingOccurrences(of: ".png", with: "\(suffix).png"))
                try png.write(to: url)
                written += 1
                NSLog("wrote snapshot %@", url.path)
            } catch {
                NSLog("snapshot write failed: %@", error.localizedDescription)
            }
        }

        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            NSLog("wrote %d snapshot(s)%@", written, suffix)
            // A click run proves the widget's own button responds: click the page, let WebKit
            // process it, then capture the same windows again as `*-after.png`.
            if let point = self.options.clickWidget, suffix.isEmpty {
                self.performWidgetClick(at: point)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    self.writeSnapshots(to: directory, suffix: "-after")
                }
                return
            }
            if self.options.exitAfterSnapshot {
                NSApp.terminate(nil)
            }
        }
    }

    /// Sends a real left click into the foreground widget window at `point` (its top-left
    /// coordinates). Deliver AppKit mouse events directly to the WKWebView without moving the
    /// global pointer. This tests WebKit input, not WindowServer hit testing.
    private func performWidgetClick(at point: CGPoint) {
        guard let entry = host.coordinator.allWindows.first(where: {
            $0.screen == 1 && $0.layer == .foreground
        }), let content = entry.window.contentView else {
            NSLog("click: no foreground widget window to click")
            return
        }
        let window = entry.window
        guard !window.ignoresMouseEvents else {
            NSLog("click: interactive widget window is disabled")
            return
        }
        // Window coordinates start at the bottom-left; the flag is given from the top-left.
        let location = NSPoint(x: point.x, y: max(0, content.bounds.height - point.y))
        func send(_ type: NSEvent.EventType) {
            guard let event = NSEvent.mouseEvent(
                with: type,
                location: location,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0
            ) else { return }
            // Target this test instance's view, not the user's global pointer or frontmost app.
            if type == .leftMouseDown { content.mouseDown(with: event) }
            else { content.mouseUp(with: event) }
        }
        send(.leftMouseDown)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            send(.leftMouseUp)
            NSLog("click: sent at %.0f,%.0f in window %d", point.x, point.y, window.windowNumber)
        }
    }

    private func installSignalHandler() {
        // Off the main thread (see `TerminationSignalHandler`): a quit request that needs the
        // main thread to run something is a quit request an unresponsive app never honours.
        let handler = TerminationSignalHandler(requestQuit: { NSApp.terminate(nil) })
        handler.start()
        terminationSignals = handler
    }
}

// MARK: - Launch

let options = Options(arguments: Array(CommandLine.arguments.dropFirst()))

// A `--settings` run is a development or livecheck instance. Give it its own defaults suite
// before anything reads a preference, so it cannot touch the user's real settings.
if let settings = options.settingsDirectory {
    let suite = AppDefaults.isolate(settingsDirectory: settings)
    NSLog("isolated run: defaults suite %@; macOS permission resets and prompts are off", suite)
}

// `--now-playing`: print what the lock card's music fallback reads and exit. Deliberately before
// `NSApplication` exists, so it needs no window session and cannot trip the permission probes.
if CommandLine.arguments.contains("--now-playing") {
    let snapshot = NowPlayingProbe.read(
        adapter: Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl"),
        framework: Bundle.main.privateFrameworksURL?
            .appendingPathComponent("MediaRemoteAdapter.framework", isDirectory: true)
    )
    if let snapshot {
        print("now-playing: \(snapshot.title ?? "") — \(snapshot.artist ?? "?") "
              + "playing=\(snapshot.isPlaying)")
        exit(0)
    }
    print("now-playing: none")
    exit(2)
}

let application = NSApplication.shared
// Accessory policy keeps Wijeti out of the Dock, matching the original's LSUIElement
// behaviour while still running from a plain SwiftPM executable.
application.setActivationPolicy(.accessory)
// `AppDelegate` is main-actor isolated, and `main.swift` is top-level code, which the
// compiler treats as nonisolated — so hop explicitly rather than dropping the isolation.
let delegate = MainActor.assumeIsolated {
    let instance = AppDelegate(options: options)
    application.delegate = instance
    return instance
}
withExtendedLifetime(delegate) {
    application.run()
}
