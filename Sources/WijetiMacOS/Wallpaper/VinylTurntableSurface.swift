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
    /// Drags on the deck land here when the user turns on touch.
    private let interaction = VinylInteraction()
    private var touchPanel: NSPanel?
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
        window.collectionBehavior = Self.surfaceCollectionBehavior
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
            bottomInset: 0,
            interaction: interaction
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
        let inset = Self.bottomInset(on: screen, bridge: bridge)
        hosting.rootView = VinylStageView(
            config: config,
            track: track,
            artwork: artwork,
            sampledAt: sampledAt,
            animating: animating,
            bottomInset: inset,
            interaction: interaction
        )
        updateTouchPanel(screen: screen, config: config, bottomInset: inset)
    }

    /// The small window over the deck that takes drags. It covers only the deck's own rectangle,
    /// so the rest of the desktop stays clickable, and a panel never takes focus from the user's
    /// app while they scratch.
    private func updateTouchPanel(screen: NSScreen, config: VinylSceneConfig, bottomInset: CGFloat) {
        guard config.allowsTouch else {
            touchPanel?.orderOut(nil)
            return
        }
        let panel: NSPanel
        if let existing = touchPanel {
            panel = existing
        } else {
            panel = NSPanel(
                contentRect: .zero,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
            panel.collectionBehavior = Self.surfaceCollectionBehavior
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.isMovable = false
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            panel.becomesKeyOnlyIfNeeded = true
            panel.hidesOnDeactivate = false
            panel.isFloatingPanel = false
            let host = NSHostingView(rootView: VinylTouchOverlay(interaction: interaction))
            host.autoresizingMask = [.width, .height]
            panel.contentView = host
            touchPanel = panel
        }
        let frame = Self.deckFrame(on: screen, config: config, bottomInset: bottomInset)
        panel.setFrame(frame, display: true)
        panel.contentView?.frame = CGRect(origin: .zero, size: frame.size)
        panel.orderFrontRegardless()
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
        touchPanel?.orderOut(nil)
        window.orderOut(nil)
    }

    /// Where a tap on the deck's power, previous or next button is sent.
    func setTransportHandler(_ handler: @escaping (MediaRemoteCommand) -> Void) {
        interaction.onTransport = handler
    }

    /// Where the deck lives among Spaces and full-screen apps. See `VinylSurfaceBehavior`.
    private static var surfaceCollectionBehavior: NSWindow.CollectionBehavior {
        var behavior: NSWindow.CollectionBehavior = [.ignoresCycle]
        if VinylSurfaceBehavior.joinsAllSpaces { behavior.insert(.canJoinAllSpaces) }
        if VinylSurfaceBehavior.staysFixedInMissionControl { behavior.insert(.stationary) }
        if !VinylSurfaceBehavior.floatsOverFullScreenApps { behavior.insert(.fullScreenNone) }
        return behavior
    }

    /// The deck's rectangle on screen, in the same units `VinylStageView` lays it out with.
    /// The stage centres the deck horizontally and pads it off the Dock at the bottom.
    static func deckFrame(on screen: NSScreen, config: VinylSceneConfig, bottomInset: CGFloat) -> CGRect {
        let width = screen.frame.width
        let deckWidth = min(width * 0.64, 920) * config.clampedScale
        let deckHeight = deckWidth * 0.60
        let pad = max(10, bottomInset + 10)
        return CGRect(
            x: screen.frame.minX + (width - deckWidth) / 2,
            y: screen.frame.minY + pad,
            width: deckWidth,
            height: deckHeight
        )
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
