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
/// * While the still-picture engine owns the desktop, this restores any frame it painted and then
///   stays out of the way rather than fighting it for the same `NSWorkspace` slot.
///
/// The decisions live in `SceneWallpaperBookkeeping`; this class only does the AppKit work.
@MainActor
final class SceneWallpaperSync {
    private let depth: DepthWallpaperController
    private let wallpaper: WallpaperEngine
    private let store: WallpaperCaptureStore
    private var capture: WallpaperCapture
    private var bookkeeping = SceneWallpaperBookkeeping()
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []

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
    var isActive: Bool { bookkeeping.isActive }

    /// The picture this display is currently showing on Wijeti's behalf, if any.
    func activeURL(forDisplayUUID uuid: String) -> URL? {
        bookkeeping.activeURL(forDisplayUUID: uuid)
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
        let match = shouldMatch?() ?? false
        let depthOn = depth.isEnabled
        // The still-picture engine paints from its own pack and restores its own originals; two
        // writers on one slot would take turns overwriting each other. Anything this object painted
        // is restored first so no display is left showing the scene's frame behind its back.
        let stillEngineOwnsDesktop = !wallpaper.isOff
        if stillEngineOwnsDesktop {
            NSLog("scene wallpaper: still-picture engine owns the desktop; restoring any own frame first")
        }

        let enabled = match && depthOn && !stillEngineOwnsDesktop
        let sceneURLs = enabled ? depth.sceneBaseURLs() : [:]
        let live = Set(NSScreen.screens.compactMap(WallpaperEngine.displayUUID(for:)))
        let plan = bookkeeping.plan(sceneURLs: sceneURLs, liveDisplays: live, enabled: enabled)

        var restored = 0
        for uuid in plan.restore.sorted() {
            guard let screen = Self.screen(forDisplayUUID: uuid) else { continue }
            if restorePicture(forDisplayUUID: uuid, on: screen, reason: reason) { restored += 1 }
        }
        if restored > 0 {
            NSLog("scene wallpaper: %@ restored %d picture(s)", reason, restored)
        }

        var changed = 0
        for (uuid, url) in plan.paint.sorted(by: { $0.key < $1.key }) {
            guard let screen = Self.screen(forDisplayUUID: uuid) else { continue }
            // Capture before painting: after the paint this display reports our own file, and
            // recording that would make the restore a no-op. Only the first paint asks for it.
            if plan.capture.contains(uuid),
               let current = NSWorkspace.shared.desktopImageURL(for: screen) {
                capture.capture(displayUUID: uuid, url: current.absoluteString)
            }
            setDesktopPicture(url, on: screen)
            changed += 1
        }
        if changed > 0 {
            try? store.save(capture)
            NSLog("scene wallpaper: %@ painted %d display(s)", reason, changed)
        }
    }

    /// Puts the user's own pictures back. Safe when nothing was painted.
    func restore(reason: String) {
        let live = Set(NSScreen.screens.compactMap(WallpaperEngine.displayUUID(for:)))
        let plan = bookkeeping.plan(sceneURLs: [:], liveDisplays: live, enabled: false)
        var restored = 0
        for uuid in plan.restore.sorted() {
            guard let screen = Self.screen(forDisplayUUID: uuid) else { continue }
            if restorePicture(forDisplayUUID: uuid, on: screen, reason: reason) { restored += 1 }
        }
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
