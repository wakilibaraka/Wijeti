import AppKit
import SwiftUI
import WijetiCore

/// What the user asked this Mac to run during onboarding.
public enum OnboardingMode: String, CaseIterable, Identifiable, Sendable {
    case both
    case wallpaperOnly
    case widgetsOnly

    public var id: String { rawValue }

    var title: String {
        switch self {
        case .both: return "Live wallpaper + widgets"
        case .wallpaperOnly: return "Wallpaper only"
        case .widgetsOnly: return "Widgets only"
        }
    }

    var detail: String {
        switch self {
        case .both:
            return "A moving scene behind the widgets you choose. The full Wijeti setup."
        case .wallpaperOnly:
            return "Just the live scene, with installed widgets kept off the desktop."
        case .widgetsOnly:
            return "Keep your desktop picture and use Wijeti for widgets only."
        }
    }

    var symbol: String {
        switch self {
        case .both: return "square.on.square"
        case .wallpaperOnly: return "sparkles.tv"
        case .widgetsOnly: return "square.grid.2x2"
        }
    }
}

/// First-launch setup wizard.
///
/// Four steps: what to run, how several displays should share the scene, the two permissions
/// that unlock location-aware weather and the global shortcuts, then a summary that finishes
/// setup and opens the Widget Library. Closing with the red button still counts as seen, so the
/// wizard does not return on every launch; Settings → General can replay it.
public final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let host: HostApp
    private let allowsCompletedOnboarding: Bool
    private var probe: PermissionProbe?
    /// Called once when the wizard finishes or is dismissed, so the app can continue with the
    /// next setup question (currently the KatiKati hand-off).
    public var onFinish: (() -> Void)?
    private var reportedFinish = false
    /// Whether this showing is the real first run. Setup choices that change existing state
    /// (hiding installed widgets) are only applied on a genuine first run, never on a replay.
    private var wasFirstRun = false

    /// The key under which we store the fact that onboarding has been seen.
    public static let didCompleteKey = "OnboardingDidComplete"
    /// The mode chosen in the wizard, so a replay starts from the current choice.
    public static let modeKey = "OnboardingSetupMode"

    public init(host: HostApp, allowsCompletedOnboarding: Bool = false) {
        self.host = host
        self.allowsCompletedOnboarding = allowsCompletedOnboarding
        super.init()
    }

    @MainActor
    public func show(force: Bool = false) {
        wasFirstRun = !UserDefaults.standard.bool(forKey: Self.didCompleteKey)
        guard force || allowsCompletedOnboarding || wasFirstRun else { return }

        let permissionProbe = probe ?? PermissionProbe()
        probe = permissionProbe
        permissionProbe.refresh()

        if window == nil {
            let storedMode = UserDefaults.standard.string(forKey: Self.modeKey)
                .flatMap(OnboardingMode.init(rawValue:)) ?? .both
            let content = OnboardingView(
                probe: permissionProbe,
                initialMode: storedMode,
                initialArrangement: host.videoWallpaper.settings.arrangement,
                onFinish: { [weak self] mode, arrangement, openLibrary in
                    self?.finish(mode: mode, arrangement: arrangement, openLibrary: openLibrary)
                }
            )
            let hosting = FixedSizedHostingController(rootView: content)
            hosting.sizingOptions = []
            let window = NSWindow(contentViewController: hosting)
            window.title = "Set Up Wijeti"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.titlebarAppearsTransparent = false
            window.titleVisibility = .visible
            window.isMovableByWindowBackground = false
            window.minSize = AppMetrics.onboardingMinimum
            window.setContentSize(NSSize(width: 700, height: 620))
            pinHostingViewToWindowContent(window)
            self.window = window
        }

        centerOnMainScreen()
        NSApp.activate()
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        window?.makeKeyAndOrderFront(nil)
    }

    @MainActor
    private func centerOnMainScreen() {
        guard let window else { return }
        let screen = window.screen ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            window.center()
            return
        }
        let size = window.frame.size
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2
        )
        window.setFrameTopLeftPoint(NSPoint(x: origin.x, y: origin.y + size.height))
    }

    /// Closing with the red button counts as finishing; otherwise the window would reappear on
    /// every launch. `windowShouldClose` fires only for a close the user asked for, not when the
    /// app quits underneath the open window.
    @MainActor
    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        UserDefaults.standard.set(true, forKey: Self.didCompleteKey)
        reportFinish()
        return true
    }

    private func reportFinish() {
        guard !reportedFinish else { return }
        reportedFinish = true
        onFinish?()
    }

    /// Renders the window for `--capture-ui`.
    @MainActor
    public func snapshotWindowImage() -> NSImage? {
        WindowSnapshot.capture(window)
    }

    // MARK: - Applying the choices

    @MainActor
    private func finish(mode: OnboardingMode, arrangement: DisplayArrangement, openLibrary: Bool) {
        UserDefaults.standard.set(true, forKey: Self.didCompleteKey)
        UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey)

        host.videoWallpaper.update { $0.arrangement = arrangement }
        switch mode {
        case .widgetsOnly:
            host.videoWallpaper.setEnabled(false)
        case .both, .wallpaperOnly:
            // Enabling the engine with no scenes would leave a blank desktop, so the first scene
            // still has to come from the user. The library opens either way to make that easy.
            if host.videoWallpaper.playlistCount > 0 {
                MainActor.assumeIsolated {
                    host.deactivateOtherWallpaperEngines(except: .video)
                    host.videoWallpaper.setEnabled(true)
                }
            }
        }
        // Hiding installed widgets is a genuine change; only do it for the setup being asked for
        // on first run, never when replaying the wizard from Settings.
        if mode == .wallpaperOnly, wasFirstRun {
            host.disableAllNow()
        }

        window?.performClose(nil)
        reportFinish()
        guard openLibrary else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.openLibraryAfterOnboarding()
        }
    }

    /// Best-effort open of the widgets library after onboarding dismiss.
    /// The app delegate owns the library window, so we ask the app to perform the same
    /// action the tray menu uses; if nothing is wired, this is a silent no-op.
    @MainActor
    private func openLibraryAfterOnboarding() {
        guard let app = NSApp else { return }
        if let delegate = app.delegate, delegate.responds(to: NSSelectorFromString("openLibrary")) {
            delegate.perform(NSSelectorFromString("openLibrary"))
        }
    }
}

