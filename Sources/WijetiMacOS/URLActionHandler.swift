import AppKit
import Foundation
import WijetiCore

/// Turns a `wijeti://` URL into the app action it names.
///
/// The grammar lives in `WijetiCore.WijetiURLRouter` (and is tested there); this type only maps a
/// parsed action onto the surfaces that already implement it, so Shortcuts, Raycast and a plain
/// `open` command reach exactly the same code a click does.
@MainActor
public struct URLActionHandler {
    public var openLibrary: (_ category: String?) -> Void
    public var addWidget: (_ presetID: String) -> Void
    public var openWallpaperFolder: (_ path: String?) -> Void
    public var applyScene: (_ presetID: String) -> Void
    public var setCalmDesktop: (_ enabled: Bool) -> Void
    public var playback: (_ command: PlaybackCommand) -> Void
    public var refreshWidgets: () -> Void
    public var reloadWidgets: () -> Void
    public var setWidgetsLocked: (_ locked: Bool) -> Void
    public var setWidgetsInteractive: (_ enabled: Bool) -> Void
    public var setLayoutEditing: (_ enabled: Bool) -> Void

    public init(
        openLibrary: @escaping (_ category: String?) -> Void,
        addWidget: @escaping (_ presetID: String) -> Void,
        openWallpaperFolder: @escaping (_ path: String?) -> Void,
        applyScene: @escaping (_ presetID: String) -> Void,
        setCalmDesktop: @escaping (_ enabled: Bool) -> Void,
        playback: @escaping (_ command: PlaybackCommand) -> Void,
        refreshWidgets: @escaping () -> Void = {},
        reloadWidgets: @escaping () -> Void = {},
        setWidgetsLocked: @escaping (_ locked: Bool) -> Void = { _ in },
        setWidgetsInteractive: @escaping (_ enabled: Bool) -> Void = { _ in },
        setLayoutEditing: @escaping (_ enabled: Bool) -> Void = { _ in }
    ) {
        self.openLibrary = openLibrary
        self.addWidget = addWidget
        self.openWallpaperFolder = openWallpaperFolder
        self.applyScene = applyScene
        self.setCalmDesktop = setCalmDesktop
        self.playback = playback
        self.refreshWidgets = refreshWidgets
        self.reloadWidgets = reloadWidgets
        self.setWidgetsLocked = setWidgetsLocked
        self.setWidgetsInteractive = setWidgetsInteractive
        self.setLayoutEditing = setLayoutEditing
    }

    /// Returns whether the URL named a supported action; an unknown host is logged, never guessed.
    @discardableResult
    public func handle(_ url: URL) -> Bool {
        guard let action = WijetiURLRouter.action(from: url) else {
            NSLog("url: no action for %@", url.absoluteString)
            return false
        }
        switch action {
        case .library(let category):
            openLibrary(category)
        case .addWidget(let id):
            addWidget(id)
        case .wallpaperFolder(let path):
            openWallpaperFolder(path)
        case .scene(let id):
            applyScene(id)
        case .calm(let enabled):
            setCalmDesktop(enabled)
        case .playback(let command):
            playback(command)
        case .refresh:
            refreshWidgets()
        case .reload:
            reloadWidgets()
        case .lockAll(let locked):
            setWidgetsLocked(locked)
        case .interactive(let enabled):
            setWidgetsInteractive(enabled)
        case .layout(let enabled):
            setLayoutEditing(enabled)
        }
        NSLog("url: %@ → %@", url.absoluteString, String(describing: action))
        return true
    }
}
