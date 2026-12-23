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

    private func text(_ key: WijetiLocalizedStrings.Key) -> String {
        WijetiL10n.localized(key)
    }

    private func formatText(_ key: WijetiLocalizedStrings.Key, values: [String: String]) -> String {
        WijetiL10n.localized(key, values)
    }

    private var accentPresets: [(name: String, hex: String, key: WijetiLocalizedStrings.Key)] {
        [
            ("Obsidian", "#52525B", .widgetInspectorObsidian),
            ("Sky", "#38BDF8", .widgetInspectorSky),
            ("Mint", "#38DBAD", .widgetInspectorMint),
            ("Ember", "#F97316", .widgetInspectorEmber),
        ]
    }

    private func surfaceTitle(_ surface: WidgetCardStyle) -> String {
        switch surface {
        case .borderless: return text(.widgetInspectorSurfaceBorderless)
        case .frosted: return text(.widgetInspectorSurfaceFrosted)
        case .obsidian: return text(.widgetInspectorObsidian)
        }
    }

    private func rowTitle(_ row: TelemetryRow) -> String {
        switch row {
        case .ram: return text(.telemetryRowRAM)
        case .topApps: return text(.telemetryRowTopApps)
        case .cpu: return text(.telemetryRowCPU)
        case .disk: return text(.telemetryRowStorage)
        case .network: return text(.telemetryRowNetwork)
        case .thermal: return text(.telemetryRowThermal)
        case .fan: return text(.telemetryRowFan)
        }
    }

    private func rowBinding(_ row: TelemetryRow) -> Binding<Bool> {
        Binding(
            get: { (instance.telemetryRows ?? TelemetryRow.allCases).contains(row) },
            set: { isOn in
                var rows = instance.telemetryRows ?? TelemetryRow.allCases
                if isOn {
                    if !rows.contains(row) { rows.append(row) }
                } else {
                    rows.removeAll { $0 == row }
                }
                let ordered = TelemetryRow.allCases.filter { rows.contains($0) }
                instance.telemetryRows = ordered == TelemetryRow.allCases ? nil : ordered
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Menu(text(.widgetInspectorDesktopWidget)) {
                ForEach(Array(instances.enumerated()), id: \.element.id) { index, item in
                    Button("\(item.kind.rawValue) \(index + 1)") { onSelect(item.id) }
                }
            }
            Text(instance.kind.rawValue).font(.headline)
            ColorPicker(text(.widgetInspectorAccent), selection: accent, supportsOpacity: false)
            HStack {
                ForEach(accentPresets, id: \.name) { preset in
                    Button { style.accentHex.wrappedValue = preset.hex } label: {
                        Circle().fill(Color(wijetiHex: preset.hex, fallback: .secondary)).frame(width: 17, height: 17)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(text(preset.key)))
                }
            }
            Picker(text(.widgetInspectorFont), selection: style.font) {
                Text(text(.widgetInspectorPreset)).tag(nil as String?)
                Text(text(.widgetInspectorRounded)).tag(Optional("Rounded"))
                Text(text(.widgetInspectorMonospaced)).tag(Optional("Monospaced"))
                Text(text(.widgetInspectorSerif)).tag(Optional("Serif"))
            }
            Slider(value: Binding(get: { instance.style?.opacity ?? 1 },
                                  set: { style.opacity.wrappedValue = $0 }), in: 0.1...1) {
                Text(text(.widgetInspectorOpacity))
            }
            Picker(text(.widgetInspectorSurface), selection: style.surface) {
                Text(text(.widgetInspectorPreset)).tag(nil as WidgetCardStyle?)
                ForEach(WidgetCardStyle.allCases) { surface in
                    Text(surfaceTitle(surface)).tag(Optional(surface))
                }
            }
            Toggle(text(.widgetInspectorVisible), isOn: Binding(get: { instance.isHidden != true },
                                                                set: { instance.isHidden = !$0 }))
            Toggle(text(.widgetInspectorAlwaysOnTop), isOn: Binding(get: { instance.isFloatingAboveWindows ?? false },
                                                                    set: { instance.isFloatingAboveWindows = $0 }))
            contentOptions
            Button(text(.widgetInspectorReplace)) { onSave(instance) }.buttonStyle(.borderedProminent)
            if WidgetRolePolicy.duplicable(kind: instance.kind) {
                HStack {
                    Button(text(.widgetInspectorSaveAsNew)) { onSave(instance.duplicate()) }
                    Button(text(.widgetInspectorDuplicate)) {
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
            Picker(text(.widgetInspectorTimeFormat), selection: $instance.use24Hour) {
                Text(text(.settingsLanguageSystem)).tag(nil as Bool?)
                Text(text(.widgetInspector12Hour)).tag(Optional(false))
                Text(text(.widgetInspector24Hour)).tag(Optional(true))
            }
        }
        if instance.kind == .weather {
            TextField(text(.widgetInspectorCity), text: Binding(get: { instance.city ?? "" }, set: {
                let city = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                instance.city = city.isEmpty ? nil : $0
            }))
        }
        if instance.kind == .photo {
            let choose = instance.photoSource.map { URL(fileURLWithPath: $0).lastPathComponent }
                ?? text(.widgetInspectorChoosePhoto)
            Button(choose) {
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
                Text(formatText(.widgetInspectorRefreshEvery, values: [
                    "seconds": "\(Int(instance.refreshInterval ?? (isPhoto ? 8 : 1800)))",
                ]))
            }
        }
        if instance.kind == .systemTelemetry {
            Divider()
            Text(text(.widgetInspectorTelemetryRows)).font(.caption.weight(.semibold))
            ForEach(TelemetryRow.allCases, id: \.self) { row in
                Toggle(rowTitle(row), isOn: rowBinding(row))
            }
            Text(text(.widgetInspectorTelemetryRowsNote))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle(text(.widgetInspectorCriticalAlert), isOn: Binding(
                get: { instance.criticalAlertMinutes != nil },
                set: { isOn in
                    instance.criticalAlertMinutes = isOn ? 5 : nil
                    if isOn { TelemetryAlertNotifier.requestAuthorization() }
                }
            ))
            if let minutes = instance.criticalAlertMinutes {
                Stepper(value: Binding(
                    get: { instance.criticalAlertMinutes ?? 5 },
                    set: { instance.criticalAlertMinutes = $0 }
                ), in: 1...60, step: 1) {
                    Text(formatText(.widgetInspectorCriticalAfter, values: [
                        "minutes": "\(Int(minutes.rounded()))",
                    ]))
                }
            }
        }
    }
}
