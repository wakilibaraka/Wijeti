import AppKit
import XCTest
import WijetiCore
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

    func testSafetyFallbackIsThirtySeconds() {
        XCTAssertEqual(MenuBarRefreshCoordinator.safetyInterval, 30)
    }

    func testEveryStateTrackWeatherAndGuardSourceIsWatched() {
        let names = Set(MenuBarRefreshCoordinator.notificationNames)
        for name in [
            DepthWallpaperController.didChangeNotification,
            VideoWallpaperController.didChangeNotification,
            VinylTurntableController.didChangeNotification,
            DynamicWallpaperController.didChangeNotification,
            MenuBarWeatherProvider.didChangeNotification,
            HostApp.nowPlayingDidChangeNotification,
            MenuBarPreferences.didChangeNotification,
        ] {
            XCTAssertTrue(names.contains(name), "missing trigger \(name.rawValue)")
        }
    }

    /// The safety timer is the only periodic path: with a long interval and no event, nothing
    /// redraws, so a quiet desktop pays for nothing.
    func testNoRefreshWithoutAnEventOrTheSafetyTick() async {
        final class Counter { var value = 0 }
        let counter = Counter()
        let center = NotificationCenter()
        let workspaceCenter = NotificationCenter()
        let coordinator = MenuBarRefreshCoordinator(
            center: center,
            workspaceCenter: workspaceCenter,
            safetyInterval: 60,
            onRefresh: { counter.value += 1 }
        )
        coordinator.start()
        center.post(name: Notification.Name("com.wijeti.someUnrelatedEvent"), object: nil)
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(counter.value, 0)
        coordinator.stop()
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
