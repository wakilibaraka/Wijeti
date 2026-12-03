import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WijetiCore

struct WidgetInstanceInspector: View {
    @State var instance: WidgetInstance
    let instances: [WidgetInstance]
    let onSelect: (String) -> Void
    let onSave: (WidgetInstance) -> Void

    private var style: Binding<WidgetVisualStyle> {
        Binding(get: { instance.style ?? WidgetVisualStyle() }, set: { instance.style = $0 })
    }

    private var accent: Binding<Color> {
        Binding(
            get: { Color(wijetiHex: instance.style?.accentHex ?? NativeWidgetStyle.style(for: instance.kind).accentHex, fallback: .accentColor) },
            set: { color in
                guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
                style.accentHex.wrappedValue = String(format: "#%02X%02X%02X",
                    Int((rgb.redComponent * 255).rounded()), Int((rgb.greenComponent * 255).rounded()),
                    Int((rgb.blueComponent * 255).rounded()))
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Menu("Desktop Widget") {
                ForEach(Array(instances.enumerated()), id: \.element.id) { index, item in
                    Button("\(item.kind.rawValue) \(index + 1)") { onSelect(item.id) }
                }
            }
            Text(instance.kind.rawValue).font(.headline)
            ColorPicker("Accent", selection: accent, supportsOpacity: false)
            HStack {
                ForEach(["Obsidian", "Sky", "Mint", "Ember"], id: \.self) { name in
                    let hex = ["Obsidian": "#52525B", "Sky": "#38BDF8", "Mint": "#38DBAD", "Ember": "#F97316"][name]
                    Button { style.accentHex.wrappedValue = hex } label: {
                        Circle().fill(Color(wijetiHex: hex ?? "#52525B", fallback: .secondary)).frame(width: 17, height: 17)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name)
                }
            }
            Picker("Font", selection: style.font) {
                Text("Preset").tag(nil as String?)
                ForEach(["Rounded", "Monospaced", "Serif"], id: \.self) { Text($0).tag(Optional($0)) }
            }
            Slider(value: Binding(get: { instance.style?.opacity ?? 1 },
                                  set: { style.opacity.wrappedValue = $0 }), in: 0.1...1) {
                Text("Opacity")
            }
            Picker("Surface", selection: style.surface) {
                Text("Preset").tag(nil as WidgetCardStyle?)
                ForEach(WidgetCardStyle.allCases) { Text($0.title).tag(Optional($0)) }
            }
            Toggle("Visible", isOn: Binding(get: { instance.isHidden != true },
                                            set: { instance.isHidden = !$0 }))
            Toggle("Always on Top", isOn: Binding(get: { instance.isFloatingAboveWindows ?? false },
                                                 set: { instance.isFloatingAboveWindows = $0 }))
            contentOptions
            Button("Replace") { onSave(instance) }.buttonStyle(.borderedProminent)
            if WidgetRolePolicy.duplicable(kind: instance.kind) {
                HStack {
                    Button("Save as New") { onSave(instance.duplicate()) }
                    Button("Duplicate") {
                        if let saved = instances.first(where: { $0.id == instance.id }) {
                            onSave(saved.duplicate())
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var contentOptions: some View {
        if instance.kind == .flipClock || instance.kind == .digitalClock {
            Picker("Time Format", selection: $instance.use24Hour) {
                Text("System").tag(nil as Bool?)
                Text("12-hour").tag(Optional(false))
                Text("24-hour").tag(Optional(true))
            }
        }
        if instance.kind == .weather {
            TextField("City", text: Binding(get: { instance.city ?? "" }, set: {
                let city = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                instance.city = city.isEmpty ? nil : $0
            }))
        }
        if instance.kind == .photo {
            Button(instance.photoSource.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Choose Photo or Folder…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = true
                panel.allowedContentTypes = [.image]
                if panel.runModal() == .OK { instance.photoSource = panel.url?.path }
            }
        }
        if instance.kind == .photo || instance.kind == .weather {
            let isPhoto = instance.kind == .photo
            Stepper(value: Binding(get: { instance.refreshInterval ?? (isPhoto ? 8 : 1800) },
                                  set: { instance.refreshInterval = $0 }),
                    in: isPhoto ? 1...120 : 300...3600, step: isPhoto ? 1 : 300) {
                Text("Refresh every \(Int(instance.refreshInterval ?? (isPhoto ? 8 : 1800))) s")
            }
        }
    }
}
