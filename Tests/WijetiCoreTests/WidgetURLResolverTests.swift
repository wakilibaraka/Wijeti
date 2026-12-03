import XCTest
@testable import WijetiCore

final class WidgetURLResolverTests: XCTestCase {
    func testResolvesDirectZipWithSpacesEncoded() {
        let resolved = WidgetURLResolver.resolve(
            "https://raw.githubusercontent.com/theonlylovebird/2026-Midterms/master/2026 Midterms.widget.zip"
        )
        XCTAssertEqual(
            resolved,
            .zipArchive([
                URL(string: "https://raw.githubusercontent.com/theonlylovebird/2026-Midterms/master/2026%20Midterms.widget.zip")!
            ])
        )
    }

    func testResolvesGitHubRepoRootToMainAndMasterArchives() {
        let resolved = WidgetURLResolver.resolve("https://github.com/example/cool-widget")
        XCTAssertEqual(
            resolved,
            .zipArchive([
                URL(string: "https://github.com/example/cool-widget/archive/refs/heads/main.zip")!,
                URL(string: "https://github.com/example/cool-widget/archive/refs/heads/master.zip")!,
            ])
        )
    }

    func testResolvesGitHubBlobFileToRawSingleFile() {
        let resolved = WidgetURLResolver.resolve(
            "https://github.com/example/cool-widget/blob/main/clock.jsx"
        )
        XCTAssertEqual(
            resolved,
            .singleFile(URL(string: "https://raw.githubusercontent.com/example/cool-widget/main/clock.jsx")!)
        )
    }

    func testRejectsUnsafeSchemesAndInvalidPaths() {
        XCTAssertNil(WidgetURLResolver.resolve("file:///tmp/widget.zip"))
        XCTAssertNil(WidgetURLResolver.resolve("javascript:alert(1)"))
        XCTAssertNil(WidgetURLResolver.resolve("https://example.com/no-extension-page"))
        XCTAssertNil(WidgetURLResolver.resolve("   "))
    }

    func testWidgetTitleFormatterCleansPathsAndIDs() {
        XCTAssertEqual(
            WidgetTitleFormatter.displayTitle(id: "getting-started-index-jsx", filePath: "getting-started/index.jsx"),
            "Getting Started"
        )
        XCTAssertEqual(
            WidgetTitleFormatter.displayTitle(id: "katikati-desktop-to-do-widget-index-jsx"),
            "Desktop To Do"
        )
        XCTAssertEqual(
            WidgetTitleFormatter.displayTitle(id: "CpuMonitor.jsx"),
            "CPU Monitor"
        )
    }

    func testCommunityWidgetCommandReviewClassification() {
        let pureJS = CommunityWidget(id: "pure", name: "Pure", author: "A", description: "", category: "Other")
        XCTAssertFalse(pureJS.needsCommandReview)

        let readOnly = CommunityWidget(
            id: "ro", name: "RO", author: "A", description: "", category: "System",
            command: "pmset -g batt", commandRisk: "read-only"
        )
        XCTAssertFalse(readOnly.needsCommandReview)

        let network = CommunityWidget(
            id: "net", name: "Net", author: "A", description: "", category: "Weather",
            command: "curl https://wttr.in", commandRisk: "network"
        )
        XCTAssertTrue(network.needsCommandReview)
    }
}
