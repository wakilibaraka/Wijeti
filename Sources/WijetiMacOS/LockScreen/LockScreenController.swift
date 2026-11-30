import AppKit
import SwiftUI
import WijetiCore

public struct LockScreenSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var detail: LockScreenDetail

    public init(enabled: Bool = false, detail: LockScreenDetail = .busyOnly) {
        self.enabled = enabled
        self.detail = detail
    }

    private enum CodingKeys: String, CodingKey { case enabled, detail }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        let raw = try container.decodeIfPresent(String.self, forKey: .detail) ?? ""
        detail = LockScreenDetail(rawValue: raw) ?? .busyOnly
    }
}

public final class LockScreenSettingsStore {
    private let url: URL
    public init(url: URL) { self.url = url }

    public func load() -> LockScreenSettings {
        guard let data = try? Data(contentsOf: url),
              let settings = try? JSONDecoder().decode(LockScreenSettings.self, from: data)
        else { return LockScreenSettings() }
        return settings
    }

    public func save(_ settings: LockScreenSettings) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: url, options: .atomic)
    }
}

/// Draws a lock-screen card stack over the login window.
///
/// macOS has no third-party lock-screen widget API, so this is the same technique KatiKati uses:
/// a panel at `screenSaverWindow` level shown while the session reports itself locked. It is an
/// overlay, not the real lock UI — Fast User Switching and FileVault preboot do not show it, which
/// is why every show re-reads the console session instead of trusting a notification alone.
public final class LockScreenController {
    public private(set) var settings: LockScreenSettings
    private let settingsStore: LockScreenSettingsStore
    private let bridge: BridgeHost
    private var panels: [NSPanel] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var started = false

    public init(bridge: BridgeHost, settingsURL: URL) {
        self.bridge = bridge
        settingsStore = LockScreenSettingsStore(url: settingsURL)
        settings = settingsStore.load()
    }

    public var isEnabled: Bool { settings.enabled }

    public func start() {
        guard !started else { return }
        started = true
        let center = DistributedNotificationCenter.default()
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            distributedObservers.append(center.addObserver(
                forName: Notification.Name(name), object: nil, queue: .main
            ) { [weak self] _ in
                self?.syncToSession()
            })
        }
        // A bridge change re-renders an already-visible surface without waiting for a re-lock.
        distributedObservers.append(center.addObserver(
            forName: BridgeContract.katiKatiChanged, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, !self.panels.isEmpty else { return }
            self.show()
        })
        syncToSession()
    }

    public func stop() {
        guard started else { return }
        started = false
        let center = DistributedNotificationCenter.default()
        distributedObservers.forEach { center.removeObserver($0) }
        distributedObservers.removeAll()
        hide()
    }

    public func update(_ mutate: (inout LockScreenSettings) -> Void) {
        var next = settings
        mutate(&next)
        settings = next
        try? settingsStore.save(next)
        syncToSession()
    }

    // MARK: - Session

    private enum SessionState {
        case lockedOnConsole
        case unlockedOrElsewhere

        /// Read from the session dictionary, not from a notification: a notification can arrive
        /// late, and Fast User Switching leaves the screen "locked" for a user who is not here.
        static func current() -> SessionState {
            guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else {
                return .unlockedOrElsewhere
            }
            let onConsole = session["kCGSSessionOnConsoleKey"] as? Bool ?? false
            let locked = session["CGSSessionScreenIsLocked"] as? Bool ?? false
            return onConsole && locked ? .lockedOnConsole : .unlockedOrElsewhere
        }
    }

    private func syncToSession() {
        guard settings.enabled else { hide(); return }
        switch SessionState.current() {
        case .lockedOnConsole: show()
        case .unlockedOrElsewhere: hide()
        }
    }

    // MARK: - Panels

    private func hide() {
        panels.forEach { $0.orderOut(nil); $0.close() }
        panels.removeAll()
    }

    private func show() {
        let snapshot = currentSnapshot()
        let screens = NSScreen.screens
        // Rebuild rather than mutate: the panel content is a value, and a rebuild is cheaper than
        // tracking which card changed.
        hide()
        panels = screens.map { screen in
            let panel = NSPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            panel.isReleasedWhenClosed = false
            panel.contentView = NSHostingView(rootView: LockScreenSurfaceView(snapshot: snapshot))
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            return panel
        }
    }

    struct Snapshot {
        var time: String
        var date: String
        var rows: [LockScreenRow]
        var glances: [LockScreenGlance]
        var nowPlaying: NowPlayingSnapshot?
        var weather: WeatherSnapshot?
    }

    private func currentSnapshot() -> Snapshot {
        let now = Date()
        let katiKati = bridge.katiKatiState
        let shared = katiKati?.sharedData ?? SharedData()
        // The bridge carries data already redacted by its writer; applying the user's own detail
        // setting again is harmless and covers the case where KatiKati is not installed.
        let redacted = shared.redacted(for: settings.detail)
        let rows = LockScreenPolicy.rows(
            from: redacted.calendarEvents,
            now: now,
            detail: settings.detail
        )
        return Snapshot(
            time: Self.clockFormatter.string(from: now),
            date: Self.dateFormatter.string(from: now),
            rows: rows,
            glances: LockScreenPolicy.glances(shared: redacted, now: now),
            nowPlaying: redacted.nowPlaying,
            weather: redacted.weather
        )
    }

    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        formatter.setLocalizedDateFormatFromTemplate("HH:mm")
        return formatter
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return formatter
    }()
}

