import AppKit
import AVKit
import SwiftUI
import WijetiCore

/// Compact, interactive desktop Music Dock window pinned to Bottom-Center by default (`44pt` up),
/// leaving the rest of the desktop completely click-through for Finder and community widgets.
@MainActor
final class MusicDockWindow {
    let displayID: String
    private let fallbackScreen: NSScreen
    private var currentScreen: NSScreen {
        NSScreen.screens.first { ScreenIdentity.uuid(for: $0) == displayID } ?? fallbackScreen
    }
    private let window: NSWindow
    private let hosting: NSHostingView<MusicDockCardView>

    private var currentSettings = DepthCompanionSettings()
    private var currentTrack: NowPlayingRichTrack?
    private var lastNonNilTrack: NowPlayingRichTrack?
    private var cachedArtworkData: Data?
    private var cachedArtworkImage: NSImage?
    private var dragStartFrame: CGRect?
    private var lastLoggedSignature = ""
    /// 1 = a full card height below the resting frame (just unlocked), 0 = landed.
    private var arrivalOffset: CGFloat = 0

    var onCommand: ((MediaRemoteCommand) -> Void)?
    var onSeek: ((Double) -> Void)?
    var onDragPositionEnded: ((CGPoint) -> Void)?

    init(screen: NSScreen, displayID: String) {
        self.fallbackScreen = screen
        self.displayID = displayID

        let initialRect = Self.targetFrame(
            on: screen,
            settings: DepthCompanionSettings(),
            theme: .frostedDark
        )
        window = NSWindow(
            contentRect: initialRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 2)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = false
        window.isMovable = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none

        hosting = NSHostingView(rootView: MusicDockCardView(
            track: nil,
            artworkImage: nil,
            theme: .frostedDark,
            isPinned: true,
            isPreviewSample: false,
            onCommand: { _ in },
            onSeek: { _ in },
            onDragDelta: { _ in },
            onDragEnd: {}
        ))
        hosting.frame = CGRect(origin: .zero, size: initialRect.size)
        hosting.autoresizingMask = [.width, .height]
        window.contentView = hosting
    }

    func update(settings: DepthCompanionSettings, liveTrack: NowPlayingRichTrack?) {
        currentSettings = settings
        if let liveTrack { lastNonNilTrack = liveTrack }

        guard settings.showMusicDock else {
            lastLoggedSignature = ""
            window.orderOut(nil)
            return
        }

        let displayTrack: NowPlayingRichTrack?
        let isPreviewSample: Bool

        if let liveTrack {
            displayTrack = liveTrack
            isPreviewSample = false
        } else if settings.previewMusicDockWhenIdle {
            displayTrack = Self.sampleTrack
            isPreviewSample = true
        } else {
            switch settings.musicDockIdleBehavior {
            case .autoHide:
                lastLoggedSignature = ""
                window.orderOut(nil)
                return
            case .minimalIdle:
                displayTrack = nil
                isPreviewSample = false
            case .keepLastTrack:
                if let last = lastNonNilTrack {
                    var pausedCopy = last
                    pausedCopy.snapshot.isPlaying = false
                    displayTrack = pausedCopy
                } else {
                    displayTrack = nil
                }
                isPreviewSample = false
            }
        }

        currentTrack = displayTrack
        if displayTrack?.artworkData != cachedArtworkData {
            cachedArtworkData = displayTrack?.artworkData
            cachedArtworkImage = cachedArtworkData.flatMap(NSImage.init(data:))
        }
        let target = Self.targetFrame(on: currentScreen, settings: settings, theme: settings.musicDockTheme)
        if dragStartFrame == nil {
            window.setFrame(target, display: true)
            // A refresh during the unlock reveal must not snap the dock to its landing spot.
            if arrivalOffset > 0 { applyArrivalOffset() }
        }
        hosting.rootView = MusicDockCardView(
            track: displayTrack,
            artworkImage: cachedArtworkImage,
            theme: settings.musicDockTheme,
            isPinned: settings.musicDockPinnedToReference,
            isPreviewSample: isPreviewSample,
            onCommand: { [weak self] cmd in self?.onCommand?(cmd) },
            onSeek: { [weak self] seconds in self?.onSeek?(seconds) },
            onDragDelta: { [weak self] translation in self?.handleDrag(translation) },
            onDragEnd: { [weak self] in self?.finishDrag() }
        )
        window.orderFrontRegardless()
        let sig = "\(window.windowNumber)|\(settings.musicDockTheme.rawValue)|\(settings.musicDockPinnedToReference)"
        if sig != lastLoggedSignature {
            lastLoggedSignature = sig
            NSLog("depth wallpaper: music dock window %d level %d theme %@ pinned %@ display %@",
                  window.windowNumber, window.level.rawValue,
                  settings.musicDockTheme.rawValue,
                  settings.musicDockPinnedToReference ? "yes" : "no",
                  displayID)
        }
    }

