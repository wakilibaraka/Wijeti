#if canImport(Darwin)
import Darwin
#endif
import Foundation

public extension URL {
    /// The path with the home folder abbreviated to `~`, for logs that may end up in bug reports.
    var logPath: String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    /// The canonical form of a path: symlinks resolved, `..` collapsed, existing ancestors
    /// resolved even when the tail does not exist yet.
    ///
    /// Widget ids are derived *from the path*, so one folder that can be named two ways yields
    /// two ids for one widget, and a half-matching prefix silently corrupts the id. Pointing
    /// Wijeti at a `/tmp` folder reproduced all three failures at once: the server's first scan
    /// used the path it was handed (`/tmp/…`, ids fine), while the FSEvents watcher reported the
    /// resolved path (`/private/tmp/…`). Adding a widget then produced a second id —
    /// `private-WeatherNow-widget-index-jsx`, because `filePath.replace(rootPath, '')` matched
    /// its `/tmp/…` substring mid-string and left the `/private` stump behind — and deleting one
    /// never unregistered anything, because the watcher's resolved paths no longer matched the
    /// unresolved keys it had recorded.
    ///
    /// `resolvingSymlinksInPath()` cannot fix this: Foundation treats `/tmp` as already
    /// canonical (it normalizes `/private/tmp` *to* `/tmp`), so it returns `/tmp/…` unchanged
    /// while the kernel keeps reporting `/private/tmp/…`. Only `realpath(3)` agrees with the
    /// watcher, which is why this asks it directly.
    var canonicalPathURL: URL {
        var probe = standardizedFileURL
        var tail: [String] = []
        while !probe.path.isEmpty, probe.path != "/" {
            if let resolved = Self.realPath(probe.path) {
                let base = URL(fileURLWithPath: resolved, isDirectory: probe.hasDirectoryPath)
                return tail.reversed().reduce(base) { $0.appendingPathComponent($1) }
            }
            tail.append(probe.lastPathComponent)
            probe = probe.deletingLastPathComponent()
        }
        return standardizedFileURL
    }

    /// `realpath(3)`, or `nil` when the path does not exist (the caller then resolves its
    /// nearest existing ancestor and re-appends the rest).
    private static func realPath(_ path: String) -> String? {
        #if canImport(Darwin)
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard realpath(path, &buffer) != nil else { return nil }
        return String(cString: buffer)
        #else
        return nil
        #endif
    }
}

/// Imports widgets from anywhere on disk — a dropped folder, a picked `.jsx`, a zip's
/// worth of loose files — into the widget directory the server watches.
///
/// The point is that a user never has to know where that directory is: the library UI
/// hands URLs straight to `importWidgets(at:)`.
public struct WidgetImporter: Equatable, Sendable {
    public let widgetDirectory: URL

    /// The shared, documented thread-safe `FileManager`.
    ///
    /// This used to be an injectable stored property, which meant the struct could not honestly
    /// be `Sendable` — `FileManager` is not — and the compiler warned that the mismatch becomes
    /// an error under the Swift 6 language mode. The injection point was never once passed a
    /// non-default value, so it bought nothing and cost the conformance the rest of the core
    /// depends on.
    private var fileManager: FileManager { .default }

    public init(widgetDirectory: URL) {
        self.widgetDirectory = widgetDirectory
    }

    public struct Result: Equatable, Sendable {
        public struct Failure: Equatable, Sendable {
            public let url: URL
            public let reason: String
        }

        public var installed: [String]
        public var skipped: [String]
        public var failures: [Failure]
        /// The top-level folder each installed widget now lives in, parallel to `installed`.
        public var installedFolders: [String] = []
    }

    public enum ImportError: LocalizedError, Equatable {
        case notAWidget(String)
        case destinationExists(String)
        case containsSymlink(String)
        case manifestNeedsFiles(String)
        case archiveFailed(String)

