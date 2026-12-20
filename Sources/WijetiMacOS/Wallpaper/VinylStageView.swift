import AppKit
import SwiftUI
import WijetiCore

/// The composed Vinyl scene: room backdrop, deck, live label and sleeve, and the optional strip.
struct VinylStageView: View {
    let config: VinylSceneConfig
    let track: NowPlayingRichTrack?
    let artwork: NSImage?
    let sampledAt: Date
    let animating: Bool
    var bottomInset: CGFloat = 0
    /// When set, the scene draws as of this date instead of "now". Reference snapshots pin it
    /// so the same scene renders the same picture on every run.
    var frozenAt: Date? = nil
    /// Drags on the deck (scratch, arm cue). A preview without one gets a private, unused model.
    var interaction = VinylInteraction()

    /// Shared by the deck and the room glow: when the deck settles, the whole scene stops asking
    /// for frames, so a paused wallpaper paints one still image and nothing else.
    @StateObject private var activity = VinylSceneActivity()

    var body: some View {
        GeometryReader { geo in
            let deckWidth = min(geo.size.width * 0.64, 920) * config.clampedScale
            ZStack(alignment: .bottom) {
                backdrop(size: geo.size)
                VinylFilmGrade(variant: config.variant)
                VinylDeckView(
                    config: config,
                    track: track,
                    artwork: artwork,
                    sampledAt: sampledAt,
                    animating: animating,
                    frozenAt: frozenAt,
                    interaction: interaction,
                    activity: activity
                )
                .frame(width: deckWidth, height: deckWidth * 0.60)
                .padding(.bottom, max(10, bottomInset + 10))
                .shadow(
                    color: .black.opacity(0.55),
                    radius: 28,
                    x: 0,
                    y: 18
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func backdrop(size: CGSize) -> some View {
        if config.resolvedHidesBackground {
            Color.clear
        } else if let name = config.resolvedBackdropName,
                  let image = VinylBackdrop.image(named: name) {
            ZStack {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped()
                VinylRoomGlow(
                    variant: config.variant,
                    animating: animating,
                    settled: activity.settled,
                    frozenAt: frozenAt,
                    activity: activity
                )
            }
        } else {
            VinylFallbackRoom(variant: config.variant)
                .frame(width: size.width, height: size.height)
        }
    }
}

// MARK: - Bundled backdrop

enum VinylBackdrop {
    private static var cache: [String: NSImage] = [:]

    static func image(named name: String) -> NSImage? {
        if let hit = cache[name] { return hit }
        for url in candidateURLs(name) {
            if let image = NSImage(contentsOf: url) {
                cache[name] = image
                return image
            }
        }
        return nil
    }

    /// The bundle's copy first (the app ships `Resources/wallpapers/vinyl`), then the repository
    /// during a plain `swift run` — the same lookup the Depth catalogue uses.
    static func candidateURLs(_ name: String) -> [URL] {
        var urls: [URL] = []
        if let resources = Bundle.main.resourceURL {
            urls.append(resources.appendingPathComponent("wallpapers/vinyl/\(name).jpg"))
            urls.append(resources.appendingPathComponent("wallpapers/vinyl/\(name).png"))
        }
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Wallpaper
            .deletingLastPathComponent() // WijetiMacOS
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // repo root
        urls.append(sourceRoot.appendingPathComponent("wallpapers/vinyl/\(name).jpg"))
        urls.append(sourceRoot.appendingPathComponent("wallpapers/vinyl/\(name).png"))
        return urls
    }
}

// MARK: - Palette

struct VinylPalette {
    let plinthTop: Color
    let plinthBottom: Color
    let plinthEdge: Color
    let woodTop: Color
    let woodBottom: Color
    let metal: Color
    let accent: Color
    var primaryText: Color
    var secondaryText: Color

    init(variant: VinylSceneVariant, hidesBackground: Bool) {
        switch variant {
        case .afterHours:
            plinthTop = Color(red: 0.98, green: 0.92, blue: 0.82)
            plinthBottom = Color(red: 0.82, green: 0.68, blue: 0.50)
            plinthEdge = Color(red: 0.58, green: 0.46, blue: 0.34)
            woodTop = Color(red: 0.42, green: 0.26, blue: 0.16)
            woodBottom = Color(red: 0.18, green: 0.09, blue: 0.06)
            metal = Color(red: 0.82, green: 0.74, blue: 0.62)
            accent = Color(red: 0.98, green: 0.66, blue: 0.28)
            primaryText = Color.white.opacity(0.94)
            secondaryText = Color.white.opacity(0.62)
        case .listeningRoom:
            plinthTop = Color(red: 0.98, green: 0.94, blue: 0.85)
            plinthBottom = Color(red: 0.86, green: 0.78, blue: 0.63)
            plinthEdge = Color(red: 0.66, green: 0.58, blue: 0.45)
            woodTop = Color(red: 0.55, green: 0.36, blue: 0.20)
            woodBottom = Color(red: 0.30, green: 0.17, blue: 0.10)
            metal = Color(red: 0.84, green: 0.78, blue: 0.66)
            accent = Color(red: 0.85, green: 0.52, blue: 0.20)
            primaryText = Color.black.opacity(0.84)
            secondaryText = Color.black.opacity(0.55)
        case .turntableOnly:
            plinthTop = Color(red: 0.96, green: 0.95, blue: 0.92)
            plinthBottom = Color(red: 0.81, green: 0.79, blue: 0.74)
            plinthEdge = Color(red: 0.68, green: 0.66, blue: 0.62)
            woodTop = Color(red: 0.32, green: 0.25, blue: 0.21)
            woodBottom = Color(red: 0.15, green: 0.11, blue: 0.09)
            metal = Color(red: 0.84, green: 0.84, blue: 0.84)
            accent = Color(red: 0.22, green: 0.74, blue: 0.97)
            primaryText = Color.white.opacity(0.95)
            secondaryText = Color.white.opacity(0.65)
        }
        if hidesBackground, variant != .turntableOnly {
            primaryText = Color.white.opacity(0.95)
            secondaryText = Color.white.opacity(0.65)
        }
    }
}

// MARK: - Fallback room

/// Used when the generated backdrops are not on disk (a plain `swift test`, or a source run before
/// the assets exist). It is a colour study, not a photograph, but it keeps the deck readable.
struct VinylFallbackRoom: View {
    let variant: VinylSceneVariant

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .bottom) {
                LinearGradient(
                    colors: variant == .afterHours
                        ? [Color(red: 0.86, green: 0.62, blue: 0.44), Color(red: 0.62, green: 0.38, blue: 0.28)]
                        : [Color(red: 0.92, green: 0.91, blue: 0.88), Color(red: 0.72, green: 0.70, blue: 0.66)],
                    startPoint: .top, endPoint: .bottom
                )
                RadialGradient(
                    colors: variant == .afterHours
                        ? [Color(red: 1.0, green: 0.78, blue: 0.42).opacity(0.55), .clear]
                        : [Color.white.opacity(0.5), .clear],
                    center: UnitPoint(x: 0.82, y: 0.28),
                    startRadius: 0,
                    endRadius: size.width * 0.55
                )
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: variant == .afterHours
                                ? [Color(red: 0.40, green: 0.24, blue: 0.15), Color(red: 0.20, green: 0.11, blue: 0.07)]
                                : [Color(red: 0.75, green: 0.58, blue: 0.39), Color(red: 0.52, green: 0.37, blue: 0.23)],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
                    .frame(height: size.height * 0.34)
            }
        }
    }
}

/// Warm film grade: vignette, amber tint and fine grain so the photo and the deck share one light.
struct VinylFilmGrade: View {
    let variant: VinylSceneVariant
    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                Color(red: 1.0, green: 0.72, blue: 0.42).opacity(0.07).blendMode(.multiply)
                RadialGradient(
                    colors: [.clear, .black.opacity(0.38)],
                    center: .center,
                    startRadius: size.width * 0.28,
                    endRadius: size.width * 0.72
                )
                LinearGradient(colors: [.black.opacity(0.22), .clear, .clear, .black.opacity(0.42)], startPoint: .top, endPoint: .bottom)
                Canvas { ctx, s in
                    for i in 0..<900 {
                        let x = (sin(Double(i) * 12.9898) * 43758.5453).truncatingRemainder(dividingBy: 1)
                        let y = (sin(Double(i) * 78.233) * 12543.123).truncatingRemainder(dividingBy: 1)
                        let px = abs(x) * s.width
                        let py = abs(y) * s.height
                        ctx.fill(Path(CGRect(x: px, y: py, width: 1.1, height: 1.1)), with: .color(.white.opacity(0.035)))
                    }
                }
                .opacity(0.5)
            }
        }
        .allowsHitTesting(false)
    }
}

