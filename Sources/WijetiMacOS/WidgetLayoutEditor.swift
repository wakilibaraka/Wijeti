import AppKit
import SwiftUI
import WijetiCore

/// One interactive overlay per display, alive only while Edit Desktop Layout is on.
///
/// Native cards and imported web widgets share the same editor: the coordinator supplies a
/// frame for each visible widget, the overlay draws the selection, handles, guides and toolbar,
/// and reports the resulting geometry back. Nothing here knows how the widget is rendered.
@MainActor
public final class WidgetLayoutEditorController {
    public struct Item: Equatable {
        public var id: String
        public var title: String
        public var frame: CGRect
        public var defaultFrame: CGRect
        public var geometry: WidgetGeometry
        public var isWeb: Bool
        /// The smallest size this item may be dragged or nudged to. Ordinary cards use the
        /// generic minimum; the smaller scene modules use their own readable minimum.
        public var minimumSize: CGSize

        public init(id: String, title: String, frame: CGRect, defaultFrame: CGRect,
                    geometry: WidgetGeometry, isWeb: Bool,
                    minimumSize: CGSize = WidgetGeometry.minimumSize) {
            self.id = id
            self.title = title
            self.frame = frame
            self.defaultFrame = defaultFrame
            self.geometry = geometry
            self.isWeb = isWeb
            self.minimumSize = minimumSize
        }
    }

    public var onSelection: ((String) -> Void)?
    public var onChange: ((String, WidgetGeometry) -> Void)?
    public var onHide: ((String) -> Void)?
    public var onExit: (() -> Void)?

    private let displayUUID: String
    private let window: WidgetLayoutEditorWindow
    private let overlay: WidgetLayoutEditorView
    public private(set) var isVisible = false

    public init(displayUUID: String, workArea: CGRect) {
        self.displayUUID = displayUUID
        window = WidgetLayoutEditorWindow(contentRect: workArea)
        overlay = WidgetLayoutEditorView(frame: CGRect(origin: .zero, size: workArea.size))
        window.contentView = overlay
        overlay.onSelection = { [weak self] id in self?.onSelection?(id) }
        overlay.onChange = { [weak self] id, geometry in self?.onChange?(id, geometry) }
        overlay.onHide = { [weak self] id in self?.onHide?(id) }
        overlay.onExit = { [weak self] in self?.onExit?() }
    }

