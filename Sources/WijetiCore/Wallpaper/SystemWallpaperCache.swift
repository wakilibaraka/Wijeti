import Foundation

/// A cached uncompressed bitmap (`*.bmp`) stored by macOS `WallpaperImageExtension`.
public struct SystemWallpaperCacheEntry: Equatable, Sendable {
    public let url: URL
    public let sizeBytes: Int64
    public let modificationDate: Date
    public let resolutionKey: String

    public init(url: URL, sizeBytes: Int64, modificationDate: Date, resolutionKey: String) {
        self.url = url
        self.sizeBytes = sizeBytes
        self.modificationDate = modificationDate
        self.resolutionKey = resolutionKey
    }
}

/// Summary of the macOS `extension-com.apple.wallpaper.extension.image` cache directory.
public struct SystemWallpaperCacheStats: Equatable, Sendable {
    public let fileCount: Int
    public let totalBytes: Int64
    public let reclaimableBytes: Int64

    public init(fileCount: Int, totalBytes: Int64, reclaimableBytes: Int64) {
        self.fileCount = fileCount
        self.totalBytes = totalBytes
        self.reclaimableBytes = reclaimableBytes
    }
}

/// Outcome of a prune or manual clear pass on `SystemWallpaperCache`.
public struct SystemWallpaperCachePruneResult: Equatable, Sendable {
    public let removedCount: Int
    public let freedBytes: Int64
    public let remainingBytes: Int64

    public init(removedCount: Int, freedBytes: Int64, remainingBytes: Int64) {
        self.removedCount = removedCount
        self.freedBytes = freedBytes
        self.remainingBytes = remainingBytes
    }
}

/// Pure eviction rules for macOS `WallpaperImageExtension`'s `.bmp` cache.
///
/// macOS keys cached files as `<sha256>-<width>-<height>-<displayIndex>-<mtimeHex>.bmp` and
/// never evicts stale entries. Keeping the newest entries per resolution bucket and honoring a
/// minimum age ensures active desktop bitmaps across single- or multi-display setups stay intact.
public enum SystemWallpaperCachePolicy {
    public static let defaultMaxBytes: Int64 = 250 * 1024 * 1024
    public static let defaultKeepPerResolution = 2
    public static let manualKeepPerResolution = 1
    public static let defaultMinimumAge: TimeInterval = 600

    /// Parses `<hash>-<W>-<H>-<idx>-<mtimeHex>.bmp` into `"<W>x<H>"`, falling back to `"unknown"`
    /// for other `.bmp` files and returning `nil` for non-`.bmp` entries (e.g. `cacheVersion.db`).
    public static func resolutionKey(forFileName name: String) -> String? {
        guard name.lowercased().hasSuffix(".bmp") else { return nil }
        let stem = String(name.dropLast(4))
        let parts = stem.split(separator: "-", omittingEmptySubsequences: false)
        if parts.count >= 5,
           isPositiveDigits(parts[1]),
           isPositiveDigits(parts[2]) {
            return "\(parts[1])x\(parts[2])"
        }
        return "unknown"
    }

    /// Selects stale `.bmp` entries to delete while protecting the newest `keepPerResolution`
    /// files in each resolution bucket and any file newer than `minimumAge`.
    public static func evictions(
        entries: [SystemWallpaperCacheEntry],
        now: Date = Date(),
        maxBytes: Int64 = defaultMaxBytes,
        keepPerResolution: Int = defaultKeepPerResolution,
        minimumAge: TimeInterval = defaultMinimumAge
    ) -> [SystemWallpaperCacheEntry] {
        guard !entries.isEmpty else { return [] }

        let keepCount = max(0, keepPerResolution)
        var protectedURLs = Set<URL>()

        if keepCount > 0 {
            let grouped = Dictionary(grouping: entries, by: \.resolutionKey)
            for group in grouped.values {
                let newestFirst = group.sorted {
                    if $0.modificationDate != $1.modificationDate {
                        return $0.modificationDate > $1.modificationDate
                    }
                    return $0.url.path < $1.url.path
                }
                for entry in newestFirst.prefix(keepCount) {
                    protectedURLs.insert(entry.url)
                }
            }
        }

        for entry in entries where now.timeIntervalSince(entry.modificationDate) < minimumAge {
            protectedURLs.insert(entry.url)
        }

        let eligibleOldestFirst = entries
            .filter { !protectedURLs.contains($0.url) }
            .sorted {
                if $0.modificationDate != $1.modificationDate {
                    return $0.modificationDate < $1.modificationDate
                }
                return $0.url.path < $1.url.path
            }

        if maxBytes <= 0 {
            return eligibleOldestFirst
        }

        var remainingTotal = entries.reduce(Int64(0)) { $0 + max(0, $1.sizeBytes) }
        guard remainingTotal > maxBytes else { return [] }

        var evicted: [SystemWallpaperCacheEntry] = []
        for entry in eligibleOldestFirst {
            guard remainingTotal > maxBytes else { break }
            evicted.append(entry)
            remainingTotal -= max(0, entry.sizeBytes)
        }
        return evicted
    }

