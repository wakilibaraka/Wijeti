import AppKit
import Foundation
import SwiftUI
import WijetiCore

/// Renders a bundled preset for previewing without installing it: a private, throwaway
/// widget server pointed at a scratch directory that holds only the selected preset,
/// plus the same widget client the desktop uses. The real widget directory, settings,
/// and running server are never touched — swap the selection and the server's file
/// watcher re-bundles in place.
@MainActor
final class WidgetPreviewController {
    let webViewController: WidgetWebViewController

    var onStatus: ((String) -> Void)?
    var onReadyChange: ((Bool) -> Void)?
    /// Called when the preview cannot be shown at all (missing preset, scratch directory
    /// failure, page load failure). The pane turns this into an explained state with a retry,
    /// rather than showing an endless "Preparing preview…".
    var onFailure: ((String) -> Void)?

    private let platform: AppKitPlatform
    private let loginShell: () -> Bool
    private let root: URL
    private let widgetsDirectory: URL
    private let settingsDirectory: URL
    private let authToken = HostSocket.generateAuthToken()

    private var supervisor: ServerSupervisor?
    private var port: Int?
    private var selectedID: String?
    private var selectedTitle = ""
    private var hasLoadedPage = false

    /// Set when the selection is a preset with a native renderer: the private widget server is
    /// not started at all and the pane shows the SwiftUI card instead of a page.
    private(set) var nativeKind: NativeWidgetKind?
    private var nativeHost: NSHostingView<NativeWidgetPreviewView>?
    private let bridge = BridgeHost()
    private(set) var nativeSummary: String?

    /// The view the preview pane mounts. Native presets never reach the web view.
    var surface: NSView { nativeHost ?? webViewController.webView }
    var isNative: Bool { nativeKind != nil }
    var nativeTitle: String { selectedTitle }

    init(platform: AppKitPlatform, loginShell: @escaping () -> Bool) {
        self.platform = platform
        self.loginShell = loginShell
        // Deliberately *not* the temp directory: `/var/folders` is a symlink to
        // `/private/var/folders`, so the server's file watcher reports event paths that
        // do not string-match the `-d` root — widget ids then gain a `private-` prefix
        // and removals never match. A caches path has no such mismatch.
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let root = base
            .appendingPathComponent("Wijeti", isDirectory: true)
            .appendingPathComponent("Preview-\(UUID().uuidString)", isDirectory: true)
        self.root = root
        self.widgetsDirectory = root.appendingPathComponent("widgets", isDirectory: true)
        self.settingsDirectory = root.appendingPathComponent("settings", isDirectory: true)
        webViewController = WidgetWebViewController(argvPath: platform.serverExecutable.path, authToken: authToken)
        webViewController.onOpenExternal = { platform.openExternal($0) }
    }

    // MARK: - Selection

    /// Selects a preset to preview, starting the private server on first use.
    func show(_ preset: Preset, from presetsDirectory: URL) {
        if let kind = NativeWidgetRouting.kind(forPresetID: preset.id) {
            showNative(kind, preset: preset)
            return
        }
        nativeKind = nil
        nativeHost = nil
        nativeSummary = nil
        let rootPrefix = presetsDirectory.canonicalPathURL.path
        let normalizedPrefix = rootPrefix.hasSuffix("/") ? rootPrefix : rootPrefix + "/"
        let source = presetsDirectory.appendingPathComponent(preset.id)
        guard !preset.id.isEmpty,
              preset.id != ".",
              preset.id != "..",
              !preset.id.contains("/"),
              !preset.id.contains("\\"),
              !preset.id.contains("\0"),
              source.canonicalPathURL.path.hasPrefix(normalizedPrefix) else {
            let message = "Invalid preset identifier."
            onStatus?(message)
            onFailure?(message)
            return
        }
        guard FileManager.default.fileExists(atPath: source.path) else {
            let message = "\(preset.title) is missing from the library folder."
            onStatus?(message)
            onFailure?(message)
            return
        }
        selectedID = preset.id
        selectedTitle = preset.title
        do {
            try prepareScratchDirectories()
            try copyPreset(named: preset.id, from: source)
        } catch {
            let message = "Preview failed: \(error.localizedDescription)"
            onStatus?(message)
            onFailure?(message)
            return
        }
        if supervisor != nil, let port {
            // The server watches the scratch directory, so the copy above is enough:
            // the client swaps widgets live, without a reload.
            onStatus?(hasLoadedPage ? "Previewing \(preset.title)" : "Loading \(preset.title)…")
            if !hasLoadedPage { loadPage(port: port) }
        } else {
            onStatus?("Starting preview…")
            startServer()
        }
    }

