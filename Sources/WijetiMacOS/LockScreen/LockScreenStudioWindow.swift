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

    @MainActor
    public func show() {
        if window == nil {
            let model = LockScreenStudioModel(host: host)
            let hosting = NSHostingController(rootView: LockScreenStudioView(model: model))
            // Without this the hosting controller reports its SwiftUI fitting height (1,255 pt)
            // and the window opens taller than the screen.
            hosting.sizingOptions = []
            let window = NSWindow(contentViewController: hosting)
            window.title = "Lock Screen Studio"
            window.styleMask = [.titled, .closable, .resizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentMinSize = NSSize(width: 900, height: 620)
            window.setContentSize(NSSize(width: 1080, height: 720))
            window.center()
            self.window = window
        } else if let hosting = window?.contentViewController as? NSHostingController<LockScreenStudioView> {
            // Reopening must show current settings, not the draft from the last session.
            hosting.rootView = LockScreenStudioView(model: LockScreenStudioModel(host: host))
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

    /// Sliders keep their own copy. A SwiftUI slider on macOS can call its binding's setter while
    /// it is being laid out, so binding straight to the saved draft let a window opening write a
    /// new value the user never chose.
    @State private var scale: Double = 1
    @State private var spacing: Double = 12

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(alignment: .top, spacing: 0) {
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

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "rectangle.on.rectangle.angled")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text("Lock Screen Studio")
                    .font(.system(size: 13, weight: .semibold))
                Text("Drag the cards on the preview to place them; the preview is the surface itself.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(model.livePreviewActive ? "Showing on screen…" : "Preview on my screen") {
                model.previewOnScreen()
            }
            .disabled(model.livePreviewActive)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var cardList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CARDS")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(LockScreenWidget.allCases) { widget in
                        Toggle(isOn: Binding(
                            get: { model.settings.shows(widget) },
                            set: { _ in model.toggle(widget) }
                        )) {
                            Label {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(widget.title)
                                        .font(.system(size: 12, weight: .medium))
                                    Text(widget.detail)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            } icon: {
                                Image(systemName: widget.symbol)
                            }
                        }
                        .toggleStyle(.checkbox)
                        .padding(.vertical, 3)
                        .disabled(widget == .battery && !model.showsBattery)
                        .help(widget == .battery && !model.showsBattery
                              ? "This Mac has no battery." : widget.detail)
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 240, alignment: .topLeading)
    }

    private var preview: some View {
        VStack(spacing: 10) {
            LockScreenPreviewCanvas(model: model)
                .padding(.top, 4)
            Text(String(format: "x %.2f   y %.2f   scale %.2f",
                        model.settings.layout.anchorX,
                        model.settings.layout.anchorY,
                        model.settings.layout.scale))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
            Text("Drag the cards to move them. The clock and the password field are drawn here only to show what not to cover.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("PRESETS")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                ForEach(LockScreenPreset.all) { preset in
                    Button {
                        model.apply(preset)
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(preset.title).font(.system(size: 12, weight: .medium))
                            Text(preset.detail)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("PLACE")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2), spacing: 6) {
                    ForEach(LockScreenLayoutPreset.all) { preset in
                        Button(preset.title) { model.apply(preset) }
                            .help(preset.detail)
                            .frame(maxWidth: .infinity)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("SIZE")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                HStack {
                    Text("Scale").font(.system(size: 11))
                    Slider(value: $scale, in: LockScreenLayout.Limits.scale, step: 0.05,
                           onEditingChanged: { editing in
                               model.setScale(scale)
                               if !editing { model.commit() }
                           })
                        .onChange(of: scale) { _, value in model.setScale(value) }
                }
                HStack {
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
            }

            Spacer(minLength: 0)

            HStack {
                Button("Reset") { model.reset() }
                Spacer()
                Text("\(model.settings.widgets.count) card(s)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 240, alignment: .topLeading)
    }
}

/// The preview canvas: a mock lock screen at the display's aspect, with the real card stack inside.
private struct LockScreenPreviewCanvas: View {
    @ObservedObject var model: LockScreenStudioModel
    @State private var dragStart: LockScreenLayout?

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                wallpaper
                chrome(in: geometry.size)
                // The real surface, not a mock: the preview and the lock screen share one view.
                LockScreenSurfaceView(
                    snapshot: model.snapshot,
                    widgets: model.settings.widgets,
                    layout: model.settings.layout,
                    onDragChanged: { translation in
                        let base = dragStart ?? model.settings.layout
                        if dragStart == nil { dragStart = base }
                        model.setAnchor(
                            x: base.anchorX + translation.width / max(1, geometry.size.width),
                            y: base.anchorY + translation.height / max(1, geometry.size.height)
                        )
                    },
                    onDragEnded: {
                        dragStart = nil
                        model.commit()
                    }
                )
                .animation(.easeOut(duration: 0.12), value: model.settings.layout)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
            )
        }
        .aspectRatio(16.0 / 10.0, contentMode: .fit)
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

    /// The parts of the real lock UI the cards must leave alone, drawn at the same relative places.
    private func chrome(in size: CGSize) -> some View {
        ZStack {
            VStack(spacing: 2) {
                Text(model.snapshot.date)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                Text(timeString())
                    .font(.system(size: min(64, size.height * 0.16), weight: .thin, design: .rounded))
                    .foregroundStyle(.white.opacity(0.75))
            }
            .position(x: size.width / 2, y: size.height * 0.14)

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
