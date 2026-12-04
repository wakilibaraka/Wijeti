import AppKit
import ImageIO
import SwiftUI
import WijetiCore

// MARK: - Design tokens
//
// One small vocabulary shared by the Widget Library, Settings, onboarding, and the menu-bar
// surfaces. Values are deliberately few: system surfaces, one accent, three status tones and a
// neutral for everything that is merely structural. Everything is expressed as a semantic
// AppKit colour, so light/dark appearance, increased contrast and accent-colour changes are
// handled by the system rather than re-implemented here.

/// Shared spacing, radii and window minimums.
public enum AppMetrics {
    // KatiKati's Settings grid (`SettingsMetrics`) is the reference for these numbers: the two
    // apps sit side by side on the same desktop, so the same margins, card padding and radius are
    // what make Wijeti read as another KatiKati window rather than a second design language.
    /// Outer margin of a window's content (`SettingsMetrics.paneMargin`).
    public static let windowGutter: CGFloat = 28
    /// Margin between panes and between a pane's content and its heading.
    public static let paneGutter: CGFloat = 20
    /// Vertical rhythm between stacked sections (`SettingsMetrics.sectionSpacing`).
    public static let sectionSpacing: CGFloat = 20
    /// Inside a card: heading padding and gap between rows.
    public static let cardPadding: CGFloat = 14
    public static let cardHeaderSpacing: CGFloat = 10
    /// A card's corner radius: KatiKati draws `cardCornerRadius + 4` (`SettingsCard`).
    public static let cardRadius: CGFloat = 16
    public static let smallRadius: CGFloat = 10
    /// A card's neutral fill over its material, and its divider weight (`SettingsMetrics`).
    public static let cardFillOpacity: Double = 0.04
    public static let dividerOpacity: Double = 0.5


    /// Window minimums: small enough that a half-screen tile on a 1280-wide display still
    /// works, since every window keeps standard resizable chrome.
    public static let libraryMinimum = NSSize(width: 780, height: 520)
    public static let settingsMinimum = NSSize(width: 660, height: 480)
    public static let onboardingMinimum = NSSize(width: 560, height: 460)

    /// Below this library width the browser and the preview/management pane stop sharing the
    /// row and the pane takes over the content area instead.
    public static let librarySideBySideMinimum: CGFloat = 1000

    /// One gallery card at its narrowest (the grid's `adaptive(minimum:)`), plus the grid's own
    /// padding. The minimum window width must leave this much usable width so shrinking the
    /// window can never clip the last card column.
    public static let libraryCardMinimumWidth: CGFloat = 220
}

/// The semantic role of a badge or tinted label. A single accent plus three status tones keeps
/// colour meaningful instead of decorative.
enum AppTone {
    case neutral
    case accent
    case positive
    case warning
    case negative

    var color: Color {
        switch self {
        case .neutral: return Color(nsColor: .secondaryLabelColor)
        case .accent: return Color.accentColor
        case .positive:
            return Color(nsColor: NSColor(name: nil) { app in
                app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? NSColor(red: 0.22, green: 0.85, blue: 0.56, alpha: 1)
                    : NSColor(red: 0.06, green: 0.48, blue: 0.23, alpha: 1)
            })
        case .warning: return Color(nsColor: .systemOrange)
        case .negative: return Color(nsColor: .systemRed)
        }
    }

    /// Tinted fill behind a badge of this tone. Low enough to read as a tint in both
    /// appearances rather than as a colour block.
    var fill: Color { color.opacity(0.14) }
}

