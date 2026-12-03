import XCTest
@testable import WijetiCore

/// Role deduplication: the Music Dock wins over a Now Playing card, and the starter card
/// retires once the desktop is no longer empty.
final class WidgetRolePolicyTests: XCTestCase {
    private let nowPlaying = RolePolicyWidget(id: "NowPlaying.widget", role: .nowPlaying)
    private let onboarding = RolePolicyWidget(id: "GettingStarted.jsx", role: .onboarding)
    private let weather = RolePolicyWidget(id: "WeatherNow.widget", role: .weather)
    private let clock = RolePolicyWidget(id: "DigitalClock.widget", role: .depthClock)

    func testTheMusicDockHidesTheDuplicateNowPlayingWidget() {
        let decisions = WidgetRolePolicy.decisions(
            visible: [nowPlaying], depthActive: true, musicDockVisible: true,
            onboardingRetired: true
        )
        XCTAssertEqual(decisions.map(\.id), ["NowPlaying.widget"])
    }

    func testNoDockLeavesNowPlayingAlone() {
        let decisions = WidgetRolePolicy.decisions(
            visible: [nowPlaying], depthActive: true, musicDockVisible: false,
            onboardingRetired: true
        )
        XCTAssertTrue(decisions.isEmpty)
    }

    func testTheStarterRetiresWhenADepthSceneIsActive() {
        let decisions = WidgetRolePolicy.decisions(
            visible: [onboarding, weather], depthActive: true, musicDockVisible: false,
            onboardingRetired: false
        )
        XCTAssertEqual(decisions.map(\.id), ["GettingStarted.jsx"])
    }

    func testTheStarterStaysOnASparseDesktop() {
        let decisions = WidgetRolePolicy.decisions(
            visible: [onboarding, weather], depthActive: false, musicDockVisible: false,
            onboardingRetired: false
        )
        XCTAssertTrue(decisions.isEmpty)
    }

    func testTheStarterRetiresOnceMoreThanTwoWidgetsAreEnabled() {
        let decisions = WidgetRolePolicy.decisions(
            visible: [onboarding, weather, clock, nowPlaying], depthActive: false,
            musicDockVisible: false, onboardingRetired: false
        )
        XCTAssertEqual(decisions.map(\.id), ["GettingStarted.jsx"])
    }

    func testAVisibleStarterIsHidEvenWhenTheRetireFlagWasSet() {
        // The flag only records that a hide was attempted; if the widget is still visible the
        // attempt never landed, so the policy offers it again.
        let decisions = WidgetRolePolicy.decisions(
            visible: [onboarding, weather, clock, nowPlaying], depthActive: true,
            musicDockVisible: true, onboardingRetired: true
        )
        XCTAssertEqual(Set(decisions.map(\.id)), ["NowPlaying.widget", "GettingStarted.jsx"])
    }

    func testAHiddenStarterProducesNoDecision() {
        let decisions = WidgetRolePolicy.decisions(
            visible: [weather, clock, nowPlaying], depthActive: true,
            musicDockVisible: true, onboardingRetired: true
        )
        XCTAssertEqual(decisions.map(\.id), ["NowPlaying.widget"])
    }

    func testRolesResolveForShippedWidgets() {
        XCTAssertEqual(WidgetRoleResolver.role(widgetID: "NowPlaying.widget"), .nowPlaying)
        XCTAssertEqual(WidgetRoleResolver.role(widgetID: "GettingStarted.jsx"), .onboarding)
        XCTAssertEqual(WidgetRoleResolver.role(widgetID: "DigitalClock.widget"), .depthClock)
        XCTAssertEqual(WidgetRoleResolver.role(widgetID: "WeatherNow.widget"), .weather)
        XCTAssertEqual(WidgetRoleResolver.role(widgetID: "UserThing.jsx"), .other)
        XCTAssertEqual(WidgetRoleResolver.role(widgetID: "KatiKatiTodo-widget-index-jsx"), .system)
        XCTAssertEqual(WidgetRoleResolver.role(for: .lyrics), .system)
    }
}
