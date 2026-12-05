import AppKit
import Carbon.HIToolbox

/// Registers the wallpaper shortcuts with the system.
///
/// Registration either succeeds or fails with `eventHotKeyExistsErr` when another app already
/// owns the combination, so `install` returns the names it could not claim instead of leaving
/// the user with a shortcut that silently does nothing.
@MainActor
public final class GlobalHotKeyController {
    public struct Shortcut {
        public let name: String
        public let keyCode: UInt32
        public let modifiers: UInt32
        public let action: () -> Void
        /// Called when the combination is released, for push-to-peek. Carbon reports the press
        /// only through the hot-key event; the release needs its own event kind.
        public let releaseAction: (() -> Void)?

        public init(name: String, keyCode: UInt32, modifiers: UInt32,
                    action: @escaping () -> Void, releaseAction: (() -> Void)? = nil) {
            self.name = name
            self.keyCode = keyCode
            self.modifiers = modifiers
            self.action = action
            self.releaseAction = releaseAction
        }
    }

    public private(set) var conflicts: [String] = []
    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var releaseActions: [UInt32: (() -> Void)] = [:]
    private var handler: EventHandlerRef?
    private var nextID: UInt32 = 1

    private static let signature: OSType = 0x574A_4854 // 'WJHT'
    private static let shortcutModifiers = UInt32(controlKey | optionKey | cmdKey)

    public init() {}

    deinit {
        for ref in refs {
            UnregisterEventHotKey(ref)
        }
        if let handler {
            RemoveEventHandler(handler)
        }
    }

    /// ⌃⌥⌘Space / ⌃⌥⌘← / ⌃⌥⌘→. Arrows are separate physical keys, so they are separate codes.
    /// The pause/step shortcuts, plus the hold-to-peek pair when the caller supplies it. Peek uses
    /// ⌃⌥Space rather than the existing ⌃⌥⌘Space, so holding pause cannot also raise the desktop.
    public static func defaultBindings(togglePause: @escaping () -> Void,
                                       previous: @escaping () -> Void,
                                       next: @escaping () -> Void,
                                       peekStart: (() -> Void)? = nil,
                                       peekEnd: (() -> Void)? = nil) -> [Shortcut] {
        var shortcuts = [
            Shortcut(name: "⌃⌥⌘Space (pause/resume)", keyCode: UInt32(kVK_Space),
                     modifiers: shortcutModifiers, action: togglePause),
            Shortcut(name: "⌃⌥⌘← (previous scene)", keyCode: UInt32(kVK_LeftArrow),
                     modifiers: shortcutModifiers, action: previous),
            Shortcut(name: "⌃⌥⌘→ (next scene)", keyCode: UInt32(kVK_RightArrow),
                     modifiers: shortcutModifiers, action: next),
        ]
        if let peekStart, let peekEnd {
            shortcuts.append(Shortcut(
                name: "⌃⌥Space (hold to peek)", keyCode: UInt32(kVK_Space),
                modifiers: UInt32(controlKey | optionKey),
                action: peekStart, releaseAction: peekEnd
            ))
        }
        return shortcuts
    }

    @discardableResult
    public func install(_ shortcuts: [Shortcut]) -> [String] {
        uninstall()
        installHandlerIfNeeded()
        conflicts = []
        for shortcut in shortcuts {
            let id = nextID
            nextID += 1
            var reference: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
            let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, hotKeyID,
                                            GetApplicationEventTarget(), 0, &reference)
            if status == noErr, let reference {
                actions[id] = shortcut.action
                if let release = shortcut.releaseAction {
                    releaseActions[id] = release
                }
                refs.append(reference)
            } else {
                conflicts.append(shortcut.name)
                NSLog("global hotkey: could not register %@ (OSStatus %d)",
                      shortcut.name, Int(status))
            }
        }
        return conflicts
    }

    public func uninstall() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        actions.removeAll()
        releaseActions.removeAll()
        if let handler {
            RemoveEventHandler(handler)
            self.handler = nil
        }
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                          eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                          eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let userData = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, eventTypes.count,
                            &eventTypes, userData, &handler)
    }

    fileprivate func handle(_ event: EventRef?) -> OSStatus {
        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                       EventParamType(typeEventHotKeyID), nil,
                                       MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
        guard status == noErr, hotKeyID.signature == Self.signature else {
            return OSStatus(eventNotHandledErr)
        }
        if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
            guard let release = releaseActions[hotKeyID.id] else { return OSStatus(eventNotHandledErr) }
            release()
            return noErr
        }
        guard let action = actions[hotKeyID.id] else { return OSStatus(eventNotHandledErr) }
        action()
        return noErr
    }
}

/// A C callback cannot be a closure that captures, so it reaches the controller through the
/// user-data pointer. Carbon delivers hot-key events on the main thread.
private let hotKeyHandler: EventHandlerUPP = { _, event, userData in
    guard let userData else { return OSStatus(eventNotHandledErr) }
    let controller = Unmanaged<GlobalHotKeyController>.fromOpaque(userData).takeUnretainedValue()
    return MainActor.assumeIsolated { controller.handle(event) }
}
