import AppKit
import Foundation
import WijetiCore

/// Drives the staged arrival of Wijeti's desktop layers when the screen unlocks.
///
/// macOS plays its own unlock animation over the shield and gives third-party apps no hook into it.
/// What this does instead is start the settle the moment the session reports unlocked: the depth
/// clock rises, the Music Dock comes up from below its resting frame, and the foreground mask fades
/// in, all from one clock. The result is that the first second after unlock belongs to the scene
/// rather than to a jump cut.
///
/// It is deliberately small: no windows are created, and if the depth scene is off it does nothing
/// at all. The same choreography object drives the in-app preview, so what is previewed is what
/// runs.
@MainActor
final class LockToDesktopTransitionController {
    static let didFinishNotification = Notification.Name("com.wijeti.lockToDesktopDidFinish")

    private let depth: DepthWallpaperController
    private var observer: NSObjectProtocol?
    private var timer: Timer?
    private var startedAt: Date?

    private(set) var isRunning = false
    var choreography = LockToDesktopChoreography.standard

    init(depth: DepthWallpaperController) {
        self.depth = depth
    }

    /// Listens for the console session unlocking. Called once at launch.
    func start() {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.play() }
        }
    }

    func stop() {
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
        observer = nil
        timer?.invalidate()
        timer = nil
        startedAt = nil
        isRunning = false
    }

    /// Plays the reveal now. Used by unlock, and by the studio's "Preview on screen" affordance.
    func play() {
        guard depth.isEnabled else { return }
        timer?.invalidate()
        startedAt = Date()
        isRunning = true
        depth.setArrival(elapsed: 0, choreography: choreography)

        // A 60 Hz timer in the common run-loop mode: the reveal has to keep moving while the user
        // is already interacting with the desktop it is settling.
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer.tolerance = 0.008
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        NSLog("lock to desktop: reveal started (%.2fs)", choreography.totalDuration)
    }

    private func tick() {
        guard let startedAt else { return }
        let elapsed = Date().timeIntervalSince(startedAt)
        depth.setArrival(elapsed: elapsed, choreography: choreography)
        if choreography.isFinished(at: elapsed) { finish() }
    }

    private func finish() {
        timer?.invalidate()
        timer = nil
        startedAt = nil
        guard isRunning else { return }
        isRunning = false
        // Landed, not cancelled: every value is set to its resting end state.
        depth.setArrival(elapsed: choreography.totalDuration, choreography: choreography)
        NotificationCenter.default.post(name: Self.didFinishNotification, object: self)
    }
}