/// A slow amber bloom over the backdrop, so the lamp reads as lit rather than painted on.
struct VinylRoomGlow: View {
    let variant: VinylSceneVariant
    let animating: Bool
    var settled = false
    var frozenAt: Date? = nil
    var activity: VinylSceneActivity?

    /// The phase the glow rests at: sin(0) is 0, so the bloom sits at its mean brightness and the
    /// still frame keeps the colours the scene was designed around.
    private static let restPhase: Double = 0

    var body: some View {
        TimelineView(
            .animation(
                minimumInterval: 1.0 / 12.0,
                paused: !VinylFramePolicy.shouldDraw(animating: animating, settled: settled)
            )
        ) { context in
            let now = frozenAt ?? context.date
            let _ = activity?.glowFrame(at: now)
            let phase = (settled || frozenAt != nil)
                ? Self.restPhase
                : now.timeIntervalSinceReferenceDate * 0.35
            let sway = 0.035 * sin(phase)
            GeometryReader { geo in
                ZStack {
                    RadialGradient(
                        colors: [
                            (variant == .afterHours
                                ? Color(red: 1.0, green: 0.74, blue: 0.40)
                                : Color(red: 1.0, green: 0.97, blue: 0.90)).opacity(0.30 + sway),
                            .clear,
                        ],
                        center: UnitPoint(x: 0.875, y: 0.44),
                        startRadius: 0,
                        endRadius: geo.size.width * 0.30
                    )
                    .blendMode(.screen)
                    LinearGradient(
                        colors: [.black.opacity(0.30), .clear, .clear, .black.opacity(0.34)],
                        startPoint: .top, endPoint: .bottom
                    )
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Deck

struct VinylDeckView: View {
    let config: VinylSceneConfig
    let track: NowPlayingRichTrack?
    let artwork: NSImage?
    let sampledAt: Date
    let animating: Bool
    var frozenAt: Date? = nil
    /// Observed, not just held: the deck must re-evaluate its TimelineView the moment the scene
    /// settles, or the paused loop keeps asking for frames.
    @ObservedObject var interaction: VinylInteraction
    @ObservedObject var activity: VinylSceneActivity

    @StateObject private var motion = VinylMotionState()

    private var settled: Bool { activity.settled }
    private var isPlaying: Bool { track?.snapshot.isPlaying ?? false }

    /// Identity of the current track, so a skip or a new song can cue the arm onto the new groove.
    private var trackKey: String {
        guard let snapshot = track?.snapshot else { return "" }
        return "\(snapshot.title ?? "")|\(snapshot.artist ?? "")|\(snapshot.album ?? "")"
    }

    private var activityKey: String { "\(animating)-\(isPlaying)-\(interaction.revision)" }
    private var palette: VinylPalette {
        VinylPalette(variant: config.variant, hidesBackground: config.resolvedHidesBackground)
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let unit = size.width / 1000
            TimelineView(
                .animation(
                    minimumInterval: 1.0 / 30.0,
                    paused: !VinylFramePolicy.shouldDraw(animating: animating, settled: settled)
                )
            ) { context in
                let now = frozenAt ?? context.date
                let _ = activity.deckFrame(at: now)
                let progress = VinylTonearm.progress(
                    elapsed: track?.snapshot.elapsed,
                    duration: track?.snapshot.duration,
                    sampledAt: sampledAt,
                    now: now,
                    isPlaying: isPlaying
                )
                let angles = motion.render(progress: progress, at: now)
                // The user's hand sits on top of the automatic motion: scratched degrees add to
                // the platter angle, and a lifted arm blends away from the groove.
                let live = frozenAt == nil
                let lift = live ? interaction.resolvedLift(at: now) : 0
                let scratch = live ? interaction.resolvedScratch(at: now) : 0
                let platterAngle = angles.platter + scratch
                let armFraction = VinylScratch.armFraction(cued: lift, grooveFraction: angles.armFraction)

                ZStack(alignment: .topLeading) {
                    VinylDeckCanvas(
                        palette: palette,
                        artwork: artwork,
                        platterAngle: platterAngle,
                        armFraction: armFraction,
                        progress: progress,
                        isPlaying: isPlaying && animating
                    )

                    if config.showAlbumStand {
                        VinylAlbumSleeve(artwork: artwork, track: track, palette: palette)
                            .frame(width: size.width * 0.195, height: size.width * 0.195)
                            .rotation3DEffect(
                                .degrees(-9),
                                axis: (x: 0, y: 1, z: 0),
                                anchor: .leading,
                                perspective: 0.45
                            )
                            .rotationEffect(.degrees(-3))
                            .shadow(color: .black.opacity(0.45), radius: 14 * unit, x: 4 * unit, y: 10 * unit)
                            .offset(x: size.width * 0.030, y: size.height * 0.588)
                    }

                    if config.showNowPlayingStrip {
                        VinylNowPlayingStrip(
                            track: track,
                            progress: progress,
                            palette: palette
                        )
                        .frame(width: size.width * 0.36)
                        .offset(x: size.width * 0.335, y: size.height * 0.925)
                    }
                }
                .frame(width: size.width, height: size.height)
            }
        }
        .onAppear {
            motion.sync(isPlaying: isPlaying, animating: animating, at: motionSyncDate)
            activity.setSettled(false)
        }
        .onChange(of: isPlaying) { _, playing in
            motion.sync(isPlaying: playing, animating: animating, at: motionSyncDate)
            if playing { activity.setSettled(false) }
        }
        .onChange(of: trackKey) { old, _ in
            // A new song while playing: the arm lifts off the old groove before it settles onto
            // the new one. The first track is not a change; the arm is only starting its swing.
            guard !old.isEmpty, isPlaying else { return }
            motion.beginTrackChange(at: Date())
        }
        .onChange(of: interaction.revision) { _, _ in
            // A scratch or an arm lift on a settled scene must wake the loop, and the settle
            // timer in the task below restarts from this change.
            activity.setSettled(false)
        }
        .onChange(of: animating) { _, active in
            motion.sync(isPlaying: isPlaying, animating: active, at: Date())
            // A guard freezes the scene exactly, so nothing is left to draw. Coming back from a
            // guard only resumes the loop when playback is running; the task below decides.
            if !active { activity.setSettled(true) }
        }
        .task(id: activityKey) {
            // Keep drawing through the coast-down and the arm's swing home, then stop. The next
            // play, resize or guard change restarts the frames.
            guard animating else {
                activity.setSettled(true)
                return
            }
            activity.setSettled(false)
            guard !isPlaying else { return }
            try? await Task.sleep(nanoseconds: UInt64(VinylFramePolicy.settleDelay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            activity.setSettled(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    /// A reference snapshot anchors motion a moment before the frozen date, so a playing frame
    /// shows the platter already turning and the arm on the groove.
    private var motionSyncDate: Date {
        guard let frozenAt else { return Date() }
        return frozenAt.addingTimeInterval(-2.5)
    }

    private var accessibilityLabel: String {
        guard let snapshot = track?.snapshot, let title = snapshot.title else {
            return "Vinyl turntable, nothing playing"
        }
        let artist = snapshot.artist.map { ", \($0)" } ?? ""
        return "Vinyl turntable, \(title)\(artist), \(snapshot.isPlaying ? "playing" : "paused")"
    }
}

/// Plinth, platter and arm, drawn at a fixed 1000×620 unit and scaled by the frame.
private struct VinylDeckCanvas: View {
    let palette: VinylPalette
    let artwork: NSImage?
    let platterAngle: Double
    let armFraction: Double
    let progress: Double
    let isPlaying: Bool

    private let unitWidth: CGFloat = 1000
    private let unitHeight: CGFloat = 620

    // Deck geometry in unit space.
    private let plinth = CGRect(x: 252, y: 300, width: 632, height: 252)
    private let discCenter = CGPoint(x: 440, y: 398)
    private let discRadius: CGFloat = 138
    private let pivot = CGPoint(x: 830, y: 348)

    var body: some View {
        Canvas { context, size in
            let u = size.width / unitWidth
            let centre = CGPoint(x: discCenter.x * u, y: discCenter.y * u)
            let radius = discRadius * u
            let plinthRect = plinth.scaled(u)
            let woodRect = CGRect(x: 232, y: 528, width: 672, height: 88).scaled(u)
            drawContactShadow(context: &context, centre: CGPoint(x: 568 * u, y: 612 * u), u: u)
            let pivotPoint = CGPoint(x: pivot.x * u, y: pivot.y * u)

            drawWoodCase(context: &context, rect: woodRect, u: u)

            // Plinth, with a soft shadow onto the wood.
            context.drawLayer { layer in
                layer.addFilter(.shadow(color: .black.opacity(0.40), radius: 16 * u, x: 0, y: 10 * u))
                layer.fill(
                    Path(roundedRect: plinthRect, cornerRadius: 20 * u),
                    with: .linearGradient(
                        Gradient(colors: [palette.plinthTop, palette.plinthBottom]),
                        startPoint: CGPoint(x: 0, y: plinthRect.minY),
                        endPoint: CGPoint(x: 0, y: plinthRect.maxY)
                    )
                )
            }
            context.stroke(
                Path(roundedRect: plinthRect, cornerRadius: 20 * u),
                with: .color(palette.plinthEdge),
                lineWidth: max(1, 1.4 * u)
            )
            // Top surface inset, a thin line that reads as the deck's machined edge.
            context.stroke(
                Path(roundedRect: plinthRect.insetBy(dx: 13 * u, dy: 13 * u), cornerRadius: 14 * u),
                with: .color(.white.opacity(0.45)),
                lineWidth: max(0.8, 1.0 * u)
            )
            context.stroke(
                Path { path in
                    path.move(to: CGPoint(x: plinthRect.minX + 16 * u, y: plinthRect.maxY - 2.5 * u))
                    path.addLine(to: CGPoint(x: plinthRect.maxX - 16 * u, y: plinthRect.maxY - 2.5 * u))
                },
                with: .color(.black.opacity(0.16)),
                lineWidth: max(0.8, 1.2 * u)
            )
            // Plinth thickness and warm lamp pool on the right cheek.
            context.fill(
                Path(roundedRect: CGRect(x: plinthRect.minX, y: plinthRect.maxY - 10 * u, width: plinthRect.width, height: 10 * u), cornerRadius: 5 * u),
                with: .color(palette.plinthEdge.opacity(0.85))
            )
            context.blendMode = .screen
            context.fill(
                Path(roundedRect: plinthRect, cornerRadius: 20 * u),
                with: .radialGradient(
                    Gradient(colors: [Color(red: 1.0, green: 0.76, blue: 0.42).opacity(0.22), .clear]),
                    center: CGPoint(x: plinthRect.maxX - 70 * u, y: plinthRect.minY + 70 * u),
                    startRadius: 0,
                    endRadius: 260 * u
                )
            )
            context.blendMode = .normal

            // Record well.
            context.fill(
                Path(ellipseIn: discRect(centre: centre, radius: radius * 1.07)),
                with: .color(.black.opacity(0.22))
            )
            context.fill(
                Path(ellipseIn: discRect(centre: centre, radius: radius * 1.035)),
                with: .linearGradient(
                    Gradient(colors: [palette.metal, palette.metal.opacity(0.45)]),
                    startPoint: CGPoint(x: centre.x, y: centre.y - radius),
                    endPoint: CGPoint(x: centre.x, y: centre.y + radius)
                )
            )

            drawRecord(context: &context, centre: centre, radius: radius, u: u)
            drawTonearm(context: &context, centre: centre, radius: radius, pivot: pivotPoint, u: u)
            drawControls(context: &context, plinth: plinthRect, u: u)
        }
        .drawingGroup(opaque: false)
    }

    private func drawContactShadow(context: inout GraphicsContext, centre: CGPoint, u: CGFloat) {
        context.blendMode = .multiply
        context.fill(
            Path(ellipseIn: CGRect(x: centre.x - 320 * u, y: centre.y - 14 * u, width: 640 * u, height: 28 * u)),
            with: .radialGradient(
                Gradient(colors: [.black.opacity(0.55), .clear]),
                center: centre,
                startRadius: 0,
                endRadius: 320 * u
            )
        )
        context.blendMode = .normal
    }

    private func drawWoodCase(context: inout GraphicsContext, rect: CGRect, u: CGFloat) {
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: .black.opacity(0.55), radius: 20 * u, x: 0, y: 14 * u))
            layer.fill(
                Path(roundedRect: rect, cornerRadius: 14 * u),
                with: .linearGradient(
                    Gradient(colors: [palette.woodTop, palette.woodBottom]),
                    startPoint: CGPoint(x: 0, y: rect.minY),
                    endPoint: CGPoint(x: 0, y: rect.maxY)
                )
            )
        }
        // Grain: a few long, low-contrast strokes across the case.
        for index in 0..<7 {
            let y = rect.minY + rect.height * (CGFloat(index) + 0.6) / 7.6
            var grain = Path()
            grain.move(to: CGPoint(x: rect.minX + 8 * u, y: y))
            grain.addCurve(
                to: CGPoint(x: rect.maxX - 8 * u, y: y + 2 * u),
                control1: CGPoint(x: rect.midX - 60 * u, y: y - 5 * u),
                control2: CGPoint(x: rect.midX + 80 * u, y: y + 6 * u)
            )
            context.stroke(
                grain,
                with: .color(index.isMultiple(of: 2) ? .black.opacity(0.10) : .white.opacity(0.05)),
                lineWidth: max(0.6, 1.1 * u)
            )
        }
        // Album stand on the left, sitting on the same desk.
        var stand = Path()
        stand.move(to: CGPoint(x: 22 * u, y: 578 * u))
        stand.addLine(to: CGPoint(x: 236 * u, y: 578 * u))
        stand.addLine(to: CGPoint(x: 214 * u, y: 528 * u))
        stand.addLine(to: CGPoint(x: 52 * u, y: 528 * u))
        stand.closeSubpath()
        context.fill(
            stand,
            with: .linearGradient(
                Gradient(colors: [palette.woodTop, palette.woodBottom]),
                startPoint: CGPoint(x: 0, y: 528 * u),
                endPoint: CGPoint(x: 0, y: 578 * u)
            )
        )
        context.stroke(stand, with: .color(.black.opacity(0.30)), lineWidth: max(0.6, 1 * u))

        // A stack of sleeves on the right, as in the reference photograph.
        let stackBase = CGPoint(x: 760 * u, y: 566 * u)
        for index in 0..<4 {
            let inset = CGFloat(index) * 2.5 * u
            let lift = CGFloat(index) * 3 * u
            let sleeve = CGRect(
                x: stackBase.x - 92 * u + inset,
                y: stackBase.y - 18 * u - lift,
                width: 150 * u,
                height: 20 * u
            )
            context.fill(
                Path(roundedRect: sleeve, cornerRadius: 2 * u),
                with: .color(index.isMultiple(of: 2)
                    ? Color(white: Double(0.72 - Double(index) * 0.06))
                    : Color(white: Double(0.55 - Double(index) * 0.04)))
            )
            context.stroke(
                Path(roundedRect: sleeve, cornerRadius: 2 * u),
                with: .color(.black.opacity(0.22)),
                lineWidth: max(0.5, 0.8 * u)
            )
        }
    }

    private func drawRecord(context: inout GraphicsContext, centre: CGPoint, radius: CGFloat, u: CGFloat) {
        context.drawLayer { layer in
            layer.translateBy(x: centre.x, y: centre.y)
            layer.rotate(by: .degrees(platterAngle))
            layer.translateBy(x: -centre.x, y: -centre.y)

            layer.fill(
                Path(ellipseIn: discRect(centre: centre, radius: radius)),
                with: .radialGradient(
                    Gradient(colors: [
                        Color(white: 0.10), Color(white: 0.018),
                        Color(white: 0.055), Color(white: 0.012),
                    ]),
                    center: centre,
                    startRadius: radius * 0.2,
                    endRadius: radius
                )
            )
            // Track band and lead-in ring catch the lamp.
            layer.stroke(
                Path(ellipseIn: discRect(centre: centre, radius: radius * 0.62)),
                with: .color(Color(red: 1.0, green: 0.80, blue: 0.50).opacity(0.10)),
                lineWidth: radius * 0.10
            )

            // Micro-grooves.
            let grooveCount = 80
            for index in 0..<grooveCount {
                let fraction = CGFloat(index) / CGFloat(grooveCount)
                let ringRadius = radius * (0.30 + 0.675 * fraction)
                let alpha = 0.10 + 0.11 * Double(1 - fraction)
                layer.stroke(
                    Path(ellipseIn: discRect(centre: centre, radius: ringRadius)),
                    with: .color(.white.opacity(alpha)),
                    lineWidth: max(0.45, 0.55 * u)
                )
            }
            // Run-out area and the lead-out ring.
            layer.stroke(
                Path(ellipseIn: discRect(centre: centre, radius: radius * 0.315)),
                with: .color(.white.opacity(0.18)),
                lineWidth: max(0.7, 0.9 * u)
            )
            layer.stroke(
                Path(ellipseIn: discRect(centre: centre, radius: radius * 0.955)),
                with: .color(.white.opacity(0.12)),
                lineWidth: max(0.6, 0.8 * u)
            )

            // Live label.
            let labelRadius = radius * 0.31
            let label = discRect(centre: centre, radius: labelRadius)
            if let artwork {
                let resolved = layer.resolve(Image(nsImage: artwork))
                layer.drawLayer { artLayer in
                    artLayer.clip(to: Path(ellipseIn: label))
                    artLayer.draw(resolved, in: label)
                }
            } else {
                layer.fill(
                    Path(ellipseIn: label),
                    with: .radialGradient(
                        Gradient(colors: [
                            Color(red: 0.97, green: 0.93, blue: 0.84),
                            Color(red: 0.94, green: 0.83, blue: 0.63),
                            palette.accent.opacity(0.70),
                        ]),
                        center: centre,
                        startRadius: 0,
                        endRadius: labelRadius * 1.02
                    )
                )
                // Printed rings and type, so an idle label still reads as a record label.
                layer.stroke(
                    Path(ellipseIn: discRect(centre: centre, radius: labelRadius * 0.84)),
                    with: .color(Color(red: 0.38, green: 0.26, blue: 0.17).opacity(0.45)),
                    lineWidth: max(0.5, 0.7 * u)
                )
                let labelInk = Color(red: 0.30, green: 0.20, blue: 0.13)
                let brand = layer.resolve(
                    Text("WIJETI")
                        .font(.system(size: max(5, labelRadius * 0.30), weight: .bold))
                        .foregroundStyle(labelInk.opacity(0.78))
                )
                layer.draw(brand, at: CGPoint(x: centre.x, y: centre.y - labelRadius * 0.34))
                let speed = layer.resolve(
                    Text("33\u{2153} RPM")
                        .font(.system(size: max(4, labelRadius * 0.17), weight: .medium))
                        .foregroundStyle(labelInk.opacity(0.60))
                )
                layer.draw(speed, at: CGPoint(x: centre.x, y: centre.y + labelRadius * 0.44))
            }
            layer.stroke(
                Path(ellipseIn: label),
                with: .color(.white.opacity(0.22)),
                lineWidth: max(0.7, 0.9 * u)
            )
            // Printed band on the label. It turns with the record, so the spin is readable even
            // when the artwork is a plain, symmetric image.
            layer.drawLayer { bandLayer in
                bandLayer.addFilter(.shadow(color: .black.opacity(0.55), radius: 2 * u, x: 0, y: 1.2 * u))
                let bandText = bandLayer.resolve(
                    Text("WIJETI · 33⅓")
                        .font(.system(size: max(5, labelRadius * 0.235), weight: .semibold))
                        .foregroundStyle(Color(red: 0.98, green: 0.94, blue: 0.85).opacity(0.92))
                )
                bandLayer.draw(bandText, at: CGPoint(x: centre.x, y: centre.y + labelRadius * 0.60))
            }
            // Stamped matrix mark in the lead-out, a small asymmetry a real record carries.
            var matrix = Path()
            matrix.addArc(
                center: centre,
                radius: radius * 0.935,
                startAngle: .degrees(-74),
                endAngle: .degrees(-40),
                clockwise: false
            )
            layer.stroke(matrix, with: .color(.white.opacity(0.42)), lineWidth: max(0.9, 1.8 * u))
            let holeRadius = radius * 0.021
            layer.fill(
                Path(ellipseIn: discRect(centre: centre, radius: holeRadius)),
                with: .color(Color(white: 0.74))
            )
        }

        // Fixed specular sheen: the light does not rotate with the record.
        context.blendMode = .screen
        context.fill(
            Path(ellipseIn: discRect(centre: centre, radius: radius * 0.96)),
            with: .radialGradient(
                Gradient(colors: [.white.opacity(0.20), .white.opacity(0.04), .clear]),
                center: CGPoint(x: centre.x - radius * 0.38, y: centre.y - radius * 0.45),
                startRadius: 0,
                endRadius: radius * 1.1
            )
        )
        context.fill(
            Path(ellipseIn: CGRect(
                x: centre.x - radius * 0.10,
                y: centre.y - radius * 0.88,
                width: radius * 0.20,
                height: radius * 0.30
            )),
            with: .color(.white.opacity(0.13))
        )
        context.blendMode = .normal
    }

    private func drawTonearm(
        context: inout GraphicsContext,
        centre: CGPoint,
        radius: CGFloat,
        pivot: CGPoint,
        u: CGFloat
    ) {
        let bearing: CGFloat = 0.62
        let grooveRadius = radius * (0.90 - 0.42 * CGFloat(min(max(progress, 0), 1)))
        let groovePoint = CGPoint(
            x: centre.x + cos(bearing) * grooveRadius,
            y: centre.y + sin(bearing) * grooveRadius
        )
        let restPoint = CGPoint(x: 748 * u, y: 522 * u)
        let fraction = CGFloat(min(max(armFraction, 0), 1))
        let stylus = CGPoint(
            x: restPoint.x + (groovePoint.x - restPoint.x) * fraction,
            y: restPoint.y + (groovePoint.y - restPoint.y) * fraction
        )

        let dx = pivot.x - stylus.x
        let dy = pivot.y - stylus.y
        let length = max(1, sqrt(dx * dx + dy * dy))
        let dir = CGPoint(x: dx / length, y: dy / length)
        let back = CGPoint(x: pivot.x + dir.x * 62 * u, y: pivot.y + dir.y * 62 * u)

        // Shadow of the arm and cartridge on the plinth/record.
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: .black.opacity(0.40), radius: 3 * u, x: 0, y: 8 * u))
            var shadow = Path()
            shadow.move(to: back)
            shadow.addLine(to: stylus)
            layer.stroke(shadow, with: .color(.black.opacity(0.20)), lineWidth: 4 * u)
        }

        var tube = Path()
        tube.move(to: back)
        tube.addLine(to: stylus)
        context.stroke(tube, with: .color(Color(white: 0.20)), lineWidth: max(2.5, 8.2 * u))
        context.stroke(tube, with: .color(palette.metal), lineWidth: max(1.5, 5.2 * u))

        // Counterweight behind the bearing.
        context.stroke(
            Path { path in
                path.move(to: back)
                path.addLine(to: CGPoint(x: back.x + dir.x * 16 * u, y: back.y + dir.y * 16 * u))
            },
            with: .color(Color(white: 0.42)),
            lineWidth: max(1.2, 3.2 * u)
        )
        context.fill(
            Path(ellipseIn: discRect(centre: back, radius: 10.5 * u)),
            with: .linearGradient(
                Gradient(colors: [Color(white: 0.34), Color(white: 0.14)]),
                startPoint: CGPoint(x: back.x, y: back.y - 10.5 * u),
                endPoint: CGPoint(x: back.x, y: back.y + 10.5 * u)
            )
        )

        // Headshell, aligned with the arm.
        let perp = CGPoint(x: -dir.y, y: dir.x)
        let neck = CGPoint(x: stylus.x + dir.x * 12 * u, y: stylus.y + dir.y * 12 * u)
        var cartridge = Path()
        cartridge.move(to: CGPoint(x: neck.x + perp.x * 5.5 * u, y: neck.y + perp.y * 5.5 * u))
        cartridge.addLine(to: CGPoint(x: neck.x - perp.x * 5.5 * u, y: neck.y - perp.y * 5.5 * u))
        cartridge.addLine(to: CGPoint(x: stylus.x - dir.x * 24 * u - perp.x * 5.5 * u,
                                     y: stylus.y - dir.y * 24 * u - perp.y * 5.5 * u))
        cartridge.addLine(to: CGPoint(x: stylus.x - dir.x * 24 * u + perp.x * 5.5 * u,
                                     y: stylus.y - dir.y * 24 * u + perp.y * 5.5 * u))
        cartridge.closeSubpath()
        context.fill(
            cartridge,
            with: .color(Color(red: 0.31, green: 0.13, blue: 0.11))
        )
        context.stroke(cartridge, with: .color(.black.opacity(0.35)), lineWidth: max(0.5, 0.8 * u))
        context.fill(
            Path(ellipseIn: discRect(centre: stylus, radius: 1.9 * u)),
            with: .color(Color(white: 0.88))
        )

        // Bearing tower and cap.
        context.fill(
            Path(ellipseIn: discRect(centre: pivot, radius: 21 * u)),
            with: .linearGradient(
                Gradient(colors: [Color(white: 0.30), Color(white: 0.11)]),
                startPoint: CGPoint(x: pivot.x, y: pivot.y - 21 * u),
                endPoint: CGPoint(x: pivot.x, y: pivot.y + 21 * u)
            )
        )
        context.fill(
            Path(ellipseIn: discRect(centre: pivot, radius: 7 * u)),
            with: .color(Color(white: 0.64))
        )
    }

    private func drawControls(context: inout GraphicsContext, plinth: CGRect, u: CGFloat) {
        // Power lamp, speed selector and wordmark sit on the front cheeks.
        let power = CGPoint(x: plinth.maxX - 44 * u, y: plinth.maxY - 42 * u)
        context.fill(Path(ellipseIn: discRect(centre: power, radius: 10 * u)),
                     with: .color(palette.metal))
        context.stroke(Path(ellipseIn: discRect(centre: power, radius: 10 * u)),
                       with: .color(.black.opacity(0.20)), lineWidth: max(0.6, 0.8 * u))
        // Previous / next buttons. The touch overlay maps taps on these centres (and on the
        // power lamp) to the system media commands.
        drawTransportButton(
            context: &context,
            centre: CGPoint(x: plinth.maxX - 224 * u, y: plinth.maxY - 42 * u),
            pointsLeft: true,
            u: u
        )
        drawTransportButton(
            context: &context,
            centre: CGPoint(x: plinth.maxX - 184 * u, y: plinth.maxY - 42 * u),
            pointsLeft: false,
            u: u
        )
        context.fill(
            Path(ellipseIn: CGRect(
                x: plinth.minX + 28 * u,
                y: plinth.minY + 30 * u,
                width: 4.5 * u,
                height: 4.5 * u
            )),
            with: .color(palette.accent.opacity(isPlaying ? 0.95 : 0.45))
        )

        let speedLabels = ["33", "45"]
        for (index, label) in speedLabels.enumerated() {
            let centre = CGPoint(x: plinth.maxX - (150 - CGFloat(index) * 36) * u, y: plinth.maxY - 42 * u)
            let selected = index == 0
            context.fill(
                Path(ellipseIn: discRect(centre: centre, radius: 10 * u)),
                with: .color(selected ? palette.metal : palette.plinthBottom.opacity(0.85))
            )
            context.stroke(
                Path(ellipseIn: discRect(centre: centre, radius: 10 * u)),
                with: .color(.black.opacity(selected ? 0.24 : 0.14)),
                lineWidth: max(0.5, 0.7 * u)
            )
            let mark = context.resolve(
                Text(label)
                    .font(.system(size: max(4, 7 * u), weight: .semibold))
                    .foregroundStyle(Color.black.opacity(selected ? 0.62 : 0.30))
            )
            context.draw(mark, at: centre)
        }

        let wordmark = context.resolve(
            Text("WIJETI")
                .font(.system(size: max(5, 8 * u), weight: .semibold))
                .foregroundStyle(Color.black.opacity(0.34))
        )
        context.draw(wordmark, at: CGPoint(x: plinth.minX + 78 * u, y: plinth.maxY - 24 * u))
    }

    /// A small round skip button: a triangle and a stop bar, in the plinth's ink.
    private func drawTransportButton(
        context: inout GraphicsContext,
        centre: CGPoint,
        pointsLeft: Bool,
        u: CGFloat
    ) {
        let radius = 10 * u
        context.fill(Path(ellipseIn: discRect(centre: centre, radius: radius)),
                     with: .color(palette.metal))
        context.stroke(Path(ellipseIn: discRect(centre: centre, radius: radius)),
                       with: .color(.black.opacity(0.20)), lineWidth: max(0.6, 0.8 * u))
        let ink = Color.black.opacity(0.58)
        let direction: CGFloat = pointsLeft ? -1 : 1
        var triangle = Path()
        triangle.move(to: CGPoint(x: centre.x - 3.2 * u * direction, y: centre.y - 3.4 * u))
        triangle.addLine(to: CGPoint(x: centre.x - 3.2 * u * direction, y: centre.y + 3.4 * u))
        triangle.addLine(to: CGPoint(x: centre.x + 2.4 * u * direction, y: centre.y))
        triangle.closeSubpath()
        context.fill(triangle, with: .color(ink))
        let barX = centre.x + 3.4 * u * direction
        context.fill(
            Path(CGRect(x: barX - 0.8 * u, y: centre.y - 3.4 * u, width: 1.6 * u, height: 6.8 * u)),
            with: .color(ink)
        )
    }

    private func discRect(centre: CGPoint, radius: CGFloat) -> CGRect {
        CGRect(
            x: centre.x - radius,
            y: centre.y - radius,
            width: radius * 2,
            height: radius * 2
        )
    }
}

// MARK: - Sleeve

private struct VinylAlbumSleeve: View {
    let artwork: NSImage?
    let track: NowPlayingRichTrack?
    let palette: VinylPalette

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                // Card backing and the paper edge behind the cover.
                RoundedRectangle(cornerRadius: size.width * 0.02, style: .continuous)
                    .fill(Color(white: 0.94))
                    .offset(x: size.width * 0.025, y: size.height * 0.015)
                RoundedRectangle(cornerRadius: size.width * 0.02, style: .continuous)
                    .fill(Color(white: 0.84))
                    .offset(x: size.width * 0.04, y: size.height * 0.028)

                if let artwork {
                    Image(nsImage: artwork)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: size.width, height: size.height)
                        .clipShape(RoundedRectangle(cornerRadius: size.width * 0.02, style: .continuous))
                } else {
                    ZStack {
                        LinearGradient(
                            colors: [
                                Color(red: 0.55, green: 0.34, blue: 0.21),
                                Color(red: 0.30, green: 0.17, blue: 0.11),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Circle()
                            .strokeBorder(.white.opacity(0.12), lineWidth: size.width * 0.008)
                            .frame(width: size.width * 0.78, height: size.width * 0.78)
                            .offset(x: size.width * 0.16, y: -size.width * 0.10)
                        VStack(spacing: size.width * 0.025) {
                            Spacer()
                            Text(trackTitle)
                                .font(.system(size: size.width * 0.085, weight: .semibold, design: .serif))
                                .foregroundStyle(.white.opacity(0.90))
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .minimumScaleFactor(0.6)
                                .padding(.horizontal, size.width * 0.09)
                            Text(trackArtist)
                                .font(.system(size: size.width * 0.050, weight: .medium))
                                .tracking(size.width * 0.006)
                                .foregroundStyle(.white.opacity(0.66))
                                .lineLimit(1)
                                .padding(.horizontal, size.width * 0.09)
                            Spacer()
                            Text("WIJETI · 33⅓ RPM")
                                .font(.system(size: size.width * 0.045, weight: .semibold))
                                .tracking(size.width * 0.004)
                                .foregroundStyle(.white.opacity(0.55))
                                .padding(.bottom, size.width * 0.05)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: size.width * 0.02, style: .continuous))
                }

                RoundedRectangle(cornerRadius: size.width * 0.02, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: max(1, size.width * 0.004))

                // Warm light falling across the cover, so it belongs in the scene.
                LinearGradient(
                    colors: [.white.opacity(0.20), .clear, .black.opacity(0.12)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .clipShape(RoundedRectangle(cornerRadius: size.width * 0.02, style: .continuous))
                .blendMode(.overlay)
                Color(red: 1.0, green: 0.74, blue: 0.42).opacity(0.10)
                    .clipShape(RoundedRectangle(cornerRadius: size.width * 0.02, style: .continuous))
                    .blendMode(.multiply)

                // The wooden easel rail the sleeve leans on.
                RoundedRectangle(cornerRadius: size.width * 0.012, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [palette.woodTop, palette.woodBottom],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
                    .frame(width: size.width * 1.07, height: size.height * 0.075)
                    .overlay(
                        RoundedRectangle(cornerRadius: size.width * 0.012, style: .continuous)
                            .strokeBorder(Color.black.opacity(0.28), lineWidth: 0.8)
                    )
                    .shadow(color: .black.opacity(0.35), radius: size.width * 0.02, y: size.width * 0.01)
                    .offset(y: size.height * 0.500)
            }
        }
    }
}

private extension VinylAlbumSleeve {
    var trackTitle: String {
        let title = track?.snapshot.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? "Now Spinning" : title
    }

    var trackArtist: String {
        let artist = track?.snapshot.artist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return artist.isEmpty ? "Your music" : artist
    }
}

// MARK: - Now playing strip

private struct VinylNowPlayingStrip: View {
    let track: NowPlayingRichTrack?
    let progress: Double
    let palette: VinylPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(track?.snapshot.title ?? "Nothing playing")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(red: 1.0, green: 0.86, blue: 0.62))
                        .lineLimit(1)
                    Text(track?.snapshot.artist ?? "Play Music or Spotify")
                        .font(.system(size: 11))
                        .foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.50).opacity(0.72))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if let duration = track?.snapshot.duration, duration > 0 {
                    Text(Self.clock(duration * progress))
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(palette.secondaryText)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(palette.primaryText.opacity(0.16))
                        .frame(height: 2)
                    Capsule()
                        .fill(palette.primaryText.opacity(0.70))
                        .frame(width: max(0, geo.size.width * CGFloat(progress)), height: 2)
                }
                .frame(height: 2)
            }
            .frame(height: 2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(red: 0.10, green: 0.06, blue: 0.04).opacity(0.82))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color(red: 0.98, green: 0.72, blue: 0.36).opacity(0.35), lineWidth: 0.8))
        )
        .shadow(color: .black.opacity(0.45), radius: 6, y: 3)
    }

    private static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Scene activity

