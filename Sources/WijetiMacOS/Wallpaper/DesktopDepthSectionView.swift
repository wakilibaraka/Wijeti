import SwiftUI
import WijetiCore

/// 4-layer Depth Scenes wallpaper, clock styling, and companion HUD controls.
struct DesktopDepthSectionView: View {
    @ObservedObject var model: DesktopPictureModel

    private var activeIsCustom: Bool {
        model.depth.customPacks.contains(where: { $0.id == model.depth.activePackID })
    }

    var body: some View {
        PaneCard(
            title: "Depth scenes (4-layer)",
            note: "Base wallpaper → customizable Depth Clock → foreground subject cutout → companion HUD and pinned Music Dock. Turning this on turns Video and Still wallpaper off."
        ) {
            Toggle("Depth wallpaper & companion suite", isOn: Binding(
                get: { model.depth.hasActiveDisplays },
                set: { model.setDepthEnabled($0) }
            ))

            SettingsPickerRow(title: "Default scene") {
                Picker("Default scene", selection: Binding(
                    get: { model.depth.activePackID },
                    set: { model.setDepthPack($0) }
                )) {
                    ForEach(model.depthPacks) { pack in
                        Text(pack.isCustom ? "\(pack.name) (Custom)" : pack.name).tag(pack.id)
                    }
                }
                .labelsHidden()
            }

            if model.connectedDisplays.count > 1 {
                ForEach(model.connectedDisplays, id: \.uuid) { display in
                    SettingsPickerRow(title: display.name) {
                        Picker(display.name, selection: Binding(
                            get: { model.depth.displaySceneAssignments[display.uuid] ?? model.depth.preset(forDisplayUUID: display.uuid)?.packId ?? "__default__" },
                            set: { value in
                                model.setDisplaySceneAssignment(
                                    displayUUID: display.uuid,
                                    packID: value == "__default__" ? nil : value
                                )
                            }
                        )) {
                            Text("Follow default").tag("__default__")
                            ForEach(model.depthPacks) { pack in
                                Text(pack.name).tag(pack.id)
                            }
                        }
                        .labelsHidden()
                    }
                }
            }

            HStack(spacing: 8) {
                Button("Attach Custom Photo…") { model.importCustomDepthPhoto() }
                    .disabled(model.depthBusy)
                Button("Import 4-Phase Folder…") { model.importCustomDepthFolder() }
                    .disabled(model.depthBusy)
                if activeIsCustom {
                    Button("Custom Mask PNG…") { model.setCustomMaskOverride() }
                    Button("Remove", role: .destructive) { model.deleteActiveCustomPack() }
                }
                Spacer(minLength: 0)
            }

            if !model.depthMessage.isEmpty {
                Text(model.depthMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            SettingsPickerRow(title: "Time of day") {
                Picker("Time of day", selection: Binding(
                    get: { model.depth.phaseOverride?.rawValue ?? "auto" },
                    set: { raw in
                        model.updateDepth({
                            $0.phaseOverride = raw == "auto" ? nil : DepthPhaseKind(rawValue: raw)
                            if raw != "auto" { $0.scrubberMinutes = nil }
                        }, animated: true)
                    }
                )) {
                    Text("Auto Live").tag("auto")
                    ForEach(DepthPhaseKind.allCases) { phase in
                        Text(phase.title).tag(phase.rawValue)
                    }
                }
                .labelsHidden()
            }

            HStack(spacing: 12) {
                Toggle("Preview time scrubber", isOn: Binding(
                    get: { model.depth.scrubberMinutes != nil },
                    set: { on in
                        model.updateDepth({
                            $0.scrubberMinutes = on ? 9 * 60 + 19 : nil
                            if on { $0.phaseOverride = nil }
                        }, animated: true)
                    }
                ))
                if let minutes = model.depth.scrubberMinutes {
                    Slider(
                        value: Binding(
                            get: { Double(minutes) },
                            set: { val in
                                model.updateDepth({
                                    $0.phaseOverride = nil
                                    $0.scrubberMinutes = Int(val.rounded())
                                }, animated: false)
                            }
                        ),
                        in: 0...1439,
                        step: 15
                    )
                    Text(DepthWallpaperSettings.formattedClockTime(minutes: minutes, use24Hour: true))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 48, alignment: .trailing)
                }
            }

            Divider()

            SettingsPickerRow(title: "Clock font") {
                Picker("Clock font", selection: Binding(
                    get: { model.depth.clockStyle.fontFamily },
                    set: { font in model.updateDepth { $0.clockStyle.fontFamily = font } }
                )) {
                    ForEach(DepthClockFont.allCases) { font in
                        Text(font.title).tag(font)
                    }
                }
                .labelsHidden()
            }

            SliderRow(
                title: "Clock size",
                value: model.depth.clockStyle.fontSizeVw,
                range: 12...32,
                step: 1,
                valueText: "\(Int(model.depth.clockStyle.fontSizeVw)) vw"
            ) { val in
                model.updateDepth { $0.clockStyle.fontSizeVw = val }
            }

            SliderRow(
                title: "Clock opacity",
                value: model.depth.clockStyle.opacity * 100,
                range: 20...100,
                step: 2,
                valueText: "\(Int((model.depth.clockStyle.opacity * 100).rounded()))%"
            ) { val in
                model.updateDepth { $0.clockStyle.opacity = val / 100.0 }
            }

            SliderRow(
                title: "Clock vertical offset",
                value: model.depth.clockStyle.offsetYPercent,
                range: -25...25,
                step: 1,
                valueText: "\(Int(model.depth.clockStyle.offsetYPercent))%"
            ) { val in
                model.updateDepth { $0.clockStyle.offsetYPercent = val }
            }

            HStack(spacing: 16) {
                Toggle("Depth mask occlusion", isOn: Binding(
                    get: { model.depth.clockStyle.depthOcclusionEnabled },
                    set: { on in model.updateDepth { $0.clockStyle.depthOcclusionEnabled = on } }
                ))
                Toggle("Auto sky tint", isOn: Binding(
                    get: { model.depth.clockStyle.autoTint },
                    set: { on in model.updateDepth { $0.clockStyle.autoTint = on } }
                ))
                Toggle("24-hour", isOn: Binding(
                    get: { model.depth.clockStyle.use24Hour },
                    set: { on in model.updateDepth { $0.clockStyle.use24Hour = on } }
                ))
            }

            Divider()

            HStack(spacing: 14) {
                Toggle("Top-center weather/date", isOn: Binding(
                    get: { model.depth.companions.showTopCenterPill },
                    set: { on in model.updateDepth { $0.companions.showTopCenterPill = on } }
                ))
                Toggle("Battery bar", isOn: Binding(
                    get: { model.depth.companions.showBatteryWidget },
                    set: { on in model.updateDepth { $0.companions.showBatteryWidget = on } }
                ))
                Toggle("Monthly calendar", isOn: Binding(
                    get: { model.depth.companions.showCalendarWidget },
                    set: { on in model.updateDepth { $0.companions.showCalendarWidget = on } }
                ))
            }

            HStack(spacing: 14) {
                Toggle("Music dock", isOn: Binding(
                    get: { model.depth.companions.showMusicDock },
                    set: { on in model.updateDepth { $0.companions.showMusicDock = on } }
                ))
                Toggle("Pin to bottom-center", isOn: Binding(
                    get: { model.depth.companions.musicDockPinnedToReference },
                    set: { on in model.updateDepth { $0.companions.musicDockPinnedToReference = on } }
                ))
                Toggle("Preview when idle", isOn: Binding(
                    get: { model.depth.companions.previewMusicDockWhenIdle },
                    set: { on in model.updateDepth { $0.companions.previewMusicDockWhenIdle = on } }
                ))
            }

            SettingsPickerRow(title: "Music dock theme") {
                Picker("Music dock theme", selection: Binding(
                    get: { model.depth.companions.musicDockTheme },
                    set: { theme in model.updateDepth { $0.companions.musicDockTheme = theme } }
                )) {
                    ForEach(MusicDockTheme.allCases) { theme in
                        Text(theme.title).tag(theme)
                    }
                }
                .labelsHidden()
            }

            SettingsPickerRow(title: "When nothing is playing") {
                Picker("When nothing is playing", selection: Binding(
                    get: { model.depth.companions.musicDockIdleBehavior },
                    set: { behavior in model.updateDepth { $0.companions.musicDockIdleBehavior = behavior } }
                )) {
                    ForEach(MusicDockIdleBehavior.allCases) { behavior in
                        Text(behavior.title).tag(behavior)
                    }
                }
                .labelsHidden()
            }

            SettingsPickerRow(title: "Companion displays") {
                Picker("Companion displays", selection: Binding(
                    get: { model.depth.companions.displayPolicy },
                    set: { policy in model.updateDepth { $0.companions.displayPolicy = policy } }
                )) {
                    ForEach(CompanionDisplayPolicy.allCases) { policy in
                        Text(policy.title).tag(policy)
                    }
                }
                .labelsHidden()
            }
        }
    }
}