// MARK: - The surface

private struct LockScreenSurfaceView: View {
    let snapshot: LockScreenController.Snapshot

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            VStack(spacing: 6) {
                Text(snapshot.time)
                    .font(.system(size: 96, weight: .thin, design: .rounded))
                    .monospacedDigit()
                Text(snapshot.date)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
            }
            .foregroundStyle(.white)

            if !snapshot.glances.isEmpty {
                HStack(spacing: 10) {
                    ForEach(snapshot.glances) { glance in
                        Label(glance.text, systemImage: glance.symbol)
                            .font(.system(size: 13, weight: .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.white.opacity(0.12), in: Capsule())
                            .foregroundStyle(.white)
                    }
                }
            }

            cardStack
            Spacer(minLength: 0)
        }
        .padding(60)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            LinearGradient(colors: [.black.opacity(0.55), .black.opacity(0.2)],
                           startPoint: .top, endPoint: .bottom)
        )
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var cardStack: some View {
        if snapshot.nowPlaying?.title != nil || !snapshot.rows.isEmpty || snapshot.weather != nil {
            HStack(alignment: .top, spacing: 14) {
                if let weather = snapshot.weather, let temperature = weather.temperatureCelsius {
                    card {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("WEATHER").font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.6))
                            Text("\(Int(temperature.rounded()))°").font(.system(size: 34, weight: .light))
                            if let place = weather.place {
                                Text(place).font(.caption).foregroundStyle(.white.opacity(0.7))
                            }
                        }
                    }
                }
                if let playing = snapshot.nowPlaying, let title = playing.title {
                    card {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("NOW PLAYING").font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.6))
                            Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            if let artist = playing.artist {
                                Text(artist).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                            }
                        }
                    }
                }
                if !snapshot.rows.isEmpty {
                    card {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("UP NEXT").font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.6))
                            ForEach(snapshot.rows) { row in
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(row.colorRGB.count >= 3
                                              ? Color(red: row.colorRGB[0], green: row.colorRGB[1], blue: row.colorRGB[2])
                                              : .white.opacity(0.5))
                                        .frame(width: 6, height: 6)
                                    Text(row.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                    Spacer(minLength: 6)
                                    if let countdown = row.countdownLabel {
                                        Text(countdown).font(.caption).foregroundStyle(.white.opacity(0.65))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .foregroundStyle(.white)
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(12)
            .frame(minWidth: 170, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 1)
            )
    }
}
