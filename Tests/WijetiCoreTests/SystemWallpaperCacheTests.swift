import Foundation
import XCTest
@testable import WijetiCore

final class SystemWallpaperCacheTests: XCTestCase {
    private var root: URL!
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        root = fileManager.temporaryDirectory
            .appendingPathComponent("SystemWallpaperCacheTests-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fileManager.removeItem(at: root)
    }

    func testResolutionKeyParsesMacOSWallpaperCacheNamesAndIgnoresMetadataFiles() {
        XCTAssertEqual(
            SystemWallpaperCachePolicy.resolutionKey(
                forFileName: "e10606f7f6d3175cd324355479a344beb9f51089f3424585dc35d995c74fc7c8-5120-2880-0-41c860ee02a75b95.bmp"
            ),
            "5120x2880"
        )
        XCTAssertEqual(
            SystemWallpaperCachePolicy.resolutionKey(
                forFileName: "11eb11de0cbe12cf12b6ef820bab21d820a042c565e873c362526931a4675a8f-3420-2224-0-41c860ee0267a15a.BMP"
            ),
            "3420x2224"
        )
        XCTAssertEqual(
            SystemWallpaperCachePolicy.resolutionKey(forFileName: "custom.bmp"),
            "unknown"
        )
        XCTAssertNil(SystemWallpaperCachePolicy.resolutionKey(forFileName: "cacheVersion.db"))
        XCTAssertNil(SystemWallpaperCachePolicy.resolutionKey(forFileName: "preview.png"))
    }

    func testPolicyEvictionsProtectNewestPerResolutionAndRecentFiles() {
        let now = Date(timeIntervalSince1970: 10_000)
        func makeEntry(_ name: String, size: Int64, age: TimeInterval, res: String) -> SystemWallpaperCacheEntry {
            SystemWallpaperCacheEntry(
                url: root.appendingPathComponent(name),
                sizeBytes: size,
                modificationDate: now.addingTimeInterval(-age),
                resolutionKey: res
            )
        }

        let entries = [
            makeEntry("a-5120-2880-0-1.bmp", size: 100, age: 3_600, res: "5120x2880"), // oldest eligible -> evict
            makeEntry("b-5120-2880-0-2.bmp", size: 100, age: 1_800, res: "5120x2880"), // newest #2 -> keep
            makeEntry("c-5120-2880-0-3.bmp", size: 100, age: 1_200, res: "5120x2880"), // newest #1 -> keep
            makeEntry("d-3420-2224-0-1.bmp", size: 100, age: 7_200, res: "3420x2224"), // oldest eligible -> evict
            makeEntry("e-3420-2224-0-2.bmp", size: 100, age: 900, res: "3420x2224"),   // newest #2 -> keep
            makeEntry("f-3420-2224-0-3.bmp", size: 100, age: 300, res: "3420x2224"),   // newest #1 + <10m -> keep
            makeEntry("g-1920-1080-0-1.bmp", size: 100, age: 120, res: "1920x1080")    // recent <10m -> keep
        ]

        // Total is 700 bytes, cap at 500 bytes: should evict oldest 2 eligible entries (d, a).
        let evicted = SystemWallpaperCachePolicy.evictions(
            entries: entries,
            now: now,
            maxBytes: 500,
            keepPerResolution: 2,
            minimumAge: 600
        )
        XCTAssertEqual(evicted.map(\.url.lastPathComponent), ["d-3420-2224-0-1.bmp", "a-5120-2880-0-1.bmp"])
    }

    func testClearStalePreservesNewestPerResolutionAndIgnoresMetadataAndSymlinks() throws {
        let now = Date(timeIntervalSince1970: 50_000)
        func writeBMP(_ name: String, bytes: Int, age: TimeInterval) throws -> URL {
            let url = root.appendingPathComponent(name)
            try Data(repeating: 0x42, count: bytes).write(to: url)
            try fileManager.setAttributes(
                [.modificationDate: now.addingTimeInterval(-age)],
                ofItemAtPath: url.path
            )
            return url
        }

        let old5k = try writeBMP("aaaa-5120-2880-0-1.bmp", bytes: 400, age: 3_600)
        let new5k = try writeBMP("bbbb-5120-2880-0-2.bmp", bytes: 400, age: 60)
        let oldLaptop = try writeBMP("cccc-3420-2224-0-1.bmp", bytes: 200, age: 1_800)
        let newLaptop = try writeBMP("dddd-3420-2224-0-2.bmp", bytes: 200, age: 30)

        let dbURL = root.appendingPathComponent("cacheVersion.db")
        try Data("sqlite".utf8).write(to: dbURL)

        let externalDir = fileManager.temporaryDirectory
            .appendingPathComponent("SystemWallpaperCacheTests-ext-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: externalDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: externalDir) }
        let linkTarget = externalDir.appendingPathComponent("outside.bmp")
        try Data("outside".utf8).write(to: linkTarget)
        let symlinkURL = root.appendingPathComponent("eeee-5120-2880-0-9.bmp")
        try fileManager.createSymbolicLink(at: symlinkURL, withDestinationURL: linkTarget)

        let cache = SystemWallpaperCache(directory: root)
        let statsBefore = cache.stats(now: now)
        XCTAssertEqual(statsBefore.fileCount, 4)
        XCTAssertEqual(statsBefore.totalBytes, 1_200)
        XCTAssertEqual(statsBefore.reclaimableBytes, 600)

        let result = cache.clearStale(now: now)
        XCTAssertEqual(result.removedCount, 2)
        XCTAssertEqual(result.freedBytes, 600)
        XCTAssertEqual(result.remainingBytes, 600)

        XCTAssertFalse(fileManager.fileExists(atPath: old5k.path))
        XCTAssertFalse(fileManager.fileExists(atPath: oldLaptop.path))
        XCTAssertTrue(fileManager.fileExists(atPath: new5k.path))
        XCTAssertTrue(fileManager.fileExists(atPath: newLaptop.path))
        XCTAssertTrue(fileManager.fileExists(atPath: dbURL.path))
        XCTAssertNotNil(try? fileManager.destinationOfSymbolicLink(atPath: symlinkURL.path))
    }
}
