import CoreGraphics
import Foundation
import XCTest

@testable import WijetiCore

final class ScreenPreviewGeometryTests: XCTestCase {
    func testContainFitPreservesAspectRatioAcrossProfiles() {
        let container = CGSize(width: 820, height: 320)
        let profiles: [CGSize] = [
            CGSize(width: 1440, height: 900),   // 16:10
            CGSize(width: 1920, height: 1080),  // 16:9
            CGSize(width: 2560, height: 1080),  // 21:9
        ]

        for logical in profiles {
            let geom = ScreenPreviewGeometry(logicalSize: logical, containerSize: container)
            let fittedRatio = geom.fittedSize.width / geom.fittedSize.height
            let targetRatio = logical.width / logical.height
            XCTAssertEqual(fittedRatio, targetRatio, accuracy: 0.001)
            XCTAssertLessThanOrEqual(geom.fittedSize.width, container.width + 0.01)
            XCTAssertLessThanOrEqual(geom.fittedSize.height, container.height + 0.01)

            // Logical <-> preview round trip preserves exact desktop coordinates
            let desktopBox = CGRect(x: 1080, y: 40, width: 300, height: 180)
            let previewBox = geom.logicalToPreview(desktopBox)
            let restored = geom.previewToLogical(previewBox)
            XCTAssertEqual(restored.origin.x, desktopBox.origin.x, accuracy: 0.01)
            XCTAssertEqual(restored.origin.y, desktopBox.origin.y, accuracy: 0.01)
            XCTAssertEqual(restored.width, desktopBox.width, accuracy: 0.01)
            XCTAssertEqual(restored.height, desktopBox.height, accuracy: 0.01)

            // Clamp keeps offscreen drags inside virtual screen bounds
            let overflowed = CGRect(x: logical.width - 50, y: -40, width: 320, height: 200)
            let clamped = geom.clampLogicalRect(overflowed)
            XCTAssertGreaterThanOrEqual(clamped.minX, 0)
            XCTAssertGreaterThanOrEqual(clamped.minY, 0)
            XCTAssertLessThanOrEqual(clamped.maxX, logical.width)
            XCTAssertLessThanOrEqual(clamped.maxY, logical.height)
        }
    }

    func testMultiDisplayTopologyPreservesRelativeScaleAndSpannedCrops() {
        let displays = [
            DisplayFrameInput(
                id: "primary",
                name: "Built-in 16:10",
                frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                isPrimary: true
            ),
            DisplayFrameInput(
                id: "external",
                name: "External 4K",
                frame: CGRect(x: 1460, y: 0, width: 1920, height: 1080),
                isPrimary: false
            ),
        ]
        let layout = DisplayTopologyLayout(displays: displays, containerSize: CGSize(width: 780, height: 280), padding: 12)
        XCTAssertEqual(layout.items.count, 2)
        XCTAssertEqual(layout.unionBounds.width, 3380, accuracy: 0.1)
        XCTAssertEqual(layout.unionBounds.height, 1080, accuracy: 0.1)

        let builtIn = layout.items[0]
        let ext = layout.items[1]
        XCTAssertEqual(builtIn.previewRect.width / builtIn.previewRect.height, 1440.0 / 900.0, accuracy: 0.001)
        XCTAssertEqual(ext.previewRect.width / ext.previewRect.height, 1920.0 / 1080.0, accuracy: 0.001)
        XCTAssertGreaterThan(ext.previewRect.width, builtIn.previewRect.width)
        XCTAssertFalse(builtIn.previewRect.intersects(ext.previewRect))

        // Spanned crops cover left edge [0] to right edge [1] cleanly
        XCTAssertEqual(builtIn.spannedNormalizedCrop.minX, 0, accuracy: 0.001)
        XCTAssertEqual(ext.spannedNormalizedCrop.maxX, 1, accuracy: 0.001)
        XCTAssertEqual(ext.spannedNormalizedCrop.height, 1, accuracy: 0.001)
    }

    func testWholeMacScenePresetStorePersistenceAndWebJsonImport() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-scene-store-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = WholeMacScenePresetStore(url: tmp)
        // Four desktop scenes plus the three reference archetypes (Alpine, Portal, Ambient).
        XCTAssertEqual(store.allPresets().count, 7)

        let custom = WholeMacScenePreset(
            id: "custom-test-scene",
            name: "Late Desk",
            swatchHex: "#38DBAD",
            packId: "fuji-express-depth",
            phaseMode: "night",
            minutes: 1320,
            clock: DepthClockStyle(fontFamily: .jetbrainsMono, fontSizeVw: 20, fontWeight: 500, opacity: 0.65, offsetYPercent: -4, use24Hour: true),
            dockTheme: .vinylTurntable,
            installedWidgetIDs: ["GettingStarted.jsx"]
        )
        try store.saveCustom(custom)
        XCTAssertEqual(store.allPresets().count, 8)
        XCTAssertEqual(store.loadCustom().first, custom)

        let webJson = try custom.exportWebCompatibleJSON()
        let reimported = try WholeMacScenePreset.decodeFlexible(from: webJson)
        XCTAssertEqual(reimported.id, custom.id)
        XCTAssertEqual(reimported.clock.fontFamily, .jetbrainsMono)
        XCTAssertEqual(reimported.clock.opacity, 0.65, accuracy: 0.01)
        XCTAssertEqual(reimported.dockTheme, .vinylTurntable)
        XCTAssertEqual(reimported.installedWidgetIDs, ["GettingStarted.jsx"])
    }
}
