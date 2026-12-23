import Foundation

/// The defaults domain the app reads and writes.
///
/// Normal launches use `UserDefaults.standard`. A run started with `--settings <dir>` is a
/// development or livecheck run: it gets its own suite, derived from that folder, so it can
/// never read or overwrite the user's real preferences.
public enum AppDefaults {
    public static let isolatedSuitePrefix = "com.wijeti.Wijeti.isolated"

    private static let lock = NSLock()
    private nonisolated(unsafe) static var storage: UserDefaults = .standard
    private nonisolated(unsafe) static var isolatedSuite: String?

    /// The defaults object every app code path should use.
    public static var current: UserDefaults {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    /// True while this process writes to an isolated suite instead of the real domain.
    public static var isIsolated: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isolatedSuite != nil
    }

    /// Switches every `AppDefaults.current` read and write to an isolated suite.
    /// Safe to call more than once; the same settings folder always yields the same suite.
    @discardableResult
    public static func isolate(settingsDirectory: URL) -> String {
        let canonical = settingsDirectory.standardizedFileURL.path
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in canonical.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        let suite = "\(isolatedSuitePrefix).\(String(hash, radix: 16))"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        lock.lock()
        storage = defaults
        isolatedSuite = suite
        lock.unlock()
        return suite
    }

    /// Deletes an isolated suite when its run ends, so test runs leave no preferences behind.
    public static func discardIsolatedSuite() {
        lock.lock()
        let suite = isolatedSuite
        if suite != nil {
            storage = .standard
            isolatedSuite = nil
        }
        lock.unlock()
        guard let suite else { return }
        let defaults = UserDefaults(suiteName: suite)
        defaults?.removePersistentDomain(forName: suite)
        defaults?.synchronize()
        let home = ProcessInfo.processInfo.environment["HOME"]
            ?? FileManager.default.homeDirectoryForCurrentUser.path
        try? FileManager.default.removeItem(atPath: "\(home)/Library/Preferences/\(suite).plist")
    }

    /// Test hook: returns to the real standard domain.
    public static func resetForTesting() {
        lock.lock()
        storage = .standard
        isolatedSuite = nil
        lock.unlock()
    }
}
