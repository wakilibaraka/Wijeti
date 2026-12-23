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

    func testCPUAndRAMModulesPrintMeasuredValues() {
        XCTAssertEqual(OverlayModuleView.cpu(OverlayHUDData(cpuLoad: 0.31)), "CPU 31%")
        XCTAssertEqual(OverlayModuleView.ram(OverlayHUDData(ramUsedFraction: 0.42)), "RAM 42%")
        XCTAssertEqual(OverlayModuleView.cpu(OverlayHUDData()), "—")
        XCTAssertEqual(OverlayModuleView.ram(OverlayHUDData(ramUsedFraction: .nan)), "—")
    }

    func testThermalModuleUsesPressureTitleOrAnEmDash() {
        XCTAssertEqual(OverlayModuleView.thermal(OverlayHUDData(thermalPressure: .serious)), "Thermal Serious")
        XCTAssertEqual(OverlayModuleView.thermal(OverlayHUDData()), "—")
        XCTAssertEqual(OverlayModuleView.thermal(OverlayHUDData(thermalPressure: .unknown)), "—")
    }

    func testHUDModuleCatalogIncludesCPURAMAndThermal() {
        XCTAssertTrue(OverlayModuleKind.allCases.contains(.cpu))
        XCTAssertTrue(OverlayModuleKind.allCases.contains(.ram))
        XCTAssertTrue(OverlayModuleKind.allCases.contains(.thermal))
        XCTAssertEqual(OverlayModuleKind.cpu.title, "CPU")
        XCTAssertEqual(OverlayModuleKind.ram.title, "RAM")
        XCTAssertEqual(OverlayModuleKind.thermal.title, "Thermal")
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
        XCTAssertNil(controller.data.cpuLoad, "no CPU module is on the HUD, so nothing may be sampled")
        XCTAssertNil(controller.data.ramUsedFraction, "no RAM module is on the HUD, so nothing may be sampled")
        XCTAssertEqual(controller.data.thermalPressure, .unknown)
    }

    func testEnabledCPURAMAndThermalModulesShareOneSampler() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wijeti-hud-metrics-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Overlay.json")
        let store = OverlayLayoutStore(url: url)
        try store.save(OverlayLayout(
            isEnabled: true,
            modules: [
                OverlayModule(kind: .cpu, zone: .topLeft),
                OverlayModule(kind: .ram, zone: .topRight),
                OverlayModule(kind: .thermal, zone: .bottomRight),
            ]
        ))
        let controller = OverlayController(store: store)
        controller.refreshData()
        XCTAssertNotNil(controller.data.ramUsedFraction)
        XCTAssertNotEqual(controller.data.thermalPressure, .unknown)
        // The first CPU sample establishes the tick baseline; the second gives the rate.
        controller.refreshData()
        if let load = controller.data.cpuLoad {
            XCTAssertTrue((0...1).contains(load))
            XCTAssertEqual(OverlayModuleView.cpu(controller.data), "CPU \(TelemetryFormat.percent(load))")
        }
        XCTAssertEqual(OverlayModuleView.ram(controller.data), "RAM \(TelemetryFormat.percent(controller.data.ramUsedFraction))")
        XCTAssertNotEqual(OverlayModuleView.thermal(controller.data), "—")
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