/// Semantic surfaces and strokes.
enum AppColor {
    /// The sheen a card carries at its top edge. Over a dark window 28 % white reads as glass;
    /// over a light one the same value bleaches the card into a flat white slab, so light gets a
    /// tenth of it.
    static func cardSheen(isDark: Bool) -> Color { Color.white.opacity(isDark ? 0.28 : 0.10) }
    /// The neutral wash over the material. Light needs a touch more so the card separates from a
    /// white window instead of disappearing into it.
    static func cardWash(isDark: Bool) -> Color { Color.primary.opacity(isDark ? 0.04 : 0.06) }
    /// The hairline a card wears when it is not selected (KatiKati: primary at 10 %; light leans
    /// stronger because a white card on white needs the edge).
    static func cardRim(isDark: Bool) -> Color { Color.primary.opacity(isDark ? 0.10 : 0.16) }
    /// The card's resting shadow: light cards need a little more to lift off the window.
    static func cardShadow(isDark: Bool, hovered: Bool) -> Color {
        .black.opacity(hovered ? (isDark ? 0.12 : 0.16) : (isDark ? 0.06 : 0.09))
    }
    /// The window's own background.
    static let windowSurface = Color(nsColor: .windowBackgroundColor)
    /// A slightly stronger stroke for the selected item.
    static let selectedBorder = Color.accentColor.opacity(0.85)
    /// A neutral chip/badge fill.
    static let chipFill = Color.secondary.opacity(0.12)

    /// Obsidian Bento dark-first surfaces and clean crisp light-mode surfaces.
    static func bentoCanvas(isDark: Bool) -> Color {
        isDark ? Color(red: 0.043, green: 0.051, blue: 0.067) : Color(red: 0.973, green: 0.976, blue: 0.984)
    }
    static func bentoRail(isDark: Bool) -> Color {
        isDark ? Color(red: 0.055, green: 0.063, blue: 0.086) : Color(red: 0.961, green: 0.965, blue: 0.973)
    }
    static func bentoCard(isDark: Bool) -> Color {
        isDark ? Color(red: 0.071, green: 0.082, blue: 0.110) : Color.white
    }
    static func bentoElevated(isDark: Bool) -> Color {
        isDark ? Color(red: 0.094, green: 0.110, blue: 0.149) : Color(red: 0.945, green: 0.953, blue: 0.969)
    }
    static func bentoPill(isDark: Bool) -> Color {
        isDark ? Color(red: 0.102, green: 0.118, blue: 0.157) : Color.black.opacity(0.055)
    }
    static func bentoStageWell(isDark: Bool) -> Color {
        isDark ? Color(red: 0.031, green: 0.039, blue: 0.055) : Color(red: 0.894, green: 0.910, blue: 0.937)
    }
    static func bentoHairline(isDark: Bool) -> Color {
        isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.09)
    }
    static func bentoHairlineStrong(isDark: Bool) -> Color {
        isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.15)
    }
    static let skyAccent = Color(red: 0.220, green: 0.741, blue: 0.973)
    static let mintAccent = Color(red: 0.220, green: 0.859, blue: 0.678)
    static func mintText(isDark: Bool) -> Color {
        isDark ? mintAccent : Color(red: 0.05, green: 0.48, blue: 0.34)
    }
    static func skyText(isDark: Bool) -> Color {
        isDark ? skyAccent : Color(red: 0.01, green: 0.45, blue: 0.74)
    }
}

/// Restrained gradients, used only for branded moments (the onboarding hero). Never behind
/// functional controls or as a window wallpaper.
enum AppGradient {
    /// KatiKati's default card palette is its two-colour "Aurora Glow" ramp (mint → sky), so the
    /// one branded gradient here uses the same hues instead of a single-accent ramp: the two
    /// windows' accents then read as one family.
    static var brand: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.22, green: 0.86, blue: 0.68).opacity(0.92),
                Color(red: 0.30, green: 0.66, blue: 0.96).opacity(0.55)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

// MARK: - Window content hosting

/// Pins SwiftUI's hosting view to its window's content view.
///
/// `NSHostingController`'s navigation-split host reports a fixed intrinsic height (measured at
/// 787pt here, whatever the window size) and AppKit then centres it inside the content view.
/// Every window shorter than that had the top of its layout pushed above the window — the pane
/// heading and the sidebar search field ended up out of sight behind the toolbar, and making the
/// window shorter only increased the offset. Constraining the host to the content view leaves the
/// window's own size as the only thing that decides the layout.
///
/// Call this once, after the window's initial content size has been set.
@MainActor
public func pinHostingViewToWindowContent(_ window: NSWindow) {
    guard let content = window.contentView, let host = content.subviews.first else { return }
    // Frame-based rather than constraint-based on purpose: activating constraints on SwiftUI's
    // platform-view host trips an AppKit assertion inside the hosting view.
    host.autoresizingMask = [.width, .height]
    host.frame = content.bounds
}

