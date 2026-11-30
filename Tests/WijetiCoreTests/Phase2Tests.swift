import XCTest
@testable import WijetiCore

// MARK: - Video cache

private final class FakeDownloader: VideoCacheDownloading, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var downloads: [URL] = []
    var bytes: Int = 1_024
    var failure: Error?

    func download(from url: URL, to destination: URL,
                  progress: @escaping @Sendable (Double) -> Void) async throws {
        lock.lock(); downloads.append(url); lock.unlock()
        if let failure { throw failure }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(repeating: 0, count: bytes).write(to: destination)
        progress(1)
    }
}

final class VideoCacheManagerTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func entry(_ name: String, bytes: Int64, age: TimeInterval) -> VideoCacheEntry {
        VideoCacheEntry(url: "", fileName: name, bytes: bytes,
                        lastAccessed: Date(timeIntervalSince1970: 1_000_000 - age))
    }

    func testLRUEvictsTheLeastRecentlyUsedUntilTheQuotaFits() {
        let entries = [entry("a", bytes: 400, age: 10),
                       entry("b", bytes: 400, age: 30),
                       entry("c", bytes: 400, age: 20)]
        // 3 × 400 = 1,200; removing the oldest 400 brings it to 800, which fits.
        let removed = VideoCachePolicy.evictions(entries: entries, quota: 1_000)
        XCTAssertEqual(removed.map(\.fileName), ["b"])
    }

    func testLRUEvictsNothingWhenTheQuotaFits() {
        let entries = [entry("a", bytes: 100, age: 1), entry("b", bytes: 100, age: 2)]
        XCTAssertTrue(VideoCachePolicy.evictions(entries: entries, quota: 1_000).isEmpty)
    }

    func testLRUReservesRoomForAnIncomingFile() {
        let entries = [entry("a", bytes: 500, age: 1), entry("b", bytes: 500, age: 2)]
        // 1,000 cached + 600 incoming needs 600 bytes of room, so both 500-byte files go.
        let removed = VideoCachePolicy.evictions(entries: entries, quota: 1_000, incoming: 600)
        XCTAssertEqual(removed.map(\.fileName), ["b", "a"])
        XCTAssertTrue(VideoCachePolicy.evictions(entries: entries, quota: 1_000, incoming: 0).isEmpty)
    }

    func testCacheDownloadsOnceAndReusesTheLocalFile() async throws {
        let downloader = FakeDownloader()
        let manager = VideoCacheManager(directory: directory, quotaBytes: 10_000, downloader: downloader)
        let remote = try XCTUnwrap(URL(string: "https://example.com/aerial.mov"))
        let local = try await manager.cache(remote)
        XCTAssertTrue(manager.isCached(remote))
        XCTAssertEqual(manager.playbackURL(for: remote), local)
        XCTAssertEqual(downloader.downloads.count, 1)

        _ = try await manager.cache(remote)
        XCTAssertEqual(downloader.downloads.count, 1, "a cache hit must not download again")
        XCTAssertEqual(manager.cachedBytes(), 1_024)
    }

    func testClearFreesEveryCachedFile() async throws {
        let manager = VideoCacheManager(directory: directory, quotaBytes: 10_000, downloader: FakeDownloader())
        _ = try await manager.cache(try XCTUnwrap(URL(string: "https://example.com/a.mov")))
        _ = try await manager.cache(try XCTUnwrap(URL(string: "https://example.com/b.mov")))
        XCTAssertEqual(manager.entries().count, 2)
        XCTAssertEqual(manager.clear(), 2_048)
        XCTAssertEqual(manager.entries().count, 0)
    }

    func testLoweringTheQuotaEvictsImmediately() async throws {
        let downloader = FakeDownloader()
        downloader.bytes = 600
        let manager = VideoCacheManager(directory: directory, quotaBytes: 10_000, downloader: downloader)
        _ = try await manager.cache(try XCTUnwrap(URL(string: "https://example.com/a.mov")))
        _ = try await manager.cache(try XCTUnwrap(URL(string: "https://example.com/b.mov")))
        XCTAssertEqual(manager.cachedBytes(), 1_200)
        let removed = manager.setQuota(700)
        XCTAssertEqual(removed.count, 1)
        XCTAssertLessThanOrEqual(manager.cachedBytes(), 700)
    }

    func testLocalFileNameKeepsTheExtensionAndIsStable() throws {
        let manager = VideoCacheManager(directory: directory, quotaBytes: 10, downloader: FakeDownloader())
        let url = try XCTUnwrap(URL(string: "https://example.com/x/y/clip.MP4"))
        XCTAssertEqual(manager.localURL(for: url), manager.localURL(for: url))
        XCTAssertEqual(manager.localURL(for: url).pathExtension, "MP4")
    }
}

