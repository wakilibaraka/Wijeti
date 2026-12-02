import Foundation

/// Where the desktop warning ended up, for `--warn-log`.
///
/// A screenshot of a floating panel is not always available on a desktop full of other apps, so
/// the resolved placement is recorded instead: the dock band top, the work area, the toast origin
/// and the gap it leaves. `nil` (nothing recorded) while no report was requested.
public enum WarningToastDecision {
    public nonisolated(unsafe) static var log: String?

    public static func record(_ line: String) {
        guard let log else { return }
        let stamp = ISO8601DateFormatter().string(from: Date())
        let text = "\(stamp) \(line)\n"
        if let data = text.data(using: .utf8), let handle = FileHandle(forWritingAtPath: log) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? text.write(toFile: log, atomically: true, encoding: .utf8)
        }
    }
}
