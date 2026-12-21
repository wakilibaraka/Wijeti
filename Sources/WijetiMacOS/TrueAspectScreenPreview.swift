import AppKit
import SwiftUI
import WijetiCore

/// Live observer for `NSScreen.screens` frames & display parameters.
@MainActor
final class ScreenTopologyMonitor: ObservableObject {
    @Published private(set) var screens: [DisplayFrameInput] = []
    @Published var selectedDisplayID: String = ""

    private var observer: NSObjectProtocol?

    init() {
        refresh()
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func refresh() {
        let main = NSScreen.main ?? NSScreen.screens.first
        let mapped: [DisplayFrameInput] = NSScreen.screens.enumerated().map { idx, scr in
            let id = WallpaperEngine.displayUUID(for: scr) ?? "display-\(idx)"
            return DisplayFrameInput(
                id: id,
                name: scr.localizedName,
                frame: scr.frame,
                isPrimary: scr == main
            )
        }
        if mapped.isEmpty {
            screens = [
                DisplayFrameInput(
                    id: "builtin-fallback",
                    name: "Built-in Display",
                    frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                    isPrimary: true
                ),
            ]
        } else {
            screens = mapped
        }
        if selectedDisplayID.isEmpty || !screens.contains(where: { $0.id == selectedDisplayID }) {
            selectedDisplayID = screens.first(where: \.isPrimary)?.id ?? screens.first?.id ?? ""
        }
    }

    var activeLogicalSize: CGSize {
        if let chosen = screens.first(where: { $0.id == selectedDisplayID }) {
            return chosen.frame.size
        }
        return screens.first?.frame.size ?? CGSize(width: 1440, height: 900)
    }

    var activeDisplayName: String {
        screens.first(where: { $0.id == selectedDisplayID })?.name ?? "Built-in Display"
    }
}

/// Interactive widget proxy rendered at 1:1 logical coordinates inside Home's Virtual Screen Canvas.
struct CanvasWidgetItem: Identifiable, Equatable {
    let id: String
    let title: String
    let frame: CGRect
    let isHidden: Bool
}

/// True-aspect Virtual Screen Stage for Desktop (`4-Layer Depth` + `9:19` + `Music Dock` + Canvas Widgets).
struct DesktopVirtualScreenView: View {
    let logicalSize: CGSize
    @ObservedObject var desktop: DesktopPictureModel
    let installedCount: Int
    let calmDesktop: Bool
    let formattedTime: String
    var canvasWidgets: [CanvasWidgetItem] = []
    var editingCanvas: Bool = false
    var selectedCanvasWidgetID: String? = nil
    var onMoveCanvasWidget: ((String, CGRect) -> Void)? = nil
    var onSelectCanvasWidget: ((String) -> Void)? = nil
    var onSelectLayer: ((WidgetLibraryModel.StudioInspectorTab) -> Void)?
    var displayID: String? = nil

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        let phase = desktop.activeDepthPhase()
        let baseImg = phase.flatMap { desktop.resolveDepthAssetURL($0.baseUrl) }
            .flatMap { ThumbnailCache.shared.cachedOrSyncDownscaled(url: $0, maxPixelSize: 960) }
        let maskImg = phase?.foregroundMaskUrl.flatMap { desktop.resolveDepthAssetURL($0) }
            .flatMap { ThumbnailCache.shared.cachedOrSyncDownscaled(url: $0, maxPixelSize: 960) }

