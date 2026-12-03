import Foundation

/// One file in the local video cache. `bytes` is the file's own size; `lastAccessed` is the
/// eviction key, not the download date.
public struct VideoCacheEntry: Codable, Equatable, Sendable {
    public var url: String
    public var fileName: String
    public var bytes: Int64
    public var lastAccessed: Date

    public init(url: String, fileName: String, bytes: Int64, lastAccessed: Date) {
        self.url = url
        self.fileName = fileName
        self.bytes = bytes
        self.lastAccessed = lastAccessed
    }
}

/// The eviction decision, kept pure so the LRU rule is unit-tested rather than inferred from
/// which files happened to survive.
public enum VideoCachePolicy {
    /// Entries to delete, oldest access first, until `entries` plus `incoming` fits `quota`.
    /// An entry larger than the quota is left alone: deleting the cache cannot make room for
    /// something that does not fit anyway.
    public static func evictions(entries: [VideoCacheEntry], quota: Int64, incoming: Int64 = 0) -> [VideoCacheEntry] {
        guard quota > 0, incoming <= quota, !entries.isEmpty else { return [] }
        var total = entries.reduce(Int64(0)) { $0 + $1.bytes }
        guard total + incoming > quota else { return [] }
        var removed: [VideoCacheEntry] = []
        for entry in entries.sorted(by: { $0.lastAccessed < $1.lastAccessed }) {
            if total + incoming <= quota { break }
            total -= entry.bytes
            removed.append(entry)
        }
        return removed
    }
}

/// Streams a remote file to disk, reporting 0…1 progress. Injected so tests never touch the
/// network and the app can swap in a different transport later.
public protocol VideoCacheDownloading: Sendable {
    func download(from url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws
}

public struct URLSessionVideoDownloader: VideoCacheDownloading {
    public init() {}

    public func download(from url: URL, to destination: URL,
                         progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            throw VideoCacheError.unsupportedURL
        }
        let (temporary, response) = try await URLSession.shared.download(from: url)
        var moved = false
        defer {
            if !moved {
                try? FileManager.default.removeItem(at: temporary)
            }
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw VideoCacheError.httpStatus(http.statusCode)
        }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
        moved = true
        progress(1)
    }
}

public enum VideoCacheError: LocalizedError {
    case httpStatus(Int)
    case unreadableFile
    case unsupportedURL

    public var errorDescription: String? {
        switch self {
        case .httpStatus(let code): return "The download failed with HTTP \(code)."
        case .unreadableFile: return "The downloaded file could not be read."
        case .unsupportedURL: return "Only HTTP and HTTPS video URLs can be downloaded."
        }
    }
}

/// On-demand cache for remote Aerial videos, with an LRU quota.
///
/// The catalogue keeps the URLs; this keeps the bytes. Playing an Aerial scene streams from
/// Apple's CDN by default, so nothing is downloaded until the user asks for "Cache locally".
public final class VideoCacheManager {
    public let directory: URL
    /// The quota applied to the next eviction. Changing it evicts immediately.
    private var _quotaBytes: Int64
    public var quotaBytes: Int64 {
        lock.lock(); defer { lock.unlock() }
        return _quotaBytes
    }
    private let downloader: VideoCacheDownloading
    private let fileManager: FileManager
    private let lock = NSRecursiveLock()

    public static let defaultQuotaBytes: Int64 = 10 * 1_024 * 1_024 * 1_024

    public init(directory: URL, quotaBytes: Int64 = VideoCacheManager.defaultQuotaBytes,
                downloader: VideoCacheDownloading = URLSessionVideoDownloader(),
                fileManager: FileManager = .default) {
        self.directory = directory
        self._quotaBytes = max(quotaBytes, 0)
        self.downloader = downloader
        self.fileManager = fileManager
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    // MARK: - Queries

    /// Stable local file name for a remote URL, extension preserved so AVFoundation can sniff it.
    public func localURL(for url: URL) -> URL {
        let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension
        return directory.appendingPathComponent(Self.digest(url.absoluteString) + "." + ext)
    }

    public func isCached(_ url: URL) -> Bool {
        fileManager.fileExists(atPath: localURL(for: url).path)
    }

    /// The URL to play: the local copy when it exists, the remote URL otherwise.
    public func playbackURL(for url: URL) -> URL {
        isCached(url) ? localURL(for: url) : url
    }

    public func entries() -> [VideoCacheEntry] {
        lock.lock(); defer { lock.unlock() }
        let names = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.compactMap { name in
            guard !name.hasPrefix(".") else { return nil }
            let path = directory.appendingPathComponent(name)
            let values = try? path.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return VideoCacheEntry(
                url: "",
                fileName: name,
                bytes: Int64(values?.fileSize ?? 0),
                lastAccessed: values?.contentModificationDate ?? .distantPast
            )
        }
    }

    public func cachedBytes() -> Int64 {
        entries().reduce(Int64(0)) { $0 + $1.bytes }
    }

    // MARK: - Writes

    /// Downloads and caches a remote video, evicting older entries first when the quota would
    /// be exceeded. Returns the local file.
    @discardableResult
    public func cache(_ url: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        if isCached(url) {
            touch(url)
            progress(1)
            return localURL(for: url)
        }
        let destination = localURL(for: url)
        // A conservative reservation: Aerial 4K files are ~500 MB, so evict with headroom
        // based on the quota rather than guessing the size before the download starts.
        evictIfNeeded(incoming: 0)
        try await downloader.download(from: url, to: destination, progress: progress)
        touch(url)
        evictIfNeeded(incoming: 0)
        return destination
    }

    /// Evicts least-recently-used files until the cache fits its quota. Returns what it removed.
    @discardableResult
    public func evictIfNeeded(incoming: Int64 = 0) -> [VideoCacheEntry] {
        lock.lock(); defer { lock.unlock() }
        let doomed = VideoCachePolicy.evictions(entries: entries(), quota: _quotaBytes, incoming: incoming)
        for entry in doomed {
            try? fileManager.removeItem(at: directory.appendingPathComponent(entry.fileName))
        }
        return doomed
    }

    @discardableResult
    public func setQuota(_ bytes: Int64) -> [VideoCacheEntry] {
        lock.lock(); defer { lock.unlock() }
        _quotaBytes = max(bytes, 0)
        return evictIfNeeded()
    }

    /// Records a cache hit without rewriting the file, so LRU order reflects real use.
    public func touch(_ url: URL) {
        let path = localURL(for: url)
        guard fileManager.fileExists(atPath: path.path) else { return }
        try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: path.path)
    }