// MARK: - Playlist documents

final class VideoPlaylistDocumentTests: XCTestCase {
    private func video(_ id: String, source: WallpaperVideo.Source = .aerial) -> WallpaperVideo {
        WallpaperVideo(id: id, title: id.capitalized,
                       url: URL(string: "https://example.com/\(id).mov")!,
                       source: source, rotation: 90)
    }

    func testRoundTripsThroughJSON() throws {
        let document = VideoPlaylistDocument(name: "Morning", videos: [video("a"), video("b", source: .local)])
        let decoded = try VideoPlaylistDocument.decode(try document.jsonData())
        XCTAssertEqual(decoded.version, VideoPlaylistDocument.formatVersion)
        XCTAssertEqual(decoded.name, "Morning")
        XCTAssertEqual(decoded.videos, document.videos)
    }

    func testWritesAndReadsAFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let document = VideoPlaylistDocument(videos: [video("a")])
        try document.write(to: url)
        XCTAssertEqual(try VideoPlaylistDocument.read(from: url), document)
    }

    func testAPartialDocumentUsesDefaults() throws {
        let document = try VideoPlaylistDocument.decode(Data(#"{"videos":[]}"#.utf8))
        XCTAssertEqual(document.version, 1)
        XCTAssertEqual(document.name, "Playlist")
        XCTAssertTrue(document.videos.isEmpty)
    }
}

// MARK: - Live feeds

final class LiveFeedTests: XCTestCase {
    func testKindDetection() throws {
        XCTAssertEqual(LiveFeedKind.detect(try XCTUnwrap(URL(string: "https://e.com/live.m3u8"))), .hls)
        XCTAssertEqual(LiveFeedKind.detect(try XCTUnwrap(URL(string: "rtsp://cam/stream"))), .rtsp)
        XCTAssertEqual(LiveFeedKind.detect(try XCTUnwrap(URL(string: "https://youtube.com/watch?v=x"))), .youtube)
        XCTAssertEqual(LiveFeedKind.detect(try XCTUnwrap(URL(string: "https://e.com/clip.mp4"))), .mp4)
    }

    func testOnlyRTSPAndYouTubeNeedATool() {
        XCTAssertNil(FeedToolchain.requiredTool(for: .mp4))
        XCTAssertNil(FeedToolchain.requiredTool(for: .hls))
        XCTAssertEqual(FeedToolchain.requiredTool(for: .rtsp), "ffmpeg")
        XCTAssertEqual(FeedToolchain.requiredTool(for: .youtube), "yt-dlp")
    }

    func testFeedBecomesALiveWallpaperVideo() throws {
        let feed = LiveFeed(title: "Studio cam", url: try XCTUnwrap(URL(string: "https://e.com/a.m3u8")),
                            duration: 300)
        XCTAssertEqual(feed.video.source, .live)
        XCTAssertTrue(feed.video.isLive)
        XCTAssertEqual(feed.video.duration, 300)
        XCTAssertEqual(feed.video.title, "Studio cam")
    }
}

// MARK: - Overlay layout

final class OverlayLayoutTests: XCTestCase {
    func testDefaultLayoutIsOffWithASingleClock() {
        let layout = OverlayLayout()
        XCTAssertFalse(layout.isEnabled)
        XCTAssertEqual(layout.modules.count, 1)
        XCTAssertEqual(layout.modules.first?.kind, .clock)
        XCTAssertEqual(layout.modules.first?.zone, .bottomCenter)
    }

    func testZonesCoverSevenAnchorsAndTheGrid() {
        XCTAssertEqual(OverlayZone.allCases.count, 7)
        XCTAssertEqual(OverlayZone.zone(row: 0, column: 0), .topLeft)
        XCTAssertEqual(OverlayZone.zone(row: 1, column: 1), .center)
        XCTAssertEqual(OverlayZone.zone(row: 2, column: 2), .bottomRight)
        XCTAssertNil(OverlayZone.zone(row: 1, column: 0))
        XCTAssertEqual(OverlayZone.bottomRight.anchor.y, 1)
    }

    func testActiveModulesSkipDisabledAndOneModulePerZoneWins() {
        var layout = OverlayLayout(isEnabled: true)
        layout.modules = [
            OverlayModule(kind: .clock, zone: .topLeft, isEnabled: true),
            OverlayModule(kind: .date, zone: .topLeft, isEnabled: true),
            OverlayModule(kind: .battery, zone: .bottomRight, isEnabled: false),
        ]
        let active = layout.activeModules
        XCTAssertEqual(active.count, 1)
        XCTAssertEqual(active.first?.kind, .date, "the last module moved into a zone is the one drawn")
    }

    func testMovingIntoAnOccupiedZoneSwapsBothModules() {
        let clock = OverlayModule(kind: .clock, zone: .topLeft)
        let battery = OverlayModule(kind: .battery, zone: .bottomRight)
        var layout = OverlayLayout(isEnabled: true, modules: [clock, battery])
        let displaced = layout.move(battery.id, to: .topLeft)
        XCTAssertEqual(displaced?.id, clock.id)
        XCTAssertEqual(layout.modules.first { $0.id == battery.id }?.zone, .topLeft)
        XCTAssertEqual(layout.modules.first { $0.id == clock.id }?.zone, .bottomRight,
                       "the module that was in the target zone must not disappear")
        XCTAssertEqual(layout.activeModules.count, 2)
    }

    func testStylesClampToUsableValues() {
        let style = OverlayStyle(fontSize: 400, weight: .bold, colorHex: "#FFFFFF",
                                 shadowOpacity: -2, margin: 1_000)
        XCTAssertEqual(style.clampedFontSize, 96)
        XCTAssertEqual(style.clampedShadow, 0)
        XCTAssertEqual(style.clampedMargin, 240)
    }

    func testStoreRoundTripsAndToleratesAnOlderFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = OverlayLayoutStore(url: url)
        var layout = OverlayLayout(isEnabled: true)
        layout.modules = [OverlayModule(kind: .weather, zone: .topRight)]
        try store.save(layout)
        XCTAssertEqual(store.load(), layout)

        try Data(#"{"isEnabled":true}"#.utf8).write(to: url)
        XCTAssertTrue(store.load().isEnabled)
        XCTAssertEqual(store.load().modules, [])
    }
}


// MARK: - Catalogue filters

final class AerialCatalogFilterTests: XCTestCase {
    private func video(_ id: String, phase: WallpaperPhase? = nil, scene: String? = nil,
                       pack: String? = nil) -> WallpaperVideo {
        WallpaperVideo(id: id, title: id, timeOfDay: phase, scene: scene, pack: pack,
                       url: URL(string: "https://example.com/\(id).mov")!, source: .aerial)
    }

    private var videos: [WallpaperVideo] {
        [video("a", phase: .night, scene: "city", pack: "Aerial"),
         video("b", phase: .day, scene: "coast", pack: "Aerial"),
         video("c", phase: .night, scene: "coast", pack: "Extra"),
         video("d", phase: .day, scene: "space", pack: "Extra")]
    }

    func testEachDimensionFiltersIndependently() {
        XCTAssertEqual(AerialCatalogFilter(phase: .night).apply(to: videos).map(\.id), ["a", "c"])
        XCTAssertEqual(AerialCatalogFilter(scene: "coast").apply(to: videos).map(\.id), ["b", "c"])
        XCTAssertEqual(AerialCatalogFilter(pack: "Extra").apply(to: videos).map(\.id), ["c", "d"])
    }

    func testDimensionsCombine() {
        let filter = AerialCatalogFilter(phase: .night, scene: "coast", pack: "Extra")
        XCTAssertEqual(filter.apply(to: videos).map(\.id), ["c"])
    }

    func testCachedOnlyUsesTheInjectedPredicate() {
        let cached: Set<String> = ["b", "d"]
        let filter = AerialCatalogFilter(cachedOnly: true)
        XCTAssertEqual(filter.apply(to: videos, isCached: { cached.contains($0.id) }).map(\.id), ["b", "d"])
        XCTAssertTrue(filter.isActive)
        XCTAssertFalse(AerialCatalogFilter().isActive)
    }

    func testFacetsAreUniqueAndSorted() {
        XCTAssertEqual(AerialCatalogFilter.scenes(in: videos), ["city", "coast", "space"])
        XCTAssertEqual(AerialCatalogFilter.packs(in: videos), ["Aerial", "Extra"])
        XCTAssertEqual(AerialCatalogFilter.phases(in: videos), [.day, .night])
    }
}

// MARK: - Cache removal and settings

final class VideoCacheRemovalTests: XCTestCase {
    func testRemoveDeletesOnlyTheNamedEntry() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = VideoCacheManager(directory: directory, quotaBytes: 10_000, downloader: FakeDownloader())
        let a = try XCTUnwrap(URL(string: "https://example.com/a.mov"))
        let b = try XCTUnwrap(URL(string: "https://example.com/b.mov"))
        _ = try await manager.cache(a)
        _ = try await manager.cache(b)
        XCTAssertTrue(manager.remove(a))
        XCTAssertFalse(manager.isCached(a))
        XCTAssertTrue(manager.isCached(b))
        XCTAssertFalse(manager.remove(a), "removing a missing entry reports no deletion")
    }
}