    /// Renders a shipped preset natively. The server is retired for these presets, so no page is
    /// started and the web view is never asked to draw the card.
    @MainActor
    private func showNative(_ kind: NativeWidgetKind, preset: Preset) {
        supervisor?.stop()
        supervisor = nil
        port = nil
        hasLoadedPage = false
        nativeKind = kind
        selectedID = preset.id
        selectedTitle = preset.title
        // `kind.samplesGPU` (not `true`): only the GPU card pays for the driver read while it is
        // the preview selection. Every other native preset leaves IOKit alone.
        let data = NativeWidgetCanvasController.liveData(
            from: bridge,
            includeGPU: kind.samplesGPU,
            includeTelemetry: kind.samplesTelemetry,
            includeNetwork: kind == .networkSpeed,
            includeHostMetrics: kind == .battery || kind == .diskLoad,
            includePhoto: kind == .photo
        )
        nativeHost = NSHostingView(rootView: NativeWidgetPreviewView(kind: kind, data: data))
        // Size the card now: `snapshot()` runs before the pane has laid the host out, and a
        // zero-sized host produced no PNG for any native preset.
        let card = NativeWidgetLayout.size(for: kind)
        nativeHost?.frame = CGRect(x: 0, y: 0, width: card.width, height: card.height)
        nativeHost?.autoresizingMask = [.width, .height]
        let summary = "native preview: \(kind.rawValue) title=\(preset.title) "
            + "city=\(data.cityName ?? "nil") track=\(data.trackTitle ?? "nil")"
        nativeSummary = summary
        NSLog("%@", summary)
        onReadyChange?(true)
        onStatus?("Previewing \(preset.title) natively")
    }

    /// Snapshots whichever surface is live.
    func snapshot(completion: @escaping (NSImage?) -> Void) {
        guard let host = nativeHost else {
            webViewController.snapshot(completion: completion)
            return
        }
        let bounds = host.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = host.bitmapImageRepForCachingDisplay(in: bounds) else {
            return completion(nil)
        }
        host.cacheDisplay(in: bounds, to: rep)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        completion(image)
    }

    /// Restarts the preview after the library window was closed (which stops it):
    /// the caller re-issues `show` with its stored selection.

    func stop() {
        nativeKind = nil
        nativeHost = nil
        nativeSummary = nil
        supervisor?.stop()
        supervisor = nil
        port = nil
        hasLoadedPage = false
        selectedID = nil
        webViewController.webView.stopLoading()
        webViewController.stopGeolocation()
        try? FileManager.default.removeItem(at: root)
        onReadyChange?(false)
        onStatus?("Preview stopped")
    }

    deinit {
        MainActor.assumeIsolated {
            webViewController.shutdown()
        }
    }

    // MARK: - Private server

    private func startServer() {
        guard supervisor == nil else { return }
        // Resolve symlinks so the `-d` root string-matches every path the watcher
        // reports (see the init note); ids and removals then line up exactly.
        let widgets = widgetsDirectory.resolvingSymlinksInPath().path
        let settings = settingsDirectory.resolvingSymlinksInPath().path
        let script = platform.serverScript.path
        let loginShell = self.loginShell
        let supervisor = ServerSupervisor(
            // Offset from the main server's range so the two port walks never cross.
            basePort: platform.initialServerPort + 100,
            executable: platform.serverExecutable,
            argumentsForPort: { port in
                [script, "-d", widgets, "-p", String(port), "-s", settings]
                    + (loginShell() ? ["--login-shell"] : [])
            },
            launcher: platform.makeProcessLauncher(),
            environment: ["WIJETI_AUTH_TOKEN": authToken],
            log: { message in NSLog("%@", message) }
        )
        supervisor.onServerStarted = { [weak self] port in
            guard let self else { return }
            self.port = port
            guard self.selectedID != nil else { return }
            if self.hasLoadedPage {
                self.onStatus?("Previewing \(self.selectedTitle)")
            }
            self.loadPage(port: port)
        }
        supervisor.onServerStopped = { [weak self] in
            self?.port = nil
        }
        self.supervisor = supervisor
        _ = supervisor.start()
    }

    private func loadPage(port: Int) {
        webViewController.onLoadFinished = { [weak self] in
            guard let self else { return }
            self.hasLoadedPage = true
            self.onReadyChange?(true)
            self.onStatus?("Previewing \(self.selectedTitle)")
        }
        webViewController.onLoadFailure = { [weak self] error in
            let message = "Preview couldn't load: \(error.localizedDescription)"
            self?.onStatus?(message)
            self?.onFailure?(message)
        }
        webViewController.load(url: URL(string: "http://127.0.0.1:\(port)/1/foreground")!)
    }

    // MARK: - Scratch directory

    private func prepareScratchDirectories() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: widgetsDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: settingsDirectory, withIntermediateDirectories: true)
    }

    /// Exactly one preset lives in the scratch widget directory: clearing it first
    /// guarantees the preview shows only the selection (and the watcher sees the swap).
    private func copyPreset(named id: String, from source: URL) throws {
        let fm = FileManager.default
        for entry in (try? fm.contentsOfDirectory(atPath: widgetsDirectory.path)) ?? [] {
            try fm.removeItem(at: widgetsDirectory.appendingPathComponent(entry))
        }
        try fm.copyItem(at: source, to: widgetsDirectory.appendingPathComponent(id))
    }
}
