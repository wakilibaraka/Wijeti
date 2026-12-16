import AppKit
import CoreGraphics
import Foundation
import WijetiCore

/// Runs a dynamic pack on the desktop inside Wijeti, instead of asking the user to install the
/// exported HEIC in System Settings.
///
/// The scheduler in `WijetiCore` picks the frame; this controller owns the desktop side: it
/// captures the user's original pictures once, cross-fades to each new frame, follows a 60-second
/// solar/time clock and the system appearance, and puts the originals back when it stops.
@MainActor
public final class DynamicWallpaperController {
    public private(set) var activePack: DynamicWallpaperPack?
    public private(set) var activeFrameIndex: Int?
    public private(set) var isActive = false
    public private(set) var lastPaintMessage = ""

    /// Called whenever active state, frame or message changes, for the studio and tray.
    public var onStateChange: (() -> Void)?
    nonisolated static let didChangeNotification =
        Notification.Name("com.wijeti.dynamicWallpaperDidChange")
    public var onWillActivate: (() -> Void)?

    private let store: DynamicPackStore
    private let captureStore: WallpaperCaptureStore
    private let bridge: BridgeHost
    private let cacheDirectory: URL
    private var capture: WallpaperCapture
    private var timer: Timer?
    private var appearanceObserver: NSObjectProtocol?
    private var videoObserver: NSObjectProtocol?
    private var lastPaintedPath: String?
    private var fadeGeneration = 0
    private var fadeWindows: [NSWindow] = []

    private static let activePackKey = "DynamicWallpaper.activePackID"

    public init(bridge: BridgeHost, settingsDirectory: URL) {
        store = DynamicPackStore.standard(settingsDirectory: settingsDirectory)
        captureStore = WallpaperCaptureStore(
            url: settingsDirectory.appendingPathComponent("DynamicCapture.json")
        )
        cacheDirectory = settingsDirectory.appendingPathComponent("DynamicCache", isDirectory: true)
        self.bridge = bridge
        capture = captureStore.load()
    }

    // MARK: - Lifecycle

    public func start() {
        cleanFadeFiles()
        installObservers()
        guard let raw = UserDefaults.standard.string(forKey: Self.activePackKey),
              let id = UUID(uuidString: raw),
              let pack = store.load(id: id)
        else { return }
        begin(pack, captureOriginals: capture.isEmpty)
    }

    /// Stops painting and restores the user's pictures. Safe to call twice and on quit.
    public func stop() {
        deactivate(restore: true)
        removeObservers()
    }

    /// Saves the pack, captures the current desktop, and starts scheduling immediately.
    @discardableResult
    public func apply(_ pack: DynamicWallpaperPack) throws -> DynamicWallpaperPack {
        onWillActivate?()
        let stored = try store.save(pack)
        UserDefaults.standard.set(stored.id.uuidString, forKey: Self.activePackKey)
        // A saved capture may already hold the user's real desktop; re-capturing while a dynamic
        // frame is on screen would restore Wijeti's own frame later.
        begin(stored, captureOriginals: capture.isEmpty)
        return stored
    }

    public func deactivate(restore: Bool) {
        timer?.invalidate()
        timer = nil
        fadeGeneration += 1
        dismissFadeWindows()
        guard isActive else { return }
        isActive = false
        activeFrameIndex = nil
        let restoreMessage: String?
        if restore {
            restoreMessage = restoreOriginals()
            // The next Apply must capture whatever the desktop looks like then, not this session's
            // originals (the user may have changed picture in between).
            capture = WallpaperCapture()
            try? captureStore.save(capture)
            activePack = nil
            UserDefaults.standard.removeObject(forKey: Self.activePackKey)
            releaseWallpaperClaim()
        } else {
            restoreMessage = nil
        }
        lastPaintMessage = restore ? (restoreMessage ?? "Desktop pictures restored.") : ""
        notify()
    }

    public func refreshNow() {
        tick(force: true)
    }

