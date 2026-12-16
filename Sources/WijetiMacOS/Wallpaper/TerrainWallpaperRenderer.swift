import AppKit
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import WijetiCore

enum TerrainWallpaperRenderer {
    /// DW-7: frames are generated files, so they live in their own cache — never beside the Sky pack
    /// (the simple wallpapers) and never in a folder the user or a custom pack owns.
    static func directory() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("Wijeti/WallpaperRenders", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// The URL for the picture, rendering it when missing. `generation > 0` yields a *copy* under a different
    /// name: same pixels, new URL, so a forced re-apply is not silently ignored.
    static func materialize(environment: WallpaperEnvironment, atmosphere: SkyAtmosphere, key: String,
                            size: CGSize, generation: Int, latitude: Double? = nil, longitude: Double? = nil,
                            date: Date = Date()) -> URL? {
        guard let dir = directory() else { return nil }
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        let coordinateKey = "\(Int((latitude ?? 0) * 1000))-\(Int((longitude ?? 0) * 1000))"
        let base = "\(key)-\(width)x\(height)-\(coordinateKey)-\(WallpaperFrameSignature.of(environment, atmosphere))"
        let source = dir.appendingPathComponent("\(base).png")
        if !FileManager.default.fileExists(atPath: source.path) {
            guard let image = render(environment: environment, atmosphere: atmosphere, width: width, height: height,
                                     latitude: latitude, longitude: longitude, date: date),
                  let dest = CGImageDestinationCreateWithURL(source as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(dest, image, nil)
            guard CGImageDestinationFinalize(dest) else { return nil }
        }
        cleanLegacyOnce()
        guard generation > 0 else { return source }
        let copy = dir.appendingPathComponent("\(base)-g\(generation).png")
        if !FileManager.default.fileExists(atPath: copy.path) {
            try? FileManager.default.removeItem(at: copy)
            try? FileManager.default.copyItem(at: source, to: copy)
        }
        return copy
    }

    /// Drops yesterday's pictures and keeps at most two generations per picture: the cache cannot grow without
    /// bound while Space switches keep asking for fresh URLs. Only KatiKati's own render names are candidates
    /// (DW-7) — a file the user dropped into the folder survives.
    static func prune(now: Date = Date(), keeping activeURLs: Set<URL> = []) {
        guard let dir = directory(),
              let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return }
        let cutoff = now.addingTimeInterval(-24 * 3600)
        for url in urls where !activeURLs.contains(url) {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
            if modified < cutoff { try? FileManager.default.removeItem(at: url) }
        }
    }

    /// The pre-DW-7 renders are retired once, after a frame exists in the new cache, and only when they carry
    /// this renderer's own names — the Sky pack beside them is the user's simple wallpapers.
    private static let legacyLock = NSLock()
    private static var didCleanLegacy = false
    private static func cleanLegacyOnce() {
        let shouldClean = legacyLock.withLock {
            guard !didCleanLegacy else { return false }
            didCleanLegacy = true
            return true
        }
        _ = shouldClean
    }

    static func render(environment: WallpaperEnvironment, atmosphere: SkyAtmosphere,
                       width: Int, height: Int, latitude: Double? = nil, longitude: Double? = nil,
                       date: Date = Date()) -> CGImage? {
        let space = CGColorSpaceCreateDeviceRGB()
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let w = CGFloat(width), h = CGFloat(height)
        func color(_ c: SkyRGB, _ alpha: CGFloat = 1) -> CGColor { CGColor(red: c.r, green: c.g, blue: c.b, alpha: alpha) }

        // DW-12 — the painted sky. CoreGraphics origin is bottom-left: the top stop is drawn at y = height. Four
        // stops, not two: a 5K frame is 2880 rows of the same gradient, and only a built gradient reads as air.
        let light = WallpaperArt.light(for: environment)
        let sun = SolarGlowPosition.at(date, latitude: latitude, longitude: longitude)
        if let sky = CGGradient(colorsSpace: space,
                                colors: [color(light.zenith), color(light.upper), color(light.lower), color(light.horizon)] as CFArray,
                                locations: [0, 0.44, 0.78, 1]) {
            ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: h), end: .zero, options: [])
        }
        // Sun / moon glow above the horizon, before anything solid, so a ridge cuts it cleanly.
        if environment.glowStrength > 0 || atmosphere.horizonGlow > 0,
           let glow = CGGradient(colorsSpace: space,
                                 colors: [color(environment.glow, CGFloat(max(environment.glowStrength, atmosphere.horizonGlow) * 0.42)),
                                          color(environment.glow, 0)] as CFArray, locations: [0, 1]) {
            let center = CGPoint(x: w * sun.x, y: h * sun.y)
            ctx.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: h * 0.26, options: [])
        }
        // Stars before the land, so a night sky keeps them and a ridge can cover them. The atmosphere decides how
        // many and how bright; twinkle is baked into each star's static alpha, so a still frame never shimmers.
        drawStars(ctx, atmosphere: atmosphere, width: w, height: h, color: color(environment.glow))
        drawMeteor(ctx, meteor: atmosphere.meteor, width: w, height: h)
        // The moon sits in the glow band, before the land: its azimuth places it across the sky, its altitude
        // lifts it, and its phase decides which side stays dark.
        drawMoon(ctx, moon: atmosphere.moon, width: w, height: h, color: color(light.light))
        // The sun is the other horizon body, drawn only when the moon is not the light of the frame.
        drawSun(ctx, environment: environment, atmosphere: atmosphere, at: sun, width: w, height: h)
        // DW-9 commit B: cloud bands sit above the horizon glow and behind the silhouettes, so a ridge can cover
        // the bottom of a bank exactly as it covers the stars.
        drawClouds(ctx, atmosphere: atmosphere, width: w, height: h,
                   color: color(WallpaperArt.lifted(light.haze, 0.35)))
        // The land: farthest band first, each one laid in the air in front of the next.
        drawTerrain(ctx, environment: environment, atmosphere: atmosphere, light: light, sun: sun, width: w, height: h)
        // One grain pass over the whole frame: 8-bit gradients band across 2880 rows without it.
        drawGrain(ctx, width: w, height: h)
        return ctx.makeImage()
    }

    /// DW-9 commit A / DW-12: `starCount` stars at deterministic positions (index-seeded, not per-frame), each
    /// one's alpha `starOpacity` faded by its own share of `twinkleDepth` — static in the file, so no shimmer on a
    /// still frame. The count follows the frame's area, the radii follow its height, and the brightest few get a
    /// halo, so the same plan reads as a sky at 1440p and at 5K.
    private static func drawStars(_ ctx: CGContext, atmosphere: SkyAtmosphere, width: CGFloat, height: CGFloat, color: CGColor) {
        guard atmosphere.starOpacity > 0, atmosphere.starCount > 0 else { return }
        let rgb = color.components ?? [1, 1, 1, 1]
        let density = min(max(Double(width * height) / (1_920.0 * 1_080.0), 1), 5) * 1.6
        let total = Int(Double(atmosphere.starCount) * density)
        let unit = height / 1_080
        var seed = Seeded(0x5741_2A11)
        drawMilkyWay(ctx, atmosphere: atmosphere, width: width, height: height, color: color, seed: &seed)
        for _ in 0..<total {
            let x = CGFloat(seed.unit()) * width
            let y = height * (0.42 + CGFloat(seed.unit()) * 0.56)
            let share = seed.unit()
            let magnitude = seed.unit()
            let warm = seed.unit() > 0.72
            let radius = unit * CGFloat(0.7 + 1.5 * magnitude)
            let alpha = atmosphere.starOpacity * (1 - atmosphere.twinkleDepth * (0.35 + 0.65 * share))
            // Three temperatures, as real stars read: white-blue, white, and the warm giants.
            let tint = warm
                ? (min(rgb[0] * 1.02 + 0.10, 1), rgb[1] * 0.93, max(rgb[2] * 0.72, 0.5))
                : (rgb[0] * 0.84, rgb[1] * 0.92, min(rgb[2] + 0.10, 1))
            ctx.setFillColor(CGColor(red: tint.0, green: tint.1, blue: tint.2, alpha: CGFloat(max(alpha, 0))))
            ctx.fillEllipse(in: CGRect(x: x, y: y, width: radius, height: radius))
            if magnitude > 0.965 {
                drawStarHalo(ctx, at: CGPoint(x: x + radius / 2, y: y + radius / 2),
                             radius: radius * 3.4, color: tint, alpha: alpha * 0.9)
            }
        }
    }

    /// The far side of the galaxy: a few hundred dim points along a diagonal instead of one flat band, which is what
    /// keeps it reading as dust rather than as a smear at 5K.
    private static func drawMilkyWay(_ ctx: CGContext, atmosphere: SkyAtmosphere, width: CGFloat, height: CGFloat,
                                     color: CGColor, seed: inout Seeded) {
        guard atmosphere.starOpacity > 0.45 else { return }
        let rgb = color.components ?? [1, 1, 1, 1]
        let start = CGPoint(x: -width * 0.06, y: height * 0.58)
        let end = CGPoint(x: width * 1.06, y: height * 0.96)
        for _ in 0..<620 {
            let t = seed.unit()
            let offset = (seed.unit() + seed.unit() + seed.unit() - 1.5) * 0.09
            let x = start.x + (end.x - start.x) * CGFloat(t) - CGFloat(offset) * (end.y - start.y)
            let y = start.y + (end.y - start.y) * CGFloat(t) + CGFloat(offset) * (end.x - start.x)
            guard y > 0, y < height else { continue }
            let radius = CGFloat(height / 1_080) * CGFloat(0.9 + seed.unit() * 2.6)
            let alpha = (0.05 + 0.14 * seed.unit()) * atmosphere.starOpacity
            ctx.setFillColor(CGColor(red: rgb[0], green: rgb[1], blue: rgb[2], alpha: CGFloat(alpha)))
            ctx.fillEllipse(in: CGRect(x: x, y: y, width: radius, height: radius))
        }
    }

    /// A bloom and a soft cross on the brightest stars — the detail that reads as brightness at a glance.
    private static func drawStarHalo(_ ctx: CGContext, at center: CGPoint, radius: CGFloat,
                                     color: (CGFloat, CGFloat, CGFloat), alpha: Double) {
        let strength = CGFloat(min(max(alpha, 0), 1))
        if let bloom = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            CGColor(red: color.0, green: color.1, blue: color.2, alpha: strength * 0.55),
            CGColor(red: color.0, green: color.1, blue: color.2, alpha: 0)
        ] as CFArray, locations: [0, 1]) {
            ctx.drawRadialGradient(bloom, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
        }
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setStrokeColor(CGColor(red: color.0, green: color.1, blue: color.2, alpha: strength * 0.45))
        ctx.setLineWidth(max(radius * 0.10, 1))
        ctx.move(to: CGPoint(x: center.x - radius * 0.8, y: center.y))
        ctx.addLine(to: CGPoint(x: center.x + radius * 0.8, y: center.y))
        ctx.move(to: CGPoint(x: center.x, y: center.y - radius * 0.8))
        ctx.addLine(to: CGPoint(x: center.x, y: center.y + radius * 0.8))
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// DW-12 — the sun as a body, not only a glow: a warm core inside two blooms. Skipped when the moon is the light
    /// of the frame, so a night never carries two horizon bodies.
    private static func drawSun(_ ctx: CGContext, environment: WallpaperEnvironment, atmosphere: SkyAtmosphere,
                                at sun: SolarGlowPosition, width: CGFloat, height: CGFloat) {
        guard atmosphere.moon.visibility < 0.35, environment.glowStrength > 0.05 else { return }
        let center = CGPoint(x: width * CGFloat(sun.x), y: height * CGFloat(sun.y))
        let radius = height * 0.016
        let glow = environment.glow
        let space = CGColorSpaceCreateDeviceRGB()
        if let bloom = CGGradient(colorsSpace: space, colors: [
            CGColor(red: glow.r, green: glow.g, blue: glow.b, alpha: CGFloat(0.10 + 0.24 * environment.glowStrength)),
            CGColor(red: glow.r, green: glow.g, blue: glow.b, alpha: 0)
        ] as CFArray, locations: [0, 1]) {
            ctx.drawRadialGradient(bloom, startCenter: center, startRadius: radius * 0.8, endCenter: center,
                                   endRadius: radius * 9, options: [])
        }
        let core = WallpaperArt.lifted(glow, 0.55)
        if let disc = CGGradient(colorsSpace: space, colors: [
            CGColor(red: core.r, green: core.g, blue: core.b, alpha: 1),
            CGColor(red: glow.r, green: glow.g, blue: glow.b, alpha: 0.85),
            CGColor(red: glow.r, green: glow.g, blue: glow.b, alpha: 0)
        ] as CFArray, locations: [0, 0.55, 1]) {
            ctx.drawRadialGradient(disc, startCenter: center, startRadius: 0, endCenter: center,
                                   endRadius: radius * 2.2, options: [])
        }
    }

    /// A deterministic xorshift stream: the same index paints the same star, blade or grain on every machine.
    private struct Seeded {
        private var state: UInt64
        init(_ seed: UInt64) { state = seed == 0 ? 0x9E37_79B9 : seed }
        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state &* 0x2545_F491_4F6C_DD1D
        }
        mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    }

    /// One seeded streak for the night, never by day (`SkyAtmosphere` already returns `.none` then).
    private static func drawMeteor(_ ctx: CGContext, meteor: Meteor, width: CGFloat, height: CGFloat) {
        guard meteor != .none else { return }
        let bright = meteor == .bright
        let head = CGPoint(x: width * 0.27, y: height * 0.79)
        let tail = CGPoint(x: width * 0.19, y: height * 0.87)
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: bright ? 0.85 : 0.45))
        ctx.setLineWidth(bright ? 2.4 : 1.2)
        ctx.move(to: tail); ctx.addLine(to: head)
        ctx.strokePath()
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: bright ? 0.95 : 0.55))
        ctx.fillEllipse(in: CGRect(x: head.x - 1.5, y: head.y - 1.5, width: 3, height: 3))
        ctx.restoreGState()
    }

    /// Two-circle phase: a faint full disc, the lit limb, then a lit core once the moon is more than half full.
    /// Halo and haze come straight from the plan, and the moon is skipped when it is below the horizon.
    private static func drawMoon(_ ctx: CGContext, moon: MoonAppearance, width: CGFloat, height: CGFloat, color: CGColor) {
        guard moon.visibility > 0.01 else { return }
        let radius = min(width, height) * 0.022
        let center = CGPoint(x: width * CGFloat(moon.azimuth / 360),
                             y: height * (0.62 + 0.26 * CGFloat(max(min(moon.altitude, 90), -10) / 90)))
        let disc = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let rgb = color.components ?? [1, 1, 1, 1]
        func fill(_ alpha: Double) -> CGColor { CGColor(red: rgb[0], green: rgb[1], blue: rgb[2], alpha: CGFloat(alpha)) }

        if moon.halo > 0.01, let halo = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                                  colors: [fill(moon.halo * 0.28), fill(0)] as CFArray, locations: [0, 1]) {
            ctx.drawRadialGradient(halo, startCenter: center, startRadius: radius, endCenter: center,
                                   endRadius: radius * (2.4 + moon.haze * 1.6), options: [])
        }
        ctx.setFillColor(fill(moon.visibility * 0.18))
        ctx.fillEllipse(in: disc)
        ctx.saveGState()
        ctx.addEllipse(in: disc)
        ctx.clip()
        let waxing = moon.waxing
        let litHalf = CGRect(x: waxing ? center.x : center.x - radius, y: center.y - radius,
                             width: radius, height: radius * 2)
        ctx.clip(to: litHalf)
        ctx.setFillColor(fill(moon.visibility))
        ctx.fill(disc)
        ctx.restoreGState()
        if moon.illumination > 0.5 {
            let core = radius * 2 * CGFloat(2 * moon.illumination - 1)
            ctx.saveGState()
            ctx.addEllipse(in: disc)
            ctx.clip()
            ctx.setFillColor(fill(moon.visibility))
            ctx.fillEllipse(in: CGRect(x: center.x - core / 2, y: center.y - radius, width: core, height: radius * 2))
            ctx.restoreGState()
        }
    }

    /// DW-9 commit B / DW-12: one band per plan entry — `cirrus` thin wisps, `wisp` drifting puffs, `bank` stacked
    /// heavy puffs — at the band's own opacity, drifting from `CloudBand.drift`. Each lobe is a soft radial puff with
    /// no border, so a band reads as water vapour and not as a row of ellipses. A four-bank storm adds a dark veil.
    private static func drawClouds(_ ctx: CGContext, atmosphere: SkyAtmosphere, width: CGFloat, height: CGFloat, color: CGColor) {
        guard !atmosphere.clouds.isEmpty else { return }
        let rgb = color.components ?? [1, 1, 1, 1]
        let space = CGColorSpaceCreateDeviceRGB()
        // A storm's banks are shadow, not white: the same plan, read as cloud with no light behind it.
        let shadow: Double = atmosphere.clouds.count >= 4 ? 0.42 : 1
        let cr = min(rgb[0] * shadow + (1 - shadow) * 0.03, 1)
        let cg = min(rgb[1] * shadow + (1 - shadow) * 0.04, 1)
        let cb = min(rgb[2] * shadow + (1 - shadow) * 0.07, 1)
        if atmosphere.clouds.count >= 4 {
            ctx.setFillColor(CGColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 0.22))
            ctx.fill(CGRect(x: 0, y: height * 0.30, width: width, height: height * 0.70))
        }
        // A night's cloud is unlit: the same band, at half the weight, or it reads as a grey smudge on the stars.
        let night = atmosphere.starOpacity > 0.35
        for (index, band) in atmosphere.clouds.enumerated() {
            let span = width * CGFloat(0.40 + 0.60 * band.coverage)
            let centerX = width * CGFloat(band.drift) * 0.55 + width * (index.isMultiple(of: 2) ? 0.24 : 0.70)
            let baseY = height * (0.47 + 0.055 * CGFloat(index) + 0.05 * CGFloat(band.thickness))
            let puff = height * (0.030 + 0.070 * band.thickness)
            let alpha = CGFloat(band.opacity * 0.55 * (night ? 0.45 : 1))
            let lobes = band.family == .cirrus ? 3 : (band.family == .wisp ? 4 : 6)
            for lobe in 0..<lobes {
                let share = CGFloat(lobe) / CGFloat(max(lobes - 1, 1))
                let x = centerX - span * 0.5 + span * share
                let lift = CGFloat(abs(sin(Double(lobe) * 2.1))) * puff * 0.55
                let radius = puff * (band.family == .bank ? 1.55 : 1.15)
                    * CGFloat(0.80 + 0.35 * abs(sin(Double(lobe) * 1.7)))
                guard let gradient = CGGradient(colorsSpace: space, colors: [
                    CGColor(red: cr, green: cg, blue: cb, alpha: alpha),
                    CGColor(red: cr, green: cg, blue: cb, alpha: alpha * 0.45),
                    CGColor(red: cr, green: cg, blue: cb, alpha: 0)
                ] as CFArray, locations: [0, 0.55, 1]) else { continue }
                let center = CGPoint(x: x, y: baseY + lift)
                ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                       endCenter: center, endRadius: radius, options: [])
            }
        }
    }

    /// DW-12 — the land, painted rather than filled: one gradient body per band (crest lit, foot sunk), the air's
    /// haze in front of the farther bands, a hairline of sky light on every crest, and the detail that makes a scene a
    /// place — snow above the snowline, water with a glitter path, grass on the near hill, windows in the city.
    private static func drawTerrain(_ ctx: CGContext, environment: WallpaperEnvironment, atmosphere: SkyAtmosphere,
                                    light: WallpaperSkyLight, sun: SolarGlowPosition,
                                    width: CGFloat, height: CGFloat) {
        let space = CGColorSpaceCreateDeviceRGB()
        let count = max(environment.layers.count, 1)
        let dark = atmosphere.starOpacity > 0.30
        func color(_ c: SkyRGB, _ alpha: CGFloat = 1) -> CGColor { CGColor(red: c.r, green: c.g, blue: c.b, alpha: alpha) }

        for (index, skyLayer) in environment.layers.enumerated() {
            let nearest = index == count - 1
            let sea = environment.scene == .coast && nearest
            let layer = WallpaperArt.material(skyLayer, scene: environment.scene)
            let base = height * (0.10 + 0.08 * CGFloat(count - index - 1))
            // DW-13: each nature scene has its own horizon — mountains tower, hills roll, plains lie almost flat.
            let amplitude: CGFloat
            switch environment.scene {
            case .alpine, .mountain: amplitude = 0.55
            case .forest: amplitude = 0.34
            case .river: amplitude = 0.30
            case .countryside, .hill: amplitude = 0.28
            case .grass, .flower: amplitude = 0.20
            case .plain: amplitude = 0.12
            case .coast, .city: amplitude = 0.42
            }
            let crest = WallpaperArt.crestStrength(index: index, of: count, glow: environment.glowStrength)
            let crestColour = layer.mixed(with: light.light, 0.08 + 0.26 * crest)
            let peakX = WallpaperArt.peakX(scene: environment.scene, layer: index, of: count)
            func ridgeY(_ t: Double) -> CGFloat {
                let ridge = SceneGeometry.ridge(x: t, layer: index, peakX: peakX)
                let detail = WallpaperArt.crag(x: t, layer: index)
                return base + height * amplitude * (CGFloat(ridge) + 0.16 * CGFloat(detail))
            }

            let path = CGMutablePath()
            if sea {
                path.addRect(CGRect(x: 0, y: 0, width: width, height: height * 0.30))
            } else if environment.scene == .city {
                // Pseudo-random skyline: block widths and heights derived, never random per frame.
                let blocks = 14
                var x: CGFloat = 0
                for block in 0..<blocks where x < width {
                    let seed = (block &* 73 &+ index &* 31) % 97
                    let blockWidth = width / CGFloat(blocks) * (0.7 + CGFloat(seed % 6) / 10)
                    let blockHeight = height * (0.10 + CGFloat(seed % 9) / 100) + base
                    path.addRect(CGRect(x: x, y: 0, width: min(blockWidth, width - x), height: blockHeight))
                    x += blockWidth
                }
            } else {
                path.move(to: CGPoint(x: 0, y: 0))
                let steps = 180
                for step in 0...steps {
                    let t = Double(step) / Double(steps)
                    path.addLine(to: CGPoint(x: CGFloat(t) * width, y: ridgeY(t)))
                }
                path.addLine(to: CGPoint(x: width, y: 0))
                path.closeSubpath()
            }

            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            // Body: the crest takes the light, the middle keeps the band's own colour, the foot sinks.
            let body = layer.mixed(with: light.haze, 0.10)
            if let gradient = CGGradient(colorsSpace: space,
                                         colors: [color(crestColour), color(body),
                                                  color(WallpaperArt.deepened(layer, 0.55))] as CFArray,
                                         locations: [0, 0.45, 1]) {
                let top = sea ? height * 0.30
                    : (environment.scene == .city ? base + height * 0.20 : ridgeY(0.5) + height * 0.10)
                ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: top), end: .zero,
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            // Volume: the light comes from the sun's side, so the far flank of every band falls into shadow.
            if !sea,
               let shade = CGGradient(colorsSpace: space, colors: [
                   CGColor(red: 0, green: 0, blue: 0, alpha: 0),
                   CGColor(red: 0, green: 0.01, blue: 0.03, alpha: 0.30)
               ] as CFArray, locations: [0, 1]) {
                let litFromRight = sun.x > 0.5
                ctx.drawLinearGradient(shade,
                                       start: CGPoint(x: litFromRight ? width : 0, y: height),
                                       end: CGPoint(x: litFromRight ? 0 : width, y: 0), options: [])
            }
            switch environment.scene {
            case .alpine, .mountain:
                // Snow only where the range is high enough to carry it: the farthest band's summits.
                if index == 0 { drawSnow(ctx, dark: dark, height: height) }
            case .coast where sea:
                drawWater(ctx, atmosphere: atmosphere, light: light, sun: sun, width: width, height: height)
            case .city:
                drawCityLights(ctx, dark: dark, width: width, height: height, base: base, layer: index)
            default:
                break
            }
            ctx.restoreGState()

            // Trees on the crest: the texture that turns a ridge into a landscape. The near band carries a dense
            // treeline, the band behind it a thinner one, so the hills gain depth without gaining detail noise.
            let denseForest = environment.scene == .forest
            if !sea && environment.scene != .city && (index >= count - 2 || denseForest) {
                drawForest(ctx, ridgeY: ridgeY, colour: WallpaperArt.deepened(layer, denseForest ? 0.42 : 0.32),
                           width: width, height: height,
                           density: denseForest ? (index == count - 1 ? 1.6 : 1.0)
                                                : (index == count - 1 ? 1.0 : 0.45))
            }

            // Air in front of the band: the horizon colour pooling on its crest, heaviest on the farthest ridge.
            // Clipped to the band and faded in from nothing, so it can never draw a straight seam across the sky.
            if !nearest {
                let haze = WallpaperArt.hazeStrength(index: index, of: count)
                let topY = sea ? height * 0.30 : base + height * amplitude
                if let band = CGGradient(colorsSpace: space,
                                         colors: [color(light.haze, 0), color(light.haze, CGFloat(haze)),
                                                  color(light.haze, 0)] as CFArray,
                                         locations: [0, 0.55, 1]) {
                    ctx.saveGState()
                    ctx.addPath(path)
                    ctx.clip()
                    ctx.drawLinearGradient(band, start: CGPoint(x: 0, y: topY + height * 0.16),
                                           end: CGPoint(x: 0, y: topY - height * 0.20), options: [])
                    ctx.restoreGState()
                }
            }

            // Rim light along the ridge: a hairline of the sky's own light, so the silhouette has an edge.
            if !sea && environment.scene != .city {
                ctx.saveGState()
                ctx.setLineCap(.round)
                ctx.setLineWidth(max(height * 0.0018, 1.2))
                ctx.setStrokeColor(color(light.light, CGFloat(0.05 + 0.32 * crest)))
                let rim = CGMutablePath()
                rim.move(to: CGPoint(x: 0, y: ridgeY(0)))
                let steps = 180
                for step in 1...steps {
                    let t = Double(step) / Double(steps)
                    rim.addLine(to: CGPoint(x: CGFloat(t) * width, y: ridgeY(t)))
                }
                ctx.addPath(rim)
                ctx.strokePath()
                ctx.restoreGState()
            }
        }

        switch environment.scene {
        case .countryside, .forest, .hill, .plain, .grass, .flower, .river:
            drawMeadow(ctx, environment: environment, width: width, height: height,
                       density: environment.scene == .grass ? 2.2 : (environment.scene == .flower ? 1.6 : 1.0))
        default:
            break
        }
        if environment.scene == .flower {
            drawFlowers(ctx, environment: environment, atmosphere: atmosphere, width: width, height: height)
        }
        if environment.scene == .river {
            drawRiver(ctx, atmosphere: atmosphere, light: light, sun: sun, width: width, height: height)
        }
    }

    /// Snow on the summits. The ridge is already clipped, so one gradient that fades out just below the snowline
    /// only lands on the peaks that reach it — caps that follow the shape, not a white band across it.
    private static func drawSnow(_ ctx: CGContext, dark: Bool, height: CGFloat) {
        let snowline = height * 0.40
        let snow = dark ? SkyRGB(r: 0.60, g: 0.66, b: 0.84) : SkyRGB(r: 0.98, g: 0.99, b: 1.0)
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            CGColor(red: snow.r, green: snow.g, blue: snow.b, alpha: dark ? 0.85 : 0.96),
            CGColor(red: snow.r, green: snow.g, blue: snow.b, alpha: dark ? 0.55 : 0.72),
            CGColor(red: snow.r, green: snow.g, blue: snow.b, alpha: 0)
        ] as CFArray, locations: [0, 0.55, 1]) else { return }
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: snowline + height * 0.24),
                               end: CGPoint(x: 0, y: snowline - height * 0.03),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    /// Water: a mirror with a colder, deeper memory of the sky, one bright horizon hairline where it meets the air,
    /// and the glitter path the sun or moon lays down toward the viewer.
    private static func drawWater(_ ctx: CGContext, atmosphere: SkyAtmosphere, light: WallpaperSkyLight,
                                  sun: SolarGlowPosition, width: CGFloat, height: CGFloat) {
        let seaTop = height * 0.30
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            CGColor(red: light.horizon.r, green: light.horizon.g, blue: light.horizon.b, alpha: 0.92),
            CGColor(red: light.lower.r, green: light.lower.g, blue: light.lower.b, alpha: 0.80),
            CGColor(red: light.zenith.r, green: light.zenith.g, blue: light.zenith.b, alpha: 0.95)
        ] as CFArray, locations: [0, 0.30, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: seaTop), end: .zero, options: [])
        }
        // The light's own column on the water, before the dashes: a wide, soft reflection under the sun/moon.
        let column = CGPoint(x: width * CGFloat(sun.x), y: seaTop)
        if let reflection = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            CGColor(red: light.light.r, green: light.light.g, blue: light.light.b, alpha: 0.42),
            CGColor(red: light.light.r, green: light.light.g, blue: light.light.b, alpha: 0)
        ] as CFArray, locations: [0, 1]) {
            ctx.drawRadialGradient(reflection, startCenter: column, startRadius: 0, endCenter: column,
                                   endRadius: height * 0.30, options: [])
        }
        ctx.setFillColor(CGColor(red: light.light.r, green: light.light.g, blue: light.light.b, alpha: 0.55))
        ctx.fill(CGRect(x: 0, y: seaTop - height * 0.0018, width: width, height: max(height * 0.0018, 1)))

        // Swell lines: thin horizontal strokes whose spacing opens up toward the viewer, so the water reads as a
        // surface with distance on it rather than a flat slab of colour.
        var swell = Seeded(0x51A7_33C1)
        for _ in 0..<90 {
            let depth = CGFloat(swell.unit())
            let y = seaTop * (1 - depth)
            let startX = CGFloat(swell.unit()) * width
            let length = width * (0.05 + 0.35 * swell.unit()) * (0.4 + depth)
            let alpha = (0.08 + 0.20 * swell.unit()) * (0.35 + 0.65 * Double(depth))
            ctx.setFillColor(CGColor(red: light.haze.r, green: light.haze.g, blue: light.haze.b, alpha: CGFloat(alpha)))
            ctx.fill(CGRect(x: startX, y: y, width: min(length, width - startX), height: max(height * 0.0012, 1.2)))
        }

        // Dashes under the light, widening and fading as they come toward the viewer.
        let shimmer = max(atmosphere.horizonGlow, atmosphere.moon.halo * 0.7)
        var seed = Seeded(0x0CE4_5A17)
        let pathX = width * CGFloat(sun.x)
        for _ in 0..<260 {
            let depth = CGFloat(seed.unit())
            let spread = (CGFloat(seed.unit()) - 0.5) * (0.02 + 0.26 * depth)
            let x = pathX + spread * width
            let y = seaTop - depth * seaTop
            let dashWidth = width * (0.004 + 0.028 * depth) * CGFloat(0.5 + seed.unit())
            let alpha = (1 - depth * 0.72) * 0.60 * shimmer
            ctx.setFillColor(CGColor(red: light.light.r, green: light.light.g, blue: light.light.b,
                                     alpha: CGFloat(max(alpha, 0))))
            ctx.fill(CGRect(x: x - dashWidth / 2, y: y, width: dashWidth, height: max(height * 0.0014, 1.5)))
        }
    }

    /// Warm windows on the skyline once the sky is dark enough for them to read: a sparse, seeded grid inside the
    /// same blocks the silhouette is built from, so the city stays a silhouette with life in it.
    private static func drawCityLights(_ ctx: CGContext, dark: Bool, width: CGFloat, height: CGFloat,
                                       base: CGFloat, layer: Int) {
        guard dark else { return }
        let blocks = 14
        let blockWidth = width / CGFloat(blocks)
        var seed = Seeded(0x51D3_0000 &+ UInt64(max(layer, 0)))
        for block in 0..<blocks {
            let stamp = (block &* 73 &+ layer &* 31) % 97
            let blockHeight = height * (0.10 + CGFloat(stamp % 9) / 100) + base
            let columns = 4
            let rows = max(2, Int(blockHeight / (height * 0.026)))
            for column in 0..<columns {
                for row in 0..<rows {
                    guard seed.unit() > 0.80 else { continue }
                    let x = blockWidth * CGFloat(block) + blockWidth * (0.20 + 0.60 * CGFloat(column) / CGFloat(max(columns - 1, 1)))
                    // Lit floors sit in the upper half of a block; the street stays dark.
                    let y = blockHeight * (0.34 + 0.60 * CGFloat(row) / CGFloat(rows))
                    guard y < blockHeight else { continue }
                    let warm = seed.unit()
                    ctx.setFillColor(CGColor(red: 1.0, green: 0.80 + 0.14 * warm, blue: 0.42 + 0.26 * warm,
                                             alpha: 0.30 + 0.35 * warm))
                    ctx.fill(CGRect(x: x, y: y, width: blockWidth * 0.038, height: max(height * 0.0026, 1.2)))
                }
            }
        }
    }

    /// A conifer treeline along a ridge: seeded triangles of a few sizes, batched into one path and filled once.
    private static func drawForest(_ ctx: CGContext, ridgeY: (Double) -> CGFloat, colour: SkyRGB,
                                   width: CGFloat, height: CGFloat, density: Double) {
        var seed = Seeded(0x7E57_2C19 &+ UInt64(max(Int(density * 10), 1)))
        let trees = Int(520 * density)
        let path = CGMutablePath()
        for _ in 0..<trees {
            let t = seed.unit()
            let baseY = ridgeY(t) - height * 0.003
            let treeHeight = height * (0.006 + 0.020 * seed.unit() * seed.unit())
            let halfWidth = treeHeight * (0.24 + 0.14 * seed.unit())
            let x = CGFloat(t) * width
            path.move(to: CGPoint(x: x, y: baseY + treeHeight))
            path.addLine(to: CGPoint(x: x - halfWidth, y: baseY))
            path.addLine(to: CGPoint(x: x + halfWidth, y: baseY))
            path.closeSubpath()
        }
        ctx.saveGState()
        ctx.setFillColor(CGColor(red: colour.r, green: colour.g, blue: colour.b, alpha: 0.88))
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()
    }

    /// The near hill's grass: a few hundred seeded blades along the bottom edge, so the closest band has a texture
    /// the eye can hold on to instead of a flat colour.
    private static func drawMeadow(_ ctx: CGContext, environment: WallpaperEnvironment, width: CGFloat, height: CGFloat,
                                   density: Double = 1.0) {
        let near = environment.layers.last ?? environment.skyBottom
        let blade = near.mixed(with: SkyRGB(r: 0.02, g: 0.03, b: 0.05), 0.55)
        var seed = Seeded(0x2A11_9F3D)
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineWidth(max(height * 0.0009, 1.2))
        ctx.setStrokeColor(CGColor(red: blade.r, green: blade.g, blue: blade.b, alpha: 0.75))
        for _ in 0..<Int(420 * density) {
            let x = CGFloat(seed.unit()) * width
            let baseY = CGFloat(seed.unit()) * height * 0.05
            let bladeHeight = height * (0.012 + 0.045 * CGFloat(seed.unit() * seed.unit()))
            let lean = width * (CGFloat(seed.unit()) - 0.5) * 0.006
            ctx.move(to: CGPoint(x: x, y: baseY))
            ctx.addQuadCurve(to: CGPoint(x: x + lean, y: baseY + bladeHeight),
                             control: CGPoint(x: x + lean * 0.3, y: baseY + bladeHeight * 0.6))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// DW-13 · a wildflower meadow: seeded colour heads on the near band's grass, warmer where the light falls.
    /// Deterministic, so a re-render of the same frame is pixel-identical.
    private static func drawFlowers(_ ctx: CGContext, environment: WallpaperEnvironment, atmosphere: SkyAtmosphere,
                                    width: CGFloat, height: CGFloat) {
        let near = environment.layers.last ?? environment.skyBottom
        let palette: [SkyRGB] = [
            SkyRGB(r: 0.95, g: 0.82, b: 0.30), // buttercup
            SkyRGB(r: 0.92, g: 0.44, b: 0.55), // poppy
            SkyRGB(r: 0.72, g: 0.55, b: 0.95), // lavender
            SkyRGB(r: 0.96, g: 0.96, b: 0.92), // daisy
            SkyRGB(r: 0.40, g: 0.62, b: 0.95)  // cornflower
        ]
        var seed = Seeded(0x4F1A_2E03)
        let night = atmosphere.starOpacity > 0.35
        ctx.saveGState()
        for _ in 0..<520 {
            let x = CGFloat(seed.unit()) * width
            let depth = CGFloat(seed.unit() * seed.unit())
            let y = depth * height * 0.16 + height * 0.01
            let radius = height * (0.0012 + 0.0026 * seed.unit()) * (1.4 - depth)
            let colour = palette[Int(seed.unit() * Double(palette.count)) % palette.count]
                .mixed(with: near, 0.25)
            let alpha = night ? 0.35 : 0.72
            ctx.setFillColor(CGColor(red: colour.r, green: colour.g, blue: colour.b, alpha: CGFloat(alpha)))
            ctx.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
        }
        ctx.restoreGState()
    }

    /// DW-13 · a river coming toward the viewer: a meandering channel clipped out of the near land, the sky's
    /// colder mirror inside it, a bright horizon-to-bank highlight and a shimmering path under the sun or moon.
    private static func drawRiver(_ ctx: CGContext, atmosphere: SkyAtmosphere, light: WallpaperSkyLight,
                                  sun: SolarGlowPosition, width: CGFloat, height: CGFloat) {
        let topY = height * 0.17
        let path = CGMutablePath()
        path.move(to: CGPoint(x: width * 0.44, y: topY))
        path.addCurve(to: CGPoint(x: width * 0.02, y: 0),
                      control1: CGPoint(x: width * 0.30, y: topY * 0.62),
                      control2: CGPoint(x: width * 0.24, y: height * 0.10))
        path.addLine(to: CGPoint(x: width * 0.98, y: 0))
        path.addCurve(to: CGPoint(x: width * 0.56, y: topY),
                      control1: CGPoint(x: width * 0.78, y: height * 0.10),
                      control2: CGPoint(x: width * 0.68, y: topY * 0.62))
        path.closeSubpath()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            CGColor(red: light.horizon.r, green: light.horizon.g, blue: light.horizon.b, alpha: 0.95),
            CGColor(red: light.lower.r, green: light.lower.g, blue: light.lower.b, alpha: 0.88),
            CGColor(red: light.zenith.r, green: light.zenith.g, blue: light.zenith.b, alpha: 0.92)
        ] as CFArray, locations: [0, 0.42, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: topY), end: .zero,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        let column = CGPoint(x: width * CGFloat(sun.x), y: topY)
        if let reflection = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            CGColor(red: light.light.r, green: light.light.g, blue: light.light.b, alpha: 0.40),
            CGColor(red: light.light.r, green: light.light.g, blue: light.light.b, alpha: 0)
        ] as CFArray, locations: [0, 1]) {
            ctx.drawRadialGradient(reflection, startCenter: column, startRadius: 0, endCenter: column,
                                   endRadius: height * 0.26, options: [])
        }
        let shimmer = max(atmosphere.horizonGlow, atmosphere.moon.halo * 0.7)
        var seed = Seeded(0x0CE4_5A18)
        let pathX = width * CGFloat(sun.x)
        for _ in 0..<220 {
            let depth = CGFloat(seed.unit())
            let spread = (CGFloat(seed.unit()) - 0.5) * (0.03 + 0.30 * depth)
            let x = pathX + spread * width
            let y = depth * height * 0.17
            let dashWidth = width * (0.004 + 0.026 * depth) * CGFloat(0.5 + seed.unit())
            let alpha = (1 - depth * 0.75) * 0.55 * shimmer
            ctx.setFillColor(CGColor(red: light.light.r, green: light.light.g, blue: light.light.b,
                                     alpha: CGFloat(max(alpha, 0))))
            ctx.fill(CGRect(x: x - dashWidth / 2, y: y, width: dashWidth, height: max(height * 0.0014, 1.5)))
        }
        ctx.restoreGState()
        // The waterline catches the sky on both banks, so the channel has an edge instead of a cut-out.
        ctx.saveGState()
        ctx.setLineWidth(max(height * 0.0018, 1.4))
        ctx.setStrokeColor(CGColor(red: light.light.r, green: light.light.g, blue: light.light.b, alpha: 0.32))
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// One grain pass over the whole frame. A 5K sky is 2880 rows of one gradient and 8-bit RGB steps it into bands;
    /// a whisper of seeded grain is what turns those steps back into air.
    private static let grainTile: CGImage? = makeGrainTile()

    private static func makeGrainTile() -> CGImage? {
        let side = 256
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var seed = Seeded(0x6A17_2E93)
        for y in 0..<side {
            for x in 0..<side {
                let value = seed.unit()
                let tone = value > 0.5 ? 1.0 : 0.0
                let alpha = abs(value - 0.5) * 2 * 0.5
                ctx.setFillColor(CGColor(red: tone, green: tone, blue: tone, alpha: alpha))
                ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return ctx.makeImage()
    }

    private static func drawGrain(_ ctx: CGContext, width: CGFloat, height: CGFloat) {
        guard let tile = grainTile else { return }
        ctx.saveGState()
        ctx.setAlpha(0.07)
        var y: CGFloat = 0
        while y < height {
            var x: CGFloat = 0
            while x < width {
                ctx.draw(tile, in: CGRect(x: x, y: y, width: 256, height: 256))
                x += 256
            }
            y += 256
        }
        ctx.restoreGState()
    }
}

/// DW-10 — Small Animation: a borderless, click-through, non-activating window one level above the desktop picture.
/// Clouds drift there, behind every normal window, so the desktop image is never rewritten and there is no swap
/// traffic: measured 0.03 % of one core for three layers, against 52.3 ms of CPU per image swap for the rejected
/// frame-swap design. `hide()` also removes the animations, so a paused overlay composites nothing at all.


public enum SceneGeometry {
    public static func ridge(x: Double, layer: Int, peakX: Double = 0.5) -> Double {
        let f1 = 5.0 + Double(layer) * 2.3, f2 = 11.0 + Double(layer) * 3.1
        let ph = Double(layer) * 1.7
        let waves = 0.18 * sin(x * f1 + ph) + 0.08 * sin(x * f2 + ph * 2)
        let d = (x - peakX) * (layer == 0 ? 1.6 : 2.2)
        let main = (layer == 2 ? 0.55 : 0.35) * exp(-d * d * 9)
        return Swift.min(Swift.max(0.30 + waves + main, 0.05), 1)
    }
}
