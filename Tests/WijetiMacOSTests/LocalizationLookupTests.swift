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
}
