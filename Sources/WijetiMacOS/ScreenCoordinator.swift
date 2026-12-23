import AppKit
import WijetiCore

/// Which desktop layer a window sits in.
///
/// The widget client reads screen and layer straight out of its own URL
/// (`/<screen>/<layer>`, see `client.coffee` and `render.js`), then renders only the
/// widgets whose `inBackground` setting matches that layer and that are visible on that
/// screen. So the host owns exactly two windows per screen and lets the client decide what
/// goes in them — the same arrangement as `UBWindowsController`.
public enum WidgetLayer: String, CaseIterable, Sendable {
    case background
    case foreground

    public var windowType: DesktopWindowType {
        switch self {
        case .background: return .background
        case .foreground: return .foreground
        }
    }
}

public final class ScreenCoordinator {
    public struct WidgetWindow {
        public let screen: Int
        public let layer: WidgetLayer
        public let window: DesktopWindow
        let controller: WidgetWebViewController

        /// Renders the widget web view to an image — the automated proof that a widget
        /// actually painted, without needing Screen Recording permission.
        public func snapshot(completion: @escaping (NSImage?) -> Void) {
            controller.snapshot(completion: completion)
        }
    }

    private let argvPath: String
    private let authToken: String?
    private let openExternal: (URL) -> Void
    private let bridge = BridgeHost()
    private let defaults: UserDefaults
    private var windows: [String: WidgetWindow] = [:]
    private var lastPort: Int?
    /// Signature of the last applied *work areas* (not raw screen frames), so a state poll that
    /// changes nothing can be ignored — and so a dock that moves or a policy that flips is a
    /// change even though the display geometry stayed put. See `apply(port:)`.
    private var lastLayout: [CGRect] = []
    private var lastPortApplied: Int?
    /// The last state poll, so a layer can be re-planned when the widget set changes.
    private var lastState: WidgetStateResponse?
    /// One native canvas per screen/layer that is drawn natively, keyed like `windows`.
    private var nativeCanvases: [String: (window: DesktopWindow, controller: NativeWidgetCanvasController)] = [:]
    private var screenObserver: NSObjectProtocol?
    /// Both placement policies, re-read on every pass so a Settings change lands within a second.
    private var placement = WidgetPlacementPreferences()
    /// KatiKati's published dock geometry — the half of the work area Wijeti cannot measure itself.
    private var dockBands: [DockBand] = []
    private var clearanceBands: [ClearanceBand] = []
    private var lastNativePolicy = ""
    private var lastPublishedWidgets = ""
    /// The overlap the user was last told about, so a 1 Hz poll does not repeat the same toast.
    private var lastOverlapSignature = ""
    /// Web widgets draw inside their page, so their frames are only knowable by asking it. Polled
    /// at a slow rate (a warning does not need to be instant) and used by the dock/overlap check.
    private var warnedWebFrames: [String: [(id: String, rect: CGRect)]] = [:]
    private var lastWebFramePoll = Date.distantPast
    private var pollingWebFrames = false
    private var webFramePollGeneration = 0
    private var pendingWebFramePolls = 0
    /// Per-display geometry authored in Edit Desktop Layout.
    private let layoutStore: WidgetLayoutStore
    /// One-step undo for the last Auto-Arrange pass.
    private var arrangeUndo: WidgetArrangementUndo?
    private struct ArrangeOutcome {
        var changed: Bool
        var unresolved: [String]
    }
    private var editors: [String: WidgetLayoutEditorController] = [:]
    private var editorHUD: WidgetLayoutEditorHUDController?
    private var appActivationObserver: NSObjectProtocol?
    private var editingLayout = false
    /// Last DOM rectangles reported by each web layer, keyed `screen-layer`.
    private var webFrameCache: [String: [String: CGRect]] = [:]
    /// Signature of the last geometry pushed into each web layer, so the 1 Hz poll does not
    /// re-run JavaScript that changes nothing.
    private var lastWebGeometrySignature = ""
    /// Called when the editor's Hide button is used; HostApp owns the settings message.
    public var onHideWidget: ((String) -> Void)?
    public var onEditingLayoutChange: ((Bool) -> Void)?
    public var onRequestAddWidgetFromEditor: (() -> Void)?
    public var onRequestAutoArrangeFromEditor: (() -> Void)?

    var isDepthSceneActiveOnDisplay: (String) -> Bool = { _ in false }
    /// The host supplies the painted Depth clock's band; native cards are placed clear of it.
    var clockExclusion: ((String, NativeWidgetSize) -> NativeWidgetExclusion?)?
    var isMusicDockVisibleOnDisplay: (String) -> Bool = { _ in false }
    var onSelectInstance: ((String) -> Void)?

    @MainActor
    var editableInstances: [WidgetInstance] {
        let ids = Set(nativeCanvases.values.flatMap { $0.controller.placements.map(\.id) })
        let visibleSources = Set(nativeCanvases.values.flatMap { $0.controller.sourceWidgetIDs })
        return layoutStore.document.instances.values
            .filter { ids.contains($0.id) || ($0.isHidden == true && visibleSources.contains($0.sourceWidgetID)) }
            .sorted { $0.id < $1.id }
    }

    @MainActor
    func saveInstance(_ instance: WidgetInstance) -> Bool {
        guard layoutStore.saveInstance(instance) else { return false }
        if let state = lastState { applyNative(state: state) }
        return true
    }

    @MainActor
    func selectInstance(_ id: String) {
        for editor in editors.values { editor.select(id: id) }
    }

    /// Whether a Depth Scene is on, so the clock band and the Music Dock band are protected.
    public var isDepthSceneActive: () -> Bool = { false }
    /// Whether the frosted Music Dock is visible; it owns the `nowPlaying` role when it is.
    public var isMusicDockVisible: () -> Bool = { false }
    /// Whether the Vinyl turntable is up. It owns `nowPlaying` too, and unlike the dock it can be
    /// the only media surface while the dock is ordered out.
    public var isVinylActive: () -> Bool = { false }

    /// Widgets the role policy already hid this session, so a re-shown widget is not fought.
    private var autoHiddenWidgets: Set<String> = []
    private var hasAutoSolved = false
    private static let onboardingRetiredKey = "com.wijeti.widgets.autoRetiredOnboarding"
    /// Additional non-editable desktop elements that layout-editor drags snap magnetically
    /// against, keyed by display UUID.
    public var externalSnapFramesProvider: ((String) -> [CGRect])?
    /// Scene modules (clock, date, weather, battery, calendar, music) that join the same editor.
    public var depthModuleItemsProvider: ((String, CGRect) -> [WidgetLayoutEditorController.Item])?
    /// Called after the editor changes a scene module's saved geometry.
    public var onDepthModuleGeometryChange: ((String, WidgetGeometry, String, CGRect) -> Void)?
    /// Called when the displays' work areas change (dock bands, display layout) so the Depth
    /// layers can re-resolve their module frames and companion windows against the new safe area.
    public var onWorkAreasChanged: (() -> Void)?
    /// Called when the editor hides a scene module.
    public var onDepthModuleHide: ((String, String) -> Void)?

    public var isEditingLayout: Bool { editingLayout }

