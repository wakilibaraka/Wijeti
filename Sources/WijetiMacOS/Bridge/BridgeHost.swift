import AppKit
import Foundation
import WijetiCore

/// The host's side of the KatiKati bridge.
///
/// Wijeti writes one file and reads one file. It never writes `katikati-state.json`, and it never
/// trusts that file's `pid` without asking the system whether that pid still belongs to KatiKati.
public final class BridgeHost {
    private static let ioLock = NSRecursiveLock()
    public let paths: BridgePaths
    private var heartbeatTimer: Timer?

    public init(paths: BridgePaths = .standard()) {
        self.paths = paths
    }

    /// The state on disk without freshness/liveness filtering. Use only for diagnostics and
    /// connection-state reporting; painting and placement read `katiKatiState`.
    public var rawKatiKatiState: KatiKatiBridgeState? {
        Self.ioLock.lock(); defer { Self.ioLock.unlock() }
        return BridgeFile(url: paths.katiKatiState).read(KatiKatiBridgeState.self)
    }

    /// A fresh snapshot from a running KatiKati. A dead pid or stale timestamp reads as nil, so
    /// old dock bands, clearance rects and weather preferences never keep driving Wijeti.
    public var katiKatiState: KatiKatiBridgeState? {
        let raw = rawKatiKatiState
        guard let raw,
              BridgePeer.status(of: raw.peer,
                                expectedBundleID: BridgeContract.katiKatiBundleID,
                                isAlive: Self.isRunning) == .running,
              BridgeFreshness.isFresh(raw.peer) else { return nil }
        return raw
    }

    /// Companion-card style connection state for the peer.
    public func katiKatiConnectionState(now: TimeInterval = Date().timeIntervalSince1970) -> BridgeConnectionState {
        BridgePeer.connectionState(
            of: rawKatiKatiState?.peer,
            expectedBundleID: BridgeContract.katiKatiBundleID,
            isAlive: Self.isRunning,
            now: now
        )
    }

    /// Live shared data: Wijeti's own weather, calendar and now-playing feeds first, with a
    /// running KatiKati filling any gap (so a closed KatiKati never freezes the lock surface).
    public var sharedData: SharedData {
        let local = NativeFeeds.shared.snapshot()
        let bridged = katiKatiState?.sharedData ?? SharedData()
        return SharedData(
            weather: local.weather ?? bridged.weather,
            nowPlaying: local.nowPlaying ?? bridged.nowPlaying,
            calendarEvents: local.calendarEvents.isEmpty ? bridged.calendarEvents : local.calendarEvents
        )
    }

    // MARK: - Heartbeat and freshness

    /// Rewrites only the peer timestamp every few seconds so a healthy idle app is distinguishable
    /// from one that crashed or hung. Does not post a change notification, so no observer loops.
    public func startHeartbeat() {
        guard heartbeatTimer == nil else { return }
        let timer = Timer(timeInterval: BridgeContract.heartbeatInterval, repeats: true) { [weak self] _ in
            self?.writeHeartbeat()
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        heartbeatTimer = timer
    }

    public func stopHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
    }

    private func writeHeartbeat() {
        Self.ioLock.lock(); defer { Self.ioLock.unlock() }
        guard var state = BridgeFile(url: paths.wijetiState).read(WijetiBridgeState.self) else { return }
        state.peer = Self.ownPeer
        try? BridgeFile(url: paths.wijetiState).write(state)
    }

    public func publish(_ state: WijetiBridgeState) {
        Self.ioLock.lock()
        do {
            try BridgeFile(url: paths.wijetiState).write(state)
        } catch {
            Self.ioLock.unlock()
            NSLog("bridge: could not write %@: %@", paths.wijetiState.lastPathComponent,
                  String(describing: error))
            return
        }
        Self.ioLock.unlock()
        DistributedNotificationCenter.default().postNotificationName(
            BridgeContract.wijetiChanged, object: nil, userInfo: nil, deliverImmediately: true
        )
    }

