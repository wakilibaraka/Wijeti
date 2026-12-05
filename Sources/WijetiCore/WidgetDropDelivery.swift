import Foundation

/// One drop as the page reports it.
///
/// The web view cannot hand a native file URL to a widget, so the injected script reads the files
/// the user dropped and posts name, type and bytes. Core decodes that dictionary, which also
/// makes the payload testable without a browser.
public struct WidgetDropPayload: Equatable, Sendable {
    public struct File: Equatable, Sendable {
        public var name: String
        public var mime: String
        public var data: Data

        public init(name: String, mime: String, data: Data) {
            self.name = name
            self.mime = mime
            self.data = data
        }
    }

    public var widgetID: String
    public var text: String?
    public var files: [File]

    public init(widgetID: String, text: String? = nil, files: [File] = []) {
        self.widgetID = widgetID
        self.text = text
        self.files = files
    }

    public var isEmpty: Bool { files.isEmpty && (text?.isEmpty ?? true) }

    /// Reads a file the OS handed us during a drag session. The type comes from the URL itself,
    /// the same guess the page makes from MIME when a drop arrives through the DOM.
    public static func file(fromFileURL url: URL, maximumBytes: Int) -> File? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= maximumBytes,
              let data = try? Data(contentsOf: url)
        else { return nil }
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)?.preferredMIMEType ?? ""
        return File(name: url.lastPathComponent, mime: type, data: data)
    }

    /// Reads the message body posted by the injected drop script. Unreadable file entries are
    /// skipped rather than failing the whole drop.
    public init?(dictionary: [String: Any]) {
        guard let widgetID = dictionary["widgetID"] as? String, !widgetID.isEmpty else { return nil }
        self.widgetID = widgetID
        let rawText = dictionary["text"] as? String
        text = (rawText?.isEmpty ?? true) ? nil : rawText
        var files: [File] = []
        if let entries = dictionary["files"] as? [[String: Any]] {
            for entry in entries {
                guard let name = entry["name"] as? String,
                      let base64 = entry["base64"] as? String,
                      let data = Data(base64Encoded: base64, options: [.ignoreUnknownCharacters])
                else { continue }
                files.append(File(name: name, mime: entry["type"] as? String ?? "", data: data))
            }
        }
        self.files = files
    }
}

public enum WidgetDropOutcome: Equatable, Sendable {
    case rejected(String)
    case delivered(paths: [String], text: String?)

    public var wasDelivered: Bool {
        if case .delivered = self { return true }
        return false
    }
}

/// Resolves a drop to the widget that owns it and stages what the widget declared it accepts.
///
/// The contract is the widget's own manifest: `widget.json` with `drop: ["image", "file", "text"]`.
/// A widget that declares nothing is not a drop target, and a drop carrying a kind it did not
/// declare is refused instead of being staged silently.
public final class WidgetDropDelivery {
    public let widgetDirectory: URL
    public let dropsDirectory: URL
    public var maximumBytesPerFile: Int

    public init(widgetDirectory: URL, dropsDirectory: URL, maximumBytesPerFile: Int = 8 * 1024 * 1024) {
        self.widgetDirectory = widgetDirectory
        self.dropsDirectory = dropsDirectory
        self.maximumBytesPerFile = maximumBytesPerFile
    }

    /// The widget folder whose server id matches `widgetID`, and its drop declaration.
    public func resolveTarget(for widgetID: String) -> (folder: URL, target: WidgetDropTarget)? {
        let manager = FileManager.default
        let folders = ((try? manager.contentsOfDirectory(
            at: widgetDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )) ?? []).filter { url in
            var isDirectory: ObjCBool = false
            return manager.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
        }
        let matches = folders.compactMap { folder -> (URL, String)? in
            let base = WidgetImporter.widgetID(for: folder, root: widgetDirectory)
            guard widgetID == base || widgetID.hasPrefix(base + "-") else { return nil }
            return (folder, base)
        }
        // The longest base wins, the same rule the library uses to tie a server id to a folder.
        guard let match = matches.max(by: { $0.1.count < $1.1.count }) else { return nil }
        let manifest = match.0.appendingPathComponent("widget.json")
        guard let data = try? Data(contentsOf: manifest),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        guard let target = WidgetDropTarget.parse(object["drop"]) else { return nil }
        return (match.0, target)
    }

    public func deliver(_ payload: WidgetDropPayload, now: Date = Date()) -> WidgetDropOutcome {
        guard !payload.isEmpty else { return .rejected("the drop carried nothing") }
        guard let (folder, target) = resolveTarget(for: payload.widgetID) else {
            return .rejected("\(payload.widgetID) is not a drop target")
        }

        let incoming = Self.kinds(in: payload)
        if let unsupported = incoming.subtracting(target.kinds).sorted(by: { $0.rawValue < $1.rawValue }).first {
            return .rejected("\(folder.lastPathComponent) does not accept \(unsupported.rawValue)")
        }

        for file in payload.files where file.data.count > maximumBytesPerFile {
            return .rejected("\(file.name) is larger than \(maximumBytesPerFile / 1_000_000) MB")
        }

        var paths: [String] = []
        if !payload.files.isEmpty {
            let stamp = Int(now.timeIntervalSince1970)
            let destination = dropsDirectory
                .appendingPathComponent(Self.safeFolderName(folder.lastPathComponent) ?? "widget", isDirectory: true)
                .appendingPathComponent("\(stamp)-\(UUID().uuidString.prefix(6))", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                var used = Set<String>()
                for file in payload.files {
                    guard let name = Self.safeFileName(file.name) else { continue }
                    var candidate = name
                    var counter = 2
                    while used.contains(candidate) {
                        let ext = (name as NSString).pathExtension
                        let base = (name as NSString).deletingPathExtension
                        candidate = ext.isEmpty ? "\(base)-\(counter)" : "\(base)-\(counter).\(ext)"
                        counter += 1
                    }
                    used.insert(candidate)
                    let url = destination.appendingPathComponent(candidate)
                    try file.data.write(to: url, options: .atomic)
                    paths.append(url.path)
                }
            } catch {
                return .rejected("could not stage the drop: \(error.localizedDescription)")
            }
        }
        return .delivered(paths: paths, text: payload.text)
    }

    /// The kinds a payload carries, judged from the text and every file's type/extension.
    public static func kinds(in payload: WidgetDropPayload) -> Set<WidgetDropTarget.Kind> {
        var kinds: Set<WidgetDropTarget.Kind> = []
        if let text = payload.text, !text.isEmpty { kinds.insert(.text) }
        for file in payload.files {
            kinds.insert(kind(mime: file.mime, name: file.name))
        }
        return kinds
    }

    public static func kind(mime: String, name: String) -> WidgetDropTarget.Kind {
        let type = mime.lowercased()
        if type.hasPrefix("image/") { return .image }
        if type.hasPrefix("text/") { return .text }
        let ext = (name as NSString).pathExtension.lowercased()
        let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tiff", "bmp"]
        return imageExtensions.contains(ext) ? .image : .file
    }

    /// A destination folder name that cannot climb out of the drops directory.
    public static func safeFolderName(_ raw: String) -> String? {
        let name = (raw as NSString).lastPathComponent
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        guard !name.isEmpty, name != ".", name != ".." else { return nil }
        return name
    }

    public static func safeFileName(_ raw: String) -> String? {
        let name = (raw as NSString).lastPathComponent
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        guard !name.isEmpty, name != ".", name != "..", !name.hasPrefix(".") else { return nil }
        return name
    }
}
