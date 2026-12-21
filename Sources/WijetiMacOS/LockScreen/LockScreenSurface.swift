import SwiftUI
import WijetiCore

/// Where the stack's centre actually lands.
///
/// The saved anchor is limited to a band, but the stack's own size is not known until it is laid
/// out and changes with the cards, the scale and the display. Clamping at draw time is what keeps a
/// wide stack fully on the screen instead of half past its edge.
enum LockScreenPlacement {
    static let margin: CGFloat = 16
    /// The lock screen's own furniture: the clock owns the top of the display and the password
    /// field owns the bottom. Cards live between them, so a tall stack cannot climb over the time.
    static let topInsetFraction: CGFloat = 0.22
    static let bottomInsetFraction: CGFloat = 0.14

    static func centre(for layout: LockScreenLayout, stack: CGSize, canvas: CGSize) -> CGPoint {
        guard canvas.width > 1, canvas.height > 1 else { return .zero }
        let halfWidth = stack.width * layout.scale / 2
        let halfHeight = stack.height * layout.scale / 2

        let left = margin + halfWidth
        let right = canvas.width - margin - halfWidth
        let x = left <= right
            ? min(max(canvas.width * layout.anchorX, left), right)
            : canvas.width / 2

        let top = max(margin, canvas.height * topInsetFraction) + halfHeight
        let bottom = canvas.height - max(margin, canvas.height * bottomInsetFraction) - halfHeight
        let y: CGFloat
        if top <= bottom {
            y = min(max(canvas.height * layout.anchorY, top), bottom)
        } else {
            // Taller than the free band (a long vertical stack): centre it in the band rather than
            // letting it hang over the clock or the field.
            let bandTop = max(margin, canvas.height * topInsetFraction)
            let bandBottom = canvas.height - max(margin, canvas.height * bottomInsetFraction)
            y = (bandTop + bandBottom) / 2
        }
        return CGPoint(x: x, y: y)
    }
}

/// The card stack, placed at the layout's anchor on a screen-sized canvas.
///
/// The same view draws the real lock surface and the studio's preview, so the preview is the thing
/// itself rather than a look-alike that can drift from it. The optional drag callbacks let the
/// studio move the stack through this same placement path.
struct LockScreenSurfaceView: View {
    let snapshot: LockScreenSnapshot
    let widgets: [LockScreenWidget]
    let layout: LockScreenLayout
    /// The stack's style, and any per-card overrides keyed by widget name.
    var cardStyle: LockScreenCardStyle = .frosted
    var cardStyles: [String: LockScreenCardStyle] = [:]
    var onDragChanged: ((CGSize) -> Void)? = nil
    var onDragEnded: (() -> Void)? = nil
    /// Clicking a card in the studio selects it. Absent on the real lock surface, where the panel
    /// ignores the mouse entirely.
    var onSelectWidget: ((LockScreenWidget) -> Void)? = nil

    @State private var stackSize: CGSize = .zero

    var body: some View {
        GeometryReader { geometry in
            LockScreenCardStack(
                snapshot: snapshot,
                widgets: widgets,
                layout: layout,
                cardStyle: cardStyle,
                cardStyles: cardStyles,
                onSelectWidget: onSelectWidget
            )
                .background(
                    GeometryReader { stack in
                        Color.clear.preference(key: StackSizeKey.self, value: stack.size)
                    }
                )
                .scaleEffect(layout.scale)
                .position(LockScreenPlacement.centre(for: layout, stack: stackSize, canvas: geometry.size))
                .contentShape(Rectangle())
                .gesture(dragGesture, including: onDragChanged == nil ? .subviews : .all)
                .onPreferenceChange(StackSizeKey.self) { stackSize = $0 }
        }
        .ignoresSafeArea()
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in onDragChanged?(value.translation) }
            .onEnded { _ in onDragEnded?() }
    }
}

/// Cards left to right, wrapping onto centred rows when the width runs out.
///
/// A plain `HStack` is fine while three cards fit; with six the row is 1,400 pt wide and the
/// outer cards leave the screen. Wrapping keeps every card visible at any count, and the row
/// cap stops four cards from becoming an unreadable strip on a wide display.
struct CardFlowLayout: Layout {
    var spacing: CGFloat
    var maximumWidth: CGFloat = 780