    public func show(items: [Item], selected: String? = nil, externalSnapFrames: [CGRect] = []) {
        overlay.items = items
        overlay.externalSnapFrames = externalSnapFrames
        overlay.selectedID = selected ?? overlay.selectedID.flatMap { id in
            items.contains { $0.id == id } ? id : nil
        } ?? items.first?.id
        isVisible = true
        window.setFrame(CGRect(origin: window.frame.origin, size: overlay.bounds.size), display: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(overlay)
        overlay.needsDisplay = true
    }

    public func hide() {
        isVisible = false
        window.orderOut(nil)
    }

    public var currentSelection: String? { overlay.selectedID }

    public func select(id: String?) {
        guard id == nil || overlay.items.contains(where: { $0.id == id }) else { return }
        overlay.selectedID = id
        overlay.needsDisplay = true
    }

    public func refresh(items: [Item], externalSnapFrames: [CGRect] = []) {
        guard isVisible else { return }
        overlay.items = items
        overlay.externalSnapFrames = externalSnapFrames
        overlay.needsDisplay = true
    }

    var windowNumber: Int { window.windowNumber }
    var windowLevel: NSWindow.Level { window.level }
    var undoCount: Int { overlay.undoCount }

    func setItemsForTesting(_ items: [Item], selected: String? = nil) {
        overlay.items = items
        overlay.selectedID = selected ?? items.first?.id
    }

    func sendMouseDownForTesting(_ event: NSEvent) { overlay.mouseDown(with: event) }
    func sendMouseDraggedForTesting(_ event: NSEvent) { overlay.mouseDragged(with: event) }
    func sendMouseUpForTesting(_ event: NSEvent) { overlay.mouseUp(with: event) }
}

private final class WidgetLayoutEditorWindow: NSWindow {
    init(contentRect: CGRect) {
        super.init(contentRect: contentRect, styleMask: .borderless, backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        // Keep Edit Mode outlines strictly below normal app windows so they never float over Safari/Xcode/etc.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.normalWindow)) - 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isMovable = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class WidgetLayoutEditorView: NSView {
    enum Handle: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

        var movesLeft: Bool { self == .topLeft || self == .left || self == .bottomLeft }
        var movesRight: Bool { self == .topRight || self == .right || self == .bottomRight }
        var movesTop: Bool { self == .topLeft || self == .top || self == .topRight }
        var movesBottom: Bool { self == .bottomLeft || self == .bottom || self == .bottomRight }
        var isCorner: Bool { [.topLeft, .topRight, .bottomLeft, .bottomRight].contains(self) }
    }

    enum Drag {
        case move(start: CGRect, origin: CGPoint)
        case resize(handle: Handle, start: CGRect, startScale: Double, origin: CGPoint)
    }

    struct UndoEntry {
        var id: String
        var before: WidgetGeometry
        var after: WidgetGeometry
    }

    var items: [WidgetLayoutEditorController.Item] = [] {
        didSet { needsDisplay = true }
    }
    var externalSnapFrames: [CGRect] = [] {
        didSet { needsDisplay = true }
    }
    var onSelection: ((String) -> Void)?
    var selectedID: String? {
        didSet {
            needsDisplay = true
            if let selectedID, selectedID != oldValue { onSelection?(selectedID) }
        }
    }
    var onChange: ((String, WidgetGeometry) -> Void)?
    var onHide: ((String) -> Void)?
    var onExit: (() -> Void)?

    private var drag: Drag?
    private var geometryBeforeDrag: WidgetGeometry?
    private var guides: [SnapGuide] = []
    private var undoStack: [UndoEntry] = []
    var undoCount: Int { undoStack.count }
    private var redoStack: [UndoEntry] = []
    private var toolbarButtons: [(rect: CGRect, action: ToolbarAction)] = []
    private let engine = WidgetSnapEngine()
    /// The card under the pointer, so the editor can say "click to edit" before a click.
    private var hoveredItemID: String?
    /// The toolbar button under the pointer, whose name is drawn under the pill.
    private var hoveredButton: Int?
    /// Where the card started this drag: the blueprint draws it as a ghost so the move is legible.
    private var dragStartFrame: CGRect?
    private var tracking: NSTrackingArea?

    private enum ToolbarAction {
        case lock, scaleDown, scaleReset, scaleUp, forward, backward, resetSize, hide
    }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(bounds)

        // Every card gets a quiet outline so the editable set is legible before selection.
        for item in items where item.id != selectedID {
            let path = NSBezierPath(roundedRect: item.frame.insetBy(dx: -1, dy: -1), xRadius: 12, yRadius: 12)
            NSColor.white.withAlphaComponent(0.16).setStroke()
            path.lineWidth = 1
            path.stroke()
        }

        // Hover: a card that can be picked up says so, quietly and only while pointed at.
        if let hovered = items.first(where: { $0.id == hoveredItemID }), hovered.id != selectedID {
            let path = NSBezierPath(
                roundedRect: hovered.frame.insetBy(dx: -3, dy: -3), xRadius: 13, yRadius: 13
            )
            NSColor.white.withAlphaComponent(0.5).setStroke()
            path.lineWidth = 1.5
            path.stroke()
            drawLabel(
                hovered.title,
                at: CGPoint(x: hovered.frame.minX, y: max(2, hovered.frame.minY - 22)),
                background: NSColor.black.withAlphaComponent(0.6)
            )
        }

        for guide in guides {
            let path = NSBezierPath()
            switch guide.orientation {
            case .vertical:
                path.move(to: CGPoint(x: guide.position, y: guide.start))
                path.line(to: CGPoint(x: guide.position, y: guide.end))
            case .horizontal:
                path.move(to: CGPoint(x: guide.start, y: guide.position))
                path.line(to: CGPoint(x: guide.end, y: guide.position))
            }
            NSColor.systemCyan.withAlphaComponent(0.9).setStroke()
            path.lineWidth = 1
            path.stroke()
        }

        guard let item = selectedItem else { return }
        let selection = NSBezierPath(roundedRect: item.frame, xRadius: 12, yRadius: 12)
        NSColor.controlAccentColor.setStroke()
        selection.lineWidth = 2
        selection.stroke()

        drawHandles(for: item.frame)
        drawToolbar(for: item)
        drawMetrics(for: item)
        if drag != nil { drawBlueprint(for: item) }
    }

