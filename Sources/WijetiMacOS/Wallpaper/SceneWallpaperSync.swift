import AppKit
import Foundation
import WijetiCore

/// Paints the active Depth scene's base frame as the Mac's desktop picture.
///
/// This is what makes the lock screen and the desktop one picture. Wijeti cannot own `loginwindow`,
/// so the native lock screen always shows the *desktop picture*; if that picture is the scene's own
/// base frame, the lock screen looks themed before the cards appear, and unlocking reveals a desktop
/// surface painting the same frame — no flash, no crossfade between two images.
///
/// Three rules, the same ones the still-picture engine follows:
/// * The first capture of each display wins, so a second paint can never record Wijeti's own frame
///   as the user's original.
/// * Turning the scene off (or the match switch off) restores the user's pictures immediately.
/// * While the still-picture engine owns the desktop, this stays out of the way rather than
///   fighting it for the same `NSWorkspace` slot.
@MainActor
final class SceneWallpaperSync {
    private let depth: DepthWallpaperController
    private let wallpaper: WallpaperEngine
    private let store: WallpaperCaptureStore
    private var capture: WallpaperCapture
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    /// Display UUID → the file this object last painted there.
    private var painted: [String: String] = [:]

    /// Whether the user's lock settings ask for the match. Evaluated on every sync so the switch in
    /// the studio takes effect at once.
    var shouldMatch: (() -> Bool)?

    init(depth: DepthWallpaperController, wallpaper: WallpaperEngine, settingsDirectory: URL) {
        self.depth = depth
        self.wallpaper = wallpaper
        store = WallpaperCaptureStore(
            url: settingsDirectory.appendingPathComponent("SceneWallpaperOriginals.json")
        )
        capture = store.load()
    }

    /// True while Wijeti's own frame is on the desktop because of this object.
    var isActive: Bool { !painted.isEmpty }

    /// The picture this display is currently showing on Wijeti's behalf, if any.
    func activeURL(forDisplayUUID uuid: String) -> URL? {
        painted[uuid].map { URL(fileURLWithPath: $0) }
    }

    func start() {
        guard observers.isEmpty, workspaceObservers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: DepthWallpaperController.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.sync(reason: "scene") }
        })
        observers.append(center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.sync(reason: "displays") }
        })
        workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.sync(reason: "wake") }
        })
        sync(reason: "start")
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { workspace.removeObserver($0) }
        workspaceObservers.removeAll()
        restore(reason: "stop")
    }

    /// Brings the desktop picture in line with the active scene.
    func sync(reason: String) {
        guard shouldMatch?() ?? false else {
            restore(reason: "unmatched")
            return
        }
        guard depth.isEnabled else {
            restore(reason: "scene off")
            return
        }
        // The still-picture engine paints from its own pack and restores its own originals; two
        // writers on one slot would take turns overwriting each other.
        guard wallpaper.isOff else {
            NSLog("scene wallpaper: still-picture engine owns the desktop, leaving it alone")
            return
        }

        let currentScenes = depth.sceneBaseURLs()
        for uuid in Array(painted.keys) where currentScenes[uuid] == nil {
            if let screen = Self.screen(forDisplayUUID: uuid) {
                restorePicture(forDisplayUUID: uuid, on: screen, reason: "scene removed")
            }
            painted.removeValue(forKey: uuid)
        }
        var changed = 0
        for (uuid, url) in currentScenes {
            guard painted[uuid] != url.path else { continue }
            guard let screen = Self.screen(forDisplayUUID: uuid) else { continue }
            // Capture before painting: after the paint this display reports our own file, and
            // recording that would make the restore a no-op.
            if let current = NSWorkspace.shared.desktopImageURL(for: screen) {
                capture.capture(displayUUID: uuid, url: current.absoluteString)
            }
            setDesktopPicture(url, on: screen)
            painted[uuid] = url.path
            changed += 1
        }
        // A display that went away must not leave an entry that blocks a later repaint.
        let live = Set(NSScreen.screens.compactMap(WallpaperEngine.displayUUID(for:)))
        painted = painted.filter { live.contains($0.key) }
        if changed > 0 {
            try? store.save(capture)
            NSLog("scene wallpaper: %@ painted %d display(s)", reason, changed)
        }
    }

    /// Puts the user's own pictures back. Safe when nothing was painted.
    func restore(reason: String) {
        guard !painted.isEmpty else { return }
        var restored = 0
        for uuid in painted.keys {
            guard let screen = Self.screen(forDisplayUUID: uuid) else { continue }
            if restorePicture(forDisplayUUID: uuid, on: screen, reason: reason) { restored += 1 }
        }
        painted.removeAll()
        if restored > 0 {
            NSLog("scene wallpaper: %@ restored %d picture(s)", reason, restored)
        }
    }

    // MARK: - Helpers

    @discardableResult
    private func restorePicture(forDisplayUUID uuid: String, on screen: NSScreen, reason: String) -> Bool {
        let resolved = store.resolvedURL(forDisplayUUID: uuid, in: capture)
        let fallback = resolved == nil ? WallpaperCaptureStore.existingSystemFallbackURL() : nil
        guard let url = resolved ?? fallback else {
            NSLog("scene wallpaper: %@ found no readable original on %@", reason, screen.localizedName)
            return false
        }
        if fallback != nil {
            NSLog("scene wallpaper: original for %@ is missing; using the system fallback", screen.localizedName)
        }
        return setDesktopPicture(url, on: screen)
    }

    @discardableResult
    private func setDesktopPicture(_ url: URL, on screen: NSScreen) -> Bool {
        do {
            if try DesktopPictureSetter.applyIfNeeded(url, to: screen) {
                SystemWallpaperCacheMaintenance.schedulePruneIfDue()
            }
            return true
        } catch {
            NSLog("scene wallpaper: could not set %@ on %@: %@",
                  url.lastPathComponent, screen.localizedName, String(describing: error))
            return false
        }
    }

    private static func screen(forDisplayUUID uuid: String) -> NSScreen? {
        NSScreen.screens.first { WallpaperEngine.displayUUID(for: $0) == uuid }
    }
}