/// Shares one "the scene has settled" answer between the deck and the room glow, and counts the
/// frames each one actually asks for so the still state can be checked at runtime.
@MainActor
final class VinylSceneActivity: ObservableObject {
    @Published private(set) var settled = true

    private var deckFrames = 0
    private var glowFrames = 0
    private var settledAt = Date()
    /// SwiftUI re-evaluates a paused timeline when the view is invalidated. That is not a new
    /// frame: only a new tick date counts, so the numbers below mean what they say.
    private var lastDeckTick: Date?
    private var lastGlowTick: Date?

    func setSettled(_ value: Bool) {
        guard settled != value else { return }
        settled = value
        settledAt = Date()
        NSLog("vinyl scene: %@ (%d deck frames, %d glow frames)",
              value ? "settled, frames paused" : "drawing again",
              deckFrames, glowFrames)
    }

    /// A frame that arrives once the scene has settled is a defect: the timeline should be paused.
    private func noteFrameIfSettled(_ kind: String) {
        guard settled, Date().timeIntervalSince(settledAt) > 1 else { return }
        NSLog("vinyl scene: unexpected %@ frame while settled", kind)
    }

    /// One deck timeline frame. Logs rarely, so a running loop is visible in the log and a
    /// stopped loop is visibly absent.
    func deckFrame(at date: Date) {
        guard date != lastDeckTick else { return }
        lastDeckTick = date
        deckFrames += 1
        noteFrameIfSettled("deck")
        guard deckFrames.isMultiple(of: 300) else { return }
        NSLog("vinyl scene: deck frame %d settled=%@", deckFrames, settled ? "1" : "0")
    }

