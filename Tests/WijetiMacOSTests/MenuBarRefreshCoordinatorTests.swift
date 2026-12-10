import AppKit
import XCTest
@testable import WijetiMacOS

@MainActor
final class MenuBarRefreshCoordinatorTests: XCTestCase {
    func testEveryNotificationRefreshesTheStatusItem() async {
        let center = NotificationCenter()
        let workspaceCenter = NotificationCenter()
        let expected = MenuBarRefreshCoordinator.notificationNames.count + 1
        let refreshed = expectation(description: "every trigger refreshes")
        refreshed.expectedFulfillmentCount = expected

        let coordinator = MenuBarRefreshCoordinator(
            center: center,
            workspaceCenter: workspaceCenter,
            safetyInterval: 60,
            onRefresh: { refreshed.fulfill() }
        )
        coordinator.start()
        for name in MenuBarRefreshCoordinator.notificationNames {
            center.post(name: name, object: nil)
        }
        workspaceCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)

        await fulfillment(of: [refreshed], timeout: 2)
        coordinator.stop()
    }

    func testStopStopsListening() async {
        let center = NotificationCenter()
        let workspaceCenter = NotificationCenter()
        var count = 0
        let coordinator = MenuBarRefreshCoordinator(
            center: center,
            workspaceCenter: workspaceCenter,
            safetyInterval: 60,
            onRefresh: { count += 1 }
        )
        coordinator.start()
        coordinator.stop()

        for name in MenuBarRefreshCoordinator.notificationNames {
            center.post(name: name, object: nil)
        }
        workspaceCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        await Task.yield()
        XCTAssertEqual(count, 0)
    }

    func testSafetyTimerRefreshesWithoutAnEvent() async {
        let center = NotificationCenter()
        let workspaceCenter = NotificationCenter()
        let refreshed = expectation(description: "safety timer refreshes")
        let coordinator = MenuBarRefreshCoordinator(
            center: center,
            workspaceCenter: workspaceCenter,
            safetyInterval: 0.05,
            onRefresh: { refreshed.fulfill() }
        )
        coordinator.start()
        await fulfillment(of: [refreshed], timeout: 2)
        coordinator.stop()
    }
}
