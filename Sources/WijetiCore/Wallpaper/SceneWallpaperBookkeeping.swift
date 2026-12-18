import Foundation

/// Pure bookkeeping for painting an active Depth scene's base frame as the macOS desktop picture.
///
/// `SceneWallpaperSync` owns the AppKit side (screens, `NSWorkspace`, the capture store); this
/// type owns the decisions, so they can be tested without a screen. The rules it enforces:
///
/// * The first paint of a display asks for its current picture to be captured, the later paints
///   of the same display do not — capture is first-wins, so Wijeti never records its own frame as
///   the user's original.
/// * When the sync is switched off (match off, scene off, or the still-picture engine taking the
///   desktop over), every painted display that is still live is scheduled for restore.
/// * When a display disappears, its entry is dropped at once, so a stale entry can never block a
///   later paint or a restore on a display with the same UUID.
/// * A live display with no scene assigned is restored and forgotten.
public struct SceneWallpaperBookkeeping: Equatable, Sendable {
    /// Display UUID → the file path last painted there.
    public private(set) var painted: [String: String]

    public init(painted: [String: String] = [:]) {
        self.painted = painted
    }

    /// True while Wijeti's own frame is on some display because of this object.
    public var isActive: Bool { !painted.isEmpty }

    /// The displays that currently show a frame Wijeti painted.
    public var paintedDisplayUUIDs: Set<String> { Set(painted.keys) }

    /// The picture this display is currently showing on Wijeti's behalf, if any.
    public func activeURL(forDisplayUUID uuid: String) -> URL? {
        painted[uuid].map { URL(fileURLWithPath: $0) }
    }

    /// What the caller must do after `plan(...)` has updated the bookkeeping.
    public struct SyncPlan: Equatable, Sendable {
        /// Displays that need the scene painted, with the frame to paint.
        public var paint: [String: URL]
        /// Displays whose *current* picture must be read and captured before it is painted.
        public var capture: Set<String>
        /// Displays that must be returned to the user's original picture.
        public var restore: Set<String>

        public init(paint: [String: URL] = [:], capture: Set<String> = [], restore: Set<String> = []) {
            self.paint = paint
            self.capture = capture
            self.restore = restore
        }
    }

    /// Decides what a sync pass has to do and updates the bookkeeping to match.
    ///
    /// - Parameters:
    ///   - sceneURLs: Display UUID → the active scene's base frame, for displays that should
    ///     show it right now. Empty when the sync is off or no scene is active.
    ///   - liveDisplays: Display UUIDs of the screens that exist right now.
    ///   - enabled: Whether the scene-to-desktop-picture sync is on at all. `false` covers the
    ///     match switch off, Depth off, and the still-picture engine owning the desktop.
    public mutating func plan(
        sceneURLs: [String: URL],
        liveDisplays: Set<String>,
        enabled: Bool
    ) -> SyncPlan {
        var plan = SyncPlan()

        // Displays that went away cannot be restored on a screen that no longer exists, but their
        // entries must not linger and block a later paint.
        for uuid in painted.keys where !liveDisplays.contains(uuid) {
            painted.removeValue(forKey: uuid)
        }

        guard enabled else {
            // Everything still painted is live now: put the user's pictures back.
            plan.restore = Set(painted.keys)
            painted.removeAll()
            return plan
        }

        // A live display whose scene was removed goes back to the user's picture.
        for uuid in painted.keys where sceneURLs[uuid] == nil {
            plan.restore.insert(uuid)
            painted.removeValue(forKey: uuid)
        }

        for (uuid, url) in sceneURLs where liveDisplays.contains(uuid) {
            if painted[uuid] == url.path { continue }
            // The first paint on this display needs its current picture captured first. A repaint
            // (scene changed) keeps the original already captured.
            if painted[uuid] == nil { plan.capture.insert(uuid) }
            plan.paint[uuid] = url
            painted[uuid] = url.path
        }

        return plan
    }
}
