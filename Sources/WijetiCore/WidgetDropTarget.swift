import Foundation

/// What a widget accepts when the user drops something on it.
///
/// Declared in the widget's `widget.json` as `drop: ["image", "file", "text"]`. Desktop windows
/// only register for the kinds their widgets actually declare, so a clipboard drag meant for the
/// desktop is never swallowed by an unrelated card.
public struct WidgetDropTarget: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case image
        case file
        case text
    }

    public var kinds: Set<Kind>

    public init(kinds: Set<Kind>) {
        self.kinds = kinds
    }

    public var isEmpty: Bool { kinds.isEmpty }

    /// Reads the manifest value. Unknown strings are ignored rather than failing the widget, and a
    /// missing key means "not a drop target" — the default, and the safe one.
    public init?(raw: Any?) {
        guard let values = Self.strings(from: raw) else { return nil }
        let kinds = Set(values.compactMap { Kind(rawValue: $0.lowercased()) })
        guard !kinds.isEmpty else { return nil }
        self.kinds = kinds
    }

    public static func parse(_ raw: Any?) -> WidgetDropTarget? {
        WidgetDropTarget(raw: raw)
    }

    private static func strings(from raw: Any?) -> [String]? {
        if let list = raw as? [String] { return list }
        if let list = raw as? [Any] { return list.compactMap { $0 as? String } }
        if let single = raw as? String { return [single] }
        return nil
    }
}
