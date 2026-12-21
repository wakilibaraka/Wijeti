import AppKit
import Foundation
import QuartzCore

@MainActor
final class WallpaperOverlay {
    static let shared = WallpaperOverlay()

    private var windows: [NSWindow] = []
    private var isShowing = false
    var visibleWindowCount: Int { windows.filter(\.isVisible).count }
    private var drawnPlan: SkyAtmosphere?
    private static let sprite: CGImage? = makeSprite()

    func hide() {
        guard isShowing || !windows.isEmpty else { return }
        for window in windows {
            window.contentView?.layer?.removeAllAnimations()
            window.contentView?.layer?.sublayers?.forEach { $0.removeAllAnimations() }
            window.orderOut(nil)
        }
        isShowing = false
        drawnPlan = nil
    }

    func update(atmosphere: SkyAtmosphere, active: Bool) {
        guard active else { hide(); return }
        if windows.count != NSScreen.screens.count {
            windows.forEach { $0.orderOut(nil) }
            windows = NSScreen.screens.map { makeWindow(for: $0) }
            isShowing = false
            drawnPlan = nil
        }
        for (index, window) in windows.enumerated() where index < NSScreen.screens.count {
            window.setFrame(NSScreen.screens[index].frame, display: false)
        }
        if drawnPlan != atmosphere { draw(atmosphere) }
        if !isShowing {
            windows.forEach { $0.orderFront(nil) }
            isShowing = true
        }
    }

    private func makeWindow(for screen: NSScreen) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        window.contentView = view
        return window
    }

    private func draw(_ atmosphere: SkyAtmosphere) {
        drawnPlan = atmosphere
        for window in windows {
            guard let root = window.contentView?.layer else { continue }
            root.sublayers?.forEach { $0.removeFromSuperlayer() }
            let size = root.bounds.size
            for (index, band) in atmosphere.clouds.enumerated() {
                let layer = CALayer()
                let width = size.width * CGFloat(0.30 + 0.35 * band.coverage)
                let height = width * 0.30
                layer.frame = CGRect(x: -width, y: size.height * (0.58 + 0.06 * CGFloat(index)),
                                     width: width, height: height)
                layer.contents = Self.sprite
                layer.opacity = Float(min(band.opacity * 0.42, 1))
                root.addSublayer(layer)

                let drift = CABasicAnimation(keyPath: "position.x")
                drift.fromValue = -width * 0.5
                drift.toValue = size.width + width * 0.5
                drift.duration = 120 / max(band.speed, 0.2)
                drift.repeatCount = .infinity
                layer.add(drift, forKey: "drift")

                let shimmer = CABasicAnimation(keyPath: "opacity")
                shimmer.fromValue = layer.opacity
                shimmer.toValue = layer.opacity * 0.78
                shimmer.duration = 9 + Double(index) * 2
                shimmer.autoreverses = true
                shimmer.repeatCount = .infinity
                layer.add(shimmer, forKey: "shimmer")
            }
        }
    }

    /// A soft white blob, drawn once; the layers only move it, so the GPU does the work.
    private static func makeSprite() -> CGImage? {
        let size = 256
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: size, height: size / 2, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        guard let gradient = CGGradient(colorsSpace: space,
                                        colors: [CGColor(red: 1, green: 1, blue: 1, alpha: 0.85),
                                                 CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray,
                                        locations: [0, 1]) else { return nil }
        let center = CGPoint(x: size / 2, y: size / 4)
        ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: CGFloat(size / 2), options: [])
        return ctx.makeImage()
    }
}

/// §5.7 — one CoreImage downsample per artwork hash, then the pure `MusicArtworkPalette` maths. Cached so a
/// card, the lock screen and the wallpaper all read the same accent without recomputing anything.
