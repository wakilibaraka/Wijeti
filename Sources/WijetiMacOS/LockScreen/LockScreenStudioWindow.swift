import AppKit
import SwiftUI
import WijetiCore

/// State behind the studio: the draft the previews draw, and the commit that writes it.
///
/// Edits are kept in a draft so a drag does not rewrite `LockScreen.json` sixty times a second.
/// `commit()` is what the host sees, and it is called when a gesture ends, a slider is released,
/// or a preset is applied.
@MainActor
final class LockScreenStudioModel: ObservableObject {
    @Published private(set) var settings: LockScreenSettings
    @Published private(set) var snapshot: LockScreenSnapshot
    @Published private(set) var livePreviewActive = false

    private let host: HostApp
    private var reloadTimer: Timer?
    private var previewTimer: Timer?

    init(host: HostApp) {
        self.host = host
        settings = host.lockScreen.settings
        snapshot = host.lockScreen.currentSnapshot()
        startReloading()
    }

    deinit { reloadTimer?.invalidate(); previewTimer?.invalidate() }

    /// The bridge rewrites every 20 s and the clock moves; a slow poll keeps the preview honest
    /// without a per-frame cost.
    private func startReloading() {
        reloadTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.reloadSnapshot() }
        }
    }

    func reloadSnapshot() {
        snapshot = host.lockScreen.currentSnapshot()
    }

    // MARK: - Edits

    func toggle(_ widget: LockScreenWidget) {
        var widgets = settings.widgets
        if let index = widgets.firstIndex(of: widget) {
            widgets.remove(at: index)
        } else {
            widgets.append(widget)
        }
        settings.widgets = LockScreenWidget.allCases.filter { widgets.contains($0) }
        commit()
    }

    /// Reorders the stack while a drag is in progress. The array order *is* the stack order, so
    /// mutating it is the whole feature; `commit()` persists once the drag ends.
    func moveCardDraft(from index: Int, to target: Int) {
        var order = settings.widgets
        guard order.indices.contains(index), order.indices.contains(target), index != target else {
            return
        }
        let item = order.remove(at: index)
        order.insert(item, at: target)
        settings.widgets = order
    }

    /// Live placement, no write: called on every drag tick and slider step.
    func setAnchor(x: Double, y: Double) {
        settings.layout.anchorX = x
        settings.layout.anchorY = y
        settings.layout = settings.layout.clamped()
    }

    func setScale(_ scale: Double) {
        settings.layout.scale = scale
        settings.layout = settings.layout.clamped()
    }

    func setSpacing(_ spacing: Double) {
        settings.layout.spacing = spacing
        settings.layout = settings.layout.clamped()
    }

    func setVertical(_ vertical: Bool) {
        settings.layout.stacksVertically = vertical
        commit()
    }

    func apply(_ preset: LockScreenPreset) {
        settings.widgets = preset.orderedWidgets
        settings.layout = preset.layout.clamped()
        commit()
    }

    func apply(_ preset: LockScreenLayoutPreset) {
        settings.layout = preset.layout.clamped()
        commit()
    }

    /// Writes the draft to the host, which persists it and re-renders any live surface.
    func commit() {
        let draft = settings
        host.lockScreen.update { current in
            current.widgets = draft.widgets
            current.layout = draft.layout
            current.cardStyle = draft.cardStyle
            current.cardStyles = draft.cardStyles
            current.matchesSystemWallpaper = draft.matchesSystemWallpaper
        }
        settings = host.lockScreen.settings
        NSLog("studio: committed %d card(s), anchor=%.3f,%.3f scale=%.2f spacing=%.0f vertical=%@ style=%@",
              settings.widgets.count, settings.layout.anchorX, settings.layout.anchorY,
              settings.layout.scale, settings.layout.spacing,
              settings.layout.stacksVertically ? "yes" : "no",
              settings.cardStyle.rawValue)
        reloadSnapshot()
    }

    func reset() {
        settings.widgets = LockScreenWidget.defaultCards
        settings.layout = LockScreenLayout()
        commit()
    }

    /// Draws the real overlay for fifteen seconds, then puts it back: the same path a lock uses.
    func previewOnScreen() {
        host.lockScreen.previewForLiveCheck()
        livePreviewActive = true
        previewTimer?.invalidate()
        previewTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.host.lockScreen.endPreview()
                self?.livePreviewActive = false
            }
        }
    }

    var showsBattery: Bool { snapshot.battery != nil }

    // MARK: - Scene

    /// The display the preview describes. Shared with the Displays tab, so picking a monitor there
    /// previews the studio on the same one.
    var selectedDisplayID: String { host.topology.selectedDisplayID }
    var selectedDisplayName: String { host.topology.activeDisplayName }

    /// The scene's own base frame for the previewed display.
    ///
    /// This is the picture the native lock screen will show, because the scene sync paints it as the
    /// desktop picture — so the studio previews the real lock screen rather than a stand-in.
    var sceneImage: NSImage? {
        guard let url = host.depthWallpaper.sceneBaseURL(forDisplayUUID: selectedDisplayID) else {
            return nil
        }
        return NSImage(contentsOf: url)
    }

    /// The desktop's clock style: the clock a user unlocks into is the clock the preview draws.
    var clockStyle: DepthClockStyle { host.depthWallpaper.settings.clockStyle }

    var clockTint: String? {
        host.depthWallpaper.activePhase(forDisplayUUID: selectedDisplayID)?.clockTint
    }

    // MARK: - Card styles

    func setCardStyle(_ style: LockScreenCardStyle) {
        settings.cardStyle = style
        commit()
    }

    /// One card's own style, or `nil` to go back to the stack's.
    func setStyle(_ style: LockScreenCardStyle?, for widget: LockScreenWidget) {
        if let style {
            settings.cardStyles[widget.rawValue] = style
        } else {
            settings.cardStyles.removeValue(forKey: widget.rawValue)
        }
        commit()
    }

    func style(for widget: LockScreenWidget) -> LockScreenCardStyle {
        settings.style(for: widget)
    }

    func setMatchesSystemWallpaper(_ on: Bool) {
        settings.matchesSystemWallpaper = on
        commit()
    }
}

