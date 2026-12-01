import XCTest
import WijetiCore
@testable import WijetiMacOS

/// The MediaRemote adapter's JSON, which is the lock card's music fallback when KatiKati is closed.
final class NowPlayingPayloadTests: XCTestCase {
    private func payload(_ json: String) throws -> NowPlayingPayload {
        try JSONDecoder().decode(NowPlayingPayload.self, from: Data(json.utf8))
    }

    /// The shape the adapter actually prints for a playing track (trimmed of artwork and commands).
    func testPlayingTrackMapsToTheCard() throws {
        let json = """
        {"title":"Sofia Tsatalbasidis - If You Want","artist":"kidsmusic2009","album":"",
         "duration":88.4884,"elapsedTime":12.5,"playbackRate":1,"playing":true}
        """
        let snapshot = try XCTUnwrap(try payload(json).snapshot)
        XCTAssertEqual(snapshot.title, "Sofia Tsatalbasidis - If You Want")
        XCTAssertEqual(snapshot.artist, "kidsmusic2009")
        XCTAssertNil(snapshot.album, "an empty album is no album")
        XCTAssertTrue(snapshot.isPlaying)
        XCTAssertEqual(snapshot.elapsed ?? 0, 12.5, accuracy: 0.001)
        XCTAssertEqual(snapshot.duration ?? 0, 88.4884, accuracy: 0.001)
    }

    /// Nothing playing is an empty object with an empty title, and must not draw a blank card.
    func testEmptyTrackIsNoCard() throws {
        XCTAssertNil(try payload("{}").snapshot)
        XCTAssertNil(try payload(#"{"title":"   "}"#).snapshot)
    }

    /// A paused player still has a track worth showing; `playing` decides the dot, not the card.
    func testPausedTrackIsStillShown() throws {
        let snapshot = try XCTUnwrap(try payload(#"{"title":"Hymn","playbackRate":0}"#).snapshot)
        XCTAssertFalse(snapshot.isPlaying)
        XCTAssertEqual(snapshot.title, "Hymn")
    }

    /// Players that omit `playing` report a playback rate instead.
    func testPlaybackRateStandsInForThePlayingFlag() throws {
        XCTAssertTrue(try XCTUnwrap(try payload(#"{"title":"A","playbackRate":1}"#).snapshot).isPlaying)
        XCTAssertFalse(try XCTUnwrap(try payload(#"{"title":"A"}"#).snapshot).isPlaying)
    }

    /// The probe is nil when the app bundle has no adapter, which `swift test` and `swift run` do not.
    func testMissingAdapterReadsNothing() {
        XCTAssertNil(NowPlayingProbe.read(adapter: nil, framework: nil))
    }
}
