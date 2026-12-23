import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit
import WijetiCore

// MARK: - Library window controller

/// The main widget library window: installed widgets on the left, the bundled library
/// in the middle, and a live preview of any preset on the right.
///
/// Nothing here is installed until the user taps Install, and the preview pane runs a
/// private throwaway server so the real widget directory, settings and running server are
/// never touched.
public final class WidgetLibraryWindow: NSWindowController, NSWindowDelegate {
    /// The shared model that owns the catalog, the installed list, the preview controller,
    /// and the install/import/refresh actions.
    public var model: WidgetLibraryModel!

    private var didShowWindow = false

    public init(model: WidgetLibraryModel) {
        self.model = model
        // The SwiftUI view is the window's content; the controller keeps the model alive.
        let view = WidgetLibraryView(model: model)
        // The window's size governs the layout, not the SwiftUI content's ideal size: the
        // gallery, the sidebar and the preview all adapt to whatever the window gives them.
        let hosting = FixedSizedHostingController(rootView: view)
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        window.title = "Wijeti"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isOpaque = true
        window.backgroundColor = NSColor(name: nil) { app in
            app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(red: 0.043, green: 0.051, blue: 0.067, alpha: 1)
                : .windowBackgroundColor
        }
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        window.setContentSize(NSSize(width: 1360, height: 820))
        window.minSize = AppMetrics.libraryMinimum
        pinHostingViewToWindowContent(window)
        window.center()
    }

    /// The red close button closes the `NSWindow` directly, bypassing `close()` above, so the
    /// private preview server would otherwise keep running with the window hidden.
    @MainActor
    public func windowWillClose(_ notification: Notification) {
        model.stopPreview()
    }

    /// Refreshes the model before the window is on screen, then seeds a selection so the preview
    /// pane is never dead space.
    ///
    /// The catalog is loaded at model creation and refreshed on show so changed bundles and
    /// the server's latest installed-widget state are reflected when the window opens.
    @MainActor
    public override func showWindow(_ sender: Any?) {
        model.loadCatalog()
        model.reload()
        super.showWindow(sender)
        guard !didShowWindow else { return }
        didShowWindow = true
        model.autoSelectIfNeeded()
    }

    @MainActor
    public required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    @MainActor
    public override func awakeFromNib() {
        fatalError("WidgetLibraryWindow should not be loaded from a nib")
    }

    /// "Add Widgets…" from the menu bar: bring the studio forward and open the Add Widget sheet.
    @MainActor
    public func addWidgets() {
        openAddWidgetSheet()
    }

    @MainActor
    public func openAddWidgetSheet() {
        show()
        model.showAddWidgetSheet = true
    }

    /// Diagnostic entry point for `--dynamic-studio-samples`.
    @MainActor
    public func loadDynamicStudioSamples() {
        model.dynamicStudio.addSampleFrames()
    }

    /// Diagnostic entry point for `--dynamic-live-test`.
    @MainActor
    public func applyDynamicStudioLive() {
        model.dynamicStudio.applyLive()
    }

    /// Opens the library on the Dynamic Creator studio. Used by `--show-dynamic-studio` and by
    /// the window's own menu action.
    @MainActor
    public func showDynamicCreator() {
        show()
        model.selectedSection = .dynamicCreator
        model.showDynamicCreator = true
        model.showRecentFirst = false
        model.selectedCategory = nil
        model.selectedPreset = nil
        model.selectedCustomFolder = nil
    }

    /// Opens the library on Home and scrolls directly to System & Settings (`⌘,`).
    @MainActor
    public func focusHomeSettings() {
        show()
        model.selectedSection = .settings
        model.showDynamicCreator = false
        model.selectedCategory = nil
        model.preferencesModel.reload()
        model.permissionProbe.refresh()
        model.settingsFocusRequestID += 1
    }

    /// Public entry point used by the app delegate and the verification runner.
    /// Keeps the same shape as the v1 `show()` so callers do not need to change.
    @MainActor
    public func show() {
        // `NSApp.activate()` alone did not make this agent app frontmost on current macOS, so its
        // window never became key — clicks worked, but SwiftUI drag sessions (the overlay zone
        // editor) refused to start. Activating the running app and forcing the window key fixes
        // both, without changing the accessory activation policy.
        NSApp.activate()
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        model.resumePreview()
    }

    /// Stops the (private) preview server and tears down the scratch directories.
    @MainActor
    public func shutdown() {
        model.stopPreview()
    }

    /// Keep the window alive across close so reopening is instant.
    @MainActor
    public override func close() {
        // Match the v1 behaviour: stop the preview server, but leave the window object
        // alive so a later `show()` is cheap.
        model.stopPreview()
        window?.orderOut(nil)
    }

    // MARK: - Verification hooks (used by `--verify-presets`)

    /// Catalog ids in display order — the list `--verify-presets` walks.
    @MainActor
    public func bundledPresetIDs() -> [String] {
        model.catalog.presets.map(\.id)
    }

    /// Selects a preset in the library, which starts/updates the preview for it.
    @MainActor
    @discardableResult
    public func selectPreset(id: String) -> Bool {
        guard let preset = model.catalog.presets.first(where: { $0.id == id }) else {
            NSLog("library: unknown preset %@", id)
            return false
        }
        model.select(preset)
        NSLog("library: selected preset %@", id)
        return true
    }

    /// Asks the preview page what it has rendered:
    /// `found` (the preset's own widget element), an error table, the page title
    /// (which carries `jserror:` for uncaught errors), and the visible text.
    @MainActor
    public func probePreview(
        completion: @escaping (Result<(found: Bool, error: Bool, title: String, text: String), Error>) -> Void
    ) {
        if let summary = model.previewController.nativeSummary {
            NSLog("verify: %@", summary)
            completion(.success((found: true, error: false, title: model.previewController.nativeTitle, text: summary)))
            return
        }
        let serverID = model.previewServerWidgetID ?? ""
        let script = """
        (function () {
          var el = document.getElementById('\(serverID)');
          if (!el) {
            return JSON.stringify({found: false, error: false,
              title: document.title, text: '', count: document.querySelectorAll('.widget').length});
          }
          return JSON.stringify({found: true,
            // The server's ErrorDetails renders its code table with an *inline*
            // `border-collapse` style; widget tables (e.g. the calendar grid) use
            // emotion classes and carry no inline style, so this never false-positives.
            error: !!el.querySelector('table[style*="border-collapse"]'),
            title: document.title, text: (el.innerText || '').slice(0, 200), count: 1});
        })()
        """
        model.previewController.webViewController.webView.evaluateJavaScript(script) { value, error in
            DispatchQueue.main.async {
                if let error {
                    completion(.failure(error))
                    return
                }
                guard let raw = value as? String,
                      let data = raw.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                else {
                    completion(.failure(NSError(
                        domain: "WijetiPreview",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "unreadable probe: \(value ?? "nil")"]
                    )))
                    return
                }
                completion(.success((
                    found: json["found"] as? Bool ?? false,
                    error: json["error"] as? Bool ?? false,
                    title: json["title"] as? String ?? "",
                    text: json["text"] as? String ?? ""
                )))
            }
        }
    }

    /// Snapshots the preview web view (no Screen Recording permission needed —
    /// it is an in-process `WKWebView` snapshot).
    @MainActor
    public func snapshotPreview(completion: @escaping (NSImage?) -> Void) {
        model.previewController.snapshot(completion: completion)
    }

    /// Renders the whole library window (including the preview pane) to an image.
    @MainActor
    public func snapshotWindow(completion: @escaping (NSImage?) -> Void) {
        completion(snapshotWindowImage())
    }

    /// The same render, returned directly — used by `--capture-ui`.
    @MainActor
    public func snapshotWindowImage() -> NSImage? {
        WindowSnapshot.capture(window)
    }

    /// Chrome check for `--capture-ui` — logged, not eyeballed.
    @MainActor
    public var chromeSummary: String {
        WindowSnapshot.chromeSummary(of: window)
    }

    /// Layout check for `--capture-ui`: where the hosted preview web view actually ended up.
    /// The preview is a real `WKWebView` inside SwiftUI, and a stale or oversized frame there
    /// is invisible in a code review but obvious in a capture.
    @MainActor
    public var previewFrameSummary: String {
        let web = model.previewController.surface
        let windowFrame = window.map { NSStringFromRect($0.contentLayoutRect) } ?? "nil"
        let superview = web.superview.map { NSStringFromRect($0.frame) } ?? "nil"
        return "window=\(windowFrame) super=\(superview) web=\(NSStringFromRect(web.frame)) bounds=\(NSStringFromRect(web.bounds))"
    }
}

/// Drives the library: what is installed, what is available, what just happened.
@MainActor
public final class WidgetLibraryModel: ObservableObject {
    /// Unified Studio sidebar navigation sections.
    public enum StudioSection: Hashable, Sendable {
        case home
        case wallpapers
        case lockScreen
        case dynamicCreator
        case allWidgets
        case installedWidgets
        case settings
        case category(String)
    }

    public enum StudioInspectorTab: String, CaseIterable, Identifiable, Sendable {
        case clock = "Clock"
        case dock = "Dock"
        case vinyl = "Vinyl"
        case scene = "Scene"
        case widget = "Widget"
        public var id: String { rawValue }
    }

    public enum CommunitySourceFilter: String, CaseIterable, Identifiable, Sendable {
        case all = "All"
        case official = "Official"
        case hosted = "Hosted"
        case installed = "On Desktop"
        public var id: String { rawValue }
    }

