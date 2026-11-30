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
    private var windows: [String: WidgetWindow] = [:]
    private var lastPort: Int?
    /// Signature of the last applied screen layout, so a state poll that changes nothing can
    /// be ignored. See `apply(port:)`.
    private var lastLayout: [CGRect] = []
    private var lastPortApplied: Int?
    /// The last state poll, so a layer can be re-planned when the widget set changes.
    private var lastState: WidgetStateResponse?
    /// One native canvas per screen/layer that is drawn natively, keyed like `windows`.
    private var nativeCanvases: [String: (window: DesktopWindow, controller: NativeWidgetCanvasController)] = [:]
    private var screenObserver: NSObjectProtocol?

    public init(argvPath: String, openExternal: @escaping (URL) -> Void) {
        self.argvPath = argvPath
        self.openExternal = openExternal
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
                    if let existing = nativeCanvases[key] {
                        if existing.controller.kinds != kinds {
                            existing.controller.present(kinds)
                        }
                        wanted[key] = existing
                        continue
                    }
                    let window = DesktopWindow(frame: screen.frame)
                    window.apply(type: layer.windowType)
                    let controller = NativeWidgetCanvasController()
                    controller.view.autoresizingMask = [.width, .height]
                    controller.view.frame = screen.frame
                    controller.present(kinds)
                    window.contentView = controller.view
                    window.orderFrontRegardless()
                    wanted[key] = (window, controller)
                    NSLog("native: mounted layer %@ with %@", key, controller.summary)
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
    }

    /// Reconciles the desktop windows with the current screens and layers.
    ///
    /// This is driven by the 1 Hz state poll, but its only inputs are the screen layout and the
    /// server port — `coordinator.apply(state:port:)` ignores the state entirely. Framing,
    /// ordering and re-compositing two screen-sized transparent surfaces every single second
    /// was therefore pure waste, and re-fronting the windows on a timer can fight the user’s
    /// own window ordering. A changed layout or port is what actually requires the work.
    private func apply(port: Int) {
        let screens = NSScreen.screens
        let layout = screens.map(\.frame)
        guard layout != lastLayout || port != lastPortApplied else { return }
        // Existing web views point at the old server; rebuild them rather than leaving them dead.
        if let previous = lastPortApplied, previous != port {
            closeAllWindows()
        }
        lastLayout = layout
        lastPortApplied = port
        var wanted: [String: WidgetWindow] = [:]

        for (index, screen) in screens.enumerated() {
            let screenID = index + 1
            for layer in WidgetLayer.allCases {
                let key = "\(screenID)-\(layer.rawValue)"
                let entry: WidgetWindow
                if let existing = windows[key] {
                    // Only redraw when the geometry actually moved.
                    if existing.window.frame != screen.frame {
                        existing.window.setFrame(screen.frame, display: true)
                    }
                    entry = existing
                } else {
                    let window = DesktopWindow(frame: screen.frame)
                    window.apply(type: layer.windowType)
                    let controller = WidgetWebViewController(argvPath: argvPath)
                    controller.webView.autoresizingMask = [.width, .height]
                    controller.webView.frame = screen.frame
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
            "screens synced: %d window(s) across %d screen(s)",
            wanted.count,
            screens.count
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
