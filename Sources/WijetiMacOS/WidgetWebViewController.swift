import AppKit
import Foundation
import WebKit
import WijetiCore

/// Hosts one widget web view and speaks the two message-handler channels the widget
/// client expects. Ported from `UBWebViewController`.
final class WidgetWebViewController: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    let webView: DropWebView

    var onOpenExternal: ((URL) -> Void)?
    var onLoadFinished: (() -> Void)?
    var onLoadFailure: ((Error) -> Void)?
    /// Runs a page drop through the delivery path and answers with what to tell the widget.
    /// `nil` (the in-app preview) means the page never claims a drop.
    var onDrop: ((WidgetDropPayload, @escaping (WidgetDropOutcome) -> Void) -> Void)?

    private let geolocation = GeolocationBridge()
    private var mainURL: URL?
    private weak var window: NSWindow?
    private var isShutDown = false

    private static let viewportStyleScript = """
    (function(){
      function inject(){
        var target = document.head || document.documentElement;
        if (!target) return false;
        var style = document.createElement('style');
        style.textContent = 'html,body{overflow:hidden !important;margin:0 !important;background:transparent !important;}';
        target.appendChild(style);
        return true;
      }
      if (!inject()) document.addEventListener('DOMContentLoaded', inject, { once: true });
    })();
    """

    /// The JSX drop contract, page side.
    ///
    /// A drop is owned by the widget element under the pointer (`data-widget-id`, then an `id`
    /// on a `.widget`). The page does not decide whether the widget accepts the kind — it sends
    /// name, MIME and bytes, and the native side checks the widget's `widget.json` `drop` list.
    /// On acceptance the page receives a `wijeti-drop` CustomEvent with the staged paths and the
    /// id of the widget the drop resolved to, so a page hosting several widgets can tell whose
    /// drop it is.
    static let dropScript = """
    (function(){
      if (window.__wijetiDropInstalled) return;
      window.__wijetiDropInstalled = true;
      function ownerOf(el){
        while (el && el.nodeType === 1) {
          var id = el.getAttribute && el.getAttribute('data-widget-id');
          if (!id && el.classList && el.classList.contains('widget')) id = el.id;
          if (id) return id;
          if (el === document.body) break;
          el = el.parentElement;
        }
        return null;
      }
      function readFiles(files, done){
        var out = [], i = 0;
        function next(){
          if (i >= files.length || out.length >= 20) { done(out); return; }
          var f = files[i++];
          if (f.size > 8 * 1024 * 1024) { next(); return; }
          var reader = new FileReader();
          reader.onload = function(){
            var s = String(reader.result || '');
            var comma = s.indexOf(',');
            out.push({name: f.name, type: f.type || '', base64: comma >= 0 ? s.slice(comma + 1) : ''});
            next();
          };
          reader.onerror = function(){ next(); };
          reader.readAsDataURL(f);
        }
        next();
      }
      document.addEventListener('dragover', function(e){
        if (ownerOf(e.target)) { e.preventDefault(); }
      }, true);
      document.addEventListener('drop', function(e){
        var owner = ownerOf(e.target);
        if (!owner) return;
        e.preventDefault(); e.stopPropagation();
        var dt = e.dataTransfer, text = '';
        try { text = dt.getData('text/plain') || ''; } catch (err) { text = ''; }
        var list = dt.files ? Array.prototype.slice.call(dt.files) : [];
        readFiles(list, function(files){
          try {
            window.webkit.messageHandlers.wijetiDrop.postMessage({widgetID: owner, text: text, files: files});
          } catch (err) {}
        });
      }, true);
      window.__wijetiDropOwnerAt = function(x, y){
        var el = document.elementFromPoint(x, y);
        return el ? ownerOf(el) : null;
      };
      window.__wijetiDropEvent = function(paths, text, widgetID){
        window.dispatchEvent(new CustomEvent('wijeti-drop', {
          detail: {widgetID: widgetID || '', paths: paths || [], text: text || ''}
        }));
      };
    })();
    """

    static func userScriptSources(argvPath: String, authToken: String?) -> [String] {
        var scripts = [
            uebersichtGeolocationScript,
            // Old widgets shell out through `process.argv[0]`, which does not exist in a
            // browser. `UBWebViewController` injected the same shim.
            "process = {argv: [\(jsonStringLiteral(argvPath))]};",
        ]
        if let authToken, !authToken.isEmpty {
            scripts.append("window.__WIJETI_TOKEN__ = \(jsonStringLiteral(authToken));")
        }
        // Imported widgets often hardcode their own position and can grow scrollbars when the
        // host frame changes. The desktop window is the sole placement authority once the user
        // edits a widget, and the page itself must never scroll behind the wallpaper.
        scripts.append(viewportStyleScript)
        scripts.append(dropScript)
        // A widget that throws leaves a blank, transparent window with nothing to read in
        // the log. Surfacing the message in the title means `page probe` below reports it.
        scripts.append("window.addEventListener('error', function (e) { document.title = 'jserror: ' + e.message; });")
        return scripts
    }

    init(argvPath: String, authToken: String? = nil) {
        let controller = WKUserContentController()
        let config = WKWebViewConfiguration()
        config.userContentController = controller

        webView = DropWebView(frame: .zero, configuration: config)
        super.init()

        controller.add(self, name: "uebersicht")
        controller.add(self, name: "wijetiDrop")
        controller.add(geolocation, name: "geolocation")
        for source in Self.userScriptSources(argvPath: argvPath, authToken: authToken) {
            controller.addUserScript(
                WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            )
        }

        webView.navigationDelegate = self
        webView.dropOwner = self
        // A transparent web view is what lets widgets float on the wallpaper, and macOS offers
        // no public API for it. `underPageBackgroundColor` is *not* a substitute — it only
        // paints the area behind the page, and substituting it here was measured leaving the
        // widget layer 100% opaque, which would put an opaque sheet over the desktop. The
        // private key is therefore used deliberately, and the supported property is set too
        // for the overscroll area.
        //
        // This is verified rather than assumed: `--snapshot-dir` writes the composited widget
        // layer as a PNG, and its transparent fraction is the regression check for this line.
        webView.setValue(false, forKey: "drawsBackground")
        webView.underPageBackgroundColor = .clear
        webView.isInspectable = DeveloperMode.isEnabled
    }

    /// `window` is the desktop window (nil in the in-app preview, where mouse-event
    /// toggling has no meaning — the preview is a normal view, not an overlay).
    func load(url: URL, in window: NSWindow? = nil) {
        mainURL = url
        self.window = window
        webView.load(URLRequest(url: url))
    }

    func reload() {
        guard let mainURL else { return }
        webView.load(URLRequest(url: mainURL))
    }

    /// Ids the native canvas already draws. A mixed layer keeps the page for its community
    /// widgets, so the page must stop painting the same preset the native canvas paints.
    /// A stylesheet (rather than per-element hiding) also covers elements the page adds later.
    private(set) var nativeOwnedWidgetIDs: Set<String> = []

    func setNativeOwnedWidgets(_ ids: Set<String>) {
        guard ids != nativeOwnedWidgetIDs else { return }
        nativeOwnedWidgetIDs = ids
        applyNativeOwnedWidgetStyle()
    }

    private func applyNativeOwnedWidgetStyle() {
        let selectors = nativeOwnedWidgetIDs.map { id -> String in
            let escaped = id.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "[data-widget-id=\"\(escaped)\"], [id=\"\(escaped)\"]"
        }
        let css = selectors.isEmpty ? "" : selectors.joined(separator: ",") + " { display: none !important; }"
        guard let data = try? JSONSerialization.data(withJSONObject: [css]),
              let json = String(data: data, encoding: .utf8)
        else { return }
        webView.evaluateJavaScript(
            """
            (function(css){
              var el = document.getElementById('wijeti-native-owned');
              if (!el) {
                el = document.createElement('style');
                el.id = 'wijeti-native-owned';
                (document.head || document.documentElement).appendChild(el);
              }
              el.textContent = css;
            })(\(json)[0])
            """
        ) { _, error in
            if let error {
                NSLog("native-owned style failed: %@", error.localizedDescription)
            }
        }
    }

    /// Moves and sizes imported widgets inside the page. The native window stays screen-sized,
    /// so a widget's own `top`/`left`/`right`/`bottom` rules are overridden and its element is
    /// placed with a transform in display-local points.
    func apply(geometries: [String: WidgetGeometry]) {
        guard !geometries.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: geometries.mapValues { geometry in
                  ["x": geometry.x, "y": geometry.y, "width": geometry.width,
                   "height": geometry.height, "scale": geometry.contentScale,
                   "z": geometry.zIndex]
              }),
              let json = String(data: data, encoding: .utf8)
        else { return }
        let script = """
        (function(g){for (var id in g) { var el = document.getElementById(id); if (!el) continue;
          var v = g[id], s = el.style;
          s.setProperty('position','absolute','important');
          s.setProperty('top','0','important'); s.setProperty('left','0','important');
          s.setProperty('right','auto','important'); s.setProperty('bottom','auto','important');
          s.setProperty('margin','0','important');
          s.setProperty('transform','translate3d(' + v.x + 'px,' + v.y + 'px,0) scale(' + v.scale + ')','important');
          s.setProperty('transform-origin','top left','important');
          s.setProperty('width', v.width + 'px','important');
          s.setProperty('height', v.height + 'px','important');
          s.setProperty('overflow','hidden','important');
          s.setProperty('z-index', String(1000 + (v.z || 0)),'important');
          s.setProperty('--wijeti-width', v.width + 'px');
          s.setProperty('--wijeti-height', v.height + 'px');
        } window.dispatchEvent(new Event('resize')); })(\(json));
        """
        webView.evaluateJavaScript(script)
    }

    /// Removes the editor's inline overrides so the widget's own CSS positions it again.
    func clearGeometry(ids: [String]) {
        guard !ids.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: ids),
              let json = String(data: data, encoding: .utf8) else { return }
        let script = """
        (function(ids){ids.forEach(function(id){var el=document.getElementById(id);if(!el)return;
          ['position','top','left','right','bottom','margin','transform','transform-origin',
           'width','height','overflow','z-index','--wijeti-width','--wijeti-height']
            .forEach(function(p){el.style.removeProperty(p);});});
          window.dispatchEvent(new Event('resize'));})(\(json));
        """
        webView.evaluateJavaScript(script)
    }

    /// Reads the laid-out rectangles of the requested widget elements, so the native editor
    /// overlay and the dock warning can see widgets the host does not draw itself. Points,
    /// top-left origin.
    ///
    /// The page marks every container with `data-widget-id`; older bundles only set `id`, and a
    /// widget is free to call itself "widget", so the reader also walks the `.widget` containers
    /// and hands the ones it cannot name to the ids still missing, in DOM order.
    func captureFrames(ids: [String], completion: @escaping ([String: CGRect]) -> Void) {
        guard !ids.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: ids),
              let json = String(data: data, encoding: .utf8)
        else { completion([:]); return }
        let script = """
        (function(ids){
          var wanted = {}; ids.forEach(function(id){ wanted[id] = true; });
          var out = {}, loose = [];
          var els = document.querySelectorAll('[data-widget-id], .widget');
          Array.prototype.forEach.call(els, function(el){
            var r = el.getBoundingClientRect();
            if (!(r.width > 0 && r.height > 0)) return;
            var box = {x: r.x, y: r.y, w: r.width, h: r.height};
            var key = el.getAttribute('data-widget-id') || el.id;
            if (key && wanted[key] && out[key] === undefined) { out[key] = box; }
            else { loose.push(box); }
          });
          var missing = ids.filter(function(id){ return out[id] === undefined; });
          loose.forEach(function(box){ var next = missing.shift(); if (next) out[next] = box; });
          return out;
        })(\(json))
        """
        webView.evaluateJavaScript(script) { value, _ in
            guard let raw = value as? [String: [String: Double]] else { completion([:]); return }
            var frames: [String: CGRect] = [:]
            for (id, rect) in raw {
                frames[id] = CGRect(x: rect["x"] ?? 0, y: rect["y"] ?? 0,
                                    width: rect["w"] ?? 0, height: rect["h"] ?? 0)
            }
            completion(frames)
        }
    }

    /// Proportional zoom for ⌘-scroll; the editor uses window resize for frame edits instead.
    func setZoom(_ zoom: Double) {
        webView.pageZoom = min(max(zoom, 0.5), 2.5)
    }

    /// Nudges WebKit to repaint, which a transparent desktop-level window otherwise skips
    /// when the wallpaper or Space changes underneath it (`-[UBWebViewController redraw]`).
    func forceRedraw() {
        webView.evaluateJavaScript(
            "document.documentElement.style.transform = 'scale(1)';" +
            "requestAnimationFrame(function() { document.documentElement.style.transform = ''; });"
        )
    }

    func snapshot(completion: @escaping (NSImage?) -> Void) {
        webView.takeSnapshot(with: nil) { [weak self] image, _ in
            if let image {
                completion(image)
                return
            }
            // WebKit refuses a snapshot while the window is not on screen (another Space,
            // a locked display, a full-screen app over the desktop). The print renderer does
            // not need a backing store, so the automated check still gets pixels.
            guard let self else { completion(nil); return }
            self.snapshotViaPDF(completion: completion)
        }
    }

    private func snapshotViaPDF(completion: @escaping (NSImage?) -> Void) {
        webView.createPDF { result in
            guard case let .success(data) = result,
                  let document = NSPDFImageRep(data: data),
                  let page = document.pageCount > 0 ? NSImage(size: document.bounds.size) : nil
            else {
                completion(nil)
                return
            }
            page.lockFocus()
            document.draw(in: document.bounds)
            page.unlockFocus()
            completion(page)
        }
    }

    /// Set by the coordinator from the Interactive Widgets switch.
    var widgetsInteractive = false

    // MARK: - WKScriptMessageHandler

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "wijetiDrop" {
            handleDropMessage(message.body)
            return
        }
        guard message.name == "uebersicht", let body = message.body as? String else { return }
        switch body {
        case "widgetEnter":
            window?.ignoresMouseEvents = !widgetsInteractive
        case "widgetLeave":
            // With Interactive Widgets on, leaving the hovered element must not close the window
            // again — the desktop stays yours only while the switch is off.
            window?.ignoresMouseEvents = !widgetsInteractive
        default:
            break
        }
    }

    // MARK: - Drops

    private func handleDropMessage(_ body: Any) {
        guard let dictionary = body as? [String: Any],
              let payload = WidgetDropPayload(dictionary: dictionary)
        else {
            NSLog("drop: unreadable payload")
            return
        }
        guard let onDrop else {
            NSLog("drop: no delivery path for %@", payload.widgetID)
            return
        }
        onDrop(payload) { [weak self] outcome in
            MainActor.assumeIsolated {
                switch outcome {
                case .rejected(let reason):
                    NSLog("drop: rejected %@ — %@", payload.widgetID, reason)
                case .delivered(let paths, let text):
                    NSLog("drop: delivered %d file(s) to %@", paths.count, payload.widgetID)
                    self?.dispatchDropEvent(paths: paths, text: text, widgetID: payload.widgetID)
                }
            }
        }
    }

    /// The native half of the drop contract: WebKit hands this view the AppKit drag session when
    /// the user drops files or text on a widget, including drags that never reach the DOM. The
    /// owning widget is looked up at the cursor, then the payload takes the same validated path
    /// as a page drop.
    func performDrag(_ info: NSDraggingInfo, in view: DropWebView) -> Bool {
        guard let onDrop else { return false }
        let pasteboard = info.draggingPasteboard
        var files: [WidgetDropPayload.File] = []
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true,
        ]) as? [URL] ?? []
        for url in urls.prefix(20) {
            if let file = WidgetDropPayload.file(fromFileURL: url, maximumBytes: 8 * 1024 * 1024) {
                files.append(file)
            }
        }
        let text = pasteboard.string(forType: .string)
        guard !files.isEmpty || !(text?.isEmpty ?? true) else { return false }

        let location = view.convert(info.draggingLocation, from: nil)
        let script = "window.__wijetiDropOwnerAt(\(location.x.rounded()), \(location.y.rounded()))"
        view.evaluateJavaScript(script) { [weak self] result, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let error {
                    NSLog("drop: owner lookup failed — %@", error.localizedDescription)
                    return
                }
                guard let widgetID = result as? String, !widgetID.isEmpty else {
                    NSLog("drop: no widget under the cursor")
                    return
                }
                let payload = WidgetDropPayload(widgetID: widgetID, text: text, files: files)
                onDrop(payload) { outcome in
                    MainActor.assumeIsolated {
                        switch outcome {
                        case .rejected(let reason):
                            NSLog("drop: rejected %@ — %@", widgetID, reason)
                        case .delivered(let paths, let body):
                            NSLog("drop: delivered %d file(s) to %@", paths.count, widgetID)
                            self.dispatchDropEvent(paths: paths, text: body, widgetID: widgetID)
                        }
                    }
                }
            }
        }
        return true
    }

    /// Hands the page the staged paths and the widget they belong to. A widget that listens for
    /// `wijeti-drop` decides what to do with them; one that ignores the event has still received
    /// the file safely.
    ///
    /// `widgetID` is the id the drop resolved to — the `data-widget-id` of the element under the
    /// pointer. One page hosts every widget on a screen, so the event is page-wide and this is how
    /// a widget tells its own drop from a neighbour's.
    private func dispatchDropEvent(paths: [String], text: String?, widgetID: String) {
        let detail: [String: Any] = ["paths": paths, "text": text ?? "", "widgetID": widgetID]
        guard let data = try? JSONSerialization.data(withJSONObject: detail),
              let json = String(data: data, encoding: .utf8) else { return }
        webView.evaluateJavaScript(
            "window.__wijetiDropEvent(\\(json).paths, \\(json).text, \\(json).widgetID);"
        ) { _, error in
            if let error {
                NSLog("drop: event dispatch failed — %@", error.localizedDescription)
            }
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        NSLog("loaded %@", webView.url?.absoluteString ?? "")
        // A reload drops the injected stylesheet, so put it back before anything is captured.
        applyNativeOwnedWidgetStyle()
        logPageProbe()
        // The widget client inserts widgets over its websocket after the navigation finishes, so
        // a probe taken here sees an empty body. One delayed probe reports what actually painted.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.logPageProbe()
        }
        onLoadFinished?()
    }

    /// `readyState|childNodes|htmlLength|title|appearance|visible widget ids`.
    ///
    /// A child count of 0 means the widget client received no widgets — the server could not
    /// bundle them, or no widget is visible on this screen/layer. The appearance field is the
    /// only way to see from a log whether the page is in dark mode, which widget CSS keys off
    /// via `prefers-color-scheme`. The id list shows what the page actually laid out.
    private func logPageProbe() {
        // `offsetParent` is null for every `position: fixed` widget, which is what the bundled
        // presets use, so visibility is judged from the laid-out client rects instead.
        webView.evaluateJavaScript(
            "[document.readyState, document.body ? document.body.children.length : -1,"
                + " document.body ? document.body.innerHTML.length : -1, document.title,"
                + " window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light',"
                + " Array.prototype.filter.call(document.querySelectorAll('[data-widget-id], .widget'),"
                + " function(el){ return el.getClientRects().length > 0; })"
                + ".map(function(el){ return el.getAttribute('data-widget-id') || el.id; }).join(',')]"
                + ".join('|')"
        ) { value, error in
            // NSLog's C variadics are unavailable inside this escaping closure; interpolate.
            let appearance = NSApp.effectiveAppearance.name.rawValue
            NSLog("%@", "page probe: \(value ?? "nil") appearance=\(appearance) \(error?.localizedDescription ?? "")")
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleLoadFailure(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleLoadFailure(error)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard navigationAction.targetFrame?.isMainFrame != false else {
            if let scheme = navigationAction.request.url?.scheme?.lowercased(),
               !["http", "https", "about", "data", "blob"].contains(scheme) {
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
            return
        }
        if navigationAction.navigationType == .linkActivated {
            if let url = navigationAction.request.url,
               ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                onOpenExternal?(url)
            }
            decisionHandler(.cancel)
        } else if navigationAction.request.url == mainURL {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func stopGeolocation() {
        geolocation.stopLocationUpdates()
    }

    /// Releases everything that keeps this controller alive: WebKit retains script message
    /// handlers strongly, which otherwise leaks the web view and its retry timer forever.
    func shutdown() {
        isShutDown = true
        geolocation.shutdown()
        let controller = webView.configuration.userContentController
        controller.removeScriptMessageHandler(forName: "uebersicht")
        controller.removeScriptMessageHandler(forName: "wijetiDrop")
        controller.removeScriptMessageHandler(forName: "geolocation")
        webView.navigationDelegate = nil
        webView.stopLoading()
    }

    private func handleLoadFailure(_ error: Error) {
        // -999 is a navigation cancelled by a newer one (e.g. `reload()` mid-load), not a failure.
        if (error as NSError).domain == NSURLErrorDomain, (error as NSError).code == NSURLErrorCancelled { return }
        NSLog("error loading webview: %@", error.localizedDescription)
        onLoadFailure?(error)
        guard !isShutDown else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, !self.isShutDown else { return }
            self.reload()
        }
    }

    static func jsonStringLiteral(_ value: String) -> String {
        let encoded = (try? JSONEncoder().encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        return encoded
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }
}

/// Developer mode makes every widget web view inspectable (Safari → Develop → this Mac).
enum DeveloperMode {
    static let defaultsKey = "developerMode"
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: defaultsKey) }
}

/// A widget page that also accepts AppKit drag sessions.
///
/// WebKit routes most file drags into the DOM, but a plain page (no editable region) can swallow
/// them before the drop event fires. Registering as a dragging destination makes the window accept
/// the session itself, so a Finder drag always reaches `WidgetWebViewController.performDrag`.
final class DropWebView: WKWebView {
    weak var dropOwner: WidgetWebViewController?

    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        registerForDraggedTypes([.fileURL, .string])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("DropWebView is created in code") }

    private var acceptsDrop: Bool { dropOwner?.onDrop != nil }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        acceptsDrop ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        acceptsDrop ? .copy : super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let dropOwner else { return super.performDragOperation(sender) }
        return dropOwner.performDrag(sender, in: self)
    }
}
