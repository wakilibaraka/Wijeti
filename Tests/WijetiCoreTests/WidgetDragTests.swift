import CoreGraphics
import XCTest
@testable import WijetiCore

/// The modifier-drag path: conversion between the editor's top-left geometry and the Cocoa
/// rectangles the desktop windows and the bridge use, plus the move itself.
final class WidgetDragTests: XCTestCase {
    // A 1710 × 1112 display whose work area starts 0 pt in and ends 24 pt above the bottom.
    let screen = CGRect(x: 0, y: 0, width: 1710, height: 1112)
    let area = CGRect(x: 0, y: 46, width: 1710, height: 1041)

    func testCocoaFrameAndGeometryRoundTrip() {
        let geometry = WidgetGeometry(
            frame: CGRect(x: 120, y: 240, width: 300, height: 180),
            anchor: .bottomRight, contentScale: 1.25, isLocked: false, zIndex: 3
        )
        let cocoa = WidgetDrag.cocoaFrame(for: geometry, in: area)
        XCTAssertEqual(cocoa, CGRect(x: 120, y: area.maxY - 240 - 180, width: 300, height: 180))

        let back = WidgetDrag.geometry(for: cocoa, copying: geometry, in: area)
        XCTAssertEqual(back.frame, geometry.frame)
        XCTAssertEqual(back.anchor, .bottomRight)
        XCTAssertEqual(back.contentScale, 1.25)
        XCTAssertEqual(back.zIndex, 3)
    }

    func testDraggingDownMovesTheGeometryDownTheScreen() {
        let start = CGRect(x: 100, y: 700, width: 200, height: 100)
        let moved = WidgetDrag.moved(start, from: CGPoint(x: 150, y: 750),
                                     to: CGPoint(x: 150, y: 650), in: area)
        // Cocoa y grows upwards, the stored y grows downwards: moving the pointer down must
        // increase the stored offset from the top of the work area.
        XCTAssertLessThan(moved.minY, start.minY)
        let geometry = WidgetDrag.geometry(for: moved, copying: WidgetGeometry(frame: start), in: area)
        XCTAssertGreaterThan(geometry.y, area.maxY - start.maxY)
    }

    func testDragStaysInsideTheWorkArea() {
        let start = CGRect(x: 100, y: 700, width: 200, height: 100)
        let moved = WidgetDrag.moved(start, from: .zero, to: CGPoint(x: -2000, y: 5000), in: area)
        XCTAssertEqual(moved, CGRect(x: area.minX, y: area.maxY - 100, width: 200, height: 100))
    }

    func testOptionGridRoundsTheOrigin() {
        var snap = WidgetSnapEngine()
        snap.gridSize = 8
        snap.snapsToCenter = false
        let start = CGRect(x: 303, y: 613, width: 200, height: 100)
        let moved = WidgetDrag.moved(start, from: .zero, to: CGPoint(x: 3, y: -2), in: area, snap: snap)
        XCTAssertEqual(moved.minX.truncatingRemainder(dividingBy: 8), 0, accuracy: 0.001)
        XCTAssertEqual(moved.minY.truncatingRemainder(dividingBy: 8), 0, accuracy: 0.001)
    }

    func testCommandStartsTheDragAndOptionAloneDoesNot() {
        XCTAssertTrue(WidgetDragPolicy.starts(command: true))
        XCTAssertFalse(WidgetDragPolicy.starts(command: false))
        XCTAssertTrue(WidgetDragPolicy.moves(locked: false, command: true, option: false))
        XCTAssertFalse(WidgetDragPolicy.moves(locked: false, command: false, option: true))
    }

    func testALockedWidgetNeedsCommandOption() {
        XCTAssertFalse(WidgetDragPolicy.moves(locked: true, command: true, option: false),
                       "a plain ⌘-drag must not defeat the lock")
        XCTAssertTrue(WidgetDragPolicy.moves(locked: true, command: true, option: true),
                      "⌘⌥ is the deliberate gesture the editor already documents")
        XCTAssertFalse(WidgetDragPolicy.moves(locked: true, command: false, option: true))
    }

    func testOptionIsTheGrid() {
        XCTAssertTrue(WidgetDragPolicy.usesGrid(option: true))
        XCTAssertFalse(WidgetDragPolicy.usesGrid(option: false))
    }

    func testSmallestCardUnderThePointerWins() {
        let frames = [
            (id: "big", rect: CGRect(x: 0, y: 0, width: 600, height: 600)),
            (id: "small", rect: CGRect(x: 100, y: 100, width: 120, height: 70)),
        ]
        XCTAssertEqual(WidgetDrag.hit(frames, at: CGPoint(x: 150, y: 130)), "small")
        XCTAssertEqual(WidgetDrag.hit(frames, at: CGPoint(x: 400, y: 400)), "big")
        XCTAssertNil(WidgetDrag.hit(frames, at: CGPoint(x: 900, y: 900)))
    }
}
