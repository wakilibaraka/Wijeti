import Foundation
import WijetiCore

/// Turns MediaRemote's own now-playing change notifications into Swift callbacks.
///
/// MediaRemote is the private framework behind Control Center's Now Playing pane; it has no public
/// Swift or Objective-C API, so the app reaches it through the bundled adapter. The adapter's
/// `stream` function registers for MediaRemote's change notification and prints one JSON line per
/// change (the header calls it `adapter_stream()`). Running that once turns a track change into an
/// event, so the status item does not need a poll to notice it.
///
/// Every line is a full payload (`--no-diff`), because the diff form would need merge state here
/// for no gain: MediaRemote sends a handful of updates per song, not one per second.
final class NowPlayingEventStream {
    /// One decoded line from the stream: a track, or `nil` when the player reported nothing.
    struct Update: Equatable {
        var track: NowPlayingRichTrack?
    }

    private let adapterURL: URL?
    private let frameworkURL: URL?
    private let stateLock = NSLock()
    private var buffer = Data()
    private var handler: ((NowPlayingRichTrack?) -> Void)?
    private var process: Process?
    private var pipe: Pipe?

    init(bundle: Bundle = .main) {
        adapterURL = bundle.url(forResource: "mediaremote-adapter", withExtension: "pl")
        frameworkURL = bundle.privateFrameworksURL?
            .appendingPathComponent("MediaRemoteAdapter.framework", isDirectory: true)
    }

    /// True when the adapter, its framework and perl are all in place.
    var isAvailable: Bool {
        guard let adapterURL, let frameworkURL else { return false }
        return NowPlayingProbe.adapterAvailable(adapter: adapterURL, framework: frameworkURL)
    }

    /// Starts the adapter's `stream` function. A second call is ignored.
    ///
    /// `handler` runs on the main queue, once per change. A change that arrives within the
    /// debounce window is folded into the next line by the adapter itself.
    func start(_ handler: @escaping (NowPlayingRichTrack?) -> Void) {
        guard process == nil, isAvailable, let adapterURL, let frameworkURL else { return }
        self.handler = handler

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [
            adapterURL.path,
            frameworkURL.path,
            "stream",
            "--no-diff",
            "--debounce=250",
        ]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            self?.consume(chunk)
        }
        do {
            try process.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            return
        }
        self.process = process
        self.pipe = pipe
        // The quit path and its watchdog kill registered children from their own queue, which is
        // what keeps an adapter from outliving an app whose main thread is stuck.
        ChildProcessRegistry.shared.register(process.processIdentifier)
        NSLog("now-playing: listening for MediaRemote change events")
    }

    func stop() {
        pipe?.fileHandleForReading.readabilityHandler = nil
        pipe = nil
        if let process {
            ChildProcessRegistry.shared.unregister(process.processIdentifier)
            process.terminate()
        }
        process = nil
        handler = nil
    }

    // MARK: - Reading

    private func consume(_ chunk: Data) {
        stateLock.lock()
        buffer.append(chunk)
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            let lineData = Data(buffer[buffer.startIndex..<newline])
            buffer = Data(buffer[buffer.index(after: newline)...])
            if let line = String(data: lineData, encoding: .utf8) {
                lines.append(line)
            }
        }
        let handler = self.handler
        stateLock.unlock()

        for line in lines {
            guard let update = Self.update(fromLine: line) else { continue }
            DispatchQueue.main.async {
                handler?(update.track)
            }
        }
    }

    /// One stdout line to an update, or nil for a line that is not a track report.
    ///
    /// The adapter wraps each payload: `{"type":"data","diff":false,"payload":{…}}`. A `payload`
    /// of `null` is still a report: the player said nothing is playing.
    static func update(fromLine line: String) -> Update? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = object["payload"]
        else { return nil }
        if payload is NSNull { return Update(track: nil) }
        guard let payloadData = try? JSONSerialization.data(withJSONObject: payload),
              let decoded = try? JSONDecoder().decode(NowPlayingPayload.self, from: payloadData)
        else { return nil }
        return Update(track: decoded.richTrack)
    }
}