// MARK: - Window

public final class LockScreenStudioWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let host: HostApp

    public init(host: HostApp) {
        self.host = host
        super.init()
    }

    public var isVisible: Bool { window?.isVisible == true }

    @MainActor
    public func show() {
        if window == nil {
            let model = LockScreenStudioModel(host: host)
            // The display comes from the shared topology monitor, so the studio previews the same
            // monitor the Displays tab highlights.
            let root = LockScreenStudioView(model: model, topology: host.topology)
            let hosting = NSHostingController(rootView: root)
            // Without this the hosting controller reports its SwiftUI fitting height (1,255 pt)
            // and the window opens taller than the screen.
            hosting.sizingOptions = []
            let window = NSWindow(contentViewController: hosting)
            window.title = "Lock Screen Studio"
            window.styleMask = [.titled, .closable, .resizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentMinSize = NSSize(width: 1000, height: 620)
            // As large as the display allows: the preview is a whole lock screen at true scale,
            // and every point of window width is legibility for the cards inside it.
            let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
                ?? NSRect(x: 0, y: 0, width: 1480, height: 940)
            window.setContentSize(NSSize(
                width: min(1480, visible.width - 80),
                height: min(940, visible.height - 80)
            ))
            window.center()
            self.window = window
        } else if let hosting = window?.contentViewController as? NSHostingController<LockScreenStudioView> {
            // Reopening must show current settings, not the draft from the last session.
            hosting.rootView = LockScreenStudioView(
                model: LockScreenStudioModel(host: host),
                topology: host.topology
            )
        }
        // Without the flag the window opens behind whatever the user was reading — macOS treats a
        // plain activate as "come forward if convenient".
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        NSLog("studio: window %@ %d card(s), anchor=%.2f,%.2f scale=%.2f",
              window?.isVisible == true ? "visible" : "HIDDEN",
              host.lockScreen.settings.widgets.count,
              host.lockScreen.settings.layout.anchorX,
              host.lockScreen.settings.layout.anchorY,
              host.lockScreen.settings.layout.scale)
    }

    @MainActor
    public func snapshotWindowImage() -> NSImage? {
        WindowSnapshot.capture(window)
    }
}

// MARK: - View

struct LockScreenStudioView: View {
    @ObservedObject var model: LockScreenStudioModel
    /// Live display geometry, shared with the Displays tab.
    @ObservedObject var topology: ScreenTopologyMonitor
    /// True in the standalone window; false inside the 3-zone Studio where Zone 3 hosts Lock controls.
    var showsEmbeddedInspector: Bool = true

    @Environment(\.colorScheme) private var colorScheme

    /// The display the preview describes, in points: the cards are drawn at real size and the whole
    /// screen is scaled down, so a five-card stack is previewed at the size it will really be.
    private var display: CGSize {
        let size = topology.activeLogicalSize
        guard size.width > 1, size.height > 1 else { return CGSize(width: 1710, height: 1112) }
        return size
    }

    /// 1 fits the whole display. The cards are drawn at real size, so at Fit they are the size
    /// they will really be — readable for layout, not for reading text; 2× is for that.
    @State private var zoom: Double = 1
    @State private var showingReveal = false

