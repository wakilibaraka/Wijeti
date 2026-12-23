import XCTest
@testable import WijetiCore

/// Phase 0 contract tests. These run without AppKit: liveness is injected, so alive, dead and
/// a recycled pid are all deterministic.
final class WijetiBridgeTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wijeti-bridge-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var paths: BridgePaths { BridgePaths(directory: directory) }
    private func peer(_ pid: Int32, _ bundle: String, at now: TimeInterval = 100) -> BridgePeer {
        BridgePeer(pid: pid, bundleIdentifier: bundle, updatedAt: now)
    }

    // MARK: Round trips

    func testInlineWidgetCapabilityRoundTripsAndOldOrUnknownEntriesAreIgnored() throws {
        let decoder = JSONDecoder()
        let data = Data(#"{"id":"old","title":"Old","hidden":false,"screens":[],"inBackground":false}"#.utf8)
        XCTAssertNil(try decoder.decode(WidgetPublication.self, from: data).inlineKind)
        var widget = WidgetPublication(id: "a", inlineKind: .dayProgress)
        XCTAssertEqual(try decoder.decode(WidgetPublication.self, from: JSONEncoder().encode(widget)).inlineKind, .dayProgress)
        widget.inlineRenderer = "future"
        XCTAssertNil(try decoder.decode(WidgetPublication.self, from: JSONEncoder().encode(widget)).inlineKind)
    }

    func testKatiKatiStateRoundTrips() throws {
        let state = KatiKatiBridgeState(
            peer: peer(41, BridgeContract.katiKatiBundleID),
            delegatedSurfaces: [.wallpaper, .lockScreen],
            wallpaperHandoff: WallpaperHandoff(phase: .released,
                                               originalURLsByDisplayUUID: ["A1": "file:///w/one.jpg"],
                                               changedAt: 99),
            sharedData: SharedData(weather: WeatherSnapshot(temperatureCelsius: 18),
                                   calendarEvents: [CalendarEventSnapshot(id: "e1", title: "Standup",
                                                                          start: 10, end: 20)]),
            lockScreen: LockScreenState(enabled: true, detail: .busyOnly)
        )
        let file = BridgeFile(url: paths.katiKatiState)
        try file.write(state)
        XCTAssertEqual(file.read(KatiKatiBridgeState.self), state)
    }

    func testWijetiStateRoundTrips() throws {
        let state = WijetiBridgeState(
            peer: peer(42, BridgeContract.wijetiBundleID),
            claimedSurfaces: [.wallpaper, .desktopWidgets],
            wallpaper: WallpaperPublication(mode: "time", owner: "wijeti",
                                            accentHexes: ["#112233"], paintedAt: 120, paintedFile: "/tmp/a.jpg"),
            widgets: [WidgetPublication(id: "DigitalClock.widget", title: "Clock", screens: [1],
                                        inBackground: true,
                                        frame: WidgetSlot(slot: 2, x: 24, y: 24, width: 300, height: 120))],
            lockScreenTokens: ["material": "glass"]
        )
        let file = BridgeFile(url: paths.wijetiState)
        try file.write(state)
        XCTAssertEqual(file.read(WijetiBridgeState.self), state)
    }

    func testWidgetRolesAndSafeAreasRoundTripAndOlderFilesLoad() throws {
        var state = WijetiBridgeState(peer: peer(42, BridgeContract.wijetiBundleID))
        state.widgetRoles = ["NowPlaying.widget": WidgetRole.nowPlaying.rawValue]
        state.safeAreas = [
            SafeAreaPublication(
                displayUUID: "display",
                rect: BridgeRect(x: 20, y: 94, width: 1400, height: 700)
            )
        ]
        let file = BridgeFile(url: paths.wijetiState)
        try file.write(state)
        XCTAssertEqual(file.read(WijetiBridgeState.self), state)

        // A file written before the fields existed must decode to empty, not fail.
        try Data(#"{"schemaVersion":1}"#.utf8).write(to: file.url)
        let older = try XCTUnwrap(file.read(WijetiBridgeState.self))
        XCTAssertTrue(older.widgetRoles.isEmpty)
        XCTAssertTrue(older.safeAreas.isEmpty)
    }

    func testClearanceBandsAndWeatherPreferencesRoundTrip() throws {
        let state = KatiKatiBridgeState(
            peer: peer(41, BridgeContract.katiKatiBundleID),
            clearanceBands: [
                ClearanceBand(displayUUID: "A1", surface: .sideDeck,
                              rect: BridgeRect(x: 0, y: 0, width: 420, height: 870), edge: "left",
                              updatedAt: 12),
                ClearanceBand(displayUUID: "A1", surface: .edgeBar,
                              rect: BridgeRect(x: 1390, y: 300, width: 50, height: 400), edge: "right",
                              autoHide: true, updatedAt: 13),
                ClearanceBand(displayUUID: "A1", surface: .desktopBox,
                              rect: BridgeRect(x: 80, y: 120, width: 300, height: 280),
                              identifier: "box-1", updatedAt: 14),
            ],
            weatherPreferences: WeatherPreferenceSync(
                cityName: "Nairobi", latitude: -1.29, longitude: 36.82,
                temperatureUnit: "celsius", windUnit: "kmh")
        )
        let file = BridgeFile(url: paths.katiKatiState)
        try file.write(state)
        let read = try XCTUnwrap(file.read(KatiKatiBridgeState.self))
        XCTAssertEqual(read, state)
        XCTAssertEqual(read.clearanceBands.map(\.surface), [.sideDeck, .edgeBar, .desktopBox])
        XCTAssertEqual(read.weatherPreferences?.cityName, "Nairobi")
    }

    func testNewFieldsDecodeAsDefaultsFromOlderFiles() throws {
        let katiKati = try JSONDecoder().decode(
            KatiKatiBridgeState.self, from: Data(#"{"schemaVersion":1}"#.utf8)
        )
        XCTAssertTrue(katiKati.clearanceBands.isEmpty)
        XCTAssertNil(katiKati.weatherPreferences)

        let wijeti = try JSONDecoder().decode(
            WijetiBridgeState.self, from: Data(#"{"schemaVersion":1}"#.utf8)
        )
        XCTAssertFalse(wijeti.isScreenLocked)
        XCTAssertNil(wijeti.wallpaper.luminance)
    }

    func testLuminanceAndLockFlagRoundTrip() throws {
        var state = WijetiBridgeState(
            peer: peer(42, BridgeContract.wijetiBundleID),
            wallpaper: WallpaperPublication(mode: "both", accentHexes: ["#112233"], luminance: 0.42),
            isScreenLocked: true
        )
        let file = BridgeFile(url: paths.wijetiState)
        try file.write(state)
        XCTAssertEqual(file.read(WijetiBridgeState.self), state)

        state.isScreenLocked = false
        state.wallpaper.luminance = nil
        try file.write(state)
        let read = try XCTUnwrap(file.read(WijetiBridgeState.self))
        XCTAssertFalse(read.isScreenLocked)
        XCTAssertNil(read.wallpaper.luminance)
    }

    // MARK: Single-writer isolation

    func testWritesPreserveUnknownKeys() throws {
        let file = BridgeFile(url: paths.wijetiState)
        try Data(#"{"writtenByANewerBuild":true,"schemaVersion":1}"#.utf8).write(to: file.url)
        try file.write(WijetiBridgeState(peer: peer(42, BridgeContract.wijetiBundleID)))
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: file.url)) as? [String: Any]
        XCTAssertEqual(raw?["writtenByANewerBuild"] as? Bool, true)
        XCTAssertEqual(raw?["schemaVersion"] as? Int, 1)
    }

    func testWritingOneFileNeverTouchesTheOther() throws {
        let katiKati = BridgeFile(url: paths.katiKatiState)
        let wijeti = BridgeFile(url: paths.wijetiState)
        try katiKati.write(KatiKatiBridgeState(peer: peer(41, BridgeContract.katiKatiBundleID)))
        let before = try Data(contentsOf: katiKati.url)
        try wijeti.write(WijetiBridgeState(peer: peer(42, BridgeContract.wijetiBundleID)))
        try wijeti.write(WijetiBridgeState(peer: peer(42, BridgeContract.wijetiBundleID),
                                           claimedSurfaces: [.wallpaper]))
        XCTAssertEqual(try Data(contentsOf: katiKati.url), before)
        XCTAssertEqual(katiKati.read(KatiKatiBridgeState.self)?.delegatedSurfaces, [])
    }

    // MARK: Liveness

    func testLivenessStates() {
        let alive: (Int32, String) -> Bool = { _, _ in true }
        let dead: (Int32, String) -> Bool = { _, _ in false }
        let expected = BridgeContract.wijetiBundleID

        XCTAssertEqual(BridgePeer.status(of: nil, expectedBundleID: expected, isAlive: alive), .notInstalled)
        XCTAssertEqual(BridgePeer.status(of: peer(42, expected), expectedBundleID: expected, isAlive: alive), .running)
        XCTAssertEqual(BridgePeer.status(of: peer(42, expected), expectedBundleID: expected, isAlive: dead), .stopped)
        // Recycled pid: the probe refuses the pid because it now belongs to something else.
        XCTAssertEqual(BridgePeer.status(of: peer(7, expected), expectedBundleID: expected, isAlive: { _, _ in false }),
                       .stopped)
        // A pid stored under the wrong bundle id is never trusted, even if it is alive.
        XCTAssertEqual(BridgePeer.status(of: peer(42, "com.example.other"), expectedBundleID: expected, isAlive: alive),
                       .stopped)
        XCTAssertEqual(BridgePeer.status(of: peer(0, expected), expectedBundleID: expected, isAlive: alive), .stopped)
    }

    // MARK: Freshness and recovery

    func testFreshnessAndConnectionState() {
        let expected = BridgeContract.wijetiBundleID
        let alive: (Int32, String) -> Bool = { _, _ in true }
        let dead: (Int32, String) -> Bool = { _, _ in false }
        let now: TimeInterval = 1_000

        let fresh = peer(42, expected, at: now - 5)
        let stale = peer(42, expected, at: now - BridgeContract.staleAfter - 1)
        XCTAssertTrue(BridgeFreshness.isFresh(fresh, now: now))
        XCTAssertFalse(BridgeFreshness.isFresh(stale, now: now))
        XCTAssertFalse(BridgeFreshness.isFresh(nil, now: now))
        XCTAssertEqual(BridgePeer.connectionState(of: fresh, expectedBundleID: expected, isAlive: alive, now: now), .connected)
        XCTAssertEqual(BridgePeer.connectionState(of: stale, expectedBundleID: expected, isAlive: alive, now: now), .degraded)
        XCTAssertEqual(BridgePeer.connectionState(of: fresh, expectedBundleID: expected, isAlive: dead, now: now), .off)
        XCTAssertEqual(BridgePeer.connectionState(of: nil, expectedBundleID: expected, isAlive: alive, now: now), .off)
        // A snapshot far in the future is also treated as untrustworthy.
        XCTAssertFalse(BridgeFreshness.isFresh(peer(42, expected, at: now + BridgeContract.staleAfter + 1), now: now))
    }

    func testWijetiWeatherPreferencesRoundTripAndNilClearing() throws {
        let file = BridgeFile(url: paths.wijetiState)
        var state = WijetiBridgeState(peer: peer(42, BridgeContract.wijetiBundleID))
        state.weatherPreferences = WeatherPreferenceSync(
            cityName: "Nairobi", latitude: -1.29, longitude: 36.82,
            temperatureUnit: "fahrenheit", windUnit: "mph", editedAt: 1234
        )
        try file.write(state)
        let read = try XCTUnwrap(file.read(WijetiBridgeState.self))
        XCTAssertEqual(read.weatherPreferences, state.weatherPreferences)
        XCTAssertEqual(read.weatherPreferences?.editedAt, 1234)

        state.weatherPreferences = nil
        try file.write(state)
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file.url)) as? [String: Any])
        XCTAssertTrue(raw.keys.contains("weatherPreferences"))
        XCTAssertTrue(raw["weatherPreferences"] is NSNull)
        XCTAssertNil(try XCTUnwrap(file.read(WijetiBridgeState.self)).weatherPreferences)
    }

    // MARK: Wallpaper handoff

    func testUnknownHandoffPhaseReadsAsIdle() throws {
        let json = #"{"phase":"quantum","originalURLsByDisplayUUID":{},"changedAt":1}"#
        let handoff = try JSONDecoder().decode(WallpaperHandoff.self, from: Data(json.utf8))
        XCTAssertEqual(handoff.phase, .idle)
    }

    func testReleasedHandoffCarriesOriginalsToWijeti() throws {
        let handoff = WallpaperHandoff(phase: .released,
                                       originalURLsByDisplayUUID: ["A1": "file:///one.jpg", "B2": "file:///two.jpg"],
                                       changedAt: 5)
        let decoded = try JSONDecoder().decode(WallpaperHandoff.self,
                                               from: try JSONEncoder().encode(handoff))
        XCTAssertEqual(decoded.originalURLsByDisplayUUID.count, 2)
        XCTAssertEqual(decoded.phase, .released)
    }

    // MARK: Redaction

    /// Busy-only redacts the calendar, which is what its "Event detail" row means. The track
    /// passes through untouched: the system's lock screen shows what is playing, and hiding it
    /// here is what kept the lock music card empty.
    func testPrivateDetailHidesEventNamesButKeepsMusicAndShape() {
        let shared = SharedData(
            weather: WeatherSnapshot(temperatureCelsius: 21, place: "Nairobi"),
            nowPlaying: NowPlayingSnapshot(title: "Song", artist: "Band", album: "LP", isPlaying: true),
            calendarEvents: [CalendarEventSnapshot(id: "e1", title: "Board meeting", start: 1, end: 2)]
        )
        let redacted = shared.redacted(for: .busyOnly)
        XCTAssertEqual(redacted.calendarEvents.first?.title, "Busy")
        XCTAssertEqual(redacted.calendarEvents.first?.start, 1)
        XCTAssertEqual(redacted.nowPlaying?.title, "Song")
        XCTAssertEqual(redacted.nowPlaying?.artist, "Band")
        XCTAssertEqual(redacted.nowPlaying?.isPlaying, true)
        XCTAssertEqual(redacted.weather?.temperatureCelsius, 21)
        XCTAssertEqual(shared.redacted(for: .titles), shared)
    }

    // MARK: Arbitration

    func testOwnerMatrix() {
        let katiKati = KatiKatiBridgeState(peer: peer(41, BridgeContract.katiKatiBundleID),
                                           delegatedSurfaces: [.wallpaper])
        let claimed = WijetiBridgeState(peer: peer(42, BridgeContract.wijetiBundleID),
                                        claimedSurfaces: [.wallpaper])
        XCTAssertEqual(BridgeArbitration.owner(of: .wallpaper, katiKati: katiKati, wijeti: claimed,
                                               wijetiRunning: true), .wijeti)
        // Delegated but Wijeti is gone: the shell must keep painting.
        XCTAssertEqual(BridgeArbitration.owner(of: .wallpaper, katiKati: katiKati, wijeti: claimed,
                                               wijetiRunning: false), .katiKati)
        // Delegated, Wijeti alive but has not claimed yet.
        XCTAssertEqual(BridgeArbitration.owner(of: .wallpaper, katiKati: katiKati, wijeti: nil,
                                               wijetiRunning: true), .katiKati)
        // Both think they own it.
        XCTAssertEqual(BridgeArbitration.owner(of: .wallpaper, katiKati: nil, wijeti: claimed,
                                               wijetiRunning: true), .conflict)
        // Stale claim when Wijeti is no longer running falls back to KatiKati.
        XCTAssertEqual(BridgeArbitration.owner(of: .wallpaper, katiKati: nil, wijeti: claimed,
                                               wijetiRunning: false), .katiKati)
        XCTAssertEqual(BridgeArbitration.owner(of: .desktopWidgets, katiKati: katiKati, wijeti: claimed,
                                               wijetiRunning: true), .katiKati)
    }

    // MARK: URL router

    func testRouterRoundTrips() {
        let actions: [WijetiAction] = [
            .library(category: "Weather"),
            .library(category: nil),
            .addWidget(id: "DigitalClock.widget"),
            .wallpaperFolder(path: "/Users/me/Pictures/Wallpapers"),
            .refresh,
            .reload,
            .lockAll(true),
            .lockAll(false),
            .interactive(true),
            .layout(false),
        ]
        for action in actions {
            XCTAssertEqual(WijetiURLRouter.action(from: WijetiURLRouter.url(for: action)), action,
                           "round trip failed for \(action)")
        }
        XCTAssertNil(WijetiURLRouter.action(from: URL(string: "https://example.com/library")!))
        XCTAssertNil(WijetiURLRouter.action(from: URL(string: "wijeti://nonsense")!))
        XCTAssertNil(WijetiURLRouter.action(from: URL(string: "wijeti://lock/maybe")!))
        XCTAssertNil(WijetiURLRouter.action(from: URL(string: "wijeti://interactive/maybe")!))
        XCTAssertNil(WijetiURLRouter.action(from: URL(string: "wijeti://layout/maybe")!))
    }
}

extension WijetiBridgeTests {
    func testWallpaperUpdatesRetainPublishedWidgets() {
        let livePeer = BridgePeer(pid: 42, bundleIdentifier: BridgeContract.wijetiBundleID, updatedAt: 123)
        let widget = WidgetPublication(id: "digitalClock")
        var state = WijetiBridgeState(peer: livePeer, claimedSurfaces: [.desktopWidgets], widgets: [widget])
        state.updateWallpaper(WallpaperPublication(mode: "time"), claimed: true, peer: livePeer)
        XCTAssertEqual(state.widgets, [widget])
        XCTAssertTrue(state.claims(.desktopWidgets))
        XCTAssertTrue(state.claims(.wallpaper))
        state.updateWallpaper(WallpaperPublication(), claimed: false, peer: livePeer)
        XCTAssertEqual(state.widgets, [widget])
        XCTAssertTrue(state.claims(.desktopWidgets))
        XCTAssertFalse(state.claims(.wallpaper))
    }
}
