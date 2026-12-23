import AppKit
import WijetiCore

/// A small, interactive pill that floats below the menu bar.
///
/// It is not a passive label any more: the desktop warning carries the two actions that make it
/// unnecessary to repeat — Auto-Arrange (run the solver) and Mute for the session — plus an
/// explicit close. It still never activates the app; a non-activating panel takes the click and
/// leaves the frontmost app alone.
@MainActor
public final class WarningToastPresenter {
    public static let shared = WarningToastPresenter()

    private var panel: NSPanel?
    private var dismiss: DispatchWorkItem?

    /// Whether a pill is on screen; the overlap check uses this to avoid re-showing on every
    /// frame tick while the solver is still moving cards.
    public static var isVisible: Bool { shared.panel != nil }
    private var clickMonitor: Any?
    private var keyMonitor: Any?
    private var targets: [ToastActionTarget] = []

    /// Callable from any context: the presenter itself is main-actor bound.
    public nonisolated static func show(
        _ message: String,
        symbol: String = "rectangle.on.rectangle",
        seconds: TimeInterval = 6,
        autoArrangeTitle: String? = nil,
        undoTitle: String? = nil,
        dismissTitle: String = "×",
        muteTitle: String? = nil,
        onAutoArrange: (@MainActor () -> Void)? = nil,
        onUndo: (@MainActor () -> Void)? = nil,
        onMute: (@MainActor () -> Void)? = nil
    ) {
        Task { @MainActor in
            shared.present(
                message,
                symbol: symbol,
                seconds: seconds,
                autoArrangeTitle: autoArrangeTitle,
                undoTitle: undoTitle,
                dismissTitle: dismissTitle,
                muteTitle: muteTitle,
                onAutoArrange: onAutoArrange,
                onUndo: onUndo,
                onMute: onMute
            )
        }
    }

    private func present(
        _ message: String,
        symbol: String,
        seconds: TimeInterval,
        autoArrangeTitle: String?,
        undoTitle: String?,
        dismissTitle: String,
        muteTitle: String?,
        onAutoArrange: (@MainActor () -> Void)?,
        onUndo: (@MainActor () -> Void)?,
        onMute: (@MainActor () -> Void)?
    ) {
        closePanel()

        let text = NSTextField(wrappingLabelWithString: message)
        text.font = .systemFont(ofSize: 12, weight: .medium)
        text.textColor = .labelColor
        text.preferredMaxLayoutWidth = 340
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = .systemOrange
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)

        var views: [NSView] = [icon, text]

        if let autoArrangeTitle, let onAutoArrange {
            let button = makeButton(autoArrangeTitle, emphasized: true, handler: onAutoArrange)
            views.append(button)
        }
        if let undoTitle, let onUndo {
            let button = makeButton(undoTitle, emphasized: true) { [weak self] in
                onUndo()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.closePanel() }
                }
            }
            views.append(button)
        }
        if let muteTitle, let onMute {
            let button = makeButton(muteTitle, emphasized: false, handler: onMute)
            views.append(button)
        }
        let close = makeButton(dismissTitle, emphasized: false) { [weak self] in
            MainActor.assumeIsolated { self?.closePanel() }
        }
        close.setAccessibilityLabel(dismissTitle)
        views.append(close)

        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 9, left: 14, bottom: 9, right: 10)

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
        panel.ignoresMouseEvents = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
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

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            panel.setFrameOrigin(WarningToastPlacement.topOrigin(
                toastSize: size, visibleFrame: screen.visibleFrame
            ))
        }
        panel.orderFrontRegardless()
        self.panel = panel

        WarningToastDecision.record(
            "shown top frame=\(Int(panel.frame.minX)),\(Int(panel.frame.minY)) "
            + "\(Int(panel.frame.width))x\(Int(panel.frame.height)) "
            + "level=\(panel.level.rawValue) visible=\(panel.isVisible)"
        )

        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.closePanel() }
        }
        dismiss = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)

        // Esc and a click outside dismiss it; both are removed when the panel closes.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            MainActor.assumeIsolated { self?.closePanel() }
            return nil
        }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel else { return }
                if !panel.frame.contains(NSEvent.mouseLocation) { self.closePanel() }
            }
            return event
        }
    }

    private func makeButton(
        _ title: String,
        emphasized: Bool,
        handler: @escaping @MainActor () -> Void
    ) -> NSButton {
        let target = ToastActionTarget()
        target.handler = handler
        targets.append(target)

        let button: NSButton
        if emphasized {
            button = NSButton(title: title, target: target, action: #selector(ToastActionTarget.fire))
            button.bezelStyle = .rounded
            button.controlSize = .small
        } else {
            button = NSButton(title: title, target: target, action: #selector(ToastActionTarget.fire))
            button.bezelStyle = .inline
            button.isBordered = false
            button.controlSize = .small
            button.contentTintColor = .secondaryLabelColor
        }
        button.setContentHuggingPriority(.required, for: .horizontal)
        return button
    }

    private func closePanel() {
        dismiss?.cancel()
        dismiss = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        clickMonitor = nil
        keyMonitor = nil
        panel?.orderOut(nil)
        panel = nil
        targets.removeAll()
        WarningToastDecision.record("dismissed")
    }
}

/// Retains the closure behind a real target/action, because NSButton does not take a closure.
private final class ToastActionTarget: NSObject {
    var handler: (@MainActor () -> Void)?

    @objc func fire() {
        MainActor.assumeIsolated { handler?() }
    }
}
