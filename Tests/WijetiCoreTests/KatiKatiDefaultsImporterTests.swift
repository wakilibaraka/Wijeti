import XCTest
@testable import WijetiCore

final class KatiKatiDefaultsImporterTests: XCTestCase {
    final class ScratchDefaults: UserDefaults {
        private var storage: [String: Any] = [:]
        override func object(forKey defaultName: String) -> Any? { storage[defaultName] }
        override func set(_ value: Any?, forKey defaultName: String) { storage[defaultName] = value }
        override func removeObject(forKey defaultName: String) { storage.removeValue(forKey: defaultName) }
        override func bool(forKey defaultName: String) -> Bool { storage[defaultName] as? Bool ?? false }
        override func string(forKey defaultName: String) -> String? { storage[defaultName] as? String }
    }

    func testImportRunsOnceAndCopiesWallpaperMusicAndLockKeys() throws {
        let wijeti = ScratchDefaults()
        let kati = ScratchDefaults()
        kati.set(true, forKey: "com.katikati.wallpaper.enabled")
        kati.set("both", forKey: "com.katikati.wallpaper.mode")
        kati.set("/Users/me/Wallpapers", forKey: "com.katikati.wallpaper.folder")
        kati.set("forest", forKey: "com.katikati.wallpaper.terrain")
        kati.set("rainyEvening", forKey: "com.katikati.wallpaper.mood")
        kati.set(true, forKey: "com.katikati.wallpaper.animate")
        kati.set(true, forKey: "com.katikati.music.wallpaperEnabled")
        kati.set(true, forKey: "com.katikati.music.wallpaperAnimated")
        kati.set(true, forKey: "com.katikati.liquid.lockScreenEnabled")
        kati.set("titles", forKey: "com.katikati.lockscreen.calendarDetail")
        let originals = Data(#"{"A1":"file:///one.jpg"}"#.utf8)
        kati.set(originals, forKey: "com.katikati.wallpaper.original.v1")

        let result = try XCTUnwrap(KatiKatiDefaultsImporter.runIfNeeded(wijetiDefaults: wijeti, katiKatiDefaults: kati))
        XCTAssertEqual(result.wallpaperMode, "both")
        XCTAssertEqual(result.wallpaperFolder, "/Users/me/Wallpapers")
        XCTAssertEqual(result.wallpaperTerrain, "forest")
        XCTAssertEqual(result.wallpaperMood, "rainyEvening")
        XCTAssertTrue(result.wallpaperAnimate)
        XCTAssertTrue(result.musicWallpaperEnabled)
        XCTAssertTrue(result.musicWallpaperAnimated)
        XCTAssertTrue(result.lockScreenEnabled)
        XCTAssertEqual(result.lockScreenDetail, "titles")
        XCTAssertEqual(result.originalURLsByDisplayUUID, ["A1": "file:///one.jpg"])
        XCTAssertTrue(wijeti.bool(forKey: KatiKatiDefaultsImporter.completedKey))

        XCTAssertNil(KatiKatiDefaultsImporter.runIfNeeded(wijetiDefaults: wijeti, katiKatiDefaults: kati))
    }

    func testArchivedArrayFormatParses() {
        let data = Data(#"[{"screenKey":"A1","url":"file:///a.jpg"},{"screenKey":"B2","url":"file:///b.jpg"}]"#.utf8)
        XCTAssertEqual(KatiKatiDefaultsImporter.parseOriginals(data),
                       ["A1": "file:///a.jpg", "B2": "file:///b.jpg"])
        XCTAssertEqual(KatiKatiDefaultsImporter.parseOriginals(nil), [:])
        XCTAssertEqual(KatiKatiDefaultsImporter.parseOriginals(Data("nonsense".utf8)), [:])
    }
}
