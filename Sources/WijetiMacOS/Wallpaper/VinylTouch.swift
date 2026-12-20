import AppKit
import SwiftUI
import WijetiCore

/// Touch state for the deck: how far the user has scratched the record, how far they have lifted
/// the arm, and the transport commands a tap on the deck's buttons sends.
@MainActor
final class VinylInteraction: ObservableObject {
    nonisolated init() {}

    /// Bumped on every change, so the deck can wake a settled scene and restart its settle timer.
    @Published private(set) var revision = 0
    @Published private(set) var isTouching = false

    /// Sends a play/pause/skip command to the system media session.
    var onTransport: ((MediaRemoteCommand) -> Void)?

    private var rotor = VinylScratchRotor()
    private var lift: Double = 0
    private var liftTarget: Double = 0
    private var liftChangedAt = Date()
    private var scratchStart: Double = 0
    private var scratchLastAt = Date()
    private var liftStart: Double = 0

    private static let dropDuration: Double = 0.3

    func beginScratch(at date: Date) {
        rotor.begin(at: date)
        scratchStart = rotor.base
        scratchLastAt = date
        isTouching = true
    }

    /// A sideways drag, in points, since the last call.
    func scratch(by points: Double, at date: Date) {
        let delta = VinylScratch.degrees(from: 0, dragPoints: points)
        rotor.drag(delta: delta, dt: date.timeIntervalSince(scratchLastAt))
        scratchLastAt = date
        bump()
    }

    /// The user let go: the record coasts a little, then eases back to the playback position.
    func endScratch(at date: Date) {
        rotor.release(at: date)
        isTouching = false
        bump()
    }

    /// Degrees added to the platter right now.
    func resolvedScratch(at date: Date) -> Double {
        rotor.offset(at: date)
    }

    func beginArm(at date: Date) {
        lift = resolvedLift(at: date)
        liftStart = lift
        liftTarget = lift
        isTouching = true
    }

    func dragArm(by points: Double, at date: Date) {
        liftTarget = VinylScratch.lift(from: liftStart, dragPoints: points)
        liftChangedAt = date
        bump()
    }

    /// On release the arm settles back onto the groove it is over.
    func endArm(at date: Date) {
        lift = resolvedLift(at: date)
        liftTarget = 0
        liftChangedAt = date
        isTouching = false
        bump()
    }

    /// The lift right now, eased so lifting and dropping are smooth.
    func resolvedLift(at date: Date) -> Double {
        let fraction = min(max(date.timeIntervalSince(liftChangedAt) / Self.dropDuration, 0), 1)
        let smoothed = fraction * fraction * (3 - 2 * fraction)
        return lift + (liftTarget - lift) * smoothed
    }

    func sendTransport(_ command: MediaRemoteCommand) {
        onTransport?(command)
    }

    private func bump() {
        revision &+= 1
    }
}

/// The transparent view over the deck that turns drags into a scratch or an arm lift, and taps on
/// the deck's buttons into transport commands.
///
/// Unit geometry matches `VinylDeckCanvas`: 1000 × 600 units, disc centred at (440, 398) with a
/// radius of 138, and the arm on the right of x = 600. The drawn controls sit along y = 510.
struct VinylTouchOverlay: View {
    @ObservedObject var interaction: VinylInteraction
    @State private var mode: Mode?
    @State private var pendingCommand: MediaRemoteCommand?

    private enum Mode { case scratch, arm, control }

    /// The transport buttons drawn on the plinth, in unit coordinates.
    private static let powerCentre = CGPoint(x: 840, y: 510)
    private static let previousCentre = CGPoint(x: 660, y: 510)
    private static let nextCentre = CGPoint(x: 700, y: 510)
    private static let buttonRadius: CGFloat = 24

    var body: some View {
        GeometryReader { geo in
            let u = geo.size.width / 1000
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { value in
                            if mode == nil {
                                let start = value.startLocation
                                if let command = Self.command(at: start, u: u) {
                                    mode = .control
                                    pendingCommand = command
                                    return
                                }
                                let centre = CGPoint(x: 440 * u, y: 398 * u)
                                let distance = hypot(start.x - centre.x, start.y - centre.y)
                                if distance <= 150 * u {
                                    mode = .scratch
                                    interaction.beginScratch(at: Date())
                                } else if start.x >= 600 * u {
                                    mode = .arm
                                    interaction.beginArm(at: Date())
                                }
                            }
                            switch mode {
                            case .scratch:
                                interaction.scratch(by: value.translation.width, at: Date())
                            case .arm:
                                interaction.dragArm(by: value.translation.height, at: Date())
                            case .control, nil:
                                break
                            }
                        }
                        .onEnded { value in
                            switch mode {
                            case .scratch:
                                interaction.endScratch(at: Date())
                            case .arm:
                                interaction.endArm(at: Date())
                            case .control:
                                // A tap, not a drag: fire only when the finger stayed on the button.
                                let moved = hypot(value.translation.width, value.translation.height)
                                if moved < 4 * u, let command = pendingCommand {
                                    interaction.sendTransport(command)
                                }
                            case nil:
                                break
                            }
                            mode = nil
                            pendingCommand = nil
                        }
                )
        }
        .allowsHitTesting(true)
    }

    private static func command(at point: CGPoint, u: CGFloat) -> MediaRemoteCommand? {
        let radius = buttonRadius * u
        func hit(_ centre: CGPoint) -> Bool {
            hypot(point.x - centre.x * u, point.y - centre.y * u) <= radius
        }
        if hit(powerCentre) { return .togglePlayPause }
        if hit(previousCentre) { return .previousTrack }
        if hit(nextCentre) { return .nextTrack }
        return nil
    }
}