        public var errorDescription: String? {
            switch self {
            case let .notAWidget(name):
                return "\(name) has no index.jsx, index.coffee or index.js (or isn’t a .html page)."
            case let .destinationExists(name):
                return "\(name) is already installed."
            case let .containsSymlink(name):
                return "\(name) contains a symbolic link, which cannot be imported."
            case let .manifestNeedsFiles(name):
                return "\(name) is a widget manifest on its own. Drop the folder or .zip it describes."
            case let .archiveFailed(detail):
                return detail
            }
        }
    }

    static let entryNames = ["index.jsx", "index.coffee", "index.js"]
    static let entryExtensions = ["jsx", "coffee", "js"]
    /// Plain web pages are accepted too: they are wrapped in a tiny widget that shows them in a frame.
    static let htmlExtensions = ["html", "htm"]
    /// Markdown and plain text are shown as a wrapped page, like HTML.
    static let textExtensions = ["md", "markdown", "txt"]
    static let archiveExtensions = ["zip"]
    public static let manifestName = "widget.json"

    /// The server derives widget ids from the path: the widget's location relative to the
    /// root, with `/` and `.` turned into `-` (`server/src/resolveWidget.js`). We must match
    /// it exactly, or the UI would show one name and the settings file would use another.
    public static func widgetID(for filePath: URL, root: URL) -> String {
        let rootPath = root.canonicalPathURL.path
        var path = filePath.canonicalPathURL.path
        if path.hasPrefix(rootPath) {
            path = String(path.dropFirst(rootPath.count))
        }
        // The server splits on runs of separators and drops empty parts, so a leading "/"
        // contributes nothing rather than a leading "-".
        let parts = path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
        return parts
            .joined(separator: "-")
            .replacingOccurrences(of: ".", with: "-")
            .replacingOccurrences(of: " ", with: "_")
    }

