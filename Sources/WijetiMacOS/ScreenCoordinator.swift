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
    private var lastNativePolicy = ""
    private var lastPublishedWidgets = ""
    /// The overlap the user was last told about, so a 1 Hz poll does not repeat the same toast.
    private var lastOverlapSignature = ""

    public init(argvPath: String, openExternal: @escaping (URL) -> Void,
                defaults: UserDefaults = .standard) {
        self.argvPath = argvPath
        self.openExternal = openExternal
        self.defaults = defaults
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, let port = self.lastPort else { return }
            self.apply(port: port)
        }
    }

    deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    public func apply(state: WidgetStateResponse, port: Int) {
        lastPort = port
        lastState = state
        apply(port: port)
        MainActor.assumeIsolated { applyNative(state: state) }
    }

    // MARK: - Work area

    /// Reads the policy and the dock bands from their owners: UserDefaults and the bridge file.
    private func reloadPlacementInputs() {
        placement = WidgetPlacementPreferences.load(defaults: defaults)
        dockBands = bridge.katiKatiState?.dockBands ?? []
    }

    /// The part of the display widgets may use: `visibleFrame` (the system Dock already removed)
    /// with KatiKati's dock band trimmed off by the rule both apps share.
    private func workArea(for screen: NSScreen) -> CGRect {
        WidgetWorkArea.area(
            screen: screen.frame,
            visible: screen.visibleFrame,
            bands: dockBands,
            clearance: placement.dockClearance
        )
    }

    /// Vertical and horizontal points a dock band took out of the work area, for the log line.
    private func dockReserve(for screen: NSScreen) -> (vertical: Double, horizontal: Double) {
        let area = workArea(for: screen)
        return (
            max(0, screen.visibleFrame.height - area.height),
            max(0, screen.visibleFrame.width - area.width)
        )
    }

    private var dockBandsSignature: String {
        dockBands.map { band in
            "\(band.displayUUID):\(band.rect.x),\(band.rect.y),\(band.rect.width),"
                + "\(band.rect.height),\(band.autoHide)"
        }.joined(separator: ";")
    }

    /// Per screen: each display can sit next to a different dock, or none at all.
    private func geometrySummary(for screen: NSScreen) -> String {
        let reserve = dockReserve(for: screen)
        return "dockReserve=\(Int(reserve.vertical + reserve.horizontal))pt "
            + "policy=\(placement.dockClearance.rawValue) overlap=\(placement.overlap.rawValue) "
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
        let policySignature = "\(placement.dockClearance.rawValue)|\(placement.overlap.rawValue)|\(dockBandsSignature)"
        let policyChanged = policySignature != lastNativePolicy
        lastNativePolicy = policySignature

        for (index, screen) in screens.enumerated() {
            let screenID = index + 1
            for layer in WidgetLayer.allCases {
                let key = "\(screenID)-\(layer.rawValue)"
                let name = WidgetLayerName(rawValue: layer.rawValue) ?? .foreground
                let plan = NativeRenderPlan.plan(
                    widgets: state.widgets.values.map { (id: $0.id, path: $0.filePath) },
                    settings: { state.settings(for: $0) },
                    screen: screenID,
                    layer: name
                )
                switch plan {
                case .native(let kinds):
                    webOwned.insert(key)
                    let area = workArea(for: screen)
                    let canvas = NativeWidgetSize(width: Double(area.width), height: Double(area.height))
                    if let existing = nativeCanvases[key] {
                        let moved = existing.window.frame != area
                        if moved {
                            existing.window.setFrame(area, display: true)
                            existing.controller.view.frame = CGRect(origin: .zero, size: area.size)
                        }
                        if moved || existing.controller.kinds != kinds || policyChanged {
                            existing.controller.present(
                                kinds, canvas: canvas, overlap: placement.overlap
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
                    let controller = NativeWidgetCanvasController()
                    controller.view.autoresizingMask = [.width, .height]
                    controller.view.frame = CGRect(origin: .zero, size: area.size)
                    controller.present(kinds, canvas: canvas, overlap: placement.overlap)
                    window.contentView = controller.view
                    window.orderFrontRegardless()
                    wanted[key] = (window, controller)
                    NSLog("native: mounted layer %@ work=%dx%d window=%dx%d %@ canvas=%@", key,
                          Int(area.width), Int(area.height),
                          Int(window.frame.width), Int(window.frame.height),
                          geometrySummary(for: screen), controller.summary)
                case .web(let reason):
                    NSLog("native: layer %@ stays on the web page (%@ has no native renderer)", key, reason)
                case .empty:
                    break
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
        warnAboutOverlaps()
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
        for entry in nativeCanvases.values {
            let frames = entry.controller.placements.map {
                (id: $0.kind.rawValue,
                 rect: CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height))
            }
            for i in frames.indices where i + 1 < frames.count {
                for j in frames.indices where j > i {
                    guard frames[i].rect.intersects(frames[j].rect) else { continue }
                    pairs += 1
                    if example.isEmpty { example = "\(frames[i].id) and \(frames[j].id)" }
                }
            }
        }
        guard pairs > 0 else {
            lastOverlapSignature = ""
            return
        }
        let signature = "\(pairs)|\(example)"
        guard signature != lastOverlapSignature else { return }
        lastOverlapSignature = signature
        NSLog("overlap: %d pair(s), e.g. %@", pairs, example)
        guard WidgetPlacementPreferences.load(defaults: defaults).warnOnOverlap else { return }
        WarningToastPresenter.show(
            "\(pairs) widget pair\(pairs == 1 ? "" : "s") overlap — \(example). "
                + "Settings › Widgets can spread them out, or switch this warning off.",
            symbol: "rectangle.on.rectangle"
        )
    }

    /// One line for the menu bar: whether KatiKati's dock is known and whether widgets clear it.
    public var dockStatus: String {
        guard let screen = NSScreen.main else { return "No display" }
        let prefs = WidgetPlacementPreferences.load(defaults: defaults)
        let bands = bridge.katiKatiState?.dockBands ?? []
        guard !bands.isEmpty else {
            return prefs.dockClearance == .keepClear
                ? "KatiKati dock: not published — start KatiKati to share it"
                : "KatiKati dock: not published, widgets may sit behind it"
        }
        let area = WidgetWorkArea.area(
            screen: screen.frame, visible: screen.visibleFrame,
            bands: bands, clearance: prefs.dockClearance
        )
        let reserved = Int(max(0, screen.visibleFrame.height - area.height).rounded())
        return prefs.dockClearance == .keepClear
            ? "KatiKati dock: \(reserved) pt reserved, widgets keep clear"
            : "KatiKati dock: \(reserved) pt, widgets may sit behind it"
    }

    /// Writes where the cards actually are into `wijeti-state.json`, in Cocoa screen points, so
    /// KatiKati can see that Wijeti's desktop is laid out and where. Only a real change writes:
    /// this runs every second, and the bridge posts a notification per write.
    @MainActor
    private func publishWidgets() {
        let layout = WidgetLayoutPublication(
            dockClearance: placement.dockClearance.rawValue,
            overlap: placement.overlap.rawValue
        )
        let screens = NSScreen.screens
        var publications: [WidgetPublication] = []
        for (key, entry) in nativeCanvases.sorted(by: { $0.key < $1.key }) {
            guard let screenID = Int(key.split(separator: "-").first ?? ""),
                  screenID >= 1, screenID <= screens.count else { continue }
            let area = workArea(for: screens[screenID - 1])
            for card in entry.controller.placements {
                publications.append(WidgetPublication(
                    id: card.kind.rawValue,
                    title: card.kind.rawValue,
                    screens: [screenID],
                    inBackground: key.hasSuffix(WidgetLayer.background.rawValue),
                    frame: WidgetSlot(
                        x: area.minX + card.x,
                        // Placements are top-left based; the bridge is Cocoa bottom-left.
                        y: area.maxY - card.y - card.height,
                        width: card.width,
                        height: card.height
                    )
                ))
            }
        }
        let signature = layout.dockClearance + "|" + layout.overlap + "|"
            + publications.map { "\($0.id)@\($0.frame?.x ?? 0),\($0.frame?.y ?? 0),\($0.frame?.width ?? 0)x\($0.frame?.height ?? 0)" }
                .joined(separator: ";")
        guard signature != lastPublishedWidgets else { return }
        lastPublishedWidgets = signature
        bridge.publishWidgets(publications, layout: layout)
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
                    let controller = WidgetWebViewController(argvPath: argvPath)
                    controller.webView.autoresizingMask = [.width, .height]
                    controller.webView.frame = CGRect(origin: .zero, size: area.size)
                    controller.onOpenExternal = openExternal
                    window.contentView = controller.webView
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
            entry.window.orderOut(nil)
            entry.window.close()
        }
        windows = wanted
        NSLog(
            "screens synced: %d window(s) across %d screen(s) work=%dx%d %@",
            wanted.count,
            screens.count,
            Int(areas.first?.width ?? 0),
            Int(areas.first?.height ?? 0),
            geometrySummary(for: screens.first ?? NSScreen.main ?? NSScreen.screens[0])
        )
    }

    public var allWindows: [WidgetWindow] {
        windows.values.sorted {
            ($0.screen, $0.layer.rawValue) < ($1.screen, $1.layer.rawValue)
        }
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
