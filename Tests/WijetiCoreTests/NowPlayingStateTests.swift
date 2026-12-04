import XCTest
@testable import WijetiCore

/// The five media states, pinned without a running player: the whole point is that a missing
/// adapter, a closed player and an empty queue stop looking identical to the user.
final class NowPlayingStateTests: XCTestCase {
    private func snapshot(_ title: String?, playing: Bool, artist: String? = nil) -> NowPlayingSnapshot {
        NowPlayingSnapshot(title: title, artist: artist, isPlaying: playing)
    }

    func testPlayingAndPausedKeepTheirTrack() {
        let playing = NowPlayingState.resolve(snapshot: snapshot("Nightcall", playing: true), adapterAvailable: true)
        XCTAssertEqual(playing, .playing(snapshot("Nightcall", playing: true)))
        XCTAssertTrue(playing.isPlaying)
        XCTAssertEqual(playing.snapshot?.title, "Nightcall")

        let paused = NowPlayingState.resolve(snapshot: snapshot("Nightcall", playing: false), adapterAvailable: true)
        XCTAssertEqual(paused, .paused(snapshot("Nightcall", playing: false)))
        XCTAssertFalse(paused.isPlaying)
        XCTAssertNil(paused.emptyTitle)
    }

    func testRunningAdapterWithNoTrackIsIdleNotMissing() {
        XCTAssertEqual(NowPlayingState.resolve(snapshot: nil, adapterAvailable: true), .idle)
        XCTAssertEqual(NowPlayingState.idle.emptyTitle, "Nothing playing")
        XCTAssertNil(NowPlayingState.idle.hint)
    }

    func testAdapterWithoutAPlayerIsUnavailableAndExplainsItself() {
        let state = NowPlayingState.resolve(snapshot: nil, adapterAvailable: true, playerRunning: false)
        XCTAssertEqual(state, .unavailable)
        XCTAssertEqual(state.emptyTitle, "No player running")
        XCTAssertNotNil(state.hint)
    }

    func testMissingAdapterIsItsOwnState() {
        let state = NowPlayingState.resolve(snapshot: nil, adapterAvailable: false, playerRunning: false)
        XCTAssertEqual(state, .adapterMissing, "a missing adapter outranks the player check")
        XCTAssertEqual(state.emptyTitle, "Media adapter unavailable")
        XCTAssertNotNil(state.hint)
    }

    /// The bridge (KatiKati or a widget) may publish a track without the bundled adapter, so a
    /// real snapshot always wins over the adapter check.
    func testATrackSurvivesAMissingAdapter() {
        let state = NowPlayingState.resolve(snapshot: snapshot("Teardrop", playing: true), adapterAvailable: false)
        XCTAssertEqual(state, .playing(snapshot("Teardrop", playing: true)))
    }

    func testBlankTitlesAreNoTrack() {
        XCTAssertEqual(NowPlayingState.resolve(snapshot: snapshot("", playing: true), adapterAvailable: true), .idle)
        XCTAssertEqual(NowPlayingState.resolve(snapshot: snapshot("   ", playing: true), adapterAvailable: true), .idle)
        XCTAssertEqual(NowPlayingState.resolve(snapshot: snapshot(nil, playing: true), adapterAvailable: true), .idle)
    }

    /// Every empty state says something different, which is what the card and the HUD rely on.
    func testEmptyStatesHaveDistinctCopy() {
        let titles = [NowPlayingState.idle, .unavailable, .adapterMissing].compactMap(\.emptyTitle)
        XCTAssertEqual(Set(titles).count, 3)
        XCTAssertFalse(titles.contains(where: \.isEmpty))
    }
}
