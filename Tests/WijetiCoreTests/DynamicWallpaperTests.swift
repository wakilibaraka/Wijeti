import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import WijetiCore

// MARK: - Solar math

final class SolarCalculatorTests: XCTestCase {
    private let viterbo = (latitude: 42.42, longitude: 12.10)

    private func utc(_ string: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.date(from: string)!
    }

    /// At solar noon on the June solstice the sun stands at 90° − |latitude − declination|,
    /// which is 71.0° for Viterbo. Azimuth is due south (180°).
    func testSummerSolsticeSolarNoonAtViterbo() {
        let day = SolarCalculator.day(
            latitude: viterbo.latitude, longitude: viterbo.longitude,
            date: utc("2026-06-21T12:00:00Z"), timeZone: TimeZone(identifier: "Europe/Rome")!
        )
        let noon = SolarCalculator.position(
            latitude: viterbo.latitude, longitude: viterbo.longitude,
            date: day.solarNoon, timeZone: TimeZone(identifier: "Europe/Rome")!
        )
        XCTAssertEqual(noon.altitude, 71.0, accuracy: 0.6)
        XCTAssertEqual(noon.azimuth, 180, accuracy: 2.0)
    }

    /// June solstice solar noon is 13:13 in Rome; the old calculator was an hour off here.
    func testSolarNoonLocalClockAtViterbo() {
        let timeZone = TimeZone(identifier: "Europe/Rome")!
        let day = SolarCalculator.day(
            latitude: viterbo.latitude, longitude: viterbo.longitude,
            date: utc("2026-06-21T12:00:00Z"), timeZone: timeZone
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: day.solarNoon)
        XCTAssertEqual(parts.hour, 13)
        XCTAssertLessThanOrEqual(abs((parts.minute ?? 0) - 13), 4)
    }

    /// Sunrise is east and sunset west; both sit on the refracted horizon at their own instant.
    func testEquinoxSunriseAndSunsetDirections() throws {
        let timeZone = TimeZone(identifier: "Europe/Rome")!
        let day = SolarCalculator.day(
            latitude: viterbo.latitude, longitude: viterbo.longitude,
            date: utc("2026-03-20T12:00:00Z"), timeZone: timeZone
        )
        let sunrise = try XCTUnwrap(day.sunrise)
        let sunset = try XCTUnwrap(day.sunset)
        let rising = SolarCalculator.position(
            latitude: viterbo.latitude, longitude: viterbo.longitude,
            date: sunrise, timeZone: timeZone
        )
        let setting = SolarCalculator.position(
            latitude: viterbo.latitude, longitude: viterbo.longitude,
            date: sunset, timeZone: timeZone
        )
        XCTAssertEqual(rising.azimuth, 90, accuracy: 6)
        XCTAssertEqual(setting.azimuth, 270, accuracy: 6)
        XCTAssertEqual(rising.altitude, -0.83, accuracy: 1.2)
        XCTAssertEqual(setting.altitude, -0.83, accuracy: 1.2)
        XCTAssertLessThan(sunrise, day.solarNoon)
        XCTAssertLessThan(day.solarNoon, sunset)
    }

    func testDayCurveCoversTwentyFourHours() {
        let day = SolarCalculator.day(
            latitude: 51.5, longitude: -0.12,
            date: utc("2026-01-15T12:00:00Z"), timeZone: TimeZone(identifier: "Europe/London")!
        )
        XCTAssertEqual(day.samples.count, 145)
        XCTAssertEqual(day.samples.first?.altitude ?? 0, day.samples.first?.altitude ?? 0)
        let maximum = day.samples.map(\.altitude).max() ?? -90
        XCTAssertGreaterThan(maximum, 10)
    }

    func testPolarNightHasNoSunrise() {
        let day = SolarCalculator.day(
            latitude: 78.2, longitude: 15.6,
            date: utc("2026-12-21T12:00:00Z"), timeZone: TimeZone(identifier: "Europe/Oslo")!
        )
        XCTAssertNil(day.sunrise)
        XCTAssertNil(day.sunset)
        XCTAssertTrue(day.isPolarNight)
    }

    func testPolarDayHasNoSunrise() {
        let day = SolarCalculator.day(
            latitude: 78.2, longitude: 15.6,
            date: utc("2026-06-21T12:00:00Z"), timeZone: TimeZone(identifier: "Europe/Oslo")!
        )
        XCTAssertNil(day.sunrise)
        XCTAssertNil(day.sunset)
        XCTAssertFalse(day.isPolarNight)
        XCTAssertTrue(day.isPolarDay)
    }