        GeometryReader { geo in
            let geom = ScreenPreviewGeometry(
                logicalSize: logicalSize,
                containerSize: CGSize(width: max(geo.size.width - 20, 40), height: max(geo.size.height - 20, 40))
            )

            ZStack {
                AppColor.bentoStageWell(isDark: isDark)

                virtualDesktopScreen(
                    baseImg: baseImg,
                    maskImg: maskImg,
                    clockTint: phase?.clockTint
                )
                .frame(width: logicalSize.width, height: logicalSize.height)
                .scaleEffect(geom.scale, anchor: .center)
                .frame(width: geom.fittedSize.width, height: geom.fittedSize.height)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isDark ? Color.white.opacity(0.22) : Color.black.opacity(0.16), lineWidth: 1.5)
                )
                .shadow(color: .black.opacity(isDark ? 0.6 : 0.22), radius: 18, y: 8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    @ViewBuilder
    private func virtualDesktopScreen(baseImg: NSImage?, maskImg: NSImage?, clockTint: String?) -> some View {
        let style = desktop.depth.clockStyle
        ZStack {
            // L0: Base Wallpaper
            if let baseImg {
                Image(nsImage: baseImg)
                    .resizable()
                    .scaledToFill()
                    .frame(width: logicalSize.width, height: logicalSize.height)
                    .clipped()
            } else {
                LinearGradient(
                    colors: [Color(red: 0.08, green: 0.14, blue: 0.24), Color(red: 0.04, green: 0.06, blue: 0.10)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

            // L1: Oversized 9:19 Depth Clock, drawn from the same module frame as the desktop.
            let clockColor = Color(wijetiHex: style.autoTint ? (clockTint ?? style.colorHex) : style.colorHex, fallback: .white)
            let moduleFrames = desktop.depthModuleFrames(for: logicalSize, displayID: displayID)

            if desktop.depth.companions.modules.clock, let clockFrame = moduleFrames[.clock] {
                let fontPoints = min(clockFrame.width / 2.7, clockFrame.height / 1.05)
                Text(formattedTime)
                    .font(resolvedClockFont(style: style, size: fontPoints))
                    .monospacedDigit()
                    .tracking(fontPoints * CGFloat(style.trackingEm))
                    .foregroundStyle(clockColor.opacity(style.clampedOpacity))
                    .shadow(color: .black.opacity(0.22), radius: 24, y: 8)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: clockFrame.width, height: clockFrame.height, alignment: .center)
                    .position(x: clockFrame.midX, y: clockFrame.midY)
                    .contentShape(Rectangle())
                    .onTapGesture { onSelectLayer?(.clock) }
            }

            // L2: Foreground Subject Cutout Mask
            if style.depthOcclusionEnabled, let maskImg {
                Image(nsImage: maskImg)
                    .resizable()
                    .scaledToFill()
                    .frame(width: logicalSize.width, height: logicalSize.height)
                    .clipped()
                    .opacity(style.clampedOcclusionStrength)
                    .allowsHitTesting(false)
            }

            // L3: independent Date, Weather, Battery, Calendar and Music modules.
            ZStack(alignment: .topLeading) {
                let modules = desktop.depth.companions.modules
                if modules.date, let frame = moduleFrames[.date] {
                    PreviewModuleBox(frame: frame, base: DepthModuleLayout.size(for: .date)) {
                        Text(Date().formatted(.dateTime.weekday(.abbreviated).day()))
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.32), radius: 6, x: 0, y: 1)
                    }
                }
                if modules.weather, let frame = moduleFrames[.weather] {
                    PreviewModuleBox(frame: frame, base: DepthModuleLayout.size(for: .weather)) {
                        HStack(spacing: 6) {
                            Image(systemName: "cloud.fill")
                            Text("6°")
                        }
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.32), radius: 6, x: 0, y: 1)
                    }
                }
                if modules.battery, let frame = moduleFrames[.battery] {
                    PreviewModuleBox(frame: frame, base: DepthModuleLayout.size(for: .battery)) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("MacBook · 78%")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                            Capsule()
                                .fill(Color.white.opacity(0.22))
                                .frame(width: 112, height: 5)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.9)).frame(width: 87, height: 5)
                                }
                        }
                        .foregroundStyle(.white)
                    }
                }
                if modules.calendar, let frame = moduleFrames[.calendar] {
                    PreviewModuleBox(frame: frame, base: CGSize(width: 150, height: 148)) {
                        calendarModulePreview(date: Date())
                    }
                }
                if modules.music, let frame = moduleFrames[.music] {
                    let baseHeight: CGFloat = desktop.depth.companions.musicDockTheme == .vinylTurntable ? 148 : 118
                    let scale = min(frame.width / 440, frame.height / baseHeight)
                    musicDockPreview(theme: desktop.depth.companions.musicDockTheme)
                        .frame(width: 440, height: baseHeight)
                        .scaleEffect(scale, anchor: .topLeading)
                        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
                        .offset(x: frame.minX, y: frame.minY)
                        .onTapGesture { onSelectLayer?(.dock) }
                }

                // L3b: Active Desktop Widgets rendered at 1:1 logical coordinates
                ForEach(canvasWidgets.filter { !$0.isHidden }) { item in
                    CanvasWidgetProxyView(
                        item: item,
                        boundsSize: logicalSize,
                        editing: editingCanvas,
                        selected: selectedCanvasWidgetID == item.id,
                        onSelect: { onSelectCanvasWidget?(item.id) },
                        onCommitFrame: { nextFrame in onMoveCanvasWidget?(item.id, nextFrame) }
                    )
                }
            }
            .frame(width: logicalSize.width, height: logicalSize.height)
            .opacity(calmDesktop ? 0.38 : 1.0)
            .animation(.easeInOut(duration: 0.2), value: calmDesktop)
        }
    }

    @ViewBuilder
    private func musicDockPreview(theme: MusicDockTheme) -> some View {
        let isLight = theme == .frostedLight
        HStack(spacing: 12) {
            Image(systemName: theme == .vinylTurntable ? "record.circle.fill" : "opticaldisc.fill")
                .font(.system(size: 28))
                .foregroundStyle(AppColor.skyAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Dirty Deeds Done Dirt Cheap")
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text("AC/DC · \(theme.title)")
                    .font(.system(size: 12))
                    .opacity(0.75)
            }
            Spacer(minLength: 12)
            HStack(spacing: 16) {
                Image(systemName: "backward.fill")
                Image(systemName: "pause.fill")
                Image(systemName: "forward.fill")
            }
            .font(.system(size: 15))
        }
        .foregroundStyle(isLight ? Color(red: 0.07, green: 0.08, blue: 0.11) : .white)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(
            isLight
                ? AnyShapeStyle(Color(red: 0.96, green: 0.97, blue: 0.99).opacity(0.78))
                : AnyShapeStyle(.ultraThinMaterial),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(isLight ? Color.black.opacity(0.14) : Color.white.opacity(0.18), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.42), radius: 20, y: 8)
    }

    private func resolvedClockFont(style: DepthClockStyle, size: CGFloat) -> Font {
        let weight: Font.Weight
        switch style.clampedFontWeight {
        case ..<350: weight = .light
        case 350..<450: weight = .regular
        case 450..<550: weight = .medium
        case 550..<650: weight = .semibold
        case 650..<750: weight = .bold
        default: weight = .heavy
        }
        switch style.fontFamily {
        case .sfProRounded: return .system(size: size, weight: weight, design: .rounded)
        case .sfProDisplay: return .system(size: size, weight: weight, design: .default)
        case .newYorkSerif: return .system(size: size, weight: weight, design: .serif)
        case .jetbrainsMono: return .system(size: size, weight: weight, design: .monospaced)
        case .condensedTall: return .system(size: size, weight: weight, design: .default)
        }
    }
}