    /// Publishes the dynamic pack as the current wallpaper in one write, so KatiKati sees both
    /// the surface claim and a real owner/painted file instead of the engine's `off` state.
    private func publishDynamicClaim(frame: DynamicFrame) {
        var state = BridgeFile(url: bridge.paths.wijetiState).read(WijetiBridgeState.self)
            ?? WijetiBridgeState(peer: BridgeHost.ownPeer)
        state.peer = BridgeHost.ownPeer
        state.claimedSurfaces = BridgeClaimMerge.adding([.wallpaper], to: state.claimedSurfaces)
        state.wallpaper = WallpaperPublication(
            mode: "dynamic",
            owner: "wijeti",
            paintedAt: Date().timeIntervalSince1970,
            paintedFile: frame.url.path
        )
        bridge.publish(state)
    }

    /// Removes only the wallpaper claim, leaving the takeover prompt's widget claim (and the rest
    /// of the published state) untouched.
    private func releaseWallpaperClaim() {
        var state = BridgeFile(url: bridge.paths.wijetiState).read(WijetiBridgeState.self)
            ?? WijetiBridgeState(peer: BridgeHost.ownPeer)
        state.claimedSurfaces = BridgeClaimMerge.removing([.wallpaper], from: state.claimedSurfaces)
        state.wallpaper = WallpaperPublication()
        bridge.publish(state)
    }

    // MARK: - Applying frames

    private func begin(_ pack: DynamicWallpaperPack, captureOriginals: Bool) {
        activePack = pack
        isActive = true
        if captureOriginals || capture.isEmpty {
            captureCurrentPictures()
        }
        installTimer()
        tick(force: true)
    }

    private func tick(force: Bool) {
        guard isActive, let pack = activePack, !pack.frames.isEmpty else { return }
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        guard let index = DynamicWallpaperScheduler.frameIndex(
            in: pack,
            at: Date(),
            latitude: pack.latitude,
            longitude: pack.longitude,
            isDark: isDark
        ), pack.frames.indices.contains(index) else {
            lastPaintMessage = "Waiting for this pack's \(pack.mode.title.lowercased()) data."
            notify()
            return
        }
        guard force || index != activeFrameIndex else { return }

        let frame = pack.frames[index]
        guard FileManager.default.fileExists(atPath: frame.url.path) else {
            lastPaintMessage = "Missing frame: \(frame.fileName)"
            notify()
            return
        }
        let previous = activeFrameIndex.flatMap { pack.frames.indices.contains($0) ? pack.frames[$0] : nil }
        activeFrameIndex = index
        lastPaintMessage = "Showing \(frame.fileName)"
        paint(frame: frame, fadingFrom: previous)
        publishDynamicClaim(frame: frame)
        notify()
    }