    /// Southern-hemisphere noon puts the sun in the north, near azimuth 0/360.
    func testSouthernHemisphereNoonFacesNorth() {
        let day = SolarCalculator.day(
            latitude: -33.87, longitude: 151.21,
            date: utc("2026-01-15T02:00:00Z"), timeZone: TimeZone(identifier: "Australia/Sydney")!
        )
        let noon = SolarCalculator.position(
            latitude: -33.87, longitude: 151.21,
            date: day.solarNoon, timeZone: TimeZone(identifier: "Australia/Sydney")!
        )
        let northDistance = min(noon.azimuth, 360 - noon.azimuth)
        XCTAssertLessThan(northDistance, 3.0)
        XCTAssertGreaterThan(noon.altitude, 70)
    }

    func testAzimuthDistanceWrapsAcrossNorth() {
        let sample = SolarSample(timestamp: Date(), altitude: 10, azimuth: 359)
        XCTAssertEqual(SolarCalculator.distance(altitude: 10, azimuth: 1, to: sample), 2, accuracy: 0.001)
    }
}

// MARK: - Encoder

final class DynamicHeicEncoderTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-dynamic-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func image(named name: String, red: CGFloat, green: CGFloat, blue: CGFloat) throws -> URL {
        let width = 64
        let height = 40
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = context.makeImage()!
        let url = directory.appendingPathComponent("\(name).png")
        let destination = CGImageDestinationCreateWithURL(
            url as CFURL, "public.png" as CFString, 1, nil
        )!
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func appearancePack() throws -> DynamicWallpaperPack {
        DynamicWallpaperPack(
            name: "Appearance",
            mode: .appearance,
            frames: [
                DynamicFrame(filePath: try image(named: "light", red: 0.9, green: 0.9, blue: 0.8).path,
                             appearance: .light, isPrimaryLight: true),
                DynamicFrame(filePath: try image(named: "dark", red: 0.05, green: 0.06, blue: 0.1).path,
                             appearance: .dark, isPrimaryDark: true)
            ]
        )
    }

    func testAppearancePayloadAndReadback() throws {
        let pack = try appearancePack()
        let url = directory.appendingPathComponent("appearance.heic")
        try DynamicHeicEncoder.encode(pack: pack, to: url)

        let readback = try DynamicHeicEncoder.readMetadata(from: url)
        XCTAssertEqual(readback.key, "apr")
        XCTAssertEqual(readback.imageCount, 2)
        XCTAssertEqual(readback.propertyList["l"] as? Int, 0)
        XCTAssertEqual(readback.propertyList["d"] as? Int, 1)
    }

    func testTimePayloadAndReadback() throws {
        var pack = DynamicWallpaperPack(
            name: "Time",
            mode: .time,
            frames: [
                DynamicFrame(filePath: try image(named: "t0", red: 0.1, green: 0.1, blue: 0.2).path,
                             timeMinutes: 0, isPrimaryLight: true),
                DynamicFrame(filePath: try image(named: "t1", red: 0.3, green: 0.4, blue: 0.5).path,
                             timeMinutes: 720),
                DynamicFrame(filePath: try image(named: "t2", red: 0.0, green: 0.0, blue: 0.05).path,
                             timeMinutes: 1260, isPrimaryDark: true)
            ]
        )
        pack.normalizePrimaryFlags()
        let url = directory.appendingPathComponent("time.heic")
        try DynamicHeicEncoder.encode(pack: pack, to: url)

        let readback = try DynamicHeicEncoder.readMetadata(from: url)
        XCTAssertEqual(readback.key, "h24")
        XCTAssertEqual(readback.imageCount, 3)
        let sequence = try XCTUnwrap(readback.propertyList["ti"] as? [[String: Any]])
        XCTAssertEqual(sequence.count, 3)
        XCTAssertEqual(sequence.map { $0["i"] as? Int }, [0, 1, 2])
        XCTAssertEqual(sequence[1]["t"] as? Double ?? -1, 0.5, accuracy: 0.0001)
        XCTAssertEqual(sequence[2]["t"] as? Double ?? -1, 0.875, accuracy: 0.0001)
    }

