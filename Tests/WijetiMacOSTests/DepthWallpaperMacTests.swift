import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import WijetiMacOS

final class DepthWallpaperMacTests: XCTestCase {
    func testNowPlayingPayloadDecodesArtworkDataAndElapsedTimeNow() throws {
        let pngStub = Data([0x89, 0x50, 0x4E, 0x47]).base64EncodedString()
        let json = """
        {
          "title": "Dirty Deeds Done Dirt Cheap",
          "artist": "AC/DC",
          "duration": 232.0,
          "elapsedTime": 60.0,
          "elapsedTimeNow": 66.0,
          "playing": true,
          "artworkData": "\(pngStub)"
        }
        """
        let payload = try JSONDecoder().decode(NowPlayingPayload.self, from: Data(json.utf8))
        let track = try XCTUnwrap(payload.richTrack)
        XCTAssertEqual(track.snapshot.title, "Dirty Deeds Done Dirt Cheap")
        XCTAssertEqual(track.snapshot.artist, "AC/DC")
        XCTAssertEqual(track.snapshot.elapsed ?? 0, 66.0, accuracy: 0.01)
        XCTAssertEqual(track.artworkData, Data([0x89, 0x50, 0x4E, 0x47]))
    }

    func testImageSegmenterGeneratesMatchingSizeMaskWithTransparentSkyAndOpaqueMountain() throws {
        let width = 320
        let height = 180
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return XCTFail("Failed to allocate CGContext")
        }

        // Upper half: bright cerulean sky; Lower half: dark slate mountain.
        // Note CGContext origin is bottom-left.
        ctx.setFillColor(red: 0.25, green: 0.58, blue: 0.88, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
        ctx.setFillColor(red: 0.08, green: 0.12, blue: 0.15, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))

        let synthetic = try XCTUnwrap(ctx.makeImage())
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-seg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let outURL = tempDir.appendingPathComponent("mask.png")
        _ = try ImageSegmenter.generateMask(from: synthetic, to: outURL)

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outURL as CFURL, nil))
        let maskCG = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(maskCG.width, width)
        XCTAssertEqual(maskCG.height, height)

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let readCtx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return XCTFail("Failed to allocate readback CGContext")
        }
        readCtx.draw(maskCG, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Top-center sky pixel (y = 10 in top-down buffer) should be transparent.
        let skyAlpha = pixels[(10 * width + width / 2) * 4 + 3]
        // Bottom-center mountain pixel (y = height - 15) should be opaque.
        let mountainAlpha = pixels[((height - 15) * width + width / 2) * 4 + 3]

        XCTAssertLessThan(skyAlpha, 20)
        XCTAssertGreaterThan(mountainAlpha, 235)
    }
}
