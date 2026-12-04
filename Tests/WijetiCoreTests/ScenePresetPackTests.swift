import Foundation
import XCTest
@testable import WijetiCore

/// WT-04's theme packs, checked as data: a pack has to name a wallpaper pack that actually
/// exists, look different from its neighbours, and carry the widget set it was composed with.
final class ScenePresetPackTests: XCTestCase {
    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    func testEveryBuiltInPackNamesAWallpaperPackThatShips() throws {
        let data = try Data(contentsOf: repoRoot.appendingPathComponent("catalog/wallpapers.json"))
        let shipped = Set(try DepthWallpaperCatalogDocument.decodeDepthPacks(from: data).map(\.id))
        for preset in WholeMacScenePreset.builtIn {
            XCTAssertTrue(
                shipped.contains(preset.packId),
                "\(preset.id) points at \(preset.packId), which is not in catalog/wallpapers.json"
            )
        }
    }

    func testBuiltInPacksAreDistinctLooks() {
        let presets = WholeMacScenePreset.builtIn
        XCTAssertEqual(Set(presets.map(\.id)).count, presets.count, "two packs share an id")
        XCTAssertEqual(Set(presets.map(\.name)).count, presets.count, "two packs share a name")
        XCTAssertEqual(Set(presets.map(\.swatchHex)).count, presets.count, "two swatches are identical")
        // A pack is only a different look if the wallpaper, phase or clock differs.
        let looks = presets.map { preset in
            "\(preset.packId)-\(preset.phaseMode)-\(preset.clock.fontFamily)-\(preset.clock.fontSizeVw)"
        }
        XCTAssertEqual(Set(looks).count, looks.count, "two packs resolve to the same composition")
    }

    /// The three reference looks are the initial packs WT-04 asks for. Each must carry a widget
    /// set, and the sets must differ, or selecting a pack changes the wallpaper and nothing else.
    func testTheReferencePacksCarryDistinctWidgetSets() throws {
        let ids = [
            LockSceneArchetype.alpineDepth.rawValue,
            LockSceneArchetype.portalWindow.rawValue,
            LockSceneArchetype.ambientAlbum.rawValue,
        ]
        let packs = try ids.map { id in
            try XCTUnwrap(WholeMacScenePreset.builtIn.first { $0.id == id }, "missing pack \(id)")
        }
        for pack in packs {
            XCTAssertFalse(pack.installedWidgetIDs.isEmpty, "\(pack.id) has no widget set")
        }
        let sets = packs.map { Set($0.installedWidgetIDs) }
        XCTAssertEqual(Set(sets.map { $0.sorted().joined(separator: ",") }).count, sets.count,
                       "two packs install the same widgets, so the sets are not distinct")
        // Every widget a pack names must be a preset the app can actually install.
        let shipped = Set(PresetCatalog.load(from: repoRoot.appendingPathComponent("Resources/presets"))
            .presets.map(\.id))
        for pack in packs {
            for widget in pack.installedWidgetIDs {
                XCTAssertTrue(shipped.contains(widget), "\(pack.id) names \(widget), which is not shipped")
            }
        }
    }

    /// Applying a pack installs its widget set, so the selection must survive a JSON round trip.
    func testPackWidgetSetSurvivesExportAndImport() throws {
        let pack = try XCTUnwrap(
            WholeMacScenePreset.builtIn.first { $0.id == LockSceneArchetype.portalWindow.rawValue }
        )
        let exported = try pack.exportWebCompatibleJSON()
        let reimported = try WholeMacScenePreset.decodeFlexible(from: exported)
        XCTAssertEqual(reimported.installedWidgetIDs, pack.installedWidgetIDs)
        XCTAssertEqual(reimported.packId, pack.packId)
        XCTAssertEqual(reimported.clock, pack.clock)
    }
}
