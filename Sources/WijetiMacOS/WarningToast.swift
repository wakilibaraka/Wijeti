import AppKit
import WijetiCore

/// A short warning that floats over the desktop without taking focus.
///
/// Settings can force a placement that the app would not choose for you — widgets behind the
/// dock, or widgets stacking on each other. Saying so only in the pane is easy to miss, so the
/// forcing change also raises this. The panel never becomes key, joins every Space, and stays
/// clear of the menu bar and the dock it is warning about.
@MainActor
public final class WarningToastPresenter {
    public static let shared = WarningToastPresenter()

    private var panel: NSPanel?
    private var dismiss: DispatchWorkItem?

    /// Callable from any context: the presenter itself is main-actor bound.
    /// - Parameter dockTop: the upper edge of the dock band this warning is about (Cocoa points),
    ///   so the toast floats clear of the Dock instead of resting on its edge.
    public nonisolated static func show(
        _ message: String,
        symbol: String = "exclamationmark.triangle.fill",
        seconds: TimeInterval = 4,
        dockTop: CGFloat? = nil
    ) {
        Task { @MainActor in
            shared.present(message, symbol: symbol, seconds: seconds, dockTop: dockTop)
        }
    }

    private func present(_ message: String, symbol: String, seconds: TimeInterval,
                         dockTop: CGFloat? = nil) {
        dismiss?.cancel()
        panel?.orderOut(nil)
        panel = nil

        let text = NSTextField(wrappingLabelWithString: message)
        text.font = .systemFont(ofSize: 12, weight: .medium)
        text.textColor = .labelColor
        text.preferredMaxLayoutWidth = 320

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = .systemOrange
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)

        let stack = NSStackView(views: [icon, text])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 16)

        let size = stack.fittingSize
        let frame = NSRect(origin: .zero, size: size)
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let backdrop = NSVisualEffectView(frame: frame)
        backdrop.material = .hudWindow
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = 12
        backdrop.layer?.masksToBounds = true
        backdrop.layer?.borderWidth = 1
        backdrop.layer?.borderColor = NSColor.systemOrange.withAlphaComponent(0.35).cgColor
        stack.frame = frame
        backdrop.addSubview(stack)
        panel.contentView = backdrop

        var screenMaxY: CGFloat = 0
        if let screen = NSScreen.main {
            screenMaxY = screen.frame.maxY
            panel.setFrameOrigin(WarningToastPlacement.origin(
                toastSize: size, screen: screen.frame,
                visibleFrame: screen.visibleFrame, dockTop: dockTop
            ))
        }
        panel.orderFrontRegardless()
        self.panel = panel
        WarningToastDecision.record(
            "shown frame=\(Int(panel.frame.minX)),\(Int(panel.frame.minY)) "
            + "\(Int(panel.frame.width))x\(Int(panel.frame.height)) level=\(panel.level.rawValue) "
            + "visible=\(panel.isVisible) screen=\(Int(screenMaxY))"
        )

        let work = DispatchWorkItem { [weak self] in
            self?.panel?.orderOut(nil)
            self?.panel = nil
        }
        dismiss = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}
