import AppKit
import SwiftUI
import WijetiCore

/// Asks the user whether Wijeti should replace KatiKati for the two surfaces both apps paint.
///
/// The overlap is real: KatiKati runs its own dynamic wallpaper and desktop canvas, and Wijeti
/// runs a video wallpaper and its widget page. Rather than let both draw and fight, Wijeti detects
/// a running KatiKati that has not handed the surfaces over and offers a single explicit choice.
public final class TakeoverWindowController: NSObject, NSWindowDelegate {
    /// Set once the user takes at least one surface. No further automatic prompts.
    static let completedKey = "KatiKatiTakeoverCompleted"
    /// "Not Now" suppresses automatic prompts for a week; the takeover is still reachable from
    /// Settings → Advanced's "Review KatiKati hand-off" row in the meantime.
    static let snoozedKey = "KatiKatiTakeoverSnoozedUntil"
    static let snoozeInterval: TimeInterval = 7 * 24 * 60 * 60

    private var window: NSWindow?
    private let host: HostApp
    private let bridge: BridgeHost
    private let defaults: UserDefaults
    private var showingAssessment = TakeoverAssessment(peerStatus: .notInstalled, delegatedSurfaces: [])

    public init(host: HostApp, bridge: BridgeHost = BridgeHost(), defaults: UserDefaults = .standard) {
        self.host = host
        self.bridge = bridge
        self.defaults = defaults
        super.init()
    }

    public var isVisible: Bool { window?.isVisible == true }

    /// Reads KatiKati's published state and asks the system whether its pid still belongs to
    /// KatiKati. Never infers ownership from a clock or a stored boolean.
    public func assessment() -> TakeoverAssessment {
        TakeoverAssessment(
            peerStatus: bridge.katiKatiStatus(),
            delegatedSurfaces: bridge.katiKatiState?.delegatedSurfaces ?? []
        )
    }

    @MainActor
    public func showIfNeeded() {
        let current = assessment()
        NSLog(
            "takeover: KatiKati=%@ delegated=%@ overlap=%@",
            current.peerStatus.rawValue,
            current.delegatedSurfaces.map(\.rawValue).joined(separator: ","),
            current.overlap.map(\.rawValue).joined(separator: ",")
        )
        guard current.needsTakeover else { return }
        guard !defaults.bool(forKey: Self.completedKey) else { return }
        if let until = defaults.object(forKey: Self.snoozedKey) as? Date, until > Date() { return }
        show(current)
    }

    /// `force` is for Settings and the `--show-takeover` live check: it shows the sheet even when
    /// the overlap is gone, so the copy can be reviewed on a machine without KatiKati running.
    @MainActor
    public func show(force: Bool = false) {
        let current = assessment()
        guard force || current.needsTakeover else { return }
        show(current)
    }

    @MainActor
    private func show(_ current: TakeoverAssessment) {
        showingAssessment = current
        let initial = current.needsTakeover ? Set(current.overlap) : Set(TakeoverSurface.allCases)

        if window == nil {
            let content = TakeoverView(
                peerStatus: current.peerStatus,
                initiallySelected: initial,
                onTakeOver: { [weak self] surfaces in self?.takeOver(surfaces) },
                onNotNow: { [weak self] in self?.deferPrompt() },
                onOpenKatiKati: { TakeoverWindowController.openKatiKati() }
            )
            let hosting = FixedSizedHostingController(rootView: content)
            hosting.sizingOptions = []
            let window = NSWindow(contentViewController: hosting)
            window.title = "Wijeti and KatiKati"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.titlebarAppearsTransparent = false
            window.titleVisibility = .visible
            window.isMovableByWindowBackground = false
            window.minSize = NSSize(width: 620, height: 450)
            window.setContentSize(NSSize(width: 620, height: 470))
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
        window.setFrameTopLeftPoint(NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2 + size.height
        ))
    }

