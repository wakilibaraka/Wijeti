import CoreGraphics
import Foundation
import XCTest
@testable import WijetiCore

final class DepthModuleLayoutTests: XCTestCase {
    private func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        let inset = 0.5
        return a.insetBy(dx: inset, dy: inset).intersects(b.insetBy(dx: inset, dy: inset))
    }

    private func assertNonOverlapping(_ frames: [DepthModuleKind: CGRect], line: UInt = #line) {
        let kinds = DepthModuleKind.allCases
        for (index, a) in kinds.enumerated() {
            for b in kinds.dropFirst(index + 1) {
                let ra = frames[a]!
                let rb = frames[b]!
                XCTAssertFalse(
                    overlaps(ra, rb),
                    "\(a.title) \(ra) overlaps \(b.title) \(rb)",
                    line: line
                )
            }
        }
    }

    private func assertInside(_ frames: [DepthModuleKind: CGRect], width: CGFloat, height: CGFloat, line: UInt = #line) {
        for (kind, frame) in frames {
            XCTAssertGreaterThanOrEqual(frame.minX, -0.001, "\(kind.title) left the canvas", line: line)
            XCTAssertGreaterThanOrEqual(frame.minY, -0.001, "\(kind.title) left the canvas", line: line)
            XCTAssertLessThanOrEqual(frame.maxX, width + 0.001, "\(kind.title) ran off the right", line: line)
            XCTAssertLessThanOrEqual(frame.maxY, height + 0.001, "\(kind.title) ran off the bottom", line: line)
        }
    }

    // MARK: - Module defaults

    func testDefaultLayoutAvoidsCalendarClockOverlapAtDisplaySizes() {
        let sizes: [(CGFloat, CGFloat)] = [
            (1440, 900),
            (1728, 1117),
            (2560, 1440),
            (3440, 1440)
        ]
        let style = DepthClockStyle(fontSizeVw: 24, offsetYPercent: -8)
        for (width, height) in sizes {
            let canvas = NativeWidgetSize(width: width, height: height)
            let frames = DepthModuleLayout.defaultFrames(canvas: canvas, clockStyle: style)
            XCTAssertEqual(frames.count, DepthModuleKind.allCases.count)
            assertInside(frames, width: width, height: height)
            assertNonOverlapping(frames)
            let clock = frames[.clock]!
            let calendar = frames[.calendar]!
            XCTAssertFalse(overlaps(clock, calendar), "calendar overlaps clock on \(Int(width))x\(Int(height))")
            XCTAssertLessThan(calendar.minY, clock.maxY, "calendar should sit in the left column, not under the clock")
        }
    }

    func testDefaultModuleSwitchesHaveMusicOffAndOthersOn() {
        let settings = DepthCompanionSettings()
        XCTAssertTrue(settings.modules.clock)
        XCTAssertTrue(settings.modules.date)
        XCTAssertTrue(settings.modules.weather)
        XCTAssertTrue(settings.modules.battery)
        XCTAssertTrue(settings.modules.calendar)
        XCTAssertFalse(settings.modules.music)
        XCTAssertFalse(settings.musicDockLocked)
    }

    func testEnvWithoutMusicTurnsItOffInDecoder() throws {
        let decoded = try JSONDecoder().decode(DepthCompanionSettings.self, from: Data("{}".utf8))
        XCTAssertFalse(decoded.modules.music)
        let emptyModules = try JSONDecoder().decode(DepthCompanionSettings.self, from: Data(#"{"modules":{}}"#.utf8))
        XCTAssertFalse(emptyModules.modules.music)
        XCTAssertTrue(emptyModules.modules.clock)
        XCTAssertTrue(emptyModules.modules.date)
    }

    // MARK: - Old-setting migration

    func testLegacySwitchesMigrateIntoModuleSwitches() throws {
        let legacy = """
        {
          "showTopCenterPill": false,
          "showBatteryWidget": true,
          "showCalendarWidget": false,
          "showMusicDock": true,
          "musicDockTheme": "vinyl-turntable",
          "musicDockPinnedToReference": true,
          "musicDockCustomPosition": {"x": 0.72, "y": 0.81}
        }
        """
        let decoded = try JSONDecoder().decode(DepthCompanionSettings.self, from: Data(legacy.utf8))
        XCTAssertFalse(decoded.modules.date)
        XCTAssertFalse(decoded.modules.weather)
        XCTAssertTrue(decoded.modules.battery)
        XCTAssertFalse(decoded.modules.calendar)
        XCTAssertTrue(decoded.modules.clock)
        XCTAssertTrue(decoded.modules.music, "an existing user who turned music on keeps it on")
        XCTAssertEqual(decoded.musicDockTheme, .vinylTurntable)
        XCTAssertEqual(decoded.musicDockCustomPosition, CGPoint(x: 0.72, y: 0.81))
        // The old bottom-centre pin is not promoted into a lock; users can drag after upgrading.
        XCTAssertFalse(decoded.musicDockLocked)

        let encoded = try JSONEncoder().encode(decoded)
        let round = try JSONDecoder().decode(DepthCompanionSettings.self, from: encoded)
        XCTAssertEqual(round, decoded)
        XCTAssertEqual(round.modules.date, false)
        XCTAssertEqual(round.modules.weather, false)
    }

    func testMissingMusicKeyDefaultsOffButExplicitOnSurvives() throws {
        let missing = try JSONDecoder().decode(DepthCompanionSettings.self, from: Data(#"{"showBatteryWidget":false}"#.utf8))
        XCTAssertFalse(missing.modules.music)
        let explicit = try JSONDecoder().decode(DepthCompanionSettings.self, from: Data(#"{"showMusicDock":true}"#.utf8))
        XCTAssertTrue(explicit.modules.music)
    }

    // MARK: - Clock growth / manual override

    func testCalendarMovesToNearestFreeSlotWhenClockGrowsOrMoves() {
        let canvas = NativeWidgetSize(width: 1440, height: 900)
        let style = DepthClockStyle()
        let hugeClock = CGRect(x: 0, y: 0, width: 1200, height: 500)
        let frames = DepthModuleLayout.defaultFrames(canvas: canvas, clockStyle: style, clockFrame: hugeClock)
        XCTAssertEqual(frames[.clock], hugeClock)
        assertInside(frames, width: 1440, height: 900)
        assertNonOverlapping(frames)
        let calendar = frames[.calendar]!
        XCTAssertFalse(overlaps(calendar, hugeClock), "calendar must move out of the grown clock slot")
    }

    func testResolveSolvesDefaultsAroundClampedStoredClock() {
        let canvas = NativeWidgetSize(width: 1440, height: 900)
        let area = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let storedClock = WidgetGeometry(frame: CGRect(x: -200, y: -100, width: 1000, height: 400))
        let frames = DepthModuleLayout.resolve(
            canvas: canvas,
            clockStyle: DepthClockStyle(),
            stored: [.clock: storedClock]
        )
        let expectedClock = storedClock.clamped(
            to: area,
            minimumSize: DepthModuleLayout.minimumSize(for: .clock)
        ).frame
        XCTAssertEqual(frames[.clock], expectedClock)
        assertInside(frames, width: 1440, height: 900)
        assertNonOverlapping(frames)
        XCTAssertFalse(overlaps(frames[.calendar]!, expectedClock))
    }

    func testMusicMinimumHeightMatchesLiveCard() {
        XCTAssertEqual(DepthModuleLayout.minimumSize(for: .music).height, 112)
    }

    func testStoredManualFrameSurvivesResolveEvenWhenItOverlaps() {
        let canvas = NativeWidgetSize(width: 1440, height: 900)
        let clock = CGRect(x: 300, y: 100, width: 800, height: 300)
        let manualCalendar = CGRect(x: 320, y: 120, width: 168, height: 166)
        let stored: [DepthModuleKind: WidgetGeometry] = [
            .clock: WidgetGeometry(frame: clock),
            .calendar: WidgetGeometry(frame: manualCalendar)
        ]
        let frames = DepthModuleLayout.resolve(canvas: canvas, clockStyle: .default, stored: stored)
        XCTAssertEqual(frames[.clock], clock)
        XCTAssertEqual(frames[.calendar], manualCalendar, "a deliberate manual placement overrides the default solver")
        XCTAssertFalse(overlaps(frames[.music]!, frames[.clock]!))
        XCTAssertFalse(overlaps(frames[.battery]!, frames[.clock]!))
    }

    func testResolvedClockUsesStoredResizeAndMissingCalendarAvoidsIt() {
        let canvas = NativeWidgetSize(width: 1440, height: 900)
        let storedClock = CGRect(x: 0, y: 0, width: 1200, height: 500)
        let frames = DepthModuleLayout.resolve(
            canvas: canvas,
            clockStyle: .default,
            stored: [.clock: WidgetGeometry(frame: storedClock)]
        )
        XCTAssertEqual(frames[.clock], storedClock)
        XCTAssertFalse(overlaps(frames[.calendar]!, storedClock))
        assertInside(frames, width: 1440, height: 900)
    }

    func testSmallSceneModulesKeepTheirOwnReadableMinimum() {
        let canvas = NativeWidgetSize(width: 1440, height: 900)
        let dateFrame = CGRect(x: 28, y: 4, width: 72, height: 26)
        let resolved = DepthModuleLayout.resolve(
            canvas: canvas,
            clockStyle: .default,
            stored: [.date: WidgetGeometry(frame: dateFrame)]
        )
        XCTAssertEqual(resolved[.date]?.size, dateFrame.size,
                       "a stored Date frame must not grow to the generic 120x70 card minimum")
        let tiny = DepthModuleLayout.resolve(
            canvas: canvas,
            clockStyle: .default,
            stored: [.weather: WidgetGeometry(frame: CGRect(x: 10, y: 10, width: 8, height: 4))]
        )
        XCTAssertEqual(tiny[.weather]?.size, DepthModuleLayout.minimumSize(for: .weather))
    }

    func testReanchorKeepsSmallSceneModuleSize() {
        var document = WidgetLayoutDocument()
        let dateFrame = CGRect(x: 28, y: 78, width: 72, height: 26)
        document.set(
            WidgetGeometry(frame: dateFrame),
            for: DepthModuleKind.date.moduleID,
            display: "D",
            displayFrame: CGRect(x: 0, y: 0, width: 1440, height: 900)
        )
        document.reanchor(
            to: ["D": CGRect(x: 0, y: 0, width: 2560, height: 1440)],
            minimumSizes: [DepthModuleKind.date.moduleID: DepthModuleLayout.minimumSize(for: .date)]
        )
        let moved = document.geometry(for: DepthModuleKind.date.moduleID, display: "D")
        XCTAssertEqual(moved?.width, 72)
        XCTAssertEqual(moved?.height, 26)
    }

    func testModuleFramesPersistInSharedLayoutStoreByName() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-depth-modules-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = WidgetLayoutStore(url: url)
        let frame = CGRect(x: 420, y: 260, width: 520, height: 180)
        XCTAssertTrue(store.set(
            WidgetGeometry(frame: frame, isLocked: true),
            for: DepthModuleKind.music.moduleID,
            display: "DISPLAY-1",
            displayFrame: CGRect(x: 0, y: 0, width: 1440, height: 900)
        ))
        let reloaded = WidgetLayoutStore(url: url)
        let geometry = try XCTUnwrap(reloaded.geometry(for: DepthModuleKind.music.moduleID, display: "DISPLAY-1"))
        XCTAssertEqual(geometry.frame, frame)
        XCTAssertTrue(geometry.isLocked)
        XCTAssertEqual(DepthModuleKind.kind(forModuleID: DepthModuleKind.calendar.moduleID), .calendar)
    }
}
