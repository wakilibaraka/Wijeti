import JavaScriptCore
import XCTest
@testable import WijetiMacOS

final class WidgetWebViewScriptsTests: XCTestCase {
    func testAllInjectedUserScriptsParseCleanly() throws {
        let context = try XCTUnwrap(JSContext())
        var exceptionMessage: String?
        context.exceptionHandler = { _, exc in
            exceptionMessage = exc?.toString()
        }

        let scripts = WidgetWebViewController.userScriptSources(
            argvPath: "/tmp/a\nb'c\\d",
            authToken: "tok-123"
        )
        XCTAssertEqual(scripts.count, 6)

        for (index, script) in scripts.enumerated() {
            exceptionMessage = nil
            context.evaluateScript("(function(){\n\(script)\n})")
            XCTAssertNil(exceptionMessage, "User script #\(index) threw JS syntax error: \(exceptionMessage ?? "")")
        }
    }

    /// The event is dispatched on the page's `window`, so a screen hosting several widgets sends
    /// the same event to all of them. The detail therefore has to name the widget the drop
    /// resolved to, which is what a widget filters on.
    func testDropEventDetailCarriesTheResolvedWidgetID() throws {
        let context = try XCTUnwrap(JSContext())
        var exceptionMessage: String?
        context.exceptionHandler = { _, exc in exceptionMessage = exc?.toString() }

        // The injected script assigns onto the page's real global object, so the stubs live on
        // the JavaScriptCore global rather than on a look-alike object.
        context.evaluateScript("""
        var __captured = null;
        var window = this;
        window.__wijetiDropInstalled = false;
        window.dispatchEvent = function (e) { __captured = e; return true; };
        var document = { body: null, addEventListener: function () {} };
        function CustomEvent(type, init) { this.type = type; this.detail = (init && init.detail) || {}; }
        """)
        // The script is already an invoked IIFE; wrapping it in an uncalled function would only
        // parse it and leave `window.__wijetiDropEvent` undefined.
        context.evaluateScript(WidgetWebViewController.dropScript)
        XCTAssertNil(exceptionMessage)

        context.evaluateScript("window.__wijetiDropEvent(['/tmp/WidgetDrops/DropBox/1/a.png'], 'hi', 'DropBox-widget')")
        XCTAssertNil(exceptionMessage)
        XCTAssertEqual(context.evaluateScript("__captured.type")?.toString(), "wijeti-drop")
        XCTAssertEqual(context.evaluateScript("__captured.detail.widgetID")?.toString(), "DropBox-widget")
        XCTAssertEqual(
            context.evaluateScript("__captured.detail.paths.join(',')")?.toString(),
            "/tmp/WidgetDrops/DropBox/1/a.png"
        )
        XCTAssertEqual(context.evaluateScript("__captured.detail.text")?.toString(), "hi")

        // A drop with no widget id and no text still dispatches a complete detail rather than
        // `undefined`, so a listener can filter without guarding every field.
        context.evaluateScript("window.__wijetiDropEvent([], '', '')")
        XCTAssertEqual(context.evaluateScript("__captured.detail.widgetID")?.toString(), "")
        XCTAssertEqual(context.evaluateScript("__captured.detail.paths.length")?.toNumber().intValue, 0)
        XCTAssertEqual(context.evaluateScript("__captured.detail.text")?.toString(), "")
    }
}
