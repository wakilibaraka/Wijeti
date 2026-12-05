import XCTest
@testable import WijetiCore

final class GlassSurfaceTests: XCTestCase {
    func testGlassIsAVariantOfFrostedNotANewSurfaceStyle() {
        XCTAssertEqual(WidgetCardStyle.allCases, [.borderless, .frosted, .obsidian])

        var style = NativeWidgetStyle.style(for: .weather)
        XCTAssertFalse(style.usesGlass)
        style.usesGlass = true
        XCTAssertTrue(style.usesBlur, "glass still relies on the frosted material")
        XCTAssertEqual(NativeWidgetStyle.glassRimAlpha, 0.55)
        XCTAssertEqual(NativeWidgetStyle.glassTintAlpha, 0.28)
    }

    func testGlassDoesNotChangeTheMeasuredTextContrast() {
        let plain = NativeWidgetStyle.style(for: .calendar)
        var glass = plain
        glass.usesGlass = true
        XCTAssertEqual(glass.primaryTextContrast, plain.primaryTextContrast)
        XCTAssertEqual(glass.secondaryTextContrast, plain.secondaryTextContrast)
        XCTAssertGreaterThanOrEqual(glass.primaryTextContrast, 4.5)
    }

    func testInstanceGlassFlagIsOptionalForOlderLayouts() throws {
        let legacy = try JSONDecoder().decode(
            WidgetVisualStyle.self,
            from: Data(#"{"surface":"frosted"}"#.utf8)
        )
        XCTAssertNil(legacy.glass)
        XCTAssertEqual(legacy.surface, .frosted)

        let glassy = try JSONDecoder().decode(
            WidgetVisualStyle.self,
            from: Data(#"{"surface":"frosted","glass":true}"#.utf8)
        )
        XCTAssertEqual(glassy.glass, true)
    }

    func testStyleInitWithoutGlassStaysSourceCompatible() {
        let style = NativeWidgetStyle(accentHex: "#FFFFFF", surfaceHex: "#000000",
                                      cornerRadius: 12, usesBlur: true, isDark: true)
        XCTAssertFalse(style.usesGlass)
    }
}