    func testSolarPayloadAndReadback() throws {
        var pack = DynamicWallpaperPack(
            name: "Solar",
            mode: .solar,
            frames: [
                DynamicFrame(filePath: try image(named: "s0", red: 0.9, green: 0.4, blue: 0.1).path,
                             altitude: -12, azimuth: 92, isPrimaryLight: true),
                DynamicFrame(filePath: try image(named: "s1", red: 0.6, green: 0.7, blue: 0.9).path,
                             altitude: 20, azimuth: 130),
                DynamicFrame(filePath: try image(named: "s2", red: 0.4, green: 0.5, blue: 0.8).path,
                             altitude: 65, azimuth: 178),
                DynamicFrame(filePath: try image(named: "s3", red: 0.02, green: 0.03, blue: 0.08).path,
                             altitude: -20, azimuth: 300, isPrimaryDark: true)
            ]
        )
        pack.normalizePrimaryFlags()
        let url = directory.appendingPathComponent("solar.heic")
        try DynamicHeicEncoder.encode(pack: pack, to: url)

        let readback = try DynamicHeicEncoder.readMetadata(from: url)
        XCTAssertEqual(readback.key, "solar")
        XCTAssertEqual(readback.imageCount, 4)
        let sequence = try XCTUnwrap(readback.propertyList["si"] as? [[String: Any]])
        XCTAssertEqual(sequence.count, 4)
        XCTAssertEqual(sequence.map { $0["i"] as? Int }, [0, 1, 2, 3])
        XCTAssertEqual(sequence[1]["a"] as? Double ?? -99, 20, accuracy: 0.0001)
        XCTAssertEqual(sequence[2]["z"] as? Double ?? -99, 178, accuracy: 0.0001)
        let appearance = try XCTUnwrap(readback.propertyList["ap"] as? [String: Any])
        XCTAssertEqual(appearance["l"] as? Int, 0)
        XCTAssertEqual(appearance["d"] as? Int, 3)
    }

    /// The Base64 payload must be a real binary plist before any pixels are involved.
    func testMetadataPayloadIsBinaryPlist() throws {
        let payload = try DynamicHeicEncoder.metadataPayload(for: appearancePack())
        XCTAssertEqual(payload.key, "apr")
        let data = try XCTUnwrap(Data(base64Encoded: payload.base64))
        XCTAssertEqual(String(data: data.prefix(6), encoding: .ascii), "bplist")
    }

    func testEmptyPackThrows() {
        XCTAssertThrowsError(try DynamicHeicEncoder.metadataPayload(for: DynamicWallpaperPack()))
    }
}

// MARK: - Import (unpack an existing dynamic HEIC)

final class DynamicHeicImporterTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-import-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func image(named name: String) throws -> URL {
        let context = CGContext(
            data: nil, width: 48, height: 32, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: 0.4, green: 0.5, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 48, height: 32))
        let url = directory.appendingPathComponent("\(name).png")
        let destination = CGImageDestinationCreateWithURL(
            url as CFURL, "public.png" as CFString, 1, nil
        )!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    func testImportSolarPackRestoresAnglesAndPrimaries() throws {
        let pack = DynamicWallpaperPack(
            name: "Solar import",
            mode: .solar,
            frames: [
                DynamicFrame(filePath: try image(named: "a").path, altitude: -8, azimuth: 92,
                             isPrimaryLight: true),
                DynamicFrame(filePath: try image(named: "b").path, altitude: 31, azimuth: 150),
                DynamicFrame(filePath: try image(named: "c").path, altitude: 62, azimuth: 181,
                             isPrimaryDark: true)
            ]
        )
        let url = directory.appendingPathComponent("solar.heic")
        try DynamicHeicEncoder.encode(pack: pack, to: url)

        let imported = try DynamicHeicImporter.importPack(from: url, into: directory)
        XCTAssertEqual(imported.mode, .solar)
        XCTAssertEqual(imported.frames.count, 3)
        XCTAssertEqual(imported.frames[0].altitude ?? -99, -8, accuracy: 0.0001)
        XCTAssertEqual(imported.frames[1].azimuth ?? -99, 150, accuracy: 0.0001)
        XCTAssertEqual(imported.frames[2].altitude ?? -99, 62, accuracy: 0.0001)
        XCTAssertTrue(imported.frames[0].isPrimaryLight)
        XCTAssertTrue(imported.frames[2].isPrimaryDark)
        for frame in imported.frames {
            XCTAssertTrue(FileManager.default.fileExists(atPath: frame.filePath))
        }
    }

    func testImportTimePackRestoresClockStops() throws {
        let pack = DynamicWallpaperPack(
            mode: .time,
            frames: [
                DynamicFrame(filePath: try image(named: "midnight").path, timeMinutes: 0,
                             isPrimaryLight: true),
                DynamicFrame(filePath: try image(named: "noon").path, timeMinutes: 720),
                DynamicFrame(filePath: try image(named: "evening").path, timeMinutes: 1260,
                             isPrimaryDark: true)
            ]
        )
        let url = directory.appendingPathComponent("time.heic")
        try DynamicHeicEncoder.encode(pack: pack, to: url)

        let imported = try DynamicHeicImporter.importPack(from: url, into: directory)
        XCTAssertEqual(imported.mode, .time)
        XCTAssertEqual(imported.frames.map(\.timeMinutes), [0, 720, 1260])
    }

    func testImportRejectsStillImage() throws {
        let still = try image(named: "still")
        XCTAssertThrowsError(try DynamicHeicImporter.importPack(from: still))
    }
}