final class DesktopVideoSettingsCacheTests: XCTestCase {
    func testOlderSettingsGetStreamingDefaults() throws {
        let json = #"{"isEnabled":true,"playlist":[]}"#
        let settings = try JSONDecoder().decode(DesktopVideoSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.playbackSource, .stream)
        XCTAssertEqual(settings.cacheQuotaBytes, VideoCacheManager.defaultQuotaBytes)
        XCTAssertTrue(settings.feeds.isEmpty)
        XCTAssertEqual(settings.clampedCacheQuota, VideoCacheManager.defaultQuotaBytes)
    }

    func testFeedsAndCacheChoiceRoundTrip() throws {
        var settings = DesktopVideoSettings.default
        settings.playbackSource = .cache
        settings.cacheQuotaBytes = 20 * 1_024 * 1_024 * 1_024
        settings.feeds = [LiveFeed(title: "Lobby", url: URL(string: "https://e.com/lobby.m3u8")!)]
        let decoded = try JSONDecoder().decode(DesktopVideoSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded.playbackSource, .cache)
        XCTAssertEqual(decoded.cacheQuotaBytes, 20 * 1_024 * 1_024 * 1_024)
        XCTAssertEqual(decoded.feeds, settings.feeds)
    }

    func testQuotaIsClampedAwayFromZero() {
        var settings = DesktopVideoSettings.default
        settings.cacheQuotaBytes = 0
        XCTAssertGreaterThanOrEqual(settings.clampedCacheQuota, 1_024 * 1_024 * 1_024)
    }
}
