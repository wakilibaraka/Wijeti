import AppKit
import CoreGraphics
import CoreImage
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
        guard isActive else { return }
        isActive = false
        activeFrameIndex = nil
        if restore {
            restoreOriginals()
            // The next Apply must capture whatever the desktop looks like then, not this session's
            // originals (the user may have changed picture in between).
            capture = WallpaperCapture()
            try? captureStore.save(capture)
            activePack = nil
            UserDefaults.standard.removeObject(forKey: Self.activePackKey)
            releaseWallpaperClaim()
        }
        lastPaintMessage = restore ? "Desktop pictures restored." : ""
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

    private nonisolated static let blendCIContext = CIContext(options: [.workingColorSpace: NSNull()])

    /// A short in-app dissolve: macOS has no cross-fade API for a changing desktop picture, so
    /// Wijeti writes the intermediate blends itself and swaps them in.
    private func paint(frame: DynamicFrame, fadingFrom previous: DynamicFrame?) {
        guard forceDesktopPictures() else { return }
        guard let previous, previous.url != frame.url else {
            setDesktopPicture(frame.url)
            return
        }

        let generation = fadeGeneration + 1
        fadeGeneration = generation
        let fromURL = previous.url
        let toURL = frame.url
        let cache = cacheDirectory
        let steps = 5
        for step in 1...steps {
            let progress = Double(step) / Double(steps)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16 * Double(step)) { [weak self] in
                guard let self, self.fadeGeneration == generation, self.isActive else { return }
                if progress >= 1 {
                    self.setDesktopPicture(toURL)
                    self.cleanFadeFiles()
                    return
                }
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    let blended = Self.blend(from: fromURL, to: toURL, progress: progress, cache: cache)
                    Task { @MainActor [weak self] in
                        guard let self, self.fadeGeneration == generation, self.isActive else { return }
                        if let blended, self.setDesktopPicture(blended) {
                            return
                        }
                        self.setDesktopPicture(toURL)
                    }
                }
            }
        }
    }

    private nonisolated static func blend(from fromURL: URL, to toURL: URL, progress: Double, cache: URL) -> URL? {
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        guard let from = CIImage(contentsOf: fromURL),
              let to = CIImage(contentsOf: toURL),
              let filter = CIFilter(name: "CIDissolveTransition") else { return nil }
        filter.setValue(from, forKey: kCIInputImageKey)
        filter.setValue(to, forKey: kCIInputTargetImageKey)
        filter.setValue(progress, forKey: kCIInputTimeKey)
        guard let output = filter.outputImage else { return nil }
        guard let image = blendCIContext.createCGImage(output, from: output.extent) else { return nil }
        let url = cache.appendingPathComponent("fade-\(UUID().uuidString).jpg")
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, "public.jpeg" as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: 0.9
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return url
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
                try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
                painted = true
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

    private func restoreOriginals() {
        for screen in NSScreen.screens {
            guard let uuid = Self.displayUUID(for: screen),
                  let url = capture.urls(forDisplayUUID: uuid) else { continue }
            try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
        }
        cleanFadeFiles()
        lastPaintedPath = nil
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
    }
}