    func glowFrame(at date: Date) {
        guard date != lastGlowTick else { return }
        lastGlowTick = date
        glowFrames += 1
        noteFrameIfSettled("glow")
        guard glowFrames.isMultiple(of: 120) else { return }
        NSLog("vinyl scene: glow frame %d settled=%@", glowFrames, settled ? "1" : "0")
    }
}

// MARK: - Motion

/// Holds the platter's angle and the arm's swing across TimelineView frames.
///
/// The angle is analytic (see `VinylPlatter`), so missing a frame never changes the position. When
/// a guard freezes the surface the platter is re-anchored where it stopped, so resuming does not
/// jump forward by the time the display slept.
@MainActor
final class VinylMotionState: ObservableObject {
    @Published private(set) var engaged = false
    private var platter = VinylPlatter(
        degrees: 0,
        velocity: 0,
        targetVelocity: 0,
        anchorDate: Date()
    )
    private var armStartFraction: Double = 0
    private var armChangedAt = Date()
    private var lastRendered = Date()
    private var wasAnimating = false
    /// Set when the track changes while playing: the arm lifts to rest, then lowers onto the new
    /// groove. Cleared once the lift has finished.
    private var trackCueAt: Date?

    struct Angles {
        let platter: Double
        let armFraction: Double
    }