// MARK: - Wizard

private enum OnboardingStep: Int, CaseIterable {
    case mode, arrangement, permissions, finish

    var title: String {
        switch self {
        case .mode: return "What should run?"
        case .arrangement: return "Multiple displays"
        case .permissions: return "Permissions"
        case .finish: return "Ready"
        }
    }
}

struct OnboardingView: View {
    @ObservedObject var probe: PermissionProbe
    let onFinish: (OnboardingMode, DisplayArrangement, Bool) -> Void

    @State private var step: OnboardingStep = .mode
    @State private var mode: OnboardingMode
    @State private var arrangement: DisplayArrangement

    init(probe: PermissionProbe, initialMode: OnboardingMode,
         initialArrangement: DisplayArrangement,
         onFinish: @escaping (OnboardingMode, DisplayArrangement, Bool) -> Void) {
        self.probe = probe
        self.onFinish = onFinish
        _mode = State(initialValue: initialMode)
        _arrangement = State(initialValue: initialArrangement)
    }

    private var permissionSpecs: [PermissionSpec] {
        ["location", "accessibility"].compactMap { id in
            PermissionCatalog.all.first { $0.id == id }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: AppMetrics.paneGutter) {
                    Text(step.title)
                        .font(.title.weight(.bold))
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    switch step {
                    case .mode: modeStep
                    case .arrangement: arrangementStep
                    case .permissions: permissionsStep
                    case .finish: finishStep
                    }
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.horizontal, AppMetrics.windowGutter)
                .padding(.top, AppMetrics.windowGutter)
                .padding(.bottom, AppMetrics.paneGutter)
                .frame(maxWidth: .infinity)
            }
            footer
        }
        .background(AppColor.windowSurface)
        .onAppear { probe.refresh() }
    }

    private var subtitle: String {
        switch step {
        case .mode:
            return "Pick what Wijeti should do on this Mac. Every option can be changed later."
        case .arrangement:
            return "With several displays, choose how the same scene should appear on each one."
        case .permissions:
            return "Both are optional. Location lets the Weather HUD follow your city; Accessibility lets the global ⌃⌥⌘ shortcuts reach Wijeti."
        case .finish:
            return "Review your setup. Finishing saves it and opens the Widget Library, where you choose what goes on the desktop."
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(AppGradient.brand)
                Image(systemName: "square.on.square.dashed")
                    .font(.system(size: 17, weight: .light))
                    .foregroundStyle(.white)
            }
            .frame(width: 34, height: 34)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text("Set up Wijeti")
                    .font(.headline)
                Text("Step \(step.rawValue + 1) of \(OnboardingStep.allCases.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                ForEach(OnboardingStep.allCases, id: \.self) { item in
                    Capsule()
                        .fill(item.rawValue <= step.rawValue ? AppTone.accent.color : Color.secondary.opacity(0.22))
                        .frame(width: item == step ? 22 : 7, height: 7)
                }
            }
            .accessibilityLabel("Step \(step.rawValue + 1) of \(OnboardingStep.allCases.count)")
        }
        .padding(.horizontal, AppMetrics.windowGutter)
        .padding(.vertical, 12)
    }

    // MARK: Mode

    private var modeStep: some View {
        VStack(spacing: 8) {
            ForEach(OnboardingMode.allCases) { option in
                choiceRow(
                    title: option.title,
                    detail: option.detail,
                    symbol: option.symbol,
                    selected: mode == option
                ) {
                    mode = option
                }
            }
        }
    }

    // MARK: Arrangement

    private var arrangementStep: some View {
        VStack(spacing: 8) {
            ForEach(DisplayArrangement.allCases, id: \.self) { option in
                Button {
                    arrangement = option
                } label: {
                    HStack(spacing: 14) {
                        ArrangementPreview(arrangement: option)
                            .frame(width: 176, height: 56)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(option.title)
                                .font(.callout.weight(.semibold))
                            Text(arrangementDetail(option))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        selectionMark(arrangement == option)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(choiceBackground(arrangement == option))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(arrangement == option ? [.isSelected] : [])
            }

            if NSScreen.screens.count < 2 {
                Label("This Mac reports one display. The choice is saved for when another is connected.",
                      systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func arrangementDetail(_ arrangement: DisplayArrangement) -> String {
        switch arrangement {
        case .independent: return "Each display plays its own scene from the playlist."
        case .cloned: return "The same scene, playing in step, on every display."
        case .mirrored: return "One scene, with every second display flipped so motion crosses the bezel."
        case .spanned: return "One continuous picture sliced across the whole desktop."
        }
    }

    // MARK: Permissions

    private var permissionsStep: some View {
        VStack(spacing: 10) {
            ForEach(permissionSpecs) { spec in
                permissionRow(spec)
            }
        }
    }

    private func permissionRow(_ spec: PermissionSpec) -> some View {
        let status = probe.status(for: spec)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: spec.id == "location" ? "location" : "keyboard")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(AppTone.accent.color)
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(spec.title).font(.callout.weight(.semibold))
                    statusBadge(status)
                }
                Text(spec.reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 4) {
                if status != .granted {
                    Button(probe.actionTitle(for: spec)) {
                        probe.request(spec)
                    }
                    .controlSize(.small)
                }
                Button("Open Settings…") {
                    _ = probe.openSettings(spec)
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        }
        .padding(12)
        .background(choiceBackground(false))
    }

    private func statusBadge(_ status: PermissionStatus) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(statusColor(status))
                .frame(width: 7, height: 7)
            Text(status.label)
        }
        .font(.system(size: 10, weight: .medium))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(statusColor(status).opacity(0.13)))
        .foregroundStyle(statusColor(status))
    }

    private func statusColor(_ status: PermissionStatus) -> Color {
        switch status {
        case .granted: return .green
        case .notDetermined: return .orange
        case .denied: return .red
        case .unknown: return .secondary
        }
    }

    // MARK: Finish

    private var finishStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(AppTone.accent.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(mode.title).font(.headline)
                    Text(arrangement.title + " displays")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                summaryRow("Display arrangement", arrangement.title)
                summaryRow("Live wallpaper", mode == .widgetsOnly ? "Off" : "On")
                ForEach(permissionSpecs) { spec in
                    HStack(spacing: 8) {
                        Text(spec.title)
                            .font(.callout)
                        Spacer(minLength: 8)
                        statusBadge(probe.status(for: spec))
                    }
                }
            }
            .padding(14)
            .background(choiceBackground(false))

            VStack(alignment: .leading, spacing: 4) {
                Text("Setup is saved to this Mac. You can change the mode in Settings → General, and every permission in Settings → Permissions.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                // The library opens on finish; naming what is in it is the onboarding half of the
                // Network Speed promotion, plus the local-first promise in one sentence.
                Text("The Library opens next. System and Network & IP hold the live readouts, including Network Speed — measured here, never uploaded.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func summaryRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.callout)
            Spacer(minLength: 8)
            Text(value)
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                if step != .mode {
                    Button("Back") { advance(-1) }
                        .buttonStyle(.bordered)
                }
                Spacer(minLength: 8)
                if step == .finish {
                    Button("Not Now") { onFinish(mode, arrangement, false) }
                        .buttonStyle(.bordered)
                    Button("Finish & Open Library") { onFinish(mode, arrangement, true) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Continue") { advance(1) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, AppMetrics.windowGutter)
            .padding(.vertical, 14)
        }
    }

    private func advance(_ delta: Int) {
        let next = min(max(step.rawValue + delta, 0), OnboardingStep.allCases.count - 1)
        if let value = OnboardingStep(rawValue: next) {
            step = value
            if value == .permissions { probe.refresh() }
        }
    }

    // MARK: Shared rows

    private func choiceRow(title: String, detail: String, symbol: String,
                           selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(AppTone.accent.color)
                    .frame(width: 26, height: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout.weight(.semibold))
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                selectionMark(selected)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(choiceBackground(selected))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func selectionMark(_ selected: Bool) -> some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 17))
            .foregroundStyle(selected ? AppTone.accent.color : Color.secondary.opacity(0.4))
            .accessibilityHidden(true)
    }

    private func choiceBackground(_ selected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(selected ? AppTone.accent.color.opacity(0.1) : AppColor.chipFill)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? AppTone.accent.color.opacity(0.55) : Color.clear)
            )
    }
}

