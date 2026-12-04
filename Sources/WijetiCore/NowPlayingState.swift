import Foundation

/// What a media surface can honestly say about playback right now.
///
/// The old cards collapsed every failure into "Nothing playing", so a missing adapter, a closed
/// player and an empty queue looked identical. These five states are the difference, and each has
/// its own copy.
///
/// `WijetiBridge.NowPlayingSnapshot` is the shared wire type and stays untouched (it is mirrored
/// verbatim into KatiKati); this is the host's interpretation of it.
public enum NowPlayingState: Equatable, Sendable {
    case playing(NowPlayingSnapshot)
    case paused(NowPlayingSnapshot)
    /// A supported player is running but has nothing queued.
    case idle
    /// The adapter works, but no supported player is running — nothing to ask.
    case unavailable
    /// The bundled MediaRemote adapter (or perl) is missing, so there is nothing to ask with.
    case adapterMissing

    /// Maps one read to a state.
    ///
    /// A snapshot always wins: a track that exists is shown even when the bundled adapter is
    /// absent, because the bridge (KatiKati or a widget) may be the one publishing it.
    /// `playerRunning` is only meaningful when there is no track, and defaults to `true` so a
    /// caller that cannot tell does not invent an "unavailable" answer.
    public static func resolve(
        snapshot: NowPlayingSnapshot?,
        adapterAvailable: Bool,
        playerRunning: Bool = true
    ) -> NowPlayingState {
        if let snapshot {
            let title = snapshot.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !title.isEmpty {
                return snapshot.isPlaying ? .playing(snapshot) : .paused(snapshot)
            }
        }
        guard adapterAvailable else { return .adapterMissing }
        return playerRunning ? .idle : .unavailable
    }

    /// The track, when there is one.
    public var snapshot: NowPlayingSnapshot? {
        switch self {
        case .playing(let snapshot), .paused(let snapshot): return snapshot
        case .idle, .unavailable, .adapterMissing: return nil
        }
    }

    public var isPlaying: Bool {
        if case .playing = self { return true }
        return false
    }

    /// The line a card or HUD prints when there is no track.
    public var emptyTitle: String? {
        switch self {
        case .idle: return "Nothing playing"
        case .unavailable: return "No player running"
        case .adapterMissing: return "Media adapter unavailable"
        case .playing, .paused: return nil
        }
    }

    /// A non-blocking hint for the empty states. Nothing here prompts macOS: these are lines of
    /// text under a card, never a system dialog, and consent stays a user click in Permissions.
    public var hint: String? {
        switch self {
        case .unavailable: return "Open Music or Spotify, then press play."
        case .adapterMissing: return "Reinstall Wijeti, or check Settings → Permissions."
        case .idle, .playing, .paused: return nil
        }
    }
}
