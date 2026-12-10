import AppKit
import Combine
import SwiftUI
import WijetiCore

/// The 340 pt Obsidian Bento popover: active scene, live guard state, scene presets, quick
/// toggles, now playing and the footer.
///
/// Every value comes from `MenuBarPopoverModel`, which reads the live controllers, so nothing here
/// keeps its own copy of wallpaper state.
struct MenuBarPopoverView: View {
    static let width: CGFloat = 340
    static let height: CGFloat = 700

    @ObservedObject var model: MenuBarPopoverModel
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(spacing: 10) {
            heroCard
            guardCard
            presetsCard
            quickActionsCard
            activeWidgetsCard
            if model.track != nil {
                nowPlayingStrip
            }
            footer
        }
        .padding(12)
        .frame(width: Self.width)
        .background(AppColor.bentoCanvas(isDark: isDark))
    }

    // MARK: Zone 1 — active scene

    private var heroCard: some View {
        HStack(spacing: 10) {
            thumbnail
            VStack(alignment: .leading, spacing: 5) {
                Text(model.sceneTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    pill(model.scenePhaseTitle, tint: AppColor.skyAccent)
                    pill(model.engineDetail, tint: Color.secondary)
                    Spacer(minLength: 2)
                    displayMenu
                }
            }
            Spacer(minLength: 2)
            VStack(spacing: 6) {
                transportButton(
                    symbol: model.isPlaying ? "pause.fill" : "play.fill",
                    help: model.isPlaying ? "Pause the wallpaper" : "Play the wallpaper",
                    action: model.togglePlayback
                )
                transportButton(symbol: "forward.fill", help: "Next scene", action: model.nextScene)
            }
        }
        .padding(10)
        .bentoCardSurface(radius: 12)
    }

    /// A compact picker for the display the hero card talks about.
    private var displayMenu: some View {
        Menu {
            ForEach(model.displays) { display in
                Button {
                    model.selectDisplay(display.id)
                } label: {
                    if display.id == model.selectedDisplayID {
                        Label(display.title, systemImage: "checkmark")
                    } else {
                        Text(display.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 2) {
                Image(systemName: "display")
                    .font(.system(size: 10, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 6, weight: .bold))
            }
            .foregroundStyle(AppColor.skyAccent)
            .frame(width: 28, height: 18)
            .background(Capsule().fill(AppColor.skyAccent.opacity(0.14)))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(WijetiL10n.localized(.menuBarDisplay))
        .help(WijetiL10n.localized(.menuBarDisplayHelp, ["name": model.selectedDisplay.title]))
    }

    /// Compact 16:10 preview: the base layer with the foreground mask over it, exactly the stack
    /// the desktop draws.
    private var thumbnail: some View {
        ZStack {
            AppColor.bentoStageWell(isDark: isDark)
            if let base = model.baseImage {
                Image(nsImage: base).resizable().scaledToFill()
            }
            if let mask = model.maskImage {
                Image(nsImage: mask).resizable().scaledToFill().opacity(0.85)
            }
            if model.baseImage == nil {
                Image(systemName: MenuBarStatusFormatter.symbolName(for: model.phase))
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(Color.white.opacity(0.55))
            }
        }
        .frame(width: 96, height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(AppColor.bentoHairline(isDark: isDark), lineWidth: 1)
        )
        .accessibilityLabel("Active scene preview")
    }

    // MARK: Zone 2 — guard / occlusion

    private var guardCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
                Text(model.guardLine)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if model.isGuarded {
                    Button("Play Anyway") { model.playAnyway() }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppColor.skyAccent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(AppColor.skyAccent.opacity(0.16)))
                        .help("Ignore the guards until Wijeti quits")
                }
            }
            phaseScrubber
        }
        .padding(10)
        .bentoCardSurface(radius: 12)
    }

    private var dotColor: Color {
        switch MenuBarStatusFormatter.dotTone(
            MenuBarStatusInput(
                engine: model.engine,
                isPaused: model.videoPaused,
                pauseReason: model.isGuarded ? model.pauseReason : nil,
                isCalm: model.calm
            )
        ) {
        case .playing: return AppColor.skyAccent
        case .guarded: return Color(red: 0.961, green: 0.620, blue: 0.043)
        case .calm: return Color(red: 0.392, green: 0.455, blue: 0.545)
        }
    }

    private var phaseScrubber: some View {
        HStack(spacing: 2) {
            scrubberButton("Auto", selected: model.phaseOverride == nil) {
                model.setPhase(nil)
            }
            ForEach(DepthPhaseKind.allCases) { kind in
                scrubberButton(Self.shortPhase(kind), selected: model.phaseOverride == kind) {
                    model.setPhase(kind)
                }
            }
        }
        .padding(2)
        .background(Capsule(style: .continuous).fill(AppColor.bentoPill(isDark: isDark)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Time of day")
    }

    private func scrubberButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(selected ? Color.white : Color.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(selected ? AppColor.skyAccent.opacity(0.9) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private static func shortPhase(_ phase: DepthPhaseKind) -> String {
        switch phase {
        case .sunrise: return "Rise"
        case .day: return "Day"
        case .sunset: return "Set"
        case .night: return "Night"
        }
    }

    // MARK: Zone 3 — scene presets

    private var presetsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Vinyl")
            vinylRow
            sectionHeader("Whole-Mac Scenes")
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                spacing: 8
            ) {
                ForEach(Array(model.presets.prefix(4))) { preset in
                    Button {
                        model.applyScene(preset)
                    } label: {
                        presetTile(preset)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .bentoCardSurface(radius: 12)
    }

    private var vinylRow: some View {
        HStack(spacing: 6) {
            ForEach(VinylSceneVariant.allCases) { variant in
                let selected = model.vinylEnabled && model.vinylVariant == variant
                Button {
                    model.setVinylVariant(variant)
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: variant.symbol)
                            .font(.system(size: 11))
                        Text(variant.title)
                            .font(.system(size: 9.5, weight: .medium))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(
                        Capsule().fill(
                            selected
                                ? AppColor.skyAccent.opacity(0.18)
                                : AppColor.bentoElevated(isDark: isDark)
                        )
                    )
                    .overlay(
                        Capsule().strokeBorder(
                            selected ? AppColor.skyAccent : AppColor.bentoHairline(isDark: isDark),
                            lineWidth: selected ? 1.5 : 1
                        )
                    )
                    .foregroundStyle(selected ? AppColor.skyAccent : .secondary)
                }
                .buttonStyle(.plain)
                .help(variant.subtitle)
            }
        }
    }

    private func presetTile(_ preset: WholeMacScenePreset) -> some View {
        let selected = preset.id == model.activeSceneID
        return HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Color(wijetiHex: preset.swatchHex, fallback: AppColor.skyAccent))
                .frame(width: 8, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(preset.name)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(phaseLabel(preset.phaseMode))
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(AppColor.bentoElevated(isDark: isDark))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    selected ? AppColor.skyAccent : AppColor.bentoHairline(isDark: isDark),
                    lineWidth: selected ? 1.5 : 1
                )
        )
        .accessibilityLabel("\(preset.name), \(phaseLabel(preset.phaseMode))")
    }

    private func phaseLabel(_ raw: String) -> String {
        DepthPhaseKind(rawValue: raw)?.title ?? raw.capitalized
    }

    // MARK: Zone 4 — quick actions

    private var quickActionsCard: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
            spacing: 8
        ) {
            quickTile("Calm Desktop", symbol: "moon.zzz.fill", active: model.calm) {
                model.toggleCalm()
            }
            quickTile("Edit Layout", symbol: "rectangle.3.group", active: model.isEditingLayout) {
                model.toggleLayoutEditing()
            }
            quickTile("Lock Screen 15s", symbol: "lock.rectangle", active: model.lockPreviewActive) {
                model.toggleLockScreenPreview()
            }
            quickTile("Music Dock", symbol: "music.note", active: model.musicDockVisible) {
                model.toggleMusicDock()
            }
            quickTile(WijetiL10n.localized(.desktopWarningAutoArrange), symbol: "square.grid.3x3.fill", active: false) {
                model.autoArrangeWidgets()
            }
            quickTile(WijetiL10n.localized(.menuBarPeek), symbol: "eye.fill", active: model.isPeeking) {
                model.togglePeek()
            }
        }
    }

    private func quickTile(
        _ title: String,
        symbol: String,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(active ? AppColor.skyAccent : Color.secondary)
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Circle()
                    .fill(active ? AppColor.skyAccent : Color.secondary.opacity(0.25))
                    .frame(width: 6, height: 6)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(AppColor.bentoCard(isDark: isDark))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        active ? AppColor.skyAccent.opacity(0.8) : AppColor.bentoHairline(isDark: isDark),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? [.isSelected] : [])
    }

    // MARK: Zone 4b — active widgets

    private var activeWidgetsCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                sectionHeader("Active Widgets")
                Text("\(model.activeWidgets.filter(\.visible).count)/\(model.activeWidgets.count)")
                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(AppColor.bentoPill(isDark: isDark)))
                Spacer(minLength: 2)
                Button {
                    model.refreshWidgets()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Refresh all widgets")

                Button {
                    model.openAddWidget()
                } label: {
                    Label("Add", systemImage: "plus")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(AppColor.skyText(isDark: isDark))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(AppColor.skyAccent.opacity(isDark ? 0.16 : 0.12)))
                }
                .buttonStyle(.plain)

                Button("All") {
                    model.openWidgetsLibrary()
                }
                .buttonStyle(.plain)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
            }

            if model.activeWidgets.isEmpty {
                HStack(spacing: 8) {
                    Text("No active desktop widgets")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("+ Add Widget") {
                        model.openAddWidget()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(AppColor.skyText(isDark: isDark))
                }
                .padding(.vertical, 4)
            } else {
                ScrollView(showsIndicators: model.activeWidgets.count > 4) {
                    VStack(spacing: 4) {
                        ForEach(model.activeWidgets) { widget in
                            HStack(spacing: 7) {
                                Circle()
                                    .fill(widget.error != nil
                                          ? AppTone.negative.color
                                          : (widget.visible ? AppTone.positive.color : Color.secondary.opacity(0.35)))
                                    .frame(width: 6, height: 6)
                                Text(widget.title)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(widget.error != nil ? AppTone.negative.color : (widget.visible ? Color.primary : Color.secondary))
                                    .lineLimit(1)
                                    .help(widget.error ?? "")
                                Spacer(minLength: 4)
                                Button {
                                    model.refreshWidget(widget.id)
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 18, height: 18)
                                }
                                .buttonStyle(.plain)
                                .help(WijetiL10n.localized(.menuBarRefreshWidget))
                                Button {
                                    model.toggleWidgetVisibility(widget.id)
                                } label: {
                                    Image(systemName: widget.visible ? "eye" : "eye.slash")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(widget.visible ? AppColor.skyText(isDark: isDark) : .secondary)
                                        .frame(width: 20, height: 18)
                                }
                                .buttonStyle(.plain)
                                .help(widget.visible ? "Hide from desktop" : "Show on desktop")
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(AppColor.bentoElevated(isDark: isDark)))
                        }
                    }
                }
                .frame(maxHeight: 160)
            }
        }
        .padding(10)
        .bentoCardSurface(radius: 12)
    }

    // MARK: Zone 5 — now playing

    private var nowPlayingStrip: some View {
        HStack(spacing: 8) {
            Group {
                if let artwork = model.artwork {
                    Image(nsImage: artwork).resizable().scaledToFill()
                } else {
                    ZStack {
                        AppColor.bentoElevated(isDark: isDark)
                        Image(systemName: "music.note")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 28, height: 28)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(model.track?.snapshot.title ?? "")
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
                Text(model.track?.snapshot.artist ?? "")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 2)
            mediaButton("backward.fill") { model.sendMediaCommand(.previousTrack) }
            mediaButton(model.track?.snapshot.isPlaying == true ? "pause.fill" : "play.fill") {
                model.sendMediaCommand(.togglePlayPause)
            }
            mediaButton("forward.fill") { model.sendMediaCommand(.nextTrack) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .bentoCardSurface(radius: 10)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 6) {
            Spacer(minLength: 2)

            footerButton("square.grid.2x2", label: "Open Wijeti Studio") { model.openStudio() }
            footerButton("gearshape", label: "Settings") { model.openPreferences() }
            footerButton("power", label: "Quit Wijeti") { model.quit() }
        }
        .padding(.horizontal, 2)
    }

    // MARK: Small pieces

    private func transportButton(
        symbol: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(AppColor.bentoPill(isDark: isDark))
                )
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private func mediaButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 20, height: 20)
                .background(Circle().fill(AppColor.bentoPill(isDark: isDark)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(symbol)
    }

    private func footerButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 22)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func pill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.14)))
            .lineLimit(1)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 8.5, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.tertiary)
    }
}

