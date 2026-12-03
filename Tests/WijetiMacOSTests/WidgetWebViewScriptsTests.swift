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
        XCTAssertEqual(scripts.count, 5)

        for (index, script) in scripts.enumerated() {
            exceptionMessage = nil
            context.evaluateScript("(function(){\n\(script)\n})")
            XCTAssertNil(exceptionMessage, "User script #\(index) threw JS syntax error: \(exceptionMessage ?? "")")
        }
    }
}
