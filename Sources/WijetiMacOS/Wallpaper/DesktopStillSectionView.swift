import SwiftUI
import WijetiCore

/// Still picture pack, lock screen cards toggle, and schedule notes.
struct DesktopStillSectionView: View {
    @ObservedObject var model: DesktopPictureModel

    var body: some View {
        VStack(alignment: .leading, spacing: AppMetrics.sectionSpacing) {
            pictureCard
            systemCacheCard
            lockScreenCard
            followsCard
        }
    }

    private var pictureCard: some View {
        PaneCard(
            title: "Picture pack",
            note: "Off is the default and touches nothing. Turning it off again puts your own pictures back on every display. This is the still engine; it is turned off automatically when live video is on."
        ) {
            Picker("Follow", selection: Binding(
                get: { model.mode },
                set: { model.setMode($0) }
            )) {
                ForEach(WallpaperMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack(spacing: 10) {
                Button(model.folder.isEmpty ? "Choose Folder…" : "Change Folder…") {
                    model.chooseFolder()
                }
                .buttonStyle(.bordered)
                Button("Show in Finder") { model.revealFolder() }
                    .buttonStyle(.bordered)
                    .disabled(model.folder.isEmpty)
                if !model.folder.isEmpty {
                    Button("Use the Built-in Pack") { model.clearFolder() }
                        .buttonStyle(.bordered)
                }
                Spacer(minLength: 0)
            }

            Text(model.summary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !model.restoreMessage.isEmpty {
                Text(model.restoreMessage)
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !model.folder.isEmpty {
                Text((model.folder as NSString).abbreviatingWithTildeInPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.folder)
            }
        }
    }

    private var systemCacheCard: some View {
        PaneCard(
            title: "macOS Wallpaper Cache",
            note: "macOS stores an uncompressed bitmap for each desktop picture you apply. Wijeti automatically trims stale copies above 250 MB and keeps the active display pictures intact."
        ) {
            HStack(spacing: 10) {
                Text("Cached: \(DesktopPictureModel.bytesText(model.systemCacheBytes)) (\(model.systemCacheFileCount) file(s))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Clear Cache") { model.clearSystemWallpaperCache() }
                    .disabled(model.isClearingSystemCache || model.systemCacheReclaimableBytes == 0)
            }

            if !model.systemCacheMessage.isEmpty {
                Text(model.systemCacheMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var lockScreenCard: some View {
        PaneCard(
            title: "Lock screen",
            note: "macOS has no third-party lock-screen widget API, so these cards are drawn over the lock UI by a panel the system will show while locked. They sit wherever you place them in the studio, within limits that keep them clear of the clock and the password field, and stay hidden during Fast User Switching and before login."
        ) {
            Toggle("Show the lock-screen cards", isOn: Binding(
                get: { model.lockScreenEnabled },
                set: { model.setLockScreenEnabled($0) }
            ))

            Picker("Event detail", selection: Binding(
                get: { model.lockScreenDetail },
                set: { model.setLockScreenDetail($0) }
            )) {
                Text("Busy only").tag(LockScreenDetail.busyOnly)
                Text("Titles").tag(LockScreenDetail.titles)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(!model.lockScreenEnabled)
            .help("Busy only hides event names until you are back in; Titles shows them on the lock surface.")

            VStack(alignment: .leading, spacing: 6) {
                Text("Cards")
                    .font(.callout.weight(.medium))
                ForEach(LockScreenWidget.allCases) { widget in
                    Toggle(widget.title, isOn: Binding(
                        get: { model.lockScreenWidgets.contains(widget) },
                        set: { model.setLockScreenWidget(widget, enabled: $0) }
                    ))
                    .toggleStyle(.checkbox)
                    .disabled(!model.lockScreenEnabled)
                    .help(widget.detail)
                }
            }
            .padding(.top, 4)

            HStack(spacing: 8) {
                Button("Design…") { model.openLockScreenStudio() }
                    .disabled(!model.lockScreenEnabled)
                    .help("Choose cards, place them on a live preview, and apply a preset.")
                Text("Cards, placement and size.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 2)
        }
    }

    private var followsCard: some View {
        PaneCard(
            title: "How it follows",
            note: "A pack names its pictures after the five phases (dawn, day, golden, dusk, night) and may add sky files such as rain.jpg or snow.jpg. default.jpg is the fallback."
        ) {
            Text("Time uses the sun where you are; Weather uses the local sky. Wijeti repaints at each phase boundary and when the display layout changes. It never repaints on a timer.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
