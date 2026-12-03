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

/// Click-through Layer 3 companion widgets matching the 9:19 reference:
/// - Top-Left: minimal translucent Battery bar + compact Monthly Calendar grid
/// - Top-Center: compact Date & Weather pill (`Sat 28 ☀️ 24°`)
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
            )
        ))
        hosting.frame = CGRect(origin: .zero, size: screen.visibleFrame.size)
        hosting.autoresizingMask = [.width, .height]
        window.contentView = hosting
    }

    func update(settings: DepthCompanionSettings, snapshot: DepthCompanionSnapshot) {
        let shouldShow = settings.showTopCenterPill || settings.showBatteryWidget || settings.showCalendarWidget
        guard shouldShow else {
            loggedVisible = false
            window.orderOut(nil)
            return
        }
        window.setFrame(currentScreen.visibleFrame, display: true)
        hosting.rootView = DepthCompanionView(settings: settings, snapshot: snapshot)
        window.orderFrontRegardless()
        if !loggedVisible {
            loggedVisible = true
            NSLog("depth wallpaper: companion hud window %d level %d display %@",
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

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = context.date
            ZStack(alignment: .topLeading) {
                Color.clear

                if settings.showTopCenterPill {
                    topCenterPill(date: now)
                        .frame(maxWidth: .infinity, alignment: .top)
                        .padding(.top, 26)
                }

                VStack(alignment: .leading, spacing: 14) {
                    if settings.showBatteryWidget, let percent = snapshot.batteryPercent {
                        batteryCluster(percent: percent, charging: snapshot.batteryCharging)
                    }
                    if settings.showCalendarWidget {
                        monthlyCalendarCluster(date: now)
                    }
                }
                .padding(.top, 28)
                .padding(.leading, 32)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func topCenterPill(date: Date) -> some View {
        let dateText = date.formatted(.dateTime.weekday(.abbreviated).day())
        return HStack(spacing: 8) {
            Text(dateText)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
            if let temp = snapshot.temperatureCelsius {
                Image(systemName: snapshot.weatherSymbol)
                    .font(.system(size: 15, weight: .medium))
                Text("\(Int(temp.rounded()))°")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
        }
        .foregroundStyle(.white.opacity(0.92))
        .shadow(color: .black.opacity(0.32), radius: 6, x: 0, y: 1)
    }

    private func batteryCluster(percent: Int, charging: Bool) -> some View {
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

    private func monthlyCalendarCluster(date: Date) -> some View {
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
                ForEach(["S", "M", "T", "W", "T", "F", "S"], id: \.self) { label in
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
                            .background(
                                Circle().fill(isToday ? Color.white : Color.clear)
                            )
                    } else {
                        Color.clear.frame(width: 18, height: 18)
                    }
                }
            }
        }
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