    private func installTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(force: false) }
        }
        timer?.tolerance = 5
    }

    /// Cross-fades using an ephemeral desktop-level overlay window so macOS only receives a single
    /// `setDesktopImageURL` call with the stable target frame URL (never temporary fade files).
    private func paint(frame: DynamicFrame, fadingFrom previous: DynamicFrame?) {
        guard forceDesktopPictures() else { return }
        guard let previous, previous.url != frame.url else {
            fadeGeneration += 1
            dismissFadeWindows()
            if setDesktopPicture(frame.url) {
                SystemWallpaperCacheMaintenance.schedulePruneIfDue()
            }
            return
        }

        let generation = fadeGeneration + 1
        fadeGeneration = generation
        let fromURL = previous.url
        let toURL = frame.url

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let previousImage = NSImage(contentsOf: fromURL)
            Task { @MainActor [weak self] in
                guard let self, self.fadeGeneration == generation, self.isActive else { return }
                self.dismissFadeWindows()

                if let previousImage {
                    self.presentFadeWindows(showing: previousImage)
                }

                if self.setDesktopPicture(toURL) {
                    SystemWallpaperCacheMaintenance.schedulePruneIfDue()
                }

                guard !self.fadeWindows.isEmpty else { return }
                let activeWindows = self.fadeWindows
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.65
                    context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    for window in activeWindows {
                        window.animator().alphaValue = 0
                    }
                }, completionHandler: { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self, self.fadeGeneration == generation else { return }
                        self.dismissFadeWindows()
                    }
                })
            }
        }
    }

    private func presentFadeWindows(showing image: NSImage) {
        let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        var created: [NSWindow] = []
        for screen in NSScreen.screens {
            let window = NSWindow(
                contentRect: screen.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.level = level
            window.isOpaque = false
            window.backgroundColor = .clear
            window.ignoresMouseEvents = true
            window.hasShadow = false
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            let imageView = NSImageView(frame: NSRect(origin: .zero, size: screen.frame.size))
            imageView.autoresizingMask = [.width, .height]
            imageView.imageScaling = .scaleProportionallyUpOrDown
            imageView.image = image
            window.contentView = imageView
            window.orderFrontRegardless()
            created.append(window)
        }
        fadeWindows = created
    }

    private func dismissFadeWindows() {
        let existing = fadeWindows
        fadeWindows.removeAll()
        for window in existing {
            window.orderOut(nil)
            window.close()
        }
    }

    /// Returns true when at least one display accepted the picture, so the caller can skip the
    /// fade when the desktop is not writable (for example a managed Mac).
    @discardableResult
    private func forceDesktopPictures() -> Bool {
        NSScreen.screens.isEmpty == false
    }

    @discardableResult
    private func setDesktopPicture(_ url: URL) -> Bool {
        var painted = false
        for screen in NSScreen.screens {
            do {
                if try DesktopPictureSetter.applyIfNeeded(url, to: screen) {
                    painted = true
                }
            } catch {
                NSLog("dynamic wallpaper: could not set %@ on %@: %@",
                      url.lastPathComponent, screen.localizedName, error.localizedDescription)
            }
        }
        if painted { lastPaintedPath = url.path }
        return painted
    }

    private func cleanFadeFiles() {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: cacheDirectory.path) else { return }
        for name in names where name.hasPrefix("fade-") {
            try? FileManager.default.removeItem(at: cacheDirectory.appendingPathComponent(name))
        }
    }

    // MARK: - Capture and restore

    private func captureCurrentPictures() {
        for screen in NSScreen.screens {
            guard let uuid = Self.displayUUID(for: screen),
                  let current = NSWorkspace.shared.desktopImageURL(for: screen) else { continue }
            capture.capture(displayUUID: uuid, url: current.absoluteString)
        }
        try? captureStore.save(capture)
    }

    /// Restores each display and returns a clear message when anything could not be returned to
    /// its original. Missing captured files go through the verified backup, then the system picture.
    private func restoreOriginals() -> String? {
        var messages: [String] = []
        for screen in NSScreen.screens {
            guard let uuid = Self.displayUUID(for: screen) else { continue }
            let resolved = captureStore.resolvedURL(forDisplayUUID: uuid, in: capture)
            let fallback = resolved == nil ? WallpaperCaptureStore.existingSystemFallbackURL() : nil
            guard let url = resolved ?? fallback else {
                messages.append("Original picture for \(screen.localizedName) is missing and no fallback is available.")
                continue
            }
            if fallback != nil {
                messages.append("Original picture for \(screen.localizedName) is missing; restored the system fallback.")
            }
            do {
                _ = try DesktopPictureSetter.applyIfNeeded(url, to: screen)
            } catch {
                messages.append("Could not restore the original picture on \(screen.localizedName).")
            }
        }
        cleanFadeFiles()
        lastPaintedPath = nil
        if !messages.isEmpty { NSLog("dynamic wallpaper: %@", messages.joined(separator: " ")) }
        return messages.isEmpty ? nil : messages.joined(separator: " ")
    }

    static func displayUUID(for screen: NSScreen) -> String? {
        screen.wijetiDisplayUUID
    }

    // MARK: - Observers

    private func installObservers() {
        guard appearanceObserver == nil else { return }
        appearanceObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(force: true) }
        }
        videoObserver = NotificationCenter.default.addObserver(
            forName: VideoWallpaperController.didChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isActive,
                      let controller = self.videoController, controller.settings.isEnabled else { return }
                NSLog("dynamic wallpaper: live video started; standing down")
                self.deactivate(restore: true)
            }
        }
    }

    private func removeObservers() {
        if let appearanceObserver {
            DistributedNotificationCenter.default().removeObserver(appearanceObserver)
        }
        if let videoObserver { NotificationCenter.default.removeObserver(videoObserver) }
        appearanceObserver = nil
        videoObserver = nil
    }

    /// Set by the host so enabling the video wallpaper can stop this engine instead of both
    /// painting over each other.
    weak var videoController: VideoWallpaperController?

    private func notify() {
        onStateChange?()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}