    var isVisible: Bool { window.isVisible }

    /// Dock bounding box in display-local top-left coordinates for `WidgetLayoutEditor` snapping.
    var dockFrameInDisplayTopLeft: CGRect? {
        guard window.isVisible else { return nil }
        let s = currentScreen.frame
        let f = window.frame
        return CGRect(
            x: f.minX - s.minX,
            y: s.maxY - f.maxY,
            width: f.width,
            height: f.height
        )
    }

    func teardown() {
        lastLoggedSignature = ""
        arrivalOffset = 0
        window.orderOut(nil)
    }

    /// Slides the dock up from one card height below its resting frame, for the unlock reveal.
    ///
    /// `fraction` 1 is the moment the shield lifts and 0 is landed. Moving the window rather than
    /// drawing an offset keeps the card's material, its shadow and its hit testing together.
    func setArrivalOffset(_ fraction: CGFloat) {
        arrivalOffset = min(max(fraction, 0), 1)
        applyArrivalOffset()
    }

    private func applyArrivalOffset() {
        let target = Self.targetFrame(
            on: currentScreen,
            settings: currentSettings,
            theme: currentSettings.musicDockTheme
        )
        guard arrivalOffset > 0 else {
            window.alphaValue = 1
            window.setFrame(target, display: false)
            return
        }
        // A hair of alpha as well as the slide: the dock should read as arriving, not as cropped.
        window.alphaValue = 1 - 0.55 * arrivalOffset
        window.setFrame(
            target.offsetBy(dx: 0, dy: -target.height * 0.75 * arrivalOffset),
            display: false
        )
    }

    private func handleDrag(_ translation: CGSize) {
        guard !currentSettings.musicDockPinnedToReference else { return }
        if dragStartFrame == nil { dragStartFrame = window.frame }
        guard let start = dragStartFrame else { return }
        let area = currentScreen.visibleFrame
        // SwiftUI DragGesture translation has +y downward; AppKit screen coordinates have +y upward.
        let nextX = min(max(start.minX + translation.width, area.minX + 12), area.maxX - start.width - 12)
        let nextY = min(max(start.minY - translation.height, area.minY + 12), area.maxY - start.height - 12)
        window.setFrameOrigin(CGPoint(x: nextX, y: nextY))
    }

    private func finishDrag() {
        guard let _ = dragStartFrame else { return }
        dragStartFrame = nil
        let area = currentScreen.visibleFrame
        let f = window.frame
        let normX = (f.midX - area.minX) / max(area.width, 1)
        let normY = (f.midY - area.minY) / max(area.height, 1)
        onDragPositionEnded?(CGPoint(x: min(max(normX, 0.05), 0.95), y: min(max(normY, 0.05), 0.95)))
    }

    private static func cardSize(on screen: NSScreen, theme: MusicDockTheme) -> CGSize {
        let width = min(440, screen.frame.width * 0.86)
        let height: CGFloat = theme == .vinylTurntable ? 148 : 118
        return CGSize(width: width, height: height)
    }