    /// While a card is being moved or resized: where it started, the axes it is aligned to, and how
    /// far it is from each edge. The point is that a drag explains itself instead of leaving the
    /// user to eyeball four numbers in a pill.
    private func drawBlueprint(for item: WidgetLayoutEditorController.Item) {
        let ghost = dragStartFrame ?? item.frame

        // The original position, dashed: what changed is the distance between the two rectangles.
        let ghostPath = NSBezierPath(roundedRect: ghost, xRadius: 12, yRadius: 12)
        ghostPath.setLineDash([5, 4], count: 2, phase: 0)
        NSColor.white.withAlphaComponent(0.35).setStroke()
        ghostPath.lineWidth = 1
        ghostPath.stroke()

        // Full-span axes through the card's centre.
        let axes = NSBezierPath()
        axes.move(to: CGPoint(x: item.frame.midX, y: 0))
        axes.line(to: CGPoint(x: item.frame.midX, y: bounds.maxY))
        axes.move(to: CGPoint(x: 0, y: item.frame.midY))
        axes.line(to: CGPoint(x: bounds.maxX, y: item.frame.midY))
        NSColor.systemCyan.withAlphaComponent(0.28).setStroke()
        axes.lineWidth = 1
        axes.stroke()

        let distances = [
            "\(Int(item.frame.minX.rounded()))",
            "\(Int((bounds.maxX - item.frame.maxX).rounded()))",
            "\(Int(item.frame.minY.rounded()))",
            "\(Int((bounds.maxY - item.frame.maxY).rounded()))",
        ]
        let points = [
            CGPoint(x: item.frame.minX + 4, y: item.frame.midY - 9),
            CGPoint(x: item.frame.maxX - 34, y: item.frame.midY - 9),
            CGPoint(x: item.frame.midX - 12, y: item.frame.minY + 4),
            CGPoint(x: item.frame.midX - 12, y: item.frame.maxY - 24),
        ]
        for (text, point) in zip(distances, points) {
            drawLabel(text, at: point, background: NSColor.systemCyan.withAlphaComponent(0.85))
        }
    }

    /// A small rounded label. Used for hover titles, the toolbar's name and the blueprint's
    /// distances, so every piece of copy in the overlay is drawn the same way.
    private func drawLabel(_ text: String, at point: CGPoint, background: NSColor) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        let rect = CGRect(
            x: min(max(point.x, 2), bounds.maxX - size.width - 18),
            y: point.y,
            width: size.width + 12,
            height: 18
        )
        let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
        background.setFill()
        path.fill()
        (text as NSString).draw(at: CGPoint(x: rect.minX + 6, y: rect.minY + 3.5),
                                withAttributes: attributes)
    }

    private func drawHandles(for frame: CGRect) {
        for handle in Handle.allCases {
            let rect = handleRect(handle, in: frame)
            let path = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
            NSColor.windowBackgroundColor.setFill()
            path.fill()
            NSColor.controlAccentColor.setStroke()
            path.lineWidth = 1.5
            path.stroke()
        }
    }

    private func drawToolbar(for item: WidgetLayoutEditorController.Item) {
        toolbarButtons = toolbarLayout(for: item.frame)
        guard !toolbarButtons.isEmpty else { return }
        let bounds = toolbarButtons.reduce(CGRect.null) { $0.union($1.rect) }.insetBy(dx: -8, dy: -6)
        let background = NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10)
        NSColor.windowBackgroundColor.withAlphaComponent(0.94).setFill()
        background.fill()
        NSColor.separatorColor.setStroke()
        background.lineWidth = 1
        background.stroke()

        // The selected card's name above the pill: eight unlabelled glyphs are a puzzle, and the
        // card they act on is the one thing the pill cannot otherwise say.
        drawLabel(item.title, at: CGPoint(x: bounds.minX, y: bounds.minY - 20),
                  background: NSColor.black.withAlphaComponent(0.7))

