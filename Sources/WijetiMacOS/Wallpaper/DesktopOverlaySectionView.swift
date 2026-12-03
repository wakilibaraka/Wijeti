import SwiftUI
import WijetiCore

/// Shared card & row building blocks plus the 7-zone HUD overlay editor.
struct PaneCard<Content: View>: View {
    let title: String
    let note: String?
    let content: Content

    init(title: String, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AppSectionTitle(text: title)
            content
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(AppMetrics.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCardSurface(interactive: false)
    }
}

struct SettingsPickerRow<Control: View>: View {
    let title: String
    let control: Control

    init(title: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
            Spacer(minLength: 8)
            control
        }
    }
}

struct SliderRow: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let valueText: String
    let set: (Double) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
            Slider(value: Binding(get: { value }, set: set), in: range, step: step)
            Text(valueText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .trailing)
        }
    }
}

/// The 7-zone HUD editor: drop a module on a zone, then style it in the inspector.
struct DesktopOverlaySectionView: View {
    @ObservedObject var model: DesktopPictureModel
    @State private var selectedID: String?

    private var selected: OverlayModule? {
        model.overlay.modules.first { $0.id == selectedID }
    }

    var body: some View {
        PaneCard(
            title: "Overlays",
            note: "A quiet HUD above the wallpaper and below your windows. One module per zone; drag a module onto another zone to move it."
        ) {
            Toggle("Show the overlay", isOn: Binding(
                get: { model.overlay.isEnabled },
                set: { model.setOverlayEnabled($0) }
            ))

            zoneGrid

            HStack(spacing: 10) {
                Menu("Add module") {
                    ForEach(OverlayModuleKind.allCases, id: \.self) { kind in
                        Button(kind.title) {
                            model.addOverlayModule(kind)
                            selectedID = model.overlay.modules.last?.id
                        }
                    }
                }
                .frame(maxWidth: 180)
                if let selected {
                    Button("Remove \(selected.kind.title)") {
                        model.removeOverlayModule(selected.id)
                        selectedID = nil
                    }
                }
                Spacer(minLength: 0)
            }

            if let selected {
                inspector(selected)
            } else {
                Text("Select a zone to style its module.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var zoneGrid: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(0..<3, id: \.self) { row in
                GridRow {
                    ForEach(0..<3, id: \.self) { column in
                        if let zone = OverlayZone.zone(row: row, column: column) {
                            zoneCell(zone)
                        } else {
                            Color.clear.frame(height: 44)
                        }
                    }
                }
            }
        }
    }

    private func zoneCell(_ zone: OverlayZone) -> some View {
        let module = model.overlay.modules(in: zone).last
        let isSelected = module.map { $0.id == selectedID } ?? false
        let content = VStack(spacing: 2) {
            Text(zone.title.uppercased())
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.tertiary)
            Text(module?.kind.title ?? "Empty")
                .font(.caption.weight(module == nil ? .regular : .medium))
                .foregroundStyle(module == nil ? .tertiary : .primary)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.18) : AppColor.chipFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.7) : Color.clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onTapGesture { selectedID = module?.id }
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first, !id.isEmpty else { return false }
            model.moveOverlayModule(id, to: zone)
            selectedID = id
            return true
        }
        .help(module == nil ? "Drop a module here" : "Drag to another zone, or click to style")

        return Group {
            if let module {
                content.draggable(module.id)
            } else {
                content
            }
        }
    }

    private func inspector(_ module: OverlayModule) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack(spacing: 8) {
                Image(systemName: module.kind.symbol)
                Text(module.kind.title).font(.callout.weight(.medium))
                Spacer()
                Text(module.zone.title).font(.caption).foregroundStyle(.secondary)
            }

            if module.kind == .customText {
                TextField("Text", text: Binding(
                    get: { module.text },
                    set: { value in model.updateOverlayModule(module.id) { $0.text = value } }
                ))
                .textFieldStyle(.roundedBorder)
            }

            SliderRow(
                title: "Size",
                value: module.style.clampedFontSize,
                range: 9...96,
                step: 1,
                valueText: "\(Int(module.style.clampedFontSize)) pt",
                set: { value in model.updateOverlayModule(module.id) { $0.style.fontSize = value } }
            )
            SettingsPickerRow(title: "Weight") {
                Picker("Weight", selection: Binding(
                    get: { module.style.weight },
                    set: { value in model.updateOverlayModule(module.id) { $0.style.weight = value } }
                )) {
                    ForEach(OverlayFontWeight.allCases, id: \.self) { weight in
                        Text(weight.title).tag(weight)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 180)
            }
            SettingsPickerRow(title: "Zone") {
                Picker("Zone", selection: Binding(
                    get: { module.zone },
                    set: { value in model.moveOverlayModule(module.id, to: value) }
                )) {
                    ForEach(OverlayZone.allCases, id: \.self) { zone in
                        Text(zone.title).tag(zone)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 190)
            }
            HStack(spacing: 10) {
                Text("Colour")
                ColorPicker("Colour", selection: Binding(
                    get: { OverlayModuleView.color(module.style.colorHex) },
                    set: { color in
                        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .white
                        let hex = String(format: "#%02X%02X%02X",
                                         Int((ns.redComponent * 255).rounded()),
                                         Int((ns.greenComponent * 255).rounded()),
                                         Int((ns.blueComponent * 255).rounded()))
                        model.updateOverlayModule(module.id) { $0.style.colorHex = hex }
                    }
                ), supportsOpacity: false)
                .labelsHidden()
                TextField("#RRGGBB", text: Binding(
                    get: { module.style.colorHex },
                    set: { value in model.updateOverlayModule(module.id) { $0.style.colorHex = value } }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.caption.monospaced())
                .frame(width: 92)
                Spacer(minLength: 0)
            }
            SliderRow(
                title: "Shadow",
                value: module.style.clampedShadow,
                range: 0...1,
                step: 0.05,
                valueText: "\(Int((module.style.clampedShadow * 100).rounded()))%",
                set: { value in model.updateOverlayModule(module.id) { $0.style.shadowOpacity = value } }
            )
            SliderRow(
                title: "Margin",
                value: module.style.clampedMargin,
                range: 0...240,
                step: 4,
                valueText: "\(Int(module.style.clampedMargin)) pt",
                set: { value in model.updateOverlayModule(module.id) { $0.style.margin = value } }
            )
        }
    }
}
