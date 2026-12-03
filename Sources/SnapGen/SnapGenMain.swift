import Foundation
import WijetiCore
import AppKit

@main
struct SnapGen {
    /// The argument after `flag`, or nil when it is absent — keeps the harness free of a parser.
    static func value(of flag: String) -> String? {
        guard let index = CommandLine.arguments.firstIndex(of: flag),
              index + 1 < CommandLine.arguments.count else { return nil }
        return CommandLine.arguments[index + 1]
    }

    static func main() {
        if let i = CommandLine.arguments.firstIndex(of: "--native-widgets"),
           i + 1 < CommandLine.arguments.count {
            let dockBand = value(of: "--dock-band").flatMap(Double.init) ?? 0
            let overlap = value(of: "--overlap").flatMap(WidgetOverlap.init(rawValue:)) ?? .spread
            let clearance = value(of: "--clearance").flatMap(DockClearance.init(rawValue:)) ?? .keepClear
            let bridgeDir = value(of: "--bridge-dir").map { URL(fileURLWithPath: $0, isDirectory: true) }
            MainActor.assumeIsolated {
                nativeWidgetsProof(
                    to: URL(fileURLWithPath: CommandLine.arguments[i + 1]),
                    dockBand: dockBand,
                    overlap: overlap,
                    clearance: clearance,
                    bridgeDirectory: bridgeDir
                )
            }
            exit(0)
        }
        let presetsDir: URL
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("presets", isDirectory: true),
           FileManager.default.fileExists(atPath: bundled.path) {
            presetsDir = bundled
        } else {
            presetsDir = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Resources/presets")
        }
        let catalog = PresetCatalog.load(from: presetsDir)
        print("Catalog loaded: \(catalog.presets.count) presets")
        for p in catalog.presets {
            print("  \(p.id): \(p.title) [\(p.category)]")
        }

        let iconRect = NSRect(x: 2.5, y: 2.5, width: 13, height: 13)
        let iconPath = NSBezierPath(roundedRect: iconRect, xRadius: 4, yRadius: 4)
        let image = NSImage(size: NSSize(width: 18, height: 18))
        image.lockFocus()
        NSColor.black.setStroke()
        iconPath.lineWidth = 1.6
        iconPath.stroke()
        iconPath.move(to: NSPoint(x: 6, y: 10))
        iconPath.line(to: NSPoint(x: 12, y: 10))
        iconPath.move(to: NSPoint(x: 6, y: 7.5))
        iconPath.line(to: NSPoint(x: 12, y: 7.5))
        iconPath.stroke()
        image.unlockFocus()
        image.isTemplate = true
        if let png = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: png),
           let data = rep.representation(using: .png, properties: [:]) {
            let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "wijeti-icon.png")
            try? data.write(to: out)
            print("Wrote \(out.path)")
        }
    }
}