        for button in toolbarButtons {
            let symbol = toolbarSymbol(button.action)
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
                let size = NSSize(width: 14, height: 14)
                image.draw(in: CGRect(
                    x: button.rect.midX - size.width / 2,
                    y: button.rect.midY - size.height / 2,
                    width: size.width, height: size.height
                ))
            }
            if button.action == .lock, item.geometry.isLocked {
                NSColor.controlAccentColor.setFill()
                NSBezierPath(ovalIn: CGRect(x: button.rect.minX + 2, y: button.rect.minY + 2,
                                            width: 4, height: 4)).fill()
            }
        }

        // Hovering a glyph names it, so the pill teaches itself instead of needing a legend.
        if let hoveredButton, toolbarButtons.indices.contains(hoveredButton) {
            let button = toolbarButtons[hoveredButton]
            drawLabel(
                toolbarTitle(button.action),
                at: CGPoint(x: button.rect.midX - 24, y: bounds.maxY + 6),
                background: NSColor.black.withAlphaComponent(0.78)
            )
        }
    }

    private func toolbarTitle(_ action: ToolbarAction) -> String {
        switch action {
        case .lock: return "Lock"
        case .scaleDown: return "Smaller"
        case .scaleReset: return "Actual size"
        case .scaleUp: return "Larger"
        case .forward: return "Bring forward"
        case .backward: return "Send back"
        case .resetSize: return "Reset size"
        case .hide: return "Hide"
        }
    }

    private func drawMetrics(for item: WidgetLayoutEditorController.Item) {
        let text = "\(Int(item.frame.width.rounded())) × \(Int(item.frame.height.rounded()))"
            + "   (\(Int(item.frame.minX.rounded())), \(Int(item.frame.minY.rounded())))"
            + (item.geometry.contentScale == 1 ? "" : String(format: "   %.0f%%", item.geometry.contentScale * 100))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        let pill = CGRect(x: item.frame.minX, y: min(item.frame.maxY + 8, bounds.maxY - 22),
                          width: size.width + 14, height: 20)
        let path = NSBezierPath(roundedRect: pill, xRadius: 6, yRadius: 6)
        NSColor.black.withAlphaComponent(0.72).setFill()
        path.fill()
        (text as NSString).draw(at: CGPoint(x: pill.minX + 7, y: pill.minY + 4), withAttributes: attributes)
    }

    private func toolbarLayout(for frame: CGRect) -> [(rect: CGRect, action: ToolbarAction)] {
        let actions: [ToolbarAction] = [
            .lock, .scaleDown, .scaleReset, .scaleUp, .forward, .backward, .resetSize, .hide,
        ]
        let button = CGFloat(26)
        let gap = CGFloat(2)
        let width = CGFloat(actions.count) * button + CGFloat(actions.count - 1) * gap
        let x = min(max(frame.minX, 8), bounds.maxX - width - 8)
        let y = frame.minY > 40 ? frame.minY - button - 10 : frame.maxY + 10
        return actions.enumerated().map { index, action in
            (CGRect(x: x + CGFloat(index) * (button + gap), y: y, width: button, height: button), action)
        }
    }

    private func toolbarSymbol(_ action: ToolbarAction) -> String {
        switch action {
        case .lock: return "lock"
        case .scaleDown: return "minus.magnifyingglass"
        case .scaleReset: return "1.magnifyingglass"
        case .scaleUp: return "plus.magnifyingglass"
        case .forward: return "square.2.layers.3d.top.filled"
        case .backward: return "square.2.layers.3d.bottom.filled"
        case .resetSize: return "arrow.counterclockwise"
        case .hide: return "eye.slash"
        }
    }

    // MARK: - Hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    /// Names what is under the pointer and changes the cursor: a card is open-hand (pickable), a
    /// handle is a crosshair (resizable), a glyph is a pointing hand (clickable).
    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let itemID = item(at: point)?.id
        let button = toolbarButtons.firstIndex { $0.rect.contains(point) }
        let onHandle = selectedItem.map { item in
            Handle.allCases.contains { handleRect($0, in: item.frame).contains(point) }
        } ?? false

        if itemID != hoveredItemID || button != hoveredButton {
            hoveredItemID = itemID
            hoveredButton = button
            needsDisplay = true
        }

        if onHandle {
            NSCursor.crosshair.set()
        } else if itemID != nil {
            NSCursor.openHand.set()
        } else if button != nil {
            NSCursor.pointingHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        hoveredItemID = nil
        hoveredButton = nil
        NSCursor.arrow.set()
        needsDisplay = true
    }

    // MARK: - Hit testing

    private var selectedItem: WidgetLayoutEditorController.Item? {
        guard let selectedID else { return nil }
        return items.first { $0.id == selectedID }
    }

    private func handleRect(_ handle: Handle, in frame: CGRect) -> CGRect {
        let size = CGFloat(10)
        let point: CGPoint
        switch handle {
        case .topLeft: point = CGPoint(x: frame.minX, y: frame.minY)
        case .top: point = CGPoint(x: frame.midX, y: frame.minY)
        case .topRight: point = CGPoint(x: frame.maxX, y: frame.minY)
        case .right: point = CGPoint(x: frame.maxX, y: frame.midY)
        case .bottomRight: point = CGPoint(x: frame.maxX, y: frame.maxY)
        case .bottom: point = CGPoint(x: frame.midX, y: frame.maxY)
        case .bottomLeft: point = CGPoint(x: frame.minX, y: frame.maxY)
        case .left: point = CGPoint(x: frame.minX, y: frame.midY)
        }
        return CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size)
    }

    private func item(at point: CGPoint) -> WidgetLayoutEditorController.Item? {
        items.sorted { $0.geometry.zIndex > $1.geometry.zIndex }
            .first { $0.frame.insetBy(dx: -2, dy: -2).contains(point) }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        window?.makeFirstResponder(self)

        if let button = toolbarButtons.first(where: { $0.rect.contains(point) }) {
            perform(button.action)
            return
        }

        guard let item = item(at: point) else {
            selectedID = nil
            needsDisplay = true
            if event.clickCount == 2 {
                onExit?()
            }
            return
        }
        selectedID = item.id
        // ⌘ (or ⌘⌥) is an explicit override: it bypasses a locked card without unlocking it,
        // so a locked widget can still be moved deliberately.
        let bypassLock = event.modifierFlags.contains(.command)
        guard !item.geometry.isLocked || bypassLock else { needsDisplay = true; return }
        geometryBeforeDrag = item.geometry

        if let handle = Handle.allCases.first(where: { handleRect($0, in: item.frame).contains(point) }) {
            drag = .resize(handle: handle, start: item.frame,
                           startScale: item.geometry.contentScale, origin: point)
        } else {
            drag = .move(start: item.frame, origin: point)
        }
        dragStartFrame = item.frame
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag, var item = selectedItem else { return }
        let point = convert(event.locationInWindow, from: nil)
        let optionDown = event.modifierFlags.contains(.option)
        // ⌘ bypasses snapping entirely (free placement); ⌥ keeps the 8 pt grid.
        let bypassSnap = event.modifierFlags.contains(.command)
        var snap = engine
        snap.gridSize = optionDown ? 8 : nil
        let siblings = items.filter { $0.id != item.id }.map(\.frame) + externalSnapFrames

        switch drag {
        case let .move(start, origin):
            let delta = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
            let moved = start.offsetBy(dx: delta.x, dy: delta.y)
            if bypassSnap {
                let clampedX = min(max(moved.minX, bounds.minX), bounds.maxX - moved.width)
                let clampedY = min(max(moved.minY, bounds.minY), bounds.maxY - moved.height)
                item.frame = CGRect(x: clampedX, y: clampedY, width: moved.width, height: moved.height)
                guides = []
            } else {
                let result = snap.snap(moved, in: bounds, siblings: siblings)
                item.frame = result.frame
                guides = result.guides
            }
        case let .resize(handle, start, startScale, origin):
            var frame = start
            let dx = point.x - origin.x
            let dy = point.y - origin.y
            if handle.isCorner {
                let proposedWidth = handle.movesLeft ? start.width - dx : start.width + dx
                let proposedHeight = handle.movesTop ? start.height - dy : start.height + dy
                let scaleX = proposedWidth / max(start.width, 1)
                let scaleY = proposedHeight / max(start.height, 1)
                let scale = abs(scaleX - 1) >= abs(scaleY - 1) ? scaleX : scaleY
                let width = max(item.minimumSize.width, start.width * scale)
                let height = max(item.minimumSize.height, start.height * scale)
                frame = CGRect(
                    x: handle.movesLeft ? start.maxX - width : start.minX,
                    y: handle.movesTop ? start.maxY - height : start.minY,
                    width: width, height: height
                )
            } else {
                if handle.movesLeft {
                    frame.origin.x = start.minX + dx
                    frame.size.width = start.width - dx
                }
                if handle.movesRight { frame.size.width = start.width + dx }
                if handle.movesTop {
                    frame.origin.y = start.minY + dy
                    frame.size.height = start.height - dy
                }
                if handle.movesBottom { frame.size.height = start.height + dy }
            }
            let clamped = snap.clampResize(frame, in: bounds, minimum: item.minimumSize)
            item.frame = clamped
            if handle.isCorner {
                let scaleX = clamped.width / max(start.width, 1)
                let scaleY = clamped.height / max(start.height, 1)
                let appliedScale = abs(scaleX - 1) >= abs(scaleY - 1) ? scaleX : scaleY
                item.geometry.contentScale = min(max(startScale * appliedScale,
                                                     WidgetGeometry.scaleRange.lowerBound),
                                                 WidgetGeometry.scaleRange.upperBound)
            }
            guides = []
        }
        replace(item)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard drag != nil, var item = selectedItem else { drag = nil; return }
        drag = nil
        guides = []
        var normalized = item.geometry
        normalized.x = item.frame.minX
        normalized.y = item.frame.minY
        normalized.width = item.frame.width
        normalized.height = item.frame.height
        normalized = normalized.clamped(to: bounds, minimumSize: item.minimumSize)
        item.geometry = normalized
        item.frame = normalized.frame
        replace(item)
        let before = geometryBeforeDrag ?? item.geometry
        geometryBeforeDrag = nil
        dragStartFrame = nil
        if normalized != before {
            undoStack.append(UndoEntry(id: item.id, before: before, after: normalized))
            redoStack.removeAll()
            onChange?(item.id, normalized)
        }
        needsDisplay = true
    }

    // MARK: - Toolbar actions

    private func perform(_ action: ToolbarAction) {
        guard var item = selectedItem else { return }
        let before = item.geometry
        switch action {
        case .lock:
            item.geometry.isLocked.toggle()
        case .scaleDown:
            item.geometry.contentScale = max(WidgetGeometry.scaleRange.lowerBound,
                                             item.geometry.contentScale - 0.1)
        case .scaleReset:
            item.geometry.contentScale = 1
        case .scaleUp:
            item.geometry.contentScale = min(WidgetGeometry.scaleRange.upperBound,
                                             item.geometry.contentScale + 0.1)
        case .forward:
            item.geometry.zIndex += 1
        case .backward:
            item.geometry.zIndex -= 1
        case .resetSize:
            item.frame = item.defaultFrame
            item.geometry = WidgetGeometry(
                frame: item.defaultFrame,
                anchor: item.geometry.anchor,
                contentScale: 1,
                isLocked: item.geometry.isLocked,
                zIndex: item.geometry.zIndex
            )
        case .hide:
            onHide?(item.id)
            selectedID = nil
            needsDisplay = true
            return
        }
        if action != .resetSize {
            item.geometry = item.geometry.clamped(to: bounds, minimumSize: item.minimumSize)
            item.frame = item.geometry.frame
        }
        replace(item)
        undoStack.append(UndoEntry(id: item.id, before: before, after: item.geometry))
        redoStack.removeAll()
        onChange?(item.id, item.geometry)
        needsDisplay = true
    }

    private func replace(_ item: WidgetLayoutEditorController.Item) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = item
        }
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc cancels active drag or exits Edit Mode cleanly on first press.
            if drag != nil {
                drag = nil
                guides = []
                dragStartFrame = nil
                geometryBeforeDrag = nil
                needsDisplay = true
            } else {
                onExit?()
            }
            return
        }
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "z" {
            event.modifierFlags.contains(.shift) ? redo() : undo()
            return
        }
        let step: Double = event.modifierFlags.contains(.shift) ? 10 : 1
        var delta = CGPoint.zero
        switch event.keyCode {
        case 123: delta.x = -step
        case 124: delta.x = step
        case 125: delta.y = step
        case 126: delta.y = -step
        default:
            super.keyDown(with: event)
            return
        }
        nudge(by: delta)
    }

    private func nudge(by delta: CGPoint) {
        guard var item = selectedItem, !item.geometry.isLocked else { return }
        let before = item.geometry
        let moved = item.frame.offsetBy(dx: delta.x, dy: delta.y)
        var geometry = item.geometry
        geometry.x = moved.minX
        geometry.y = moved.minY
        geometry = geometry.clamped(to: bounds, minimumSize: item.minimumSize)
        item.geometry = geometry
        item.frame = geometry.frame
        replace(item)
        undoStack.append(UndoEntry(id: item.id, before: before, after: geometry))
        redoStack.removeAll()
        onChange?(item.id, geometry)
        needsDisplay = true
    }

    private func undo() {
        guard let entry = undoStack.popLast() else { return }
        apply(entry.before, to: entry.id)
        redoStack.append(entry)
    }

    private func redo() {
        guard let entry = redoStack.popLast() else { return }
        apply(entry.after, to: entry.id)
        undoStack.append(entry)
    }

    private func apply(_ geometry: WidgetGeometry, to id: String) {
        guard var item = items.first(where: { $0.id == id }) else { return }
        item.geometry = geometry
        item.frame = geometry.frame
        replace(item)
        selectedID = id
        onChange?(id, geometry)
        needsDisplay = true
    }
}

