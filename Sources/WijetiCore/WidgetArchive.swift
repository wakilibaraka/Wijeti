import Foundation

/// Safely unpacks a user-supplied `.zip` into a scratch directory.
///
/// Archives come from the internet, so nothing is trusted: entry names are checked before
/// extraction, the archive is size- and count-limited, and anything that turns out to be a
/// symlink is refused afterwards (a link inside a watched widget folder could point at any
/// file the user can read).
public struct WidgetArchive: Sendable {
    public enum ArchiveError: LocalizedError, Equatable {
        case unreadable(String)
        case unsafeEntry(String)
        case tooManyEntries(Int)
        case tooLarge(Int64)
        case containsSymlink(String)
        case extractionFailed(String)
        case timedOut
        case empty

        public var errorDescription: String? {
            switch self {
            case .unreadable(let detail): return "The archive couldn’t be read (\(detail))."
            case .unsafeEntry(let name): return "The archive contains an unsafe path: \(name)."
            case .tooManyEntries(let count): return "The archive has too many files (\(count))."
            case .tooLarge(let bytes): return "The archive is too large when unpacked (\(bytes / 1_000_000) MB)."
            case .containsSymlink(let name): return "The archive contains a symbolic link: \(name)."
            case .extractionFailed(let detail): return "Unzipping failed (\(detail))."
            case .timedOut: return "Unzipping took too long and was cancelled."
            case .empty: return "The archive is empty."
            }
        }
    }

    public var unzipExecutable: URL
    public var maxEntries: Int
    public var maxUncompressedBytes: Int64
    public var timeout: TimeInterval

    public init(
        unzipExecutable: URL = URL(fileURLWithPath: "/usr/bin/unzip"),
        maxEntries: Int = 5_000,
        maxUncompressedBytes: Int64 = 200_000_000,
        timeout: TimeInterval = 60
    ) {
        self.unzipExecutable = unzipExecutable
        self.maxEntries = maxEntries
        self.maxUncompressedBytes = maxUncompressedBytes
        self.timeout = timeout
    }

