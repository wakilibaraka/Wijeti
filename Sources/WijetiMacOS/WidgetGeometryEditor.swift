import SwiftUI
import WijetiCore

/// Numeric placement controls for one widget, shared by the preset and imported inspectors.
/// The live desktop editor is the fast path; these fields are for exact values and for
/// restoring a widget after a display change.
struct WidgetGeometryEditor: View {
    let widgetID: String
    let initial: WidgetGeometry
    var onApply: (WidgetGeometry) -> Void
    var onCenter: () -> Void
    var onReset: () -> Void

    @State private var x: Double
    @State private var y: Double
    @State private var width: Double
    @State private var height: Double
    @State private var scale: Double
    @State private var anchor: WidgetAnchor
    @State private var locked: Bool
    @State private var expanded = false

    init(widgetID: String, initial: WidgetGeometry,
         onApply: @escaping (WidgetGeometry) -> Void,
         onCenter: @escaping () -> Void,
         onReset: @escaping () -> Void) {
        self.widgetID = widgetID
        self.initial = initial
        self.onApply = onApply
        self.onCenter = onCenter
        self.onReset = onReset
        _x = State(initialValue: initial.x)
        _y = State(initialValue: initial.y)
        _width = State(initialValue: initial.width)
        _height = State(initialValue: initial.height)
        _scale = State(initialValue: initial.contentScale)
        _anchor = State(initialValue: initial.anchor)
        _locked = State(initialValue: initial.isLocked)
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                GridRow {
                    field("X", value: $x)
                    field("Y", value: $y)
                }
                GridRow {
                    field("Width", value: $width)
                    field("Height", value: $height)
                }
                GridRow {
                    Text("Scale").font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Slider(value: $scale, in: WidgetGeometry.scaleRange, step: 0.05)
                        Text("\(Int((scale * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .frame(width: 38, alignment: .trailing)
                    }
                }
                GridRow {
                    Text("Anchor").font(.caption).foregroundStyle(.secondary)
                    Picker("Anchor", selection: $anchor) {
                        ForEach(WidgetAnchor.allCases, id: \.self) { anchor in
                            Text(anchor.displayName).tag(anchor)
                        }
                    }
                    .labelsHidden()
                }
                GridRow {
                    Toggle("Lock position", isOn: $locked)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .gridCellColumns(2)
                }
            }
            HStack(spacing: 8) {
                Button("Apply") {
                    var geometry = WidgetGeometry(
                        frame: CGRect(x: x, y: y, width: width, height: height),
                        anchor: anchor, contentScale: scale, isLocked: locked
                    )
                    geometry = geometry.normalized()
                    x = geometry.x; y = geometry.y
                    width = geometry.width; height = geometry.height
                    onApply(geometry)
                }
                .buttonStyle(.borderedProminent)
                Button("Center on Screen", action: onCenter)
                Button("Reset", action: onReset)
                Spacer()
            }
            .controlSize(.small)
            .padding(.top, 4)
        } label: {
            Label("Desktop geometry", systemImage: "rectangle.3.group")
                .font(.callout.weight(.medium))
        }
        .padding(.vertical, 4)
    }

    private func field(_ label: String, value: Binding<Double>) -> some View {
        HStack(spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
            TextField(label, value: value, format: .number.precision(.fractionLength(0)))
                .textFieldStyle(.roundedBorder)
                .frame(width: 64)
                .labelsHidden()
        }
    }
}
