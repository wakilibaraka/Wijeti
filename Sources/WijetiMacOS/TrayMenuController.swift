import AppKit
import SwiftUI
import WijetiCore

/// The menu-bar item, ported from `-[UBAppDelegate addStatusItemToMenu:]` plus the
/// `showPreferences: / openWidgetDir: / visitWidgetGallery: / refreshWidgets:` actions.
public final class TrayMenuController: NSObject, NSMenuDelegate {
    private let host: HostApp
    private var statusItem: NSStatusItem?
    private var statusMenuItem: NSMenuItem?
    private var activeWidgetsMenuItem: NSMenuItem?
    private var activeWidgetsSubmenu: NSMenu?
    private var messageMenuItem: NSMenuItem?
    private var messageClearWork: DispatchWorkItem?
    private var isMenuOpen = false
    /// The (id, hidden) list the submenu was last built from; rebuilt only when it changes.
    private var renderedWidgets: [String] = []
    // Live wallpaper controls
    private var videoTitleItem: NSMenuItem?
    private var videoPauseItem: NSMenuItem?
    /// The first power item. Its name follows what it actually does: pausing a video is a pause,
    /// but turning a Depth scene off tears the scene down and gives the desktop picture back.
    private var activePlaybackItem: NSMenuItem?
    private var videoNextItem: NSMenuItem?
    private var videoSpeedItem: NSMenuItem?
    private var videoReasonItem: NSMenuItem?
    private var activeNextItem: NSMenuItem?
    private var overlapWarningItem: NSMenuItem?
    private var dockStatusItem: NSMenuItem?
    private var vinylOffItem: NSMenuItem?
    private var vinylVariantItems: [NSMenuItem] = []
    // Menu bar presentation
    private var statusMenu: NSMenu?
    private var calmMenuItem: NSMenuItem?
    private var interactiveMenuItem: NSMenuItem?
    private var popoverController: MenuBarPopoverController?
    private let weather = MenuBarWeatherProvider()
    private var refreshCoordinator: MenuBarRefreshCoordinator?

    public var onShowPreferences: (() -> Void)?
    public var onOpenLibrary: (() -> Void)?
    public var onOpenWidgetsLibrary: (() -> Void)?
    public var onAddWidgets: (() -> Void)?
    public var onQuit: (() -> Void)?

    public init(host: HostApp) {
        self.host = host
        super.init()
    }

    /// Server health shown at the top of the menu and as a dot on the status-item icon.
    private enum Health {
        case active(Int)
        case reloading
        case stopped

        var label: String {
            switch self {
            case .active(let port): return "Active — port \(port)"
            case .reloading: return "Reloading…"
            case .stopped: return "Stopped"
            }
        }

        var color: NSColor {
            switch self {
            case .active: return .systemGreen
            case .reloading: return .systemOrange
            case .stopped: return .systemRed
            }
        }
    }

    private var health: Health {
        if let port = host.port { return .active(port) }
        if host.supervisor.gaveUp { return .stopped }
        if host.supervisor.isRunning || host.supervisor.restartScheduled { return .reloading }
        return .stopped
    }

    public func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = MenuBarStatusIcon.mark(template: true)
        item.button?.toolTip = "Wijeti"
        // The same button serves both clicks. AppKit is asked for both mouse-up kinds instead of
        // assigning `item.menu`, which would make every click open the classic menu.
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item