    private struct Line {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func lines(_ subviews: Subviews, limit: CGFloat) -> [Line] {
        var lines: [Line] = []
        var current = Line()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > limit, !current.indices.isEmpty {
                lines.append(current)
                current = Line()
                current.indices = [index]
                current.width = size.width
                current.height = size.height
            } else {
                current.indices.append(index)
                current.width = needed
                current.height = max(current.height, size.height)
            }
        }
        if !current.indices.isEmpty { lines.append(current) }
        return lines
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let limit = min(proposal.width ?? maximumWidth, maximumWidth)
        let lines = lines(subviews, limit: limit)
        let width = lines.map(\.width).max() ?? 0
        let height = lines.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, lines.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
                       cache: inout ()) {
        let limit = min(proposal.width ?? bounds.width, maximumWidth)
        let lines = lines(subviews, limit: limit)
        var y = bounds.minY
        for line in lines {
            var x = bounds.minX + max(0, (bounds.width - line.width) / 2)
            for index in line.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + max(0, (line.height - size.height) / 2)),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += line.height + spacing
        }
    }
}

private struct StackSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}

/// Cards only, with no full-screen dim. This composites over the real lock UI, so anything
/// else would cover what the user needs to read or type.
struct LockScreenCardStack: View {
    let snapshot: LockScreenSnapshot
    let widgets: [LockScreenWidget]
    let layout: LockScreenLayout
    var cardStyle: LockScreenCardStyle = .frosted
    var cardStyles: [String: LockScreenCardStyle] = [:]
    var onSelectWidget: ((LockScreenWidget) -> Void)? = nil

    var body: some View {
        Group {
            if layout.stacksVertically {
                VStack(spacing: layout.spacing) { orderedCards }
            } else {
                // Wraps instead of running off the edge: six cards are more than one row of a
                // 1710 pt screen, and the studio's canvas is narrower still.
                CardFlowLayout(spacing: layout.spacing) { orderedCards }
            }
        }
        .foregroundStyle(.white)
    }

    /// One view per saved card, in the user's order. Order is data: the studio reorders it and
    /// this draws it as saved, so it must never consult `allCases` for its sequence.
    @ViewBuilder
    private var orderedCards: some View {
        ForEach(widgets) { widget in
            cardView(for: widget)
                // In the studio a click selects the card, so its style can be changed on the thing
                // itself rather than by finding a row in a list.
                .contentShape(Rectangle())
                .onTapGesture { onSelectWidget?(widget) }
        }
    }

