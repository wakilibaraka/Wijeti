import AppKit
import Foundation
import SwiftUI
import WijetiCore
import WijetiMacOS

extension SnapGen {
    /// Livecheck harness: writes a KatiKati bridge block — including a synthetic dock band — into
    /// the (isolated) home, lays the real native canvas out inside the dock-trimmed work area,
    /// prints the placement invariants it proved, and saves the render as a PNG.
    ///
    /// The dock band is drawn as a red strip at the bottom of the image, so the PNG shows the
    /// cards stopping above it instead of the claim being taken on trust.
    @MainActor
    static func nativeWidgetsProof(
        to url: URL,
        dockBand: Double = 0,
        overlap: WidgetOverlap = .spread,
        clearance: DockClearance = .keepClear,
        bridgeDirectory: URL? = nil
    ) {
        let screenSize = CGSize(width: 1440, height: 900)
        let band = dockBand > 0
            ? DockBand(
                displayUUID: "synthetic-livecheck",
                rect: BridgeRect(x: 0, y: 0, width: screenSize.width, height: dockBand),
                edge: "bottom",
                updatedAt: Date().timeIntervalSince1970
            )
            : nil

        let paths: BridgePaths
        if let bridgeDirectory {
            paths = BridgePaths(directory: bridgeDirectory)
        } else {
            let home = NSHomeDirectory()
            let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory()).canonicalPathURL.path
            let isIsolated = home.hasPrefix("/tmp/")
                || home.hasPrefix("/private/tmp/")
                || home.hasPrefix("/var/folders/")
                || home.hasPrefix("/private/var/folders/")
                || home.hasPrefix(tempRoot)
            guard isIsolated else {
                FileHandle.standardError.write(
                    Data("SnapGen: refusing to write KatiKati bridge state into live HOME (\(home)). Pass --bridge-dir <tmp> or run with isolated HOME.\n".utf8)
                )
                exit(2)
            }
            paths = BridgePaths.standard()
        }
        try? FileManager.default.createDirectory(at: paths.directory, withIntermediateDirectories: true)
        let state = KatiKatiBridgeState(
            peer: BridgePeer(
                pid: ProcessInfo.processInfo.processIdentifier,
                bundleIdentifier: "com.katikati.app",
                updatedAt: Date().timeIntervalSince1970
            ),
            sharedData: SharedData(
                weather: WeatherSnapshot(
                    temperatureCelsius: 17, symbol: "cloud.fill", condition: "Cloudy",
                    place: "Porto", units: "metric"
                ),
                nowPlaying: NowPlayingSnapshot(
                    title: "Teardrop", artist: "Massive Attack", album: "Mezzanine",
                    isPlaying: true, elapsed: 12, duration: 300
                ),
                calendarEvents: []
            ),
            dockBands: band.map { [$0] } ?? [],
            widgetLayout: WidgetLayoutPublication(
                dockClearance: clearance.rawValue, overlap: overlap.rawValue
            )
        )
        do {
            try JSONEncoder().encode(state).write(to: paths.katiKatiState)
        } catch {
            print("bridge write failed: \(error)")
        }

        let bridge = BridgeHost(paths: paths)
        let stored = bridge.katiKatiState
        print("bridge read: bands=\(stored?.dockBands.count ?? 0) "
            + "policy=\(stored?.widgetLayout.dockClearance ?? "nil") "
            + "overlap=\(stored?.widgetLayout.overlap ?? "nil")")

        // The same rule the running app uses: the whole visible frame, dock band and all.
        let area = WidgetWorkArea.area(
            screen: CGRect(origin: .zero, size: screenSize),
            visible: CGRect(origin: .zero, size: screenSize)
        )
        let canvas = NativeWidgetSize(width: area.width, height: area.height)
        let kinds = NativeWidgetKind.allCases
        let placements = NativeWidgetLayout.placements(for: kinds, canvas: canvas, overlap: overlap)

        var overlappingPairs = 0
        for (index, a) in placements.enumerated() {
            for b in placements.dropFirst(index + 1) where a.x < b.x + b.width && b.x < a.x + a.width
                && a.y < b.y + b.height && b.y < a.y + a.height {
                overlappingPairs += 1
            }
        }
        let inside = placements.filter {
            $0.x >= 0 && $0.y >= 0
                && $0.x + $0.width <= canvas.width + 0.5
                && $0.y + $0.height <= canvas.height + 0.5
        }.count
        let covered = placements.filter { card in
            // Top-left placement -> Cocoa frame, then the shared "is it behind the dock" test.
            let cocoa = BridgeRect(
                x: area.minX + card.x,
                y: area.maxY - card.y - card.height,
                width: card.width,
                height: card.height
            )
            return WidgetPlacementRules.isCovered(
                cocoa, by: stored?.dockBands ?? [], on: BridgeRect(x: 0, y: 0, width: screenSize.width, height: screenSize.height)
            )
        }.count

        print("native proof: placements=\(placements.count) overlaps=\(overlappingPairs) "
            + "inside=\(inside)/\(placements.count) dockCovered=\(covered) "
            + "work=\(Int(area.width))x\(Int(area.height)) dock=\(Int(dockBand))pt "
            + "policy=\(clearance.rawValue) overlap=\(overlap.rawValue) screen=\(Int(screenSize.width))x\(Int(screenSize.height))")

        // Mirror the app's own switch: the GPU card is the only reason to read the driver.
        let live = NativeWidgetCanvasController.liveData(
            from: bridge,
            includeGPU: NativeWidgetKind.requestsGPU(kinds),
            includeTelemetry: NativeWidgetKind.requestsTelemetry(kinds),
            includeNetwork: NativeWidgetKind.requestsNetworkRate(kinds),
            includeHostMetrics: true,
            includePhoto: true
        )
        let hosting = NSHostingView(rootView: NativeWidgetCanvasView(
            placements: placements,
            data: live,
            date: Date()
        ))
        hosting.frame = NSRect(x: 0, y: 0, width: area.width, height: area.height)
        hosting.layoutSubtreeIfNeeded()

        guard let cards = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            print("native canvas: could not allocate a bitmap")
            return
        }
        hosting.cacheDisplay(in: hosting.bounds, to: cards)

        // Compose on the whole screen so the reserved strip is visible next to the cards.
        let full = NSImage(size: NSSize(width: screenSize.width, height: screenSize.height))
        full.lockFocus()
        NSColor(white: 0.09, alpha: 1).setFill()
        NSRect(origin: .zero, size: screenSize).fill()
        if dockBand > 0 {
            NSColor.systemRed.withAlphaComponent(0.22).setFill()
            NSRect(x: 0, y: 0, width: screenSize.width, height: dockBand).fill()
        }
        cards.draw(in: NSRect(x: area.minX, y: area.minY, width: area.width, height: area.height))
        full.unlockFocus()

        if let tiff = full.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
            print("native canvas: \(kinds.count) kinds drawn city=\(live.cityName ?? "nil") "
                + "track=\(live.trackTitle ?? "nil") "
                + "gpu=\(live.gpuUtilization.map { String(format: "%.2f", $0) } ?? "nil") "
                + "-> \(url.path)")
        } else {
            print("native canvas: could not encode a PNG")
        }
    }
}