// MARK: - Top-Center Floating Done HUD

@MainActor
final class WidgetLayoutEditorHUDController {
    @MainActor
    final class Model: ObservableObject {
        @Published var widgetCount = 0
    }

    private let panel: NSPanel
    private let model = Model()
    var onAddWidget: (() -> Void)?
    var onAutoArrange: (() -> Void)?
    var onDone: (() -> Void)?

    init() {
        let size = NSSize(width: 492, height: 42)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        self.panel = panel

        let root = EditorHUDView(
            model: model,
            onAddWidget: { [weak self] in self?.onAddWidget?() },
            onAutoArrange: { [weak self] in self?.onAutoArrange?() },
            onDone: { [weak self] in self?.onDone?() }
        )
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: size)
        panel.contentView = host
    }

    func show(count: Int) {
        model.widgetCount = count
        if let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            let x = visible.midX - panel.frame.width / 2
            let y = visible.maxY - panel.frame.height - 16
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
        panel.orderFrontRegardless()
    }

    func updateCount(_ count: Int) {
        model.widgetCount = count
    }

    func hide() {
        panel.orderOut(nil)
    }
}

private struct EditorHUDView: View {
    @ObservedObject var model: WidgetLayoutEditorHUDController.Model
    let onAddWidget: () -> Void
    let onAutoArrange: () -> Void
    let onDone: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        HStack(spacing: 10) {
            Circle()
                .fill(AppColor.skyAccent)
                .frame(width: 7, height: 7)

            Text(model.widgetCount == 0
                 ? "Editing Layout · No active widgets"
                 : "Editing Layout · \(model.widgetCount) widget\(model.widgetCount == 1 ? "" : "s")")
                .font(.caption.weight(.semibold))
                .lineLimit(1)

            Spacer(minLength: 4)

            BentoActionButton(title: "Add Widget", symbol: "plus") {
                onAddWidget()
            }

            BentoActionButton(title: "Auto-Arrange") {
                onAutoArrange()
            }
            .disabled(model.widgetCount == 0)

            BentoActionButton(title: "Done (Esc)", prominent: true) {
                onDone()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .frame(width: 492, height: 42)
        .background(Capsule().fill(AppColor.bentoCard(isDark: isDark).opacity(0.95)))
        .overlay(Capsule().strokeBorder(AppColor.bentoHairlineStrong(isDark: isDark), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
    }
}