private struct CanvasWidgetProxyView: View {
    let item: CanvasWidgetItem
    let boundsSize: CGSize
    let editing: Bool
    let selected: Bool
    let onSelect: () -> Void
    let onCommitFrame: (CGRect) -> Void

    @State private var draftFrame: CGRect?

    private var activeFrame: CGRect { draftFrame ?? item.frame }

    var body: some View {
        let frame = clamp(activeFrame)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            editing
                                ? (selected ? AppColor.skyAccent : AppColor.skyAccent.opacity(0.75))
                                : Color.white.opacity(0.22),
                            lineWidth: editing ? 3 : 1.2
                        )
                )

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(AppColor.mintAccent)
                        .frame(width: 8, height: 8)
                    Text(item.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer()
                    if editing {
                        Text("\(Int(frame.width))×\(Int(frame.height))")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
                Spacer(minLength: 0)
                if editing {
                    Text("Drag to move · Corner to resize")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .padding(14)

            if editing {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(AppColor.skyAccent)
                            .frame(width: 18, height: 18)
                            .overlay(
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Color(red: 0.03, green: 0.07, blue: 0.11))
                            )
                            .padding(6)
                            .gesture(
                                DragGesture(minimumDistance: 1)
                                    .onChanged { value in
                                        var next = item.frame
                                        next.size.width = max(WidgetGeometry.minimumSize.width, item.frame.width + value.translation.width)
                                        next.size.height = max(WidgetGeometry.minimumSize.height, item.frame.height + value.translation.height)
                                        draftFrame = clamp(next)
                                    }
                                    .onEnded { value in
                                        var next = item.frame
                                        next.size.width = max(WidgetGeometry.minimumSize.width, item.frame.width + value.translation.width)
                                        next.size.height = max(WidgetGeometry.minimumSize.height, item.frame.height + value.translation.height)
                                        let clamped = clamp(next)
                                        draftFrame = nil
                                        onCommitFrame(clamped)
                                    }
                            )
                    }
                }
            }
        }
        .frame(width: frame.width, height: frame.height)
        .position(x: frame.midX, y: frame.midY)
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
        .gesture(
            editing
                ? DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        onSelect()
                        let moved = item.frame.offsetBy(dx: value.translation.width, dy: value.translation.height)
                        draftFrame = clamp(moved)
                    }
                    .onEnded { value in
                        let moved = item.frame.offsetBy(dx: value.translation.width, dy: value.translation.height)
                        let clamped = clamp(moved)
                        draftFrame = nil
                        onCommitFrame(clamped)
                    }
                : nil
        )
    }

    private func clamp(_ rect: CGRect) -> CGRect {
        let w = min(max(rect.width, WidgetGeometry.minimumSize.width), boundsSize.width)
        let h = min(max(rect.height, WidgetGeometry.minimumSize.height), boundsSize.height)
        let x = min(max(rect.minX, 0), max(0, boundsSize.width - w))
        let y = min(max(rect.minY, 0), max(0, boundsSize.height - h))
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

/// True-aspect Virtual Screen Stage for Lock Screen inside the Hero Stage.
struct LockScreenVirtualScreenView: View {
    let logicalSize: CGSize
    @ObservedObject var desktop: DesktopPictureModel
    @ObservedObject var lockStudio: LockScreenStudioModel
    let formattedTime: String

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        let phase = desktop.activeDepthPhase()
        let baseImg = phase.flatMap { desktop.resolveDepthAssetURL($0.baseUrl) }
            .flatMap { ThumbnailCache.shared.cachedOrSyncDownscaled(url: $0, maxPixelSize: 960) }

        GeometryReader { geo in
            let geom = ScreenPreviewGeometry(
                logicalSize: logicalSize,
                containerSize: CGSize(width: max(geo.size.width - 20, 40), height: max(geo.size.height - 20, 40))
            )

            ZStack {
                AppColor.bentoStageWell(isDark: isDark)

                ZStack {
                    if let baseImg {
                        Image(nsImage: baseImg)
                            .resizable()
                            .scaledToFill()
                            .frame(width: logicalSize.width, height: logicalSize.height)
                            .clipped()
                            .brightness(-0.14)
                    } else {
                        AppColor.bentoElevated(isDark: true)
                    }

                    LockScreenSurfaceView(
                        snapshot: lockStudio.snapshot,
                        widgets: lockStudio.settings.widgets,
                        layout: lockStudio.settings.layout
                    )

                    VStack(spacing: 4) {
                        Text(lockStudio.snapshot.date)
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                        Text(formattedTime)
                            .font(.system(size: 132, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.35), radius: 20, y: 6)
                    }
                    .position(x: logicalSize.width / 2, y: logicalSize.height * 0.17)
                    .allowsHitTesting(false)

                    VStack(spacing: 6) {
                        Circle()
                            .fill(Color.white.opacity(0.22))
                            .frame(width: 44, height: 44)
                        Text("Touch ID or Enter Password")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    .position(x: logicalSize.width / 2, y: logicalSize.height * 0.87)
                    .allowsHitTesting(false)
                }
                .frame(width: logicalSize.width, height: logicalSize.height)
                .scaleEffect(geom.scale, anchor: .center)
                .frame(width: geom.fittedSize.width, height: geom.fittedSize.height)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 1.5)
                )
                .shadow(color: .black.opacity(0.6), radius: 18, y: 8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

/// Multi-display topology stage: the real screens at their true relative scale and position.
///
/// It shows what macOS shows — no invented hardware — because a monitor that cannot be clicked or
/// dropped onto teaches the wrong thing about the feature. A single-display Mac still gets a second
/// tile, but it is labelled as a preview and refuses a scene: it exists to show how the arrangement
/// would behave, not to pretend a display is attached.
struct DisplaysTopologyStageView: View {
    @ObservedObject var topology: ScreenTopologyMonitor
    @ObservedObject var desktop: DesktopPictureModel

    /// Set while a scene is being dragged over a display, for the drop outline.
    @Environment(\.colorScheme) private var colorScheme
    @State private var dropTarget: String?

    private var isDepthActive: Bool { desktop.depth.hasActiveDisplays }

    /// The arrangement the *active* engine is using. The picker used to write the video settings
    /// whatever was on screen, so with a Depth scene up it changed nothing.
    private var arrangement: DisplayArrangement {
        isDepthActive ? desktop.depth.arrangement : desktop.video.arrangement
    }

    private func setArrangement(_ value: DisplayArrangement) {
        if isDepthActive {
            desktop.updateDepth { $0.arrangement = value }
        } else {
            desktop.updateVideo { $0.arrangement = value }
        }
    }

    private var realDisplayIDs: Set<String> { Set(topology.screens.map(\.id)) }

    /// One honest placeholder for a single-display Mac, clearly marked as a preview.
    private var displayInputs: [DisplayFrameInput] {
        let screens = topology.screens
        guard screens.count == 1, let first = screens.first else { return screens }
        return screens + [
            DisplayFrameInput(
                id: "preview-placeholder",
                name: "Second display (preview)",
                frame: CGRect(
                    x: first.frame.maxX + 28,
                    y: first.frame.minY,
                    width: max(1280, first.frame.width * 0.9),
                    height: max(720, first.frame.height * 0.9)
                ),
                isPrimary: false
            ),
        ]
    }

    private func image(for displayID: String, isPrimary: Bool) -> NSImage? {
        // Independent is the only arrangement where a display can show its own scene; the shared
        // ones paint the active scene everywhere, sliced or repeated.
        if arrangement == .independent, realDisplayIDs.contains(displayID) {
            guard desktop.depth.isEnabled(onDisplay: displayID) else {
                return NSScreen.screens.first { WallpaperEngine.displayUUID(for: $0) == displayID }
                    .flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
                    .flatMap { ThumbnailCache.shared.cachedOrSyncDownscaled(url: $0, maxPixelSize: 480) }
            }
            return desktop.depthImage(forDisplayUUID: displayID)
        }
        return desktop.activeDepthPhase()
            .flatMap { desktop.resolveDepthAssetURL($0.baseUrl) }
            .flatMap { ThumbnailCache.shared.cachedOrSyncDownscaled(url: $0, maxPixelSize: 480) }
    }

    var body: some View {
        VStack(spacing: 10) {
            GeometryReader { geo in
                let layout = DisplayTopologyLayout(
                    displays: displayInputs,
                    containerSize: CGSize(width: geo.size.width, height: max(geo.size.height - 18, 60)),
                    padding: 14
                )
                ZStack {
                    Color.clear
                    ZStack(alignment: .topLeading) {
                        ForEach(layout.items) { mon in
                            monitor(layout.items, mon, layout: layout)
                        }
                    }
                    .frame(width: layout.fittedUnionSize.width, height: layout.fittedUnionSize.height)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }

            HStack(spacing: 10) {
                Picker("Display Arrangement", selection: Binding(
                    get: { arrangement },
                    set: { setArrangement($0) }
                )) {
                    ForEach(DisplayArrangement.allCases, id: \.self) { arr in
                        Text(arr.title).tag(arr)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 320)

                Text(isDepthActive ? "Depth scene" : "Live video")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 4)

            sceneDragStrip
        }
        .background(AppColor.bentoStageWell(isDark: colorScheme == .dark))
    }

    @ViewBuilder
    private func monitor(
        _ items: [DisplayTopologyLayout.PositionedDisplay],
        _ mon: DisplayTopologyLayout.PositionedDisplay,
        layout: DisplayTopologyLayout
    ) -> some View {
        let selected = mon.id == topology.selectedDisplayID
        let isReal = realDisplayIDs.contains(mon.id)
        let img = image(for: mon.id, isPrimary: mon.isPrimary)
        let isDropTarget = dropTarget == mon.id

        VStack(spacing: 4) {
            ZStack {
                if arrangement == .spanned, let img {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(
                            width: layout.fittedUnionSize.width,
                            height: layout.fittedUnionSize.height
                        )
                        .offset(
                            x: -mon.spannedNormalizedCrop.minX * layout.fittedUnionSize.width,
                            y: -mon.spannedNormalizedCrop.minY * layout.fittedUnionSize.height
                        )
                } else if let img {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: mon.previewRect.width, height: mon.previewRect.height)
                        .scaleEffect(x: (arrangement == .mirrored && !mon.isPrimary) ? -1 : 1, y: 1)
                } else {
                    AppColor.bentoElevated(isDark: true)
                }

                if isDropTarget {
                    Color.black.opacity(0.35)
                    VStack(spacing: 3) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 18, weight: .semibold))
                        Text("Drop a scene")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                }
                if !isReal {
                    Color.black.opacity(0.45)
                    VStack(spacing: 3) {
                        Image(systemName: "plus.rectangle.on.rectangle")
                            .font(.system(size: 16, weight: .semibold))
                        Text("Connect a display")
                            .font(.caption2.weight(.semibold))
                        Text("Preview only")
                            .font(.system(size: 9))
                            .opacity(0.75)
                    }
                    .foregroundStyle(.white.opacity(0.9))
                }
            }
            .frame(width: mon.previewRect.width, height: mon.previewRect.height)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        isDropTarget ? AppColor.mintAccent
                            : (selected ? AppColor.skyAccent : Color.white.opacity(0.24)),
                        lineWidth: isDropTarget || selected ? 2 : 1.5
                    )
            )
            // Captions sit inside the monitor: DisplayTopologyLayout packs preview rects with no
            // gap, so captions placed below the monitor drew over the display underneath.
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 4) {
                    Text("\(mon.name) (\(Int(mon.logicalSize.width))×\(Int(mon.logicalSize.height)))")
                        .font(.caption2.weight(.medium))
                        .lineLimit(1)
                    if isReal, isDepthActive {
                        Text(sceneName(for: mon.id))
                            .font(.system(size: 9))
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(.white)
                .truncationMode(.middle)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.black.opacity(0.62), in: Capsule())
                .padding(6)
                .allowsHitTesting(false)
            }
        }
        .position(x: mon.previewRect.midX, y: mon.previewRect.midY)
        .onTapGesture {
            // Only a real display can be selected; the placeholder must not become the target of
            // edits it cannot receive.
            if isReal { topology.selectedDisplayID = mon.id }
        }
        .help(isReal
              ? (isDepthActive ? "Drag a scene here to give this display its own." : "Turn on a Depth scene to assign scenes per display.")
              : "This is a preview of a second display. Connect one to use it.")
        .modifier(SceneDropModifier(
            enabled: isReal && isDepthActive,
            isTargeted: { dropTarget = $0 ? mon.id : (dropTarget == mon.id ? nil : dropTarget) },
            onDrop: { packID in
                dropTarget = nil
                // A per-display scene only means anything in Independent; taking the drop switches
                // to it rather than silently ignoring the gesture.
                if desktop.depth.arrangement != .independent {
                    desktop.updateDepth { $0.arrangement = .independent }
                }
                desktop.setDisplaySceneAssignment(displayUUID: mon.id, packID: packID)
            }
        ))
    }

    private func sceneName(for displayID: String) -> String {
        let packID = desktop.depth.packID(forDisplayUUID: displayID)
        return desktop.depthPacks.first { $0.id == packID }?.name ?? "Active scene"
    }

    /// The scenes, as draggable chips. Dragging one onto a monitor assigns it there.
    private var sceneDragStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(desktop.depthPacks) { pack in
                    let basePath: String? = pack.phases.first?.baseUrl
                    let thumbURL = basePath.flatMap { desktop.resolveDepthAssetURL($0) }
                    HStack(spacing: 6) {
                        CachedThumbnailView(url: thumbURL, maxPixelSize: 120) {
                            AppColor.bentoElevated(isDark: true)
                        }
                        .frame(width: 26, height: 18)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        Text(pack.name)
                            .font(.caption2)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(AppColor.bentoPill(isDark: true))
                    )
                    .draggable(pack.id)
                }
                if desktop.depthPacks.isEmpty {
                    Text("No scenes loaded yet.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)
        }
        .frame(height: 26)
    }
}

