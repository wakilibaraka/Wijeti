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
        let data = NativeWidgetCanvasController.liveData(
            from: BridgeHost(paths: paths),
            includeGPU: false, includeTelemetry: false, includeNetwork: false,
            includeHostMetrics: false, includePhoto: false
        )
        XCTAssertNil(data.gpuUtilization)
        XCTAssertNil(data.cpuLoad, "no full telemetry read and no host-metric fallback")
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

    // MARK: - CPU tick sampler

    func testCPUSamplerUsesTickDeltasNotCumulativeLoad() {
        let previous = CPUTicks(user: 40, system: 10, idle: 50, nice: 0)
        let current = CPUTicks(user: 60, system: 20, idle: 120, nice: 0)
        // Busy delta 30 / total delta 100 = 30%, not the since-boot 50%.
        let fraction = CPUSampler.evaluate(previous: previous, current: current)
        XCTAssertEqual(fraction ?? -1, 0.30, accuracy: 0.0001)
    }

    func testCPUSamplerRejectsACounterResetOrNoElapsedTicks() {
        let previous = CPUTicks(user: 40, system: 10, idle: 50, nice: 0)
        XCTAssertNil(CPUSampler.evaluate(
            previous: previous,
            current: CPUTicks(user: 1, system: 1, idle: 1, nice: 0)
        ))
        XCTAssertNil(CPUSampler.evaluate(previous: previous, current: previous))
    }

    func testCPUSamplerClampsAFullBusyIntervalToOne() {
        let previous = CPUTicks(user: 10, system: 0, idle: 10, nice: 0)
        let current = CPUTicks(user: 20, system: 10, idle: 10, nice: 0)
        XCTAssertEqual(CPUSampler.evaluate(previous: previous, current: current) ?? -1, 1, accuracy: 0.0001)
    }

    // MARK: - Disk free policy

    func testDiskCapacityPrefersAvailableCapacityForImportantUsage() {
        let capacity = SystemTelemetryProvider.capacity(
            importantAvailable: 80_000_000_000,
            freeSize: 10_000_000_000,
            total: 100_000_000_000
        )
        let free = capacity.free ?? 0
        let total = capacity.total ?? 0
        XCTAssertGreaterThan(free, 70, "purgeable space counts as available")
        XCTAssertEqual(TelemetryThresholds.diskLevel(freeFraction: free / total), .normal,
                       "important-usage availability is what keeps the warning honest")
        // The old free-size number would have called this volume critical; pin that contrast.
        XCTAssertEqual(TelemetryThresholds.diskLevel(freeFraction: 10.0 / 100.0), .warning)
        XCTAssertEqual(TelemetryThresholds.diskLevel(freeFraction: 0.04), .critical)
    }

    func testDiskCapacityFallsBackToFreeSizeWhenImportantUsageIsMissing() {
        let capacity = SystemTelemetryProvider.capacity(
            importantAvailable: nil, freeSize: 10_000_000_000, total: 100_000_000_000
        )
        XCTAssertEqual(capacity.free ?? 0, 10_000_000_000 / 1_073_741_824, accuracy: 0.01)
    }

    func testLiveDiskCapacityReturnsAUsablePair() {
        let capacity = SystemTelemetryProvider.diskCapacity()
        if let free = capacity.free, let total = capacity.total {
            XCTAssertGreaterThan(free, 0)
            XCTAssertGreaterThanOrEqual(total, free)
        }
    }
}