    private static func targetFrame(
        on screen: NSScreen,
        settings: DepthCompanionSettings,
        theme: MusicDockTheme
    ) -> CGRect {
        let size = cardSize(on: screen, theme: theme)
        let frame = screen.frame
        let visible = screen.visibleFrame
        if !settings.musicDockPinnedToReference, let custom = settings.musicDockCustomPosition {
            let cx = visible.minX + visible.width * min(max(custom.x, 0.05), 0.95)
            let cy = visible.minY + visible.height * min(max(custom.y, 0.05), 0.95)
            let x = min(max(cx - size.width / 2, visible.minX + 12), visible.maxX - size.width - 12)
            let y = min(max(cy - size.height / 2, visible.minY + 12), visible.maxY - size.height - 12)
            return CGRect(x: x, y: y, width: size.width, height: size.height)
        }
        // Pinned to reference hero position: bottom-center, 44pt above the bottom edge.
        let x = frame.midX - size.width / 2
        let y = max(frame.minY + 44, visible.minY + 18)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    private static let sampleTrack = NowPlayingRichTrack(
        snapshot: NowPlayingSnapshot(
            title: "Midnight Express",
            artist: "Fuji Soundcheck",
            album: "Depth Scenes",
            isPlaying: true,
            elapsed: 66,
            duration: 232
        ),
        artworkData: nil
    )
}

// MARK: - SwiftUI Card

private struct MusicDockCardView: View {
    let track: NowPlayingRichTrack?
    let artworkImage: NSImage?
    let theme: MusicDockTheme
    let isPinned: Bool
    let isPreviewSample: Bool
    let onCommand: (MediaRemoteCommand) -> Void
    let onSeek: (Double) -> Void
    let onDragDelta: (CGSize) -> Void
    let onDragEnd: () -> Void

    @State private var scrubFraction: Double?

    private var isLight: Bool { theme == .frostedLight }
    private var primaryText: Color { isLight ? .black.opacity(0.88) : .white.opacity(0.95) }
    private var secondaryText: Color { isLight ? .black.opacity(0.58) : .white.opacity(0.65) }
    private var borderStroke: Color { isLight ? .black.opacity(0.14) : .white.opacity(0.18) }

    var body: some View {
        Group {
            if theme == .vinylTurntable {
                vinylBody
            } else {
                frostedBody
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(borderStroke, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.28), radius: 22, x: 0, y: 10)
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    guard !isPinned else { return }
                    onDragDelta(value.translation)
                }
                .onEnded { _ in
                    guard !isPinned else { return }
                    onDragEnd()
                }
        )
    }