    /// True when the URL is something the server can actually load as a widget.
    public func canImport(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return false
        }
        if isDirectory.boolValue {
            return entryFile(in: url) != nil
        }
        let ext = url.pathExtension.lowercased()
        return Self.entryExtensions.contains(ext)
            || Self.htmlExtensions.contains(ext)
            || Self.textExtensions.contains(ext)
            || Self.archiveExtensions.contains(ext)
    }

    /// True when a dropped file is a widget manifest rather than a widget.
    public static func isStandaloneManifest(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "json" && url.lastPathComponent.lowercased().hasSuffix("widget.json")
    }

    /// The widget source that displays `html` in a frame. The page is embedded as a JSON string so
    /// no characters need escaping by hand, and its scripts run because a frame (unlike
    /// `innerHTML`) executes them.
    public static func htmlWrapperSource(html: String, title: String, pageURL: String? = nil) -> String {
        // Slashes are left unescaped: `\/` is legal JSON but reads as line noise in the generated
        // source, and a user editing the wrapper should see the page they dropped.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let encoded = (try? encoder.encode(pageURL ?? html)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        let frameSource = pageURL == nil ? "srcDoc={page}" : "src={page}"
        let safeTitle = title
            .replacingOccurrences(of: "*/", with: "")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\u{2028}", with: " ")
            .replacingOccurrences(of: "\u{2029}", with: " ")
        return """
        // \(safeTitle): web page wrapped as a widget by Wijeti.
        export const refreshFrequency = false;

        export const className = `
          top: 40px;
          left: 40px;
          width: 480px;
          height: 320px;
          border-radius: 12px;
          overflow: hidden;
        `;

        const page = \(encoded);

        export const render = () => (
          <iframe
            \(frameSource)
            sandbox="allow-scripts"
            title="Widget content"
            style={{ width: '100%', height: '100%', border: 0, background: 'transparent' }}
          />
        );
        """
    }

    /// Copies each URL into the widget directory. Existing widgets of the same name are
    /// left alone rather than silently overwritten — a user's edits are theirs to keep.
    ///
    /// This is the one install path for every surface (library drop, open panel, app drop), so it
    /// owns all the shapes a widget arrives in: a folder, a `.zip`, a plain source file, an HTML
    /// page, or markdown/text. Each failure is reported per URL instead of aborting the batch.
    public func importWidgets(at urls: [URL]) throws -> Result {
        var result = Result(installed: [], skipped: [], failures: [])
        try fileManager.createDirectory(at: widgetDirectory, withIntermediateDirectories: true)

        for url in urls {
            let name = url.lastPathComponent
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                result.failures.append(Result.Failure(url: url, reason: "No longer exists."))
                continue
            }
            let ext = url.pathExtension.lowercased()

            if isDirectory.boolValue {
                guard entryFile(in: url) != nil else {
                    result.failures.append(
                        Result.Failure(url: url, reason: ImportError.notAWidget(name).localizedDescription)
                    )
                    continue
                }
                installFolder(url, name: name, into: &result)
                continue
            }

            if Self.archiveExtensions.contains(ext) {
                installArchive(url, into: &result)
                continue
            }

            if Self.htmlExtensions.contains(ext) || Self.textExtensions.contains(ext) {
                do {
                    let contents = try String(contentsOf: url, encoding: .utf8)
                    let page = Self.htmlExtensions.contains(ext)
                        ? contents
                        : Self.textPageSource(text: contents, title: url.deletingPathExtension().lastPathComponent)
                    try installWrappedPage(
                        page: page,
                        original: url,
                        title: url.deletingPathExtension().lastPathComponent,
                        into: &result
                    )
                } catch {
                    result.failures.append(Result.Failure(url: url, reason: error.localizedDescription))
                }
                continue
            }

            if Self.isStandaloneManifest(url) {
                result.failures.append(
                    Result.Failure(url: url, reason: ImportError.manifestNeedsFiles(name).localizedDescription)
                )
                continue
            }

            guard Self.entryExtensions.contains(ext) else {
                result.failures.append(
                    Result.Failure(url: url, reason: ImportError.notAWidget(name).localizedDescription)
                )
                continue
            }
            installBareSource(url, into: &result)
        }
        return result
    }

    // MARK: - Per-shape installers

    private func installFolder(_ url: URL, name: String, into result: inout Result) {
        let destination = widgetDirectory.appendingPathComponent(name)
        guard !fileManager.fileExists(atPath: destination.path) else {
            result.skipped.append(name)
            return
        }
        do {
            try copy(from: url, to: destination, isDirectory: true)
            guard let entry = entryFile(in: destination) else {
                try? fileManager.removeItem(at: destination)
                result.failures.append(
                    Result.Failure(url: url, reason: ImportError.notAWidget(name).localizedDescription)
                )
                return
            }
            result.installed.append(
                Self.widgetID(for: destination.appendingPathComponent(entry), root: widgetDirectory)
            )
            result.installedFolders.append(destination.lastPathComponent)
        } catch {
            try? fileManager.removeItem(at: destination)
            result.failures.append(Result.Failure(url: url, reason: error.localizedDescription))
        }
    }

    /// A bare `.jsx` / `.coffee` / `.js` file becomes its own folder, keeping the file name so the
    /// id the server derives matches. A small manifest records where the source came from.
    private func installBareSource(_ url: URL, into result: inout Result) {
        let destination = widgetDirectory.appendingPathComponent(url.lastPathComponent)
        guard !fileManager.fileExists(atPath: destination.path) else {
            result.skipped.append(destination.lastPathComponent)
            return
        }
        do {
            try copy(from: url, to: destination, isDirectory: false)
            try writeManifest(
                in: destination,
                title: url.deletingPathExtension().lastPathComponent,
                entry: url.lastPathComponent,
                kind: "source"
            )
            result.installed.append(
                Self.widgetID(for: destination.appendingPathComponent(url.lastPathComponent), root: widgetDirectory)
            )
            result.installedFolders.append(destination.lastPathComponent)
        } catch {
            try? fileManager.removeItem(at: destination)
            result.failures.append(Result.Failure(url: url, reason: error.localizedDescription))
        }
    }

    /// HTML, markdown and text are installed as `<name>.widget` holding the generated wrapper
    /// (the loader has no HTML renderer), the original page next to it, and a manifest.
    private func installWrappedPage(page: String, original: URL, title: String, into result: inout Result) throws {
        let folder = widgetDirectory.appendingPathComponent("\(Self.safeStem(title)).widget")
        guard !fileManager.fileExists(atPath: folder.path) else {
            result.skipped.append(folder.lastPathComponent)
            return
        }
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try rejectSymlinks(at: original, isDirectory: false)
            let suffix = original.pathExtension.lowercased()
            let isHTML = Self.htmlExtensions.contains(suffix)
            let keptName = isHTML ? "page.html" : "page.\(suffix)"
            try fileManager.copyItem(at: original, to: folder.appendingPathComponent(keptName))
            var components = URLComponents()
            components.path = "/\(folder.lastPathComponent)/page.html"
            let pageURL = isHTML ? components.percentEncodedPath : nil
            try Self.htmlWrapperSource(html: page, title: title, pageURL: pageURL)
                .write(to: folder.appendingPathComponent("index.jsx"), atomically: true, encoding: .utf8)
            try writeManifest(in: folder, title: title, entry: "index.jsx", kind: isHTML ? "html" : "page")
            result.installed.append(
                Self.widgetID(for: folder.appendingPathComponent("index.jsx"), root: widgetDirectory)
            )
            result.installedFolders.append(folder.lastPathComponent)
        } catch {
            try? fileManager.removeItem(at: folder)
            throw error
        }
    }

    /// A `.zip` is unpacked into a scratch directory (validated by `WidgetArchive`) and each
    /// widget-shaped thing inside is installed through the same folder path as a drop.
    private func installArchive(_ zip: URL, into result: inout Result) {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("Wijeti-Import-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: scratch) }
        do {
            let extracted = try WidgetArchive().extract(zip, into: scratch)
            guard !extracted.isEmpty else {
                result.failures.append(Result.Failure(url: zip, reason: WidgetArchive.ArchiveError.empty.localizedDescription))
                return
            }
            var installedAny = false
            for item in extracted {
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: item.path, isDirectory: &isDirectory) else { continue }
                let itemName = item.lastPathComponent
                if isDirectory.boolValue {
                    guard entryFile(in: item) != nil else { continue }
                    installFolder(item, name: itemName, into: &result)
                    installedAny = true
                } else {
                    let ext = item.pathExtension.lowercased()
                    if Self.entryExtensions.contains(ext) {
                        installBareSource(item, into: &result)
                        installedAny = true
                    } else if Self.htmlExtensions.contains(ext) || Self.textExtensions.contains(ext) {
                        do {
                            let contents = try String(contentsOf: item, encoding: .utf8)
                            let page = Self.htmlExtensions.contains(ext)
                                ? contents
                                : Self.textPageSource(text: contents,
                                                      title: item.deletingPathExtension().lastPathComponent)
                            try installWrappedPage(
                                page: page, original: item,
                                title: item.deletingPathExtension().lastPathComponent,
                                into: &result
                            )
                            installedAny = true
                        } catch {
                            result.failures.append(Result.Failure(url: item, reason: error.localizedDescription))
                        }
                    }
                }
            }
            if !installedAny, result.failures.isEmpty {
                result.failures.append(
                    Result.Failure(url: zip, reason: ImportError.notAWidget(zip.lastPathComponent).localizedDescription)
                )
            }
        } catch {
            result.failures.append(Result.Failure(url: zip, reason: error.localizedDescription))
        }
    }

    /// A single hidden-ish file next to the entry: title, entry and origin, for the UI's
    /// "Edit Code" action and for a user who opens the folder later.
    private func writeManifest(in folder: URL, title: String, entry: String, kind: String) throws {
        let manifest: [String: String] = ["title": title, "entry": entry, "kind": kind]
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: folder.appendingPathComponent(Self.manifestName), options: .atomic)
    }

    /// Folder names are one path component; keep letters, digits, `-`, `_` and spaces.
    static func safeStem(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "- _"))
        let cleaned = String(raw.unicodeScalars.filter { allowed.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Widget" : String(cleaned.prefix(80))
    }

    /// Text and markdown have no renderer either: show them as preformatted text in the wrapper.
    static func textPageSource(text: String, title: String) -> String {
        let escaped = text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        let safeTitle = title
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        return """
        <!doctype html><html><head><meta charset="utf-8"><title>\(safeTitle)</title></head>
        <body style="margin:0;font:13px/1.5 -apple-system,sans-serif;color:#eee;background:transparent">
        <pre style="white-space:pre-wrap;margin:0">\(escaped)</pre></body></html>
        """
    }

    /// Removes an installed widget and reports the id the server will drop.
    @discardableResult
    public func removeWidget(named name: String) -> String? {
        // A name is one path component: anything else could escape the widget directory.
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\\"), !name.contains("\0") else {
            return nil
        }
        let destination = widgetDirectory.appendingPathComponent(name)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: destination.path, isDirectory: &isDirectory) else {
            return nil
        }
        let entryTarget: URL
        if isDirectory.boolValue {
            guard let entry = entryFile(in: destination) else { return nil }
            entryTarget = destination.appendingPathComponent(entry)
        } else {
            guard Self.entryExtensions.contains(destination.pathExtension.lowercased()) else { return nil }
            entryTarget = destination
        }
        let widgetID = Self.widgetID(for: entryTarget, root: widgetDirectory)
        try? fileManager.removeItem(at: destination)
        return widgetID
    }

    /// The file the server treats as the widget's entry point, if there is one.
    public func entryFile(in directory: URL) -> String? {
        Self.entryFile(in: directory)
    }

    /// Static so callers that only have a directory — the catalog's on-disk fallback, for
    /// one — can ask the same question without constructing an importer.
    public static func entryFile(in directory: URL) -> String? {
        let fileManager = FileManager.default
        // A manifest may name an entry that is not `index.*` (a community widget's own file name).
        if let manifestEntry = manifestEntry(in: directory),
           entryExtensions.contains((manifestEntry as NSString).pathExtension.lowercased()),
           fileManager.fileExists(atPath: directory.appendingPathComponent(manifestEntry).path) {
            return manifestEntry
        }
        for name in entryNames where fileManager.fileExists(
            atPath: directory.appendingPathComponent(name).path
        ) {
            return name
        }
        let contents = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
        return contents.sorted().first { entryExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
    }

    static func manifest(in directory: URL) -> [String: Any]? {
        let url = directory.appendingPathComponent(manifestName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// The `entry` a widget's own `widget.json` names, if it has one.
    public static func manifestEntry(in directory: URL) -> String? {
        guard let entry = manifest(in: directory)?["entry"] as? String,
              !entry.isEmpty, !entry.contains("/"), !entry.contains("\\"), !entry.contains("..")
        else { return nil }
        return entry
    }

    private func copy(from source: URL, to destination: URL, isDirectory: Bool) throws {
        try rejectSymlinks(at: source, isDirectory: isDirectory)
        if isDirectory {
            try fileManager.copyItem(at: source, to: destination)
            return
        }
        // A bare widget file becomes a folder of its own: the server derives widget ids from
        // paths under the widget root, so `clock.jsx` is installed as `clock.jsx/clock.jsx`.
        // The folder keeps the file's full name so the id we report matches the server's.
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        try fileManager.copyItem(at: source, to: destination.appendingPathComponent(source.lastPathComponent))
    }

    private func rejectSymlinks(at source: URL, isDirectory: Bool) throws {
        if (try? source.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
            throw ImportError.containsSymlink(source.lastPathComponent)
        }
        guard isDirectory,
              let enumerator = fileManager.enumerator(
                  at: source,
                  includingPropertiesForKeys: [.isSymbolicLinkKey],
                  options: []
              ) else { return }
        let basePath = source.canonicalPathURL.path
        let prefix = basePath.hasSuffix("/") ? basePath : basePath + "/"
        for case let entry as URL in enumerator {
            if (try? entry.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                let candidatePath = entry.deletingLastPathComponent().canonicalPathURL
                    .appendingPathComponent(entry.lastPathComponent).path
                let relative = candidatePath.hasPrefix(prefix)
                    ? String(candidatePath.dropFirst(prefix.count))
                    : entry.lastPathComponent
                throw ImportError.containsSymlink(relative)
            }
        }
    }
}
