import AppKit
import QuartzCore
import SwiftUI
import WijetiCore

/// Desktop-level 3-layer compositor per display:
/// Layer 0 (Base Wallpaper) -> Layer 1 (Customizable Depth Clock) -> Layer 2 (Foreground Subject Mask).
///
/// Mirrors `VideoWallpaperSurface`'s window configuration so it sits cleanly behind desktop icons
/// and widgets, accepts zero mouse events, and joins all Spaces.
@MainActor
final class DepthWallpaperSurface {
    let displayID: String
    private let fallbackScreen: NSScreen
    private var currentScreen: NSScreen {
        NSScreen.screens.first { ScreenIdentity.uuid(for: $0) == displayID } ?? fallbackScreen
    }
    private let window: NSWindow
    private let container: NSView

    private var baseSlots: [ImageLayerView] = []
    private var activeBaseSlot = 0

    private let clockHost: NSHostingView<DepthClockCanvasView>

    private let maskContainer: NSView
    private var maskSlots: [ImageLayerView] = []
    private var activeMaskSlot = 0

    private var currentBasePath: String?
    private var currentMaskPath: String?
    private var currentClockTint: String?
    private var clockStyle: DepthClockStyle = .default
    private var clockFrame: CGRect?
    private var clockVisible = true
    private var scrubberMinutes: Int?
    private var lastLoggedSignature = ""
    private var loadGeneration = 0

    /// The foreground cutout must remain above the clock host in every state.
    var foregroundMaskIsAboveClock: Bool {
        guard let clockIndex = container.subviews.firstIndex(of: clockHost),
              let maskIndex = container.subviews.firstIndex(of: maskContainer) else { return false }
        return maskIndex > clockIndex
    }

    var displayedClockFrame: CGRect? { clockFrame }

    private final class ImageLayerView: NSView {
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.contentsGravity = .resizeAspectFill
            layer?.masksToBounds = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        func setImage(_ cgImage: CGImage?) {
            layer?.contents = cgImage
        }
    }

    init(screen: NSScreen, displayID: String) {
        self.fallbackScreen = screen
        self.displayID = displayID

        window = NSWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isMovable = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.setFrame(screen.frame, display: false)

        let bounds = CGRect(origin: .zero, size: screen.frame.size)
        container = NSView(frame: bounds)
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        container.layer?.masksToBounds = true
        window.contentView = container

        // Layer 0: Base Wallpaper (dual slots for 1.2s crossfade)
        baseSlots = [ImageLayerView(frame: bounds), ImageLayerView(frame: bounds)]
        for slot in baseSlots {
            slot.autoresizingMask = [.width, .height]
            slot.alphaValue = 0
            container.addSubview(slot)
        }

        // Layer 1: Customizable Depth Clock
        clockHost = NSHostingView(rootView: DepthClockCanvasView(
            style: .default,
            clockTint: nil,
            scrubberMinutes: nil,
            clockFrame: nil
        ))
        clockHost.frame = bounds
        clockHost.autoresizingMask = [.width, .height]
        container.addSubview(clockHost)

        // Layer 2: Foreground Subject Mask (dual slots in 1:1 lockstep with Layer 0)
        maskContainer = NSView(frame: bounds)
        maskContainer.wantsLayer = true
        maskContainer.autoresizingMask = [.width, .height]
        maskSlots = [ImageLayerView(frame: bounds), ImageLayerView(frame: bounds)]
        for slot in maskSlots {
            slot.autoresizingMask = [.width, .height]
            slot.alphaValue = 0
            maskContainer.addSubview(slot)
        }
        container.addSubview(maskContainer)
    }

    func show() {
        window.setFrame(currentScreen.frame, display: true)
        window.orderFrontRegardless()
        let sig = "\(window.windowNumber)|\(currentBasePath ?? "")|\(currentMaskPath ?? "")"
        if sig != lastLoggedSignature {
            lastLoggedSignature = sig
            NSLog("depth wallpaper: desktop window %d level %d frame %@ mask %@ display %@",
                  window.windowNumber, window.level.rawValue,
                  NSStringFromRect(window.frame),
                  currentMaskPath == nil ? "no" : "yes",
                  displayID)
        }
    }

