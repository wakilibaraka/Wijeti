import Foundation

/// How Wijeti's own layers arrive when the screen unlocks.
///
/// macOS owns `loginwindow`, so there is no loginwindow-to-desktop animation to hook. What can be
/// staged is the other half of the picture: the cards are up over the native lock wallpaper, and
/// the desktop surface is behind the shield painting the *same* base frame. Unlocking therefore
/// reveals a surface that is already correct; the choreography only settles the layer on top of it
/// — the depth clock glides into place, the Music Dock rises, the companion HUD fades up, and a
/// brief blur lifts — so the first second after unlock reads as one continuous scene rather than a
/// crossfade between two apps.
///
/// Every stage is expressed against `totalDuration` so the desktop, the dock and the HUD can be
/// driven from one clock and stay in step.
///
/// **Honest limits this choreography does not cross:**
/// * Wijeti does not own `loginwindow`. The unlock itself is macOS's; this only settles Wijeti's
///   own layers over the claim that the desktop surface is already painting the same frame.
/// * The lock cards stay on the existing `canBecomeVisibleWithoutLogin` panel pinned into a
///   private SkyLight space, **cards only** — that panel must never try to cover the login UI.
/// * The lock-screen wallpaper is the macOS desktop picture, written through
///   `NSWorkspace.setDesktopImageURL` (via `SceneWallpaperSync`), not a Wijeti lock window.
/// * There is no video-in-mask Portal renderer: the reveal is Depth's layer stack.
/// * The reveal animation exists only while **Depth** is active. With a still picture, video or
///   dynamic wallpaper, or with the Music Dock / companion HUD off, unlock is a plain cut — there
///   are no other layers to settle.
public struct LockToDesktopChoreography: Equatable, Sendable {
    /// One stage: when it starts, how long it takes, and the values it moves between.
    public struct Stage: Equatable, Sendable {
        /// Fraction of the whole reveal at which this stage begins.
        public var begin: Double
        /// Fraction of the whole reveal the stage occupies.
        public var duration: Double
        public var from: Double
        public var to: Double

        public init(begin: Double, duration: Double, from: Double = 0, to: Double = 1) {
            self.begin = begin
            self.duration = max(0.0001, duration)
            self.from = from
            self.to = to
        }

        /// The stage's eased value after `elapsed` seconds of a `total`-second reveal. Clamped, so a
        /// stage that has not begun yet reports `from` and a finished one reports `to`.
        public func value(at elapsed: Double, total: Double) -> Double {
            guard total > 0 else { return to }
            let local = (elapsed / total - begin) / duration
            let clamped = min(max(local, 0), 1)
            // Smoothstep: no velocity at either end, which is what keeps the arrivals from
            // snapping into place when they land.
            let eased = clamped * clamped * (3 - 2 * clamped)
            return from + (to - from) * eased
        }

        /// 0…1 through this stage, for view code that wants to interpolate something itself.
        public func progress(at elapsed: Double, total: Double) -> Double {
            guard total > 0 else { return 1 }
            let local = (elapsed / total - begin) / duration
            return min(max(local, 0), 1)
        }
    }

    public var totalDuration: Double
    /// Backdrop blur in points, 28 → 0: the scene resolves out of the lock screen's softness.
    public var blur: Stage
    /// Clock arrival, 0 → 1: the depth clock glides and rises into its resting place.
    public var clock: Stage
    /// Music Dock slide, 1 → 0: one card height below the resting frame to on it.
    public var musicDock: Stage
    /// Companion HUD fade, 0 → 1.
    public var companions: Stage

    public init(
        totalDuration: Double = 1.1,
        blur: Stage,
        clock: Stage,
        musicDock: Stage,
        companions: Stage
    ) {
        self.totalDuration = max(0.001, totalDuration)
        self.blur = blur
        self.clock = clock
        self.musicDock = musicDock
        self.companions = companions
    }

    /// The reveal the app uses: the picture resolves first, the clock settles with it, and the
    /// dock and HUD arrive just after, so nothing competes for attention in the first frames.
    public static let standard = LockToDesktopChoreography(
        totalDuration: 1.1,
        blur: Stage(begin: 0, duration: 0.5, from: 28, to: 0),
        clock: Stage(begin: 0.08, duration: 0.72, from: 0, to: 1),
        musicDock: Stage(begin: 0.26, duration: 0.62, from: 1, to: 0),
        companions: Stage(begin: 0.34, duration: 0.56, from: 0, to: 1)
    )

    public func isFinished(at elapsed: Double) -> Bool { elapsed >= totalDuration }

    /// Every stage, in the order they begin — used by the preview to drive the same loop.
    public var stages: [Stage] { [blur, clock, musicDock, companions] }
}
