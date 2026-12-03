import Foundation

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

    static func configuredSource(defaults: UserDefaults = .standard) -> String? {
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
            let names = (try? fileManager.contentsOfDirectory(atPath: source)) ?? []
            let pictures = names
                .filter { imageExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
                .sorted()
            guard !pictures.isEmpty else { return nil }
            // One shared clock for every renderer; `interval` is clamped so a zero cannot divide.
            let step = max(1, interval)
            let index = Int(date.timeIntervalSince1970 / step) % pictures.count
            let name = pictures[max(0, index)]
            return (source + "/" + name, caption(for: name))
        }

        return (source, caption(for: (source as NSString).lastPathComponent))
    }

    private static func caption(for filename: String) -> String {
        let stem = (filename as NSString).deletingPathExtension
        return stem.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
    }
}