    func present(
        baseURL: URL,
        maskURL: URL?,
        clockTint: String?,
        style: DepthClockStyle,
        scrubberMinutes: Int?,
        animated: Bool,
        slice: DisplaySlice? = nil,
        clockFrame: CGRect? = nil,
        showClock: Bool = true
    ) {
        self.clockStyle = style
        self.currentClockTint = clockTint
        self.clockFrame = clockFrame
        self.clockVisible = showClock
        self.scrubberMinutes = scrubberMinutes

        clockHost.rootView = DepthClockCanvasView(
            style: style,
            clockTint: clockTint,
            scrubberMinutes: scrubberMinutes,
            clockFrame: clockFrame
        )
        clockHost.isHidden = !showClock
        // The foreground mask stays above the clock host in every state, including after a resize.
        maskContainer.alphaValue = CGFloat(style.clampedOcclusionStrength)

        let basePath = baseURL.path
        let maskPath = maskURL?.path
        let imagesChanged = basePath != currentBasePath || maskPath != currentMaskPath
        // Geometry is applied on every present, not only when the picture changes: switching the
        // arrangement keeps the same files and only moves the crop.
        applyGeometry(slice)
        guard imagesChanged else { return }

        let shouldAnimate = animated && currentBasePath != nil
        currentBasePath = basePath
        currentMaskPath = maskPath
        loadGeneration += 1
        let generation = loadGeneration

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let baseImage = Self.loadCGImage(at: baseURL)
            let maskImage = maskURL.flatMap(Self.loadCGImage(at:))
            Task { @MainActor [weak self] in
                guard let self, self.loadGeneration == generation else { return }
                let duration: TimeInterval = shouldAnimate ? 1.2 : 0
                self.transitionSlot(.base, image: baseImage, duration: duration)
                self.transitionSlot(.mask, image: maskImage, duration: duration)
            }
        }
    }

    /// Crops this display's share of the scene, and mirrors it when the arrangement asks.
    ///
    /// `contentsRect` is a unit rectangle with a top-left origin while `DisplaySlice` works in
    /// AppKit's bottom-left global space, so the crop is converted rather than copied. Cloned and
    /// independent report a whole-display slice, which is the identity crop — the same code path
    /// covers all four arrangements.
    private func applyGeometry(_ slice: DisplaySlice?) {
        let rect: CGRect
        var flipped = false
        if let slice, slice.canvas.width > 0, slice.canvas.height > 0 {
            rect = CGRect(
                x: slice.slice.minX / slice.canvas.width,
                y: 1 - slice.slice.maxY / slice.canvas.height,
                width: slice.slice.width / slice.canvas.width,
                height: slice.slice.height / slice.canvas.height
            )
            flipped = slice.isFlipped
        } else {
            rect = CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        // A whole-display slice keeps the fill behaviour the surfaces have always had.
        let whole = abs(rect.width - 1) < 0.0001 && abs(rect.height - 1) < 0.0001
        for view in baseSlots + maskSlots {
            view.layer?.contentsGravity = whole ? .resizeAspectFill : .resize
            view.layer?.contentsRect = rect
            view.layer?.setAffineTransform(
                flipped
                    ? CGAffineTransform(translationX: view.bounds.width, y: 0).scaledBy(x: -1, y: 1)
                    : .identity
            )
        }
    }

    /// Lays the layer out `elapsed` seconds into an unlock reveal.
    ///
    /// Only the two things Wijeti owns here move: the clock rises into its resting place and the
    /// foreground mask arrives with it. At `totalDuration` every value is its resting one, so the
    /// same call both drives the animation and ends it.
    func setArrival(elapsed: Double, choreography: LockToDesktopChoreography) {
        let total = choreography.totalDuration
        let clock = choreography.clock.value(at: elapsed, total: total)
        let companions = choreography.companions.value(at: elapsed, total: total)
        clockHost.isHidden = !clockVisible
        clockHost.alphaValue = CGFloat(0.30 + 0.70 * clock)
        clockHost.layer?.transform = CATransform3DMakeTranslation(0, CGFloat((1 - clock) * 26), 0)
        maskContainer.alphaValue = CGFloat(clockStyle.clampedOcclusionStrength)
            * CGFloat(0.60 + 0.40 * companions)
    }

    /// Bounding rectangle of the Depth Clock in display-local top-left coordinates for snap guides.
    var clockFrameInDisplayTopLeft: CGRect {
        if let clockFrame { return clockFrame }
        let size = currentScreen.frame.size
        return DepthModuleLayout.clockFrame(
            canvas: NativeWidgetSize(width: size.width, height: size.height),
            style: clockStyle
        )
    }

    func teardown() {
        for slot in baseSlots { slot.setImage(nil) }
        for slot in maskSlots { slot.setImage(nil) }
        window.orderOut(nil)
    }

    private enum SlotKind {
        case base, mask
    }

    private func transitionSlot(
        _ kind: SlotKind,
        image: CGImage?,
        duration: TimeInterval
    ) {
        let slots = kind == .base ? baseSlots : maskSlots
        let currentIndex = kind == .base ? activeBaseSlot : activeMaskSlot
        guard slots.indices.contains(currentIndex) else { return }
        let outgoing = slots[currentIndex]
        let nextIndex = (currentIndex + 1) % slots.count
        if kind == .base {
            activeBaseSlot = nextIndex
        } else {
            activeMaskSlot = nextIndex
        }
        let incoming = slots[nextIndex]

        incoming.setImage(image)
        if duration > 0 {
            incoming.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                incoming.animator().alphaValue = image == nil ? 0 : 1
                outgoing.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    let currentSlots = kind == .base ? self.baseSlots : self.maskSlots
                    let activeIndex = kind == .base ? self.activeBaseSlot : self.activeMaskSlot
                    guard currentSlots.indices.contains(activeIndex),
                          outgoing !== currentSlots[activeIndex] else { return }
                    outgoing.setImage(nil)
                }
            }
        } else {
            incoming.alphaValue = image == nil ? 0 : 1
            outgoing.alphaValue = 0
            outgoing.setImage(nil)
        }
    }

    private nonisolated static func loadCGImage(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: true] as CFDictionary)
    }
}

