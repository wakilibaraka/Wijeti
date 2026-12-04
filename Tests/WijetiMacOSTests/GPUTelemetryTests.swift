import XCTest
import WijetiCore
@testable import WijetiMacOS

/// The GPU reader's parsing is pure and pinned here; whether this particular Mac publishes
/// `PerformanceStatistics` is a hardware question the feasibility run answers, not a unit test.
final class GPUTelemetryTests: XCTestCase {
    func testAppleSiliconKeyMapsToAFraction() {
        let fraction = GPUSampler.utilization(from: ["Device Utilization %": 42])
        XCTAssertEqual(fraction ?? -1, 0.42, accuracy: 0.0001)
    }

    func testIntelKeyIsTheFallback() {
        let fraction = GPUSampler.utilization(from: ["GPU Activity(%)": 7])
        XCTAssertEqual(fraction ?? -1, 0.07, accuracy: 0.0001)
    }

    func testTheMostSpecificKeyWins() {
        let fraction = GPUSampler.utilization(from: [
            "Device Utilization %": 42,
            "GPU Activity(%)": 90
        ])
        XCTAssertEqual(fraction ?? -1, 0.42, accuracy: 0.0001)
    }

    func testUnsupportedOrNonsenseStatisticsReadAsMissing() {
        XCTAssertNil(GPUSampler.utilization(from: [:]))
        XCTAssertNil(GPUSampler.utilization(from: ["Something Else": 42]))
        XCTAssertNil(GPUSampler.utilization(from: ["Device Utilization %": -5]))
        XCTAssertNil(GPUSampler.utilization(from: ["Device Utilization %": Double.nan]))
        XCTAssertNil(GPUSampler.utilization(from: ["Device Utilization %": "42"]))
    }

    func testAValueAboveOneHundredPercentIsClamped() {
        let fraction = GPUSampler.utilization(from: ["Device Utilization %": 250])
        XCTAssertEqual(fraction ?? -1, 1, accuracy: 0.0001)
    }

    /// The canvas data must carry no GPU reading when the canvas did not ask for one, which is
    /// what keeps a desktop without a GPU card away from IOKit entirely.
    @MainActor
    func testDesktopCanvasDataHasNoGPUReadingWhenItWasNotRequested() {
        let paths = BridgePaths(directory: URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wijeti-gpu-gate-\(UUID().uuidString)", isDirectory: true))
        let data = NativeWidgetCanvasController.liveData(from: BridgeHost(paths: paths), includeGPU: false)
        XCTAssertNil(data.gpuUtilization)
    }

    /// The desktop canvas draws the GPU card: this is the same hosting view the desktop window
    /// shows, so a real bitmap here is the card, not a claim that a view exists.
    @MainActor
    func testGPUCanvasRendersACard() {
        let paths = BridgePaths(directory: URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wijeti-gpu-canvas-\(UUID().uuidString)", isDirectory: true))
        let controller = NativeWidgetCanvasController(bridge: BridgeHost(paths: paths))
        controller.view.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        controller.present(
            [WidgetInstance(kind: .gpu, sourceWidgetID: "GPULoad.widget")],
            canvas: NativeWidgetSize(width: 900, height: 600)
        )
        defer { controller.stop() }

        let image = controller.snapshotImage()
        XCTAssertNotNil(image, "the canvas produced no bitmap for the GPU card")
        XCTAssertGreaterThan(image?.size.width ?? 0, 100)
        XCTAssertEqual(controller.kinds, [.gpu])
    }

    /// A live read either returns a real fraction or nothing at all — never a fabricated zero,
    /// which is what lets the card say "Unavailable on this Mac" honestly.
    func testLiveReadIsAFractionOrNil() {
        if let live = GPUSampler.readUtilization() {
            XCTAssertGreaterThanOrEqual(live, 0)
            XCTAssertLessThanOrEqual(live, 1)
        }
    }
}
