import AppKit
import SwiftUI
import WijetiCore

struct DepthCompanionSnapshot: Equatable {
    var temperatureCelsius: Double?
    var weatherSymbol: String
    var weatherCondition: String?
    var batteryPercent: Int?
    var batteryCharging: Bool
}

/// Click-through Layer 3 companion overlay. Every module draws at its own saved frame; the
/// music module lives in its own interactive window and the clock stays in the wallpaper surface
/// so the foreground cutout can pass in front of it.
@MainActor
final class DepthCompanionWindow {
    let displayID: String
    private let fallbackScreen: NSScreen
    private var currentScreen: NSScreen {
        NSScreen.screens.first { ScreenIdentity.uuid(for: $0) == displayID } ?? fallbackScreen
    }
    private let window: NSWindow
    private let hosting: NSHostingView<DepthCompanionView>
    private var loggedVisible = false

    init(screen: NSScreen, displayID: String) {
        self.fallbackScreen = screen
        self.displayID = displayID

        window = NSWindow(
            contentRect: screen.visibleFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isMovable = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none

        hosting = NSHostingView(rootView: DepthCompanionView(
            settings: DepthCompanionSettings(),
            snapshot: DepthCompanionSnapshot(
                temperatureCelsius: nil,
                weatherSymbol: "sun.max.fill",
                weatherCondition: nil,
                batteryPercent: nil,
                batteryCharging: false
            ),
            frames: [:]
        ))
        hosting.frame = CGRect(origin: .zero, size: screen.visibleFrame.size)
        hosting.autoresizingMask = [.width, .height]
        window.contentView = hosting
    }

    func update(
        settings: DepthCompanionSettings,
        snapshot: DepthCompanionSnapshot,
        frames: [DepthModuleKind: CGRect],
        area: CGRect
    ) {
        let visibleKinds: [DepthModuleKind] = [.date, .weather, .battery, .calendar]
        let shouldShow = visibleKinds.contains { settings.modules[$0] }
        guard shouldShow else {
            loggedVisible = false
            window.orderOut(nil)
            return
        }
        window.setFrame(area, display: true)
        hosting.frame = CGRect(origin: .zero, size: area.size)
        hosting.rootView = DepthCompanionView(settings: settings, snapshot: snapshot, frames: frames)
        window.orderFrontRegardless()
        if !loggedVisible {
            loggedVisible = true
            NSLog("depth wallpaper: companion overlay window %d level %d display %@",
                  window.windowNumber, window.level.rawValue, displayID)
        }
    }

    func teardown() {
        loggedVisible = false
        window.orderOut(nil)
    }
}

private struct DepthCompanionView: View {
    let settings: DepthCompanionSettings
    let snapshot: DepthCompanionSnapshot
    let frames: [DepthModuleKind: CGRect]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = context.date
            ZStack(alignment: .topLeading) {
                Color.clear
                if settings.modules.date, let frame = frames[.date] {
                    FittedModule(frame: frame, base: DepthModuleLayout.size(for: .date)) {
                        dateModule(date: now)
                    }
                }
                if settings.modules.weather, let frame = frames[.weather] {
                    FittedModule(frame: frame, base: DepthModuleLayout.size(for: .weather)) {
                        weatherModule
                    }
                }
                if settings.modules.battery, let percent = snapshot.batteryPercent,
                   let frame = frames[.battery] {
                    FittedModule(frame: frame, base: DepthModuleLayout.size(for: .battery)) {
                        batteryModule(percent: percent, charging: snapshot.batteryCharging)
                    }
                }
                if settings.modules.calendar, let frame = frames[.calendar] {
                    FittedModule(frame: frame, base: CGSize(width: 150, height: 148)) {
                        calendarModule(date: now)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func dateModule(date: Date) -> some View {
        Text(date.formatted(.dateTime.weekday(.abbreviated).day()))
            .font(.system(size: 16, weight: .semibold, design: .rounded))
            .foregroundStyle(.white.opacity(0.92))
            .shadow(color: .black.opacity(0.32), radius: 6, x: 0, y: 1)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private var weatherModule: some View {
        HStack(spacing: 8) {
            Image(systemName: snapshot.weatherSymbol)
                .font(.system(size: 15, weight: .medium))
            if let temp = snapshot.temperatureCelsius {
                Text("\(Int(temp.rounded()))°")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
        }
        .foregroundStyle(.white.opacity(0.92))
        .shadow(color: .black.opacity(0.32), radius: 6, x: 0, y: 1)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    private func batteryModule(percent: Int, charging: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: charging ? "bolt.fill" : "laptopcomputer")
                    .font(.system(size: 10, weight: .semibold))
                Text("\(percent)%")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            .foregroundStyle(.white.opacity(0.92))

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.24))
                    Capsule()
                        .fill(.white.opacity(0.92))
                        .frame(width: max(6, geo.size.width * CGFloat(percent) / 100.0))
                }
            }
            .frame(width: 112, height: 5)
        }
        .shadow(color: .black.opacity(0.28), radius: 4, x: 0, y: 1)
    }

    private func calendarModule(date: Date) -> some View {
        let calendar = Calendar.current
        let monthTitle = date.formatted(.dateTime.month(.wide)).uppercased()
        let today = calendar.component(.day, from: date)
        let cells = Self.monthCells(for: date, calendar: calendar)
        let columns = Array(repeating: GridItem(.fixed(18), spacing: 4), count: 7)

        return VStack(alignment: .leading, spacing: 6) {
            Text(monthTitle)
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .tracking(0.6)
                .foregroundStyle(.white.opacity(0.88))

            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(Array(["S", "M", "T", "W", "T", "F", "S"].enumerated()), id: \.offset) { _, label in
                    Text(label)
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.68))
                        .frame(width: 18, height: 14)
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                    if let day {
                        let isToday = day == today
                        Text("\(day)")
                            .font(.system(size: 9.5, weight: isToday ? .bold : .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(isToday ? Color.black.opacity(0.88) : Color.white.opacity(0.9))
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(isToday ? Color.white : Color.clear))
                    } else {
                        Color.clear.frame(width: 18, height: 18)
                    }
                }
            }
        }
        .frame(width: 150, height: 148, alignment: .topLeading)
        .shadow(color: .black.opacity(0.3), radius: 4, x: 0, y: 1)
    }

    private static func monthCells(for date: Date, calendar: Calendar) -> [Int?] {
        guard let monthInterval = calendar.dateInterval(of: .month, for: date),
              let daysRange = calendar.range(of: .day, in: .month, for: date)
        else { return [] }
        let firstWeekday = calendar.component(.weekday, from: monthInterval.start) // 1 = Sun
        var cells: [Int?] = Array(repeating: nil, count: max(0, firstWeekday - 1))
        for day in daysRange { cells.append(day) }
        return cells
    }
}

/// Draws a module at its base size and scales it into its saved frame. The frame is in the
/// overlay's top-left coordinates, which match the editor and `widget-layout.json`.
private struct FittedModule<Content: View>: View {
    let frame: CGRect
    let base: CGSize
    @ViewBuilder let content: () -> Content

    var body: some View {
        let scale = min(frame.width / max(base.width, 1), frame.height / max(base.height, 1))
        content()
            .frame(width: base.width, height: base.height, alignment: .topLeading)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: frame.width, height: frame.height, alignment: .topLeading)
            .offset(x: frame.minX, y: frame.minY)
    }
}
