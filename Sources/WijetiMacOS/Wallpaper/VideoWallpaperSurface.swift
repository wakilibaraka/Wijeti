import AppKit
import AVFoundation
import CoreGraphics
import WijetiCore

/// One display's video picture: a borderless window at the desktop level, holding two player
/// layers so a change can cross-fade, and nothing else. No clicks, no focus, no shadow.
@MainActor
final class VideoWallpaperSurface {
    let displayID: String
    private let fallbackScreen: NSScreen
    private var currentScreen: NSScreen {
        NSScreen.screens.first { ScreenIdentity.uuid(for: $0) == displayID } ?? fallbackScreen
    }
    private let window: NSWindow
    private let container: NSView
    private var slots: [Slot] = []
    private var activeSlot = 0
    private(set) var currentVideo: WallpaperVideo?
    private(set) var isPaused = false
    private var rate: Double = 1

    /// A player/layer pair. Two of them alternate so a new video can fade in over the old one.
    @MainActor
    private final class Slot {
        let view: NSView
        let player: AVQueuePlayer
        let layer: AVPlayerLayer
        var looper: AVPlayerLooper?

        init(frame: CGRect) {
            view = NSView(frame: frame)
            view.wantsLayer = true
            player = AVQueuePlayer()
            player.isMuted = true
            player.actionAtItemEnd = .none
            layer = AVPlayerLayer(player: player)
            layer.videoGravity = .resizeAspectFill
            layer.frame = view.bounds
            layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            view.layer?.addSublayer(layer)
        }
    }

    init(screen: NSScreen, displayID: String) {
        self.fallbackScreen = screen
        self.displayID = displayID
        window = NSWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isMovable = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.setFrame(screen.frame, display: false)
        container = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        container.layer?.masksToBounds = true
        window.contentView = container
        slots = [Slot(frame: container.bounds), Slot(frame: container.bounds)]
        for slot in slots {
            slot.view.alphaValue = 0
            container.addSubview(slot.view)
        }
    }

    func show() {
        window.setFrame(currentScreen.frame, display: true)
        window.orderFrontRegardless()
        // Livecheck greps this: the surface must be a real window at the desktop level.
        NSLog("video wallpaper: desktop window %d level %d frame %@ display %@",
              window.windowNumber, window.level.rawValue,
              NSStringFromRect(window.frame), displayID)
    }

    /// Shows a video, cross-fading from the previous one when asked. Repeating the same video
    /// only restarts it, so a guard-driven resume never fades for no reason.
    func present(
        _ video: WallpaperVideo,
        rate: Double,
        rotation: Int,
        slice: DisplaySlice,
        transition: DesktopVideoSettings.Transition,
        transitionDuration: TimeInterval,
        paused: Bool
    ) {
        guard !slots.isEmpty else { return }
        self.rate = rate
        layout(slice: slice)
        if currentVideo?.id == video.id {
            setPaused(paused)
            applyRate()
            return
        }

        let outgoing = slots[activeSlot]
        activeSlot = (activeSlot + 1) % slots.count
        let incoming = slots[activeSlot]

        incoming.looper?.disableLooping()
        incoming.looper = nil
        incoming.player.pause()
        incoming.player.removeAllItems()

        let item = AVPlayerItem(url: video.url)
        incoming.looper = AVPlayerLooper(player: incoming.player, templateItem: item)
        incoming.player.play()
        // `play()` resets the rate to 1, so the chosen speed is applied after it.
        incoming.player.rate = Float(rate)
        applyRotation(to: incoming, degrees: rotation + video.rotation)
        incoming.view.alphaValue = transition == .crossfade && currentVideo != nil ? 0 : 1

        if transition == .crossfade, currentVideo != nil {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = max(transitionDuration, 0.05)
                incoming.view.animator().alphaValue = 1
                outgoing.view.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                // The outgoing slot is torn down once it is invisible, so a stream does not
                // keep downloading behind the picture the user is watching. Skip retirement
                // if a rapid transition made `outgoing` the active slot again.
                Task { @MainActor in
                    guard let self,
                          self.slots.indices.contains(self.activeSlot),
                          outgoing !== self.slots[self.activeSlot] else { return }
                    self.retire(outgoing)
                }
            }
        } else {
            outgoing.view.alphaValue = 0
            retire(outgoing)
        }