    private static func isPositiveDigits(_ part: Substring) -> Bool {
        guard !part.isEmpty, part.allSatisfy(\.isNumber), let value = Int(part) else {
            return false
        }
        return value > 0
    }
}

/// Safe inspector and pruner for macOS's `extension-com.apple.wallpaper.extension.image` cache.
///
/// Fails closed (returns empty stats / zero removals) when the directory does not exist or macOS
/// restricts access to the container path.
public final class SystemWallpaperCache: @unchecked Sendable {
    public static let shared = SystemWallpaperCache()

    public static var defaultDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(
                "Library/Containers/com.apple.wallpaper.agent/Data/Library/Caches/com.apple.wallpaper.caches/extension-com.apple.wallpaper.extension.image",
                isDirectory: true
            )
    }

    public let directory: URL
    private let fileManager: FileManager
    private let lock = NSLock()

    public init(directory: URL = SystemWallpaperCache.defaultDirectoryURL, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
    }

    /// Scans regular `*.bmp` files in the cache directory, skipping symlinks and metadata files.
    public func entries() -> [SystemWallpaperCacheEntry] {
        let keys: [URLResourceKey] = [
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
            .contentModificationDateKey
        ]
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: []
        ) else {
            return []
        }

        var result: [SystemWallpaperCacheEntry] = []
        for url in urls {
            guard let resolutionKey = SystemWallpaperCachePolicy.resolutionKey(forFileName: url.lastPathComponent) else {
                continue
            }
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isSymbolicLink != true,
                  values.isRegularFile == true else {
                continue
            }
            let size = Int64(values.fileSize ?? 0)
            let mtime = values.contentModificationDate ?? .distantPast
            result.append(SystemWallpaperCacheEntry(
                url: url,
                sizeBytes: max(0, size),
                modificationDate: mtime,
                resolutionKey: resolutionKey
            ))
        }
        return result
    }

    public func stats(now: Date = Date()) -> SystemWallpaperCacheStats {
        let current = entries()
        let totalBytes = current.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let reclaimable = SystemWallpaperCachePolicy.evictions(
            entries: current,
            now: now,
            maxBytes: 0,
            keepPerResolution: SystemWallpaperCachePolicy.manualKeepPerResolution,
            minimumAge: 0
        ).reduce(Int64(0)) { $0 + $1.sizeBytes }
        return SystemWallpaperCacheStats(
            fileCount: current.count,
            totalBytes: totalBytes,
            reclaimableBytes: reclaimable
        )
    }

    @discardableResult
    public func pruneIfNeeded(
        now: Date = Date(),
        maxBytes: Int64 = SystemWallpaperCachePolicy.defaultMaxBytes,
        keepPerResolution: Int = SystemWallpaperCachePolicy.defaultKeepPerResolution,
        minimumAge: TimeInterval = SystemWallpaperCachePolicy.defaultMinimumAge
    ) -> SystemWallpaperCachePruneResult {
        lock.lock()
        defer { lock.unlock() }

        let current = entries()
        let totalBefore = current.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let targets = SystemWallpaperCachePolicy.evictions(
            entries: current,
            now: now,
            maxBytes: maxBytes,
            keepPerResolution: keepPerResolution,
            minimumAge: minimumAge
        )

        var removedCount = 0
        var freedBytes: Int64 = 0
        for entry in targets {
            do {
                try fileManager.removeItem(at: entry.url)
                removedCount += 1
                freedBytes += entry.sizeBytes
            } catch {
                continue
            }
        }
        return SystemWallpaperCachePruneResult(
            removedCount: removedCount,
            freedBytes: freedBytes,
            remainingBytes: max(0, totalBefore - freedBytes)
        )
    }

    @discardableResult
    public func clearStale(now: Date = Date()) -> SystemWallpaperCachePruneResult {
        pruneIfNeeded(
            now: now,
            maxBytes: 0,
            keepPerResolution: SystemWallpaperCachePolicy.manualKeepPerResolution,
            minimumAge: 0
        )
    }
}