/// An `NSHostingController` that keeps its platform host the size of the window.
///
/// Re-applied in `viewDidLayout`, not just once at setup: SwiftUI re-imposes its own height on
/// the host during a resize (measured at 787pt regardless of window size), and re-pinning before
/// the layout pass only meant SwiftUI overwrote it a moment later.
public final class FixedSizedHostingController<Content: View>: NSHostingController<Content> {
    public override var preferredContentSize: NSSize {
        get { super.preferredContentSize }
        set {} // The window's own size decides; SwiftUI must not resize its host.
    }

    public override func viewDidLayout() {
        super.viewDidLayout()
        guard let host = view.subviews.first else { return }
        if host.frame != view.bounds {
            host.frame = view.bounds
        }
    }
}

// MARK: - Shared surfaces

/// KatiKati's card, ported: a `ultraThinMaterial` pane, a 4 % neutral wash, a white sheen at the
/// top edge, a hairline rim and a soft shadow that lifts on hover. Tone and radius come from
/// `AppMetrics`, so every Wijeti card matches a KatiKati `SettingsCard`.
struct AppCardSurface: ViewModifier {
    var radius: CGFloat = AppMetrics.cardRadius
    var interactive: Bool = true
    var selected: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered = false

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            // One surface everywhere. The old material pane read as a grey legacy form next to
            // the Bento inspector and library cards, because the desktop showed through it.
            .background(shape.fill(AppColor.bentoCard(isDark: isDark)))
            .overlay {
                shape.strokeBorder(
                    selected
                        ? AnyShapeStyle(Color.accentColor)
                        : AnyShapeStyle(hovered
                            ? Color.white.opacity(isDark ? 0.35 : 0.55)
                            : AppColor.cardRim(isDark: isDark)),
                    lineWidth: selected ? 1.5 : 1
                )
            }
            .shadow(
                color: AppColor.cardShadow(isDark: isDark, hovered: hovered),
                radius: hovered ? 10 : 6,
                x: 0,
                y: hovered ? 3 : 2
            )
            .animation(.spring(response: 0.28, dampingFraction: 0.8), value: hovered)
            .onHover { hovered = interactive ? $0 : false }
    }
}

extension View {
    /// Paints the standard card. `interactive` adds the hover lift; a selected card wears the
    /// accent rim instead of the hairline, as KatiKati's chosen tiles do.
    func appCardSurface(
        radius: CGFloat = AppMetrics.cardRadius,
        interactive: Bool = true,
        selected: Bool = false
    ) -> some View {
        modifier(AppCardSurface(radius: radius, interactive: interactive, selected: selected))
    }

    func bentoCardSurface(
        radius: CGFloat = AppMetrics.cardRadius,
        selected: Bool = false
    ) -> some View {
        modifier(BentoCardSurface(radius: radius, selected: selected))
    }
}

/// Obsidian Bento card surface: `#12151C` in dark mode (adaptive system surface in light)
/// with crisp 1 px hairline and subtle elevation.
struct BentoCardSurface: ViewModifier {
    var radius: CGFloat = AppMetrics.cardRadius
    var selected: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(AppColor.bentoCard(isDark: isDark)))
            .overlay {
                shape.strokeBorder(
                    selected ? AppColor.skyAccent.opacity(0.85) : AppColor.bentoHairline(isDark: isDark),
                    lineWidth: selected ? 1.5 : 1
                )
            }
            .shadow(color: .black.opacity(isDark ? 0.28 : 0.07), radius: 10, x: 0, y: 4)
    }
}

/// A section heading in KatiKati's shape: a short accent capsule, then a 13.5 pt semibold label.
struct AppSectionTitle: View {
    let text: String
    var accent: Color = .accentColor

