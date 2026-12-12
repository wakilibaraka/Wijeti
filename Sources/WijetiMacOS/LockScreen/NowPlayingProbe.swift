import Foundation
import WijetiCore

public enum MediaRemoteCommand: Int, Sendable {
    case play = 0
    case pause = 1
    case togglePlayPause = 2
    case nextTrack = 4
    case previousTrack = 5
}

/// Rich track metadata including optional decoded artwork for the interactive Music Dock.
public struct NowPlayingRichTrack: Equatable, Sendable {
    public var snapshot: NowPlayingSnapshot
    public var artworkData: Data?

    public init(snapshot: NowPlayingSnapshot, artworkData: Data? = nil) {
        self.snapshot = snapshot
        self.artworkData = artworkData
    }
}

/// What the adapter prints, mapped to the bridge's own snapshot type.
///
/// Split out so the JSON contract can be tested without launching a process.
struct NowPlayingPayload: Decodable, Equatable {
    var title: String?
    var artist: String?
    var album: String?
    var duration: Double?
    var elapsedTime: Double?
    var elapsedTimeNow: Double?
    var playbackRate: Double?
    var playing: Bool?
    var artworkData: String?

    /// Nil when there is no track: an empty title is what the adapter prints for "nothing playing"
    /// and must not become a card with a blank line in it.
    var snapshot: NowPlayingSnapshot? {
        let name = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { return nil }
        let performer = artist?.trimmingCharacters(in: .whitespacesAndNewlines)
        return NowPlayingSnapshot(
            title: name,
            artist: performer?.isEmpty == true ? nil : performer,
            album: album?.isEmpty == true ? nil : album,
            isPlaying: playing ?? ((playbackRate ?? 0) > 0),
            elapsed: elapsedTimeNow ?? elapsedTime,
            duration: duration
        )
    }

    var richTrack: NowPlayingRichTrack? {
        guard let snapshot else { return nil }
        let art = artworkData.flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
        return NowPlayingRichTrack(snapshot: snapshot, artworkData: art)
    }
}

/// Reads the system's now-playing track when nobody is publishing one to the bridge,
/// and forwards transport commands / seeks through the bundled MediaRemote adapter.
public final class NowPlayingProbe {
    private let adapterURL: URL?
    private let frameworkURL: URL?
    private let queue = DispatchQueue(label: "com.wijeti.now-playing", qos: .utility)
    private let lock = NSLock()
    private var cached: NowPlayingRichTrack?
    private var refreshedAt = Date.distantPast
    private var running = false
    private var failureLogged = false

    /// Called on the main queue when a read changes the answer.
    var onUpdate: ((NowPlayingSnapshot?) -> Void)?
    /// Called on the main queue with full track + artwork data.
    var onRichUpdate: ((NowPlayingRichTrack?) -> Void)?

    /// Whether the adapter, its framework and perl are all present. Set once: the bundle does not
    /// grow an adapter while the app runs.
    public let adapterAvailable: Bool

    public init(bundle: Bundle = .main) {
        let adapter = bundle.url(forResource: "mediaremote-adapter", withExtension: "pl")
        let framework = bundle.privateFrameworksURL?
            .appendingPathComponent("MediaRemoteAdapter.framework", isDirectory: true)
        adapterURL = adapter
        frameworkURL = framework
        adapterAvailable = Self.adapterAvailable(adapter: adapter, framework: framework)
    }

    /// A read-only check with no side effects: the app must never learn about a missing adapter by
    /// making the user answer a dialog.
    static func adapterAvailable(adapter: URL?, framework: URL?) -> Bool {
        guard let adapter, let framework,
              FileManager.default.isExecutableFile(atPath: "/usr/bin/perl")
        else { return false }
        return FileManager.default.fileExists(atPath: adapter.path)
            && FileManager.default.fileExists(atPath: framework.path)
    }

    /// The bundle-level answer, for surfaces that only need to know whether asking is possible.
    public static func adapterAvailable(bundle: Bundle = .main) -> Bool {
        adapterAvailable(
            adapter: bundle.url(forResource: "mediaremote-adapter", withExtension: "pl"),
            framework: bundle.privateFrameworksURL?
                .appendingPathComponent("MediaRemoteAdapter.framework", isDirectory: true)
        )
    }

    /// The last reading, refreshed in the background when it is older than `maxAge`.
    func snapshot(maxAge: TimeInterval = 4) -> NowPlayingSnapshot? {
        track(maxAge: maxAge)?.snapshot
    }

    /// The five-state answer the cards and the HUD print, instead of one collapsed "nothing".
    public func state(maxAge: TimeInterval = 2) -> NowPlayingState {
        NowPlayingState.resolve(
            snapshot: track(maxAge: maxAge)?.snapshot,
            adapterAvailable: adapterAvailable
        )
    }

    func track(maxAge: TimeInterval = 2) -> NowPlayingRichTrack? {
        lock.lock()
        let stale = Date().timeIntervalSince(refreshedAt) >= maxAge
        let value = cached
        lock.unlock()
        if stale { refresh() }
        return value
    }

