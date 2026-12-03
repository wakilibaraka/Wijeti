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
}
