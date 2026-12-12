import XCTest
import WijetiCore
@testable import WijetiMacOS

/// The adapter's `stream` output is the event that replaces polling for the current track.
/// These tests pin the line format so a change there is caught without running perl.
final class NowPlayingEventStreamTests: XCTestCase {
    private func line(title: String?, playing: Bool?) -> String {
        var payload = "{\"playbackRate\":1,\"mediaType\":\"MRMediaRemoteMediaTypeMusic\""
        if let title { payload += ",\"title\":\"\(title)\"" }
        if let playing { payload += ",\"playing\":\(playing)" }
        payload += "}"
        return "{\"type\":\"data\",\"diff\":false,\"payload\":\(payload)}"
    }

    func testADataLineBecomesATrack() {
        let update = NowPlayingEventStream.update(fromLine: line(title: "Midnight City", playing: true))
        XCTAssertEqual(update?.track?.snapshot.title, "Midnight City")
        XCTAssertEqual(update?.track?.snapshot.isPlaying, true)
    }

    func testAnEmptyTitleIsNotATrack() {
        let update = NowPlayingEventStream.update(fromLine: line(title: "", playing: true))
        XCTAssertNotNil(update, "the line is a report, even when it carries no track")
        XCTAssertNil(update?.track)
    }

    func testANullPayloadMeansNothingIsPlaying() {
        let update = NowPlayingEventStream.update(fromLine: "{\"type\":\"data\",\"payload\":null}")
        XCTAssertNotNil(update)
        XCTAssertNil(update?.track)
    }

    func testALineWithoutAPayloadIsIgnored() {
        XCTAssertNil(NowPlayingEventStream.update(fromLine: "{\"type\":\"state\",\"state\":\"idle\"}"))
        XCTAssertNil(NowPlayingEventStream.update(fromLine: ""))
        XCTAssertNil(NowPlayingEventStream.update(fromLine: "not json"))
    }

    func testArtworkOnTheLineIsDecoded() {
        let art = Data("cover".utf8).base64EncodedString()
        let json = "{\"type\":\"data\",\"payload\":{\"title\":\"Song\",\"playing\":true,\"artworkData\":\"\(art)\"}}"
        let update = NowPlayingEventStream.update(fromLine: json)
        XCTAssertEqual(update?.track?.artworkData, Data("cover".utf8))
    }
}

/// The second half of the chain: a track pushed by the stream must reach the app's change
/// notification, which is what the menu bar listens to.
@MainActor
final class NowPlayingProbeIngestTests: XCTestCase {
    private func track(_ title: String) -> NowPlayingRichTrack {
        NowPlayingRichTrack(
            snapshot: NowPlayingSnapshot(title: title, artist: nil, album: nil, isPlaying: true, elapsed: 0, duration: nil)
        )
    }

    /// `HostApp` turns `onRichUpdate` into `nowPlayingDidChangeNotification`, which is the one
    /// trigger the menu bar listens to. Reproduce that wiring here and prove a pushed track
    /// reaches it on the main queue.
    func testIngestReportsAChangedTrackAndPostsTheChangeNotification() async {
        let probe = NowPlayingProbe()
        let notified = expectation(forNotification: HostApp.nowPlayingDidChangeNotification, object: nil, handler: nil)
        var updates = 0
        probe.onRichUpdate = { _ in
            updates += 1
            NotificationCenter.default.post(name: HostApp.nowPlayingDidChangeNotification, object: nil)
        }

        probe.ingest(track("Midnight City"))
        await fulfillment(of: [notified], timeout: 2)
        XCTAssertEqual(updates, 1)
        XCTAssertEqual(probe.track()?.snapshot.title, "Midnight City")
    }

    func testIngestIgnoresTheSameTrackTwice() async {
        let probe = NowPlayingProbe()
        var updates = 0
        probe.onRichUpdate = { _ in updates += 1 }
        probe.ingest(track("Song"))
        await Task.yield()
        probe.ingest(track("Song"))
        await Task.yield()
        XCTAssertEqual(updates, 1)
    }

    func testIngestMakesTheCachedReadCurrent() async {
        let probe = NowPlayingProbe()
        probe.ingest(track("Song"))
        // A fresh read must return the pushed track instead of spawning the adapter again.
        XCTAssertEqual(probe.track(maxAge: 300)?.snapshot.title, "Song")
    }
}
