import Foundation
import WijetiCore

/// What the adapter prints, mapped to the bridge's own snapshot type.
///
/// Split out so the JSON contract can be tested without launching a process.
struct NowPlayingPayload: Decodable, Equatable {
    var title: String?
    var artist: String?
    var album: String?
    var duration: Double?
    var elapsedTime: Double?
    var playbackRate: Double?
    var playing: Bool?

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
            elapsed: elapsedTime,
            duration: duration
        )
    }
}

/// Reads the system's now-playing track when nobody is publishing one to the bridge.
///
/// The bridge is the preferred source: it is one file read, and while KatiKati runs it is always
/// current. With KatiKati closed there is no publisher, so this runs the bundled MediaRemote
/// adapter one-shot — the same adapter KatiKati uses — which reports what the system's own Now
/// Playing does, for every player including browser-based ones.
///
/// Everything degrades quietly: without perl, without the framework, or with nothing playing it
/// returns nil and the card is simply not drawn. It is never a reason for the surface to fail.
public final class NowPlayingProbe {
    private let adapterURL: URL?
    private let frameworkURL: URL?
    private let queue = DispatchQueue(label: "com.wijeti.now-playing", qos: .utility)
    private let lock = NSLock()
    private var cached: NowPlayingSnapshot?
    private var refreshedAt = Date.distantPast
    private var running = false
    private var failureLogged = false

    /// Called on the main queue when a read changes the answer. The surface uses it to redraw:
    /// the first `snapshot()` starts the read and returns nil, so without this the card would wait
    /// for the next lock instead of appearing a tenth of a second later.
    var onUpdate: ((NowPlayingSnapshot?) -> Void)?

    public init(bundle: Bundle = .main) {
        adapterURL = bundle.url(forResource: "mediaremote-adapter", withExtension: "pl")
        frameworkURL = bundle.privateFrameworksURL?
            .appendingPathComponent("MediaRemoteAdapter.framework", isDirectory: true)
    }

    /// The last reading, refreshed in the background when it is older than `maxAge`.
    ///
    /// Never blocks the caller: the first call returns nil and starts the read, which is why the
    /// surface also warms it when it is shown.
    func snapshot(maxAge: TimeInterval = 4) -> NowPlayingSnapshot? {
        lock.lock()
        let stale = Date().timeIntervalSince(refreshedAt) >= maxAge
        let value = cached
        lock.unlock()
        if stale { refresh() }
        return value
    }

    /// One synchronous read, for tests and for the `--now-playing` dump.
    public static func read(adapter: URL?, framework: URL?, timeout: TimeInterval = 3) -> NowPlayingSnapshot? {
        guard let adapter, let framework,
              FileManager.default.isExecutableFile(atPath: "/usr/bin/perl") else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [adapter.path, framework.path, "get"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        // A wedged adapter must not hold the caller forever. Terminating it is safe: it is a
        // one-shot reader with no state.
        let deadline = DispatchTime.now() + timeout
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        if finished.wait(timeout: deadline) == .timedOut {
            process.terminate()
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard !data.isEmpty,
              let payload = try? JSONDecoder().decode(NowPlayingPayload.self, from: data)
        else { return nil }
        return payload.snapshot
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
            let value = Self.read(adapter: adapter, framework: framework)
            self.lock.lock()
            let changed = self.cached != value
            self.cached = value
            self.running = false
            let logFailure = value == nil && !self.failureLogged
            if value != nil { self.failureLogged = false } else if logFailure { self.failureLogged = true }
            self.lock.unlock()
            if changed {
                DispatchQueue.main.async { [weak self] in self?.onUpdate?(value) }
            }
            if logFailure {
                // One line, once: a missing adapter is a packaging problem and should be visible
                // in the log without filling it every four seconds.
                NSLog("now-playing: adapter unavailable or nothing playing (%@)",
                      adapter == nil ? "no adapter in bundle" : "no track")
            }
        }
    }
}