    var body: some View {
        HStack(spacing: 8) {
            Capsule(style: .continuous)
                .fill(accent)
                .frame(width: 4, height: 15)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color.primary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A small status or category pill. Replaces per-pane hand-tinted badges so every surface
/// speaks the same colour language.
struct AppStatusBadge: View {
    let text: String
    var tone: AppTone = .neutral
    var symbol: String?

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.caption2.weight(.bold))
            }
            Text(text)
                .font(.caption.weight(.medium))
        }
        .foregroundStyle(tone.color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(tone.fill))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// A flat category/source chip. Neutral by design: categories are structure, not status.
struct AppChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(AppColor.chipFill))
            .accessibilityLabel(text)
    }
}

/// A status pill for a permission row: `Granted`, `Not Determined`, `Denied`, or `Check in Settings`.
struct PermissionBadge: View {
    let status: PermissionStatus

    private var tone: AppTone {
        switch status {
        case .granted: return .positive
        case .denied: return .negative
        case .notDetermined: return .warning
        case .unknown: return .neutral
        }
    }

    private var symbol: String {
        switch status {
        case .granted: return "checkmark.circle.fill"
        case .denied: return "xmark.circle.fill"
        case .notDetermined: return "questionmark.circle.fill"
        case .unknown: return "gearshape.fill"
        }
    }

    var body: some View {
        AppStatusBadge(text: status.label, tone: tone, symbol: symbol)
            .accessibilityLabel("Status: \(status.label)")
    }
}

// MARK: - Search field

/// A native `NSSearchField`, so the sidebar's search behaves and renders like the one in System
/// Settings: focus ring, clear button, and the system's own metrics.
struct SidebarSearchField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String = "Search"

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = placeholder
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed(_:))
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text {
            field.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        @objc func changed(_ sender: NSSearchField) {
            text.wrappedValue = sender.stringValue
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}

// MARK: - Appearance of a pane heading

/// The standard look of a pane's heading block: title, one-line summary, and the shared
/// spacing every pane uses. Keeps the Settings panes and the Library header on one rhythm.
struct AppPaneHeading: View {
    let title: String
    var subtitle: String?
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.title2.weight(.semibold))
            if let subtitle {
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Thumbnail cache

final class ThumbnailCache {
    static let shared = ThumbnailCache()

    private let cache = NSCache<NSString, NSImage>()
    private let lock = NSLock()
    private var inFlight: [String: [@Sendable (NSImage?) -> Void]] = [:]

    private init() {
        cache.countLimit = 256
    }

    func cachedImage(for url: URL, maxPixelSize: CGFloat = 480) -> NSImage? {
        cache.object(forKey: Self.key(url: url, maxPixelSize: maxPixelSize) as NSString)
    }

    func cachedOrSyncDownscaled(url: URL, maxPixelSize: CGFloat = 640) -> NSImage? {
        let key = Self.key(url: url, maxPixelSize: maxPixelSize)
        if let hit = cache.object(forKey: key as NSString) {
            return hit
        }
        guard let image = Self.decodeThumbnail(at: url, maxPixelSize: maxPixelSize) else { return nil }
        cache.setObject(image, forKey: key as NSString)
        return image
    }

    func load(url: URL, maxPixelSize: CGFloat = 480, completion: @escaping @MainActor (NSImage?) -> Void) {
        let key = Self.key(url: url, maxPixelSize: maxPixelSize)
        if let hit = cache.object(forKey: key as NSString) {
            Task { @MainActor in completion(hit) }
            return
        }
        lock.lock()
        let alreadyRunning = inFlight[key] != nil
        inFlight[key, default: []].append { decoded in
            Task { @MainActor in completion(decoded) }
        }
        lock.unlock()
        guard !alreadyRunning else { return }

        DispatchQueue.global(qos: .userInitiated).async {
            let decoded = Self.decodeThumbnail(at: url, maxPixelSize: maxPixelSize)
            if let decoded {
                self.cache.setObject(decoded, forKey: key as NSString)
            }
            self.lock.lock()
            let callbacks = self.inFlight.removeValue(forKey: key) ?? []
            self.lock.unlock()
            for callback in callbacks {
                callback(decoded)
            }
        }
    }

    private static func key(url: URL, maxPixelSize: CGFloat) -> String {
        "\(url.path)#\(Int(maxPixelSize))"
    }

    private static func decodeThumbnail(at url: URL, maxPixelSize: CGFloat) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, Int(maxPixelSize)),
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}

struct CachedThumbnailView<Placeholder: View>: View {
    let url: URL?
    var maxPixelSize: CGFloat = 480
    @ViewBuilder var placeholder: () -> Placeholder
    @State private var image: NSImage?

    var body: some View {
        let resolved = image ?? url.flatMap {
            $0.isFileURL
                ? ThumbnailCache.shared.cachedOrSyncDownscaled(url: $0, maxPixelSize: maxPixelSize)
                : ThumbnailCache.shared.cachedImage(for: $0, maxPixelSize: maxPixelSize)
        }
        Group {
            if let resolved {
                Image(nsImage: resolved)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url, url.isFileURL else {
                image = nil
                return
            }
            if let hit = ThumbnailCache.shared.cachedImage(for: url, maxPixelSize: maxPixelSize) {
                image = hit
                return
            }
            image = nil
            await withCheckedContinuation { continuation in
                ThumbnailCache.shared.load(url: url, maxPixelSize: maxPixelSize) { loaded in
                    image = loaded
                    continuation.resume()
                }
            }
        }
    }
}

extension Color {
    /// Parses `#RRGGBB` or `RRGGBB` into `.sRGB`, returning `fallback` for malformed values.
    init(wijetiHex hex: String, fallback: Color = .clear) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else {
            self = fallback
            return
        }
        self.init(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: 1
        )
    }
}

// MARK: - Obsidian Bento Form Primitives

/// Capsule switch row for settings and inspector panels (replaces legacy macOS checkboxes).
struct BentoToggleRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    var disabled: Bool = false

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(disabled ? .tertiary : .primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: $isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.mini)
                .tint(AppColor.skyAccent)
                .disabled(disabled)
        }
    }
}