// MARK: - Popover controller

/// Owns the `NSPopover` and keeps its lifetime tied to the status item.
@MainActor
final class MenuBarPopoverController: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    private let hosting: NSHostingController<MenuBarPopoverView>
    let model: MenuBarPopoverModel
    private var sizeCancellable: AnyCancellable?

    var isShown: Bool { popover.isShown }

    init(host: HostApp) {
        model = MenuBarPopoverModel(host: host)
        hosting = NSHostingController(rootView: MenuBarPopoverView(model: model))
        super.init()
        popover.behavior = .transient
        popover.animates = true
        let contentSize = NSSize(width: MenuBarPopoverView.width, height: MenuBarPopoverView.height)
        popover.contentSize = contentSize
        hosting.view.frame = NSRect(origin: .zero, size: contentSize)
        popover.contentViewController = hosting
        popover.delegate = self
        // The popover follows the status item's menu-bar appearance. A dark menu bar over a dark
        // wallpaper must not open a bright white panel.
        popover.appearance = NSApp.effectiveAppearance
        sizeCancellable = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.fitContentSize() }
        }
    }

    func updateAppearance(_ appearance: NSAppearance?) {
        guard let appearance else { return }
        popover.appearance = appearance
    }

    /// Lets the panel end under the footer instead of keeping a fixed 700 pt canvas.
    private func fitContentSize() {
        hosting.view.layoutSubtreeIfNeeded()
        let width = MenuBarPopoverView.width
        let fitted = hosting.view.fittingSize.height
        let height = min(max(fitted > 100 ? fitted : MenuBarPopoverView.height, 420), 780)
        let size = NSSize(width: width, height: height)
        guard popover.contentSize != size else { return }
        popover.contentSize = size
        hosting.view.frame = NSRect(origin: .zero, size: size)
    }

    func toggle(relativeTo button: NSButton) {
        if popover.isShown {
            close()
        } else {
            show(relativeTo: button)
        }
    }

    func show(relativeTo button: NSButton) {
        // An accessory app has no windows of its own, so the popover needs the app active for
        // keyboard focus and for `.transient`'s outside-click dismissal to behave.
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        model.start()
        fitContentSize()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        DispatchQueue.main.async { [weak self] in self?.fitContentSize() }
    }

    func close() {
        popover.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        model.stop()
    }
}
