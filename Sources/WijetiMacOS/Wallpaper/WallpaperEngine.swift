import AppKit
import CoreImage
import Foundation
import WijetiCore

/// Paints the desktop picture from a pack, following the sun (and the sky, when KatiKati is
/// running), and gives the user's own pictures back when it stops.
///
/// Three rules make this safe to ship:
/// * `mode == .off` is the default and touches nothing, so an existing install looks identical
///   until someone asks for a wallpaper.
/// * The first capture of each display wins. Painting never overwrites a recorded original, which
///   is how a second paint cannot eat the user's picture.
/// * A hand-off from KatiKati is *adopted* verbatim, never re-captured: KatiKati restores first,
///   so a capture at that moment would save its rendered frame as the user's original.
public final class WallpaperEngine {
    public static let didChangeNotification = Notification.Name("com.wijeti.wallpaperEngineDidChange")
    public private(set) var settings: WallpaperSettings
    /// User-facing restore failure message; cleared by a successful restore or a new paint.
    public private(set) var lastRestoreMessage: String?
    private let settingsStore: WallpaperSettingsStore
    private let captureStore: WallpaperCaptureStore
    private let bridge: BridgeHost
    private var capture: WallpaperCapture
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var publishGeneration = 0
    private var isRunning = false
    private var lastPaintedFile: String?
    private var externalPainted = false
    private var lastAtmosphere: SkyAtmosphere?

    public var onPublish: (() -> Void)?

    public init(bridge: BridgeHost, settingsURL: URL, captureURL: URL) {
        self.bridge = bridge
        settingsStore = WallpaperSettingsStore(url: settingsURL)
        captureStore = WallpaperCaptureStore(url: captureURL)
        settings = settingsStore.load()
        capture = captureStore.load()
    }

