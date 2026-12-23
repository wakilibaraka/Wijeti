import AppKit
import Foundation
import ImageIO
import WijetiCore

/// Chooses the picture a Photo Frame draws, from a file or a folder.
///
/// The source is a plain path in defaults (`com.wijeti.widgets.photoSource`) so the frame works
/// before the inspector grows a picker, and so a widget's choice survives a relaunch. A folder is
/// a slideshow whose index is derived from the clock rather than stored: every renderer agrees on
/// the same photo, and reopening the app does not restart the show.
enum PhotoFrameProvider {
    static let sourceDefaultsKey = "com.wijeti.widgets.photoSource"
    /// How long each photo in a folder stays up.
    static let slideshowInterval: TimeInterval = 8

    private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "tiff", "tif", "webp", "gif", "bmp",
    ]

    private struct CachedDirectory {
        let pictures: [String]
        let loadedAt: Date
    }

    /// A tick asks for the same folder every second; listing it every time was the expensive part.
    /// The short TTL still picks up new pictures without a relaunch.
    private static let directoryTTL: TimeInterval = 30
    private static let lock = NSLock()
    private static var directoryCache: [String: CachedDirectory] = [:]
    private static let imageCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 24
        return cache
    }()

    static func configuredSource(defaults: UserDefaults = AppDefaults.current) -> String? {
        defaults.string(forKey: sourceDefaultsKey).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The picture to show now, with the caption the card prints under it.
    static func resolve(
        source: String? = PhotoFrameProvider.configuredSource(),
        at date: Date = Date(),
        interval: TimeInterval = slideshowInterval,
        fileManager: FileManager = .default
    ) -> (path: String, caption: String)? {
        guard let source, !source.isEmpty else { return nil }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: source, isDirectory: &isDirectory) else { return nil }

        if isDirectory.boolValue {
            let pictures = cachedPictures(in: source, fileManager: fileManager)
            guard !pictures.isEmpty else { return nil }
            // One shared clock for every renderer; `interval` is clamped so a zero cannot divide.
            let step = max(1, interval)
            let index = Int(floor(date.timeIntervalSince1970 / step)) % pictures.count
            let name = pictures[max(0, index)]
            return (source + "/" + name, caption(for: name))
        }

        return (source, caption(for: (source as NSString).lastPathComponent))
    }

    /// A downsampled image, decoded once per path and target size. The card draws it at roughly
    /// 2× its point size, so a 12 MP source never stays decoded in full on every tick.
    static func image(forPath path: String, maxPixelSize: CGSize) -> NSImage? {
        let maxSide = Int(max(64, max(maxPixelSize.width, maxPixelSize.height)).rounded())
        let key = "\(path)|\(maxSide)" as NSString
        if let cached = imageCache.object(forKey: key) { return cached }

        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else {
            return cache(NSImage(contentsOfFile: path), forKey: key)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return cache(NSImage(contentsOfFile: path), forKey: key)
        }
        let image = NSImage(
            cgImage: thumbnail,
            size: NSSize(width: thumbnail.width, height: thumbnail.height)
        )
        return cache(image, forKey: key)
    }

    private static func cache(_ image: NSImage?, forKey key: NSString) -> NSImage? {
        if let image { imageCache.setObject(image, forKey: key) }
        return image
    }

    private static func cachedPictures(in source: String, fileManager: FileManager) -> [String] {
        lock.lock()
        let cached = directoryCache[source]
        lock.unlock()
        if let cached, Date().timeIntervalSince(cached.loadedAt) < directoryTTL {
            return cached.pictures
        }
        let names = (try? fileManager.contentsOfDirectory(atPath: source)) ?? []
        let pictures = names
            .filter { imageExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted()
        lock.lock()
        directoryCache[source] = CachedDirectory(pictures: pictures, loadedAt: Date())
        lock.unlock()
        return pictures
    }

    /// Tests use this to start from a clean cache.
    static func invalidateCaches() {
        lock.lock()
        directoryCache.removeAll()
        lock.unlock()
        imageCache.removeAllObjects()
    }

    private static func caption(for filename: String) -> String {
        let stem = (filename as NSString).deletingPathExtension
        return stem.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
    }
}
