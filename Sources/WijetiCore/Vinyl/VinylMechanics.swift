import Foundation

/// The platter's spin, as a value that can be asked for its angle at any instant.
///
/// A tonearm and a record are mechanical: the platter takes a moment to reach speed and coasts
/// down when the motor stops. Modelling that as an exponential approach rather than frame-to-frame
/// integration keeps the animation independent of how often SwiftUI redraws, and lets the whole
/// curve be tested without a window.
public struct VinylPlatter: Equatable, Sendable {
    /// 33⅓ rpm in degrees per second.
    public static func degreesPerSecond(rpm: Double) -> Double { rpm * 6 }

    public static let degreesPerSecondAt33 = degreesPerSecond(rpm: VinylSceneConfig.defaultRPM)

    /// Time constant for spinning up; about 3τ to reach speed.
    public static let spinUpTime: Double = 0.75
    /// Time constant for coasting down; the platter audibly slows before it stops.
    public static let coastTime: Double = 1.6

    public private(set) var anchorDate: Date
    public private(set) var anchorDegrees: Double
    public private(set) var velocity: Double
    public private(set) var targetVelocity: Double

    public init(
        degrees: Double = 0,
        velocity: Double = 0,
        targetVelocity: Double = 0,
        anchorDate: Date = Date()
    ) {
        self.anchorDegrees = degrees
        self.velocity = velocity
        self.targetVelocity = targetVelocity
        self.anchorDate = anchorDate
    }

    /// The angle `elapsed` seconds after the anchor, for the current target speed.
    ///
    /// θ(t) = θ₀ + v_target·t + (v₀ − v_target)·τ·(1 − e^(−t/τ))
    public func angle(after elapsed: TimeInterval) -> Double {
        let t = max(0, elapsed)
        let tau = max(0.05, targetVelocity >= velocity ? Self.spinUpTime : Self.coastTime)
        let decay = 1 - exp(-t / tau)
        return anchorDegrees + targetVelocity * t + (velocity - targetVelocity) * tau * decay
    }

    public func angle(at date: Date) -> Double {
        angle(after: date.timeIntervalSince(anchorDate))
    }

    public func velocity(after elapsed: TimeInterval) -> Double {
        let t = max(0, elapsed)
        let tau = max(0.05, targetVelocity >= velocity ? Self.spinUpTime : Self.coastTime)
        return targetVelocity + (velocity - targetVelocity) * exp(-t / tau)
    }

    /// Re-anchors so the next `angle(at:)` starts where the platter is now, then retargets.
    public mutating func retarget(to target: Double, at date: Date) {
        anchorDegrees = angle(at: date)
        velocity = velocity(after: date.timeIntervalSince(anchorDate))
        anchorDate = date
        targetVelocity = max(0, target)
    }

    /// True once a stopped platter has effectively stopped.
    public var isStopped: Bool { abs(velocity) < 0.5 && targetVelocity == 0 }
}

/// When the scene still needs new frames, and when it may rest on one still image.
///
/// The platter coasts down analytically and the arm eases home, so the scene must keep drawing
/// for a while after playback stops. Once both have finished nothing changes on screen, and a
/// wallpaper that keeps asking for frames would burn power for a picture nobody can see move.
public enum VinylFramePolicy {
    /// Long enough for the coast-down and the arm swing to finish, plus a margin for a slow frame.
    public static let settleDelay: TimeInterval =
        VinylPlatter.coastTime * 4 + VinylTonearm.swingDuration + 0.3

    /// Drawing is needed only while the surface is allowed to animate and has not settled yet.
    public static func shouldDraw(animating: Bool, settled: Bool) -> Bool {
        animating && !settled
    }
}

/// Where the stylus sits, and where the arm points.
public enum VinylTonearm {
    /// Off the record, behind the platter.
    public static let restDegrees: Double = -6
    /// First groove, at the record's outer edge.
    public static let outerGrooveDegrees: Double = 18
    /// Last groove, close to the label.
    public static let innerGrooveDegrees: Double = 44
    /// How long the arm takes to swing on or lift off.
    public static let swingDuration: Double = 0.7

    /// The arm angle that corresponds to `progress` through the record (0…1).
    public static func grooveDegrees(progress: Double) -> Double {
        let p = min(max(progress, 0), 1)
        return outerGrooveDegrees + (innerGrooveDegrees - outerGrooveDegrees) * p
    }

    /// Paused or idle parks the arm; playing tracks the groove under the stylus.
    public static func angle(progress: Double, engaged: Bool) -> Double {
        engaged ? grooveDegrees(progress: progress) : restDegrees
    }

    /// Position within the track, extrapolated from the last probe reading.
    ///
    /// The media probe is read every couple of seconds, so a counter frozen at the sample would
    /// make the arm stutter in steps. Playing adds the time since the sample; paused does not.
    public static func progress(
        elapsed: Double?,
        duration: Double?,
        sampledAt: Date,
        now: Date,
        isPlaying: Bool
    ) -> Double {
        guard let duration, duration > 0 else { return 0 }
        var position = max(0, elapsed ?? 0)
        if isPlaying {
            position += max(0, now.timeIntervalSince(sampledAt))
        }
        return min(max(position / duration, 0), 1)
    }

