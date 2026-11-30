import CoreGraphics
import Foundation

/// A window that may be covering the desktop. Bounds are in AppKit's global screen space.
public struct OccludingWindow: Equatable, Sendable {
    public let frame: CGRect
    public let bundleID: String?
    public let ownerName: String

    public init(frame: CGRect, bundleID: String?, ownerName: String) {
        self.frame = frame
        self.bundleID = bundleID
        self.ownerName = ownerName
    }

    func matches(_ ignored: Set<String>) -> Bool {
        guard !ignored.isEmpty else { return false }
        let id = bundleID?.lowercased()
        let name = ownerName.lowercased()
        return ignored.contains { entry in
            entry == id || entry == name
        }
    }
}

public struct OcclusionReport: Equatable, Sendable {
    /// Fraction of the display covered by windows that count, 0…1.
    public let coverage: Double
    /// The same fraction per owning app, keyed by bundle id (or owner name when there is none).
    public let perApp: [String: Double]

    public init(coverage: Double, perApp: [String: Double]) {
        self.coverage = coverage
        self.perApp = perApp
    }

    public static let none = OcclusionReport(coverage: 0, perApp: [:])
}

/// Measures how much of a display is hidden behind normal windows.
///
/// Sampling a grid instead of solving rectangle unions keeps the answer cheap enough to run
/// every few seconds, and makes edge cases (transparent overlays, oddly stacked windows)
/// behave predictably: a point counts as covered when any qualifying window contains it.
public enum OcclusionCalculator {
    /// 48×48 points on a 4K display is a 16-pixel pitch — fine enough that a 60 % threshold
    /// is not off by more than a couple of percent.
    public static let sampleGrid = 48

    public static func report(
        display: CGRect,
        windows: [OccludingWindow],
        ignored: Set<String> = []
    ) -> OcclusionReport {
        guard display.width > 0, display.height > 0, !windows.isEmpty else { return .none }

        // Ignore anything that does not intersect this display at all, and windows the user
        // asked us to ignore (transparent overlay utilities, always-on-top HUDs).
        let candidates = windows.filter { window in
            !window.matches(ignored) && window.frame.intersects(display)
        }
        guard !candidates.isEmpty else { return .none }

        var covered = 0
        var perAppCounts: [String: Int] = [:]
        let steps = sampleGrid
        let total = steps * steps
        let cellWidth = display.width / CGFloat(steps)
        let cellHeight = display.height / CGFloat(steps)

        for row in 0..<steps {
            let y = display.minY + (CGFloat(row) + 0.5) * cellHeight
            for column in 0..<steps {
                let x = display.minX + (CGFloat(column) + 0.5) * cellWidth
                let point = CGPoint(x: x, y: y)
                var isCovered = false
                for window in candidates where window.frame.contains(point) {
                    isCovered = true
                    let key = window.bundleID ?? window.ownerName
                    perAppCounts[key, default: 0] += 1
                }
                if isCovered { covered += 1 }
            }
        }

        let perApp = perAppCounts.mapValues { Double($0) / Double(total) }
        return OcclusionReport(coverage: Double(covered) / Double(total), perApp: perApp)
    }

    /// The worst coverage of any display: playback pauses when a single screen is hidden, not
    /// only when every screen is.
    public static func worstCoverage(_ reports: [OcclusionReport]) -> Double {
        reports.map(\.coverage).max() ?? 0
    }
}