    /// Names that must never be extracted: absolute, drive-like, or climbing out with `..`.
    public static func isSafeEntryName(_ name: String) -> Bool {
        if name.isEmpty || name.hasPrefix("/") || name.hasPrefix("~") || name.contains("\\")
            || name.contains(":") || name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) {
            return false
        }
        return !name.split(separator: "/", omittingEmptySubsequences: true).contains("..")
    }

    /// Entries macOS adds when zipping from Finder; they are never part of a widget.
    static func isMetadata(_ name: String) -> Bool {
        name.hasPrefix("__MACOSX/") || name == "__MACOSX" || name.hasSuffix(".DS_Store")
    }

    /// Unpacks `zipURL` into a fresh directory under `scratch` and returns the URLs the
    /// importer should install. The caller owns (and should delete) the directory returned
    /// by `scratchDirectory`.
    public func extract(_ zipURL: URL, into scratchDirectory: URL) throws -> [URL] {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: scratchDirectory, withIntermediateDirectories: true)

        do {
            try validateListing(of: zipURL)

            let extraction = try run(["-q", "-o", zipURL.path, "-x", "__MACOSX/*", "*.DS_Store", "-d", scratchDirectory.path])
            guard extraction.status == 0 else {
                let detail = extraction.stderr.isEmpty ? extraction.stdout : extraction.stderr
                throw ArchiveError.extractionFailed(Self.firstLine(detail))
            }

            try rejectSymlinks(in: scratchDirectory)

            let contents = ((try? fileManager.contentsOfDirectory(atPath: scratchDirectory.path)) ?? [])
                .filter { !Self.isMetadata($0) }
                .sorted()
            guard !contents.isEmpty else { throw ArchiveError.empty }

            // One top-level folder means the zip wrapped the widget; install the folder itself.
            if contents.count == 1 {
                let only = scratchDirectory.appendingPathComponent(contents[0])
                var isDirectory: ObjCBool = false
                if fileManager.fileExists(atPath: only.path, isDirectory: &isDirectory), isDirectory.boolValue {
                    return [only]
                }
            }
            return contents.map { scratchDirectory.appendingPathComponent($0) }
        } catch {
            try? fileManager.removeItem(at: scratchDirectory)
            throw error
        }
    }

    // MARK: - Validation

    private func validateListing(of zipURL: URL) throws {
        let listing = try run(["-Z1", zipURL.path])
        guard listing.status == 0 else {
            let detail = listing.stderr.isEmpty ? listing.stdout : listing.stderr
            throw ArchiveError.unreadable(Self.firstLine(detail))
        }
        let names = listing.stdout.split(whereSeparator: \.isNewline).map(String.init)
        guard names.count <= maxEntries else { throw ArchiveError.tooManyEntries(names.count) }
        for name in names where !Self.isSafeEntryName(name) {
            throw ArchiveError.unsafeEntry(name)
        }

        // Newer `unzip` builds refuse to create a symlink themselves and exit with a permission
        // error, so the symlink check after extraction never ran and the user saw a generic
        // unzip failure instead of "this archive contains a symbolic link". The detailed
        // listing marks a link with a leading `l` in its permission string, so refuse it here.
        let details = try run(["-Z", "-l", zipURL.path])
        guard details.status == 0 else {
            let detail = details.stderr.isEmpty ? details.stdout : details.stderr
            throw ArchiveError.unreadable(Self.firstLine(detail))
        }
        if let link = Self.symlinkEntry(fromDetailedListing: details.stdout) {
            throw ArchiveError.containsSymlink(link)
        }

        // `-l` reports the uncompressed total in the last line of `unzip -l`.
        let sizes = try run(["-l", zipURL.path])
        guard sizes.status == 0 else {
            let detail = sizes.stderr.isEmpty ? sizes.stdout : sizes.stderr
            throw ArchiveError.unreadable(Self.firstLine(detail))
        }
        if !names.isEmpty {
            guard let total = Self.totalBytes(fromListing: sizes.stdout) else {
                throw ArchiveError.unreadable("could not determine uncompressed size")
            }
            if total > maxUncompressedBytes {
                throw ArchiveError.tooLarge(total)
            }
        }
    }

    /// First symlink named in Info-ZIP's detailed listing, if any.
    ///
    /// Each entry line starts with a ten-character permission string (`-rw-r--r--`), and a
    /// leading `l` is a symbolic link; the entry name is the last field on the line.
    static func symlinkEntry(fromDetailedListing output: String) -> String? {
        for line in output.split(whereSeparator: \.isNewline) where line.first == "l" && line.count > 10 {
            if let name = line.split(separator: " ", omittingEmptySubsequences: true).last {
                return String(name)
            }
        }
        return nil
    }

    static func totalBytes(fromListing output: String) -> Int64? {
        guard let last = output.split(whereSeparator: \.isNewline).last else { return nil }
        let first = last.split(separator: " ", omittingEmptySubsequences: true).first
        return first.flatMap { Int64($0) }
    }

    private func rejectSymlinks(in directory: URL) throws {
        let fileManager = FileManager.default
        let basePath = directory.canonicalPathURL.path
        let prefix = basePath.hasSuffix("/") ? basePath : basePath + "/"
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: []
        ) else { return }
        for case let url as URL in enumerator {
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                let candidatePath = url.deletingLastPathComponent().canonicalPathURL
                    .appendingPathComponent(url.lastPathComponent).path
                let relative = candidatePath.hasPrefix(prefix)
                    ? String(candidatePath.dropFirst(prefix.count))
                    : url.lastPathComponent
                try? fileManager.removeItem(at: directory)
                throw ArchiveError.containsSymlink(relative)
            }
        }
    }

    // MARK: - Process

    private struct Output {
        var status: Int32
        var stdout: String
        var stderr: String
    }

    private static let maxOutputBytes = 4 * 1024 * 1024

    /// Runs `unzip`, draining stdout and stderr concurrently (an unread pipe deadlocks after
    /// 64 KB) and killing it if it outlives `timeout`.
    private func run(_ arguments: [String]) throws -> Output {
        let process = Process()
        process.executableURL = unzipExecutable
        process.arguments = arguments
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            throw ArchiveError.extractionFailed(error.localizedDescription)
        }

        let drainGroup = DispatchGroup()
        var stdoutData = Data()
        var stderrData = Data()

        func drain(_ handle: FileHandle, into store: @escaping (Data) -> Void) {
            drainGroup.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                var buffer = Data()
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    if buffer.count < Self.maxOutputBytes {
                        let remaining = Self.maxOutputBytes - buffer.count
                        buffer.append(chunk.prefix(remaining))
                    }
                }
                store(buffer)
                drainGroup.leave()
            }
        }

        drain(stdoutPipe.fileHandleForReading) { stdoutData = $0 }
        drain(stderrPipe.fileHandleForReading) { stderrData = $0 }

        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            if finished.wait(timeout: .now() + 0.5) == .timedOut, process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
            }
            _ = drainGroup.wait(timeout: .now() + 1.0)
            throw ArchiveError.timedOut
        }

        drainGroup.wait()
        return Output(
            status: process.terminationStatus,
            stdout: String(decoding: stdoutData, as: UTF8.self),
            stderr: String(decoding: stderrData, as: UTF8.self)
        )
    }

    private static func firstLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "no details"
    }
}
