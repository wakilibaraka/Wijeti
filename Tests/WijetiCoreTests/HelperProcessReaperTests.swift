import XCTest
@testable import WijetiCore

final class HelperProcessReaperTests: XCTestCase {
    func testReapsOnlyOrphanedHelpersOfThisBundle() {
        let server = "/Applications/Wijeti.app/Contents/Resources/release/server.js"
        let adapter = "/Applications/Wijeti.app/Contents/Resources/mediaremote-adapter.pl"
        let list = """
          100     1 /Applications/Wijeti.app/Contents/Resources/release/node-arm64 /Applications/Wijeti.app/Contents/Resources/release/server.js -p 41416
          101   500 /Applications/Wijeti.app/Contents/Resources/release/node-arm64 /Applications/Wijeti.app/Contents/Resources/release/server.js -p 41416
          102     1 /usr/bin/perl /Applications/Wijeti.app/Contents/Resources/mediaremote-adapter.pl stream
          103     1 /usr/bin/perl /Applications/KatiKati.app/Contents/Resources/mediaremote-adapter.pl stream
          104     1 /Applications/Other.app/Contents/Resources/release/node-arm64 /Applications/Other.app/Contents/Resources/release/server.js
        """
        let pids = HelperProcessReaper.orphanedHelperPIDs(
            processList: list,
            serverScriptPath: server,
            adapterPath: adapter
        )
        XCTAssertEqual(pids, [100, 102])
    }

    func testEmptyPathsMatchNothing() {
        let list = "  200     1 /usr/bin/true\n"
        XCTAssertEqual(
            HelperProcessReaper.orphanedHelperPIDs(
                processList: list,
                serverScriptPath: "",
                adapterPath: ""
            ),
            []
        )
    }
}
