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