    // MARK: - Lifecycle

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        installObservers()
        apply(reason: "start")
    }

    /// Stops painting and puts the user's pictures back. Safe to call twice, and called on quit.
    public func stop() {
        guard isRunning else { return }
        isRunning = false
        timer?.invalidate()
        timer = nil
        removeObservers()
        // Only restore what this session changed. With mode off (the default) or a pack that
        // never yielded a picture, nothing was painted; restoring here would replace the
        // user's current desktop picture with the system fallback on every quit.
        if lastPaintedFile != nil { restoreNow() }
        publishClaim(claimed: false)
    }

    // MARK: - Settings

    public func update(_ mutate: (inout WallpaperSettings) -> Void) {
        var next = settings
        mutate(&next)
        settings = next
        try? settingsStore.save(next)
        apply(reason: "settings")
        notifyChange()
    }

    public func setMode(_ mode: WallpaperMode) {
        update { $0.mode = mode }
    }

    public func setFolder(_ url: URL?) {
        update { $0.folderPath = url?.path }
    }

    public func setLocation(latitude: Double?, longitude: Double?) {
        update { $0.latitude = latitude; $0.longitude = longitude }
    }

    // MARK: - Read-only state for the UI

    public var isOff: Bool { !settings.mode.isActive }

    public var currentPhase: WallpaperPhase { currentPhase(at: Date()) }

    public var packPictures: [String] { pack().files.sorted() }

    /// The picture the current mode would paint right now, or `nil` when the pack has no match.
    public var resolvedPictureName: String? {
        let condition = settings.conditionOverride
            ?? WeatherCondition(published: bridge.sharedData.weather?.condition) ?? .cloudy
        return pack().fileName(for: settings.mode, phase: currentPhase, condition: condition)
    }

    /// Returns every display to its own picture. Uses the captured original when it still exists,
    /// else the verified backup copy, and finally the system picture. Never leaves a silent
    /// partial restore: failures are logged and exposed through `lastRestoreMessage`.
    public func restoreNow() {
        var messages: [String] = []
        for target in targets() {
            let display = target.screen.localizedName
            if let url = captureStore.resolvedURL(forDisplayUUID: target.uuid, in: capture) {
                if !setDesktopPicture(url, on: target.screen) {
                    messages.append("Could not restore the original picture on \(display).")
                }
            } else if let fallback = WallpaperCaptureStore.existingSystemFallbackURL() {
                if setDesktopPicture(fallback, on: target.screen) {
                    messages.append("Original picture for \(display) is missing; restored the system fallback.")
                } else {
                    messages.append("Original picture for \(display) is missing and the fallback could not be applied.")
                }
            } else {
                messages.append("Original picture for \(display) is missing and no fallback picture is available.")
            }
        }
        lastRestoreMessage = messages.isEmpty ? nil : messages.joined(separator: " ")
        if let lastRestoreMessage { NSLog("wallpaper: %@", lastRestoreMessage) }
        lastPaintedFile = nil
        notifyChange()
    }

    // MARK: - Painting

    public func apply(reason: String) {
        guard isRunning else { return }
        guard settings.mode.isActive else {
            if lastPaintedFile != nil { restoreNow() }
            publishClaim(claimed: false)
            return
        }
        let state = bridge.katiKatiState
        let now = Date()

        if let handoff = state?.wallpaperHandoff, capture.adopt(from: handoff).isEmpty == false {
            try? captureStore.save(capture)
            NSLog("wallpaper: adopted %d original picture(s) from the KatiKati hand-off",
                  capture.originalURLsByDisplayUUID.count)
        }

        let condition = settings.conditionOverride
            ?? WeatherCondition(published: bridge.sharedData.weather?.condition) ?? .cloudy
        let phase = settings.phaseOverride ?? currentPhase(at: now)
        let targets = targets()
        let procedural = proceduralPictures(condition: condition, phase: phase, now: now, targets: targets)
        var fileName = ""
        var primary: URL?
        if let procedural {
            primary = procedural.first
            fileName = primary?.lastPathComponent ?? "procedural"
        } else {
            guard let folder = settings.folderURL,
                  let name = pack().fileName(for: settings.mode, phase: phase, condition: condition) else {
                NSLog("wallpaper: pack has no picture for %@/%@", settings.mode.rawValue, phase.rawValue)
                return
            }
            let picture = folder.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: picture.path) else { return }
            primary = picture
            fileName = name
        }
        guard let primary else { return }
        externalPainted = false
        lastRestoreMessage = nil

        for (index, target) in targets.enumerated() {
            let picture = procedural.map { $0[index % $0.count] } ?? primary
            // The first capture wins; `capture` refuses to overwrite a recorded original.
            if let current = NSWorkspace.shared.desktopImageURL(for: target.screen) {
                capture.capture(displayUUID: target.uuid, url: current.absoluteString)
            }
            setDesktopPicture(picture, on: target.screen)
        }
        try? captureStore.save(capture)

        if fileName != lastPaintedFile {
            lastPaintedFile = fileName
            NSLog("wallpaper: %@ → %@ (%@)", reason, fileName, phase.rawValue)
        }
        publishClaim(claimed: true, paintedFile: primary.path)
        MainActor.assumeIsolated {
            if let atmosphere = lastAtmosphere {
                WallpaperOverlay.shared.update(atmosphere: atmosphere, active: settings.animate)
            } else {
                WallpaperOverlay.shared.hide()
            }
        }
        armTimer(from: now)
    }

    private func proceduralPictures(condition: WeatherCondition, phase: WallpaperPhase, now: Date,
                                    targets: [DisplayTarget]) -> [URL]? {
        guard settings.mood != nil || settings.terrain != nil else { return nil }
        let mood = WallpaperMood(rawValue: settings.mood ?? "auto") ?? .auto
        let solarPhase = SolarPhase(rawValue: phase.rawValue) ?? .day
        let resolved = mood.resolve(weather: WallpaperSky(condition), phase: solarPhase)
        let terrain = WallpaperTerrain(rawValue: settings.terrain ?? "auto") ?? .auto
        let scenes = TerrainMimicCatalog.scenes(for: terrain,
                                               latitude: settings.latitude,
                                               cityName: bridge.sharedData.weather?.place ?? "",
                                               displayCount: max(targets.count, 1))
        let atmosphere = SkyAtmosphere.plan(phase: resolved.phase, sky: resolved.sky, date: now, seed: 0,
                                            latitude: settings.latitude, longitude: settings.longitude)
        lastAtmosphere = atmosphere
        let urls = targets.enumerated().compactMap { index, target -> URL? in
            let scene = scenes[index % scenes.count]
            let environment = TerrainMimicCatalog.environment(scene: scene, phase: resolved.phase, sky: resolved.sky)
            return TerrainWallpaperRenderer.materialize(
                environment: environment, atmosphere: atmosphere, key: scene.rawValue,
                size: target.screen.frame.size, generation: 0,
                latitude: settings.latitude, longitude: settings.longitude, date: now
            )
        }
        return urls.count == targets.count ? urls : nil
    }

    /// Adopts the user's original pictures from KatiKati's one-time defaults import, so the first
    /// Wijeti paint cannot capture a KatiKati-rendered frame as the user's own wallpaper.
    public func adoptImportedOriginals(_ urls: [String: String]) {
        for (uuid, url) in urls { capture.capture(displayUUID: uuid, url: url) }
        try? captureStore.save(capture)
    }

    /// Paints an external picture (music wallpaper) over the desktop and publishes the claim.
    @discardableResult
    public func applyExternalPicture(_ url: URL, mode: String) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        externalPainted = true
        lastPaintedFile = url.path
        for target in targets() {
            if let current = NSWorkspace.shared.desktopImageURL(for: target.screen) {
                capture.capture(displayUUID: target.uuid, url: current.absoluteString)
            }
            setDesktopPicture(url, on: target.screen)
        }
        try? captureStore.save(capture)
        lastRestoreMessage = nil
        publishClaim(claimed: true, paintedFile: url.path, mode: mode)
        return true
    }

    /// Stops music painting: re-applies the wallpaper plan, or restores the user's own pictures.
    public func clearExternalPicture() {
        guard externalPainted else { return }
        externalPainted = false
        lastPaintedFile = nil
        if settings.mode.isActive, isRunning { apply(reason: "music") } else { restoreNow() }
    }

    @discardableResult
    private func setDesktopPicture(_ url: URL, on screen: NSScreen) -> Bool {
        do {
            if try DesktopPictureSetter.applyIfNeeded(url, to: screen) {
                SystemWallpaperCacheMaintenance.schedulePruneIfDue()
            }
            return true
        } catch {
            NSLog("wallpaper: could not set %@ on %@: %@", url.lastPathComponent,
                  screen.localizedName, String(describing: error))
            return false
        }
    }

    private func notifyChange() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    private func pack() -> WallpaperPack {
        guard let folder = settings.folderURL else { return WallpaperPack(fileNames: []) }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return WallpaperPack(fileNames: names)
    }

    /// Coordinates are optional: without them the phase comes from the local clock, which keeps a
    /// fresh install working without a location prompt.
    private func currentPhase(at date: Date) -> WallpaperPhase {
        if let latitude = settings.latitude, let longitude = settings.longitude {
            return SolarClock.phase(at: date, latitude: latitude, longitude: longitude)
        }
        let hour = Calendar.current.component(.hour, from: date)
        switch hour {
        case 5..<10: return .dawn
        case 10..<17: return .day
        case 17..<20: return .golden
        case 20..<22: return .dusk
        default: return .night
        }
    }

    // MARK: - Scheduling

    /// One timer, armed for the next phase boundary. A wallpaper that repainted on a fixed
    /// interval would burn CPU for no visible change.
    private func armTimer(from now: Date) {
        timer?.invalidate()
        let next: Date
        if settings.phaseOverride != nil {
            next = now.addingTimeInterval(30 * 60)
        } else if let latitude = settings.latitude, let longitude = settings.longitude,
                  let boundary = SolarClock.nextBoundary(after: now, latitude: latitude, longitude: longitude) {
            next = boundary
        } else {
            next = Calendar.current.nextDate(
                after: now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime
            ) ?? now.addingTimeInterval(15 * 60)
        }
        let delay = max(30, next.timeIntervalSince(now))
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.apply(reason: "phase")
        }
    }

    // MARK: - Display identity

    private struct DisplayTarget {
        let uuid: String
        let screen: NSScreen
    }

    private func targets() -> [DisplayTarget] {
        NSScreen.screens.compactMap { screen in
            guard let uuid = Self.displayUUID(for: screen) else { return nil }
            return DisplayTarget(uuid: uuid, screen: screen)
        }
    }

    /// The CGDisplay UUID, not `localizedName`: names repeat across identical monitors, and the
    /// hand-off is keyed by UUID on KatiKati's side.
    static func displayUUID(for screen: NSScreen) -> String? {
        screen.wijetiDisplayUUID
    }

    // MARK: - Bridge

    private func publishClaim(claimed: Bool, paintedFile: String? = nil, mode: String? = nil) {
        publishGeneration += 1
        let generation = publishGeneration

        func writeState(accents: [String], luminance: Double?) {
            let publication = WallpaperPublication(
                mode: mode ?? settings.mode.rawValue,
                owner: claimed ? "wijeti" : nil,
                accentHexes: accents,
                paintedAt: paintedFile == nil ? nil : Date().timeIntervalSince1970,
                paintedFile: paintedFile,
                luminance: luminance
            )
            var state = BridgeFile(url: bridge.paths.wijetiState).read(WijetiBridgeState.self)
                ?? WijetiBridgeState(peer: BridgeHost.ownPeer)
            state.updateWallpaper(publication, claimed: claimed, peer: BridgeHost.ownPeer)
            bridge.publish(state)
            onPublish?()
        }

        guard let paintedFile else {
            writeState(accents: [], luminance: nil)
            return
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let accents = Self.accentHexes(forFile: paintedFile)
            let luminance = Self.luminance(forFile: paintedFile)
            DispatchQueue.main.async {
                guard let self, self.publishGeneration == generation else { return }
                writeState(accents: accents, luminance: luminance)
            }
        }
    }

    /// Average perceived brightness of the whole picture (`0` dark, `1` light).
    static func luminance(forFile path: String) -> Double? {
        guard let image = CIImage(contentsOf: URL(fileURLWithPath: path)),
              let filter = CIFilter(name: "CIAreaAverage") else { return nil }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(CIVector(cgRect: image.extent), forKey: kCIInputExtentKey)
        guard let output = filter.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        accentCIContext.render(
            output, toBitmap: &pixel, rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        let r = Double(pixel[0]) / 255, g = Double(pixel[1]) / 255, b = Double(pixel[2]) / 255
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    // MARK: - Accents

    private static let accentCIContext = CIContext(options: [.workingColorSpace: NSNull()])
    private static let accentCacheLock = NSLock()
    private static var accentCache: [String: [String]] = [:]

    private static func accentCacheKey(forFile path: String) -> String {
        let mtime = ((try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?
            .timeIntervalSince1970) ?? 0
        return "\(path)|\(mtime)"
    }

    static func cachedAccentHexes(forFile path: String) -> [String]? {
        let key = accentCacheKey(forFile: path)
        accentCacheLock.lock()
        defer { accentCacheLock.unlock() }
        return accentCache[key]
    }

    /// Three horizontal thirds of the picture, averaged, as hex. KatiKati's dock can tint itself
    /// from these instead of sampling the desktop itself.
    static func accentHexes(forFile path: String) -> [String] {
        let key = accentCacheKey(forFile: path)
        accentCacheLock.lock()
        if let hit = accentCache[key] {
            accentCacheLock.unlock()
            return hit
        }
        accentCacheLock.unlock()

        guard let image = CIImage(contentsOf: URL(fileURLWithPath: path)) else { return [] }
        let extent = image.extent
        let hexes = (0..<3).compactMap { index -> String? in
            let slice = CGRect(
                x: extent.minX + extent.width * CGFloat(index) / 3,
                y: extent.minY,
                width: extent.width / 3,
                height: extent.height
            )
            guard let filter = CIFilter(name: "CIAreaAverage") else { return nil }
            filter.setValue(image, forKey: kCIInputImageKey)
            filter.setValue(CIVector(cgRect: slice), forKey: kCIInputExtentKey)
            guard let output = filter.outputImage else { return nil }
            var pixel = [UInt8](repeating: 0, count: 4)
            accentCIContext.render(
                output,
                toBitmap: &pixel,
                rowBytes: 4,
                bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                format: .RGBA8,
                colorSpace: CGColorSpaceCreateDeviceRGB()
            )
            return String(format: "#%02X%02X%02X", pixel[0], pixel[1], pixel[2])
        }

        if !hexes.isEmpty {
            accentCacheLock.lock()
            accentCache[key] = hexes
            accentCacheLock.unlock()
        }
        return hexes
    }

    // MARK: - Observers

    private func installObservers() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.apply(reason: "system")
            })
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.apply(reason: "displays")
        })
        distributedObservers.append(DistributedNotificationCenter.default().addObserver(
            forName: BridgeContract.katiKatiChanged, object: nil, queue: .main
        ) { [weak self] _ in
            self?.apply(reason: "bridge")
        })
    }

    private func removeObservers() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { workspace.removeObserver($0) }
        workspaceObservers.removeAll()
        let distributed = DistributedNotificationCenter.default()
        distributedObservers.forEach { distributed.removeObserver($0) }
        distributedObservers.removeAll()
    }
}