        currentVideo = video
        // Packaged-run evidence: `WIJETI_VIDEO_DIAGNOSTICS=1` logs whether AVPlayer actually
        // loaded and is advancing, which the desktop window's existence alone cannot show.
        if ProcessInfo.processInfo.environment["WIJETI_VIDEO_DIAGNOSTICS"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak incoming] in
                guard let incoming else { return }
                let item = incoming.player.currentItem
                NSLog("video wallpaper: diag %@ status=%d control=%d rate=%.2f time=%.2f error=%@",
                      video.id,
                      item?.status.rawValue ?? -1,
                      incoming.player.timeControlStatus.rawValue,
                      incoming.player.rate,
                      incoming.player.currentTime().seconds,
                      item?.error?.localizedDescription ?? "none")
            }
        }
        isPaused = paused
        if paused {
            // A guard can pause the moment a video is presented. Let the first frame decode
            // before stopping, otherwise the desktop shows a black window instead of a still.
            incoming.player.play()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak incoming] in
                guard let self, let incoming, self.isPaused else { return }
                incoming.player.pause()
            }
        }
    }

    /// Pauses or resumes without rebuilding the player, so resuming is instant.
    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        guard slots.indices.contains(activeSlot) else { return }
        for slot in slots {
            if paused {
                slot.player.pause()
            } else if slot === slots[activeSlot] {
                slot.player.rate = Float(rate)
            }
        }
    }

    func setRate(_ rate: Double) {
        self.rate = rate
        guard !isPaused, slots.indices.contains(activeSlot) else { return }
        slots[activeSlot].player.rate = Float(rate)
    }

    func teardown() {
        // Order matters at app termination: detach the layers, drop the loopers and items, and
        // only then let the window go. Closing first leaves AVFoundation releasing a player
        // whose layer is still on screen, which crashed on quit.
        for slot in slots {
            slot.player.pause()
            slot.looper?.disableLooping()
            slot.looper = nil
            slot.player.removeAllItems()
            slot.layer.removeFromSuperlayer()
            slot.view.removeFromSuperview()
        }
        NSLog("video wallpaper: surface %@ detached", displayID)
        slots.removeAll()
        window.orderOut(nil)
        NSLog("video wallpaper: surface %@ ordered out", displayID)
        window.contentView = nil
        window.close()
        NSLog("video wallpaper: surface %@ closed", displayID)
    }

    // MARK: - Geometry

    /// Places the video inside the window. For `spanned`, the layer is the whole desktop's
    /// size and is offset so this display shows its own slice of one continuous picture.
    private func layout(slice: DisplaySlice) {
        let origin = CGPoint(x: -slice.slice.minX, y: -slice.slice.minY)
        let frame = CGRect(origin: origin, size: slice.canvas.size)
        for slot in slots {
            slot.view.frame = frame
            slot.layer.frame = CGRect(origin: .zero, size: frame.size)
            if slice.isFlipped {
                let translate = CATransform3DMakeTranslation(frame.width, 0, 0)
                slot.view.layer?.transform = CATransform3DScale(translate, -1, 1, 1)
            } else {
                slot.view.layer?.transform = CATransform3DIdentity
            }
        }
    }

    private func applyRotation(to slot: Slot, degrees: Int) {
        let mirrored = slot.view.layer?.transform ?? CATransform3DIdentity
        guard degrees % 360 != 0 else {
            slot.layer.transform = CATransform3DIdentity
            return
        }
        let radians = CGFloat(degrees % 360) * .pi / 180
        // Rotate about the layer's centre, then let the mirror transform stay on the view.
        slot.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        slot.layer.position = CGPoint(x: slot.view.bounds.midX, y: slot.view.bounds.midY)
        slot.layer.transform = CATransform3DRotate(CATransform3DIdentity, radians, 0, 0, 1)
        _ = mirrored
    }

    private func applyRate() {
        guard !isPaused, slots.indices.contains(activeSlot) else { return }
        slots[activeSlot].player.rate = Float(rate)
    }

    private func retire(_ slot: Slot) {
        slot.player.pause()
        slot.looper?.disableLooping()
        slot.looper = nil
        slot.player.removeAllItems()
        slot.view.alphaValue = 0
    }
}
