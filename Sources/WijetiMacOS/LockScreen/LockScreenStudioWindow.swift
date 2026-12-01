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
        }
        settings = host.lockScreen.settings
        NSLog("studio: committed %d card(s), anchor=%.3f,%.3f scale=%.2f spacing=%.0f vertical=%@",
              settings.widgets.count, settings.layout.anchorX, settings.layout.anchorY,
              settings.layout.scale, settings.layout.spacing,
              settings.layout.stacksVertically ? "yes" : "no")
        reloadSnapshot()
    }

    func reset() {
        settings.widgets = LockScreenWidget.allCases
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

    /// The display the preview describes, in points.
    ///
    /// Not just its shape: the cards are drawn at real size, so the preview scales a real-size
    /// lock screen down rather than laying real-size cards onto a shrunken canvas — which is what
    /// made a five-card stack look like it covered the clock.
    private var displaySize: CGSize {
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let frame = screen?.frame, frame.width > 1, frame.height > 1 else {
            return CGSize(width: 1710, height: 1112)
        }
        return frame.size
    }

    @MainActor
    public func show() {
        if window == nil {
            let model = LockScreenStudioModel(host: host)
            let root = LockScreenStudioView(model: model, display: displaySize)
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
                display: displaySize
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

private struct LockScreenStudioView: View {
    @ObservedObject var model: LockScreenStudioModel
    let display: CGSize

    private var aspect: CGFloat { display.width / display.height }

    /// Sliders keep their own copy. A SwiftUI slider on macOS can call its binding's setter while
    /// it is being laid out, so binding straight to the saved draft let a window opening write a
    /// new value the user never chose.
    @State private var scale: Double = 1
    @State private var spacing: Double = 12
    /// 1 fits the whole display. The cards are drawn at real size, so at Fit they are the size
    /// they will really be — readable for layout, not for reading text; 2× is for that.
    @State private var zoom: Double = 1

    private let sidebar: CGFloat = 200

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                cardList
                Divider()
                preview
                Divider()
                inspector
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            scale = model.settings.layout.scale
            spacing = model.settings.layout.spacing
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
            LockScreenPreviewCanvas(model: model, display: display, zoom: zoom)
            HStack(spacing: 12) {
                Picker("Zoom", selection: $zoom) {
                    Text("Fit").tag(1.0)
                    Text("150%").tag(1.5)
                    Text("200%").tag(2.0)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 150)
                Text("Shown to scale · \(Int(display.width))×\(Int(display.height)) pt")
                    .font(.system(size: 10))
                Spacer()
                Text(String(format: "x %.2f   y %.2f   scale %.2f",
                            model.settings.layout.anchorX,
                            model.settings.layout.anchorY,
                            model.settings.layout.scale))
                    .font(.system(size: 10, design: .monospaced))
                Text(model.settings.layout.stacksVertically ? "Stacked" : "In a row")
                    .font(.system(size: 10))
            }
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }


    // MARK: Right panel

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    sectionTitle("Presets")
                    ForEach(LockScreenPreset.all) { preset in
                        Button {
                            model.apply(preset)
                        } label: {
                            HStack(spacing: 6) {
                                Text(preset.title)
                                    .font(.system(size: 12))
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.right.circle")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.primary.opacity(0.05))
                            )
                        }
                        .buttonStyle(.plain)
                        .help(preset.detail)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    sectionTitle("Place")
                    // One column: two columns truncated "Below the clock" to "Below the c…".
                    VStack(spacing: 4) {
                        ForEach(LockScreenLayoutPreset.all) { preset in
                            Button(action: { model.apply(preset) }) {
                                HStack(spacing: 6) {
                                    Text(preset.title)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.primary.opacity(0.05))
                            )
                            .help(preset.detail)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    sectionTitle("Size")
                    HStack(spacing: 6) {
                        Text("Scale").font(.system(size: 11))
                        Slider(value: $scale, in: LockScreenLayout.Limits.scale, step: 0.05,
                               onEditingChanged: { editing in
                                   model.setScale(scale)
                                   if !editing { model.commit() }
                               })
                            .onChange(of: scale) { _, value in model.setScale(value) }
                    }
                    HStack(spacing: 6) {
                        Text("Spacing").font(.system(size: 11))
                        Slider(value: $spacing, in: LockScreenLayout.Limits.spacing, step: 1,
                               onEditingChanged: { editing in
                                   model.setSpacing(spacing)
                                   if !editing { model.commit() }
                               })
                            .onChange(of: spacing) { _, value in model.setSpacing(value) }
                    }
                    Toggle("Stack down the screen", isOn: Binding(
                        get: { model.settings.layout.stacksVertically },
                        set: { model.setVertical($0) }
                    ))
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
                }

                Divider()
                Button("Reset to defaults") { model.reset() }
                    .controlSize(.small)
            }
            .padding(12)
        }
        .frame(width: sidebar)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.secondary)
            .padding(.bottom, 1)
    }
}

/// The preview canvas: a mock lock screen at the display's aspect, with the real card stack inside.
private struct LockScreenPreviewCanvas: View {
    @ObservedObject var model: LockScreenStudioModel
    let display: CGSize
    let zoom: Double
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
                }
            )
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

    private var wallpaper: some View {
        LinearGradient(
            colors: [Color(red: 0.09, green: 0.11, blue: 0.20),
                     Color(red: 0.16, green: 0.22, blue: 0.34),
                     Color(red: 0.10, green: 0.14, blue: 0.20)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// The parts of the real lock UI the cards must leave alone, at the same relative places.
    private func chrome(in size: CGSize) -> some View {
        ZStack {
            VStack(spacing: 2) {
                Text(model.snapshot.date)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                Text(timeString())
                    .font(.system(size: min(72, size.height * 0.17), weight: .thin, design: .rounded))
                    .foregroundStyle(.white.opacity(0.75))
            }
            .position(x: size.width / 2, y: size.height * 0.15)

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

    private func timeString() -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: Date())
    }
}
