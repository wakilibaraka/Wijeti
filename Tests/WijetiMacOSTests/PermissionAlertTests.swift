import AppKit
import XCTest
@testable import WijetiMacOS

@MainActor
final class PermissionAlertTests: XCTestCase {
    func testStalePermissionAlertDefaultsToCancel() {
        let alert = PermissionResetter.makeResetAlert()
        XCTAssertEqual(alert.buttons.count, 2)
        XCTAssertEqual(alert.buttons[0].title, WijetiL10n.localized(.genericCancel))
        XCTAssertEqual(alert.buttons[1].title, WijetiL10n.localized(.permissionsFixStaleReset))
        XCTAssertEqual(alert.buttons[0].keyEquivalent, "\r")
        XCTAssertEqual(alert.buttons[1].keyEquivalent, "")
    }
}