/// Small diagrams for the four display arrangements: two screens in every case, with the
/// difference shown by what each screen contains rather than by a paragraph.
private struct ArrangementPreview: View {
    let arrangement: DisplayArrangement

    var body: some View {
        HStack(spacing: arrangement == .spanned ? 0 : 5) {
            switch arrangement {
            case .independent:
                monitor(tint: .blue, label: "1")
                monitor(tint: .purple, label: "2")
            case .cloned:
                monitor(tint: .teal, label: "1")
                monitor(tint: .teal, label: "1")
            case .mirrored:
                monitor(tint: .teal, label: "1")
                monitor(tint: .teal, label: "1").scaleEffect(x: -1)
            case .spanned:
                spanned
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }

    private var spanned: some View {
        ZStack {
            LinearGradient(colors: [.indigo, .pink], startPoint: .leading, endPoint: .trailing)
            HStack(spacing: 0) {
                Color.clear
                Rectangle().fill(.black.opacity(0.25)).frame(width: 2)
                Color.clear
            }
            Image(systemName: "arrow.left.and.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
        }
        .frame(width: 165, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private func monitor(tint: Color, label: String) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(LinearGradient(colors: [tint.opacity(0.85), tint.opacity(0.45)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 80, height: 48)
            .overlay(
                Text(label)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.9))
            )
            .overlay(alignment: .bottom) {
                Capsule()
                    .fill(Color.secondary.opacity(0.4))
                    .frame(width: 18, height: 2)
                    .offset(y: 5)
            }
    }
}
