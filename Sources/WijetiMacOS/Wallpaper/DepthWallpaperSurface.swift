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
    private let screen: NSScreen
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
    private var scrubberMinutes: Int?
    private var lastLoggedSignature = ""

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
        self.screen = screen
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
            scrubberMinutes: nil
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
        window.setFrame(screen.frame, display: true)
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
        slice: DisplaySlice? = nil
    ) {
        self.clockStyle = style
        self.currentClockTint = clockTint
        self.scrubberMinutes = scrubberMinutes

        clockHost.rootView = DepthClockCanvasView(
            style: style,
            clockTint: clockTint,
            scrubberMinutes: scrubberMinutes
        )
        maskContainer.alphaValue = CGFloat(style.clampedOcclusionStrength)

        let basePath = baseURL.path
        let maskPath = maskURL?.path
        let imagesChanged = basePath != currentBasePath || maskPath != currentMaskPath
        // Geometry is applied on every present, not only when the picture changes: switching the
        // arrangement keeps the same files and only moves the crop.
        applyGeometry(slice)
        guard imagesChanged else { return }

        let baseImage = Self.loadCGImage(at: baseURL)
        let maskImage = maskURL.flatMap(Self.loadCGImage(at:))

        let duration: TimeInterval = (animated && currentBasePath != nil) ? 1.2 : 0
        transitionSlot(slots: baseSlots, activeIndex: &activeBaseSlot, image: baseImage, duration: duration)
        transitionSlot(slots: maskSlots, activeIndex: &activeMaskSlot, image: maskImage, duration: duration)

        currentBasePath = basePath
        currentMaskPath = maskPath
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
            view.layer?.setAffineTransform(flipped ? CGAffineTransform(scaleX: -1, y: 1) : .identity)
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
        clockHost.alphaValue = CGFloat(0.30 + 0.70 * clock)
        clockHost.layer?.transform = CATransform3DMakeTranslation(0, CGFloat((1 - clock) * 26), 0)
        maskContainer.alphaValue = CGFloat(clockStyle.clampedOcclusionStrength)
            * CGFloat(0.60 + 0.40 * companions)
    }

    /// Bounding rectangle of the Depth Clock in display-local top-left coordinates for snap guides.
    var clockFrameInDisplayTopLeft: CGRect {
        let size = screen.frame.size
        let fontPoints = size.width * CGFloat(clockStyle.clampedFontSizeVw / 100.0)
        let boxWidth = min(size.width * 0.72, fontPoints * 3.1)
        let boxHeight = fontPoints * 1.05
        let centerX = size.width / 2
        let centerY = size.height * 0.28 + size.height * CGFloat(clockStyle.clampedOffsetYPercent / 100.0)
        return CGRect(
            x: centerX - boxWidth / 2,
            y: max(24, centerY - boxHeight / 2),
            width: boxWidth,
            height: boxHeight
        )
    }

    func teardown() {
        for slot in baseSlots { slot.setImage(nil) }
        for slot in maskSlots { slot.setImage(nil) }
        window.orderOut(nil)
    }

    private func transitionSlot(
        slots: [ImageLayerView],
        activeIndex: inout Int,
        image: CGImage?,
        duration: TimeInterval
    ) {
        let outgoing = slots[activeIndex]
        activeIndex = (activeIndex + 1) % slots.count
        let incoming = slots[activeIndex]

        incoming.setImage(image)
        if duration > 0 {
            incoming.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                incoming.animator().alphaValue = image == nil ? 0 : 1
                outgoing.animator().alphaValue = 0
            } completionHandler: {
                Task { @MainActor in outgoing.setImage(nil) }
            }
        } else {
            incoming.alphaValue = image == nil ? 0 : 1
            outgoing.alphaValue = 0
            outgoing.setImage(nil)
        }
    }

    private static func loadCGImage(at url: URL) -> CGImage? {
        guard let nsImage = NSImage(contentsOf: url) else { return nil }
        var rect = CGRect(origin: .zero, size: nsImage.size)
        return nsImage.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}

// MARK: - Layer 1 Depth Clock SwiftUI View

struct DepthClockCanvasView: View {
    let style: DepthClockStyle
    let clockTint: String?
    let scrubberMinutes: Int?

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let displayText = formattedTime(for: context.date)
                let fontSize = proxy.size.width * CGFloat(style.clampedFontSizeVw / 100.0)
                let verticalOffset = proxy.size.height * CGFloat(style.clampedOffsetYPercent / 100.0)

                ZStack(alignment: .top) {
                    Color.clear
                    Text(displayText)
                        .font(resolvedFont(size: fontSize))
                        .fontWidth(style.fontFamily == .condensedTall ? .condensed : .standard)
                        .tracking(fontSize * CGFloat(style.trackingEm))
                        .foregroundStyle(resolvedColor)
                        .opacity(style.clampedOpacity)
                        .shadow(color: .black.opacity(0.18), radius: 18, x: 0, y: 4)
                        .padding(.top, max(24, proxy.size.height * 0.14 + verticalOffset))
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var resolvedColor: Color {
        let hex = style.autoTint ? (clockTint ?? style.colorHex) : style.colorHex
        return Color(depthHex: hex)
    }

    private func formattedTime(for date: Date) -> String {
        let hour: Int
        let minute: Int
        if let scrubberMinutes {
            let m = ((scrubberMinutes % 1440) + 1440) % 1440
            hour = m / 60
            minute = m % 60
        } else {
            let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
            hour = comps.hour ?? 0
            minute = comps.minute ?? 0
        }
        if style.use24Hour {
            return String(format: "%02d:%02d", hour, minute)
        }
        let h12 = hour % 12 == 0 ? 12 : hour % 12
        return String(format: "%d:%02d", h12, minute)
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

extension Color {
    init(depthHex: String) {
        let cleaned = depthHex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