    /// Closing with the red button means "not now": it must never silently take a surface over.
    /// The snooze is recorded here, and the window closes; `deferPrompt` must not close it again.
    @MainActor
    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        snooze()
        return true
    }

    /// Renders the window for `--capture-ui` and live checks.
    @MainActor
    public func snapshotWindowImage() -> NSImage? {
        WindowSnapshot.capture(window)
    }

    // MARK: - Actions

    @MainActor
    private func takeOver(_ surfaces: Set<TakeoverSurface>) {
        let ordered = TakeoverSurface.allCases.filter { surfaces.contains($0) }
        guard !ordered.isEmpty else { return }
        let bridgeSurfaces = ordered.map(\.bridgeSurface)

        // 1. Record the hand-off in KatiKati's own delegation keys. It reads the same keys its
        //    Settings → Advanced → Wijeti rows write, so there is no second source of truth.
        TakeoverHandoff.delegateToWijeti(bridgeSurfaces)

        // 2. Claim the surfaces in the bridge this app already writes.
        bridge.claim(bridgeSurfaces)

        // 3. Apply them on Wijeti's side. An empty video playlist would blank the desktop, so the
        //    wallpaper stays off until a scene exists; the library is the place to add one.
        if surfaces.contains(.wallpaper) {
            if host.videoWallpaper.playlistCount > 0 {
                MainActor.assumeIsolated {
                    host.deactivateOtherWallpaperEngines(except: .video)
                    host.videoWallpaper.setEnabled(true)
                }
                NSLog("takeover: live wallpaper enabled (%d scene(s))", host.videoWallpaper.playlistCount)
            } else {
                NSLog("takeover: no scenes in the playlist; wallpaper stays off until one is added")
            }
        }
        if surfaces.contains(.desktopWidgets) {
            host.enableAllVisibleNow()
            NSLog("takeover: desktop widgets enabled (%d widget(s))", host.visibleWidgetIDs.count)
        }
        if surfaces.contains(.lockScreen) {
            // KatiKati publishes its lock cards already redacted to its own detail setting, so the
            // same detail carries over rather than Wijeti defaulting to "Busy" behind the user's
            // back. KatiKati stops drawing its cards through the delegation key written above.
            let detail = bridge.katiKatiState?.lockScreen.detail ?? .busyOnly
            host.lockScreen.update { $0.enabled = true; $0.detail = detail }
            NSLog("takeover: lock screen cards enabled (detail=%@)", detail.rawValue)
        }

        defaults.set(true, forKey: Self.completedKey)
        defaults.removeObject(forKey: Self.snoozedKey)
        NSLog(
            "takeover: took over %@; KatiKati still needs to read its delegation keys",
            ordered.map(\.rawValue).joined(separator: ",")
        )
        window?.close()
    }

    /// The prompt's Take Over button, without the prompt. `--take-over` drives the live check with
    /// it, so a headless run writes exactly the delegation keys and claims a click would.
    @MainActor
    public func takeOverAll() {
        takeOver(Set(TakeoverSurface.allCases))
    }

    @MainActor
    private func deferPrompt() {
        snooze()
        window?.close()
    }

    @MainActor
    private func snooze() {
        defaults.set(Date().addingTimeInterval(Self.snoozeInterval), forKey: Self.snoozedKey)
    }

    static func openKatiKati() {
        let bundleID = BridgeContract.katiKatiBundleID
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            running.activate(options: [.activateAllWindows])
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            NSLog("takeover: KatiKati is not installed where Launch Services can find it")
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

/// Writes KatiKati's per-surface delegation preferences and wakes it up so a running KatiKati can
/// reconcile. The preference keys are the ones `SurfaceDelegation` reads in KatiKati, so the value
/// survives independent of this prompt.
enum TakeoverHandoff {
    static func delegateToWijeti(_ surfaces: [BridgeSurface]) {
        let appID = BridgeContract.katiKatiBundleID as CFString
        for surface in surfaces {
            // Use the KatiKati spelling of the key, which is also what its Settings rows write.
            let key = "com.katikati.wijeti.delegated.\(surface.rawValue)" as CFString
            CFPreferencesSetValue(
                key,
                kCFBooleanTrue,
                appID,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            )
        }
        CFPreferencesSynchronize(appID, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        DistributedNotificationCenter.default().postNotificationName(
            TakeoverHandoff.changedNotification,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    static let changedNotification = Notification.Name("com.katikati.surfaceDelegationChanged")
}

// MARK: - View

private struct TakeoverView: View {
    let peerStatus: BridgePeerStatus
    let initiallySelected: Set<TakeoverSurface>
    let onTakeOver: (Set<TakeoverSurface>) -> Void
    let onNotNow: () -> Void
    let onOpenKatiKati: () -> Void

    @State private var selected: Set<TakeoverSurface>

    init(
        peerStatus: BridgePeerStatus,
        initiallySelected: Set<TakeoverSurface>,
        onTakeOver: @escaping (Set<TakeoverSurface>) -> Void,
        onNotNow: @escaping () -> Void,
        onOpenKatiKati: @escaping () -> Void
    ) {
        self.peerStatus = peerStatus
        self.initiallySelected = initiallySelected
        self.onTakeOver = onTakeOver
        self.onNotNow = onNotNow
        self.onOpenKatiKati = onOpenKatiKati
        _selected = State(initialValue: initiallySelected)
    }

    private var isRunning: Bool { peerStatus == .running }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                Text("Both apps can draw your desktop")
                    .font(.system(size: 22, weight: .semibold))
                Text(copy)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 8) {
                    ForEach(TakeoverSurface.allCases) { surface in
                        SurfaceRow(
                            surface: surface,
                            isSelected: selected.contains(surface),
                            onToggle: { toggle(surface) }
                        )
                    }
                }
                .padding(.top, 2)

                Label(
                    "This writes KatiKati's Settings → Advanced → Wijeti hand-off. If KatiKati keeps painting, reopen it once so it reads the change.",
                    systemImage: "info.circle"
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            Divider()
            footer
        }
        .frame(width: 620, height: 470)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.accentColor.opacity(0.16))
                .frame(width: 40, height: 40)
                .overlay(
                    Image(systemName: "arrow.left.arrow.right.square")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                )
            VStack(alignment: .leading, spacing: 1) {
                Text("Wijeti and KatiKati")
                    .font(.system(size: 13, weight: .semibold))
                Text(isRunning ? "KatiKati is running" : "KatiKati hand-off")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Circle()
                .fill(isRunning ? Color.orange : Color.secondary.opacity(0.4))
                .frame(width: 8, height: 8)
            Text(isRunning ? "Overlap detected" : "No overlap right now")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Open KatiKati", action: onOpenKatiKati)
            Spacer()
            Button("Not Now", action: onNotNow)
                .keyboardShortcut(.cancelAction)
            Button("Take Over", action: { onTakeOver(selected) })
                .keyboardShortcut(.defaultAction)
                .disabled(selected.isEmpty)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    private var copy: String {
        if isRunning {
            return "KatiKati is also running. Both apps are drawing the wallpaper and desktop widgets, so they can overwrite each other. Let Wijeti take these surfaces over, or leave them with KatiKati for now."
        }
        return "KatiKati can share your desktop with Wijeti. Choose which surfaces Wijeti should own; KatiKati's hand-off settings are updated to match."
    }

    private func toggle(_ surface: TakeoverSurface) {
        if selected.contains(surface) {
            selected.remove(surface)
        } else {
            selected.insert(surface)
        }
    }
}

private struct SurfaceRow: View {
    let surface: TakeoverSurface
    let isSelected: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(surface.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(surface.detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.1) : Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(
                        isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.1),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
    }
}
