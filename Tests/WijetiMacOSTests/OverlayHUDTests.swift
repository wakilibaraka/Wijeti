import XCTest
import WijetiCore
@testable import WijetiMacOS

/// The HUD's GPU line and its sampling gate, without a screen: the module's text is a pure
/// function of `OverlayHUDData`, and `refreshData()` only puts a GPU reading in that data when an
/// enabled GPU module is on the HUD.
final class OverlayHUDTests: XCTestCase {
    func testGPUModulePrintsAMeasuredValue() {
        XCTAssertEqual(OverlayModuleView.gpu(OverlayHUDData(gpuUtilization: 0.42)), "GPU 42%")
    }

    func testGPUModulePrintsAnEmDashWhenTheDriverExposesNothing() {
        XCTAssertEqual(OverlayModuleView.gpu(OverlayHUDData()), "—")
        XCTAssertEqual(OverlayModuleView.gpu(OverlayHUDData(gpuUtilization: .nan)), "—")
    }

    func testNetworkModulePrintsBothDirections() {
        let data = OverlayHUDData(
            networkDownBytesPerSecond: 1_572_864,
            networkUpBytesPerSecond: 102_400
        )
        let text = OverlayModuleView.network(data)
        XCTAssertTrue(text.contains("↓ 1.5 MB/s"), text)
        XCTAssertTrue(text.contains("↑ 100.0 KB/s"), text)
    }

    func testNetworkModulePrintsAnEmDashBeforeItHasTwoSamples() {
        XCTAssertEqual(OverlayModuleView.network(OverlayHUDData()), "—")
    }

    func testTheHUDLeavesTheDriverAloneWithoutAGPUModule() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wijeti-hud-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Overlay.json")

        let store = OverlayLayoutStore(url: url)
        try store.save(OverlayLayout(
            isEnabled: true,
            modules: [OverlayModule(kind: .clock, zone: .bottomCenter)]
        ))
        let controller = OverlayController(store: store)
        controller.refreshData()
        XCTAssertNil(controller.data.gpuUtilization, "no GPU module is on the HUD, so nothing may be sampled")
        XCTAssertEqual(OverlayModuleView.gpu(controller.data), "—")
    }

    func testAnEnabledGPUModuleFillsTheHUDLine() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wijeti-hud-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Overlay.json")
        let store = OverlayLayoutStore(url: url)
        try store.save(OverlayLayout(
            isEnabled: true,
            modules: [OverlayModule(kind: .gpu, zone: .center)]
        ))

        let controller = OverlayController(store: store)
        controller.refreshData()
        let text = OverlayModuleView.gpu(controller.data)
        if let utilization = controller.data.gpuUtilization {
            XCTAssertTrue((0...1).contains(utilization))
            XCTAssertEqual(text, "GPU \(TelemetryFormat.percent(utilization))")
        } else {
            // A Mac whose driver exposes nothing is a legitimate answer, and it renders as "—".
            XCTAssertEqual(text, "—")
        }
    }
}