    /// Smoothstep, so an arm swing starts and ends at rest instead of snapping.
    public static func eased(from start: Double, to end: Double, fraction: Double) -> Double {
        let f = min(max(fraction, 0), 1)
        let s = f * f * (3 - 2 * f)
        return start + (end - start) * s
    }
}

/// How often the Vinyl controller wakes to read media and guards.
///
/// A settled scene draws no frames, but the controller still has to ask two questions: what is
/// playing, and may the deck move. Asking every two seconds while the song is quiet or the deck
/// is covered is wake-up cost for an answer that cannot change that fast. The intervals below
/// keep the playing case prompt and slow the quiet cases down.
public enum VinylPollPolicy {
    /// Playing and visible: prompt enough that a skip reads within a beat.
    public static let activeInterval: TimeInterval = 2.0
    /// Paused or idle media: a new song still appears within a few seconds.
    public static let quietMediaInterval: TimeInterval = 6.0
    /// Guarded but visible (Low Power Mode, thermal, battery): resume promptly.
    public static let guardedInterval: TimeInterval = 6.0
    /// Covered by windows: nothing is visible, so only look now and then.
    public static let coveredInterval: TimeInterval = 15.0

    /// Media read interval. Zero means no timer: a covered deck does not read the media source
    /// at all, and reads once more when coverage clears (see `guardInterval`).
    public static func mediaInterval(isPlaying: Bool, covered: Bool) -> TimeInterval {
        if covered { return 0 }
        return isPlaying ? activeInterval : quietMediaInterval
    }

    public static func guardInterval(reasons: [PauseReason]) -> TimeInterval {
        guard !reasons.isEmpty else { return activeInterval }
        // Covered alone is the case where the picture cannot be seen at all. Any other pause
        // reason can clear while the user is looking at the desktop, so stay responsive.
        return reasons.allSatisfy({ $0 == .hidden }) ? coveredInterval : guardedInterval
    }
}

/// The touch model for scratching the record and cueing the arm.
///
/// The drag itself is in screen points; these pure functions turn it into degrees of rotation
/// and a lift fraction so the result can be tested without a window.
public enum VinylScratch {
    /// Degrees of rotation per point dragged sideways across the record.
    public static let degreesPerPoint: Double = 0.85
    /// How far the user has to drag up or down to lift the arm fully off the record.
    public static let armSpanPoints: Double = 120

    /// The platter angle after a sideways drag from `startDegrees`.
    public static func degrees(from startDegrees: Double, dragPoints: Double) -> Double {
        startDegrees + dragPoints * degreesPerPoint
    }

    /// The arm's lift, 0 (on the record) to 1 (parked at rest), after a vertical drag.
    /// Dragging up lifts the arm; dragging down lowers it.
    public static func lift(from start: Double, dragPoints: Double) -> Double {
        min(max(start - dragPoints / armSpanPoints, 0), 1)
    }

    /// The arm fraction the arm shows when the user has lifted it by `lift`.
    /// A full lift parks the arm; any smaller lift blends toward the groove position.
    public static func armFraction(cued: Double, grooveFraction: Double) -> Double {
        let lifted = grooveFraction * (1 - min(max(cued, 0), 1))
        return lifted
    }
}

/// The degrees a scratch adds to the platter, with a short coast after release.
///
/// While the finger is down, `drag` moves the offset directly. On release the record keeps some
/// of its speed and then eases back to the playback position, so the label does not stay
/// permanently out of step with the song and the deck feels like a record, not a slider.
///
/// offset(t) = (base + velocity · t) · e^(−t / τ), which equals `base` at release, coasts
/// forward for a moment, and returns to zero as t grows.
public struct VinylScratchRotor: Equatable, Sendable {
    /// Time constant for the return to the playback position.
    public static let returnTime: Double = 1.2
    /// Fastest coast allowed, in degrees per second, so a wild flick does not spin the label.
    public static let maxVelocity: Double = 360

    public private(set) var base: Double = 0
    public private(set) var velocity: Double = 0
    public private(set) var releasedAt: Date?

    public init() {}

    public var isDragging: Bool { releasedAt == nil }

    /// Starts a drag: any coast in progress ends where it is now.
    public mutating func begin(at date: Date) {
        base = offset(at: date)
        velocity = 0
        releasedAt = nil
    }

    /// Moves the scratch while the finger is down. `delta` is the change since the last call,
    /// and `dt` the time since the last call, used to estimate release speed.
    public mutating func drag(delta: Double, dt: TimeInterval) {
        base += delta
        if dt > 0.001 {
            let instant = delta / dt
            // A smooth estimate, so one jittery event does not become the release speed.
            velocity = min(max(velocity * 0.5 + instant * 0.5, -Self.maxVelocity), Self.maxVelocity)
        }
    }

    public mutating func release(at date: Date) {
        releasedAt = date
    }

    /// The offset right now, in degrees.
    public func offset(at date: Date) -> Double {
        guard let releasedAt else { return base }
        let t = max(0, date.timeIntervalSince(releasedAt))
        return (base + velocity * t) * exp(-t / Self.returnTime)
    }
}