// MARK: - Scheduler

final class DynamicWallpaperSchedulerTests: XCTestCase {
    private func pack(mode: DynamicWallpaperMode) -> DynamicWallpaperPack {
        DynamicWallpaperPack(
            mode: mode,
            frames: [
                DynamicFrame(filePath: "/tmp/a", altitude: -10, azimuth: 90,
                             timeMinutes: 0, appearance: .light,
                             isPrimaryLight: true),
                DynamicFrame(filePath: "/tmp/b", altitude: 20, azimuth: 140,
                             timeMinutes: 480, appearance: .dark),
                DynamicFrame(filePath: "/tmp/c", altitude: 60, azimuth: 180,
                             timeMinutes: 720),
                DynamicFrame(filePath: "/tmp/d", altitude: -5, azimuth: 280,
                             timeMinutes: 1140, appearance: .dark,
                             isPrimaryDark: true)
            ],
            latitude: 42.42,
            longitude: 12.10
        )
    }

    private func date(hour: Int, minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        return calendar.date(from: DateComponents(
            year: 2026, month: 6, day: 21, hour: hour, minute: minute
        ))!
    }

    func testNearestSolarFrameUsesAltitudeAndAzimuth() {
        let index = DynamicWallpaperScheduler.solarFrameIndex(
            in: pack(mode: .solar), altitude: 55, azimuth: 175
        )
        XCTAssertEqual(index, 2)
    }

    func testSolarFrameMatchesSunAtDate() {
        let pack = pack(mode: .solar)
        let index = DynamicWallpaperScheduler.frameIndex(
            in: pack, at: date(hour: 13, minute: 13),
            timeZone: TimeZone(identifier: "Europe/Rome")!
        )
        XCTAssertEqual(index, 2, "solar noon should pick the high-noon frame")
    }

    func testTimeFrameUsesLastStopThatPassed() {
        let pack = pack(mode: .time)
        XCTAssertEqual(DynamicWallpaperScheduler.timeFrameIndex(in: pack, minutes: 0), 0)
        XCTAssertEqual(DynamicWallpaperScheduler.timeFrameIndex(in: pack, minutes: 500), 1)
        XCTAssertEqual(DynamicWallpaperScheduler.timeFrameIndex(in: pack, minutes: 1200), 3)
        // Before the first stop of the day the last stop carries over.
        XCTAssertEqual(DynamicWallpaperScheduler.timeFrameIndex(in: pack, minutes: 1439), 3)
        XCTAssertEqual(DynamicWallpaperScheduler.timeFrameIndex(in: pack, minutes: 1), 0)
    }

    func testAppearanceSwitchesWithSystemAppearance() {
        let pack = pack(mode: .appearance)
        XCTAssertEqual(DynamicWallpaperScheduler.frameIndex(in: pack, at: date(hour: 12), isDark: false), 0)
        XCTAssertEqual(DynamicWallpaperScheduler.frameIndex(in: pack, at: date(hour: 12), isDark: true), 3)
    }

    func testSolarWithoutCoordinatesSelectsNothing() {
        var empty = pack(mode: .solar)
        empty.latitude = nil
        empty.longitude = nil
        XCTAssertNil(DynamicWallpaperScheduler.frameIndex(in: empty, at: date(hour: 12)))
    }

