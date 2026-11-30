import Foundation

/// The surfaces Wijeti can take over from KatiKati.
///
/// `wallpaper` and `desktopWidgets` are *contested*: both apps paint them at once when KatiKati is
/// running, so they are ticked by default. `lockScreen` is offered, never assumed: hand-off of a
/// wallpaper must not silently hand over the lock screen too, and both apps' cards read the same
/// bridge data, so overlap costs nothing until the user says otherwise.
public enum TakeoverSurface: String, CaseIterable, Codable, Identifiable, Sendable {
    case wallpaper
    case desktopWidgets
    case lockScreen

    public var id: String { rawValue }

    public var bridgeSurface: BridgeSurface {
        switch self {
        case .wallpaper: return .wallpaper
        case .desktopWidgets: return .desktopWidgets
        case .lockScreen: return .lockScreen
        }
    }

    /// Whether KatiKati and Wijeti draw this surface over each other. Only contested surfaces make
    /// up the "overlap" the prompt reports and pre-selects.
    public var isContested: Bool {
        switch self {
        case .wallpaper, .desktopWidgets: return true
        case .lockScreen: return false
        }
    }

    public var title: String {
        switch self {
        case .wallpaper: return "Live wallpaper"
        case .desktopWidgets: return "Desktop widgets"
        case .lockScreen: return "Lock screen"
        }
    }

    public var detail: String {
        switch self {
        case .wallpaper:
            return "Wijeti paints the moving scene; KatiKati stops changing your desktop picture."
        case .desktopWidgets:
            return "Wijeti's widgets show on the desktop; KatiKati's desktop boxes step aside."
        case .lockScreen:
            return "Wijeti's cards show over the lock UI; KatiKati's lock cards stay off."
        }
    }
}

/// What Wijeti learned about KatiKati, and which of the shared surfaces are still contested.
///
/// `peerStatus` comes from the bridge's live pid check, never a stored flag: a KatiKati that is
/// installed but not running has no overlap, and a pid recycled by another process reads stopped.
public struct TakeoverAssessment: Equatable, Sendable {
    public var peerStatus: BridgePeerStatus
    public var delegatedSurfaces: [BridgeSurface]

    public init(peerStatus: BridgePeerStatus, delegatedSurfaces: [BridgeSurface]) {
        self.peerStatus = peerStatus
        self.delegatedSurfaces = delegatedSurfaces
    }

    /// Contested surfaces KatiKati still owns while it is running. Empty when KatiKati is not
    /// running or has already handed everything over.
    public var overlap: [TakeoverSurface] {
        guard peerStatus == .running else { return [] }
        return TakeoverSurface.allCases.filter {
            $0.isContested && !delegatedSurfaces.contains($0.bridgeSurface)
        }
    }

    public var needsTakeover: Bool { !overlap.isEmpty }
}

/// Claim lists are merged in a canonical order so the published JSON (and its diff) is stable, and
/// so a claim made by the takeover prompt is not erased when the wallpaper engine publishes its
/// own state a second later.
public enum BridgeClaimMerge {
    public static func adding(
        _ surfaces: [BridgeSurface],
        to existing: [BridgeSurface]
    ) -> [BridgeSurface] {
        let wanted = Set(existing).union(surfaces)
        return BridgeSurface.allCases.filter { wanted.contains($0) }
    }

    public static func removing(
        _ surfaces: [BridgeSurface],
        from existing: [BridgeSurface]
    ) -> [BridgeSurface] {
        let dropped = Set(surfaces)
        return BridgeSurface.allCases.filter { existing.contains($0) && !dropped.contains($0) }
    }
}
