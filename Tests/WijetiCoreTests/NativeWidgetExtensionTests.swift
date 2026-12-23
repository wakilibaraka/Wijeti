import XCTest
@testable import WijetiCore

/// Flip Clock, Photo Frame and System Telemetry: the three kinds added after the first native pack.
/// These pin routing, the warning thresholds and the rendered text, none of which need a screen.
final class NativeWidgetExtensionTests: XCTestCase {
    private let newPresets = ["FlipClock.widget", "PhotoFrame.widget", "SystemTelemetry.widget"]

    // MARK: - Routing

    func testNewPresetsRouteNatively() {
        XCTAssertEqual(NativeWidgetRouting.kind(forPresetID: "FlipClock.widget"), .flipClock)
        XCTAssertEqual(NativeWidgetRouting.kind(forPresetID: "PhotoFrame.widget"), .photo)
        XCTAssertEqual(NativeWidgetRouting.kind(forPresetID: "SystemTelemetry.widget"), .systemTelemetry)
        // The server flattens ids, so the file path has to resolve too.
        XCTAssertEqual(
            NativeWidgetRouting.kind(
                for: "FlipClock-widget-index-jsx",
                filePath: "/w/FlipClock.widget/index.jsx"
            ),
            .flipClock
        )
    }

    /// The library is only useful if the folder, the manifest row and the native renderer agree.
    func testNewPresetsShipOnDiskWithTheirEntryFile() throws {
        let presets = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/presets")
        for id in newPresets {
            let entry = presets.appendingPathComponent(id).appendingPathComponent("index.jsx")
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: entry.path),
                "\(id) is routed natively but has no fallback page"
            )
        }
    }

    // MARK: - RAM threshold

    func testRAMIsNormalBelowEightyFivePercent() {
        XCTAssertEqual(TelemetryThresholds.ramLevel(0), .normal)
        XCTAssertEqual(TelemetryThresholds.ramLevel(0.84), .normal)
        XCTAssertEqual(TelemetryThresholds.ramLevel(0.8499), .normal)
    }

    func testRAMWarnsAtEightyFiveAndCriticalsAtNinetyFive() {
        XCTAssertEqual(TelemetryThresholds.ramLevel(0.85), .warning)
        XCTAssertEqual(TelemetryThresholds.ramLevel(0.90), .warning)
        XCTAssertEqual(TelemetryThresholds.ramLevel(0.9499), .warning)
        XCTAssertEqual(TelemetryThresholds.ramLevel(0.95), .critical)
        XCTAssertEqual(TelemetryThresholds.ramLevel(1), .critical)
    }

    func testMissingRAMIsNotAWarning() {
        XCTAssertEqual(TelemetryThresholds.ramLevel(nil), .normal)
    }

    // MARK: - Storage threshold

    func testDiskWarnsWhenFreeSpaceFallsBelowTenPercent() {
        XCTAssertEqual(TelemetryThresholds.diskLevel(freeFraction: 0.5), .normal)
        XCTAssertEqual(TelemetryThresholds.diskLevel(freeFraction: 0.1001), .normal)
        XCTAssertEqual(TelemetryThresholds.diskLevel(freeFraction: 0.10), .warning)
        XCTAssertEqual(TelemetryThresholds.diskLevel(freeFraction: 0.06), .warning)
        XCTAssertEqual(TelemetryThresholds.diskLevel(freeFraction: 0.0499), .critical)
        XCTAssertEqual(TelemetryThresholds.diskLevel(freeFraction: 0), .critical)
        XCTAssertEqual(TelemetryThresholds.diskLevel(freeFraction: nil), .normal)
    }

    // MARK: - Thermal threshold

    func testThermalPressureOnlyWarnsWhenSerious() {
        XCTAssertEqual(TelemetryThresholds.thermalLevel(.nominal), .normal)
        XCTAssertEqual(TelemetryThresholds.thermalLevel(.fair), .normal)
        XCTAssertEqual(TelemetryThresholds.thermalLevel(.unknown), .normal)
        XCTAssertEqual(TelemetryThresholds.thermalLevel(.serious), .warning)
        XCTAssertEqual(TelemetryThresholds.thermalLevel(.critical), .critical)
    }

    func testStressLevelsEscalateInOrder() {
        XCTAssertLessThan(WidgetStressLevel.normal, .warning)
        XCTAssertLessThan(WidgetStressLevel.warning, .critical)
        XCTAssertEqual(max(WidgetStressLevel.warning, .critical), .critical)
    }

    // MARK: - Formatting

    func testByteFormattingReadsAsAMeasurement() {
        XCTAssertEqual(TelemetryFormat.bytes(0), "0 B")
        XCTAssertEqual(TelemetryFormat.bytes(512), "512 B")
        XCTAssertEqual(TelemetryFormat.bytes(1024), "1.0 KB")
        XCTAssertEqual(TelemetryFormat.bytes(8 * 1_073_741_824), "8.0 GB")
        XCTAssertEqual(TelemetryFormat.bytes(nil), "—")
    }

    func testMissingFanIsNotZeroRPM() {
        XCTAssertNil(TelemetryFormat.fan(nil))
        XCTAssertNil(TelemetryFormat.fan(0))
        XCTAssertEqual(TelemetryFormat.fan(1832.4), "1832 rpm")
    }

    func testPercentAndGigabyteFormatting() {
        XCTAssertEqual(TelemetryFormat.percent(0.904), "90%")
        XCTAssertEqual(TelemetryFormat.percent(nil), "—")
        XCTAssertEqual(TelemetryFormat.gigabytes(120.4), "120 GB")
        XCTAssertEqual(TelemetryFormat.percent(1.4), "100%")
    }

    // MARK: - Flip Clock

    private func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    func testFlipClockSplitsTimeIntoTwoTiles() {
        // 2021-03-14 09:05:00 UTC.
        let date = Date(timeIntervalSince1970: 1_615_712_700)
        guard case let .flipClock(hours, minutes, day, meridiem) = NativeWidgetModel.content(
            for: .flipClock, data: NativeWidgetData(), at: date,
            calendar: utcCalendar(), use24Hour: true
        ) else {
            return XCTFail("flip clock did not produce a flip clock")
        }
        XCTAssertEqual(hours, "09")
        XCTAssertEqual(minutes, "05")
        XCTAssertFalse(day.isEmpty)
        XCTAssertEqual(meridiem, "", "a 24-hour clock has no meridiem")
    }

    func testFlipClockUsesTwelveHourTilesWhenAsked() {
        let midnight = Date(timeIntervalSince1970: 0)
        guard case let .flipClock(hours, _, _, meridiem) = NativeWidgetModel.content(
            for: .flipClock, data: NativeWidgetData(), at: midnight,
            calendar: utcCalendar(), use24Hour: false
        ) else {
            return XCTFail("flip clock did not produce a flip clock")
        }
        XCTAssertEqual(hours, "12", "midnight is 12, never 00")
        XCTAssertEqual(meridiem, "AM")
    }

    // MARK: - Photo Frame

    func testPhotoFrameCarriesItsPathAndCaption() {
        let data = NativeWidgetData(photoPath: "/tmp/ridge.heic", photoCaption: "Ridge")
        guard case let .photo(path, caption) = NativeWidgetModel.content(
            for: .photo, data: data, at: Date()
        ) else {
            return XCTFail("photo did not produce a photo")
        }
        XCTAssertEqual(path, "/tmp/ridge.heic")
        XCTAssertEqual(caption, "Ridge")
    }

    func testPhotoFrameWithoutASourceStillDrawsAPlaceholder() {
        guard case let .photo(path, caption) = NativeWidgetModel.content(
            for: .photo, data: NativeWidgetData(), at: Date()
        ) else {
            return XCTFail("photo did not produce a photo")
        }
        XCTAssertNil(path)
        XCTAssertEqual(caption, "")
    }

    // MARK: - System Telemetry

    func testTelemetryCardNamesTheHeaviestAppsLargest() {
        let data = NativeWidgetData(
            cpuLoad: 0.31,
            diskFreeGigabytes: 40,
            ramUsedFraction: 0.9,
            topMemoryApps: [
                TopMemoryApp(name: "Safari", bytes: 1_073_741_824),
                TopMemoryApp(name: "Xcode", bytes: 8_589_934_592),
                TopMemoryApp(name: "Mail", bytes: 2_147_483_648),
                TopMemoryApp(name: "Notes", bytes: 107_374_182),
            ],
            diskTotalGigabytes: 500,
            networkDownBytesPerSecond: 1_572_864,
            networkUpBytesPerSecond: 1024,
            thermalPressure: .serious,
            fanRPM: nil
        )
        guard case let .systemTelemetry(
            ram, ramFraction, ramLevel, topApps, cpu,
            disk, _, diskLevel, network, thermal, thermalLevel, fan
        ) = NativeWidgetModel.content(for: .systemTelemetry, data: data, at: Date()) else {
            return XCTFail("telemetry did not produce a telemetry card")
        }
        XCTAssertEqual(ram, "90%")
        XCTAssertEqual(ramFraction, 0.9, accuracy: 0.0001)
        XCTAssertEqual(ramLevel, .warning)
        XCTAssertEqual(cpu, "31%")
        XCTAssertEqual(topApps.count, 3, "only the top three are named")
        XCTAssertEqual(topApps.first, "Xcode · 8.0 GB")
        XCTAssertEqual(disk, "40 GB free")
        XCTAssertEqual(diskLevel, .warning, "8% free is under the 10% line")
        XCTAssertTrue(network.contains("↓"))
        XCTAssertTrue(network.contains("MB/s"))
        XCTAssertEqual(thermal, "Serious")
        XCTAssertEqual(thermalLevel, .warning)
        XCTAssertNil(fan)
    }

    func testTelemetryWithoutReadingsShowsDashesNotZero() {
        guard case let .systemTelemetry(
            ram, ramFraction, ramLevel, topApps, cpu,
            disk, diskUsed, diskLevel, _, thermal, thermalLevel, fan
        ) = NativeWidgetModel.content(for: .systemTelemetry, data: NativeWidgetData(), at: Date())
        else {
            return XCTFail("telemetry did not produce a telemetry card")
        }
        XCTAssertEqual(ram, "—")
        XCTAssertEqual(ramFraction, 0)
        XCTAssertEqual(ramLevel, .normal)
        XCTAssertTrue(topApps.isEmpty)
        XCTAssertEqual(cpu, "—")
        XCTAssertEqual(disk, "—")
        XCTAssertEqual(diskUsed, 0)
        XCTAssertEqual(diskLevel, .normal)
        XCTAssertEqual(thermal, "—", "an unreadable thermal state is not 'Nominal'")
        XCTAssertEqual(thermalLevel, .normal)
        XCTAssertNil(fan)
    }

    func testTelemetryCriticalStorageIsRed() {
        let data = NativeWidgetData(diskFreeGigabytes: 20, diskTotalGigabytes: 1000)
        guard case let .systemTelemetry(_, _, _, _, _, _, _, diskLevel, _, _, _, _) =
            NativeWidgetModel.content(for: .systemTelemetry, data: data, at: Date()) else {
            return XCTFail("telemetry did not produce a telemetry card")
        }
        XCTAssertEqual(diskLevel, .critical, "2% free is past the 5% line")
    }

    // MARK: - Per-instance telemetry rows

    func testUnavailableRowsStayHiddenByDefault() {
        let available = TelemetryRow.availableRows(
            hasRAM: true, hasTopApps: false, hasCPU: true, hasDisk: true,
            hasNetwork: false, hasThermal: false, hasFan: false
        )
        XCTAssertEqual(
            TelemetryRow.visibleRows(configured: nil, available: available),
            [.ram, .cpu, .disk],
            "a fanless Mac must not carry a permanent fan row"
        )
    }

    func testConfiguredRowsCanHideFurtherButNeverReviveUnavailableOnes() {
        let available: Set<TelemetryRow> = [.ram, .cpu, .disk, .network]
        XCTAssertEqual(
            TelemetryRow.visibleRows(configured: [.cpu, .fan, .ram], available: available),
            [.ram, .cpu],
            "order follows the card, and an unavailable fan is dropped even when requested"
        )
        XCTAssertEqual(TelemetryRow.visibleRows(configured: [], available: available), [])
    }

    func testTelemetryRowsRoundTripOnTheInstanceWithoutANewStore() throws {
        var instance = WidgetInstance(kind: .systemTelemetry, sourceWidgetID: "SystemTelemetry.widget")
        instance.telemetryRows = [.ram, .cpu, .disk]
        instance.criticalAlertMinutes = 10
        let decoded = try JSONDecoder().decode(WidgetInstance.self, from: JSONEncoder().encode(instance))
        XCTAssertEqual(decoded.telemetryRows, [.ram, .cpu, .disk])
        XCTAssertEqual(decoded.criticalAlertMinutes, 10)
        var legacy = WidgetInstance(kind: .systemTelemetry, sourceWidgetID: "SystemTelemetry.widget")
        legacy.telemetryRows = nil
        let legacyDecoded = try JSONDecoder().decode(WidgetInstance.self, from: JSONEncoder().encode(legacy))
        XCTAssertNil(legacyDecoded.telemetryRows, "nil means all available rows")
        XCTAssertNil(legacyDecoded.criticalAlertMinutes, "alert is off by default")
    }

    // MARK: - Short history

    func testMinuteHistoryWrapsAndReplacesTheSameMinute() {
        var history = TelemetryMinuteHistory(capacity: 3)
        let minute: TimeInterval = 60
        history.record(0.2, at: Date(timeIntervalSince1970: 1 * minute + 5))
        history.record(0.9, at: Date(timeIntervalSince1970: 1 * minute + 40))
        XCTAssertEqual(history.count, 1, "two samples in one minute are one point")
        XCTAssertEqual(history.peak ?? -1, 0.9, accuracy: 0.0001)
        history.record(0.3, at: Date(timeIntervalSince1970: 2 * minute))
        history.record(0.4, at: Date(timeIntervalSince1970: 3 * minute))
        history.record(0.5, at: Date(timeIntervalSince1970: 4 * minute))
        XCTAssertEqual(history.count, 3)
        XCTAssertEqual(history.values, [0.3, 0.4, 0.5], "the oldest minute is overwritten")
        XCTAssertEqual(history.peak ?? -1, 0.5, accuracy: 0.0001)
    }

    func testHistoryStreakCountsOnlyConsecutiveMinutesAboveThreshold() {
        var history = TelemetryMinuteHistory(capacity: 60)
        let minute: TimeInterval = 60
        history.record(0.90, at: Date(timeIntervalSince1970: 1 * minute))
        history.record(0.92, at: Date(timeIntervalSince1970: 2 * minute))
        // Skip minute 3: the streak breaks even though the next sample is high again.
        history.record(0.91, at: Date(timeIntervalSince1970: 4 * minute))
        history.record(0.93, at: Date(timeIntervalSince1970: 5 * minute))
        XCTAssertEqual(history.highStreak(atOrAbove: TelemetryThresholds.ramWarning), 2)
        XCTAssertEqual(history.minutes(atOrAbove: TelemetryThresholds.ramWarning), 4)
        let caption = TelemetryHistorySummary.caption(history: [0.80, 0.90, 0.92]) ?? ""
        XCTAssertEqual(caption, "High for 2 min · peak 92%")
        XCTAssertEqual(TelemetryHistorySummary.caption(history: [0.70, 0.94]), "Peak 94% this hour")
        XCTAssertNil(TelemetryHistorySummary.caption(history: [0.94]))
    }

    // MARK: - Opt-in critical alert timing

    func testCriticalAlertFiresOnceAfterTheHoldDurationAndResetsOnRecovery() {
        var tracker = TelemetryCriticalAlertTracker(holdDuration: 300)
        let start = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(tracker.update(ramLevel: .critical, diskLevel: .normal, at: start), [])
        XCTAssertEqual(
            tracker.update(ramLevel: .critical, diskLevel: .normal, at: start.addingTimeInterval(299)), []
        )
        XCTAssertEqual(
            tracker.update(ramLevel: .critical, diskLevel: .normal, at: start.addingTimeInterval(300)), [.ram]
        )
        XCTAssertEqual(
            tracker.update(ramLevel: .critical, diskLevel: .normal, at: start.addingTimeInterval(420)), [],
            "the alert fires once, not every tick"
        )
        XCTAssertEqual(
            tracker.update(ramLevel: .warning, diskLevel: .normal, at: start.addingTimeInterval(480)), []
        )
        XCTAssertEqual(
            tracker.update(ramLevel: .critical, diskLevel: .normal, at: start.addingTimeInterval(600)), []
        )
        XCTAssertEqual(
            tracker.update(ramLevel: .critical, diskLevel: .normal, at: start.addingTimeInterval(900)), [.ram],
            "a fresh critical period fires again after the hold"
        )
    }

    func testCriticalAlertWatchesRAMAndDiskIndependently() {
        var tracker = TelemetryCriticalAlertTracker(holdDuration: 60)
        let start = Date(timeIntervalSince1970: 500)
        _ = tracker.update(ramLevel: .critical, diskLevel: .normal, at: start)
        XCTAssertEqual(
            tracker.update(ramLevel: .critical, diskLevel: .critical, at: start.addingTimeInterval(30)), [],
            "disk starts its own clock"
        )
        XCTAssertEqual(
            tracker.update(ramLevel: .critical, diskLevel: .critical, at: start.addingTimeInterval(60)), [.ram]
        )
        XCTAssertEqual(
            tracker.update(ramLevel: .critical, diskLevel: .critical, at: start.addingTimeInterval(90)), [.disk]
        )
    }
}
