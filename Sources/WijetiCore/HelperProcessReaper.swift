import Foundation

/// Cleans up helper processes left behind by a previous instance of this app.
///
/// Normal quit already stops every child (see `ChildProcessRegistry` and
/// `TerminationSignalHandler`). A crashed or force-killed app cannot run that path, so its
/// Node server and MediaRemote adapter are reparented to launchd (PPID 1) and keep their
/// ports open. The next launch reaps only orphans that belong to this app bundle; live
/// helpers still have their app as parent and are never touched.
public enum HelperProcessReaper {
    /// Parses `ps -axww -o pid=,ppid=,command=` output and returns the orphaned helper PIDs
    /// whose command runs this bundle's server script or MediaRemote adapter.
    public static func orphanedHelperPIDs(
        processList: String,
        serverScriptPath: String,
        adapterPath: String
    ) -> [Int32] {
        var pids: [Int32] = []
        for line in processList.split(separator: "\n") {
            let fields = line.split(maxSplits: 2, whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count == 3,
                  let pid = Int32(fields[0]),
                  let ppid = Int32(fields[1]),
                  ppid == 1,
                  pid > 0
            else { continue }
            let command = String(fields[2])
            let isServer = !serverScriptPath.isEmpty && command.contains(serverScriptPath)
            let isAdapter = !adapterPath.isEmpty && command.contains(adapterPath)
            if isServer || isAdapter {
                pids.append(pid)
            }
        }
        return pids
    }

    /// Kills orphaned helpers of this app bundle. `serverResources` is the folder that holds
    /// `server.js`; `adapterPath` is the bundled `mediaremote-adapter.pl` (when present).
    @discardableResult
    public static func reap(serverResources: URL, adapterPath: URL?) -> [Int32] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axww", "-o", "pid=,ppid=,command="]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let list = String(decoding: data, as: UTF8.self)
        let serverScript = serverResources.appendingPathComponent("server.js").path
        let adapter = adapterPath?.path ?? ""
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let pids = orphanedHelperPIDs(
            processList: list,
            serverScriptPath: serverScript,
            adapterPath: adapter
        ).filter { $0 != ownPID }
        guard !pids.isEmpty else { return [] }
        for pid in pids { kill(pid, SIGTERM) }
        // Give the helpers a moment to exit cleanly before forcing them.
        Thread.sleep(forTimeInterval: 0.15)
        for pid in pids where kill(pid, 0) == 0 { kill(pid, SIGKILL) }
        return pids
    }
}
