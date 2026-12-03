import Foundation
import XCTest
@testable import WijetiCore
@testable import WijetiMacOS

final class AppKitProcessLauncherTests: XCTestCase {
    func testFastExitingChildrenDoNotRemainInChildProcessRegistry() throws {
        let launcher = AppKitProcessLauncher()
        let request = ServerLaunchRequest(executable: URL(fileURLWithPath: "/usr/bin/true"), arguments: [])

        for _ in 0..<20 {
            let exp = expectation(description: "process exits")
            let handle = try launcher.launch(request)
            handle.onTermination = { _ in
                exp.fulfill()
            }
            wait(for: [exp], timeout: 5.0)
        }

        XCTAssertEqual(ChildProcessRegistry.shared.registeredPIDs, [])
    }
}
