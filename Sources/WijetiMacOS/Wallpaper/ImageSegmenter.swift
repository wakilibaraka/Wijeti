import AppKit
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Generates a 1:1 transparent-sky foreground cutout PNG for any user-supplied wallpaper photo.
///
/// Primary path uses Apple's `VNGenerateForegroundInstanceMaskRequest` (macOS 14+). When Vision
/// finds no discrete salient object (common on wide mountain horizons or landscapes), a fast
/// top-border-seeded sky-matte fallback segments the upper sky and feathers the horizon edge.
public enum ImageSegmenter {
    public enum SegmentationError: Error, LocalizedError {
        case unreadableImage(URL)
        case encodeFailed(URL)

        public var errorDescription: String? {
            switch self {
            case .unreadableImage(let url):
                return "Could not decode image at \(url.lastPathComponent)."
            case .encodeFailed(let url):
                return "Could not write foreground mask PNG to \(url.lastPathComponent)."
            }
        }
    }

    /// Generates an RGBA PNG cutout mask at `outputURL` matching the source image's pixel dimensions.
    @discardableResult
    public static func generateMask(from sourceURL: URL, to outputURL: URL) throws -> URL {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw SegmentationError.unreadableImage(sourceURL)
        }
        return try generateMask(from: cgImage, to: outputURL)
    }

    @discardableResult
    public static func generateMask(from cgImage: CGImage, to outputURL: URL) throws -> URL {
        let width = cgImage.width
        let height = cgImage.height

        let foregroundImage: CGImage
        if let visionCutout = try? visionForegroundCutout(from: cgImage),
           foregroundCoverage(of: visionCutout) > 0.04,
           foregroundCoverage(of: visionCutout) < 0.92 {
            foregroundImage = visionCutout
        } else if let horizonCutout = skyHorizonCutout(from: cgImage) {
            foregroundImage = horizonCutout
        } else {
            // Last resort: keep bottom half opaque so the upper-center clock still sits behind lower scenery.
            foregroundImage = bottomHalfFallback(from: cgImage) ?? cgImage
        }

        guard foregroundImage.width == width && foregroundImage.height == height else {
            throw SegmentationError.encodeFailed(outputURL)
        }
        try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL, UTType.png.identifier as CFString, 1, nil
        ) else {
            throw SegmentationError.encodeFailed(outputURL)
        }
        CGImageDestinationAddImage(destination, foregroundImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw SegmentationError.encodeFailed(outputURL)
        }
        return outputURL
    }

    // MARK: - Vision foreground subject mask

    private static func visionForegroundCutout(from cgImage: CGImage) throws -> CGImage? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
            return nil
        }
        let maskBuffer = try observation.generateScaledMaskForImage(
            forInstances: observation.allInstances,
            from: handler
        )
        let inputCI = CIImage(cgImage: cgImage)
        let maskCI = CIImage(cvPixelBuffer: maskBuffer)
        let clearCI = CIImage(color: .clear).cropped(to: inputCI.extent)

        guard let filter = CIFilter(name: "CIBlendWithMask") else { return nil }
        filter.setValue(inputCI, forKey: kCIInputImageKey)
        filter.setValue(clearCI, forKey: kCIInputBackgroundImageKey)
        filter.setValue(maskCI, forKey: kCIInputMaskImageKey)
        guard let output = filter.outputImage else { return nil }

        let context = CIContext(options: [.useSoftwareRenderer: false])
        return context.createCGImage(output, from: inputCI.extent)
    }

    /// Estimates fraction of pixels with alpha > 128 on a downsampled grid for fast coverage checks.
    private static func foregroundCoverage(of cgImage: CGImage) -> Double {
        let sampleW = min(cgImage.width, 96)
        let sampleH = min(cgImage.height, 54)
        guard sampleW > 0, sampleH > 0 else { return 0 }
        var bytes = [UInt8](repeating: 0, count: sampleW * sampleH * 4)
        guard let ctx = CGContext(
            data: &bytes,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: sampleW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0 }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))
        var opaque = 0
        for idx in stride(from: 3, to: bytes.count, by: 4) where bytes[idx] > 128 {
            opaque += 1
        }
        return Double(opaque) / Double(sampleW * sampleH)
    }

    // MARK: - Landscape sky/horizon fallback

    /// Top-border-seeded sky flood-fill for landscape wallpapers lacking discrete Vision subjects.
    static func skyHorizonCutout(from cgImage: CGImage) -> CGImage? {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 4, height > 4 else { return nil }

        // Flood-fill at up to 960px wide for speed, then composite with soft feather onto full res.
        let scale = max(1, (width + 959) / 960)
        let sw = max(4, width / scale)
        let sh = max(4, height / scale)

        var rgba = [UInt8](repeating: 0, count: sw * sh * 4)
        guard let smallCtx = CGContext(
            data: &rgba,
            width: sw,
            height: sh,
            bitsPerComponent: 8,
            bytesPerRow: sw * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        smallCtx.interpolationQuality = .medium
        smallCtx.draw(cgImage, in: CGRect(x: 0, y: 0, width: sw, height: sh))

        var visited = [UInt8](repeating: 0, count: sw * sh)
        var sky = [UInt8](repeating: 0, count: sw * sh)
        var queue = [(Int, Int)]()
        queue.reserveCapacity(sw * sh / 2)

        for x in 0..<sw {
            visited[x] = 1
            sky[x] = 1
            queue.append((x, 0))
        }

        let maxSkyY = Int(Double(sh) * 0.65)
        var head = 0
        while head < queue.count {
            let (x, y) = queue[head]
            head += 1
            let pOff = (y * sw + x) * 4
            let pr = Int(rgba[pOff])
            let pg = Int(rgba[pOff + 1])
            let pb = Int(rgba[pOff + 2])

            let neighbors = [(x - 1, y), (x + 1, y), (x, y + 1), (x, y - 1)]
            for (nx, ny) in neighbors {
                guard nx >= 0, nx < sw, ny >= 0, ny < maxSkyY else { continue }
                let nIdx = ny * sw + nx
                guard visited[nIdx] == 0 else { continue }
                visited[nIdx] = 1

                let off = nIdx * 4
                let r = Int(rgba[off])
                let g = Int(rgba[off + 1])
                let b = Int(rgba[off + 2])

                let stepDiff = max(abs(r - pr), max(abs(g - pg), abs(b - pb)))
                let lum = (r + g + b) / 3
                // Stop on sharp horizon edges or dark foreground terrain.
                if stepDiff <= 22 && lum >= 32 {
                    sky[nIdx] = 1
                    queue.append((nx, ny))
                }
            }
        }

        // Enforce monotonic foreground below first terrain pixel per column.
        for x in 0..<sw {
            var hitTerrain = false
            for y in 0..<sh {
                let idx = y * sw + x
                if sky[idx] == 0 {
                    hitTerrain = true
                } else if hitTerrain {
                    sky[idx] = 0
                }
            }
        }

        var alphaBytes = [UInt8](repeating: 255, count: sw * sh)
        for idx in 0..<(sw * sh) where sky[idx] == 1 {
            alphaBytes[idx] = 0
        }

        guard let provider = CGDataProvider(data: Data(alphaBytes) as CFData),
              let maskCG = CGImage(
                  width: sw, height: sh, bitsPerComponent: 8, bitsPerPixel: 8,
                  bytesPerRow: sw, space: CGColorSpaceCreateDeviceGray(),
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              )
        else { return nil }

        let inputCI = CIImage(cgImage: cgImage)
        let scaledMask = CIImage(cgImage: maskCG)
            .transformed(by: CGAffineTransform(
                scaleX: CGFloat(width) / CGFloat(sw),
                y: CGFloat(height) / CGFloat(sh)
            ))
            .applyingGaussianBlur(sigma: 1.5)
            .cropped(to: inputCI.extent)
        let clearCI = CIImage(color: .clear).cropped(to: inputCI.extent)

        guard let filter = CIFilter(name: "CIBlendWithMask") else { return nil }
        filter.setValue(inputCI, forKey: kCIInputImageKey)
        filter.setValue(clearCI, forKey: kCIInputBackgroundImageKey)
        filter.setValue(scaledMask, forKey: kCIInputMaskImageKey)
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: inputCI.extent)
    }

    private static func bottomHalfFallback(from cgImage: CGImage) -> CGImage? {
        let width = cgImage.width
        let height = cgImage.height
        guard let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let bottomRect = CGRect(x: 0, y: 0, width: width, height: height / 2)
        ctx.clip(to: bottomRect)
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }
}