/// Continuous slider row with monospaced value badge.
struct BentoSliderRow: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(valueText)
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(AppColor.bentoPill(isDark: isDark)))
                    .overlay(Capsule().strokeBorder(AppColor.bentoHairline(isDark: isDark), lineWidth: 1))
            }
            Slider(
                value: Binding(
                    get: { value },
                    set: { next in
                        let snapped = step > 0 ? ((next / step).rounded() * step) : next
                        value = min(max(snapped, range.lowerBound), range.upperBound)
                    }
                ),
                in: range
            )
            .controlSize(.small)
            .tint(AppColor.skyAccent)
        }
    }
}

/// Compact pill segmented selector matching Obsidian Bento cards.
struct BentoPillPicker<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        HStack(spacing: 3) {
            ForEach(options, id: \.self) { option in
                let active = selection == option
                Button {
                    selection = option
                } label: {
                    Text(label(option))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(
                                active ? AppColor.skyAccent.opacity(isDark ? 0.22 : 0.16) : Color.clear
                            )
                        )
                        .foregroundStyle(active ? AppColor.skyText(isDark: isDark) : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(AppColor.bentoPill(isDark: isDark)))
        .overlay(Capsule().strokeBorder(AppColor.bentoHairline(isDark: isDark), lineWidth: 1))
    }
}

/// Compact rounded pill button for Bento cards.
struct BentoActionButton: View {
    let title: String
    var symbol: String? = nil
    var prominent: Bool = false
    var role: ButtonRole? = nil
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        let destructive = role == .destructive
        Button(role: role, action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.caption2.weight(.semibold))
                }
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(
                    prominent
                        ? AppColor.skyAccent
                        : (destructive ? Color.red.opacity(0.14) : AppColor.bentoPill(isDark: isDark))
                )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(
                    prominent
                        ? AppColor.skyAccent
                        : (destructive ? Color.red.opacity(0.35) : AppColor.bentoHairlineStrong(isDark: isDark)),
                    lineWidth: 1
                )
            )
            .foregroundStyle(
                prominent
                    ? Color(red: 0.03, green: 0.07, blue: 0.11)
                    : (destructive ? Color(nsColor: .systemRed) : Color.primary)
            )
        }
        .buttonStyle(.plain)
    }
}
