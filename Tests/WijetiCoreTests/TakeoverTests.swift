import XCTest
@testable import WijetiCore

/// The KatiKati overlap decision and the claim list the takeover prompt publishes.
final class TakeoverTests: XCTestCase {
    func testRunningPeerWithNoDelegationContestsBothSurfaces() {
        let assessment = TakeoverAssessment(peerStatus: .running, delegatedSurfaces: [])
        XCTAssertEqual(assessment.overlap, [.wallpaper, .desktopWidgets])
        XCTAssertTrue(assessment.needsTakeover)
    }

    func testDelegatedSurfaceIsNotContested() {
        let assessment = TakeoverAssessment(peerStatus: .running, delegatedSurfaces: [.wallpaper])
        XCTAssertEqual(assessment.overlap, [.desktopWidgets])
    }

    func testFullyDelegatedPeerNeedsNoPrompt() {
        let assessment = TakeoverAssessment(
            peerStatus: .running,
            delegatedSurfaces: [.wallpaper, .desktopWidgets]
        )
        XCTAssertTrue(assessment.overlap.isEmpty)
        XCTAssertFalse(assessment.needsTakeover)
    }

    /// Installed-but-quiet and never-installed both mean "no overlap": an app that is not painting
    /// anything cannot fight over the desktop.
    func testNonRunningPeersNeverPrompt() {
        for status in [BridgePeerStatus.stopped, .notInstalled] {
            let assessment = TakeoverAssessment(peerStatus: status, delegatedSurfaces: [])
            XCTAssertTrue(assessment.overlap.isEmpty, "\(status) should not overlap")
        }
    }

    func testLockScreenAndAppearanceDelegationDoesNotHideTheRealOverlap() {
        let assessment = TakeoverAssessment(
            peerStatus: .running,
            delegatedSurfaces: [.lockScreen, .displayAppearance]
        )
        XCTAssertEqual(assessment.overlap, [.wallpaper, .desktopWidgets])
    }

    /// The lock screen is offered in the prompt but never contested: an overlap is what both apps
    /// draw at once, and taking a wallpaper must not silently take the lock screen too.
    func testLockScreenIsOfferedButNeverContested() {
        XCTAssertEqual(TakeoverSurface.allCases, [.wallpaper, .desktopWidgets, .lockScreen])
        XCTAssertEqual(TakeoverSurface.allCases.filter(\.isContested), [.wallpaper, .desktopWidgets])
        XCTAssertEqual(
            TakeoverAssessment(peerStatus: .running, delegatedSurfaces: []).overlap,
            [.wallpaper, .desktopWidgets]
        )
    }

    func testLockScreenClaimIsPublishedInCanonicalOrder() {
        XCTAssertEqual(BridgeClaimMerge.adding([.lockScreen], to: []), [.lockScreen])
        XCTAssertEqual(
            BridgeClaimMerge.adding([.lockScreen], to: [.wallpaper]),
            [.wallpaper, .lockScreen]
        )
    }

    func testClaimMergeIsCanonicalAndDeduplicating() {
        XCTAssertEqual(
            BridgeClaimMerge.adding([.desktopWidgets], to: [.wallpaper]),
            [.wallpaper, .desktopWidgets]
        )
        XCTAssertEqual(
            BridgeClaimMerge.adding([.wallpaper], to: [.wallpaper]),
            [.wallpaper]
        )
        XCTAssertEqual(
            BridgeClaimMerge.removing([.wallpaper], from: [.wallpaper, .desktopWidgets]),
            [.desktopWidgets]
        )
    }

    /// The takeover prompt claims both surfaces; the wallpaper engine later republishing its own
    /// claim must leave the widget claim intact.
    func testWallpaperRepublishKeepsWidgetClaim() {
        let afterTakeover = BridgeClaimMerge.adding([.wallpaper, .desktopWidgets], to: [])
        let afterWallpaperEngine = BridgeClaimMerge.adding([.wallpaper], to: afterTakeover)
        XCTAssertEqual(afterWallpaperEngine, [.wallpaper, .desktopWidgets])
        let afterVideoOff = BridgeClaimMerge.removing([.wallpaper], from: afterWallpaperEngine)
        XCTAssertEqual(afterVideoOff, [.desktopWidgets])
    }
}