    public init(argvPath: String, authToken: String? = nil, openExternal: @escaping (URL) -> Void,
                defaults: UserDefaults = AppDefaults.current,
                layoutStore: WidgetLayoutStore = WidgetLayoutStore()) {
        self.argvPath = argvPath
        self.authToken = authToken
        self.openExternal = openExternal
        self.defaults = defaults
        self.layoutStore = layoutStore
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let port = self.lastPort else { return }
                self.reanchorLayouts()
                self.apply(port: port)
                self.refreshEditors()
            }
        }
        MainActor.assumeIsolated { installModifierDragMonitors() }
    }

    deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        // The bag removes the event monitors when it is released with the coordinator.
        _ = dragMonitors
    }

    public func apply(state: WidgetStateResponse, port: Int) {
        lastPort = port
        lastState = state
        apply(port: port)
        MainActor.assumeIsolated {
            applyNative(state: state)
            enforceRolePolicy(state: state)
        }
    }

    // MARK: - Work area

    /// Reads the policy and the dock bands from their owners: UserDefaults and the bridge file.
    private func reloadPlacementInputs() {
        placement = WidgetPlacementPreferences.load(defaults: defaults)
        let state = bridge.katiKatiState
        dockBands = state?.dockBands ?? []
        clearanceBands = state?.clearanceBands ?? []
    }

    /// The part of the display widgets may use.
    ///
    /// `visibleFrame` already excludes the menu bar and the system Dock. KatiKati's dock band is
    /// subtracted per edge (capped by `DesktopSafeArea`), and a 20 pt margin remains on every
    /// side. Cards keep their size inside this rectangle; nothing is scaled to fit it.
    private func workArea(for screen: NSScreen) -> CGRect {
        DesktopSafeArea.area(visible: screen.visibleFrame, dockBands: dockBands,
                             clearanceBands: clearanceBands)
    }

    /// Work area for a display UUID, used by the Depth module layer so every surface agrees.
    @MainActor
    func workArea(forDisplayUUID uuid: String) -> CGRect? {
        NSScreen.screens.first { ScreenIdentity.uuid(for: $0) == uuid }.map(workArea(for:))
    }

    /// Saved geometry for a scene module.
    @MainActor
    func depthModuleGeometry(id: String, display uuid: String) -> WidgetGeometry? {
        layoutStore.geometry(for: id, display: uuid)
    }

    /// Saves a direct scene-module drag/resize and refreshes the editor if it is open.
    @MainActor
    func applyDepthModuleGeometry(_ geometry: WidgetGeometry, for id: String,
                                  display uuid: String, area: CGRect) {
        let displayFrame = NSScreen.screens.first { ScreenIdentity.uuid(for: $0) == uuid }?.frame ?? area
        layoutStore.set(clampedModuleGeometry(geometry, id: id, area: area), for: id,
                        display: uuid, displayFrame: displayFrame)
        refreshEditors()
    }

    /// Mirrors the global Music lock toggle into saved per-display geometry so the editor and
    /// direct drag agree, and displays without saved geometry inherit the same setting.
    @MainActor
    func applyMusicLock(_ locked: Bool) {
        for screen in NSScreen.screens {
            let uuid = ScreenIdentity.uuid(for: screen)
            let id = DepthModuleKind.music.moduleID
            guard var geometry = layoutStore.geometry(for: id, display: uuid) else { continue }
            geometry.isLocked = locked
            layoutStore.set(geometry, for: id, display: uuid, displayFrame: screen.frame)
        }
        refreshEditors()
    }

    private func clampedModuleGeometry(_ geometry: WidgetGeometry, id: String, area: CGRect) -> WidgetGeometry {
        guard let kind = DepthModuleKind.kind(forModuleID: id), area.width > 1, area.height > 1 else {
            return geometry
        }
        return geometry.clamped(
            to: CGRect(origin: .zero, size: area.size),
            minimumSize: DepthModuleLayout.minimumSize(for: kind)
        )
    }

    /// Clears every scene module frame for one display, or all displays when nil.
    @MainActor
    func resetDepthModuleGeometry(displayUUID: String?) {
        var uuids = Set(NSScreen.screens.map { ScreenIdentity.uuid(for: $0) })
        if displayUUID == nil {
            uuids.formUnion(layoutStore.document.displays.keys)
        }
        for uuid in uuids where displayUUID == nil || displayUUID == uuid {
            for kind in DepthModuleKind.allCases {
                layoutStore.remove(kind.moduleID, display: uuid)
            }
        }
        refreshEditors()
    }

    /// KatiKati desktop folder boxes converted from Cocoa screen points into this display's
    /// canvas-local top-left coordinates, ready for `NativeWidgetLayout` and `WidgetLayoutSolver`.
    private func desktopBoxZonesLocal(for screen: NSScreen, area: CGRect) -> [CGRect] {
        DesktopSafeArea.desktopBoxObstaclesLocal(clearanceBands, screenFrame: screen.frame, safeArea: area)
    }

    /// Every obstacle a widget must avoid on this display (folder boxes plus depth zones), in
    /// canvas-local top-left coordinates. Native cards, web/JSX cards and auto-arrange all use it.
    @MainActor
    private func clearanceZones(for screen: NSScreen, area: CGRect) -> [CGRect] {
        let uuid = ScreenIdentity.uuid(for: screen)
        return DesktopSafeArea.clearanceObstacles(
            safeArea: area,
            screenFrame: screen.frame,
            clearanceBands: clearanceBands,
            depthActive: isDepthSceneActiveOnDisplay(uuid)
        )
    }


    /// The height of the tallest visible dock band on this display, for the log line.
    private func dockHeight(for screen: NSScreen) -> Double {
        dockBands
            .filter { !$0.autoHide && $0.rect.intersects(BridgeRect(screen.frame)) }
            .map { $0.rect.height }
            .max() ?? 0
    }

    private var dockBandsSignature: String {
        dockBands.map { band in
            "\(band.displayUUID):\(band.rect.x),\(band.rect.y),\(band.rect.width),"
                + "\(band.rect.height),\(band.autoHide)"
        }.joined(separator: ";")
    }

    /// Per screen: each display can sit next to a different dock, or none at all.
    private func geometrySummary(for screen: NSScreen) -> String {
        return "dock=\(Int(dockHeight(for: screen)))pt reserved "
            + "overlap=\(placement.overlap.rawValue) "
            + "bands=\(dockBands.count)"
    }

    /// Decides who owns each screen/layer this second.
    ///
    /// A layer whose widgets all have a native renderer is drawn by `NativeWidgetCanvasController`
    /// and its web window is closed, so nothing is drawn twice. A layer holding a user-imported
    /// JSX widget keeps the web page and logs which id forced that.
    @MainActor
    private func applyNative(state: WidgetStateResponse) {
        let screens = NSScreen.screens
        var wanted: [String: (window: DesktopWindow, controller: NativeWidgetCanvasController)] = [:]
        var webOwned: Set<String> = []
        let clearanceSignature = clearanceBands.map { band in
            "\(band.surface.rawValue):\(band.rect.x),\(band.rect.y),\(band.rect.width),\(band.rect.height),\(band.autoHide)"
        }.joined(separator: ";")
        let policySignature = "\(placement.overlap.rawValue)|\(dockBandsSignature)|\(clearanceSignature)"
        let policyChanged = policySignature != lastNativePolicy
        lastNativePolicy = policySignature

        for (index, screen) in screens.enumerated() {
            let screenID = index + 1
            let uuid = ScreenIdentity.uuid(for: screen)
            var singleRoles: Set<NativeWidgetKind> = []
            for layer in WidgetLayer.allCases {
                let key = "\(screenID)-\(layer.rawValue)"
                let name = WidgetLayerName(rawValue: layer.rawValue) ?? .foreground
                let plan = NativeRenderPlan.instancePlan(
                    widgets: state.widgets.values.map { (id: $0.id, path: $0.filePath) },
                    settings: { state.settings(for: $0) },
                    screen: screenID,
                    layer: name
                )
                var nativeSources: [WidgetInstance] = []
                var pageReason: String?
                var hiddenInPage: Set<String> = []
                switch plan {
                case .native(let sources):
                    nativeSources = sources
                case .mixed(let sources, let web):
                    nativeSources = sources
                    hiddenInPage = Set(sources.map(\.sourceWidgetID))
                    pageReason = web.joined(separator: ", ")
                case .web(let reason):
                    pageReason = reason
                case .empty:
                    break
                }
                // Keep the page from drawing the widgets the native canvas already owns; the
                // layer window stays mounted for the widgets that still need it.
                windows[key]?.controller.setNativeOwnedWidgets(hiddenInPage)
                guard !nativeSources.isEmpty else {
                    if let pageReason {
                        NSLog("native: layer %@ stays on the web page (%@ has no native renderer)", key, pageReason)
                    }
                    continue
                }
                    let instances = nativeSources.flatMap { source -> [WidgetInstance] in
                        self.layoutStore.register(source)
                        return self.layoutStore.document.instances.values
                            .filter { $0.sourceWidgetID == source.sourceWidgetID && $0.isHidden != true }
                            .sorted { first, second in
                                if first.id == source.id { return second.id != source.id }
                                if second.id == source.id { return false }
                                return first.id < second.id
                            }
                    }.filter { instance in
                        switch instance.kind {
                        case .digitalClock:
                            return !self.isDepthSceneActiveOnDisplay(uuid) && singleRoles.insert(instance.kind).inserted
                        case .nowPlaying:
                            return !self.isVinylActive()
                                && !self.isMusicDockVisibleOnDisplay(uuid)
                                && singleRoles.insert(instance.kind).inserted
                        default:
                            return true
                        }
                    }
                    if pageReason == nil { webOwned.insert(key) }
                    let area = workArea(for: screen)
                    let canvas = NativeWidgetSize(width: Double(area.width), height: Double(area.height))
                    let clock = clockExclusion?(uuid, canvas)
                    let boxZones = desktopBoxZonesLocal(for: screen, area: area)
                    if let existing = nativeCanvases[key] {
                        let moved = existing.window.frame != area
                        if moved {
                            existing.window.setFrame(area, display: true)
                            existing.controller.view.frame = CGRect(origin: .zero, size: area.size)
                        }
                        if moved || existing.controller.instances != instances
                            || existing.controller.sourceWidgetIDs != Set(nativeSources.map(\.sourceWidgetID)) || policyChanged
                            || existing.controller.avoidance != clock
                            || existing.controller.avoidanceZones != boxZones {
                            existing.controller.present(
                                instances, sourceWidgetIDs: Set(nativeSources.map(\.sourceWidgetID)),
                                canvas: canvas, overlap: placement.overlap, geometries: geometries(for: instances.map(\.id), display: uuid),
                                avoiding: clock, avoidingZones: boxZones
                            )
                            NSLog("native: relaid layer %@ work=%dx%d window=%dx%d %@", key,
                                  Int(area.width), Int(area.height),
                                  Int(existing.window.frame.width), Int(existing.window.frame.height),
                                  geometrySummary(for: screen))
                        }
                        wanted[key] = existing
                        continue
                    }
                    let window = DesktopWindow(frame: area)
                    window.apply(type: layer.windowType)
                    window.ignoresMouseEvents = !areWidgetsInteractive
                    let controller = NativeWidgetCanvasController()
                    controller.view.autoresizingMask = [.width, .height]
                    controller.view.frame = CGRect(origin: .zero, size: area.size)
                    controller.present(instances, sourceWidgetIDs: Set(nativeSources.map(\.sourceWidgetID)),
                                       canvas: canvas, overlap: placement.overlap, geometries: geometries(for: instances.map(\.id), display: uuid),
                                       avoiding: clock, avoidingZones: boxZones)
                    controller.onFloatingFrame = { [weak window] in window?.frame }
                    controller.updateFloatingWindow()
                    window.contentView = controller.view
                    window.ignoresMouseEvents = !areWidgetsInteractive
                    window.orderFrontRegardless()
                    controller.refreshPermissionOverlays()
                    wanted[key] = (window, controller)
                    NSLog("native: mounted layer %@ work=%dx%d window=%dx%d %@ canvas=%@", key,
                          Int(area.width), Int(area.height),
                          Int(window.frame.width), Int(window.frame.height),
                          geometrySummary(for: screen), controller.summary)
                    if let pageReason {
                        NSLog("native: layer %@ keeps its web page for %@ while drawing %@ natively",
                              key, pageReason, nativeSources.map(\.sourceWidgetID).joined(separator: ","))
                    }
            }
        }

        // Retire native canvases that are no longer wanted.
        for (key, entry) in nativeCanvases where wanted[key] == nil {
            entry.controller.stop()
            entry.window.orderOut(nil)
            entry.window.close()
        }
        nativeCanvases = wanted
        applyCalmAlpha()

        // A natively drawn layer must not keep its web window: two renderers would draw the same
        // widget. Web windows for mixed layers stay exactly as `apply(port:)` left them.
        for key in webOwned {
            guard let entry = windows[key] else { continue }
            entry.controller.shutdown()
            entry.window.orderOut(nil)
            entry.window.close()
            windows[key] = nil
        }

        publishWidgets()
        refreshWebFramesForWarnings()
        warnAboutOverlaps()
        applyStoredWebGeometries()
        refreshEditors()
    }

    /// Persisted geometry for one web layer, moved clear of folder boxes/depth zones before it
    /// reaches JavaScript. Unlocked cards are adjusted with the same rail solver as auto-arrange;
    /// locked cards keep their pinned frame. Changed frames are persisted so the next poll is a
    /// no-op.
    @MainActor
    private func clearedWebGeometries(
        state: WidgetStateResponse,
        screenIndex: Int,
        screen: NSScreen,
        layer: WidgetLayer,
        area: CGRect
    ) -> [String: WidgetGeometry] {
        let uuid = ScreenIdentity.uuid(for: screen)
        let local = CGRect(origin: .zero, size: area.size)
        let zones = clearanceZones(for: screen, area: area)
        var result: [String: WidgetGeometry] = [:]
        for id in webWidgetIDs(state: state, screen: screenIndex, layer: layer) {
            guard var geometry = layoutStore.geometry(for: id, display: uuid) else { continue }
            if !zones.isEmpty {
                let adjusted = WidgetLayoutSolver.resolvePreferred(
                    id: id,
                    proposed: geometry.frame,
                    in: local,
                    avoiding: zones,
                    isLocked: geometry.isLocked
                )
                if adjusted != geometry.frame {
                    geometry.x = adjusted.minX
                    geometry.y = adjusted.minY
                    geometry.width = adjusted.width
                    geometry.height = adjusted.height
                    layoutStore.set(geometry, for: id, display: uuid, displayFrame: screen.frame)
                }
            }
            result[id] = geometry
        }
        return result
    }

    /// Pushes persisted geometry into imported web widgets. Runs when the signature changes,
    /// not on every poll, because each call crosses into JavaScript.
    @MainActor
    private func applyStoredWebGeometries() {
        guard let state = lastState else { return }
        var signature = ""
        var pending: [(WidgetWindow, [String: WidgetGeometry])] = []
        for (index, screen) in NSScreen.screens.enumerated() {
            let area = workArea(for: screen)
            for layer in WidgetLayer.allCases {
                let key = "\(index + 1)-\(layer.rawValue)"
                guard let web = windows[key] else { continue }
                let geometries = clearedWebGeometries(
                    state: state, screenIndex: index + 1, screen: screen, layer: layer, area: area
                )
                guard !geometries.isEmpty else { continue }
                pending.append((web, geometries))
                for (id, geometry) in geometries.sorted(by: { $0.key < $1.key }) {
                    signature += "\(key):\(id):\(geometry.x),\(geometry.y),"
                        + "\(geometry.width),\(geometry.height),\(geometry.contentScale);"
                }
            }
        }
        guard signature != lastWebGeometrySignature else { return }
        lastWebGeometrySignature = signature
        for (web, geometries) in pending {
            web.controller.apply(geometries: geometries)
        }
    }

    @MainActor
    private func applyStoredWebGeometry(screen screenIndex: Int, layer: WidgetLayer) {
        guard let state = lastState, screenIndex >= 1,
              screenIndex <= NSScreen.screens.count else { return }
        let screen = NSScreen.screens[screenIndex - 1]
        let key = "\(screenIndex)-\(layer.rawValue)"
        guard let web = windows[key] else { return }
        let geometries = clearedWebGeometries(
            state: state, screenIndex: screenIndex, screen: screen, layer: layer,
            area: workArea(for: screen)
        )
        if !geometries.isEmpty { web.controller.apply(geometries: geometries) }
    }

    /// Stored geometry for exactly the kinds on a canvas, keyed by kind id.
    private func geometries(for ids: [String], display: String) -> [String: WidgetGeometry] {
        var result: [String: WidgetGeometry] = [:]
        for id in ids {
            if let geometry = layoutStore.geometry(for: id, display: display) {
                result[id] = geometry
            }
        }
        return result
    }

    /// Resolves the two duplicate surfaces the desktop can show at once.
    @MainActor
    private func enforceRolePolicy(state: WidgetStateResponse) {
        let screens = state.screens.isEmpty ? [1] : state.screens
        let visible = state.widgets.compactMap { id, descriptor -> RolePolicyWidget? in
            let settings = state.settings(for: id)
            guard screens.contains(where: { settings.isVisible(onScreen: $0) }) else { return nil }
            return RolePolicyWidget(
                id: id,
                role: WidgetRoleResolver.role(widgetID: id, filePath: descriptor.filePath)
            )
        }
        let decisions = WidgetRolePolicy.decisions(
            visible: visible,
            depthActive: isDepthSceneActive(),
            musicDockVisible: isMusicDockVisible(),
            onboardingRetired: defaults.bool(forKey: Self.onboardingRetiredKey),
            vinylActive: isVinylActive()
        )
        for decision in decisions where !autoHiddenWidgets.contains(decision.id) {
            autoHiddenWidgets.insert(decision.id)
            if decision.role == .onboarding {
                defaults.set(true, forKey: Self.onboardingRetiredKey)
            }
            NSLog("role policy: hiding %@ — %@", decision.id, decision.reason)
            onHideWidget?(decision.id)
        }
    }

    /// Solves once after the web pages have actually painted.
    ///
    /// The first frame report can arrive while a page is still laying out and report a 73×35
    /// stub; persisting that as geometry made the card tiny and the collision look solved. Wait
    /// for plausible sizes, and give up after a bounded number of polls rather than retrying
    /// forever on a page that never reports.
    @MainActor
    private func autoSolveIfNeeded() {
        guard lastState != nil else { return }
        // Automatic arrangement is opt-in. Manual Auto-Arrange (`autoArrange()`) calls
        // `solveLayouts()` directly and is deliberately not gated by this.
        guard placement.autoArrange else { return }
        // Solve a display when its *visible widget set* changes, not once per launch: enabling
        // a widget afterwards must be arranged too. Each display reports frames separately, so
        // wait for plausible rectangles before anything is written; a page mid-layout can
        // report a 73×35 stub.
        var changedScreens: [Int] = []
        for index in NSScreen.screens.indices {
            let screen = index + 1
            let signature = widgetSignature(screen: screen)
            guard signature != solvedWidgetSignatures[index] else { continue }
            let webIDs = visibleWebWidgetIDs(screen: screen)
            guard framesReady(screen: screen, ids: webIDs) else { continue }
            changedScreens.append(screen)
            solvedWidgetSignatures[index] = signature
        }
        guard !changedScreens.isEmpty else { return }
        NSLog("layout: widget set changed on screen(s) %@ — arranging",
              changedScreens.map(String.init).joined(separator: ","))
        let outcome = solveLayouts()
        if !outcome.unresolved.isEmpty {
            showArrangeToast(outcome)
        }
    }

    /// Every visible widget on one display: native kinds plus web ids. Sorted so the same set
    /// always produces the same signature.
    @MainActor
    private func widgetSignature(screen: Int) -> String {
        guard let state = lastState else { return "" }
        // Read the server's own visibility rule, not the windows: a native card added to a
        // mixed web layer has no canvas of its own, and would otherwise not change the set.
        return state.widgets.keys
            .filter { state.settings(for: $0).isVisible(onScreen: screen) }
            .sorted()
            .joined(separator: ",")
    }

    @MainActor
    private func visibleWebWidgetIDs(screen: Int) -> [String] {
        guard let state = lastState else { return [] }
        return WidgetLayer.allCases.flatMap {
            webWidgetIDs(state: state, screen: screen, layer: $0)
        }
    }

    /// A web widget is ready once its page reported a real rectangle. No web widgets means the
    /// native-only canvas is ready immediately.
    @MainActor
    private func framesReady(screen: Int, ids: [String]) -> Bool {
        guard !ids.isEmpty else { return true }
        var frames: [String: CGRect] = [:]
        for (key, value) in webFrameCache where key.hasPrefix("\(screen)-") {
            frames.merge(value) { current, _ in current }
        }
        return ids.allSatisfy { id in
            guard let frame = frames[id] else { return false }
            return frame.width >= 80 && frame.height >= 36
        }
    }

    /// Last arranged widget set per display index. A change, not a timer, triggers a new pass.
    private var solvedWidgetSignatures: [Int: String] = [:]

    /// The Auto-Arrange action: captures current frames, then moves every conflict clear.
    @MainActor
    public func autoArrange() {
        captureWebFrames { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let outcome = self.solveLayouts()
                self.warnAboutOverlaps()
                if outcome.changed || !outcome.unresolved.isEmpty {
                    self.showArrangeToast(outcome)
                }
            }
        }
    }

    @MainActor
    private func showArrangeToast(_ outcome: ArrangeOutcome) {
        let names = Dictionary(
            outcome.unresolved.map { id in
                (id, WidgetTitleFormatter.displayTitle(id: id, filePath: lastState?.widgets[id]?.filePath))
            },
            uniquingKeysWith: { first, _ in first }
        )
        let message = Self.arrangeToastMessage(
            changed: outcome.changed, unresolved: outcome.unresolved, names: names
        )
        let symbol = outcome.unresolved.isEmpty ? "rectangle.3.group" : "exclamationmark.triangle"
        if outcome.changed {
            WarningToastPresenter.show(
                message,
                symbol: symbol,
                seconds: 8,
                undoTitle: WijetiL10n.localized(.desktopWarningUndo),
                dismissTitle: WijetiL10n.localized(.desktopWarningDismiss),
                onUndo: { [weak self] in self?.undoAutoArrange() }
            )
        } else {
            WarningToastPresenter.show(
                message,
                symbol: symbol,
                seconds: 8,
                dismissTitle: WijetiL10n.localized(.desktopWarningDismiss)
            )
        }
    }

    /// The completion toast copy. A card the solver could not place cleanly is named, because
    /// leaving it where it was otherwise looks like a bug until the screen is known to be full.
    static func arrangeToastMessage(
        changed: Bool,
        unresolved: [String],
        names: [String: String] = [:]
    ) -> String {
        var parts: [String] = []
        if changed {
            parts.append(WijetiL10n.localized(.desktopArrangeDone))
        }
        if !unresolved.isEmpty {
            let count = unresolved.count
            let key: WijetiLocalizedStrings.Key = count == 1
                ? .desktopArrangeUnresolvedSingle
                : .desktopArrangeUnresolvedPlural
            let listed = unresolved.prefix(2)
                .map { names[$0] ?? WidgetTitleFormatter.displayTitle(id: $0) }
                .joined(separator: ", ")
            parts.append(WijetiL10n.localized(key, ["count": "\(count)", "names": listed]))
        }
        return parts.joined(separator: " ")
    }

    /// Restores the frames captured before the last solve. One step only.
    @MainActor
    public func undoAutoArrange() {
        guard let undo = arrangeUndo, !undo.isEmpty else { return }
        arrangeUndo = nil
        _ = layoutStore.restore(undo)
        for (key, canvas) in nativeCanvases {
            guard let screenIndex = Int(key.split(separator: "-").first ?? ""),
                  screenIndex >= 1, screenIndex <= NSScreen.screens.count else { continue }
            let uuid = ScreenIdentity.uuid(for: NSScreen.screens[screenIndex - 1])
            canvas.controller.setGeometries(
                geometries(for: canvas.controller.placements.map(\.id), display: uuid)
            )
        }
        lastWebGeometrySignature = ""
        applyStoredWebGeometries()
        refreshEditors()
        lastOverlapSignature = ""
        NSLog("layout: auto-arrange undone (%d widget(s))", undo.entries.count)
    }

    /// Runs the rail solver per display and persists the result.
    ///
    /// Native cards pick the geometry up through `setGeometries`; web cards through the same
    /// stored-geometry path the layout editor uses. Locked widgets and widgets that already fit
    /// keep their frames. The outcome reports changed frames and any cards left unresolved.
    @MainActor
    private func solveLayouts() -> ArrangeOutcome {
        guard let state = lastState else { return ArrangeOutcome(changed: false, unresolved: []) }
        var undoEntries: [WidgetArrangementUndo.Entry] = []
        var unresolvedWidgets: [String] = []
        for (index, screen) in NSScreen.screens.enumerated() {
            let area = workArea(for: screen)
            let local = CGRect(origin: .zero, size: area.size)
            let uuid = ScreenIdentity.uuid(for: screen)
            let depthActive = isDepthSceneActiveOnDisplay(uuid)
            var candidates: [LayoutCandidate] = []

            for layer in WidgetLayer.allCases {
                let key = "\(index + 1)-\(layer.rawValue)"
                guard let canvas = nativeCanvases[key] else { continue }
                for placement in canvas.controller.placements {
                    let id = placement.id
                    let frame = canvas.controller.frames[id]
                        ?? CGRect(x: placement.x, y: placement.y,
                                  width: placement.width, height: placement.height)
                    candidates.append(LayoutCandidate(
                        id: id, size: frame.size, preferred: frame,
                        role: WidgetRoleResolver.role(for: placement.kind),
                        isLocked: canvas.controller.geometries[id]?.isLocked ?? false
                    ))
                }
            }

            for layer in WidgetLayer.allCases {
                let key = "\(index + 1)-\(layer.rawValue)"
                guard windows[key] != nil else { continue }
                let frames = webFrameCache[key] ?? [:]
                for id in webWidgetIDs(state: state, screen: index + 1, layer: layer) {
                    let stored = layoutStore.geometry(for: id, display: uuid)
                    let live = frames[id]
                    // Heal a frame written while the page was still a stub: if the live element
                    // is much larger than the stored geometry, the stored one was not an edit.
                    var preferred = stored?.frame ?? live
                    if let stored, let live,
                       stored.width * 1.5 < live.width || stored.height * 1.5 < live.height {
                        preferred = live
                    }
                    guard let preferred else { continue }
                    // Never persist a stub measured while the page was still laying out.
                    guard preferred.width >= 80, preferred.height >= 36 else { continue }
                    candidates.append(LayoutCandidate(
                        id: id, size: preferred.size, preferred: preferred,
                        role: WidgetRoleResolver.role(
                            widgetID: id, filePath: state.widgets[id]?.filePath
                        ),
                        isLocked: stored?.isLocked ?? false
                    ))
                }
            }
            guard !candidates.isEmpty else { continue }
            let zones = clearanceZones(for: screen, area: area)
            let solution = WidgetLayoutSolver.solve(
                candidates: candidates, in: local, avoiding: zones
            )
            for (id, frame) in solution.frames {
                let stored = layoutStore.geometry(for: id, display: uuid)
                if let stored,
                   abs(stored.x - frame.minX) < 0.5, abs(stored.y - frame.minY) < 0.5,
                   abs(stored.width - frame.width) < 0.5,
                   abs(stored.height - frame.height) < 0.5 {
                    continue
                }
                let previous = layoutStore.document.displays[uuid]?.widgets[id]
                undoEntries.append(WidgetArrangementUndo.Entry(
                    widgetID: id, display: uuid, displayFrame: screen.frame, geometry: previous
                ))
                var geometry = stored ?? WidgetGeometry(frame: frame)
                geometry.x = frame.minX
                geometry.y = frame.minY
                geometry.width = frame.width
                geometry.height = frame.height
                layoutStore.set(geometry, for: id, display: uuid, displayFrame: screen.frame)
            }
            if !solution.unresolved.isEmpty {
                NSLog("layout: %d widget(s) could not fit cleanly on screen %d (%@)",
                      solution.unresolved.count, index + 1,
                      solution.unresolved.joined(separator: ", "))
                for id in solution.unresolved where !unresolvedWidgets.contains(id) {
                    unresolvedWidgets.append(id)
                }
            }
            for layer in WidgetLayer.allCases {
                let key = "\(index + 1)-\(layer.rawValue)"
                guard let canvas = nativeCanvases[key] else { continue }
                canvas.controller.setGeometries(
                    geometries(for: canvas.controller.placements.map(\.id), display: uuid)
                )
            }
        }
        if !undoEntries.isEmpty {
            arrangeUndo = WidgetArrangementUndo(entries: undoEntries)
        }
        lastWebGeometrySignature = ""
        applyStoredWebGeometries()
        return ArrangeOutcome(changed: !undoEntries.isEmpty, unresolved: unresolvedWidgets)
    }

    /// Points out overlapping widgets, once per shape of overlap.
    ///
    /// They are allowed to overlap — this is a note, not a correction, and it says where to turn
    /// it off. Overlaps are read from the placements the canvases actually drew, so the count
    /// matches what is on screen rather than what a policy intended.
    @MainActor
    private func warnAboutOverlaps() {
        var pairs = 0
        var example = ""
        for frames in framesByScreen().values {
            for i in frames.indices where i + 1 < frames.count {
                for j in frames.indices where j > i {
                    guard frames[i].rect.intersects(frames[j].rect) else { continue }
                    pairs += 1
                    if example.isEmpty { example = "\(frames[i].id) and \(frames[j].id)" }
                }
            }
        }
        let underDock = widgetsCoveredByDock(
            bands: bridge.katiKatiState?.dockBands ?? [],
            screens: NSScreen.screens
        )
        guard pairs > 0 || !underDock.isEmpty else {
            lastOverlapSignature = ""
            return
        }
        let signature = "\(pairs)|\(example)|\(underDock.sorted().joined(separator: ","))"
        guard signature != lastOverlapSignature else { return }
        lastOverlapSignature = signature
        NSLog("overlap: %d pair(s), %d under the dock", pairs, underDock.count)
        reportWarningDecision(pairs: pairs, underDock: underDock)
        guard WidgetPlacementPreferences.load(defaults: defaults).warnOnOverlap,
              !sessionMutedWarning else { return }
        // One pill at a time. The frames move while the solver works, so the overlap signature
        // naturally changes for a second or two; re-showing on every change made the pill flicker.
        guard !WarningToastPresenter.isVisible else { return }
        WarningToastPresenter.show(
            Self.overlapWarning(pairs: pairs, example: example, underDock: underDock),
            symbol: "rectangle.on.rectangle",
            autoArrangeTitle: WijetiL10n.localized(.desktopWarningAutoArrange),
            dismissTitle: WijetiL10n.localized(.desktopWarningDismiss),
            muteTitle: WijetiL10n.localized(.desktopWarningMute),
            onAutoArrange: { [weak self] in self?.autoArrange() },
            onMute: { [weak self] in self?.muteWarningsForSession() }
        )
    }

    /// Turns the warning off until the app quits, without changing the saved preference.
    @MainActor
    private func muteWarningsForSession() {
        sessionMutedWarning = true
        NSLog("overlap: warnings muted for this session")
    }

    /// Session-only mute; a relaunch asks again.
    private var sessionMutedWarning = false

    /// The upper edge of the dock band on the screen showing the warning, in Cocoa points.
    ///
    /// `nil` when the dock hides itself or nothing published a band: then the work area is the
    /// only thing the toast has to clear.
    @MainActor
    private func dockTopForWarning() -> CGFloat? {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return nil }
        let uuid = ScreenIdentity.uuid(for: screen)
        return dockBands
            .filter { $0.displayUUID == uuid && !$0.autoHide && $0.edge == "bottom" }
            .map { CGFloat($0.rect.maxY) }
            .max()
    }

    /// What each page actually reported, per screen and layer, for `--frame-poll-report`.
    ///
    /// Runs the same `webWidgetIDs` + `captureFrames` pair the warning poll runs, and writes
    /// both what it asked for and what came back.
    @MainActor
    public func frameReport(completion: @escaping (String) -> Void) {
        guard let state = lastState else { completion("no state applied yet"); return }
        var remaining = 1
        var lines: [String] = []
        func finish() {
            guard remaining == 0 else { return }
            completion(lines.joined(separator: "\n"))
        }
        for (index, _) in NSScreen.screens.enumerated() {
            for layer in WidgetLayer.allCases {
                let key = "\(index + 1)-\(layer.rawValue)"
                let ids = webWidgetIDs(state: state, screen: index + 1, layer: layer)
                guard let web = windows[key] else {
                    if !ids.isEmpty { lines.append("screen \(index + 1) \(layer.rawValue): requested \(ids.count), no page") }
                    continue
                }
                guard !ids.isEmpty else { continue }
                remaining += 1
                web.controller.captureFrames(ids: ids) { frames in
                    MainActor.assumeIsolated {
                        lines.append("screen \(index + 1) \(layer.rawValue): requested \(ids.count), reported \(frames.count)")
                        for (id, rect) in frames.sorted(by: { $0.key < $1.key }) {
                            lines.append("  \(id) \(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height))")
                        }
                        remaining -= 1
                        finish()
                    }
                }
            }
        }
        remaining -= 1
        finish()
    }

    /// Where the warning will sit: the dock band top, the work area bottom, the resolved origin
    /// and the gap it leaves, written with `--warn-log` so the placement is checkable without a
    /// screenshot of a floating panel.
    @MainActor
    private func reportWarningDecision(pairs: Int = 0, underDock: [String] = []) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let size = CGSize(width: 520, height: 44)
        let origin = WarningToastPlacement.topOrigin(
            toastSize: size, visibleFrame: screen.visibleFrame
        )
        WarningToastDecision.record(
            "pairs=\(pairs) underDock=\(underDock.count) placement=top-center "
            + "visibleTop=(\(Int(screen.visibleFrame.maxY))) "
            + "origin=(\(Int(origin.x)),\(Int(origin.y))) "
            + "size=\(Int(size.width))x\(Int(size.height)) "
            + "gap=\(Int(screen.visibleFrame.maxY - (origin.y + size.height)))"
        )
    }

    /// The copy for the desktop warning: what overlaps, and the one action that fixes it.
    static func overlapWarning(pairs: Int, example: String, underDock: [String]) -> String {
        var parts: [String] = []
        if pairs > 0 {
            let key: WijetiLocalizedStrings.Key = pairs == 1
                ? .desktopWarningOverlapSingle
                : .desktopWarningOverlapPlural
            parts.append(WijetiL10n.localized(key, ["count": "\(pairs)", "names": example]))
        }
        if !underDock.isEmpty {
            let count = underDock.count
            let names = underDock.prefix(2).joined(separator: ", ")
            let key: WijetiLocalizedStrings.Key = count == 1
                ? .desktopWarningDockSingle
                : .desktopWarningDockPlural
            parts.append(WijetiL10n.localized(key, ["count": "\(count)", "names": names]))
        }
        return parts.joined(separator: " ")
            + " " + WijetiL10n.localized(.desktopWarningAction)
    }

    /// Every widget's frame in Cocoa screen points, per screen: native placements converted from
    /// their top-left canvas coordinates, plus the last web frames the pages reported.
    @MainActor
    private func framesByScreen() -> [Int: [(id: String, rect: CGRect)]] {
        var result: [Int: [(id: String, rect: CGRect)]] = [:]
        let screens = NSScreen.screens
        for (key, entry) in nativeCanvases {
            guard let screenID = Int(key.split(separator: "-").first ?? ""),
                  screenID >= 1, screenID <= screens.count else { continue }
            let area = workArea(for: screens[screenID - 1])
            for card in entry.controller.placements {
                let id = card.id
                // The editor's frames, not the preset default: a moved or resized card has to be
                // reported where it is drawn, or the dock warning judges the wrong rectangle.
                let stored = entry.controller.frames[id]
                let geometry = stored ?? CGRect(x: card.x, y: card.y,
                                                width: card.width, height: card.height)
                result[screenID, default: []].append((
                    id: id,
                    rect: CGRect(x: area.minX + geometry.minX,
                                 y: area.maxY - geometry.minY - geometry.height,
                                 width: geometry.width, height: geometry.height)
                ))
            }
        }
        for (key, frames) in warnedWebFrames {
            guard let screenID = Int(key.split(separator: "-").first ?? "") else { continue }
            result[screenID, default: []].append(contentsOf: frames)
        }
        return result
    }

    /// Cards a visible dock band covers right now.
    @MainActor
    private func widgetsCoveredByDock(bands: [DockBand], screens: [NSScreen]) -> [String] {
        guard !bands.isEmpty else { return [] }
        var ids: [String] = []
        for (screenID, frames) in framesByScreen() {
            guard screenID >= 1, screenID <= screens.count else { continue }
            ids += WidgetPlacementWarning.widgetsUnderDock(
                frames, bands: bands, screen: screens[screenID - 1].frame
            )
        }
        return ids
    }

    /// Asks each web page where its widgets are, at most every few seconds, so the dock and overlap
    /// warnings cover imported widgets as well as native cards.
    @MainActor
    private func refreshWebFramesForWarnings() {
        guard let state = lastState, !pollingWebFrames else { return }
        guard Date().timeIntervalSince(lastWebFramePoll) > 8 else { return }
        let screens = NSScreen.screens
        for key in Array(warnedWebFrames.keys) where windows[key] == nil {
            warnedWebFrames.removeValue(forKey: key)
        }
        lastWebFramePoll = Date()
        pollingWebFrames = true
        webFramePollGeneration += 1
        let generation = webFramePollGeneration
        pendingWebFramePolls = 0
        for (index, screen) in screens.enumerated() {
            for layer in WidgetLayer.allCases {
                let key = "\(index + 1)-\(layer.rawValue)"
                guard let web = windows[key] else { continue }
                let ids = webWidgetIDs(state: state, screen: index + 1, layer: layer)
                guard !ids.isEmpty else { continue }
                pendingWebFramePolls += 1
                web.controller.captureFrames(ids: ids) { [weak self] frames in
                    MainActor.assumeIsolated {
                        guard let self, self.webFramePollGeneration == generation else { return }
                        // CSS frames are top-left of the page; bands are Cocoa bottom-left.
                        NSLog("web frames: %d widget(s) on screen %d %@",
                              frames.count, index + 1, layer.rawValue)
                        self.warnedWebFrames[key] = frames.map { id, rect in
                            (id: id,
                             rect: CGRect(x: rect.minX,
                                          y: screen.frame.maxY - rect.minY - rect.height,
                                          width: rect.width, height: rect.height))
                        }
                        // The solver needs the same page-local rectangles the warning just
                        // measured. Caching them here is what lets the first automatic pass
                        // include web widgets instead of only the native cards.
                        self.webFrameCache["\(index + 1)-\(layer.rawValue)"] = frames
                        self.warnAboutOverlaps()
                        self.autoSolveIfNeeded()
                        self.pendingWebFramePolls = max(0, self.pendingWebFramePolls - 1)
                        if self.pendingWebFramePolls == 0 {
                            self.pollingWebFrames = false
                        }
                    }
                }
            }
        }
        if pendingWebFramePolls == 0 { pollingWebFrames = false; return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.webFramePollGeneration == generation else { return }
                self.pendingWebFramePolls = 0
                self.pollingWebFrames = false
            }
        }
    }

    // MARK: - Edit Desktop Layout

    /// Turns the per-display editor overlays on or off. Web and native widgets share one
    /// overlay, so a drag on either kind produces the same `WidgetGeometry`.
    @MainActor
    public func setEditingLayout(_ enabled: Bool) {
        guard enabled != editingLayout else { return }
        editingLayout = enabled
        if enabled {
            reanchorLayouts()
            let hud = editorHUD ?? WidgetLayoutEditorHUDController()
            hud.onAddWidget = { [weak self] in self?.onRequestAddWidgetFromEditor?() }
            hud.onAutoArrange = { [weak self] in
                self?.onRequestAutoArrangeFromEditor?()
                self?.autoArrange()
            }
            hud.onDone = { [weak self] in self?.setEditingLayout(false) }
            editorHUD = hud
            hud.show(count: 0)

            let currentPID = ProcessInfo.processInfo.processIdentifier
            appActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.processIdentifier != currentPID else { return }
                MainActor.assumeIsolated {
                    self?.setEditingLayout(false)
                }
            }

            // Imported widgets only reveal their frames when asked, and the overlay has nothing
            // to draw without them: read the pages first, then build the overlays.
            captureWebFrames { [weak self] in
                MainActor.assumeIsolated { self?.rebuildEditors() }
            }
            onEditingLayoutChange?(true)
            NSLog("layout editor: on (%d display(s), %d stored widget(s))",
                  NSScreen.screens.count, layoutStore.document.displays.count)
        } else {
            if let appActivationObserver {
                NSWorkspace.shared.notificationCenter.removeObserver(appActivationObserver)
                self.appActivationObserver = nil
            }
            editorHUD?.hide()
            for editor in editors.values { editor.hide() }
            editors.removeAll()
            onEditingLayoutChange?(false)
            NSLog("layout editor: off")
        }
        applyCalmAlpha()
    }

    @MainActor
    public func toggleEditingLayout() {
        setEditingLayout(!editingLayout)
    }

    // MARK: - Calm Desktop

    /// True while desktop widgets are dimmed so the scene reads while the user works.
    public private(set) var isCalmDesktop = false

    /// Resolves a page drop to the widget that owns it. Set by `HostApp`, which owns the widget
    /// directory the declaration is read from; nil means drops are reported but not delivered.
    public var dropHandler: ((WidgetDropPayload, @escaping (WidgetDropOutcome) -> Void) -> Void)?

    /// Lets widget windows receive clicks. Off by default so the desktop stays clickable through
    /// the widget layer; on, a widget's own buttons and links work.
    public private(set) var areWidgetsInteractive = false

    public func setWidgetsInteractive(_ enabled: Bool) {
        areWidgetsInteractive = enabled
        for entry in windows.values {
            entry.controller.widgetsInteractive = enabled
            entry.window.ignoresMouseEvents = !enabled
        }
        for entry in nativeCanvases.values { entry.window.ignoresMouseEvents = !enabled }
    }

    /// Dims every widget surface, or restores it.
    ///
    /// The editor overlay is exempt: sizing a widget you can barely see would be a poor trade,
    /// and entering Edit Layout temporarily restores full opacity.
    public func setCalmDesktop(_ enabled: Bool) {
        guard enabled != isCalmDesktop else { return }
        isCalmDesktop = enabled
        MainActor.assumeIsolated { applyCalmAlpha() }
    }

    // MARK: - Peek

    /// True while the desktop widgets are temporarily above normal app windows.
    public private(set) var isPeeking = false
    private var peekRestore: [(window: NSWindow, level: NSWindow.Level, ignoresMouseEvents: Bool)] = []

    /// Raises every widget surface above normal windows for a glance.
    ///
    /// The window still ignores clicks while raised: peek is a look, not an interaction, and
    /// stealing a click from the app underneath would be a worse surprise than a missed click.
    public func beginPeek() {
        guard !isPeeking else { return }
        isPeeking = true
        peekRestore = []
        for entry in windows.values { raiseForPeek(entry.window) }
        for entry in nativeCanvases.values { raiseForPeek(entry.window) }
        NSLog("peek: raised %d window(s)", peekRestore.count)
    }

    /// Restores every window peek touched. Safe to call more than once, and safe when a release
    /// event was lost: `shutdown` also ends a peek.
    public func endPeek() {
        guard isPeeking else { return }
        isPeeking = false
        let raised = peekRestore
        peekRestore = []
        for item in raised {
            item.window.level = item.level
            item.window.ignoresMouseEvents = item.ignoresMouseEvents
        }
        NSLog("peek: lowered %d window(s)", raised.count)
    }

    private func raiseForPeek(_ window: NSWindow) {
        peekRestore.append((window, window.level, window.ignoresMouseEvents))
        window.ignoresMouseEvents = true
        window.level = .floating
        window.orderFrontRegardless()
    }

    @MainActor
    private func applyCalmAlpha() {
        let alpha: CGFloat = isCalmDesktop && !editingLayout ? 0.55 : 1
        for entry in windows.values { entry.window.alphaValue = alpha }
        for entry in nativeCanvases.values {
            entry.window.alphaValue = alpha
            entry.controller.floatingAlpha = alpha
        }
    }

    /// Locks or unlocks every widget currently laid out natively.
    @MainActor
    public func setAllWidgetsLocked(_ locked: Bool) {
        let screens = NSScreen.screens
        for (key, canvas) in nativeCanvases {
            guard let screenIndex = Int(key.split(separator: "-").first ?? ""),
                  screenIndex >= 1, screenIndex <= screens.count else { continue }
            let uuid = ScreenIdentity.uuid(for: screens[screenIndex - 1])
            var geometries = canvas.controller.geometries
            for placement in canvas.controller.placements {
                var geometry = geometries[placement.id]
                    ?? WidgetGeometry(frame: CGRect(x: placement.x, y: placement.y,
                                                    width: placement.width, height: placement.height))
                geometry.isLocked = locked
                geometries[placement.id] = geometry
                layoutStore.set(geometry, for: placement.id, display: uuid,
                                displayFrame: screens[screenIndex - 1].frame)
            }
            canvas.controller.setGeometries(geometries)
        }
        for (key, frames) in webFrameCache {
            guard let screenIndex = Int(key.split(separator: "-").first ?? ""),
                  screenIndex >= 1, screenIndex <= screens.count else { continue }
            let screen = screens[screenIndex - 1]
            let uuid = ScreenIdentity.uuid(for: screen)
            for (id, frame) in frames {
                var geometry = layoutStore.geometry(for: id, display: uuid) ?? WidgetGeometry(frame: frame)
                geometry.isLocked = locked
                layoutStore.set(geometry, for: id, display: uuid, displayFrame: screen.frame)
            }
        }
        refreshEditors()
        NSLog("layout editor: all widgets %@", locked ? "locked" : "unlocked")
    }

    @MainActor
    public var allWidgetsLocked: Bool {
        var any = false
        for canvas in nativeCanvases.values {
            for placement in canvas.controller.placements {
                any = true
                if canvas.controller.geometries[placement.id]?.isLocked != true { return false }
            }
        }
        return any
    }

    @MainActor
    private func reanchorLayouts() {
        var frames: [String: CGRect] = [:]
        for screen in NSScreen.screens {
            frames[ScreenIdentity.uuid(for: screen)] = screen.frame
        }
        guard !frames.isEmpty else { return }
        let depthMinimums = Dictionary(uniqueKeysWithValues: DepthModuleKind.allCases.map {
            ($0.moduleID, DepthModuleLayout.minimumSize(for: $0))
        })
        layoutStore.reanchor(to: frames, minimumSizes: depthMinimums)
    }

    /// Reads every web layer's widget rectangles, then calls back on the main actor.
    ///
    /// The capture is asynchronous (each layer is a JavaScript round trip) and the editor is
    /// useless until it lands, so the overlays are built from the result rather than after a
    /// placeholder pass.
    @MainActor
    private func captureWebFrames(completion: @escaping () -> Void) {
        guard let state = lastState else { completion(); return }
        var pending = 0
        var finished = false
        func finish() {
            guard !finished else { return }
            finished = true
            completion()
        }
        // A capture that never answers must not leave the editor closed for good.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { finish() }
        for (index, _) in NSScreen.screens.enumerated() {
            for layer in WidgetLayer.allCases {
                let key = "\(index + 1)-\(layer.rawValue)"
                guard let web = windows[key] else { continue }
                let ids = webWidgetIDs(state: state, screen: index + 1, layer: layer)
                guard !ids.isEmpty else { continue }
                pending += 1
                web.controller.captureFrames(ids: ids) { [weak self] frames in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.webFrameCache[key] = frames
                        pending -= 1
                        if pending == 0 { finish() }
                    }
                }
            }
        }
        if pending == 0 { finish() }
    }

    @MainActor
    private func rebuildEditors() {
        guard editingLayout else { return }
        let screens = NSScreen.screens
        var wanted: [String: WidgetLayoutEditorController] = [:]
        for (index, screen) in screens.enumerated() {
            let uuid = ScreenIdentity.uuid(for: screen)
            let area = workArea(for: screen)
            let editor = editors[uuid] ?? WidgetLayoutEditorController(displayUUID: uuid, workArea: area)
            editor.onChange = { [weak self] id, geometry in
                self?.persist(geometry, for: id, display: uuid, screen: screen, screenIndex: index + 1)
            }
            editor.onHide = { [weak self] id in
                guard let self else { return }
                if DepthModuleKind.kind(forModuleID: id) != nil {
                    self.onDepthModuleHide?(id, uuid)
                    self.refreshEditors()
                } else if var instance = self.layoutStore.document.instances[id] {
                    instance.isHidden = true
                    _ = self.saveInstance(instance)
                } else {
                    self.onHideWidget?(id)
                }
            }
            editor.onSelection = { [weak self] id in
                guard let self, self.layoutStore.document.instances[id] != nil else { return }
                self.onSelectInstance?(id)
            }
            editor.onExit = { [weak self] in self?.setEditingLayout(false) }
            let cached = cachedWebFrames(screenIndex: index + 1)
            let items = editorItems(screenIndex: index + 1, screen: screen, webFrames: cached, area: area)
            let external = externalSnapFramesProvider?(uuid) ?? []
            editor.show(items: items, externalSnapFrames: external)
            wanted[uuid] = editor

            // Imported widgets live inside the page; their frames are read once after the
            // editor opens, then merged into the same overlay.
            for layer in WidgetLayer.allCases {
                let key = "\(index + 1)-\(layer.rawValue)"
                guard let web = windows[key], let state = lastState else { continue }
                let ids = webWidgetIDs(state: state, screen: index + 1, layer: layer)
                guard !ids.isEmpty else { continue }
                web.controller.captureFrames(ids: ids) { [weak self, weak editor] frames in
                    MainActor.assumeIsolated {
                        guard let self, let editor, self.editingLayout else { return }
                        self.webFrameCache[key] = frames
                        editor.refresh(
                            items: self.editorItems(
                                screenIndex: index + 1, screen: screen,
                                webFrames: self.cachedWebFrames(screenIndex: index + 1), area: area
                            ),
                            externalSnapFrames: self.externalSnapFramesProvider?(uuid) ?? []
                        )
                    }
                }
            }
        }
        for (uuid, editor) in editors where wanted[uuid] == nil {
            editor.hide()
        }
        editors = wanted
        let total = screens.enumerated().reduce(0) { sum, entry in
            sum + editorItems(
                screenIndex: entry.offset + 1,
                screen: entry.element,
                webFrames: cachedWebFrames(screenIndex: entry.offset + 1),
                area: workArea(for: entry.element)
            ).count
        }
        editorHUD?.updateCount(total)
    }

    @MainActor
    private func refreshEditors() {
        guard editingLayout else { return }
        var total = 0
        for (index, screen) in NSScreen.screens.enumerated() {
            let uuid = ScreenIdentity.uuid(for: screen)
            guard let editor = editors[uuid] else { continue }
            let items = editorItems(
                screenIndex: index + 1, screen: screen,
                webFrames: cachedWebFrames(screenIndex: index + 1), area: workArea(for: screen)
            )
            total += items.count
            editor.refresh(
                items: items,
                externalSnapFrames: externalSnapFramesProvider?(uuid) ?? []
            )
        }
        editorHUD?.updateCount(total)
    }

    private func cachedWebFrames(screenIndex: Int) -> [String: CGRect] {
        let prefix = "\(screenIndex)-"
        return webFrameCache
            .filter { $0.key.hasPrefix(prefix) }
            .values
            .reduce(into: [:]) { $0.merge($1) { _, new in new } }
    }

    @MainActor
    private func editorItems(screenIndex: Int, screen: NSScreen,
                             webFrames: [String: CGRect], area: CGRect) -> [WidgetLayoutEditorController.Item] {
        let uuid = ScreenIdentity.uuid(for: screen)
        var itemsByID: [String: WidgetLayoutEditorController.Item] = [:]
        for layer in WidgetLayer.allCases {
            let key = "\(screenIndex)-\(layer.rawValue)"
            if let canvas = nativeCanvases[key] {
                let frames = canvas.controller.frames
                for placement in canvas.controller.placements {
                    let id = placement.id
                    let defaultFrame = CGRect(x: placement.x, y: placement.y,
                                              width: placement.width, height: placement.height)
                    let frame = frames[id] ?? defaultFrame
                    let geometry = canvas.controller.geometries[id] ?? WidgetGeometry(frame: defaultFrame)
                    itemsByID[id] = WidgetLayoutEditorController.Item(
                        id: id, title: placement.kind.rawValue, frame: frame, defaultFrame: defaultFrame,
                        geometry: geometry, isWeb: false
                    )
                }
            }
            if windows[key] != nil {
                for (id, frame) in webFrames {
                    let geometry = layoutStore.geometry(for: id, display: uuid) ?? WidgetGeometry(frame: frame)
                    itemsByID[id] = WidgetLayoutEditorController.Item(
                        id: id,
                        title: WidgetTitleFormatter.displayTitle(id: id, filePath: lastState?.widgets[id]?.filePath),
                        frame: geometry.frame, defaultFrame: frame,
                        geometry: geometry, isWeb: true
                    )
                }
            }
        }
        for item in depthModuleItemsProvider?(uuid, area) ?? [] {
            itemsByID[item.id] = item
        }
        return itemsByID.values.sorted { $0.id < $1.id }
    }

    // MARK: - Moving a widget without the editor

    /// A drag in progress: what is moving, where it started, and the geometry it has now.
    private struct ActiveDrag {
        var id: String
        var screenIndex: Int
        var screen: NSScreen
        var start: CGRect
        var origin: CGPoint
        var geometry: WidgetGeometry
        var moved = false
    }

    private var activeDrag: ActiveDrag?
    private let dragMonitors = EventMonitorBag()

    /// ⌘-drag on the desktop moves the widget under the pointer; ⌥ snaps to an 8 pt grid.
    ///
    /// The monitors only record what the pointer does. Nothing is consumed until the pointer
    /// actually travels, so a plain ⌘-click still reaches the widget underneath, and a ⌘-drag on
    /// a spot where another app's window is on top is ignored — that gesture belongs to that app.
    @MainActor
    private func installModifierDragMonitors() {
        guard dragMonitors.isEmpty else { return }
        dragMonitors.add(NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            MainActor.assumeIsolated { self?.handleDragEvent(event) }
        })
        dragMonitors.add(NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            var consume = false
            MainActor.assumeIsolated {
                guard let self else { return }
                self.handleDragEvent(event)
                consume = event.type == .leftMouseDragged && self.activeDrag?.moved == true
            }
            return consume ? nil : event
        })
    }

    @MainActor
    private func handleDragEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            beginModifierDrag(command: event.modifierFlags.contains(.command),
                              option: event.modifierFlags.contains(.option))
        case .leftMouseDragged:
            updateModifierDrag(point: NSEvent.mouseLocation,
                               option: event.modifierFlags.contains(.option))
        default:
            endModifierDrag()
        }
    }

    @MainActor
    private func beginModifierDrag(command: Bool, option: Bool,
                                   at point: CGPoint = NSEvent.mouseLocation,
                                   ignoringCoverage: Bool = false) {
        guard WidgetDragPolicy.starts(command: command), !editingLayout, activeDrag == nil else { return }
        guard let index = NSScreen.screens.firstIndex(where: { $0.frame.contains(point) }),
              ignoringCoverage || !anotherApplicationCovers(point) else { return }
        let screen = NSScreen.screens[index]
        let area = workArea(for: screen)
        let frames = framesByScreen()[index + 1] ?? []
        guard let id = WidgetDrag.hit(frames, at: point) else { return }
        let uuid = ScreenIdentity.uuid(for: screen)
        let geometry = layoutStore.geometry(for: id, display: uuid)
            ?? WidgetDrag.geometry(for: frames.first { $0.id == id }?.rect ?? .zero,
                                   copying: WidgetGeometry(frame: .zero), in: area)
        guard WidgetDragPolicy.moves(locked: geometry.isLocked, command: command, option: option) else {
            NSLog("widget drag: %@ is locked, hold ⌘⌥ to move it", id)
            return
        }
        activeDrag = ActiveDrag(id: id, screenIndex: index + 1, screen: screen,
                                start: WidgetDrag.cocoaFrame(for: geometry, in: area),
                                origin: point, geometry: geometry)
    }

    @MainActor
    private func updateModifierDrag(point: CGPoint, option: Bool) {
        guard var drag = activeDrag else { return }
        let area = workArea(for: drag.screen)
        var snap = WidgetSnapEngine()
        snap.gridSize = option ? 8 : nil
        let siblings = (framesByScreen()[drag.screenIndex] ?? [])
            .filter { $0.id != drag.id }
            .map(\.rect)
        let moved = WidgetDrag.moved(drag.start, from: drag.origin, to: point,
                                     in: area, siblings: siblings, snap: snap)
        // A ⌘-click is not a drag: wait for the pointer to travel before taking over.
        if !drag.moved,
           abs(moved.minX - drag.start.minX) < 1, abs(moved.minY - drag.start.minY) < 1 {
            return
        }
        drag.moved = true
        drag.geometry = WidgetDrag.geometry(for: moved, copying: drag.geometry, in: area)
        activeDrag = drag
        // Applied live but not written: one save at the end, not one per pointer sample.
        persist(drag.geometry, for: drag.id, display: ScreenIdentity.uuid(for: drag.screen),
                screen: drag.screen, screenIndex: drag.screenIndex, save: false)
        refreshEditors()
    }

    @MainActor
    private func endModifierDrag() {
        guard let drag = activeDrag else { return }
        activeDrag = nil
        guard drag.moved else { return }
        persist(drag.geometry, for: drag.id, display: ScreenIdentity.uuid(for: drag.screen),
                screen: drag.screen, screenIndex: drag.screenIndex)
        refreshEditors()
        NSLog("widget drag: moved %@ to %.0f,%.0f", drag.id, drag.geometry.x, drag.geometry.y)
    }

    /// One modifier-drag through the same begin / update / end path the event monitors use.
    ///
    /// `--drag-smoke` calls this so a packaged build can prove the drag moves a widget on screen
    /// without a synthetic mouse — the coordinate conversion, hit test, snapping, persistence and
    /// repaint are all the real ones; only the NSEvent delivery is skipped.
    @MainActor
    public func smokeDrag(by offset: CGSize) -> String {
        let screens = NSScreen.screens
        guard let index = screens.indices.first(where: { !(framesByScreen()[$0 + 1] ?? []).isEmpty })
        else { return "no widgets planned yet" }
        let screenIndex = index + 1
        let frames = framesByScreen()[screenIndex] ?? []
        guard let target = frames.min(by: {
            $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height
        }) else { return "no widgets planned yet" }
        let uuid = ScreenIdentity.uuid(for: screens[index])
        let area = workArea(for: screens[index])
        // A card the user has never moved has no stored geometry: the drag starts from where it is
        // drawn, exactly like a real press would.
        let before = layoutStore.geometry(for: target.id, display: uuid)
            ?? WidgetDrag.geometry(for: target.rect, copying: WidgetGeometry(frame: .zero), in: area)
        // The pointer may well be over a window here, so the coverage gate is skipped: it is
        // about whose click it is, not about whether the drag itself works.
        beginModifierDrag(command: true, option: false,
                          at: CGPoint(x: target.rect.midX, y: target.rect.midY),
                          ignoringCoverage: true)
        guard activeDrag != nil else { return "\(target.id) did not start a drag" }
        updateModifierDrag(point: CGPoint(x: target.rect.midX + offset.width,
                                          y: target.rect.midY + offset.height), option: false)
        endModifierDrag()
        let after = layoutStore.geometry(for: target.id, display: uuid)
            ?? WidgetDrag.geometry(for: target.rect, copying: WidgetGeometry(frame: .zero), in: area)
        return "\(target.id): (\(Int(before.x)),\(Int(before.y))) -> (\(Int(after.x)),\(Int(after.y)))"
    }

    /// True when a window from another app — an app window, a panel, the Dock — is on top at
    /// `point`, so the click belongs to that app rather than to a widget behind it.
    @MainActor
    private func anotherApplicationCovers(_ point: CGPoint) -> Bool {
        guard let main = NSScreen.screens.first else { return true }
        let topLeft = CGPoint(x: point.x - main.frame.minX, y: main.frame.maxY - point.y)
        guard let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return true }
        for info in windows {
            guard let owner = info[kCGWindowOwnerPID as String] as? pid_t, owner != getpid(),
                  let layer = info[kCGWindowLayer as String] as? Int, layer >= 0,
                  let box = info[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = box["X"], let y = box["Y"],
                  let width = box["Width"], let height = box["Height"]
            else { continue }
            if CGRect(x: x, y: y, width: width, height: height).contains(topLeft) { return true }
        }
        return false
    }

    private func webWidgetIDs(state: WidgetStateResponse, screen: Int, layer: WidgetLayer) -> [String] {
        state.widgets.values.compactMap { widget in
            let settings = state.settings(for: widget.id)
            guard settings.isVisible(onScreen: screen),
                  settings.inBackground == (layer == .background),
                  NativeWidgetRouting.kind(for: widget.id, filePath: widget.filePath) == nil
            else { return nil }
            return widget.id
        }
    }

    @MainActor
    private func persist(_ geometry: WidgetGeometry, for id: String, display uuid: String,
                         screen: NSScreen, screenIndex: Int, save: Bool = true) {
        if DepthModuleKind.kind(forModuleID: id) != nil {
            let area = workArea(for: screen)
            let next = clampedModuleGeometry(geometry, id: id, area: area)
            if save {
                layoutStore.set(next, for: id, display: uuid, displayFrame: screen.frame)
            }
            onDepthModuleGeometryChange?(id, next, uuid, area)
            return
        }
        if save {
            layoutStore.set(geometry, for: id, display: uuid, displayFrame: screen.frame)
        }
        var handledByNative = false
        for layer in WidgetLayer.allCases {
            let key = "\(screenIndex)-\(layer.rawValue)"
            if let canvas = nativeCanvases[key],
               canvas.controller.placements.contains(where: { $0.id == id }) {
                var geometries = canvas.controller.geometries
                geometries[id] = geometry
                canvas.controller.setGeometries(geometries)
                handledByNative = true
            }
            if !handledByNative, let web = windows[key] {
                web.controller.apply(geometries: [id: geometry])
            }
        }
    }

    @MainActor
    public func geometry(for id: String, on screen: NSScreen) -> WidgetGeometry? {
        layoutStore.geometry(for: id, display: ScreenIdentity.uuid(for: screen))
    }

    @MainActor
    public func applyGeometry(_ geometry: WidgetGeometry, for id: String, on screen: NSScreen) {
        guard let index = NSScreen.screens.firstIndex(of: screen) else { return }
        persist(geometry, for: id, display: ScreenIdentity.uuid(for: screen),
                screen: screen, screenIndex: index + 1)
        refreshEditors()
    }

    @MainActor
    public func resetGeometry(for id: String, on screen: NSScreen) {
        layoutStore.remove(id, display: ScreenIdentity.uuid(for: screen))
        for layer in WidgetLayer.allCases {
            guard let index = NSScreen.screens.firstIndex(of: screen) else { return }
            let key = "\(index + 1)-\(layer.rawValue)"
            if let canvas = nativeCanvases[key],
               canvas.controller.placements.contains(where: { $0.id == id }) {
                var geometries = canvas.controller.geometries
                geometries.removeValue(forKey: id)
                canvas.controller.setGeometries(geometries)
            }
            windows[key]?.controller.clearGeometry(ids: [id])
        }
        lastWebGeometrySignature = ""
        refreshEditors()
    }

    /// One line for the menu bar: whether KatiKati's dock is known and how many widgets it
    /// covers. Widgets are never moved out of its way, so this reports instead of correcting.
    public var dockStatus: String {
        guard let screen = NSScreen.main else { return "No display" }
        let bands = bridge.katiKatiState?.dockBands ?? []
        guard !bands.isEmpty else { return "Dock: not published" }
        let height = Int(dockHeight(for: screen).rounded())
        return "Dock: \(height) pt — widgets are not moved, you are warned when one overlaps"
    }

    /// Writes where the cards actually are into `wijeti-state.json`, in Cocoa screen points, so
    /// KatiKati can see that Wijeti's desktop is laid out and where. Only a real change writes:
    /// this runs every second, and the bridge posts a notification per write.
    @MainActor
    private func publishWidgets() {
        let layout = WidgetLayoutPublication(
            // Widgets are placed inside a safe area that reserves KatiKati's published band.
            dockClearance: DockClearance.keepClear.rawValue,
            overlap: placement.overlap.rawValue
        )
        let screens = NSScreen.screens
        // Opt-in: the Settings toggle defaults to off, so an unset key must not share inline widgets.
        let sharesInline = defaults.bool(forKey: InlineWidgetKind.sharingKey)
        var publications: [WidgetPublication] = []
        for (key, entry) in nativeCanvases.sorted(by: { $0.key < $1.key }) {
            guard let screenID = Int(key.split(separator: "-").first ?? ""),
                  screenID >= 1, screenID <= screens.count else { continue }
            let area = workArea(for: screens[screenID - 1])
            for card in entry.controller.placements {
                let frame = entry.controller.frames[card.id]
                    ?? CGRect(x: card.x, y: card.y, width: card.width, height: card.height)
                publications.append(WidgetPublication(
                    id: card.id,
                    title: card.kind.rawValue,
                    screens: [screenID],
                    inBackground: key.hasSuffix(WidgetLayer.background.rawValue),
                    frame: WidgetSlot(
                        x: area.minX + frame.minX,
                        // Placements are top-left based; the bridge is Cocoa bottom-left.
                        y: area.maxY - frame.maxY,
                        width: frame.width,
                        height: frame.height
                    ),
                    inlineKind: sharesInline ? card.kind.inlineKind : nil
                ))
            }
        }
        // Semantic ownership, independent of how a widget is drawn: this is the half KatiKati
        // needs to suppress a duplicate media card on its side.
        var roles: [String: String] = [:]
        if let state = lastState {
            for (id, descriptor) in state.widgets {
                let settings = state.settings(for: id)
                guard screens.indices.contains(where: { settings.isVisible(onScreen: $0 + 1) })
                else { continue }
                roles[id] = WidgetRoleResolver.role(
                    widgetID: id, filePath: descriptor.filePath
                ).rawValue
            }
        }
        let safeAreas = screens.enumerated().map { index, screen in
            SafeAreaPublication(
                displayUUID: ScreenIdentity.uuid(for: screen),
                rect: BridgeRect(workArea(for: screen))
            )
        }
        let signature = layout.dockClearance + "|" + layout.overlap + "|"
            + publications.map { "\($0.id)@\($0.frame?.x ?? 0),\($0.frame?.y ?? 0),\($0.frame?.width ?? 0)x\($0.frame?.height ?? 0)/\($0.inlineRenderer ?? "")" }
                .joined(separator: ";")
            + "|roles=" + roles.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }
                .joined(separator: ",")
            + "|areas=" + safeAreas.map { "\($0.displayUUID):\($0.rect.x),\($0.rect.y),\($0.rect.width)x\($0.rect.height)" }
                .joined(separator: ";")
        guard signature != lastPublishedWidgets else { return }
        lastPublishedWidgets = signature
        bridge.publishWidgets(publications, layout: layout, roles: roles, safeAreas: safeAreas)
    }

    /// Reconciles the desktop windows with the current screens and layers.
    ///
    /// This is driven by the 1 Hz state poll, but its only inputs are the screen layout and the
    /// server port — `coordinator.apply(state:port:)` ignores the state entirely. Framing,
    /// ordering and re-compositing two screen-sized transparent surfaces every single second
    /// was therefore pure waste, and re-fronting the windows on a timer can fight the user’s
    /// own window ordering. A changed layout or port is what actually requires the work.
    private func apply(port: Int) {
        reloadPlacementInputs()
        let screens = NSScreen.screens
        let areas = screens.map(workArea(for:))
        guard areas != lastLayout || port != lastPortApplied else { return }
        // Existing web views point at the old server; rebuild them rather than leaving them dead.
        if let previous = lastPortApplied, previous != port {
            closeAllWindows()
        }
        lastLayout = areas
        lastPortApplied = port
        var wanted: [String: WidgetWindow] = [:]

        for (index, _) in screens.enumerated() {
            let screenID = index + 1
            // The web page is shrunk to the work area too, so a preset that positions itself
            // with `position: fixed` re-resolves against a viewport that already excludes the
            // dock, instead of painting under it.
            let area = areas[index]
            for layer in WidgetLayer.allCases {
                let key = "\(screenID)-\(layer.rawValue)"
                let entry: WidgetWindow
                if let existing = windows[key] {
                    // Only redraw when the geometry actually moved.
                    if existing.window.frame != area {
                        existing.window.setFrame(area, display: true)
                    }
                    entry = existing
                } else {
                    let window = DesktopWindow(frame: area)
                    window.apply(type: layer.windowType)
                    window.ignoresMouseEvents = !areWidgetsInteractive
                    let controller = WidgetWebViewController(argvPath: argvPath, authToken: authToken)
                    controller.widgetsInteractive = areWidgetsInteractive
                    controller.webView.autoresizingMask = [.width, .height]
                    controller.webView.frame = CGRect(origin: .zero, size: area.size)
                    controller.onOpenExternal = openExternal
                    controller.onDrop = dropHandler
                    window.contentView = controller.webView
                    controller.onLoadFinished = { [weak self] in
                        MainActor.assumeIsolated {
                            self?.applyStoredWebGeometry(screen: screenID, layer: layer)
                        }
                    }
                    controller.load(
                        url: URL(string: "http://127.0.0.1:\(port)/\(screenID)/\(layer.rawValue)")!,
                        in: window
                    )
                    entry = WidgetWindow(
                        screen: screenID,
                        layer: layer,
                        window: window,
                        controller: controller
                    )
                    // A new window has to be ordered in; an existing one already is.
                    window.orderFrontRegardless()
                }
                wanted[key] = entry
            }
        }

        for (key, entry) in windows where wanted[key] == nil {
            entry.controller.shutdown()
            entry.window.orderOut(nil)
            entry.window.close()
            warnedWebFrames.removeValue(forKey: key)
        }
        windows = wanted
        MainActor.assumeIsolated { applyCalmAlpha() }
        onWorkAreasChanged?()
        let summaryScreen = screens.first ?? NSScreen.main ?? NSScreen.screens.first
        NSLog(
            "screens synced: %d window(s) across %d screen(s) work=%dx%d %@",
            wanted.count,
            screens.count,
            Int(areas.first?.width ?? 0),
            Int(areas.first?.height ?? 0),
            summaryScreen.map(geometrySummary(for:)) ?? "none"
        )
    }

    public var allWindows: [WidgetWindow] {
        windows.values.sorted {
            ($0.screen, $0.layer.rawValue) < ($1.screen, $1.layer.rawValue)
        }
    }

    /// A native canvas as a snapshot target.
    ///
    /// Native canvases are desktop windows too, but they are not `WidgetWindow`s (there is no web
    /// view to ask), so `--snapshot-dir` silently captured nothing for a layer drawn natively.
    /// That is how a canvas-only desktop produced one blank PNG.
    public struct CanvasWindow {
        public let screen: Int
        public let layer: WidgetLayer
        public let controller: NativeWidgetCanvasController

        public var snapshotName: String { "native-\(layer.rawValue)-screen\(screen).png" }
    }

    public var nativeCanvasWindows: [CanvasWindow] {
        nativeCanvases.compactMap { key, entry in
            let parts = key.split(separator: "-", maxSplits: 1)
            guard parts.count == 2, let screen = Int(parts[0]),
                  let layer = WidgetLayer(rawValue: String(parts[1]))
            else { return nil }
            return CanvasWindow(screen: screen, layer: layer, controller: entry.controller)
        }.sorted { ($0.screen, $0.layer.rawValue) < ($1.screen, $1.layer.rawValue) }
    }

    /// Re-applies window geometry and forces a repaint — used after a wallpaper or Space
    /// change, matching `-[UBWindowsController redraw]`.
    public func refresh() {
        guard let lastPort else { return }
        // Forget what was applied so the full pass runs even though the layout is unchanged.
        lastLayout = []
        apply(port: lastPort)
        for entry in windows.values {
            entry.controller.forceRedraw()
        }
        if let lastState { MainActor.assumeIsolated { applyNative(state: lastState) } }
    }

    /// Applies the developer-mode setting to windows that already exist.
    public func setInspectable(_ enabled: Bool) {
        for entry in windows.values { entry.controller.webView.isInspectable = enabled }
    }

    public func reloadAll() {
        for entry in windows.values {
            entry.controller.reload()
        }
    }

    public func shutdown() {
        endPeek()
        closeAllWindows()
        // Forget what was applied: the next server may come back on the same port with the
        // same screens, and the guard in `apply(port:)` would otherwise leave the desktop empty.
        lastLayout = []
        lastPortApplied = nil
    }

    private func closeAllWindows() {
        for entry in windows.values {
            entry.controller.shutdown()
            entry.window.orderOut(nil)
            entry.window.close()
        }
        windows.removeAll()
        MainActor.assumeIsolated { closeNativeCanvases() }
    }

    @MainActor
    private func closeNativeCanvases() {
        for entry in nativeCanvases.values {
            entry.controller.stop()
            entry.window.orderOut(nil)
            entry.window.close()
        }
        nativeCanvases.removeAll()
    }
}

extension NSScreen {
    var wijetiDisplayUUID: String? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let number = deviceDescription[key] as? NSNumber else { return nil }
        let displayID = CGDirectDisplayID(number.uint32Value)
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else {
            return nil
        }
        return CFUUIDCreateString(nil, uuid) as String
    }
}

/// Stable identity for layout persistence. `NSScreen` only exposes a display number, which can
/// change when displays are rearranged; the CoreGraphics UUID survives unplug/replug.
@MainActor
enum ScreenIdentity {
    static func uuid(for screen: NSScreen) -> String {
        screen.wijetiDisplayUUID ?? "name:\(screen.localizedName)"
    }
}

/// Owns a set of AppKit event monitors and removes them when the coordinator goes away.
private final class EventMonitorBag {
    private var tokens: [Any] = []

    var isEmpty: Bool { tokens.isEmpty }

    func add(_ token: Any?) {
        if let token { tokens.append(token) }
    }

    deinit {
        for token in tokens { NSEvent.removeMonitor(token) }
    }
}
