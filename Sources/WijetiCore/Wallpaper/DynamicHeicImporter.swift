import CoreGraphics
import Foundation
import ImageIO

public enum DynamicHeicImportError: Error, LocalizedError {
    case notDynamic(String)
    case noImages
    case extractionFailed(Int)

    public var errorDescription: String? {
        switch self {
        case .notDynamic(let name):
            return "\(name) has no apple_desktop metadata, so it is a still image, not a dynamic wallpaper."
        case .noImages:
            return "The HEIC file contains no images."
        case .extractionFailed(let index):
            return "Could not extract frame \(index + 1) from the HEIC file."
        }
    }
}

/// Opens an existing macOS Dynamic Desktop `.heic` so the studio can inspect or re-edit it.
///
/// The images are written out as PNGs (macOS keeps the multi-image container private, so editing
/// happens on real files), and the `apple_desktop` plist becomes frame metadata and primary flags.
public enum DynamicHeicImporter {
    public static func importPack(
        from url: URL,
        into destination: URL? = nil
    ) throws -> DynamicWallpaperPack {
        let readback = try DynamicHeicEncoder.readMetadata(from: url)
        guard let mode = mode(forKey: readback.key) else {
            throw DynamicHeicImportError.notDynamic(url.lastPathComponent)
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw DynamicHeicImportError.noImages
        }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { throw DynamicHeicImportError.noImages }

        let directory = destination ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("WijetiDynamicImport-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let baseName = url.deletingPathExtension().lastPathComponent
        var frames: [DynamicFrame] = []
        for index in 0..<count {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else {
                throw DynamicHeicImportError.extractionFailed(index)
            }
            let frameURL = directory.appendingPathComponent(
                String(format: "%@-%02d.png", baseName, index)
            )
            guard let destination = CGImageDestinationCreateWithURL(
                frameURL as CFURL, "public.png" as CFString, 1, nil
            ) else { throw DynamicHeicImportError.extractionFailed(index) }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else {
                throw DynamicHeicImportError.extractionFailed(index)
            }
            frames.append(DynamicFrame(filePath: frameURL.path))
        }

        var pack = DynamicWallpaperPack(name: baseName, mode: mode, frames: frames)
        applyMetadata(readback.propertyList, mode: mode, to: &pack)
        pack.normalizePrimaryFlags()
        return pack
    }

    private static func mode(forKey key: String) -> DynamicWallpaperMode? {
        switch key {
        case "solar": return .solar
        case "h24": return .time
        case "apr": return .appearance
        default: return nil
        }
    }

    private static func applyMetadata(
        _ propertyList: [String: Any],
        mode: DynamicWallpaperMode,
        to pack: inout DynamicWallpaperPack
    ) {
        switch mode {
        case .solar:
            for entry in propertyList["si"] as? [[String: Any]] ?? [] {
                guard let index = entry["i"] as? Int, pack.frames.indices.contains(index) else { continue }
                pack.frames[index].altitude = (entry["a"] as? NSNumber)?.doubleValue
                pack.frames[index].azimuth = (entry["z"] as? NSNumber)?.doubleValue
            }
        case .time:
            for entry in propertyList["ti"] as? [[String: Any]] ?? [] {
                guard let index = entry["i"] as? Int, pack.frames.indices.contains(index),
                      let fraction = (entry["t"] as? NSNumber)?.doubleValue else { continue }
                pack.frames[index].timeMinutes = min(max(Int((fraction * 1440).rounded()), 0), 1439)
            }
        case .appearance:
            break
        }

        // `ap` carries the preview thumbnails for Solar and Time; in an Appearance file the
        // top-level `l` and `d` are both the roles and the previews.
        let appearance = propertyList["ap"] as? [String: Any] ?? propertyList
        let light = (appearance["l"] as? NSNumber)?.intValue
        let dark = (appearance["d"] as? NSNumber)?.intValue
        if mode == .appearance {
            for index in pack.frames.indices {
                if index == light { pack.frames[index].appearance = .light }
                if index == dark { pack.frames[index].appearance = .dark }
            }
        }
        if let light, pack.frames.indices.contains(light) { pack.setPrimaryLight(light) }
        if let dark, pack.frames.indices.contains(dark) { pack.setPrimaryDark(dark) }
    }
}
