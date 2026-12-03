import AppKit
import Foundation

/// Pins the lock-screen panels into a private SkyLight space at the screen-lock level, so they
/// composite over the login window instead of below it.
///
/// Two halves are load-bearing, and leaving either out is why an ordinary overlay never appears on
/// the lock screen:
///
/// * **Space absolute level.** A space created at the default absolute level (0) is a desktop-level
///   space: its windows are composed under `loginwindow`'s shield even at `screenSaverWindow` level.
///   Level 300 is `kCGSSpaceAbsoluteLevelScreenLock` and 400 is
///   `kSLSSpaceAbsoluteLevelNotificationCenterAtScreenLock` — the layer the system's own lock-screen
///   widgets live in, and the value this uses.
/// * **`canBecomeVisibleWithoutLogin`.** AppKit otherwise suppresses a window while the session is
///   locked, whatever its level; the panels set it too.
///
/// Membership is only ever proven by reading it back: `SLSCopySpacesForWindows` with mask `0x7`
/// reports a space's own windows as belonging to none, so the read-back must use `0xF`. When any
/// symbol is missing (older macOS, a renamed private function) `make()` returns nil and the panels
/// keep their old behaviour rather than the lock screen refusing to draw.
///
/// The level values and the call shapes follow Lakr233/SkyLightWindow (MIT), which demonstrates the
/// technique working — without entitlements — on current macOS.
final class OverlaySpaceHost {
    /// `WIJETI_OVERLAY_SPACE=0` restores the old behaviour, so the two paths can be A/B tested on
    /// the same machine without a rebuild.
    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["WIJETI_OVERLAY_SPACE"] != "0"
    }

    /// The private levels a space can be created at, highest last.
    enum SpaceLevel: Int32 {
        case desktop = 0
        case setupAssistant = 100
        case securityAgent = 200
        case screenLock = 300
        case notificationCenterAtScreenLock = 400
        case bootProgress = 500
        case voiceOver = 600
    }

    /// 400 by default. `WIJETI_OVERLAY_SPACE_LEVEL` overrides it, because the right layer can move
    /// between releases and finding it again should not need a rebuild.
    static var configuredLevel: SpaceLevel {
        if let raw = ProcessInfo.processInfo.environment["WIJETI_OVERLAY_SPACE_LEVEL"],
           let value = Int32(raw),
           let level = SpaceLevel(rawValue: value) {
            return level
        }
        return .notificationCenterAtScreenLock
    }

    private typealias MainConnectionIDFn = @convention(c) () -> Int32
    private typealias SpaceCreateFn = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias SpaceDestroyFn = @convention(c) (Int32, Int32) -> Int32
    private typealias SpaceSetAbsoluteLevelFn = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias SpaceListFn = @convention(c) (Int32, CFArray) -> Int32
    private typealias SpaceAddWindowsFn = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32
    private typealias CopySpacesForWindowsFn = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    private struct Symbols {
        let cid: Int32
        let create: SpaceCreateFn
        let destroy: SpaceDestroyFn
        let setAbsoluteLevel: SpaceSetAbsoluteLevelFn
        let show: SpaceListFn
        let hide: SpaceListFn
        let addWindows: SpaceAddWindowsFn
        let copySpaces: CopySpacesForWindowsFn
    }

    private static let symbols: Symbols? = {
        guard let handle = dlopen(
            "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
            RTLD_LAZY
        ) else { return nil }
        func load<T>(_ name: String, as: T.Type) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: T.self) }
        }
        guard let cidFn = load("SLSMainConnectionID", as: MainConnectionIDFn.self),
              let create = load("SLSSpaceCreate", as: SpaceCreateFn.self),
              let destroy = load("SLSSpaceDestroy", as: SpaceDestroyFn.self),
              let setLevel = load("SLSSpaceSetAbsoluteLevel", as: SpaceSetAbsoluteLevelFn.self),
              let show = load("SLSShowSpaces", as: SpaceListFn.self),
              let hide = load("SLSHideSpaces", as: SpaceListFn.self),
              let addWindows = load("SLSSpaceAddWindowsAndRemoveFromSpaces", as: SpaceAddWindowsFn.self),
              let copySpaces = load("SLSCopySpacesForWindows", as: CopySpacesForWindowsFn.self)
        else { return nil }
        return Symbols(cid: cidFn(), create: create, destroy: destroy, setAbsoluteLevel: setLevel,
                       show: show, hide: hide, addWindows: addWindows, copySpaces: copySpaces)
    }()

    /// Nil when the switch is off or a symbol is gone: the caller then keeps the old behaviour.
    static func make() -> OverlaySpaceHost? {
        guard isEnabled, symbols != nil else { return nil }
        return OverlaySpaceHost()
    }

    private init() {}

    deinit {
        tearDown()
    }

    private var spaceID: Int32?
    private(set) var level: SpaceLevel = .notificationCenterAtScreenLock

    /// Moves the windows into the private space. Windows already in it are skipped. Returns whether
    /// every target reads back as a member — the only proof that the pin took.
    @discardableResult
    func pin(windowNumbers: [Int]) -> Bool {
        guard let symbols = Self.symbols else { return false }
        let targets = windowNumbers.filter { $0 > 0 }
        guard !targets.isEmpty, let sid = ensureSpace(symbols) else { return false }
        let missing = targets.filter { !isPinned(windowNumber: $0) }
        guard !missing.isEmpty else { return true }
        // Selector 0x7: also remove the window from the spaces it came from, or it stays a member
        // of its desktop space and is composed there as well.
        _ = symbols.addWindows(symbols.cid, sid, missing.map { NSNumber(value: $0) } as CFArray, 0x7)
        return missing.allSatisfy { isPinned(windowNumber: $0) }
    }

    /// Read-back: is this window in our private space right now?
    func isPinned(windowNumber: Int) -> Bool {
        guard let sid = spaceID, windowNumber > 0, let symbols = Self.symbols,
              let raw = symbols.copySpaces(
                symbols.cid,
                0xF,
                [NSNumber(value: windowNumber)] as CFArray
              )?.takeRetainedValue() as? [NSNumber]
        else { return false }
        return raw.contains { $0.int32Value == sid }
    }

    /// One line a live check can grep: the space id, its level and how many panels read back as
    /// members.
    func describe(windowNumbers: [Int]) -> String {
        let pinned = windowNumbers.filter { isPinned(windowNumber: $0) }
        return "space=\(spaceID.map(String.init) ?? "none") level=\(level.rawValue) "
            + "pinned=\(pinned.count)/\(windowNumbers.count)"
    }

    /// Released before quit so no empty space is left behind. WindowServer also reclaims it when the
    /// process dies; this only keeps a long session tidy.
    func tearDown() {
        guard let sid = spaceID, let symbols = Self.symbols else { return }
        _ = symbols.hide(symbols.cid, [NSNumber(value: sid)] as CFArray)
        _ = symbols.destroy(symbols.cid, sid)
        spaceID = nil
    }

    private func ensureSpace(_ symbols: Symbols) -> Int32? {
        if let spaceID { return spaceID }
        // Type 1: the space the system reports as level 3, where windows do not take part in
        // desktop transitions.
        let sid = symbols.create(symbols.cid, 1, 0)
        guard sid != 0 else { return nil }
        let level = Self.configuredLevel
        _ = symbols.setAbsoluteLevel(symbols.cid, sid, level.rawValue)
        _ = symbols.show(symbols.cid, [NSNumber(value: sid)] as CFArray)
        spaceID = sid
        self.level = level
        return sid
    }
}