    public static var ownPeer: BridgePeer {
        BridgePeer(
            pid: ProcessInfo.processInfo.processIdentifier,
            bundleIdentifier: Bundle.main.bundleIdentifier ?? BridgeContract.wijetiBundleID,
            updatedAt: Date().timeIntervalSince1970
        )
    }

    /// The real liveness probe: a pid is only alive when it still belongs to the expected bundle.
    /// A recycled pid therefore reads as stopped, which is the whole point of `BridgePeer.status`.
    public static func isRunning(pid: Int32, bundleIdentifier: String) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return false }
        return app.bundleIdentifier == bundleIdentifier
    }

    public func katiKatiStatus() -> BridgePeerStatus {
        BridgePeer.status(
            of: rawKatiKatiState?.peer,
            expectedBundleID: BridgeContract.katiKatiBundleID,
            isAlive: Self.isRunning
        )
    }

    /// Publishes where the native cards actually are, plus the policy that put them there, in one
    /// write that keeps the rest of the file (claims, wallpaper) intact.
    public func publishWidgets(
        _ widgets: [WidgetPublication],
        layout: WidgetLayoutPublication,
        roles: [String: String] = [:],
        safeAreas: [SafeAreaPublication] = []
    ) {
        Self.ioLock.lock(); defer { Self.ioLock.unlock() }
        var state = BridgeFile(url: paths.wijetiState).read(WijetiBridgeState.self)
            ?? WijetiBridgeState(peer: Self.ownPeer)
        state.peer = Self.ownPeer
        state.widgets = widgets
        state.widgetLayout = layout
        state.widgetRoles = roles
        state.safeAreas = safeAreas
        publish(state)
    }

    /// Publishes the takeover prompt's ownership of the shared surfaces without discarding what
    /// Wijeti already published. The wallpaper engine writes its own claims on every paint, so a
    /// plain overwrite here would lose the widget hand-off within seconds.
    /// Publishes the screen-lock flag without discarding the rest of the file, so KatiKati can
    /// pause live Notch and SideDeck updates while the session is locked.
    public func publishScreenLocked(_ locked: Bool) {
        Self.ioLock.lock(); defer { Self.ioLock.unlock() }
        var state = BridgeFile(url: paths.wijetiState).read(WijetiBridgeState.self)
            ?? WijetiBridgeState(peer: Self.ownPeer)
        guard state.isScreenLocked != locked else { return }
        state.peer = Self.ownPeer
        state.isScreenLocked = locked
        publish(state)
    }

    /// Publishes a user-edited weather preference from Wijeti. KatiKati applies snapshots that
    /// carry `editedAt` once, then republishes its own prefs to the other file.
    public func publishWeatherPreferences(_ preferences: WeatherPreferenceSync?) {
        Self.ioLock.lock(); defer { Self.ioLock.unlock() }
        var state = BridgeFile(url: paths.wijetiState).read(WijetiBridgeState.self)
            ?? WijetiBridgeState(peer: Self.ownPeer)
        state.peer = Self.ownPeer
        guard state.weatherPreferences != preferences else { return }
        state.weatherPreferences = preferences
        publish(state)
    }

    public func claim(_ surfaces: [BridgeSurface]) {
        Self.ioLock.lock(); defer { Self.ioLock.unlock() }
        var state = BridgeFile(url: paths.wijetiState).read(WijetiBridgeState.self)
            ?? WijetiBridgeState(peer: Self.ownPeer)
        state.peer = Self.ownPeer
        state.claimedSurfaces = BridgeClaimMerge.adding(surfaces, to: state.claimedSurfaces)
        publish(state)
    }
}

/// Claim lists are merged in a canonical order so the published JSON (and its diff) is stable.
public enum BridgeClaimMerge {
    public static func adding(_ surfaces: [BridgeSurface], to existing: [BridgeSurface]) -> [BridgeSurface] {
        let wanted = Set(existing).union(surfaces)
        return BridgeSurface.allCases.filter { wanted.contains($0) }
    }

    public static func removing(_ surfaces: [BridgeSurface], from existing: [BridgeSurface]) -> [BridgeSurface] {
        let dropped = Set(surfaces)
        return BridgeSurface.allCases.filter { existing.contains($0) && !dropped.contains($0) }
    }
}
