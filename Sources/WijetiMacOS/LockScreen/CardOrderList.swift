import SwiftUI
import WijetiCore

/// The stack, reorderable by dragging a row.
///
/// SwiftUI's `List` + `.onMove` needs an editable context it never gets on macOS outside a
/// sidebar/outline, so the rows moved nothing. This is a plain `VStack` that owns a `DragGesture`:
/// the row follows the pointer, the order updates live, and `commit()` writes it when the drag
/// ends. The checkbox stays a real control because the gesture lives on the row's background, not
/// on its content.
struct CardOrderList: View {
    @ObservedObject var model: LockScreenStudioModel

    static let rowHeight: CGFloat = 26

    @State private var dragging: LockScreenWidget?
    @State private var dragOrigin: Int?
    @State private var dragTranslation: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            ForEach(model.settings.widgets) { widget in
                row(widget)
            }
        }
        .coordinateSpace(name: "card-order")
    }

    private func row(_ widget: LockScreenWidget) -> some View {
        let isDragging = dragging == widget
        return HStack(spacing: 6) {
            Toggle(isOn: Binding(
                get: { model.settings.shows(widget) },
                set: { on in if !on { model.toggle(widget) } }
            )) {
                Label(widget.title, systemImage: widget.symbol)
                    .font(.system(size: 12))
            }
            .toggleStyle(.checkbox)
            .disabled(widget == .battery && !model.showsBattery)
            .help(widget == .battery && !model.showsBattery
                  ? "This Mac has no battery." : widget.detail)

            Spacer(minLength: 0)
            // One card can carry its own style — the Alpine reference puts a borderless rail above
            // a frosted player, for instance. Unset means "match the stack".
            Menu {
                Button("Match the stack") { model.setStyle(nil, for: widget) }
                Divider()
                ForEach(LockScreenCardStyle.allCases) { style in
                    Toggle(style.title, isOn: Binding(
                        get: { model.style(for: widget) == style },
                        set: { on in if on { model.setStyle(style, for: widget) } }
                    ))
                }
            } label: {
                Image(systemName: model.style(for: widget).symbol)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 16)
            .help("Card style: \(model.style(for: widget).title)")
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 4)
        .frame(height: Self.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(isDragging ? Color.accentColor.opacity(0.16) : Color.clear)
        )
        .contentShape(Rectangle())
        .offset(y: isDragging ? dragTranslation : 0)
        .zIndex(isDragging ? 1 : 0)
        .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .named("card-order"))
                .onChanged { value in
                    if dragging == nil {
                        dragging = widget
                        dragOrigin = model.settings.widgets.firstIndex(of: widget)
                    }
                    dragTranslation = value.translation.height
                    guard let origin = dragOrigin,
                          let current = model.settings.widgets.firstIndex(of: widget)
                    else { return }
                    // Target is measured from where the drag started, not from the row's current
                    // index: the row moves under the pointer as the array changes, so a relative
                    // target would chase itself.
                    let shift = Int((value.translation.height / Self.rowHeight).rounded())
                    let target = min(max(origin + shift, 0), model.settings.widgets.count - 1)
                    if target != current {
                        model.moveCardDraft(from: current, to: target)
                    }
                }
                .onEnded { _ in
                    dragging = nil
                    dragOrigin = nil
                    dragTranslation = 0
                    model.commit()
                }
        )
        .animation(.easeOut(duration: 0.12), value: model.settings.widgets)
    }
}