        let menu = NSMenu()
        // Items that refreshVideoMenuOnMain disables (Pause Wallpaper, video Next Scene, Playback
        // Speed) must stay disabled while live wallpaper is off; with the default autoenables,
        // AppKit re-enables any item whose target responds to its action.
        menu.autoenablesItems = false
        // Power actions first: a right-click should reach the things worth doing in one second.
        let playback = makeMenuItem("Turn Scene On", #selector(toggleActivePlayback))
        menu.addItem(playback)
        activePlaybackItem = playback
        let next = makeMenuItem("Next Scene", #selector(nextActiveScene))
        menu.addItem(next)
        activeNextItem = next
        let calm = makeMenuItem("Calm Desktop", #selector(toggleCalmDesktop))
        menu.addItem(calm)
        calmMenuItem = calm
        let interactive = makeMenuItem("Interactive Widgets", #selector(toggleInteractiveWidgets))
        menu.addItem(interactive)
        interactiveMenuItem = interactive
        menu.addItem(vinylSceneMenu())
        menu.addItem(.separator())
        let library = makeMenuItem("Widget Library…", #selector(openLibrary))
        library.keyEquivalent = "l"
        menu.addItem(library)
        let addWidgets = makeMenuItem("Add Widgets…", #selector(addWidgets))
        addWidgets.keyEquivalent = "n"
        menu.addItem(addWidgets)
        menu.addItem(makeMenuItem("Lock Screen Studio…", #selector(openLockStudio)))
        menu.addItem(makeMenuItem("Edit Desktop Layout", #selector(toggleLayoutEditing)))
        menu.addItem(makeMenuItem("Lock All Widgets", #selector(toggleLockAllWidgets)))
        let refreshAll = makeMenuItem("Refresh All Widgets", #selector(refreshAll))
        refreshAll.keyEquivalent = "r"
        menu.addItem(refreshAll)
        let reloadWidgets = makeMenuItem("Reload Widgets", #selector(reloadWidgets))
        menu.addItem(reloadWidgets)
        menu.addItem(.separator())
        menu.addItem(makeMenuItem("Open Widgets Folder", #selector(openWidgetFolder)))
        // `HostApp.installPresets()` was previously reachable only from the `--install-presets`
        // launch flag, so the feature existed but no user could find it.
        menu.addItem(makeMenuItem("Install Bundled Widgets", #selector(installBundledWidgets)))
        menu.addItem(makeMenuItem("Visit Widget Gallery", #selector(visitGallery)))
        menu.addItem(desktopWidgetsMenu())
        menu.addItem(.separator())

        let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        statusMenuItem = status
        let message = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        message.isEnabled = false
        message.isHidden = true
        menu.addItem(message)
        messageMenuItem = message

        // Active widgets submenu
        let activeWidgets = NSMenuItem(title: "Active Widgets", action: nil, keyEquivalent: "")
        activeWidgetsSubmenu = NSMenu()
        activeWidgetsSubmenu?.autoenablesItems = false
        activeWidgets.submenu = activeWidgetsSubmenu
        menu.addItem(activeWidgets)
        activeWidgetsMenuItem = activeWidgets

        // Live wallpaper: the scene, one pause control, next, speed, and why it is paused.
        // A submenu keeps five rarely-used items out of the main list until they are relevant.
        menu.addItem(.separator())
        let videoTitle = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        videoTitle.isEnabled = false
        menu.addItem(videoTitle)
        videoTitleItem = videoTitle
        let videoPause = makeMenuItem("Pause Wallpaper", #selector(toggleVideoPause))
        menu.addItem(videoPause)
        videoPauseItem = videoPause
        let videoNext = makeMenuItem("Next Video Scene", #selector(nextVideoScene))
        menu.addItem(videoNext)
        videoNextItem = videoNext
        let videoSpeed = NSMenuItem(title: "Playback Speed", action: nil, keyEquivalent: "")
        let speedMenu = NSMenu()
        speedMenu.autoenablesItems = false
        for rate in [0.5, 0.75, 1.0, 1.25, 1.5, 2.0] {
            let item = NSMenuItem(title: rate == 1 ? "Normal (1×)" : "\(rate)×",
                                  action: #selector(setVideoRate(_:)), keyEquivalent: "")
            item.tag = Int(rate * 100)
            item.target = self
            speedMenu.addItem(item)
        }
        videoSpeed.submenu = speedMenu
        menu.addItem(videoSpeed)
        videoSpeedItem = videoSpeed
        let reason = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        reason.isEnabled = false
        reason.isHidden = true
        menu.addItem(reason)
        videoReasonItem = reason

        menu.addItem(.separator())
        // Deliberately no key equivalents: the status menu is only open after a click, so
        // they would fire nowhere useful, and Cmd-A / Cmd-H belong to Select All and Hide.
        // The real shortcuts live in the app's main menu.
        menu.addItem(makeMenuItem("Show All Widgets", #selector(showAllWidgets)))
        menu.addItem(makeMenuItem("Hide All Widgets", #selector(hideAllWidgets)))
        menu.addItem(.separator())
        let preferences = makeMenuItem("Settings…", #selector(showPreferences))
        preferences.keyEquivalent = ","
        menu.addItem(preferences)
        if MainActor.assumeIsolated({ UpdateController.shared.isAvailable }) {
            menu.addItem(makeMenuItem("Check for Updates…", #selector(checkForUpdates)))
        }
        menu.addItem(.separator())
        let quit = makeMenuItem("Quit Wijeti", #selector(quit))
        quit.keyEquivalent = "q"
        menu.addItem(quit)

        menu.delegate = self
        // Held rather than assigned to `item.menu`: right-click attaches it for the duration of
        // one click, so a left-click can open the popover instead.
        statusMenu = menu
        MainActor.assumeIsolated { wireMenuBarSurface() }
        refreshStatus()
        refreshStatusItem()
        NSLog(
            "tray installed: %d menu item(s) [%@]",
            menu.numberOfItems,
            menu.items.map(\.title).filter { !$0.isEmpty }.joined(separator: ", ")
        )
        host.onStatus = { [weak self] message in
            self?.showTransient(message)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(videoStateChanged),
            name: Notification.Name("com.wijeti.videoWallpaperDidChange"), object: nil
        )
        // `host.onStateChange` is deliberately NOT set here. It is a single callback, so
        // claiming it from the menu would silently displace whoever set it first — which is
        // the app delegate, whose handler owns the first-state behaviour (opening a window
        // once widgets are known) and the `--snapshot-dir` proof. The delegate calls
        // `refreshStatus()` from its own handler instead, so both run.
    }

    /// Draws attention to the menu-bar icon on first launch.
    ///
    /// There is no API to animate or point at a status item, so this dims and restores the
    /// glyph a few times — the one affordance available. Deliberately brief: a menu bar icon
    /// that kept blinking would be worse than the problem it solves.
    public func pulseIcon(times: Int = 3) {
        guard let button = statusItem?.button else { return }
        let step: TimeInterval = 0.35
        for index in 0..<(times * 2) {
            DispatchQueue.main.asyncAfter(deadline: .now() + step * Double(index)) {
                button.appearsDisabled = index % 2 == 0
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + step * Double(times * 2)) {
            button.appearsDisabled = false
        }
    }

    public func refreshStatus() {
        let health = self.health
        let line = NSMutableAttributedString(
            string: "● ",
            attributes: [.foregroundColor: health.color]
        )
        line.append(NSAttributedString(string: health.label))
        statusMenuItem?.attributedTitle = line
        statusItem?.button?.toolTip = "Wijeti — \(health.label)"
        refreshActiveWidgets()
        refreshVideoMenu()
    }

    // MARK: - Menu bar status item

    @MainActor
    private func wireMenuBarSurface() {
        // The provider posts its own notification after a fetch, so the coordinator owns every
        // redraw path instead of this closure calling one surface directly.
        weather.onUpdate = nil
        let coordinator = MenuBarRefreshCoordinator { [weak self] in
            self?.refreshStatus()
            self?.refreshStatusItemOnMain()
        }
        coordinator.start()
        refreshCoordinator = coordinator
        // The status glyph is not a template image, so it does not repaint itself when the menu
        // bar switches between light and dark. This is the system's own signal for that switch.
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(menuBarPreferencesChanged),
            name: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil
        )
    }

    @objc private func menuBarPreferencesChanged() {
        MainActor.assumeIsolated {
            if let appearance = statusItem?.button?.effectiveAppearance {
                popoverController?.updateAppearance(appearance)
            }
            refreshStatus()
            refreshStatusItem()
        }
    }

    /// Public so the app's lifecycle hooks can redraw after the server starts or stops.
    public func refreshStatusItem() {
        if Thread.isMainThread {
            MainActor.assumeIsolated { refreshStatusItemOnMain() }
        } else {
            DispatchQueue.main.async { [weak self] in self?.refreshStatusItemOnMain() }
        }
    }

    /// Builds the popover the first time it is needed, so a user who only ever right-clicks never
    /// pays for a SwiftUI hierarchy.
    @MainActor
    private func menuBarPopover() -> MenuBarPopoverController {
        if let popoverController { return popoverController }
        let controller = MenuBarPopoverController(host: host)
        controller.model.onRequestClose = { [weak controller] in controller?.close() }
        controller.model.onOpenStudio = { [weak controller, weak self] in
            controller?.close()
            self?.onOpenLibrary?()
        }
        controller.model.onOpenPreferences = { [weak controller, weak self] in
            controller?.close()
            self?.onShowPreferences?()
        }
        controller.model.onOpenAddWidget = { [weak controller, weak self] in
            controller?.close()
            self?.onAddWidgets?()
        }
        controller.model.onOpenWidgetsLibrary = { [weak controller, weak self] in
            controller?.close()
            (self?.onOpenWidgetsLibrary ?? self?.onOpenLibrary)?()
        }
        controller.model.onQuit = { [weak controller, weak self] in
            controller?.close()
            self?.onQuit?()
        }
        popoverController = controller
        return controller
    }

    @MainActor
    public func snapshotPopoverForCapture(appearance: NSAppearance? = nil) -> NSImage? {
        let controller = menuBarPopover()
        controller.updateAppearance(appearance)
        controller.model.start()
        let hostView = NSHostingView(rootView: MenuBarPopoverView(model: controller.model))
        let initial = NSSize(width: MenuBarPopoverView.width, height: MenuBarPopoverView.height)
        hostView.frame = NSRect(origin: .zero, size: initial)
        hostView.layoutSubtreeIfNeeded()
        let fitted = hostView.fittingSize.height
        let height = min(max(fitted > 100 ? fitted : initial.height, 420), 780)
        let size = NSSize(width: MenuBarPopoverView.width, height: height)
        hostView.frame = NSRect(origin: .zero, size: size)
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.contentView = hostView
        win.backgroundColor = .windowBackgroundColor
        win.orderBack(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        let img = WindowSnapshot.capture(win)
        win.orderOut(nil)
        controller.model.stop()
        return img
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true
        guard Thread.isMainThread else { return }
        MainActor.assumeIsolated {
            if isRightClick {
                showStatusMenu()
            } else if let button = statusItem?.button {
                let controller = menuBarPopover()
                controller.updateAppearance(button.effectiveAppearance)
                controller.toggle(relativeTo: button)
            }
        }
    }

    /// Shows the classic menu for one click by temporarily attaching it to the status item.
    @MainActor
    private func showStatusMenu() {
        guard let item = statusItem, let menu = statusMenu else { return }
        popoverController?.close()
        refreshStatus()
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    @MainActor
    private func refreshStatusItemOnMain() {
        guard let button = statusItem?.button else { return }
        let preferences = MenuBarPreferences.load()
        // There is no periodic redraw: this runs on a state notification or on the 30 s safety
        // tick. Both reads below are cached, so a tick costs one cheap cache check, and the
        // weather and media providers post their own change notification after a real change.
        weather.refreshIfNeeded()
        let wantsTrack = preferences.mode == .adaptive || preferences.mode == .nowPlaying
        let track = wantsTrack ? host.nowPlayingTrack(maxAge: 25) : nil
        let usesFahrenheit = preferences.temperatureUnit.usesFahrenheit(
            widgetValue: weather.usesFahrenheit
        )
        let input = MenuBarStatusBuilder.input(
            host: host,
            mode: preferences.mode,
            temperature: weather.celsius,
            fahrenheit: usesFahrenheit,
            track: track
        )
        let content = MenuBarStatusFormatter.adaptiveContent(for: input)
        let artwork: NSImage? = {
            guard content.isMusic || (preferences.mode == .nowPlaying && input.isTrackPlaying),
                  preferences.showsArtwork
            else { return nil }
            return track?.artworkData.flatMap(NSImage.init(data:))
        }()
        let title = MenuBarStatusFormatter.title(for: input)
        button.image = MenuBarStatusIcon.image(
            symbolName: MenuBarStatusFormatter.symbolName(for: input),
            artwork: artwork
        )
        button.attributedTitle = Self.statusTitle(title)
        statusItem?.length = title == nil ? NSStatusItem.squareLength : NSStatusItem.variableLength
        let label = MenuBarStatusFormatter.accessibilityLabel(input)
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    /// ` 24°` in the menu bar's own size, with tabular digits so the item does not jitter.
    private static func statusTitle(_ text: String?) -> NSAttributedString {
        guard let text else { return NSAttributedString() }
        return NSAttributedString(
            string: " " + text,
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)]
        )
    }

    // MARK: Live wallpaper

    private var video: VideoWallpaperController { host.videoWallpaper }

    @objc private func videoStateChanged() {
        refreshVideoMenu()
    }

    private func refreshVideoMenu() {
        MainActor.assumeIsolated { refreshVideoMenuOnMain() }
    }

    @MainActor private func refreshVideoMenuOnMain() {
        guard let title = videoTitleItem else { return }
        title.title = video.settings.isEnabled
            ? (video.currentTitle ?? "Live wallpaper")
            : "Live wallpaper is off"
        title.image = NSImage(systemSymbolName: "sparkles.tv", accessibilityDescription: nil)
        videoPauseItem?.title = video.isPaused ? "Resume Wallpaper" : "Pause Wallpaper"
        videoPauseItem?.isEnabled = video.settings.isEnabled
        activePlaybackItem?.title = activePlaybackTitle
        videoNextItem?.isEnabled = video.settings.isEnabled && video.playlistCount > 1
        videoSpeedItem?.isEnabled = video.settings.isEnabled
        videoSpeedItem?.submenu?.items.forEach { item in
            item.state = abs(video.settings.clampedRate - Double(item.tag) / 100) < 0.01 ? .on : .off
        }

        let reason: String?
        if !video.settings.isEnabled {
            reason = nil
        } else if video.isPaused {
            reason = "Paused: you paused it"
        } else if let first = video.lastReasons.first {
            if first == .hidden {
                let percent = Int((video.conditions.coverage * 100).rounded())
                reason = "Paused: \(percent)% covered by windows"
            } else {
                reason = "Paused: \(first.title)"
            }
        } else {
            reason = nil
        }
        videoReasonItem?.title = reason ?? ""
        videoReasonItem?.isHidden = reason == nil

        // The checkmark already says whether these are on; the title stays stable so the
        // item does not change width under the pointer.
        calmMenuItem?.state = host.isCalmDesktop ? .on : .off
        calmMenuItem?.title = "Calm Desktop"
        interactiveMenuItem?.state = host.areWidgetsInteractive ? .on : .off
        interactiveMenuItem?.title = "Interactive Widgets"
        // Top-level Next only acts on an active engine: next video clip, or next Depth phase.
        activeNextItem?.isEnabled = video.settings.isEnabled
            ? video.playlistCount > 1
            : host.depthWallpaper.isEnabled
        overlapWarningItem?.state = WidgetPlacementPreferences.load().warnOnOverlap ? .on : .off
        dockStatusItem?.title = host.coordinator.dockStatus
        refreshVinylSceneStates()
    }

    @objc private func toggleCalmDesktop() {
        MainActor.assumeIsolated {
            host.setCalmDesktop(!host.isCalmDesktop)
            refreshVideoMenuOnMain()
            refreshStatusItemOnMain()
        }
    }

    @objc private func toggleInteractiveWidgets() {
        MainActor.assumeIsolated {
            host.setWidgetsInteractive(!host.areWidgetsInteractive)
            refreshStatusItemOnMain()
        }
    }

    @objc private func toggleVideoPause() {
        MainActor.assumeIsolated {
            video.toggleManualPause()
            refreshVideoMenuOnMain()
        }
    }

    @objc private func nextVideoScene() {
        MainActor.assumeIsolated {
            video.next()
            refreshVideoMenuOnMain()
        }
    }

    /// The power menu's transport follows whichever engine is painting: video when it is on,
    /// otherwise the Depth scene, so the item is never a no-op on a Depth-only desktop.
    /// What the first power item should say, given which engine is actually on screen.
    @MainActor private var activePlaybackTitle: String {
        if video.settings.isEnabled {
            return video.isPaused ? "Resume Wallpaper" : "Pause Wallpaper"
        }
        return host.depthWallpaper.isEnabled ? "Turn Scene Off" : "Turn Scene On"
    }

    @objc private func toggleActivePlayback() {
        MainActor.assumeIsolated {
            if video.settings.isEnabled {
                video.toggleManualPause()
            } else {
                let enable = !host.depthWallpaper.isEnabled
                if enable {
                    host.deactivateOtherWallpaperEngines(except: .depth)
                }
                host.depthWallpaper.setEnabled(enable)
            }
            refreshVideoMenuOnMain()
            refreshStatusItemOnMain()
        }
    }

    @objc private func nextActiveScene() {
        MainActor.assumeIsolated {
            if video.settings.isEnabled {
                if video.playlistCount > 1 { video.next() }
            } else if host.depthWallpaper.isEnabled {
                let phases = DepthPhaseKind.allCases
                let current = host.depthWallpaper.settings.phaseOverride
                let index = current.flatMap { phases.firstIndex(of: $0) } ?? -1
                host.depthWallpaper.update({ settings in
                    settings.phaseOverride = phases[(index + 1) % phases.count]
                    settings.scrubberMinutes = nil
                }, animated: true)
            }
            refreshVideoMenuOnMain()
            refreshStatusItemOnMain()
        }
    }

    @objc private func setVideoRate(_ sender: NSMenuItem) {
        let rate = Double(sender.tag) / 100
        MainActor.assumeIsolated {
            video.update { $0.playbackRate = rate }
            refreshVideoMenuOnMain()
        }
    }

    /// Shows a short-lived message under the health line, then clears it. Kept apart from the
    /// health line so a state refresh cannot wipe it before the user reads it.
    private func showTransient(_ message: String) {
        messageMenuItem?.title = message
        messageMenuItem?.isHidden = false
        messageClearWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.messageMenuItem?.isHidden = true
        }
        messageClearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    public func menuWillOpen(_ menu: NSMenu) {
        refreshStatus()
        isMenuOpen = true
    }

    public func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
    }

    /// Lists every installed widget with a check for the visible ones, so a hidden widget can
    /// be shown again from here. Visibility is deliberately the only per-widget control in the
    /// menu bar: the Widget Library owns installing, removing and placement, and the submenu
    /// ends with a link to it. Rebuilt only when the list changes and never while the menu is
    /// open (replacing items under the cursor makes the menu flicker and drops clicks).
    private func refreshActiveWidgets() {
        guard let submenu = activeWidgetsSubmenu, !isMenuOpen else { return }
        let ids = host.widgetIDs
        let signature = ids.map { "\($0):\(host.settings(for: $0).hidden)" }
        guard signature != renderedWidgets else { return }
        renderedWidgets = signature

        submenu.removeAllItems()
        if ids.isEmpty {
            let empty = NSMenuItem(title: "No widgets installed", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            submenu.addItem(empty)
        } else {
            for id in ids {
                let item = NSMenuItem(title: Self.displayName(for: id), action: #selector(toggleWidget(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = id
                item.state = host.settings(for: id).hidden ? .off : .on
                submenu.addItem(item)
            }
        }
        // The list is a shortcut for the one thing that is worth doing without leaving the menu
        // bar — showing or hiding a widget. Everything else (installing, removing, placement)
        // lives in the Widget Library, and the item says so rather than leaving the user to
        // guess which surface is authoritative.
        submenu.addItem(.separator())
        let manage = NSMenuItem(
            title: "Manage in Widget Library…",
            action: #selector(openLibrary),
            keyEquivalent: ""
        )
        manage.target = self
        submenu.addItem(manage)
    }

    /// `liquid-glass-calendar-widget-index-jsx` → `liquid glass calendar`.
    static func displayName(for id: String) -> String {
        var name = id
        for suffix in ["-index-jsx", "-index-js", "-index-coffee", "-jsx", "-js", "-coffee"] where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
            break
        }
        if name.hasSuffix("-widget") { name = String(name.dropLast("-widget".count)) }
        return name.replacingOccurrences(of: "-", with: " ")
    }

    @objc private func toggleWidget(_ sender: NSMenuItem) {
        // Toggle visibility of the widget whose id matches the menu item title
        guard let widgetID = sender.representedObject as? String else { return }
        let currentSettings = host.settings(for: widgetID)
        host.updateSettings(widgetID) { $0.hidden = !currentSettings.hidden }
        sender.state = sender.state == .on ? .off : .on
        renderedWidgets = []
    }

    @objc private func refreshAll() { host.refreshWidgets() }
    @objc private func reloadWidgets() { host.reloadWidgets() }
    @objc private func openWidgetFolder() { host.revealWidgetDirectory() }
    @objc private func installBundledWidgets() { host.installPresets() }
    /// Desktop placement in the menu bar, next to the widgets it affects: how the KatiKati dock
    /// is treated, whether an overlap is pointed out, and the dock's current measurement.
    private func desktopWidgetsMenu() -> NSMenuItem {
        let placement = WidgetPlacementPreferences.load()
        let root = NSMenuItem(title: "Desktop Widgets", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false

        let warn = makeMenuItem("Warn when a widget may be covered", #selector(toggleOverlapWarning))
        warn.state = placement.warnOnOverlap ? .on : .off
        submenu.addItem(warn)
        overlapWarningItem = warn

        submenu.addItem(.separator())
        let status = NSMenuItem(title: host.coordinator.dockStatus, action: nil, keyEquivalent: "")
        status.isEnabled = false
        submenu.addItem(status)
        dockStatusItem = status

        root.submenu = submenu
        return root
    }

    /// The three rooms, reachable in one right-click. "Off" is explicit so a vinyl scene can be
    /// dismissed without hunting for the toggle in the Studio.
    private func vinylSceneMenu() -> NSMenuItem {
        return MainActor.assumeIsolated {
            let root = NSMenuItem(title: "Vinyl Scene", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            submenu.autoenablesItems = false
            let off = NSMenuItem(title: "Off", action: #selector(disableVinyl), keyEquivalent: "")
            off.target = self
            off.state = host.vinylTurntable.isEnabled ? .off : .on
            submenu.addItem(off)
            vinylOffItem = off
            submenu.addItem(.separator())
            vinylVariantItems = []
            let active = host.vinylTurntable.isEnabled
                ? host.vinylTurntable.settings.scene.variant
                : nil
            for (index, variant) in VinylSceneVariant.allCases.enumerated() {
                let item = NSMenuItem(title: variant.title, action: #selector(selectVinylVariant(_:)), keyEquivalent: "")
                item.target = self
                item.tag = index
                item.state = variant == active ? .on : .off
                submenu.addItem(item)
                vinylVariantItems.append(item)
            }
            root.submenu = submenu
            return root
        }
    }

    @objc private func selectVinylVariant(_ sender: NSMenuItem) {
        let variants = VinylSceneVariant.allCases
        guard variants.indices.contains(sender.tag) else { return }
        MainActor.assumeIsolated {
            host.deactivateOtherWallpaperEngines(except: .vinyl)
            host.vinylTurntable.update { settings in
                settings.scene.variant = variants[sender.tag]
                settings.isEnabled = true
            }
            refreshVinylSceneStates()
        }
    }

    @objc private func disableVinyl() {
        MainActor.assumeIsolated {
            host.vinylTurntable.setEnabled(false)
            refreshVinylSceneStates()
        }
    }

    /// Keeps the Vinyl Scene submenu checkmarks in step with the active room.
    @MainActor private func refreshVinylSceneStates() {
        let enabled = host.vinylTurntable.isEnabled
        let active = enabled ? host.vinylTurntable.settings.scene.variant : nil
        vinylOffItem?.state = enabled ? .off : .on
        for (index, item) in vinylVariantItems.enumerated() where index < VinylSceneVariant.allCases.count {
            item.state = VinylSceneVariant.allCases[index] == active ? .on : .off
        }
    }

    @objc private func openLockStudio() {
        MainActor.assumeIsolated { host.lockScreenStudio.show() }
    }

    @objc private func toggleLayoutEditing() {
        MainActor.assumeIsolated { host.toggleLayoutEditing() }
    }

    @objc private func toggleLockAllWidgets() {
        MainActor.assumeIsolated { host.toggleLockAllWidgets() }
    }

    @objc private func toggleOverlapWarning() {
        var placement = WidgetPlacementPreferences.load()
        placement.warnOnOverlap.toggle()
        placement.save()
        overlapWarningItem?.state = placement.warnOnOverlap ? .on : .off
    }

    @objc private func openLibrary() { onOpenLibrary?() }
    @objc private func addWidgets() { onAddWidgets?() }
    @objc private func visitGallery() { host.visitGallery() }
    @objc private func showPreferences() { onShowPreferences?() }
    @objc private func showAllWidgets() {
        // No confirmation — this is an explicit power action the user invoked.
        host.enableAllVisibleNow()
        onOpenLibrary?()
    }
    @objc private func hideAllWidgets() {
        host.disableAllNow()
        onOpenLibrary?()
    }
    @objc private func checkForUpdates() { MainActor.assumeIsolated { UpdateController.shared.checkForUpdates() } }
    @objc private func quit() { onQuit?() }

    private func makeMenuItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: "")
        menuItem.target = self
        return menuItem
    }

    /// Draws the menu-bar glyph so the app carries no image assets of its own.
    private static func makeIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.black.setStroke()
        let rect = NSRect(x: 2.5, y: 2.5, width: 13, height: 13)
        let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
        path.lineWidth = 1.6
        path.stroke()
        path.move(to: NSPoint(x: 6, y: 10))
        path.line(to: NSPoint(x: 12, y: 10))
        path.move(to: NSPoint(x: 6, y: 7.5))
        path.line(to: NSPoint(x: 12, y: 7.5))
        path.stroke()
        image.unlockFocus()
        image.isTemplate = true
        return image
    }
}
