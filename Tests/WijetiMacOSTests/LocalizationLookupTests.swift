import Foundation
import XCTest
@testable import WijetiCore
@testable import WijetiMacOS

final class LocalizationLookupTests: XCTestCase {
    private var lprojURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/WijetiLocalizedStrings.lproj")
    }

    func testLocaleFallbackNormalizationResolvesRegionalAndScriptVariants() {
        let english = WijetiLocalizedStrings.Key.studioHomeSidebar.defaultEnglish

        for id in ["fr_FR", "zh_Hans_CN", "zh_Hant_TW", "pt_BR"] {
            let value = WijetiL10n.localizedFor(
                locale: Locale(identifier: id),
                key: .studioHomeSidebar,
                stringsDirectory: lprojURL
            )
            XCTAssertNotEqual(value, english, "Expected translated string for \(id)")
        }

        let enUS = WijetiL10n.localizedFor(
            locale: Locale(identifier: "en_US"),
            key: .studioHomeSidebar,
            stringsDirectory: lprojURL
        )
        XCTAssertEqual(enUS, english)
    }

    /// A role suffix in a key name is scaffolding, never copy: a table that still holds the
    /// untranslated raw value must not leak "Installed (title)" onto the window.
    func testRoleSuffixNeverReachesTheVisibleString() {
        XCTAssertEqual(WijetiLocalizedStrings.Key.widgetLibraryRecentlyInstalledTitle.defaultEnglish, "Installed")
        XCTAssertEqual(WijetiLocalizedStrings.Key.widgetLibraryAllWidgetsTitle.defaultEnglish, "All Widgets")

        let displayed = WijetiL10n.localizedFor(
            locale: Locale(identifier: "de"),
            key: .widgetLibraryRecentlyInstalledTitle,
            stringsDirectory: lprojURL
        )
        XCTAssertEqual(displayed, "Installed")
    }
}
