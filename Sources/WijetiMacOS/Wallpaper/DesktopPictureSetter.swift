import AppKit
import Foundation
import WijetiCore

/// Applies desktop wallpapers only when the target screen does not already show that URL,
/// avoiding redundant `WallpaperImageExtension` `.bmp` cache churn.
enum DesktopPictureSetter {
    @discardableResult
    static func applyIfNeeded(
        _ url: URL,
        to screen: NSScreen,
        options: [NSWorkspace.DesktopImageOptionKey: Any] = [:]
    ) throws -> Bool {
        if let current = NSWorkspace.shared.desktopImageURL(for: screen),
           current.standardizedFileURL == url.standardizedFileURL {
            return false
        }
        try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
        return true
    }
}

/// Throttled background maintenance for macOS's `extension-com.apple.wallpaper.extension.image` cache.
enum SystemWallpaperCacheMaintenance {
    private static let lock = NSLock()
    private static var lastPruneDate: Date?
    private static let minimumInterval: TimeInterval = 6 * 3600

    static func schedulePruneIfDue(now: Date = Date()) {
        let shouldRun = lock.withLock {
            if let lastPruneDate, now.timeIntervalSince(lastPruneDate) < minimumInterval {
                return false
            }
            lastPruneDate = now
            return true
        }
        guard shouldRun else { return }

        DispatchQueue.global(qos: .utility).async {
            let result = SystemWallpaperCache.shared.pruneIfNeeded(now: now)
            if result.removedCount > 0 {
                NSLog(
                    "system wallpaper cache: pruned %d stale bitmap(s), freed %lld MB (%lld MB remaining)",
                    result.removedCount,
                    result.freedBytes / 1_048_576,
                    result.remainingBytes / 1_048_576
                )
            }
        }
    }
}
