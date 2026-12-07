import Foundation

/// A widget that is currently visible, reduced to what the policy needs.
public struct RolePolicyWidget: Equatable, Sendable {
    public var id: String
    public var role: WidgetRole

    public init(id: String, role: WidgetRole) {
        self.id = id
        self.role = role
    }
}

/// Decides which visible widgets must give up their role to another surface.
///
/// Pure and idempotent: it always describes the state the desktop *should* be in, and the caller
/// remembers what it already hid so a re-enabled widget is not fought on every poll.
public enum WidgetRolePolicy {
    public static func duplicable(kind: NativeWidgetKind) -> Bool {
        switch kind {
        case .weather, .flipClock, .photo, .crypto, .calendar: return true
        default: return false
        }
    }

    public struct Decision: Equatable, Sendable {
        public var id: String
        public var role: WidgetRole
        public var reason: String

        public init(id: String, role: WidgetRole, reason: String) {
            self.id = id
            self.role = role
            self.reason = reason
        }
    }

    /// - Parameters:
    ///   - visible: every widget currently visible on at least one display.
    ///   - depthActive: a Depth Scene is on, so the Depth Clock owns the upper-center band.
    ///   - musicDockVisible: the frosted Music Dock is on screen.
    ///   - onboardingRetired: the starter card was retired on an earlier run. A *visible*
    ///     onboarding card still means the hide never landed, so it is offered again; once it
    ///     is actually hidden it disappears from `visible` and no decision is produced.
    ///   - vinylActive: the Vinyl turntable surface is on. It shows the same track, with live
    ///     artwork on the label and sleeve, so it owns `nowPlaying` even when the Music Dock is
    ///     hidden by it.
    public static func decisions(
        visible: [RolePolicyWidget],
        depthActive: Bool,
        musicDockVisible: Bool,
        onboardingRetired: Bool,
        vinylActive: Bool = false
    ) -> [Decision] {
        var result: [Decision] = []

        if vinylActive {
            result += visible
                .filter { $0.role == .nowPlaying }
                .map {
                    Decision(
                        id: $0.id,
                        role: $0.role,
                        reason: "the Vinyl turntable already owns now-playing"
                    )
                }
        } else if musicDockVisible {
            result += visible
                .filter { $0.role == .nowPlaying }
                .map {
                    Decision(
                        id: $0.id,
                        role: $0.role,
                        reason: "the Music Dock already owns now-playing"
                    )
                }
        }

        let others = visible.filter { $0.role != .onboarding }
        if depthActive || others.count > 2 {
            result += visible
                .filter { $0.role == .onboarding }
                .map {
                    Decision(
                        id: $0.id,
                        role: $0.role,
                        reason: depthActive
                            ? "a Depth Scene replaced the starter example"
                            : "more than two widgets are enabled"
                    )
                }
        }

        return result
    }
}
