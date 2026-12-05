import Foundation

/// A smoothed three-band level reading, each band in `0...1`.
///
/// The source is deliberately an interface: the depth wallpaper only needs levels, so the audio
/// tap (permission-gated) can be swapped for a synthetic source in tests and on machines where
/// capture is refused.
public struct AudioLevels: Equatable, Sendable {
    public var bass: Double
    public var mid: Double
    public var treble: Double

    public init(bass: Double = 0, mid: Double = 0, treble: Double = 0) {
        self.bass = Self.clamp(bass)
        self.mid = Self.clamp(mid)
        self.treble = Self.clamp(treble)
    }

    public static let silent = AudioLevels()

    public var isSilent: Bool { bass == 0 && mid == 0 && treble == 0 }

    public var peak: Double { max(bass, mid, treble) }

    /// The clock's glow multiplier for these levels.
    ///
    /// Capped at `maximum` so a loud passage cannot wash the clock out; silence returns exactly
    /// 1, which is the value the contrast tests pin.
    public func clockGain(maximum: Double = 1.35) -> Double {
        guard !isSilent else { return 1 }
        let cap = max(1, maximum)
        return min(cap, 1 + peak * (cap - 1))
    }

    /// Frame-rate-independent smoothing: a new reading moves the level by at most `factor`,
    /// which keeps the dock from flickering on every beat.
    public func smoothed(towards next: AudioLevels, factor: Double) -> AudioLevels {
        let f = min(max(factor, 0), 1)
        return AudioLevels(
            bass: bass + (next.bass - bass) * f,
            mid: mid + (next.mid - mid) * f,
            treble: treble + (next.treble - treble) * f
        )
    }

    private static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }
}

/// Where the levels come from. A tap source is AppKit/CoreAudio work; core only names the
/// contract so both the wallpaper and the clock can share one reading.
public protocol AudioLevelSource: AnyObject {
    var levels: AudioLevels { get }
}

/// A source tests and previews can drive; it never touches the microphone or system audio.
public final class SyntheticAudioLevelSource: AudioLevelSource, @unchecked Sendable {
    public private(set) var levels: AudioLevels
    private let lock = NSLock()

    public init(levels: AudioLevels = .silent) {
        self.levels = levels
    }

    public func set(_ levels: AudioLevels) {
        lock.lock()
        self.levels = levels
        lock.unlock()
    }
}
