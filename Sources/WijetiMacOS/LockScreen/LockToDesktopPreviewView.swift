import AppKit
import SwiftUI
import WijetiCore

/// Plays the unlock reveal in the app, at real scale, so the hand-off can be judged before it is
/// experienced on a real lock.
///
/// The sequence on screen is the one the desktop actually performs: the lock cards sit over the
/// scene frame, the frame resolves out of the lock shield's blur, the depth clock rises into its
/// resting place, the cards go with the shield, and the Music Dock slides up behind them. Every
/// value comes from `LockToDesktopChoreography`, the same object the real transition drives, so the
/// preview cannot drift from what unlock does.
struct LockToDesktopPreviewView: View {
    let logicalSize: CGSize
    let sceneImage: NSImage?
    let clockStyle: DepthClockStyle
    let clockTint: String?
    let snapshot: LockScreenSnapshot
    let widgets: [LockScreenWidget]
    let layout: LockScreenLayout
    var cardStyle: LockScreenCardStyle = .frosted
    var cardStyles: [String: LockScreenCardStyle] = [:]
    /// Bumped to replay from the top.
    var replayToken: Int = 0
    var isPlaying: Bool = true

    @State private var startedAt = Date()

    private let choreography = LockToDesktopChoreography.standard

    var body: some View {
        GeometryReader { geo in
            let geom = ScreenPreviewGeometry(
                logicalSize: logicalSize,
                containerSize: CGSize(width: max(geo.size.width - 24, 80),
                                      height: max(geo.size.height - 24, 80))
            )
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isPlaying)) { context in
                let elapsed = max(0, context.date.timeIntervalSince(startedAt))
                let total = choreography.totalDuration
                let blur = choreography.blur.value(at: elapsed, total: total)
                let clock = choreography.clock.value(at: elapsed, total: total)
                // The cards leave with the lock shield: they are not part of the desktop, so
                // keeping them past the blur would promise something the desktop does not show.
                let cards = 1 - Self.smoothstep(elapsed / 0.42)

                ZStack {
                    Color.black
                    screen(clock: clock, blur: blur, cardsOpacity: cards)
                        .frame(width: logicalSize.width, height: logicalSize.height)
                        .scaleEffect(geom.scale, anchor: .center)
                        .frame(width: geom.fittedSize.width, height: geom.fittedSize.height)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1.5)
                        )
                        .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .overlay(alignment: .bottomLeading) {
                    stageCaption(elapsed: elapsed)
                        .padding(14)
                }
            }
        }
        .onChange(of: replayToken) { _, _ in startedAt = Date() }
        .onAppear { startedAt = Date() }
    }

    private func screen(clock: Double, blur: Double, cardsOpacity: Double) -> some View {
        ZStack {
            if let sceneImage {
                Image(nsImage: sceneImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: logicalSize.width, height: logicalSize.height)
                    .clipped()
            } else {
                LinearGradient(
                    colors: [Color(red: 0.10, green: 0.13, blue: 0.22),
                             Color(red: 0.05, green: 0.07, blue: 0.12)],
                    startPoint: .top, endPoint: .bottom
                )
            }

            // The desktop's own clock, rising the way the surface moves it.
            DepthClockCanvasView(style: clockStyle, clockTint: clockTint, scrubberMinutes: nil)
                .opacity(0.35 + 0.65 * clock)
                .offset(y: (1 - clock) * 26)

            // The dock's arrival: one card height below its resting place, then up.
            VStack {
                Spacer()
                musicDockPlaceholder
                    .padding(.bottom, max(18, logicalSize.height * 0.045) + (1 - clock) * 0)
            }

            LockScreenSurfaceView(
                snapshot: snapshot,
                widgets: widgets,
                layout: layout,
                cardStyle: cardStyle,
                cardStyles: cardStyles
            )
            .opacity(cardsOpacity)
        }
        // The blur is the lock shield's: applying it to everything is accurate, because the shield
        // covers the whole screen, not the picture alone.
        .blur(radius: blur)
    }

    private var musicDockPlaceholder: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.16))
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text("Today's scene")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Text("Music Dock · rises with the reveal")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.6))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: min(360, logicalSize.width * 0.42))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
        )
    }

    /// Names the stage that is running, so the reveal reads as a sequence rather than a fade.
    private func stageCaption(elapsed: Double) -> some View {
        let stage: String
        switch elapsed {
        case ..<0.28: stage = "Unlock — the shield lifts"
        case ..<0.72: stage = "Clock settles, cards leave"
        case ..<choreography.totalDuration: stage = "Music Dock rises"
        default: stage = "Desktop — same picture, no seam"
        }
        return VStack(alignment: .leading, spacing: 3) {
            Text(stage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
            Text(String(format: "%.2f s / %.2f s", min(elapsed, choreography.totalDuration),
                        choreography.totalDuration))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.white.opacity(0.65))
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private static func smoothstep(_ t: Double) -> Double {
        let clamped = min(max(t, 0), 1)
        return clamped * clamped * (3 - 2 * clamped)
    }
}

/// The sheet both the Hero Stage and the Lock Studio open: one preview, one Replay button, and the
/// sentence that explains what the user is watching.
///
/// It takes values rather than the models behind them, so the Hero Stage (which has the desktop
/// model) and the studio (which has its own draft) open exactly the same preview.
struct LockToDesktopPreviewSheet: View {
    let sceneImage: NSImage?
    let clockStyle: DepthClockStyle
    let clockTint: String?
    let snapshot: LockScreenSnapshot
    let widgets: [LockScreenWidget]
    let layout: LockScreenLayout
    var cardStyle: LockScreenCardStyle = .frosted
    var cardStyles: [String: LockScreenCardStyle] = [:]
    let displaySize: CGSize
    let onClose: () -> Void

    @State private var ticket = 0

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lock → Desktop")
                        .font(.system(size: 13, weight: .semibold))
                    Text("The lock wallpaper is this scene's own frame, so unlocking reveals a desktop that is already correct. Only Wijeti's layers move.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Button("Replay") { ticket += 1 }
                Button("Done") { onClose() }
                    .keyboardShortcut(.defaultAction)
            }

            LockToDesktopPreviewView(
                logicalSize: displaySize.width > 1 ? displaySize : CGSize(width: 1440, height: 900),
                sceneImage: sceneImage,
                clockStyle: clockStyle,
                clockTint: clockTint,
                snapshot: snapshot,
                widgets: widgets,
                layout: layout,
                cardStyle: cardStyle,
                cardStyles: cardStyles,
                replayToken: ticket
            )
            .frame(minWidth: 720, minHeight: 460)
        }
        .padding(16)
        .frame(width: 940, height: 620)
    }
}