    @ViewBuilder
    private func cardView(for widget: LockScreenWidget) -> some View {
        switch widget {
        case .clock:
            card(style: style(for: .clock)) {
                TimelineView(.everyMinute) { context in
                    if case let .clock(time, date) = NativeWidgetModel.content(
                        for: .digitalClock, data: NativeWidgetData(), at: context.date
                    ) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(time)
                                .font(.system(size: 34, weight: .light, design: .rounded))
                                .monospacedDigit()
                            Text(date)
                                .font(.caption)
                        }
                    }
                }
            }
        case .calendar:
            calendarCard
        case .weather:
            if let weather = snapshot.weather, let temperature = weather.temperatureCelsius {
                card(style: style(for: .weather)) {
                    VStack(alignment: .leading, spacing: 4) {
                        header("WEATHER")
                        Text("\(Int(temperature.rounded()))°")
                            .font(.system(size: 34, weight: .light))
                        if let place = weather.place {
                            Text(place)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.7))
                                .lineLimit(1)
                        }
                    }
                }
            }
        case .music:
            if let playing = snapshot.nowPlaying, let title = playing.title {
                card(style: style(for: .music)) {
                    VStack(alignment: .leading, spacing: 3) {
                        header("NOW PLAYING")
                        Text(title)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(2)
                        if let artist = playing.artist {
                            Text(artist)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.7))
                                .lineLimit(1)
                        }
                    }
                }
            }
        case .nextEvent:
            if let next = snapshot.nextEvent {
                card(style: style(for: .nextEvent)) {
                    VStack(alignment: .leading, spacing: 3) {
                        header("NEXT")
                        Text(next.title)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(2)
                        if let countdown = next.countdownLabel {
                            Text(countdown)
                                .font(.system(size: 26, weight: .light))
                                .monospacedDigit()
                        }
                    }
                }
            }
        case .battery:
            if let battery = snapshot.battery {
                card(style: style(for: .battery)) {
                    VStack(alignment: .leading, spacing: 3) {
                        header("BATTERY")
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(battery.percent)%")
                                .font(.system(size: 28, weight: .light))
                                .monospacedDigit()
                            Image(systemName: battery.isCharging ? "bolt.fill" : batterySymbol(battery.percent))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(battery.isCharging ? .green : .white.opacity(0.75))
                        }
                        Text(battery.isCharging ? "Charging" : "On battery")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
            }
        case .glances:
            if !snapshot.glances.isEmpty { glanceCapsules }
        }
    }

    private var calendarCard: some View {
        card(style: style(for: .calendar)) {
            VStack(alignment: .leading, spacing: 5) {
                header(snapshot.date)
                if snapshot.rows.isEmpty {
                    Text("No events")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.7))
                } else {
                    ForEach(snapshot.rows) { row in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(row.colorRGB.count >= 3
                                      ? Color(red: row.colorRGB[0], green: row.colorRGB[1], blue: row.colorRGB[2])
                                      : .white.opacity(0.5))
                                .frame(width: 6, height: 6)
                            Text(row.title)
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            if let countdown = row.countdownLabel {
                                Text(countdown)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Pieces

    /// The system draws the lock clock and nothing else here, so the capsules carry their own
    /// material: a translucent white fill disappears on a bright wallpaper.
    private var glanceCapsules: some View {
        let capsuleStyle = style(for: .glances)
        return HStack(spacing: 10) {
            ForEach(snapshot.glances) { glance in
                Label(glance.text, systemImage: glance.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background {
                        switch capsuleStyle {
                        case .frosted:
                            Capsule().fill(.ultraThinMaterial)
                        case .obsidian:
                            Capsule().fill(Color.black.opacity(0.55))
                        case .borderless:
                            Capsule().fill(Color.clear)
                        }
                    }
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(capsuleStyle == .borderless ? 0.5 : 0),
                            radius: 10, x: 0, y: 2)
            }
        }
    }

    private func header(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white.opacity(0.6))
            .lineLimit(1)
    }

    private func batterySymbol(_ percent: Int) -> String {
        switch percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    /// The style this card is drawn in: its own override, else the stack's.
    private func style(for widget: LockScreenWidget) -> LockScreenCardStyle {
        cardStyles[widget.rawValue] ?? cardStyle
    }

    /// Capped rather than sized to fill: the calendar rows carry a `Spacer` before their countdown,
    /// so without a ceiling one card would take the whole width and push the others to the edges.
    ///
    /// The three styles share the frame and differ only in what sits behind the text, so switching
    /// style never moves the stack: `.frosted` is the material card, `.obsidian` a dark scrim for a
    /// bright picture, and `.borderless` no box at all — the text rides the wallpaper with a soft
    /// shadow, the way the reference rail does.
    private func card<Content: View>(
        style: LockScreenCardStyle,
        @ViewBuilder _ content: () -> Content
    ) -> some View {
        let body = content()
            .padding(style == .borderless ? 0 : 12)
            // Wide enough to hold a title and a countdown without wrapping, narrow enough that
            // three still read as cards rather than a wall.
            .frame(minWidth: 190, maxWidth: 280, alignment: .leading)

        return Group {
            switch style {
            case .frosted:
                body
                    .background(.ultraThinMaterial,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                    )
            case .obsidian:
                body
                    .background(Color.black.opacity(0.55),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(.white.opacity(0.10), lineWidth: 1)
                    )
            case .borderless:
                body
                    // Without a material the text has to earn its contrast from the shadow; the
                    // radius is wide so it reads as depth rather than an outline.
                    .shadow(color: .black.opacity(0.55), radius: 14, x: 0, y: 3)
            }
        }
    }
}