    private var frostedBody: some View {
        ZStack {
            VisualEffectView(
                material: isLight ? .underWindowBackground : .hudWindow,
                blendingMode: .behindWindow
            )
            (isLight ? Color.white.opacity(0.42) : Color(red: 28/255, green: 32/255, blue: 38/255).opacity(0.42))

            VStack(spacing: 10) {
                headerRow
                scrubRow
                transportRow
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private var vinylBody: some View {
        ZStack {
            LinearGradient(
                colors: [Color(white: 0.14), Color(white: 0.09)],
                startPoint: .top, endPoint: .bottom
            )
            HStack(spacing: 14) {
                VinylPlatterView(
                    artworkImage: artworkImage,
                    isPlaying: track?.snapshot.isPlaying ?? false
                )
                .frame(width: 96, height: 96)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track?.snapshot.title ?? "Nothing Playing")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.95))
                                .lineLimit(1)
                            Text(track?.snapshot.artist ?? (isPreviewSample ? "Preview Mode" : "Play Music or Spotify"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.white.opacity(0.62))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        EqualizerBarsView(isPlaying: track?.snapshot.isPlaying ?? false, color: .orange)
                    }
                    scrubRow
                    transportRow
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
    }

    private var headerRow: some View {
        HStack(spacing: 12) {
            artworkThumb
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(track?.snapshot.title ?? "Nothing Playing")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(primaryText)
                    .lineLimit(1)
                Text(track?.snapshot.artist ?? "Open Music, Spotify, or browser media")
                    .font(.system(size: 11.5))
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)
            EqualizerBarsView(isPlaying: track?.snapshot.isPlaying ?? false, color: primaryText.opacity(0.75))
        }
    }

    @ViewBuilder
    private var artworkThumb: some View {
        if let image = artworkImage {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            LinearGradient(
                colors: [Color(red: 0.24, green: 0.45, blue: 0.72), Color(red: 0.14, green: 0.18, blue: 0.28)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .overlay(
                Image(systemName: "music.note")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.82))
            )
        }
    }

    private var scrubRow: some View {
        let duration = max(track?.snapshot.duration ?? 0, 0)
        let rawElapsed = min(max(track?.snapshot.elapsed ?? 0, 0), duration > 0 ? duration : 0)
        let currentProgress = scrubFraction ?? (duration > 0 ? rawElapsed / duration : 0)
        let shownElapsed = duration > 0 ? duration * currentProgress : 0
        let remaining = max(0, duration - shownElapsed)

        return HStack(spacing: 8) {
            Text(duration > 0 ? Self.formatClock(shownElapsed) : "0:00")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(secondaryText)
                .frame(width: 32, alignment: .leading)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(primaryText.opacity(0.2))
                        .frame(height: 3.5)
                    Capsule()
                        .fill(primaryText.opacity(0.88))
                        .frame(width: max(0, geo.size.width * CGFloat(currentProgress)), height: 3.5)
                }
                .frame(height: 12)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard duration > 0 else { return }
                            scrubFraction = min(max(Double(value.location.x / max(geo.size.width, 1)), 0), 1)
                        }
                        .onEnded { value in
                            guard duration > 0 else { scrubFraction = nil; return }
                            let frac = min(max(Double(value.location.x / max(geo.size.width, 1)), 0), 1)
                            scrubFraction = nil
                            onSeek(duration * frac)
                        }
                )
            }
            .frame(height: 12)

            Text(duration > 0 ? "-\(Self.formatClock(remaining))" : "-0:00")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(secondaryText)
                .frame(width: 38, alignment: .trailing)
        }
    }

    private var transportRow: some View {
        HStack(spacing: 22) {
            Spacer(minLength: 0)
            Button { onCommand(.previousTrack) } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 15, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(primaryText)

            Button { onCommand(.togglePlayPause) } label: {
                Image(systemName: (track?.snapshot.isPlaying ?? false) ? "pause.fill" : "play.fill")
                    .font(.system(size: 19, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(primaryText)

            Button { onCommand(.nextTrack) } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 15, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(primaryText)

            Spacer(minLength: 0)

            AudioOutputPickerButton(tintColor: isLight ? .black : .white)
                .frame(width: 20, height: 20)
        }
    }

    private static func formatClock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct EqualizerBarsView: View {
    let isPlaying: Bool
    let color: Color

    private let heights: [CGFloat] = [0.45, 0.88, 0.62, 1.0, 0.52]

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.16, paused: !isPlaying)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate * 4.2
            HStack(alignment: .center, spacing: 2.2) {
                ForEach(heights.indices, id: \.self) { index in
                    let wave = isPlaying ? (0.4 + 0.6 * abs(sin(phase + Double(index) * 0.9))) : 0.28
                    Capsule()
                        .fill(color)
                        .frame(width: 2.2, height: max(4, 16 * Double(heights[index]) * wave))
                }
            }
            .frame(height: 16)
        }
    }
}

private struct VinylPlatterView: View {
    let artworkImage: NSImage?
    let isPlaying: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlaying)) { context in
            let degrees = isPlaying ? (context.date.timeIntervalSinceReferenceDate * 42).truncatingRemainder(dividingBy: 360) : 0
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(white: 0.18), Color(white: 0.05), Color(white: 0.16), Color(white: 0.06)],
                            center: .center, startRadius: 16, endRadius: 48
                        )
                    )
                Circle().strokeBorder(.white.opacity(0.14), lineWidth: 1)
                if let artworkImage {
                    Image(nsImage: artworkImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 38, height: 38)
                        .clipShape(Circle())
                } else {
                    Circle()
                        .fill(Color.orange.opacity(0.85))
                        .frame(width: 34, height: 34)
                }
                Circle()
                    .fill(Color(white: 0.12))
                    .frame(width: 7, height: 7)
            }
            .rotationEffect(.degrees(degrees))
        }
    }
}

private struct AudioOutputPickerButton: NSViewRepresentable {
    let tintColor: NSColor

    func makeNSView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.isRoutePickerButtonBordered = false
        picker.setRoutePickerButtonColor(tintColor, for: .normal)
        return picker
    }

    func updateNSView(_ nsView: AVRoutePickerView, context: Context) {
        nsView.setRoutePickerButtonColor(tintColor, for: .normal)
    }
}
