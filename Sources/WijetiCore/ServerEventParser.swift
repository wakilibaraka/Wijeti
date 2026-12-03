import Foundation

/// The two stdout signals the host cares about. The Objective-C original scanned raw
/// output for these substrings; buffering whole lines makes that safe when a signal
/// arrives split across two reads, which pipe reads routinely do.
public enum ServerEvent: Equatable, Sendable {
    case started
    case addressInUse
}

public struct ServerEventParser: Sendable {
    private static let maxPendingBytes = 64 * 1024
    private static let retainedTailBytes = 4 * 1024

    private var pending: String = ""

    public init() {}

    public mutating func consume(_ chunk: Data) -> [ServerEvent] {
        consume(String(decoding: chunk, as: UTF8.self))
    }

    public mutating func consume(_ chunk: String) -> [ServerEvent] {
        pending += chunk
        var events: [ServerEvent] = []
        var cursor = pending.startIndex
        while let newline = pending[cursor...].firstIndex(of: "\n") {
            let line = pending[cursor..<newline]
            if let event = ServerEventParser.event(for: line) {
                events.append(event)
            }
            cursor = pending.index(after: newline)
        }
        if cursor != pending.startIndex {
            pending = String(pending[cursor...])
        }
        if pending.utf8.count > Self.maxPendingBytes {
            pending = String(pending.suffix(Self.retainedTailBytes))
        }
        return events
    }

    /// Emits an event for a final line that never got its newline.
    public mutating func flush() -> [ServerEvent] {
        let line = pending
        pending = ""
        guard let event = ServerEventParser.event(for: line) else { return [] }
        return [event]
    }

    private static func event<S: StringProtocol>(for line: S) -> ServerEvent? {
        if line.contains("server started") { return .started }
        if line.contains("EADDRINUSE") { return .addressInUse }
        return nil
    }
}
