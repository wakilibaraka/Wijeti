import AppKit
import Foundation
import WijetiCore

/// The host's side of the KatiKati bridge.
///
/// Wijeti writes one file and reads one file. It never writes `katikati-state.json`, and it never
/// trusts that file's `pid` without asking the system whether that pid still belongs to KatiKati.
public final class BridgeHost {
    public let paths: BridgePaths

    public init(paths: BridgePaths = .standard()) {
        self.paths = paths
    }

    public var katiKatiState: KatiKatiBridgeState? {
        BridgeFile(url: paths.katiKatiState).read(KatiKatiBridgeState.self)
    }

    public func publish(_ state: WijetiBridgeState) {
        do {
            try BridgeFile(url: paths.wijetiState).write(state)
        } catch {
            NSLog("bridge: could not write %@: %@", paths.wijetiState.lastPathComponent,
                  String(describing: error))
            return
        }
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
            of: katiKatiState?.peer,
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
    public func claim(_ surfaces: [BridgeSurface]) {
        var state = BridgeFile(url: paths.wijetiState).read(WijetiBridgeState.self)
            ?? WijetiBridgeState(peer: Self.ownPeer)
        state.peer = Self.ownPeer
        state.claimedSurfaces = BridgeClaimMerge.adding(surfaces, to: state.claimedSurfaces)
        publish(state)
    }
}
