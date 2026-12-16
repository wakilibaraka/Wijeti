import AppKit
import SwiftUI
import WijetiCore

/// One transparent, click-through desk layer per display.
///
/// It sits at the desktop-window level, one step above the Depth surface's still picture and below
/// every normal window, so the room reads as the wallpaper and app windows cover it as usual.
@MainActor
final class VinylTurntableSurface {
    let displayID: String
    private let fallbackScreen: NSScreen
    private let bridge: BridgeHost
    private var currentScreen: NSScreen {
        NSScreen.screens.first { ScreenIdentity.uuid(for: $0) == displayID } ?? fallbackScreen
    }
    private let window: NSWindow
    private let hosting: NSHostingView<VinylStageView>
    private var lastLoggedSignature = ""

    init(screen: NSScreen, displayID: String, bridge: BridgeHost) {
        self.fallbackScreen = screen
        self.displayID = displayID
        self.bridge = bridge

        window = NSWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        // A wallpaper surface: Finder and every app stay clickable through it.
        window.ignoresMouseEvents = true
        window.isMovable = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.setFrame(screen.frame, display: false)

        hosting = NSHostingView(rootView: VinylStageView(
            config: VinylSceneConfig(),
            track: nil,
            artwork: nil,
            sampledAt: Date(),
            animating: false,
            bottomInset: 0
        ))
        hosting.frame = CGRect(origin: .zero, size: screen.frame.size)
        hosting.autoresizingMask = [.width, .height]
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        window.contentView = hosting
    }

    func update(
        config: VinylSceneConfig,
        track: NowPlayingRichTrack?,
        artwork: NSImage?,
        sampledAt: Date,
        animating: Bool
    ) {
        let screen = currentScreen
        if window.frame != screen.frame {
            window.setFrame(screen.frame, display: true)
        }
        hosting.rootView = VinylStageView(
            config: config,
            track: track,
            artwork: artwork,
            sampledAt: sampledAt,
            animating: animating,
            bottomInset: Self.bottomInset(on: screen, bridge: bridge)
        )
    }

    func show() {
        let screen = currentScreen
        window.setFrame(screen.frame, display: true)
        window.orderFrontRegardless()
        let signature = "\(window.windowNumber)|\(displayID)"
        if signature != lastLoggedSignature {
            lastLoggedSignature = signature
            NSLog("vinyl turntable: window %d level %d display %@",
                  window.windowNumber, window.level.rawValue, displayID)
        }
    }

    func teardown() {
        lastLoggedSignature = ""
        window.orderOut(nil)
    }

    /// How much of the screen the Dock (and the margin) takes at the bottom, in points.
    ///
    /// `DesktopSafeArea` is the same rectangle the widget layer places into, so the deck clears
    /// the Dock exactly as far as every other Wijeti surface does.
    private static func bottomInset(on screen: NSScreen, bridge: BridgeHost) -> CGFloat {
        let area = DesktopSafeArea.area(
            visible: screen.visibleFrame,
            dockBands: bridge.katiKatiState?.dockBands ?? [],
            clearanceBands: bridge.katiKatiState?.clearanceBands ?? []
        )
        return max(0, screen.frame.maxY - area.maxY)
    }
}
