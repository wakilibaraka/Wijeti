import AppKit
import Foundation
import WijetiCore

/// Redraws the menu-bar item when something it shows has changed.
///
/// The old path redrew on the 1 Hz widget poll. That was a redraw of a surface that changes at
/// human speed, so this listens to the notifications the app already posts and keeps a slow
/// safety timer for a missed event. Track changes come from `HostApp` when the media probe
/// produces a new reading.
@MainActor
final class MenuBarRefreshCoordinator {
    static let safetyInterval: TimeInterval = 30

    /// Every notification that changes what the status item shows. Exposed so the test can post
    /// each one and prove the wiring, instead of testing a timer alone.
    static let notificationNames: [Notification.Name] = [
        MenuBarPreferences.didChangeNotification,
        DepthWallpaperController.didChangeNotification,
        VideoWallpaperController.didChangeNotification,
        VinylTurntableController.didChangeNotification,
        DynamicWallpaperController.didChangeNotification,
        MenuBarWeatherProvider.didChangeNotification,
        HostApp.nowPlayingDidChangeNotification,
    ]

    private let center: NotificationCenter
    private let workspaceCenter: NotificationCenter
    private let safetyInterval: TimeInterval
    private let onRefresh: () -> Void
    private var notificationObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var safetyTimer: Timer?

    init(
        center: NotificationCenter = .default,
        workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        safetyInterval: TimeInterval = 30,
        onRefresh: @escaping () -> Void
    ) {
        self.center = center
        self.workspaceCenter = workspaceCenter
        self.safetyInterval = safetyInterval
        self.onRefresh = onRefresh
    }

    func start() {
        guard notificationObservers.isEmpty else { return }
        for name in Self.notificationNames {
            notificationObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }
        // Becoming frontmost changes the "covered by …" reason, even when no guard value moved.
        workspaceObservers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        })
        scheduleSafetyTimer()
    }

    func stop() {
        notificationObservers.forEach { center.removeObserver($0) }
        workspaceObservers.forEach { workspaceCenter.removeObserver($0) }
        notificationObservers.removeAll()
        workspaceObservers.removeAll()
        safetyTimer?.invalidate()
        safetyTimer = nil
    }

    private func scheduleSafetyTimer() {
        safetyTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: safetyInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer.tolerance = max(0.01, safetyInterval / 6)
        safetyTimer = timer
    }

    private func refresh() {
        onRefresh()
    }
}
