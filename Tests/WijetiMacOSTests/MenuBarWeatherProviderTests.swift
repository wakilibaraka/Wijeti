import Foundation
import XCTest
@testable import WijetiMacOS

final class MenuBarWeatherProviderTests: XCTestCase {
    func testOfflineFailureEntersBackoffPreservesReadingAndInFlightDoesNotClear() {
        let suite = "MenuBarWeatherProviderTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set("52.52", forKey: "dataSource.openMeteo.latitude")
        defaults.set("13.40", forKey: "dataSource.openMeteo.longitude")

        var clock = Date(timeIntervalSince1970: 1_000_000)
        var pendingCompletions: [@Sendable (Data?) -> Void] = []
        let provider = MenuBarWeatherProvider(
            defaults: defaults,
            now: { clock },
            fetch: { _, completion in
                pendingCompletions.append(completion)
            }
        )

        // 1. Initial successful fetch populates reading.
        let firstDone = expectation(description: "initial fetch completes")
        provider.onUpdate = { firstDone.fulfill() }
        provider.refreshIfNeeded()
        XCTAssertEqual(pendingCompletions.count, 1)
        let okData = Data(#"{"current":{"temperature_2m":18.5}}"#.utf8)
        pendingCompletions.removeFirst()(okData)
        wait(for: [firstDone], timeout: 2.0)
        XCTAssertEqual(provider.celsius, 18.5)

        // 2. While a refresh is in flight, another call must not wipe existing reading or start a second request.
        clock = clock.addingTimeInterval(MenuBarWeatherProvider.refreshInterval + 10)
        provider.refreshIfNeeded()
        XCTAssertEqual(pendingCompletions.count, 1)
        provider.refreshIfNeeded()
        XCTAssertEqual(pendingCompletions.count, 1)
        XCTAssertEqual(provider.celsius, 18.5)

        // 3. Offline failure preserves prior reading and enters 5-minute backoff.
        let failureDone = expectation(description: "failed fetch completes")
        provider.onUpdate = { failureDone.fulfill() }
        pendingCompletions.removeFirst()(nil)
        wait(for: [failureDone], timeout: 2.0)
        provider.onUpdate = nil
        XCTAssertEqual(provider.celsius, 18.5)

        clock = clock.addingTimeInterval(60)
        provider.refreshIfNeeded()
        XCTAssertEqual(pendingCompletions.count, 0, "Expected 5-minute cooldown after failed fetch")

        // 4. Missing coordinates clear the cached reading.
        defaults.removeObject(forKey: "dataSource.openMeteo.latitude")
        provider.refreshIfNeeded()
        XCTAssertNil(provider.celsius)
    }
}
