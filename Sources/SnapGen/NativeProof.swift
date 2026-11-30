import AppKit
import Foundation
import SwiftUI
import WijetiCore
import WijetiMacOS

extension SnapGen {
    /// Livecheck harness: writes a KatiKati bridge block into the (isolated) home, renders the
    /// real native canvas with whatever the bridge hands back, and saves it as a PNG.
    @MainActor
    static func nativeWidgetsProof(to url: URL) {
        let paths = BridgePaths.standard()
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
            )
        )
        do {
            try JSONEncoder().encode(state).write(to: paths.katiKatiState)
        } catch {
            print("bridge write failed: \(error)")
        }

        let bridge = BridgeHost()
        let live = NativeWidgetCanvasController.liveData(from: bridge)
        print("bridge read: city=\(live.cityName ?? "nil") temp=\(live.temperatureCelsius.map { String($0) } ?? "nil") track=\(live.trackTitle ?? "nil") playing=\(live.isPlaying)")

        let kinds = NativeWidgetKind.allCases
        let canvas = NativeWidgetSize(width: 1440, height: 900)
        let hosting = NSHostingView(rootView: NativeWidgetCanvasView(
            placements: NativeWidgetLayout.placements(for: kinds, canvas: canvas),
            data: live,
            date: Date()
        ))
        hosting.frame = NSRect(x: 0, y: 0, width: canvas.width, height: canvas.height)
        hosting.layoutSubtreeIfNeeded()

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            print("native canvas: could not allocate a bitmap")
            return
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
            print("native canvas: \(kinds.count) kinds drawn city=\(live.cityName ?? "nil") track=\(live.trackTitle ?? "nil") -> \(url.path)")
        } else {
            print("native canvas: could not encode a PNG")
        }
    }
}
