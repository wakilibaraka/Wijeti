import Foundation

/// The two surfaces that both KatiKati and Wijeti can paint, and that therefore overlap when both
/// apps are installed. Lock-screen cards and display appearance are deliberately not here: taking
/// over a wallpaper must never silently take the lock screen too.
public enum TakeoverSurface: String, CaseIterable, Codable, Identifiable, Sendable {
    case wallpaper
    case desktopWidgets

    public var id: String { rawValue }

    public var bridgeSurface: BridgeSurface {
        switch self {
        case .wallpaper: return .wallpaper
        case .desktopWidgets: return .desktopWidgets
        }
    }

    public var title: String {
        switch self {
        case .wallpaper: return "Live wallpaper"
        case .desktopWidgets: return "Desktop widgets"
        }
    }

    public var detail: String {
        switch self {
        case .wallpaper:
            return "Wijeti paints the moving scene; KatiKati stops changing your desktop picture."
        case .desktopWidgets:
            return "Wijeti's widgets show on the desktop; KatiKati's desktop boxes step aside."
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

    /// Surfaces KatiKati still owns while it is running. Empty when KatiKati is not running or has
    /// already handed everything over.
    public var overlap: [TakeoverSurface] {
        guard peerStatus == .running else { return [] }
        return TakeoverSurface.allCases.filter { !delegatedSurfaces.contains($0.bridgeSurface) }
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