    private let sidebar: CGFloat = 200
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(AppColor.bentoHairline(isDark: isDark))
            HStack(spacing: 0) {
                cardList
                Divider().overlay(AppColor.bentoHairline(isDark: isDark))
                preview
                if showsEmbeddedInspector {
                    Divider().overlay(AppColor.bentoHairline(isDark: isDark))
                    ScrollView {
                        LockScreenInspectorControlsView(model: model)
                            .padding(12)
                    }
                    .frame(width: sidebar)
                }
            }
        }
        .background(AppColor.bentoCanvas(isDark: isDark))
        .sheet(isPresented: $showingReveal) {
            LockToDesktopPreviewSheet(
                sceneImage: model.sceneImage,
                clockStyle: model.clockStyle,
                clockTint: model.clockTint,
                snapshot: model.snapshot,
                widgets: model.settings.widgets,
                layout: model.settings.layout,
                cardStyle: model.settings.cardStyle,
                cardStyles: model.settings.cardStyles,
                displaySize: display,
                onClose: { showingReveal = false }
            )
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.rectangle.stack")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 0) {
                Text("Lock Screen")
                    .font(.system(size: 13, weight: .semibold))
                Text("Drag the cards on the preview to place them.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(model.settings.widgets.count) of \(LockScreenWidget.allCases.count) cards")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Button("Lock → Desktop") { showingReveal = true }
                .help("Play the unlock reveal: the cards leave with the lock shield and the desktop settles underneath.")
            Button(model.livePreviewActive ? "On screen…" : "Preview on my screen") {
                model.previewOnScreen()
            }
            .disabled(model.livePreviewActive)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: Left panel

    private var cardList: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle("Cards in the stack")
                .padding(.horizontal, 12)
                .padding(.top, 10)
            // A plain `List` with `.onMove` draws rows but never accepts a drag outside an editable
            // context, which is exactly what happened here: the rows looked right and moved nothing.
            // This owns its gesture instead, so a real drag reorders.
            CardOrderList(model: model)
                .padding(.horizontal, 8)
                .padding(.top, 2)
            if !hiddenWidgets.isEmpty {
                sectionTitle("Hidden")
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                VStack(spacing: 0) {
                    ForEach(hiddenWidgets) { widget in
                        cardRow(widget, shown: false)
                    }
                }
                .padding(.horizontal, 8)
            }
            Spacer(minLength: 0)
            Divider()
            Text("Drag a card up or down to reorder the stack. Ticking one adds it at the end. The clock and password field are drawn on the preview only to show what the cards must not cover.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
        }
        .frame(width: sidebar)
    }

    private var hiddenWidgets: [LockScreenWidget] {
        LockScreenWidget.allCases.filter { !model.settings.shows($0) }
    }

    @ViewBuilder
    private func cardRow(_ widget: LockScreenWidget, shown: Bool) -> some View {
        Toggle(isOn: Binding(
            get: { shown },
            set: { on in
                guard on != shown else { return }
                model.toggle(widget)
            }
        )) {
            Label(widget.title, systemImage: widget.symbol)
                .font(.system(size: 12))
        }
        .toggleStyle(.checkbox)
        .disabled(widget == .battery && shown && !model.showsBattery)
        .padding(.vertical, 2)
        .help(widget == .battery && shown && !model.showsBattery
              ? "This Mac has no battery." : widget.detail)
    }

    // MARK: Preview

    private var preview: some View {
        VStack(spacing: 8) {
            LockScreenPreviewCanvas(
                model: model,
                display: display,
                zoom: zoom,
                sceneImage: model.sceneImage,
                clockStyle: model.clockStyle,
                clockTint: model.clockTint
            )
            HStack(spacing: 10) {
                Picker("Zoom", selection: $zoom) {
                    Text("Fit").tag(1.0)
                    Text("150%").tag(1.5)
                    Text("200%").tag(2.0)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 140)
                Text("Shown to scale · \(Int(display.width))×\(Int(display.height))")
                    .font(.system(size: 10.5))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 4)
                Text(String(format: "x %.2f y %.2f · %.2f×",
                            model.settings.layout.anchorX,
                            model.settings.layout.anchorY,
                            model.settings.layout.scale))
                    .font(.system(size: 10, design: .monospaced))
                    .lineLimit(1)
                Text(model.settings.layout.stacksVertically ? "Stack" : "Row")
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.secondary)
            .padding(.bottom, 1)
    }
}

