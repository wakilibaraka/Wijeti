import AppKit
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import WijetiCore

/// Album-Art desktop wallpaper: paints a blurred, fitted copy of the current track's artwork over
/// the desktop while enabled. The weather wallpaper engine owns the capture/restore lease, so this
/// controller hands the picture to it instead of touching the desktop directly.
@MainActor
final class MusicWallpaperController {
    static let shared = MusicWallpaperController()
    static let enabledKey = "com.wijeti.musicWallpaper.enabled"
    static let styleKey = "com.wijeti.musicWallpaper.style"

    private weak var wallpaper: WallpaperEngine?
    private var observers: [NSObjectProtocol] = []
    private var lastKey: String?
    private let context = CIContext()

    func start(wallpaper: WallpaperEngine) {
        self.wallpaper = wallpaper
        guard observers.isEmpty else { return }
        observers.append(NotificationCenter.default.addObserver(
            forName: NativeFeeds.nowPlayingDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
        })
        apply()
    }

    func stop() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        wallpaper?.clearExternalPicture()
    }

    private func apply() {
        guard let wallpaper else { return }
        guard AppDefaults.current.bool(forKey: Self.enabledKey),
              let track = NativeFeeds.shared.richTrack(),
              let data = track.artworkData, !data.isEmpty,
              let title = track.snapshot.title, !title.isEmpty else {
            lastKey = nil
            wallpaper.clearExternalPicture()
            return
        }
        let key = "\(title)|\(track.snapshot.artist ?? "")|\(data.count)"
        guard key != lastKey else { return }
        guard let url = render(data: data, key: key) else { return }
        lastKey = key
        wallpaper.applyExternalPicture(url, mode: "music")
    }

    private func render(data: Data, key: String) -> URL? {
        guard let source = CIImage(data: data), source.extent.width > 1, source.extent.height > 1,
              let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        let dir = base.appendingPathComponent("Wijeti/MusicWallpaper", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let screen = NSScreen.main?.frame.size ?? CGSize(width: 1920, height: 1080)
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let width = Int(screen.width * scale), height = Int(screen.height * scale)
        guard width > 0, height > 0 else { return nil }
        let safeKey = key.unicodeScalars.reduce(into: UInt64(1469598103934665603)) { hash, scalar in
            hash = (hash ^ UInt64(scalar.value)) &* 1099511628211
        }
        let url = dir.appendingPathComponent("music-\(String(safeKey, radix: 16))-\(width)x\(height).png")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let target = CGRect(x: 0, y: 0, width: width, height: height)
        let factor = max(target.width / source.extent.width, target.height / source.extent.height)
        var image = source.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
        image = image.transformed(by: CGAffineTransform(
            translationX: (target.width - image.extent.width) / 2,
            y: (target.height - image.extent.height) / 2))
        image = image.cropped(to: target)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 55)
            .cropped(to: target)
        guard let cgImage = context.createCGImage(image, from: target),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return url
    }
}