/// `dropDestination` with a String payload, wrapped so the monitor tile stays readable.
struct SceneDropModifier: ViewModifier {
    let enabled: Bool
    let isTargeted: (Bool) -> Void
    let onDrop: (String) -> Void

    func body(content: Content) -> some View {
        content.dropDestination(for: String.self) { items, _ in
            guard enabled, let packID = items.first else { return false }
            onDrop(packID)
            return true
        } isTargeted: { targeted in
            guard enabled else { return }
            isTargeted(targeted)
        }
    }
}

/// Draws a preview module at its base size and scales it into its saved/default frame.
private struct PreviewModuleBox<Content: View>: View {
    let frame: CGRect
    let base: CGSize
    @ViewBuilder let content: () -> Content

    var body: some View {
        let scale = min(frame.width / max(base.width, 1), frame.height / max(base.height, 1))
        content()
            .frame(width: base.width, height: base.height, alignment: .topLeading)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: frame.width, height: frame.height, alignment: .topLeading)
            .offset(x: frame.minX, y: frame.minY)
    }
}

/// The same compact month grid the desktop module paints, used by the studio preview.
private func calendarModulePreview(date: Date) -> some View {
    let calendar = Calendar.current
    let today = calendar.component(.day, from: date)
    let monthTitle = date.formatted(.dateTime.month(.wide)).uppercased()
    let days = calendar.range(of: .day, in: .month, for: date).map(Array.init) ?? []
    let firstWeekday = calendar.component(.weekday, from: calendar.dateInterval(of: .month, for: date)?.start ?? date)
    let cells: [Int?] = Array(repeating: nil, count: max(0, firstWeekday - 1)) + days.map(Optional.some)
    let columns = Array(repeating: GridItem(.fixed(18), spacing: 4), count: 7)
    return VStack(alignment: .leading, spacing: 6) {
        Text(monthTitle)
            .font(.system(size: 10.5, weight: .bold, design: .rounded))
            .tracking(0.6)
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(Array(["S", "M", "T", "W", "T", "F", "S"].enumerated()), id: \.offset) { _, label in
                Text(label)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .opacity(0.68)
                    .frame(width: 18, height: 14)
            }
            ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                if let day {
                    Text("\(day)")
                        .font(.system(size: 9.5, weight: day == today ? .bold : .medium, design: .rounded))
                        .foregroundStyle(day == today ? Color.black : Color.white)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(day == today ? Color.white : Color.clear))
                } else {
                    Color.clear.frame(width: 18, height: 18)
                }
            }
        }
    }
    .foregroundStyle(.white.opacity(0.9))
    .frame(width: 150, height: 148, alignment: .topLeading)
    .shadow(color: .black.opacity(0.3), radius: 4, x: 0, y: 1)
}