    public struct Installed: Identifiable, Equatable {
        public let id: String
        public var title: String
        public var visible: Bool
        public var inBackground: Bool
        public var onAllScreens: Bool
        /// Top-level folder in the widgets directory; the key for the user's name and category.
        public var folder: String?
        public var category: String?
        /// True for widgets that are not part of the bundled catalog.
        public var isCustom = false
    }

    /// What the gallery is restricted to: everything, what is already on the desktop, or what
    /// is free to add.
    public enum LibraryFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case onDesktop = "On Desktop"
        case available = "Free to Add"
        public var id: String { rawValue }
    }

    /// What the rename / classify sheet is editing.
    public struct CustomizeTarget: Identifiable, Equatable {
        public var id: String { folder }
        public let folder: String
        public var title: String
        public var category: String
    }

    @Published public var installed: [Installed] = []
    @Published public var userMeta: [String: UserWidgetMeta] = [:]
    /// Multi-select state. `selectMode` shows checkboxes; `selection` holds the chosen keys
    /// (a bundled preset id or an imported widget's folder name).
    @Published public var selectMode = false
    @Published public var selection = LibrarySelection()
    /// The imported widget selected in the inspector (by folder), when no bundled preset is.
    @Published public var selectedCustomFolder: String?
    @Published public var customizing: CustomizeTarget?
    private var customizeQueue: [CustomizeTarget] = []
    private lazy var userStore = UserWidgetStore(
        url: host.settingsDirectoryURL.appendingPathComponent(UserWidgetStore.fileName)
    )
    @Published public var catalog: PresetCatalog = PresetCatalog(presets: [])
    /// Why the bundled library is empty, when it is empty for a reason other than
    /// "there are none". Set by `loadCatalog()` from the loader's own report.
    @Published public var catalogProblem: String?
    @Published public var search = ""
    @Published public var selectedCategory: String?
    /// Which widgets the gallery lists. Category navigation answers "what is this", this
    /// answers "what am I not using yet" — both were missing from one control or the other.
    @Published public var installFilter: LibraryFilter = .all
    @Published public var status = "" {
        didSet {
            guard status != oldValue, !status.isEmpty else { return }
            statusClearWork?.cancel()
            let message = status
            let work = DispatchWorkItem { [weak self] in
                // Only clear the message that scheduled this; a newer one keeps its own timer.
                if self?.status == message { self?.status = "" }
            }
            statusClearWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
        }
    }
    private var statusClearWork: DispatchWorkItem?
    @Published public var busy = false
    /// Ids from the catalog that are already on disk, so their button reads "Installed".
    @Published public var installedPresetIDs: Set<String> = []
    /// The preset shown in the preview pane.
    @Published public var selectedPreset: Preset?
    /// Live status line for the preview pane ("Starting preview…", errors, …).
    @Published public var previewStatus = ""
    /// Bumped whenever the preview surface changes identity (web page ↔ native card, or one
    /// native card → another). The pane re-mounts on this value: `previewReady` alone does not
    /// change when swapping one native card for another, so the old card stayed on screen.
    @Published public var previewSurfaceGeneration = 0
    /// True once the preview page has loaded; until then the pane shows the status.
    @Published public var previewReady = false
    /// True when the preview could not start, so the pane can offer a retry instead of
    /// spinning forever on "Preparing preview…".
    @Published public var previewFailed = false
    /// True while a drag is hovering over the window, for the drop-target affordance.
    @Published public var isDropTargeted = false
    /// Shows a one-shot confirmation/alert popup.
    @Published public var showPopup = false
    @Published public var popupTitle = ""
    @Published public var popupMessage = ""
    /// Popup button label for the action to run when dismissed.
    @Published public var popupActionLabel = ""
    @Published public var popupAction: (() -> Void)?
    /// Active section in the unified Wijeti Studio sidebar (defaults to Home Command Center).
    @Published public var selectedSection: StudioSection = .home
    /// Which installed-widget view is currently shown: the full list, or newest first.
    @Published public var showRecentFirst = false
    /// True while Desktop → Dynamic Creator is the selected pane.
    @Published public var showDynamicCreator = false {
        didSet {
            if showDynamicCreator, selectedSection != .dynamicCreator {
                selectedSection = .dynamicCreator
            } else if !showDynamicCreator, selectedSection == .dynamicCreator {
                selectedSection = .allWidgets
            }
        }
    }
    /// Last-seen timestamps used to sort the "recently installed" view.
    private var lastSeenAt: [String: Date] = [:]

    let previewController: WidgetPreviewController
    /// The desktop-picture controls the main window shows; Settings used to own them.
    let desktopPicture: DesktopPictureModel
    /// Dynamic `.heic` pack creation and live playback, shown as Desktop → Dynamic Creator.
    let dynamicStudio: DynamicStudioModel
    /// Lock Screen Studio state shared with the embedded Lock Screen tab & Home hero.
    let lockScreenStudio: LockScreenStudioModel
    /// The connected displays, shared by the Home hero previews, the Displays stage and the Lock
    /// Studio, so choosing a monitor in one place selects it in the others.
    let topology: ScreenTopologyMonitor
    /// Embedded Settings model, permission probe, and data source settings. Public so
    /// `--capture-ui` can walk every pane inside the library's Settings section.
    public let preferencesModel: PreferencesModel
    let permissionProbe: PermissionProbe
    let dataSourceSettings: DataSourceSettings
    /// KatiKati bridge handle used by Home & KatiKati Bridge pane.
    let bridgeHost: BridgeHost
    /// Community `555+` catalog loaded from `catalog/widgets.json`.
    @Published public private(set) var communityCatalog = CommunityWidgetCatalog()
    @Published public var selectedCommunityWidget: CommunityWidget?
    @Published public var communityCategory = "All"
    @Published public var communitySourceFilter: CommunitySourceFilter = .all
    @Published public var communityLimit = 60
    @Published public var installingWidgetIDs: Set<String> = []
    @Published public var pendingCommandReviewWidget: CommunityWidget?
    @Published public var showAddWidgetSheet = false
    @Published public var addWidgetURLText = ""
    @Published public var addWidgetBusy = false
    @Published public var addWidgetMessage = ""
    /// Whole-Mac Scene Presets (`ScenePresets.json`) synced with `wijeti-v5.html`.
    let scenePresetStore: WholeMacScenePresetStore
    @Published public private(set) var scenePresets: [WholeMacScenePreset] = []
    @Published public var activeScenePresetID = "fuji-919"
    /// Preview/Studio chrome toggles & right contextual inspector state.
    @Published public var calmDesktop = MenuBarPreferences.load().calmDesktop {
        didSet {
            guard !syncingCalmDesktop, oldValue != calmDesktop else { return }
            host.setCalmDesktop(calmDesktop)
        }
    }
    @Published public var inspectorVisible = true
    @Published public var inspectorTab: StudioInspectorTab = .scene {
        didSet {
            if inspectorTab == .widget, selectedPreset != nil, !previewReady {
                beginPreview()
                if let preset = selectedPreset {
                    presentPreview(preset)
                }
            }
        }
    }
    @Published public var settingsFocusRequestID = 0
    @Published public var homeScrollToTopRequestID = 0
    @Published var selectedWidgetInstanceID: String?
    private var syncingCalmDesktop = false
    private var calmObserver: NSObjectProtocol?

    public var menuBarDisplayMode: MenuBarDisplayMode {
        MenuBarPreferences.load().mode
    }

    public func setMenuBarDisplayMode(_ mode: MenuBarDisplayMode) {
        var prefs = MenuBarPreferences.load()
        guard prefs.mode != mode else { return }
        prefs.mode = mode
        prefs.save()
        NotificationCenter.default.post(name: MenuBarPreferences.didChangeNotification, object: nil)
        objectWillChange.send()
    }

    public var menuBarShowsArtwork: Bool {
        MenuBarPreferences.load().showsArtwork
    }

    public func setMenuBarShowsArtwork(_ shows: Bool) {
        var prefs = MenuBarPreferences.load()
        guard prefs.showsArtwork != shows else { return }
        prefs.showsArtwork = shows
        prefs.save()
        NotificationCenter.default.post(name: MenuBarPreferences.didChangeNotification, object: nil)
        objectWillChange.send()
    }

    public var menuBarTemperatureUnit: MenuBarTemperatureUnit {
        MenuBarPreferences.load().temperatureUnit
    }

    public func setMenuBarTemperatureUnit(_ unit: MenuBarTemperatureUnit) {
        var prefs = MenuBarPreferences.load()
        guard prefs.temperatureUnit != unit else { return }
        prefs.temperatureUnit = unit
        prefs.save()
        NotificationCenter.default.post(name: MenuBarPreferences.didChangeNotification, object: nil)
        objectWillChange.send()
    }

    var widgetInstances: [WidgetInstance] { host.coordinator.editableInstances }

    func selectWidgetInstance(_ id: String) {
        selectedWidgetInstanceID = id
        inspectorTab = .widget
        inspectorVisible = true
        host.coordinator.selectInstance(id)
    }

    func saveWidgetInstance(_ instance: WidgetInstance) {
        if host.coordinator.saveInstance(instance) {
            selectWidgetInstance(instance.id)
        } else {
            status = "Could not save widget settings."
        }
    }

    private let host: HostApp
    private let presetsDirectory: URL
    /// The folder the catalog is actually read from. Normally the app's own presets folder,
    /// but a missing or moved library can be pointed at any folder the user picks, and that
    /// choice survives a relaunch — otherwise every launch would fall back to the broken path.
    @Published public private(set) var libraryDirectory: URL
    private static let libraryPathDefaultsKey = "library.directory"

    /// Declared in `Info.plist` (`com.wijeti.theme`, extension `wijeti`), so the save and open
    /// panels use the bundle's own type instead of a guessed `.zip`.
    static let themeContentType = UTType(exportedAs: "com.wijeti.theme", conformingTo: .zip)

    /// Built on demand rather than stored: the widget folder can change while the app runs, so
    /// a cached importer would keep writing into the folder the user just moved away from.
    private var importer: WidgetImporter {
        WidgetImporter(widgetDirectory: host.widgetDirectoryURL)
    }

    /// Replays the welcome tour from the library's embedded Settings pane.
    public func showOnboarding() {
        host.onShowOnboarding?()
    }

    public init(host: HostApp, presetsDirectory: URL) {
        self.host = host
        self.presetsDirectory = presetsDirectory
        self.libraryDirectory = Self.rememberedLibraryDirectory() ?? presetsDirectory
        desktopPicture = DesktopPictureModel(host: host)
        dynamicStudio = DynamicStudioModel(host: host)
        lockScreenStudio = LockScreenStudioModel(host: host)
        topology = host.topology
        preferencesModel = PreferencesModel(host: host)
        permissionProbe = PermissionProbe()
        dataSourceSettings = DataSourceSettings()
        bridgeHost = BridgeHost()
        scenePresetStore = WholeMacScenePresetStore(
            url: host.settingsDirectoryURL.appendingPathComponent(WholeMacScenePresetStore.fileName)
        )
        scenePresets = scenePresetStore.allPresets()
        // The popover can change the active scene between launches; both surfaces read the same
        // remembered id so only one tile wears the active ring.
        activeScenePresetID = MenuBarPreferences.load().activeScenePresetID
        let loadedCommunity = CommunityWidgetCatalog.locateCatalogURL().map {
            CommunityWidgetCatalog.load(from: $0)
        } ?? CommunityWidgetCatalog()
        communityCatalog = loadedCommunity
        selectedCommunityWidget = loadedCommunity.widgets.first
        previewController = WidgetPreviewController(
            platform: host.platform,
            loginShell: { host.loginShell }
        )
        previewController.onStatus = { [weak self] text in
            self?.previewStatus = text
        }
        previewController.onReadyChange = { [weak self] ready in
            self?.previewReady = ready
            if ready { self?.previewFailed = false }
        }
        // A preview that cannot start used to leave the pane spinning forever. The failure is
        // recorded so the pane can say what went wrong and offer a retry instead.
        previewController.onFailure = { [weak self] message in
            self?.previewFailed = true
            self?.previewReady = false
            self?.previewStatus = message
        }
        // Read the catalog now, not on first show. The SwiftUI content is built as part of
        // this controller's window, so anything loaded only in `showWindow` is missing from
        // the render the user actually sees — which is how the library came up as
        // "0 widgets bundled" and only filled in after some later action triggered a reload.
        loadCatalog()
        // A scene pack is wallpaper + clock + dock + widgets. The library owns the importer and
        // the catalog, so the host asks it for the widget half rather than growing a second
        // install path; the menu bar and the Studio then apply identical packs.
        host.installSceneWidgets = { [weak self] ids in
            guard let self else { return }
            let presets = self.catalog.presets.filter { ids.contains($0.id) }
            let missing = presets.filter { !self.isInstalled($0) }
            guard !missing.isEmpty else { return }
            self.install(missing)
            NSLog("scene: installed %d widget(s) — %@", missing.count,
                  missing.map(\.id).joined(separator: ", "))
        }
        // One line at launch so a relaunch check can prove which pack persisted, and not only
        // that a highlight survived.
        if let scene = scenePresets.first(where: { $0.id == activeScenePresetID }) {
            NSLog("scene: active=%@ pack=%@ phase=%@ widgets=%d",
                  scene.id, scene.packId, scene.phaseMode, scene.installedWidgetIDs.count)
        } else {
            NSLog("scene: active=none")
        }
        host.coordinator.onSelectInstance = { [weak self] id in
            self?.selectWidgetInstance(id)
        }
        calmObserver = NotificationCenter.default.addObserver(
            forName: MenuBarPreferences.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let next = MenuBarPreferences.load().calmDesktop
                guard self.calmDesktop != next else { return }
                self.syncingCalmDesktop = true
                self.calmDesktop = next
                self.syncingCalmDesktop = false
            }
        }
    }

    deinit {
        if let calmObserver {
            NotificationCenter.default.removeObserver(calmObserver)
        }
    }

    /// Reads `Catalog.json` and records why it was empty, if it was.
    func loadCatalog() {
        let report = PresetCatalog.loadReport(from: libraryDirectory) { NSLog("%@", $0) }
        catalog = PresetCatalog(presets: report.presets)
        catalogProblem = report.presets.isEmpty ? report.problem : nil
    }

    /// Where the library was read from, with the home directory abbreviated for display.
    public var libraryDirectoryDisplayPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = libraryDirectory.canonicalPathURL.path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    /// Opens the library folder so a broken install can be inspected where it actually is.
    public func revealLibraryDirectory() {
        let directory = libraryDirectory.canonicalPathURL
        let target = FileManager.default.fileExists(atPath: directory.path)
            ? directory
            : directory.deletingLastPathComponent()
        host.platform.revealInFinder(target)
    }

    // MARK: - Broken or moved library

    /// A library path the user chose earlier, but only while it still has a catalog in it.
    /// A remembered path that no longer resolves is ignored rather than trusted, so a folder
    /// deleted since last launch cannot leave the window permanently empty.
    private static func rememberedLibraryDirectory() -> URL? {
        guard let path = AppDefaults.current.string(forKey: libraryPathDefaultsKey),
              !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path).canonicalPathURL
        let catalog = url.appendingPathComponent("Catalog.json")
        return FileManager.default.fileExists(atPath: catalog.path) ? url : nil
    }

    /// Points the library at a folder the user picked, remembering the choice.
    public func chooseLibraryDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Library"
        panel.message = "Choose the folder that holds Catalog.json and the bundled widgets."
        panel.directoryURL = libraryDirectory.deletingLastPathComponent()
        guard panel.runModal() == .OK, let chosen = panel.url else { return }
        setLibraryDirectory(chosen)
    }

    /// Switches the catalog root and re-reads it. Kept separate from the panel so the choice
    /// can also be made without UI (capture runs, tests).
    public func setLibraryDirectory(_ url: URL) {
        let canonical = url.canonicalPathURL
        libraryDirectory = canonical
        AppDefaults.current.set(canonical.path, forKey: Self.libraryPathDefaultsKey)
        catalogProblem = nil
        selectedPreset = nil
        loadCatalog()
        if catalog.presets.isEmpty {
            status = "No Catalog.json in \(canonical.lastPathComponent)."
        } else {
            status = "Library set to \(canonical.lastPathComponent) — \(catalog.presets.count) widgets."
        }
        reload()
        autoSelectIfNeeded()
    }

    /// Forgets the chosen folder and goes back to the library that ships with the app.
    public func useBundledLibraryDirectory() {
        AppDefaults.current.removeObject(forKey: Self.libraryPathDefaultsKey)
        setLibraryDirectory(presetsDirectory)
    }

    /// Copies the widgets that ship with the app into the library folder.
    ///
    /// Missing entries only: anything the user edited in place is left alone. In a packaged app
    /// the library *is* the presets folder inside the signed `.app`, which can be the source of
    /// a restore but never its destination: repairing it means moving the library to a writable
    /// folder and copying the bundled widgets there.
    public func restoreBundledLibrary() {
        guard let source = bundledLibrarySource() else {
            status = "The bundled widgets aren’t available in this build — choose a folder instead."
            return
        }
        let destination = libraryDirectory.canonicalPathURL == source.canonicalPathURL
            ? Self.writableLibraryDirectory() ?? libraryDirectory
            : libraryDirectory
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        } catch {
            status = "That folder isn’t writable. Choose another folder with Choose Folder…"
            return
        }
        var restored = 0
        do {
            for entry in try fm.contentsOfDirectory(atPath: source.path) where !entry.hasPrefix(".") {
                let target = destination.appendingPathComponent(entry)
                guard !fm.fileExists(atPath: target.path) else { continue }
                try fm.copyItem(at: source.appendingPathComponent(entry), to: target)
                restored += 1
            }
        } catch {
            status = "Could not restore the bundled widgets: \(error.localizedDescription)"
            return
        }
        if destination.canonicalPathURL != libraryDirectory.canonicalPathURL {
            // Remember the new root before reading it, so the catalog, the preview and every
            // action agree on where the library lives.
            setLibraryDirectory(destination)
        } else {
            loadCatalog()
            autoSelectIfNeeded()
        }
        status = restored == 0
            ? "Bundled widgets were already in place — re-read \(catalog.presets.count)."
            : "Restored \(restored) bundled item\(restored == 1 ? "" : "s") into \(destination.lastPathComponent)."
    }

    /// Everything support would ask for, on the clipboard in one step.
    public func copyLibraryDiagnostics() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        let report = """
        Wijeti library diagnostics
        App: \(version ?? "development build") (\(build ?? "no build number"))
        macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)
        Library folder: \(libraryDirectory.path)
        Library readable: \(FileManager.default.isReadableFile(atPath: libraryDirectory.path))
        Catalog.json: \(FileManager.default.fileExists(atPath: libraryDirectory.appendingPathComponent("Catalog.json").path))
        Presets found: \(catalog.presets.count)
        Reported problem: \(catalogProblem ?? "none")
        Widgets folder: \(host.widgetDirectoryURL.path)
        Installed widgets: \(installed.count) (\(visibleCount) visible)
        """
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(report, forType: .string)
        status = "Diagnostics copied to the clipboard."
    }

    /// The folder holding the widgets that ship with the app: the app bundle's presets folder
    /// for a packaged build, and the checkout's `Resources/presets` when running from source.
    private func bundledLibrarySource() -> URL? {
        var candidates: [URL] = []
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("presets", isDirectory: true))
        }
        candidates.append(presetsDirectory)
        if let dev = ProcessInfo.processInfo.environment["WIJETI_PRESETS_DIR"] {
            candidates.append(URL(fileURLWithPath: dev))
        }
        return candidates.first {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("Catalog.json").path)
        }
    }

    // MARK: - Whole-Mac Scene Presets & Community Catalog Actions

    public func applyScenePreset(_ id: String) {
        guard let scene = scenePresets.first(where: { $0.id == id }) else { return }
        activeScenePresetID = id
        // One implementation, shared with the menu-bar popover.
        host.applyScenePreset(scene)
        status = "Switched to “\(scene.name)”"
    }

    func applyScenePreset(_ preset: WholeMacScenePreset, to displayUUID: String) {
        if host.applyScenePreset(preset, to: displayUUID) {
            status = "Switched monitor to “\(preset.name)”"
        }
    }

    /// The active Vinyl look as a scene facet, or `nil` when the turntable is off.
    private func vinylSceneFacet() -> VinylSceneConfig? {
        guard host.vinylTurntable.isEnabled else { return nil }
        return host.vinylTurntable.settings.scene
    }

    /// The current video background as a scene facet, or `nil` when Depth is painting.
    private func videoSceneFacet() -> SceneVideoBackground? {
        guard host.videoWallpaper.isEnabled,
              let video = host.videoWallpaper.settings.playlist.first else { return nil }
        return SceneVideoBackground(
            videoID: video.id,
            url: video.url,
            title: video.title,
            pack: video.pack,
            timeOfDay: video.timeOfDay,
            source: video.source,
            playbackRate: host.videoWallpaper.settings.playbackRate,
            rotation: host.videoWallpaper.settings.clampedRotation
        )
    }

    public func saveCurrentScenePreset() {
        let video = videoSceneFacet()
        let vinyl = vinylSceneFacet()
        let packName = video?.title.split(separator: " ").first.map(String.init)
            ?? desktopPicture.activeDepthPack()?.name.split(separator: " ").first.map(String.init)
            ?? "Scene"
        let mins = desktopPicture.depth.scrubberMinutes ?? 559
        let title = String(format: "%@ %02d:%02d", packName, (mins / 60) % 24, mins % 60)
        let id = "custom-scene-\(Int(Date().timeIntervalSince1970))"
        let scene = WholeMacScenePreset(
            id: id,
            name: title,
            swatchHex: "#38BDF8",
            packId: desktopPicture.depth.activePackID,
            phaseMode: desktopPicture.depth.phaseOverride?.rawValue ?? "day",
            minutes: mins,
            clock: desktopPicture.depth.clockStyle,
            dockTheme: desktopPicture.depth.companions.musicDockTheme,
            installedWidgetIDs: Array(installedPresetIDs).sorted(),
            backgroundEngine: vinyl != nil ? .vinyl : (video == nil ? .depth : .video),
            video: video,
            vinyl: vinyl
        )
        do {
            try scenePresetStore.saveCustom(scene)
            scenePresets = scenePresetStore.allPresets()
            activeScenePresetID = id
            host.rememberActiveScenePreset(id)
            status = "Saved preset “\(title)”"
        } catch {
            status = "Could not save preset: \(error.localizedDescription)"
        }
    }

    public func exportScenePresetJSON() {
        let video = videoSceneFacet()
        let vinyl = vinylSceneFacet()
        let active = scenePresets.first { $0.id == activeScenePresetID } ?? WholeMacScenePreset(
            id: "export-\(Int(Date().timeIntervalSince1970))",
            name: desktopPicture.activeDepthPack()?.name ?? "Wijeti Scene",
            packId: desktopPicture.depth.activePackID,
            phaseMode: desktopPicture.depth.phaseOverride?.rawValue ?? "day",
            minutes: desktopPicture.depth.scrubberMinutes ?? 559,
            clock: desktopPicture.depth.clockStyle,
            dockTheme: desktopPicture.depth.companions.musicDockTheme,
            installedWidgetIDs: Array(installedPresetIDs).sorted(),
            backgroundEngine: vinyl != nil ? .vinyl : (video == nil ? .depth : .video),
            video: video,
            vinyl: vinyl
        )
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(active.packId)-scene.json"
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            let data = try active.exportWebCompatibleJSON()
            try data.write(to: dest, options: .atomic)
            status = "Exported scene JSON to \(dest.lastPathComponent)"
        } catch {
            status = "Export failed: \(error.localizedDescription)"
        }
    }

    /// Writes the active look as a single shareable `.wijeti` file: manifest, the active scene,
    /// and every installed widget folder the scene names.
    public func exportThemeBundle() {
        let video = videoSceneFacet()
        let vinyl = vinylSceneFacet()
        let active = scenePresets.first { $0.id == activeScenePresetID } ?? WholeMacScenePreset(
            id: "export-\(Int(Date().timeIntervalSince1970))",
            name: desktopPicture.activeDepthPack()?.name ?? "Wijeti Scene",
            packId: desktopPicture.depth.activePackID,
            phaseMode: desktopPicture.depth.phaseOverride?.rawValue ?? "day",
            minutes: desktopPicture.depth.scrubberMinutes ?? 559,
            clock: desktopPicture.depth.clockStyle,
            dockTheme: desktopPicture.depth.companions.musicDockTheme,
            installedWidgetIDs: Array(installedPresetIDs).sorted(),
            backgroundEngine: vinyl != nil ? .vinyl : (video == nil ? .depth : .video),
            video: video,
            vinyl: vinyl
        )
        let folders = active.installedWidgetIDs.filter { folder in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(
                atPath: host.widgetDirectoryURL.appendingPathComponent(folder).path,
                isDirectory: &isDirectory
            ) && isDirectory.boolValue
        }
        let manifest = ThemeBundleManifest(
            name: active.name,
            widgets: folders,
            scenes: [active]
        )

        let panel = NSSavePanel()
        panel.allowedContentTypes = [Self.themeContentType]
        panel.nameFieldStringValue = "\(active.id).\(ThemeBundleManifest.fileExtension)"
        guard panel.runModal() == .OK, let dest = panel.url else { return }

        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-theme-export-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        do {
            try ThemeBundle.write(manifest, widgetsFrom: host.widgetDirectoryURL, to: scratch)
            try ThemeBundleArchiver().archive(directory: scratch, to: dest)
            status = "Exported theme to \(dest.lastPathComponent)"
            NSLog("theme: exported %@ (%d scene(s), %d widget(s))",
                  dest.lastPathComponent, manifest.scenes.count, manifest.widgets.count)
        } catch {
            status = "Theme export failed: \(error.localizedDescription)"
        }
    }

    /// Picks a `.wijeti` file and runs the same install path a drop uses.
    public func importThemeBundle() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.themeContentType]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let chosen = panel.url else { return }
        installThemeFile(chosen)
    }

    /// Installs one `.wijeti` file off the main thread. Shared by the open panel, a library drop
    /// and a double-click on the document (which arrives through `application(_:open:)`).
    public func installThemeFile(_ url: URL) {
        status = "Installing…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let messages = self.installThemeBundles(at: [url])
            DispatchQueue.main.async {
                self.status = messages.first ?? "Theme import failed"
                self.reload()
            }
        }
    }

    public func importScenePresetJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let chosen = panel.url else { return }
        do {
            let data = try Data(contentsOf: chosen)
            let scene = try WholeMacScenePreset.decodeFlexible(
                from: data,
                fallbackName: chosen.deletingPathExtension().lastPathComponent
            )
            try scenePresetStore.saveCustom(scene)
            scenePresets = scenePresetStore.allPresets()
            applyScenePreset(scene.id)
        } catch {
            status = "Invalid scene JSON: \(error.localizedDescription)"
        }
    }

    public func matchingBundledPreset(for widget: CommunityWidget) -> Preset? {
        if widget.isKatiKati {
            let slug = widget.id.replacingOccurrences(of: "katikati-", with: "").replacingOccurrences(of: "-", with: "").lowercased()
            if let hit = catalog.presets.first(where: {
                $0.id.replacingOccurrences(of: "-", with: "").lowercased().contains(slug)
            }) {
                return hit
            }
        }
        let needle = widget.name.lowercased()
        return catalog.presets.first {
            $0.title.lowercased() == needle || $0.id.lowercased() == widget.id.lowercased()
        }
    }

    public func isCommunityWidgetInstalled(_ widget: CommunityWidget) -> Bool {
        if let bundled = matchingBundledPreset(for: widget), isInstalled(bundled) {
            return true
        }
        let targetName = widget.name.lowercased()
        let targetID = widget.id.lowercased()
        return installed.contains { item in
            item.title.lowercased() == targetName
                || item.id.lowercased().contains(targetID)
                || (item.folder?.lowercased().contains(targetID) ?? false)
        }
    }

    public func installCommunityWidget(_ widget: CommunityWidget, bypassReview: Bool = false) {
        if let bundled = matchingBundledPreset(for: widget) {
            if !isInstalled(bundled) {
                install(bundled)
            }
            select(bundled, navigateToGallery: false)
            return
        }
        if !bypassReview, widget.needsCommandReview {
            pendingCommandReviewWidget = widget
            return
        }
        guard let rawURL = widget.downloadUrl ?? widget.repoUrl,
              let resolved = WidgetURLResolver.resolve(rawURL) else {
            status = "No downloadable package for \(widget.name)."
            return
        }
        guard !installingWidgetIDs.contains(widget.id) else { return }
        installingWidgetIDs.insert(widget.id)
        status = "Downloading \(widget.name)…"

        Task { @MainActor in
            defer { self.installingWidgetIDs.remove(widget.id) }
            do {
                let imported = try await self.downloadAndImport(resolved: resolved, suggestedName: widget.name)
                if imported.installed.isEmpty && !imported.skipped.isEmpty {
                    self.status = "\(widget.name) is already installed."
                } else if !imported.installed.isEmpty {
                    self.status = "Installed \(widget.name)."
                } else {
                    self.status = imported.failures.first?.reason ?? "Could not install \(widget.name)."
                }
            } catch {
                self.status = "Install failed for \(widget.name): \(error.localizedDescription)"
            }
        }
    }

    public func installWidgetFromURL(_ rawURL: String) {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let resolved = WidgetURLResolver.resolve(trimmed) else {
            addWidgetMessage = "Enter a valid https:// GitHub repository, .zip archive, .jsx, or .html URL."
            return
        }
        addWidgetBusy = true
        addWidgetMessage = "Downloading widget package…"
        Task { @MainActor in
            defer { self.addWidgetBusy = false }
            do {
                let result = try await self.downloadAndImport(resolved: resolved, suggestedName: "widget")
                if !result.installed.isEmpty {
                    self.addWidgetMessage = "Installed \(result.installed.count) widget(s)."
                    self.addWidgetURLText = ""
                    self.status = self.addWidgetMessage
                } else if !result.skipped.isEmpty {
                    self.addWidgetMessage = "Already installed: \(result.skipped.joined(separator: ", "))."
                } else {
                    self.addWidgetMessage = result.failures.first?.reason ?? "Package contained no valid widget entry."
                }
            } catch {
                self.addWidgetMessage = "Download failed: \(error.localizedDescription)"
            }
        }
    }

    private func downloadAndImport(
        resolved: WidgetURLResolver.ResolvedSource,
        suggestedName: String
    ) async throws -> WidgetImporter.Result {
        let urls: [URL]
        let isArchive: Bool
        switch resolved {
        case .zipArchive(let candidates):
            urls = candidates
            isArchive = true
        case .singleFile(let url):
            urls = [url]
            isArchive = false
        }

        var lastError: Error?
        var downloadedTempFile: URL?
        var chosenSourceURL: URL?

        for candidate in urls {
            do {
                let (tempURL, response) = try await URLSession.shared.download(from: candidate)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    try? FileManager.default.removeItem(at: tempURL)
                    lastError = NSError(
                        domain: "WijetiDownload",
                        code: http.statusCode,
                        userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) from \(candidate.lastPathComponent)"]
                    )
                    continue
                }
                downloadedTempFile = tempURL
                chosenSourceURL = candidate
                break
            } catch {
                lastError = error
            }
        }

        guard let downloadedTempFile, let chosenSourceURL else {
            throw lastError ?? NSError(
                domain: "WijetiDownload",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Could not download widget."]
            )
        }

        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("Wijeti-Remote-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }

        let filename = chosenSourceURL.lastPathComponent.isEmpty
            ? (isArchive ? "\(suggestedName).zip" : "\(suggestedName).jsx")
            : chosenSourceURL.lastPathComponent
        let stagedFile = staging.appendingPathComponent(filename)
        try FileManager.default.moveItem(at: downloadedTempFile, to: stagedFile)

        let importTargets: [URL]
        if isArchive || stagedFile.pathExtension.lowercased() == "zip" {
            let extractDir = staging.appendingPathComponent("extracted", isDirectory: true)
            try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
            importTargets = try WidgetArchive().extract(stagedFile, into: extractDir)
        } else {
            importTargets = [stagedFile]
        }

        let result = try importer.importWidgets(at: importTargets)
        for id in result.installed {
            host.updateSettings(id) { $0.hidden = false }
        }
        if !result.installed.isEmpty {
            host.reloadWidgets()
            reload()
        }
        return result
    }

    func canvasWidgetItems(for logicalSize: CGSize) -> [CanvasWidgetItem] {
        installed.enumerated().map { idx, widget in
            let saved = geometry(for: widget.id)?.frame
            let fallbackX = max(24, min(logicalSize.width - 344, 36 + CGFloat((idx % 3) * 340)))
            let fallbackY = max(60, min(logicalSize.height - 220, 110 + CGFloat((idx / 3) * 200)))
            let frame = saved ?? CGRect(x: fallbackX, y: fallbackY, width: 320, height: 180)
            return CanvasWidgetItem(
                id: widget.id,
                title: WidgetTitleFormatter.displayTitle(id: widget.id, filePath: widget.folder),
                frame: frame,
                isHidden: !widget.visible
            )
        }
    }

    public func selectInstalledWidgetForInspection(_ widgetID: String) {
        inspectorVisible = true
        if widgetInstances.contains(where: { $0.id == widgetID }) {
            selectWidgetInstance(widgetID)
            return
        }
        if let widget = installed.first(where: { $0.id == widgetID }) {
            if let folder = widget.folder, let preset = preset(forKey: folder) {
                select(preset, navigateToGallery: false)
                return
            }
            selectedPreset = nil
            selectedWidgetInstanceID = nil
            selectedCustomFolder = widget.folder
            inspectorTab = .widget
        }
    }

    public func selectCommunityWidget(_ widget: CommunityWidget) {
        selectedWidgetInstanceID = nil
        selectedCommunityWidget = widget
        inspectorTab = .widget
        inspectorVisible = true
        if let bundled = matchingBundledPreset(for: widget) {
            select(bundled, navigateToGallery: false)
        } else {
            selectedPreset = nil
            selectedCustomFolder = nil
        }
    }

    public func resolveCommunityThumbnailURL(_ screenshot: String?) -> URL? {
        guard let screenshot, !screenshot.isEmpty else { return nil }
        if screenshot.hasPrefix("http://") || screenshot.hasPrefix("https://") {
            return URL(string: screenshot)
        }
        var candidates: [URL] = []
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent(screenshot))
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        candidates.append(cwd.appendingPathComponent(screenshot))
        candidates.append(cwd.deletingLastPathComponent().appendingPathComponent(screenshot))
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// A writable place to keep the library when the bundled one cannot be repaired in place.
    private static func writableLibraryDirectory() -> URL? {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Wijeti/Library", isDirectory: true)
    }

    // MARK: - Preview selection

    /// Selects a preset and shows it in the preview pane. Nothing is installed.
    public func select(_ preset: Preset, navigateToGallery: Bool = true, switchInspectorTab: Bool = true) {
        if navigateToGallery {
            switch selectedSection {
            case .allWidgets, .installedWidgets, .category:
                break
            default:
                selectedSection = .allWidgets
            }
        }
        selectedCustomFolder = nil
        selectedWidgetInstanceID = nil
        selectedPreset = preset
        if switchInspectorTab {
            inspectorTab = .widget
            beginPreview()
            presentPreview(preset)
        }
    }

    /// Shows `preset` in the pane, and tells the pane to re-mount its hosted view.
    ///
    /// The preview controller swaps between an `NSView` (web) and an `NSHostingView` (native card),
    /// and between two different native cards. SwiftUI only re-runs `updateNSView` when something
    /// it observes changes, so without this generation bump the previous surface stayed visible —
    /// a web page left over from the last selection, which is how a native preset could "preview"
    /// itself as an unrelated widget.
    private func presentPreview(_ preset: Preset) {
        previewSurfaceGeneration += 1
        previewController.show(preset, from: libraryDirectory)
    }

    /// Clears the last preview outcome before a new request. The failure flag used to survive a
    /// switch, so picking a working widget still showed "Unavailable" until its page loaded —
    /// and forever if it never did.
    private func beginPreview() {
        previewFailed = false
        // `previewReady` is deliberately left alone: once the preview page has loaded, the
        // controller swaps widgets in place and never reports ready again, so clearing it here
        // would replace a working preview with a spinner that never ends.
        previewStatus = previewReady ? "Switching preview…" : "Starting preview…"
    }

    /// First run of the window: seed a preset quietly without stealing the inspector tab away
    /// from `Scene` or starting a loading spinner on launch.
    public func autoSelectIfNeeded() {
        guard selectedPreset == nil, let first = catalog.presets.first else { return }
        select(first, navigateToGallery: false, switchInspectorTab: false)
    }

    /// Re-issues the current selection after a stop (the window was closed).
    public func resumePreview() {
        guard let preset = selectedPreset else { return }
        beginPreview()
        presentPreview(preset)
    }

    /// Re-issues the selection after a failed start, without disturbing the rest of the window.
    public func retryPreview() {
        guard let preset = selectedPreset else { return }
        beginPreview()
        presentPreview(preset)
    }

    public func stopPreview() {
        previewController.stop()
        previewFailed = false
        previewReady = false
        previewStatus = "Preview stopped"
    }

    /// The widget id the preview server derives from the selected preset's entry file
    /// (mirrors `server/src/resolveWidget.js`), used to probe the rendered element.
    public var previewServerWidgetID: String? {
        guard let preset = selectedPreset else { return nil }
        let base = libraryDirectory.appendingPathComponent(preset.id)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: base.path, isDirectory: &isDirectory) else {
            return nil
        }
        let entry = isDirectory.boolValue ? base.appendingPathComponent(preset.entry) : base
        return WidgetImporter.widgetID(for: entry, root: libraryDirectory)
    }

    /// Where the app's settings (and so `Automations.json`) live. Exposed for the Settings
    /// automation panel, which edits the same file the monitor reads.
    public var settingsDirectoryURL: URL { host.settingsDirectoryURL }

    /// Re-reads the bundled catalog and everything that derives from the server's state.
    /// Reserved for the points where the catalog itself can have changed.
    public func reload() {
        // The bundled catalog only changes when the library is opened or refreshed, so toggles
        // and imports must not re-read and re-stat every preset each time.
        if catalog.presets.isEmpty { loadCatalog() }
        refreshInstalledFromHost()
    }

    /// Rebuilds only the parts that come from the running server rather than from disk.
    ///
    /// Cheap enough to run on every state poll — `reload()` also re-reads `Catalog.json` and
    /// stats every preset file, so it is the wrong thing to call from a 1 Hz timer. Nothing
    /// here touches the user's filters or selection, so it never disturbs what is on screen.
    public func refreshInstalledFromHost() {
        userMeta = userStore.load()
        // Map each folder in the widgets directory to the server id prefix it produces, once per
        // refresh, so an installed widget can be tied back to the folder it lives in.
        let directory = host.widgetDirectoryURL
        let folders = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .map { name in
                (name: name, base: WidgetImporter.widgetID(for: directory.appendingPathComponent(name), root: directory))
            }
        let presetIDs = Set(catalog.presets.map(\.id))
        installed = host.widgetIDs.compactMap { id in
            guard directory.appendingPathComponent(id).path != "/" else { return nil }
            let settings = host.settings(for: id)
            let folder = folders
                .filter { id == $0.base || id.hasPrefix($0.base + "-") }
                .max { $0.base.count < $1.base.count }?.name
            let meta = folder.flatMap { userMeta[$0] }
            let custom = folder.map { !presetIDs.contains($0) } ?? true
            return Installed(
                id: id,
                title: meta?.title ?? (folder.map(UserWidgetStore.defaultTitle(forFolder:)) ?? id.replacingOccurrences(of: "-", with: " ")),
                visible: !settings.hidden,
                inBackground: settings.inBackground,
                onAllScreens: settings.showOnAllScreens,
                folder: folder,
                category: meta?.category,
                isCustom: custom
            )
        }
        selection.retain(only: Set(catalog.presets.map(\.id)).union(installed.compactMap(\.folder)))
        installedPresetIDs = Set(
            catalog.presets.map(\.id).filter { widgetInstalled($0) }
        )
        // Seed the recency tracker so "recently installed" is meaningful after a reload.
        let now = Date()
        for id in host.widgetIDs {
            lastSeenAt[id] = lastSeenAt[id] ?? now
        }
    }

    // MARK: - Library

    /// Categories for the filter chip bar (in preferred order).
    public var categories: [String] {
        let bundled = PresetCatalog.preferredOrder.filter { category in catalog.presets.contains { $0.category == category } }
        let custom = Set(customWidgets.compactMap(\.category)).subtracting(bundled).sorted()
        return bundled + custom
    }

    /// How many widgets the gallery lists for a category — the sidebar's counts.
    public func countForCategory(_ category: String) -> Int {
        catalog.presets.filter { $0.category == category }.count
            + customWidgets.filter { ($0.category ?? "Other") == category }.count
    }

    /// Every category a user can file an imported widget under.
    public var assignableCategories: [String] {
        var all = PresetCatalog.preferredOrder
        for category in categories where !all.contains(category) { all.append(category) }
        return all
    }

    /// Installed widgets the user brought themselves, filtered by the current search and category.
    public var customWidgets: [Installed] {
        installed.filter { $0.isCustom }
    }

    public var filteredCustomWidgets: [Installed] {
        let needle = search.lowercased()
        // Imported widgets are installed by definition, so "Free to Add" excludes them.
        guard installFilter != .available else { return [] }
        return customWidgets.filter { widget in
            (selectedCategory == nil || widget.category == selectedCategory)
                && (needle.isEmpty || widget.title.lowercased().contains(needle))
        }
    }

    // MARK: - Bulk management

    public func installedWidget(forKey key: String) -> Installed? {
        installed.first { $0.folder == key }
    }

    public func preset(forKey key: String) -> Preset? {
        catalog.presets.first { $0.id == key }
    }

    /// Everything currently selected, resolved to what it is right now.
    public var selectedPresets: [Preset] { selection.keys.compactMap(preset(forKey:)) }
    public var selectedInstalled: [Installed] { selection.keys.compactMap(installedWidget(forKey:)) }

    public func exitSelectMode() {
        selectMode = false
        selection.clear()
    }

    /// Installs every selected bundled widget that is not installed yet.
    public func bulkInstall() {
        let pending = selectedPresets.filter { !isInstalled($0) }
        guard !pending.isEmpty else {
            status = "Everything selected is already installed."
            return
        }
        install(pending)
    }

    public func bulkSetVisible(_ visible: Bool) {
        let targets = selectedInstalled
        guard !targets.isEmpty else { status = "Install the selected widgets first."; return }
        for widget in targets { host.updateSettings(widget.id) { $0.hidden = !visible } }
        status = "\(visible ? "Showing" : "Hid") \(targets.count) widget\(targets.count == 1 ? "" : "s")."
        reload()
    }

    public func bulkSetInBackground(_ value: Bool) {
        let targets = selectedInstalled
        guard !targets.isEmpty else { status = "Install the selected widgets first."; return }
        for widget in targets { host.updateSettings(widget.id) { $0.inBackground = value } }
        status = "Updated \(targets.count) widget\(targets.count == 1 ? "" : "s")."
        reload()
    }

    public func bulkSetOnAllScreens(_ value: Bool) {
        let targets = selectedInstalled
        guard !targets.isEmpty else { status = "Install the selected widgets first."; return }
        for widget in targets { host.updateSettings(widget.id) { $0.showOnAllScreens = value } }
        status = "Updated \(targets.count) widget\(targets.count == 1 ? "" : "s")."
        reload()
    }

    /// Files imported widgets under one category. Bundled widgets keep the catalog's category.
    public func bulkSetCategory(_ category: String) {
        let trimmed = category.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let custom = selectedInstalled.filter { $0.isCustom && $0.folder != nil }
        let skipped = selection.count - custom.count
        for widget in custom {
            guard let folder = widget.folder else { continue }
            let existing = userMeta[folder]
            try? userStore.set(UserWidgetMeta(title: existing?.title, category: trimmed), for: folder)
        }
        status = skipped > 0
            ? "Set \(custom.count) to \(trimmed); \(skipped) bundled kept their category."
            : "Moved \(custom.count) to \(trimmed)."
        refreshInstalledFromHost()
    }

    public func confirmBulkRemove() {
        let targets = selectedInstalled
        guard !targets.isEmpty else { status = "Nothing selected is installed."; return }
        popupTitle = "Remove \(targets.count) widget\(targets.count == 1 ? "" : "s")?"
        popupMessage = "They will be deleted from your widgets folder and stop running. This cannot be undone."
        popupActionLabel = "Remove"
        popupAction = { [weak self] in self?.bulkRemove(targets) }
        showPopup = true
    }

    private func bulkRemove(_ targets: [Installed]) {
        var removed = 0
        for widget in targets {
            guard let folder = widget.folder, importer.removeWidget(named: folder) != nil else { continue }
            try? userStore.remove(folder: folder)
            removed += 1
        }
        selection.clear()
        selectedCustomFolder = nil
        status = "Removed \(removed) widget\(removed == 1 ? "" : "s")."
        host.reloadWidgets()
        reload()
    }

    // MARK: - Naming and classifying

    public func beginCustomize(_ widget: Installed) {
        guard let folder = widget.folder else { return }
        customizing = CustomizeTarget(folder: folder, title: widget.title, category: widget.category ?? "Other")
    }

    public func saveCustomization(_ target: CustomizeTarget) {
        let title = target.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let category = target.category.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try userStore.set(
                UserWidgetMeta(title: title.isEmpty ? nil : title, category: category.isEmpty ? nil : category),
                for: target.folder
            )
        } catch {
            status = "Couldn’t save the name: \(error.localizedDescription)"
        }
        advanceCustomizeQueue()
        refreshInstalledFromHost()
    }

    public func skipCustomization() {
        advanceCustomizeQueue()
    }

    private func advanceCustomizeQueue() {
        customizing = customizeQueue.isEmpty ? nil : customizeQueue.removeFirst()
    }

    /// All presets, optionally filtered by category and search. Flat list — no section
    /// headers, so the filter chips at the top are the only category UI (no duplication).
    /// Installed presets matching search and filter.
    public var filteredPresets: [Preset] {
        var presets = catalog.presets
        if let selectedCategory {
            presets = presets.filter { $0.category == selectedCategory }
        }
        switch installFilter {
        case .all: break
        case .onDesktop: presets = presets.filter { isInstalled($0) }
        case .available: presets = presets.filter { !isInstalled($0) }
        }
        if !search.isEmpty {
            let needle = search.lowercased()
            presets = presets.filter {
                $0.title.lowercased().contains(needle)
                    || $0.description.lowercased().contains(needle)
                    || $0.id.lowercased().contains(needle)
            }
        }
        return presets.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// Installed widgets ordered by install time, newest first — the order the Installed
    /// section lists them. Widgets first seen in the same reload tie on time, so the title is
    /// the tie-breaker and the order stays deterministic.
    public var recentlyInstalled: [Installed] {
        installed.sorted { left, right in
            let leftAt = installedAt(left)
            let rightAt = installedAt(right)
            if leftAt != rightAt { return leftAt > rightAt }
            return left.title.localizedCaseInsensitiveCompare(right.title) == .orderedAscending
        }
    }

    /// Install time for an installed widget: the folder (or preset id) when it was added, and
    /// the server id seeded on reload for widgets installed before this launch.
    private func installedAt(_ widget: Installed) -> Date {
        let keys = [widget.folder, widget.id].compactMap { $0 }
        return keys.compactMap { lastSeenAt[$0] }.max() ?? .distantPast
    }

    /// Installed presets ordered by install time, newest first.
    public var recentlyInstalledPresets: [Preset] {
        installedPresetIDs.compactMap { id in
            catalog.presets.first(where: { $0.id == id })
        }.sorted { left, right in
            (lastSeenAt[left.id] ?? .distantPast) > (lastSeenAt[right.id] ?? .distantPast)
        }
    }

    /// The running server's entry for a bundled preset. Server ids are derived from the path
    /// (`Clock.widget` → `Clock-widget-index-jsx`), so the preset id has to go through the same
    /// derivation before it can be matched.
    public func installedWidget(for preset: Preset) -> Installed? {
        let base = WidgetImporter.widgetID(
            for: host.widgetDirectoryURL.appendingPathComponent(preset.id),
            root: host.widgetDirectoryURL
        )
        return installed.first { $0.id == base || $0.id.hasPrefix(base + "-index-") }
    }

    public func isInstalled(_ preset: Preset) -> Bool { installedPresetIDs.contains(preset.id) }

    /// Copies a bundled preset into the widget directory and reveals it.
    public func install(_ preset: Preset) {
        let source = libraryDirectory.appendingPathComponent(preset.id)
        guard bundledPresetExists(preset.id) else {
            status = "\(preset.title) is missing from the bundled library."
            return
        }
        do {
            let result = try importer.importWidgets(at: [source])
            if result.installed.isEmpty {
                status = "\(preset.title) is already installed."
            } else {
                status = "Installed \(preset.title)."
                // Newly installed widgets default to visible; make that explicit rather
                // than relying on the server's defaults matching ours.
                for id in result.installed { host.updateSettings(id) { $0.hidden = false } }
                host.reloadWidgets()
                markInstalled(preset)
            }
            for failure in result.failures {
                status = "\(preset.title): \(failure.reason)"
            }
            reload()
        } catch {
            status = "Could not install \(preset.title): \(error.localizedDescription)"
        }
    }

    /// Shows a confirmation popup before installing.
    public func confirmInstall(_ preset: Preset) {
        popupTitle = "Install \(preset.title)?"
        popupMessage = "This will add \"\(preset.title)\" to your desktop widgets.\n\nIt will be visible and shown on all screens by default."
        popupActionLabel = "Install"
        popupAction = { [weak self] in self?.doInstall(preset) }
        showPopup = true
    }

    func doInstall(_ preset: Preset) {
        showPopup = false
        install(preset)
    }

    /// Shows a confirmation popup before removing an installed widget.
    public func confirmRemove(_ widget: Installed) {
        popupTitle = "Remove \(widget.title)?"
        popupMessage = "This will remove \"\(widget.title)\" from your widgets and stop it from running. This cannot be undone."
        popupActionLabel = "Remove"
        popupAction = { [weak self] in self?.doRemove(widget) }
        showPopup = true
    }

    /// Shows a confirmation popup before removing a preset that is already installed.
    public func confirmRemoveInstalled(_ preset: Preset) {
        guard let widget = installedWidget(for: preset) else { return }
        popupTitle = "Remove \(widget.title)?"
        popupMessage = "This will remove \"\(widget.title)\" from your widgets and stop it from running. This cannot be undone."
        popupActionLabel = "Remove"
        popupAction = { [weak self] in self?.doRemove(widget) }
        showPopup = true
    }

    /// Shows a confirmation popup before disabling a widget without deleting it.
    public func confirmDisable(_ widget: Installed) {
        guard !widget.visible else { return }
        popupTitle = "Disable \(widget.title)?"
        popupMessage = "\"\(widget.title)\" will be hidden from your desktop until you turn it back on. It stays installed."
        popupActionLabel = "Disable"
        popupAction = { [weak self] in self?.doDisable(widget) }
        showPopup = true
    }

    private func doDisable(_ widget: Installed) {
        showPopup = false
        setVisible(false, for: widget.id)
    }

    private func doRemove(_ widget: Installed) {
        showPopup = false
        remove(widget)
    }

    /// Installs several presets at once — the "Add the essentials" path.
    public func install(_ presets: [Preset]) {
        var installed = 0
        var failed: [String] = []
        for preset in presets {
            guard bundledPresetExists(preset.id) else {
                failed.append(preset.title)
                continue
            }
            if let result = try? importer.importWidgets(at: [libraryDirectory.appendingPathComponent(preset.id)]),
               !result.installed.isEmpty {
                installed += 1
                for id in result.installed { host.updateSettings(id) { $0.hidden = false } }
            } else {
                failed.append(preset.title)
            }
        }
        status = failed.isEmpty
            ? "Added \(installed) widget\(installed == 1 ? "" : "s")."
            : "Added \(installed); could not add \(failed.joined(separator: ", "))."
        host.reloadWidgets()
        reload()
    }

    // MARK: - Bring your own

    /// Installs whatever the user dropped onto the window — the app's single drop entry point.
    ///
    /// Every shape goes through `WidgetImporter`: a `.widget` folder, a `.zip` (validated and
    /// extracted there), a bare `.jsx` / `.coffee` / `.js`, an `.html` page, or markdown/text.
    /// A rejected file gets a visible, localized message instead of a silent nothing.
    public func importDropped(_ urls: [URL]) {
        guard !urls.isEmpty else {
            status = WijetiL10n.localized(.widgetDropUnsupported)
            return
        }
        status = "Installing…"
        // A .wijeti is a theme, not a widget: it carries scenes plus the widget folders it names.
        let themes = urls.filter { $0.pathExtension.lowercased() == ThemeBundleManifest.fileExtension }
        let widgets = urls.filter { $0.pathExtension.lowercased() != ThemeBundleManifest.fileExtension }
        // Unzipping and copying leave the main thread; the UI messages come back on it.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let themeMessages = self.installThemeBundles(at: themes)
            do {
                let result = try self.importer.importWidgets(at: widgets)
                DispatchQueue.main.async {
                    self.finishImport(result)
                    if !themeMessages.isEmpty {
                        self.status = ([self.status] + themeMessages)
                            .filter { !$0.isEmpty }
                            .joined(separator: " · ")
                        self.reload()
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.status = "\(WijetiL10n.localized(.widgetDropImportFailed)): \(error.localizedDescription)"
                    if !themeMessages.isEmpty {
                        self.status += " · " + themeMessages.joined(separator: " · ")
                    }
                }
            }
        }
    }

    /// Installs a dropped `.wijeti` theme: unpack with the same validated extractor widgets use,
    /// install the widget folders it names through the same importer, and save its scenes next to
    /// the user's own. Returns one message per bundle for the status line.
    func installThemeBundles(at urls: [URL]) -> [String] {
        guard !urls.isEmpty else { return [] }
        var messages: [String] = []
        for url in urls {
            let scratch = FileManager.default.temporaryDirectory
                .appendingPathComponent("wijeti-theme-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: scratch) }
            do {
                let extracted = try WidgetArchive().extract(url, into: scratch)
                guard let root = ThemeBundle.bundleRoot(scratch: scratch, extracted: extracted) else {
                    throw ThemeBundleError.missingManifest
                }
                let manifest = try ThemeBundle.readManifest(from: root)

                let folders = manifest.widgets
                    .map { root.appendingPathComponent($0) }
                    .filter { FileManager.default.fileExists(atPath: $0.path) }
                let result = try importer.importWidgets(at: folders)
                for scene in manifest.scenes { try scenePresetStore.saveCustom(scene) }
                let installedIDs = result.installed
                let skippedCount = result.skipped.count
                // File work happens off the main thread, but HostApp state and SwiftUI's
                // published scene list must change on it; mutating them on a background queue
                // crashed the app during a theme import with widgets.
                let apply: () -> Void = { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        for id in installedIDs { self.host.updateSettings(id) { $0.hidden = false } }
                        self.scenePresets = self.scenePresetStore.allPresets()
                        self.reload()
                    }
                }
                if Thread.isMainThread {
                    apply()
                } else {
                    DispatchQueue.main.sync(execute: apply)
                }

                messages.append(
                    "Imported “\(manifest.name)” — \(manifest.scenes.count) scene(s), \(result.installed.count) widget(s)"
                )
                NSLog("theme: imported %@ (%d scenes, %d widgets, %d skipped)",
                      manifest.name, manifest.scenes.count, result.installed.count,
                      skippedCount)
            } catch {
                messages.append("Theme \(url.lastPathComponent): \(error.localizedDescription)")
                NSLog("theme: %@ failed — %@", url.lastPathComponent, error.localizedDescription)
            }
        }
        return messages
    }

    private func finishImport(_ result: WidgetImporter.Result) {
        var parts: [String] = []
        if !result.installed.isEmpty {
            parts.append("\(WijetiL10n.localized(.widgetDropInstalled)) \(result.installed.count)")
            for id in result.installed { host.updateSettings(id) { $0.hidden = false } }
        }
        if !result.skipped.isEmpty {
            parts.append("\(WijetiL10n.localized(.widgetDropAlreadyInstalled)): \(result.skipped.joined(separator: ", "))")
        }
        for failure in result.failures {
            parts.append("\(WijetiL10n.localized(.widgetDropImportFailed)): \(failure.url.lastPathComponent) — \(failure.reason)")
        }
        status = parts.isEmpty ? WijetiL10n.localized(.widgetDropImportFailed) : parts.joined(separator: " · ")
        // The packaged drop run greps this line to prove what the drop path did.
        NSLog("import: %@", status)
        guard !result.installed.isEmpty else { return }
        host.reloadWidgets()
        reload()
        // Offer to name and classify what just arrived, one sheet at a time.
        customizeQueue = result.installedFolders.map {
            CustomizeTarget(folder: $0, title: UserWidgetStore.defaultTitle(forFolder: $0), category: "Other")
        }
        if !customizeQueue.isEmpty { advanceCustomizeQueue() }
    }

    /// Opens a panel so the user can pick a folder or a bare widget file.
    public func chooseFilesToImport() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")
        panel.prompt = "Add"
        panel.message = "Choose widgets to add: a .zip, a folder, or a .jsx / .coffee / .js / .html file."
        guard panel.runModal() == .OK else { return }
        importDropped(panel.urls)
    }

    // MARK: - Installed widgets

    // MARK: - Desktop layout

    public var isEditingLayout: Bool { host.isEditingLayout }
    public var allWidgetsLocked: Bool { host.allWidgetsLocked }

    /// Surfaced in the widget inspector next to Edit Code, and in the menu bar.
    public var areWidgetsInteractive: Bool { host.areWidgetsInteractive }
    public func setWidgetsInteractive(_ enabled: Bool) { host.setWidgetsInteractive(enabled) }

    public func toggleLayoutEditing() { host.toggleLayoutEditing() }
    public func toggleLockAllWidgets() { host.toggleLockAllWidgets() }

    /// The widget's authored geometry on the main display, or nil when it still uses the
    /// deterministic default layout.
    public func geometry(for widgetID: String) -> WidgetGeometry? {
        guard let screen = NSScreen.main else { return nil }
        return host.coordinator.geometry(for: widgetID, on: screen)
    }

    public func applyGeometry(_ geometry: WidgetGeometry, for widgetID: String) {
        guard let screen = NSScreen.main else { return }
        host.coordinator.applyGeometry(geometry, for: widgetID, on: screen)
        status = "Placed \(widgetID) at \(Int(geometry.x)), \(Int(geometry.y))"
    }

    public func resetGeometry(for widgetID: String) {
        guard let screen = NSScreen.main else { return }
        host.coordinator.resetGeometry(for: widgetID, on: screen)
        status = "Reset \(widgetID) to its default position"
    }

    public func resetAllWidgetLayouts() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        for widget in installed {
            host.coordinator.resetGeometry(for: widget.id, on: screen)
        }
        host.coordinator.refresh()
        status = "Reset widget layouts to defaults."
    }

    public func centerOnScreen(_ widgetID: String) {
        guard let screen = NSScreen.main else { return }
        let area = screen.visibleFrame
        let current = host.coordinator.geometry(for: widgetID, on: screen)
            ?? WidgetGeometry(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        var centered = current
        centered.x = (area.width - current.width) / 2
        centered.y = (area.height - current.height) / 2
        host.coordinator.applyGeometry(centered, for: widgetID, on: screen)
        status = "Centered \(widgetID)"
    }

    public func setVisible(_ visible: Bool, for id: String) {
        host.updateSettings(id) { $0.hidden = !visible }
        reload()
    }

    public func setInBackground(_ value: Bool, for id: String) {
        host.updateSettings(id) { $0.inBackground = value }
        reload()
    }

    /// How many installed widgets are currently visible — drives the section badge.
    public var visibleCount: Int {
        installed.filter(\.visible).count
    }

    /// Makes every installed widget visible now. A thin wrapper over `HostApp` so the menu
    /// bar, the library and AppleScript all share one implementation of the loop.
    public func enableAllVisibleNow() {
        host.enableAllVisibleNow()
        reload()
    }

    /// Hides every installed widget now.
    public func disableAllNow() {
        host.disableAllNow()
        reload()
    }

    public func setOnAllScreens(_ value: Bool, for id: String) {
        host.updateSettings(id) { $0.showOnAllScreens = value }
        reload()
    }

    // MARK: - Source on disk

    /// The preset's folder, or its bare `.jsx` file when the preset is a single file.
    public func sourceRoot(for preset: Preset) -> URL {
        libraryDirectory.appendingPathComponent(preset.id)
    }

    /// The file an editor should open: the entry file inside a widget folder, or the preset
    /// file itself for a bare `.jsx`.
    public func sourceFile(for preset: Preset) -> URL {
        let base = sourceRoot(for: preset)
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: base.path, isDirectory: &isDirectory)
        guard exists, isDirectory.boolValue, !preset.entry.isEmpty else { return base }
        return base.appendingPathComponent(preset.entry)
    }

    /// Shows a bundled widget's source in Finder.
    public func revealSource(for preset: Preset) {
        let url = sourceRoot(for: preset)
        guard FileManager.default.fileExists(atPath: url.path) else {
            status = "\(preset.title) is no longer on disk."
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Opens an installed widget's entry file in whatever the user has set as their editor.
    ///
    /// Community widgets are installed as ordinary folders, so this is the same path a
    /// hand-written widget takes: find `index.jsx` / `index.coffee` / a single code file and open
    /// it. Falling back to Reveal keeps the action useful when no editor is configured.
    public func editSource(for widget: Installed) {
        guard let folder = widget.folder, !folder.isEmpty else {
            status = "Could not locate \(widget.title) on disk."
            return
        }
        let directory = host.widgetDirectoryURL.appendingPathComponent(folder)
        guard let entry = WidgetSourceFile.entry(in: directory) else {
            status = "\(widget.title) has no editable source file."
            NSWorkspace.shared.activateFileViewerSelecting([directory])
            return
        }
        guard let editor = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else {
            status = "No text editor was found. Use Reveal to open the file in your editor."
            return
        }
        NSWorkspace.shared.open([entry], withApplicationAt: editor, configuration: .init()) { [weak self] _, error in
            DispatchQueue.main.async {
                self?.status = error.map { $0.localizedDescription } ?? "Editing \(entry.lastPathComponent)."
            }
        }
    }

    /// Opens a bundled widget's entry file in whatever the user has set as their editor.
    ///
    /// A stock macOS has no handler for `.jsx`, so failing here is a normal outcome and is
    /// reported rather than swallowed.
    public func openSource(for preset: Preset) {
        let target = WidgetSourceFile.entry(in: sourceRoot(for: preset)) ?? sourceFile(for: preset)
        guard FileManager.default.fileExists(atPath: target.path) else {
            status = "\(preset.title) is no longer on disk."
            return
        }
        if !NSWorkspace.shared.open(target) {
            status = "Nothing is set to open \(target.lastPathComponent) — use Reveal and pick an app."
        }
    }

    /// Shows an installed widget in Finder.
    public func revealOnDisk(_ widget: Installed) {
        guard let folder = widget.folder, !folder.isEmpty else {
            status = "Could not locate \(widget.title) on disk."
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([
            host.widgetDirectoryURL.appendingPathComponent(folder)
        ])
    }

    public func remove(_ widget: Installed) {
        guard let folder = widget.folder, !folder.isEmpty else {
            status = "Could not locate \(widget.title) on disk."
            return
        }
        guard importer.removeWidget(named: folder) != nil else {
            status = "Could not remove \(widget.title)."
            return
        }
        try? userStore.remove(folder: folder)
        if selectedCustomFolder == folder { selectedCustomFolder = nil }
        status = "Removed \(widget.title)."
        host.reloadWidgets()
        reload()
    }

    public func markInstalled(_ preset: Preset) {
        lastSeenAt[preset.id] = Date()
    }

    public func refreshAll() {
        host.refreshWidgets()
        status = "Refreshed."
    }

    // MARK: - Helpers

    /// True when the bundled preset exists in the presets directory (library source).
    private func bundledPresetExists(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: libraryDirectory.appendingPathComponent(id).path)
    }

    /// True when a widget is already installed (lives in the widget directory).
    private func widgetInstalled(_ id: String) -> Bool {
        FileManager.default.fileExists(
            atPath: host.widgetDirectoryURL.appendingPathComponent(id).path
        )
    }
}