    /// Accepts a track pushed by `NowPlayingEventStream`, so a track change is reported as soon as
    /// MediaRemote announces it instead of waiting for the next cached read.
    func ingest(_ track: NowPlayingRichTrack?) {
        lock.lock()
        let changed = cached != track
        let snapshotChanged = cached?.snapshot != track?.snapshot
        cached = track
        refreshedAt = Date()
        lock.unlock()
        guard changed else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onRichUpdate?(track)
            if snapshotChanged {
                self?.onUpdate?(track?.snapshot)
            }
        }
    }

    /// Sends a play/pause/next/previous command asynchronously via `mediaremote-adapter.pl`.
    public func sendCommand(_ command: MediaRemoteCommand, completion: (() -> Void)? = nil) {
        guard let adapter = adapterURL, let framework = frameworkURL,
              FileManager.default.isExecutableFile(atPath: "/usr/bin/perl") else { return }
        queue.async { [weak self] in
            Self.runOneShot(adapter: adapter, framework: framework, args: ["send", String(command.rawValue)])
            self?.forceRefresh()
            if let completion {
                DispatchQueue.main.async(execute: completion)
            }
        }
    }

    /// Seeks the active player to `seconds` asynchronously via `mediaremote-adapter.pl`.
    public func seek(toSeconds seconds: Double, completion: (() -> Void)? = nil) {
        guard let adapter = adapterURL, let framework = frameworkURL,
              FileManager.default.isExecutableFile(atPath: "/usr/bin/perl") else { return }
        let micros = max(0, Int64((seconds * 1_000_000).rounded()))
        queue.async { [weak self] in
            Self.runOneShot(adapter: adapter, framework: framework, args: ["seek", String(micros)])
            self?.forceRefresh()
            if let completion {
                DispatchQueue.main.async(execute: completion)
            }
        }
    }

    /// One synchronous read, for tests and for the `--now-playing` dump.
    public static func read(adapter: URL?, framework: URL?, timeout: TimeInterval = 3) -> NowPlayingSnapshot? {
        readRich(adapter: adapter, framework: framework, includeArtwork: false, timeout: timeout)?.snapshot
    }

    static func readRich(
        adapter: URL?,
        framework: URL?,
        includeArtwork: Bool = true,
        timeout: TimeInterval = 3
    ) -> NowPlayingRichTrack? {
        guard let adapter, let framework else { return nil }
        var args = [adapter.path, framework.path, "get", "--now"]
        if !includeArtwork { args.append("--no-artwork") }
        guard let data = runProcessCollectingStdout(
            executable: URL(fileURLWithPath: "/usr/bin/perl"),
            arguments: args,
            timeout: timeout
        ), !data.isEmpty,
              let payload = try? JSONDecoder().decode(NowPlayingPayload.self, from: data)
        else { return nil }
        return payload.richTrack
    }

    static func runProcessCollectingStdout(
        executable: URL,
        arguments: [String],
        timeout: TimeInterval
    ) -> Data? {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            return nil
        }

        let drainGroup = DispatchGroup()
        var output = Data()
        drainGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let handle = pipe.fileHandleForReading
            var buffer = Data()
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
            }
            output = buffer
            drainGroup.leave()
        }

        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            if finished.wait(timeout: .now() + 0.5) == .timedOut, process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
            }
            _ = drainGroup.wait(timeout: .now() + 1.0)
            return nil
        }

        drainGroup.wait()
        return output
    }

    private static func runOneShot(adapter: URL, framework: URL, args: [String], timeout: TimeInterval = 2) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [adapter.path, framework.path] + args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        guard (try? process.run()) != nil else { return }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
        }
    }

    private func forceRefresh() {
        lock.lock()
        refreshedAt = .distantPast
        lock.unlock()
        refresh()
    }

    private func refresh() {
        lock.lock()
        if running {
            lock.unlock()
            return
        }
        running = true
        refreshedAt = Date()
        lock.unlock()

        let adapter = adapterURL
        let framework = frameworkURL
        queue.async { [weak self] in
            guard let self else { return }
            let value = Self.readRich(adapter: adapter, framework: framework, includeArtwork: true)
            self.lock.lock()
            let changed = self.cached != value
            let snapshotChanged = self.cached?.snapshot != value?.snapshot
            self.cached = value
            self.running = false
            let logFailure = value == nil && !self.failureLogged
            if value != nil { self.failureLogged = false } else if logFailure { self.failureLogged = true }
            self.lock.unlock()
            if changed {
                DispatchQueue.main.async { [weak self] in
                    self?.onRichUpdate?(value)
                    if snapshotChanged {
                        self?.onUpdate?(value?.snapshot)
                    }
                }
            }
            if logFailure {
                NSLog("now-playing: adapter unavailable or nothing playing (%@)",
                      adapter == nil ? "no adapter in bundle" : "no track")
            }
        }
    }
}
