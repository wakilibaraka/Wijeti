import Foundation

/// The active Space, when the platform will say.
///
/// macOS publishes `NSWorkspace.activeSpaceDidChangeNotification` but not a per-Space id through
/// public API. The identifier here comes from the WindowServer's connection, resolved weakly with
/// `dlsym`: when the symbol is missing (a future OS, or a hardened environment) the provider
/// returns `nil` and per-Space scenes simply stay inert instead of guessing. The same private
/// surface is already used deliberately by `OverlaySpaceHost` for the lock overlay, so this stays
/// in one narrow place rather than spreading through the layout code.
public final class ActiveSpaceIDProvider {
    private typealias MainConnectionFn = @convention(c) () -> Int32
    private typealias GetActiveSpaceFn = @convention(c) (Int32) -> UInt64

    private let connection: MainConnectionFn?
    private let activeSpace: GetActiveSpaceFn?
    /// Logged once so a packaged run shows whether the provider is usable.
    private var reportedUnavailable = false

    public init() {
        let handle = dlopen(nil, RTLD_LAZY)
        connection = handle.flatMap { dlsym($0, "CGSMainConnectionID") }
            .map { unsafeBitCast($0, to: MainConnectionFn.self) }
        activeSpace = handle.flatMap { dlsym($0, "CGSGetActiveSpace") }
            .map { unsafeBitCast($0, to: GetActiveSpaceFn.self) }
    }

    public var isAvailable: Bool { connection != nil && activeSpace != nil }

    /// `nil` when the provider cannot answer — the caller must treat that as "no per-Space scene"
    /// rather than as space 0.
    public func currentSpaceID() -> Int? {
        guard let connection, let activeSpace else {
            if !reportedUnavailable {
                reportedUnavailable = true
                NSLog("space: no active-Space provider on this system; per-Space scenes stay off")
            }
            return nil
        }
        let id = activeSpace(connection())
        guard id != 0 else { return nil }
        return Int(id)
    }
}