    func testPrimaryFlagsSurviveDeletionNormalization() {
        var pack = pack(mode: .solar)
        pack.frames.removeFirst()
        pack.normalizePrimaryFlags()
        XCTAssertEqual(pack.frames.filter(\.isPrimaryLight).count, 1)
        XCTAssertEqual(pack.frames.filter(\.isPrimaryDark).count, 1)
        XCTAssertTrue(pack.frames[0].isPrimaryLight)
        XCTAssertTrue(pack.frames[pack.frames.count - 1].isPrimaryDark)
    }

    func testValidationRejectsIncompletePacks() {
        XCTAssertNotNil(DynamicWallpaperPack(mode: .appearance, frames: [
            DynamicFrame(filePath: "/tmp/a", appearance: .light, isPrimaryLight: true)
        ]).validationIssue)
        XCTAssertNil(DynamicWallpaperPack(mode: .appearance, frames: [
            DynamicFrame(filePath: "/tmp/a", appearance: .light, isPrimaryLight: true),
            DynamicFrame(filePath: "/tmp/b", appearance: .dark, isPrimaryDark: true)
        ]).validationIssue)
    }

    func testNonFiniteAndHugeAzimuthAndFractionDoNotCrashOrHang() {
        var solar = DynamicWallpaperPack(mode: .solar, frames: [
            DynamicFrame(filePath: "/tmp/a"),
            DynamicFrame(filePath: "/tmp/b"),
        ])
        let solarPlist: [String: Any] = [
            "si": [
                ["i": 0 as Any, "a": 10.0, "z": 1e20] as [String: Any],
                ["i": 1 as Any, "a": Double.nan, "z": Double.infinity] as [String: Any],
            ]
        ]
        DynamicHeicImporter.applyMetadata(solarPlist, mode: .solar, to: &solar)
        XCTAssertEqual(solar.frames[0].altitude, 10.0)
        XCTAssertNil(solar.frames[1].altitude)
        XCTAssertNil(solar.frames[1].azimuth)
        XCTAssertEqual(DynamicWallpaperScheduler.solarFrameIndex(in: solar, altitude: 10.0, azimuth: 1e20), 0)
        XCTAssertNil(DynamicWallpaperScheduler.solarFrameIndex(in: solar, altitude: .nan, azimuth: 0))

        let sample = SolarSample(timestamp: Date(), altitude: 10, azimuth: 1e20)
        XCTAssertTrue(SolarCalculator.distance(altitude: 10, azimuth: -1e20, to: sample).isFinite)
        XCTAssertEqual(SolarCalculator.distance(altitude: .infinity, azimuth: 0, to: sample), .infinity)

        var timePack = DynamicWallpaperPack(mode: .time, frames: [
            DynamicFrame(filePath: "/tmp/a"),
            DynamicFrame(filePath: "/tmp/b"),
            DynamicFrame(filePath: "/tmp/c"),
        ])
        let timePlist: [String: Any] = [
            "ti": [
                ["i": 0 as Any, "t": Double.nan] as [String: Any],
                ["i": 1 as Any, "t": Double.infinity] as [String: Any],
                ["i": 2 as Any, "t": 1e20] as [String: Any],
            ]
        ]
        DynamicHeicImporter.applyMetadata(timePlist, mode: .time, to: &timePack)
        XCTAssertNil(timePack.frames[0].timeMinutes)
        XCTAssertNil(timePack.frames[1].timeMinutes)
        XCTAssertEqual(timePack.frames[2].timeMinutes, 1439)
    }

    func testNegativeLongitudeNoonStaysOnSameDayAndNonPositiveSampleIntervalTerminates() {
        let la = TimeZone(identifier: "America/Los_Angeles")!
        let date = ISO8601DateFormatter().date(from: "2026-06-21T23:30:00-07:00")!
        let day = SolarCalculator.day(
            latitude: 37.77,
            longitude: -122.42,
            date: date,
            timeZone: la,
            sampleInterval: 0
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = la
        let noonParts = calendar.dateComponents([.day, .hour], from: day.solarNoon)
        XCTAssertEqual(noonParts.day, 21)
        XCTAssertTrue((12...14).contains(noonParts.hour ?? -1))
        XCTAssertFalse(day.samples.isEmpty)
    }
}