/// Reusable Lock Screen controls panel hosted either in the standalone Lock Screen Studio sidebar
/// or in the main window's Zone 3 contextual Right Inspector.
struct LockScreenInspectorControlsView: View {
    @ObservedObject var model: LockScreenStudioModel
    @State private var scale: Double = 1
    @State private var spacing: Double = 12

    @Environment(\.colorScheme) private var colorScheme
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                sectionTitle("Card style")
                ForEach(LockScreenCardStyle.allCases) { style in
                    let selected = model.settings.cardStyle == style
                    Button {
                        model.setCardStyle(style)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: style.symbol)
                                .font(.system(size: 11))
                                .foregroundStyle(selected ? AppColor.skyText(isDark: isDark) : .secondary)
                                .frame(width: 14)
                            Text(style.title)
                                .font(.caption.weight(selected ? .semibold : .medium))
                            Spacer(minLength: 0)
                            if selected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(AppColor.skyText(isDark: isDark))
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(selected ? AppColor.skyAccent.opacity(isDark ? 0.16 : 0.12) : AppColor.bentoPill(isDark: isDark))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(selected ? AppColor.skyAccent.opacity(0.45) : AppColor.bentoHairline(isDark: isDark), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .help(style.detail)
                }
                Text("Override one card on its row in the list.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionTitle("Lock wallpaper")
                BentoToggleRow(
                    title: "Match desktop picture",
                    isOn: Binding(
                        get: { model.settings.matchesSystemWallpaper },
                        set: { model.setMatchesSystemWallpaper($0) }
                    )
                )
                Text("Paints this scene's frame as the desktop picture so unlocking has no seam.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionTitle("Presets")
                ForEach(LockScreenPreset.all) { preset in
                    Button {
                        model.apply(preset)
                    } label: {
                        HStack(spacing: 6) {
                            Text(preset.title)
                                .font(.caption.weight(.medium))
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.right.circle")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(AppColor.bentoPill(isDark: isDark))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(AppColor.bentoHairline(isDark: isDark), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .help(preset.detail)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionTitle("Place")
                VStack(spacing: 4) {
                    ForEach(LockScreenLayoutPreset.all) { preset in
                        Button(action: { model.apply(preset) }) {
                            HStack(spacing: 6) {
                                Text(preset.title)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(AppColor.bentoPill(isDark: isDark))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(AppColor.bentoHairline(isDark: isDark), lineWidth: 1)
                        )
                        .help(preset.detail)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("Size")
                BentoSliderRow(
                    title: "Scale",
                    valueText: String(format: "%.2f×", scale),
                    value: $scale,
                    range: LockScreenLayout.Limits.scale,
                    step: 0.05
                )
                .onChange(of: scale) { _, value in
                    model.setScale(value)
                }

                BentoSliderRow(
                    title: "Spacing",
                    valueText: "\(Int(spacing.rounded())) pt",
                    value: $spacing,
                    range: LockScreenLayout.Limits.spacing,
                    step: 1
                )
                .onChange(of: spacing) { _, value in
                    model.setSpacing(value)
                }

                BentoToggleRow(
                    title: "Stack down the screen",
                    isOn: Binding(
                        get: { model.settings.layout.stacksVertically },
                        set: { model.setVertical($0) }
                    )
                )
            }

            Divider().overlay(AppColor.bentoHairline(isDark: isDark))

            BentoActionButton(title: "Reset to Defaults", symbol: "arrow.counterclockwise") {
                model.reset()
                scale = model.settings.layout.scale
                spacing = model.settings.layout.spacing
            }
        }
        .onAppear {
            scale = model.settings.layout.scale
            spacing = model.settings.layout.spacing
        }
        .onChange(of: model.settings.layout.scale) { _, newValue in
            if abs(scale - newValue) > 0.001 { scale = newValue }
        }
        .onChange(of: model.settings.layout.spacing) { _, newValue in
            if abs(spacing - newValue) > 0.5 { spacing = newValue }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(.tertiary)
    }
}

/// The preview canvas: a mock lock screen at the display's aspect, with the real card stack inside.
private struct LockScreenPreviewCanvas: View {
    @ObservedObject var model: LockScreenStudioModel
    let display: CGSize
    let zoom: Double
    /// The scene's own frame, and the clock the desktop draws: the preview is the lock screen the
    /// user will actually get, not a stand-in with its own gradient and mock clock.
    let sceneImage: NSImage?
    let clockStyle: DepthClockStyle
    let clockTint: String?
    /// The card picked on the canvas, whose style the floating pill edits.
    @State private var selectedWidget: LockScreenWidget?
    @State private var dragStart: LockScreenLayout?

    var body: some View {
        GeometryReader { geometry in
            // A real-size lock screen, scaled into the space available: card widths, the clock
            // and the cards' positions are then all in the proportions the user will see. The
            // maths lives in core so its proportions can be asserted at every zoom.
            let preview = LockScreenPreviewGeometry(
                display: display,
                canvas: geometry.size,
                zoom: zoom
            )
            let scale = preview.scale
            let size = preview.screenSize
            ScrollView([.horizontal, .vertical]) {
                screen(scale: scale)
                    .frame(width: size.width, height: size.height)
                    .frame(minWidth: geometry.size.width, minHeight: geometry.size.height)
            }
            .scrollIndicators(zoom > 1 ? .automatic : .never)
        }
        .overlay(alignment: .bottom) { stylePill }
    }

    /// The floating pill for the card that was clicked: its name, its style, and one tap back to
    /// the stack's style. Editing happens on the card rather than in a settings list.
    @ViewBuilder
    private var stylePill: some View {
        if let widget = selectedWidget {
            let current = model.style(for: widget)
            HStack(spacing: 8) {
                Label(widget.title, systemImage: widget.symbol)
                    .font(.system(size: 11, weight: .semibold))
                Divider().frame(height: 14)
                ForEach(LockScreenCardStyle.allCases) { style in
                    Button {
                        model.setStyle(style, for: widget)
                    } label: {
                        Text(style.title)
                            .font(.system(size: 10, weight: current == style ? .bold : .regular))
                            .foregroundStyle(current == style ? Color.accentColor : Color.primary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(current == style ? Color.accentColor.opacity(0.14) : .clear)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(style.detail)
                }
                Button("Match stack") { model.setStyle(nil, for: widget) }
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Divider().frame(height: 14)
                Button { selectedWidget = nil } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
            .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
            .padding(.bottom, 10)
        }
    }

    private func screen(scale: CGFloat) -> some View {
        ZStack {
            wallpaper
            chrome(in: display)
            // The real surface, not a mock: the preview and the lock screen share one view.
            LockScreenSurfaceView(
                snapshot: model.snapshot,
                widgets: model.settings.widgets,
                layout: model.settings.layout,
                cardStyle: model.settings.cardStyle,
                cardStyles: model.settings.cardStyles,
                onDragChanged: { translation in
                    let base = dragStart ?? model.settings.layout
                    if dragStart == nil { dragStart = base }
                    // Inside the scaled surface a translation is already in display points.
                    model.setAnchor(
                        x: base.anchorX + translation.width / max(1, display.width),
                        y: base.anchorY + translation.height / max(1, display.height)
                    )
                },
                onDragEnded: {
                    dragStart = nil
                    model.commit()
                },
                onSelectWidget: { widget in selectedWidget = widget }
            )
            .animation(.easeOut(duration: 0.12), value: selectedWidget)
            .animation(.easeOut(duration: 0.12), value: model.settings.layout)
        }
        .frame(width: display.width, height: display.height)
        .scaleEffect(scale, anchor: .center)
        // The layout size after scaling, so the rounded border hugs the visible screen.
        .frame(width: display.width * scale, height: display.height * scale)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
    }

    @ViewBuilder
    private var wallpaper: some View {
        if let sceneImage {
            Image(nsImage: sceneImage)
                .resizable()
                .scaledToFill()
                .frame(width: display.width, height: display.height)
                .clipped()
                // The lock shield dims the picture; showing it undimmed would flatter the cards.
                .brightness(-0.14)
        } else {
            LinearGradient(
                colors: [Color(red: 0.09, green: 0.11, blue: 0.20),
                         Color(red: 0.16, green: 0.22, blue: 0.34),
                         Color(red: 0.10, green: 0.14, blue: 0.20)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    /// The parts of the real lock UI the cards must leave alone, at the same relative places.
    private func chrome(in size: CGSize) -> some View {
        ZStack {
            // The desktop's own clock view at real size and style. Reusing it rather than drawing
            // a mock means the preview cannot promise a clock the desktop will not paint.
            DepthClockCanvasView(style: clockStyle, clockTint: clockTint, scrubberMinutes: nil)
            Text(model.snapshot.date)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                .position(x: size.width / 2, y: size.height * 0.09)

            VStack(spacing: 3) {
                Circle()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: max(18, size.height * 0.05), height: max(18, size.height * 0.05))
                Text("You")
                    .font(.system(size: 10, weight: .medium))
                Text("Touch ID or Enter Password")
                    .font(.system(size: 8))
            }
            .foregroundStyle(.white.opacity(0.5))
            .position(x: size.width / 2, y: size.height * 0.86)
        }
        .allowsHitTesting(false)
    }
}
