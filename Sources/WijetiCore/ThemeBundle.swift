import Foundation

/// The manifest inside a `.wijeti` theme bundle.
///
/// A bundle is a ZIP whose root carries `wijeti-theme.json` plus the widget folders it names, so
/// importing one is two existing operations: unpack with `WidgetArchive`, install folders with
/// `WidgetImporter`. Scenes travel in the manifest itself, which is the same shape
/// `ScenePresets.json` stores, so the two never drift.
public struct ThemeBundleManifest: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let fileName = "wijeti-theme.json"
    public static let fileExtension = "wijeti"

    public var version: Int
    public var name: String
    public var author: String?
    /// Widget folder names shipped alongside the manifest.
    public var widgets: [String]
    public var scenes: [WholeMacScenePreset]

    public init(
        version: Int = ThemeBundleManifest.currentVersion,
        name: String,
        author: String? = nil,
        widgets: [String] = [],
        scenes: [WholeMacScenePreset] = []
    ) {
        self.version = version
        self.name = name
        self.author = author
        self.widgets = widgets
        self.scenes = scenes
    }
}

public enum ThemeBundleError: LocalizedError, Equatable {
    case missingManifest
    case unreadable(String)
    case unsupportedVersion(Int)
    case emptyName
    case noScenes
    case unsafeWidgetFolder(String)

    public var errorDescription: String? {
        switch self {
        case .missingManifest:
            return "This theme is missing \(ThemeBundleManifest.fileName)."
        case .unreadable(let detail):
            return "The theme manifest couldn’t be read (\(detail))."
        case .unsupportedVersion(let version):
            return "This theme was made for a newer Wijeti (format \(version))."
        case .emptyName:
            return "The theme has no name."
        case .noScenes:
            return "The theme contains no scenes."
        case .unsafeWidgetFolder(let name):
            return "The theme names an unsafe widget folder: \(name)."
        }
    }
}

public enum ThemeBundle {
    /// Finds the unpacked bundle root after `WidgetArchive.extract`.
    ///
    /// `ThemeBundleArchiver` puts `wijeti-theme.json` at the archive root, so the scratch
    /// directory itself is the root even though the extractor returns its contents. A hand-made
    /// archive may wrap the bundle in one folder instead; that folder is returned.
    public static func bundleRoot(scratch: URL, extracted: [URL]) -> URL? {
        let manager = FileManager.default
        func hasManifest(_ directory: URL) -> Bool {
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: directory.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { return false }
            return manager.fileExists(
                atPath: directory.appendingPathComponent(ThemeBundleManifest.fileName).path
            )
        }
        if hasManifest(scratch) { return scratch }
        return extracted.first(where: hasManifest)
    }

    /// Reads and validates the manifest from an unpacked bundle directory.
    public static func readManifest(from directory: URL) throws -> ThemeBundleManifest {
        let url = directory.appendingPathComponent(ThemeBundleManifest.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ThemeBundleError.missingManifest
        }
        let data = try Data(contentsOf: url)
        let manifest: ThemeBundleManifest
        do {
            manifest = try JSONDecoder().decode(ThemeBundleManifest.self, from: data)
        } catch {
            throw ThemeBundleError.unreadable(error.localizedDescription)
        }
        try validate(manifest)
        return manifest
    }

    public static func validate(_ manifest: ThemeBundleManifest) throws {
        guard manifest.version <= ThemeBundleManifest.currentVersion else {
            throw ThemeBundleError.unsupportedVersion(manifest.version)
        }
        guard !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ThemeBundleError.emptyName
        }
        guard !manifest.scenes.isEmpty else { throw ThemeBundleError.noScenes }
        for folder in manifest.widgets {
            // Folder names only: a bundle may not reach outside its own directory or point at a
            // path separator, and the archive listing already refuses `..` and absolute names.
            if folder.isEmpty || folder.contains("/") || !WidgetArchive.isSafeEntryName(folder) {
                throw ThemeBundleError.unsafeWidgetFolder(folder)
            }
        }
    }

    /// Writes a bundle directory: the manifest plus a copy of every named widget folder.
    @discardableResult
    public static func write(
        _ manifest: ThemeBundleManifest,
        widgetsFrom widgetDirectory: URL?,
        to directory: URL
    ) throws -> URL {
        try validate(manifest)
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        for folder in manifest.widgets {
            guard let widgetDirectory else { break }
            let source = widgetDirectory.appendingPathComponent(folder)
            let destination = directory.appendingPathComponent(folder)
            if manager.fileExists(atPath: destination.path) {
                try manager.removeItem(at: destination)
            }
            if manager.fileExists(atPath: source.path) {
                try manager.copyItem(at: source, to: destination)
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(manifest)
        try data.write(to: directory.appendingPathComponent(ThemeBundleManifest.fileName), options: .atomic)
        return directory
    }
}

/// Creates the single `.wijeti` file. `WidgetArchive` already extracts and validates ZIPs; this is
/// the matching write side, kept separate so the extractor is not forced to trust its own output.
public struct ThemeBundleArchiver {
    public var zipExecutable: URL
    public var timeout: TimeInterval

    public init(zipExecutable: URL = URL(fileURLWithPath: "/usr/bin/zip"),
                timeout: TimeInterval = 60) {
        self.zipExecutable = zipExecutable
        self.timeout = timeout
    }

    /// Zips the *contents* of `directory` into `zipURL` (no wrapper folder), so the manifest sits
    /// at the archive root.
    public func archive(directory: URL, to zipURL: URL) throws {
        try FileManager.default.createDirectory(
            at: zipURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let process = Process()
        process.executableURL = zipExecutable
        process.arguments = ["-q", "-r", zipURL.path, "."]
        process.currentDirectoryURL = directory
        let pipe = Pipe()
        process.standardError = pipe
        try process.run()
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            throw WidgetArchive.ArchiveError.timedOut
        }
        guard process.terminationStatus == 0 else {
            let detail = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw WidgetArchive.ArchiveError.extractionFailed(detail.isEmpty ? "zip failed" : detail)
        }
    }
}
