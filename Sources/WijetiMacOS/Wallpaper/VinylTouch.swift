import AppKit
import SwiftUI
import WijetiCore

/// Touch state for the deck: how far the user has scratched the record, and how far they have
/// lifted the arm. Shared between the small touch window and the stage view that draws the deck.
@MainActor
final class VinylInteraction: ObservableObject {
    nonisolated init() {}

    /// Degrees added to the platter angle by scratching. It stays where the user left it.
    @Published private(set) var scratchOffset: Double = 0
    /// Bumped on every change, so the deck can wake a settled scene and restart its settle timer.
    @Published private(set) var revision = 0
    @Published private(set) var isTouching = false

    /// Lift at the start of the last change, and where the lift is heading (0 on the record).
    private var lift: Double = 0
    private var liftTarget: Double = 0
    private var liftChangedAt = Date()
    private var scratchStart: Double = 0
    private var liftStart: Double = 0
    private static let dropDuration: Double = 0.3

    func beginScratch() {
        scratchStart = scratchOffset
        isTouching = true
    }

    func scratch(by points: Double) {
        scratchOffset = VinylScratch.degrees(from: scratchStart, dragPoints: points)
        bump()
    }

    func endScratch() {
        isTouching = false
        bump()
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

    private func bump() {
        revision &+= 1
    }
}

/// The transparent view over the deck that turns drags into a scratch or an arm lift.
///
/// Unit geometry matches `VinylDeckCanvas`: 1000 × 600 units, disc centred at (440, 398) with a
/// radius of 138, and the arm on the right of x = 600.
struct VinylTouchOverlay: View {
    @ObservedObject var interaction: VinylInteraction
    @State private var mode: Mode?

    private enum Mode { case scratch, arm }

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
                                let centre = CGPoint(x: 440 * u, y: 398 * u)
                                let distance = hypot(start.x - centre.x, start.y - centre.y)
                                if distance <= 150 * u {
                                    mode = .scratch
                                    interaction.beginScratch()
                                } else if start.x >= 600 * u {
                                    mode = .arm
                                    interaction.beginArm(at: Date())
                                }
                            }
                            switch mode {
                            case .scratch:
                                interaction.scratch(by: value.translation.width)
                            case .arm:
                                interaction.dragArm(by: value.translation.height, at: Date())
                            case nil:
                                break
                            }
                        }
                        .onEnded { _ in
                            switch mode {
                            case .scratch: interaction.endScratch()
                            case .arm: interaction.endArm(at: Date())
                            case nil: break
                            }
                            mode = nil
                        }
                )
        }
        .allowsHitTesting(true)
    }
}