    /// Called from the drawing closure: returns the angles for this instant.
    func render(progress: Double, at date: Date) -> Angles {
        lastRendered = date
        var targetFraction: Double = engaged ? 1 : 0
        if let cueAt = trackCueAt {
            let liftEnd = cueAt.addingTimeInterval(VinylTonearm.swingDuration)
            if date < liftEnd {
                // Lifting away from the old groove.
                targetFraction = 0
            } else {
                // At rest: start the swing down onto the new groove from the rest position.
                trackCueAt = nil
                armStartFraction = 0
                armChangedAt = liftEnd
                targetFraction = engaged ? 1 : 0
            }
        }
        let fraction = min(max(date.timeIntervalSince(armChangedAt) / VinylTonearm.swingDuration, 0), 1)
        let armFraction = fraction >= 1
            ? targetFraction
            : VinylTonearm.eased(from: armStartFraction, to: targetFraction, fraction: fraction)
        return Angles(platter: platter.angle(at: date), armFraction: armFraction)
    }

    /// A new song started while playing: lift the arm off the record, then lower it.
    func beginTrackChange(at date: Date) {
        trackCueAt = date
        armStartFraction = currentArmFraction(at: date)
        armChangedAt = date
    }

    func sync(isPlaying: Bool, animating: Bool, at date: Date) {
        let spinning = isPlaying && animating
        let frozen = platter.angle(at: lastRendered)

        if !animating {
            // Freeze exactly: no coasting while the desktop is covered or the display is asleep.
            if platter.targetVelocity != 0 || platter.velocity != 0 {
                platter = VinylPlatter(
                    degrees: frozen, velocity: 0, targetVelocity: 0, anchorDate: lastRendered
                )
            }
        } else if !wasAnimating {
            // Resume from where it stopped, anchored now so the pause is not replayed.
            platter = VinylPlatter(
                degrees: frozen,
                velocity: 0,
                targetVelocity: spinning ? VinylPlatter.degreesPerSecond(rpm: 33.33) : 0,
                anchorDate: date
            )
        } else {
            platter.retarget(
                to: spinning ? VinylPlatter.degreesPerSecond(rpm: 33.33) : 0,
                at: date
            )
        }

        if spinning != engaged {
            armStartFraction = currentArmFraction(at: date)
            armChangedAt = date
            engaged = spinning
        }
        wasAnimating = animating
    }

    private func currentArmFraction(at date: Date) -> Double {
        let target: Double = engaged ? 1 : 0
        let fraction = min(max(date.timeIntervalSince(armChangedAt) / VinylTonearm.swingDuration, 0), 1)
        guard fraction < 1 else { return target }
        return VinylTonearm.eased(from: armStartFraction, to: target, fraction: fraction)
    }
}

private extension CGRect {
    func scaled(_ factor: CGFloat) -> CGRect {
        CGRect(x: minX * factor, y: minY * factor,
               width: width * factor, height: height * factor)
    }
}