// MARK: - Layer 1 Depth Clock SwiftUI View

struct DepthClockCanvasView: View {
    let style: DepthClockStyle
    let clockTint: String?
    let scrubberMinutes: Int?
    /// Saved clock module frame in display-local top-left coordinates. When present the glyphs
    /// are drawn inside this box, so moving or resizing the module moves the painted clock.
    let clockFrame: CGRect?

    init(style: DepthClockStyle, clockTint: String?, scrubberMinutes: Int?,
         clockFrame: CGRect? = nil) {
        self.style = style
        self.clockTint = clockTint
        self.scrubberMinutes = scrubberMinutes
        self.clockFrame = clockFrame
    }

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let displayText = formattedTime(for: context.date)
                let fontSize = proxy.size.width * CGFloat(style.clampedFontSizeVw / 100.0)
                let verticalOffset = proxy.size.height * CGFloat(style.clampedOffsetYPercent / 100.0)

                ZStack(alignment: .top) {
                    Color.clear
                    if let clockFrame {
                        let fitted = min(clockFrame.width / 2.7, clockFrame.height / 1.05)
                        clockText(displayText, fontSize: fitted)
                            .frame(width: clockFrame.width, height: clockFrame.height, alignment: .center)
                            .position(x: clockFrame.midX, y: clockFrame.midY)
                    } else {
                        clockText(displayText, fontSize: fontSize)
                            // One line, inside the screen: a wide font at 24 vw must not spill past
                            // the display edges or under whatever sits beside it.
                            .frame(maxWidth: proxy.size.width)
                            .padding(.top, max(24, proxy.size.height * 0.14 + verticalOffset))
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func clockText(_ displayText: String, fontSize: CGFloat) -> some View {
        Text(displayText)
            .font(resolvedFont(size: fontSize))
            .fontWidth(style.fontFamily == .condensedTall ? .condensed : .standard)
            .tracking(fontSize * CGFloat(style.trackingEm))
            .foregroundStyle(resolvedColor)
            .opacity(style.clampedOpacity)
            .shadow(color: .black.opacity(0.18), radius: 18, x: 0, y: 4)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }

    private var resolvedColor: Color {
        let hex = style.autoTint ? (clockTint ?? style.colorHex) : style.colorHex
        return Color(wijetiHex: hex, fallback: .white)
    }

    private func formattedTime(for date: Date) -> String {
        let minutes: Int
        if let scrubberMinutes {
            minutes = scrubberMinutes
        } else {
            let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
            minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        }
        return DepthWallpaperSettings.formattedClockTime(minutes: minutes, use24Hour: style.use24Hour)
    }

    private func resolvedFont(size: CGFloat) -> Font {
        let weight = Self.fontWeight(for: style.clampedFontWeight)
        switch style.fontFamily {
        case .sfProRounded:
            return .system(size: size, weight: weight, design: .rounded)
        case .sfProDisplay:
            return .system(size: size, weight: weight, design: .default)
        case .newYorkSerif:
            return .system(size: size, weight: weight, design: .serif)
        case .jetbrainsMono:
            return .system(size: size, weight: weight, design: .monospaced)
        case .condensedTall:
            return .system(size: size, weight: weight, design: .default)
        }
    }

    private static func fontWeight(for numeric: Int) -> Font.Weight {
        switch numeric {
        case ..<350: return .light
        case 350..<450: return .regular
        case 450..<550: return .medium
        case 550..<650: return .semibold
        case 650..<750: return .bold
        default: return .heavy
        }
    }
}
