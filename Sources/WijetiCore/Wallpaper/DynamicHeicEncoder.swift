import CoreGraphics
import Foundation
import ImageIO

public enum DynamicHeicResolution: String, CaseIterable, Identifiable, Codable, Sendable {
    case original
    case fiveK
    case fourK

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .original: return "Original"
        case .fiveK: return "5K"
        case .fourK: return "4K"
        }
    }

    public var maxPixelSize: Int? {
        switch self {
        case .original: return nil
        case .fiveK: return 5120
        case .fourK: return 3840
        }
    }
}

public struct DynamicHeicOptions: Equatable, Sendable {
    public var resolution: DynamicHeicResolution
    /// 0.75…1.0, passed to ImageIO as the lossy compression quality.
    public var quality: Double

    public init(resolution: DynamicHeicResolution = .original, quality: Double = 0.92) {
        self.resolution = resolution
        self.quality = min(max(quality, 0.75), 1.0)
    }
}

public enum DynamicHeicError: Error, LocalizedError {
    case noFrames
    case unreadableImage(String)
    case destinationUnavailable
    case destinationFailed
    case metadataMissing(String)

    public var errorDescription: String? {
        switch self {
        case .noFrames: return "A dynamic wallpaper needs at least one frame."
        case .unreadableImage(let path): return "Could not read the image at \(path)."
        case .destinationUnavailable: return "macOS could not create a HEIC destination."
        case .destinationFailed: return "macOS could not finish writing the HEIC file."
        case .metadataMissing(let key): return "The exported file has no apple_desktop:\(key) metadata."
        }
    }
}

/// Compiles images into a macOS Dynamic Desktop `.heic` and reads the metadata back.
///
/// The container is ordinary multi-image HEIC; what makes it dynamic is one XMP property on the
/// primary frame, in the `apple_desktop` namespace:
///
/// * Solar: binary plist `{ si: [{i,a,z}…], ap: {l,d} }` under `apple_desktop:solar`
/// * Time:  binary plist `{ ti: [{i,t}…], ap: {l,d} }` under `apple_desktop:h24`
/// * Appearance: binary plist `{ l, d }` under `apple_desktop:apr`
///
/// Every payload is Base64-encoded into the XMP string tag, exactly as System Settings writes it.
public enum DynamicHeicEncoder {
    public static let namespace = "http://ns.apple.com/namespace/1.0/"
    public static let prefix = "apple_desktop"

    // MARK: - Metadata payloads

    /// The Base64 payload for a pack, separate from the pixels so the format is testable alone.
    public static func metadataPayload(for pack: DynamicWallpaperPack) throws -> (key: String, base64: String) {
        guard !pack.frames.isEmpty else { throw DynamicHeicError.noFrames }
        var normalized = pack
        normalized.normalizePrimaryFlags()

        let appearance: [String: Int] = [
            "l": normalized.lightIndex,
            "d": normalized.darkIndex
        ]

        var propertyList: [String: Any]
        switch normalized.mode {
        case .appearance:
            propertyList = appearance
        case .solar:
            let sequence: [[String: Any]] = normalized.frames.enumerated().map { index, frame in
                [
                    "i": index,
                    "a": frame.altitude ?? 0,
                    "z": frame.azimuth ?? 0
                ]
            }
            propertyList = ["si": sequence, "ap": appearance]
        case .time:
            let sequence: [[String: Any]] = normalized.frames.enumerated().map { index, frame in
                let fraction = frame.timeFraction ?? (Double(index) / Double(max(normalized.frames.count, 1)))
                return ["i": index, "t": fraction]
            }
            propertyList = ["ti": sequence, "ap": appearance]
        }

        let data = try PropertyListSerialization.data(
            fromPropertyList: propertyList, format: .binary, options: 0
        )
        return (normalized.mode.metadataKey, data.base64EncodedString())
    }

    // MARK: - Encoding

    public static func encode(
        pack: DynamicWallpaperPack,
        to url: URL,
        options: DynamicHeicOptions = DynamicHeicOptions()
    ) throws {
        guard !pack.frames.isEmpty else { throw DynamicHeicError.noFrames }
        let payload = try metadataPayload(for: pack)

        let metadata = CGImageMetadataCreateMutable()
        guard CGImageMetadataRegisterNamespaceForPrefix(
            metadata, namespace as CFString, prefix as CFString, nil
        ) else { throw DynamicHeicError.destinationUnavailable }

        guard let tag = CGImageMetadataTagCreate(
            namespace as CFString,
            prefix as CFString,
            payload.key as CFString,
            .string,
            payload.base64 as CFString
        ) else { throw DynamicHeicError.destinationUnavailable }
        guard CGImageMetadataSetTagWithPath(
            metadata, nil, "\(prefix):\(payload.key)" as CFString, tag
        ) else { throw DynamicHeicError.destinationUnavailable }

        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(".\(uuidString())-\(url.lastPathComponent)")
        try? FileManager.default.removeItem(at: temporary)
        defer { try? FileManager.default.removeItem(at: temporary) }

        guard let destination = CGImageDestinationCreateWithURL(
            temporary as CFURL, "public.heic" as CFString, pack.frames.count, nil
        ) else { throw DynamicHeicError.destinationUnavailable }

        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: options.quality
        ]
        for (index, frame) in pack.frames.enumerated() {
            let image = try loadImage(at: frame.url, maxPixelSize: options.resolution.maxPixelSize)
            if index == 0 {
                CGImageDestinationAddImageAndMetadata(
                    destination, image, metadata, properties as CFDictionary
                )
            } else {
                CGImageDestinationAddImage(destination, image, properties as CFDictionary)
            }
        }
        guard CGImageDestinationFinalize(destination) else {
            throw DynamicHeicError.destinationFailed
        }
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: url)
        }
    }

    // MARK: - Reading back

    public struct MetadataReadback: Equatable {
        public var key: String
        public var base64: String
        public var imageCount: Int
        public var propertyList: [String: Any]

        public static func == (lhs: MetadataReadback, rhs: MetadataReadback) -> Bool {
            lhs.key == rhs.key && lhs.base64 == rhs.base64 && lhs.imageCount == rhs.imageCount
        }
    }

    /// Reads the `apple_desktop:*` tag from frame 0 and decodes its binary plist. Used by tests
    /// and by "inspect an existing dynamic HEIC" in the studio.
    public static func readMetadata(from url: URL) throws -> MetadataReadback {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw DynamicHeicError.unreadableImage(url.path)
        }
        let count = CGImageSourceGetCount(source)
        guard let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) else {
            throw DynamicHeicError.metadataMissing("solar/h24/apr")
        }
        for key in ["solar", "h24", "apr"] {
            guard let tag = CGImageMetadataCopyTagWithPath(
                metadata, nil, "\(prefix):\(key)" as CFString
            ), let base64 = CGImageMetadataTagCopyValue(tag) as? String,
                  let data = Data(base64Encoded: base64),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                    as? [String: Any]
            else { continue }
            return MetadataReadback(key: key, base64: base64, imageCount: count, propertyList: plist)
        }
        throw DynamicHeicError.metadataMissing("solar/h24/apr")
    }

    // MARK: - Images

    private static func loadImage(at url: URL, maxPixelSize: Int?) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw DynamicHeicError.unreadableImage(url.path) }
        guard let maxPixelSize else { return image }
        let longest = max(image.width, image.height)
        guard longest > maxPixelSize else { return image }
        let scale = Double(maxPixelSize) / Double(longest)
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    private static func uuidString() -> String {
        UUID().uuidString
    }
}