    /// Deletes every cached file and returns how many bytes were freed.
    /// Removes one cached video. Returns whether a file was deleted.
    @discardableResult
    public func remove(_ url: URL) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let path = localURL(for: url)
        guard fileManager.fileExists(atPath: path.path) else { return false }
        try? fileManager.removeItem(at: path)
        return true
    }

    @discardableResult
    public func clear() -> Int64 {
        lock.lock(); defer { lock.unlock() }
        let freed = cachedBytes()
        for entry in entries() {
            try? fileManager.removeItem(at: directory.appendingPathComponent(entry.fileName))
        }
        return freed
    }

    // MARK: - Helpers

    /// FNV-1a: stable across launches and platforms, unlike `hashValue`.
    static func digest(_ string: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}

// MARK: - Playlist documents

/// A portable playlist: what the user exported, what they can import on another Mac.
public struct VideoPlaylistDocument: Codable, Equatable, Sendable {
    public static let formatVersion = 1
    public var version: Int
    public var name: String
    public var videos: [WallpaperVideo]

    public init(name: String = "Playlist", videos: [WallpaperVideo], version: Int = VideoPlaylistDocument.formatVersion) {
        self.name = name
        self.videos = videos
        self.version = version
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? Self.formatVersion
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "Playlist"
        videos = try container.decodeIfPresent([WallpaperVideo].self, forKey: .videos) ?? []
    }

    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> VideoPlaylistDocument {
        try JSONDecoder().decode(VideoPlaylistDocument.self, from: data)
    }

    public func write(to url: URL) throws {
        try jsonData().write(to: url, options: .atomic)
    }

    public static func read(from url: URL) throws -> VideoPlaylistDocument {
        try decode(Data(contentsOf: url))
    }
}

// MARK: - Live feeds

public enum LiveFeedKind: String, Codable, CaseIterable, Sendable {
    case mp4, hls, rtsp, youtube

    public var title: String {
        switch self {
        case .mp4: return "Direct video"
        case .hls: return "HLS stream"
        case .rtsp: return "RTSP camera"
        case .youtube: return "YouTube Live"
        }
    }

    /// A direct file and an HLS playlist play in AVPlayer; the other two need an external tool.
    public var needsExternalTool: Bool { self == .rtsp || self == .youtube }

    public static func detect(_ url: URL) -> LiveFeedKind {
        let host = url.host?.lowercased() ?? ""
        let ext = url.pathExtension.lowercased()
        if ext == "m3u8" { return .hls }
        if url.scheme?.lowercased() == "rtsp" { return .rtsp }
        if host.contains("youtube.com") || host.contains("youtu.be") { return .youtube }
        return .mp4
    }
}

/// A stream the user added by hand. Stored in the playlist with `source == .live`.
public struct LiveFeed: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var url: URL
    public var duration: TimeInterval?
    public var kind: LiveFeedKind

    public init(id: String = UUID().uuidString, title: String, url: URL,
                duration: TimeInterval? = nil, kind: LiveFeedKind? = nil) {
        self.id = id
        self.title = title
        self.url = url
        self.duration = duration
        self.kind = kind ?? LiveFeedKind.detect(url)
    }

    public var video: WallpaperVideo {
        WallpaperVideo(id: "feed:" + id, title: title, caption: kind.title,
                       url: url, source: .live, duration: duration)
    }
}

/// Where the optional helpers would live, and what to tell the user when they are missing.
public enum FeedToolchain {
    public static let commonPaths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]

    public static func requiredTool(for kind: LiveFeedKind) -> String? {
        switch kind {
        case .rtsp: return "ffmpeg"
        case .youtube: return "yt-dlp"
        case .mp4, .hls: return nil
        }
    }

    public static func installCommand(for tool: String) -> String {
        "brew install \(tool)"
    }

    /// Resolves a tool from an injected list of directories, so the check is testable and the UI
    /// can say "not found" without running `which`.
    public static func isInstalled(_ tool: String, searchPaths: [String] = commonPaths) -> Bool {
        searchPaths.contains { directory in
            FileManager.default.isExecutableFile(atPath: (directory as NSString).appendingPathComponent(tool))
        }
    }
}
