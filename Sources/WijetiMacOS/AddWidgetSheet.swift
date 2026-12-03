import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WijetiCore

/// Unified "Add Widget" Obsidian Bento modal sheet supporting Remote URL/GitHub import,
/// Local File/Zip drag-and-drop, and 1-click Quick Picks.
struct AddWidgetSheet: View {
    enum SourceTab: String, CaseIterable, Identifiable {
        case url = "From URL / GitHub"
        case local = "Local File / Zip"
        case quickPicks = "Quick Picks"
        var id: String { rawValue }
    }

    @ObservedObject var model: WidgetLibraryModel
    let onBrowseCommunity: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var tab: SourceTab = .url
    @State private var dropTargeted = false

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(WijetiL10n.localized(.addWidgetSheetTitle))
                        .font(.title3.weight(.semibold))
                    Text("Install a third-party widget from GitHub, a .zip/.jsx file, or bundled originals.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            BentoPillPicker(options: SourceTab.allCases, selection: $tab, label: \.rawValue)

            switch tab {
            case .url:
                urlImportPane
            case .local:
                localImportPane
            case .quickPicks:
                quickPicksPane
            }

            if !model.addWidgetMessage.isEmpty {
                Text(model.addWidgetMessage)
                    .font(.caption)
                    .foregroundStyle(AppColor.skyText(isDark: isDark))
                    .lineLimit(2)
            }

            Divider().overlay(AppColor.bentoHairline(isDark: isDark))

            HStack {
                BentoActionButton(title: WijetiL10n.localized(.installedBrowseCommunityButton), symbol: "square.grid.2x2") {
                    dismiss()
                    onBrowseCommunity()
                }
                Spacer()
                BentoActionButton(title: WijetiL10n.localized(.genericDone)) {
                    dismiss()
                }
            }
        }
        .padding(18)
        .frame(width: 530, height: 420)
        .background(AppColor.bentoCanvas(isDark: isDark))
    }

    private var urlImportPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("GitHub repository URL, .widget.zip link, or raw .jsx / .html URL")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                TextField("https://github.com/user/my-widget or https://…/widget.zip", text: $model.addWidgetURLText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        if !model.addWidgetURLText.trimmingCharacters(in: .whitespaces).isEmpty {
                            model.installWidgetFromURL(model.addWidgetURLText)
                        }
                    }

                BentoActionButton(
                    title: model.addWidgetBusy ? "Installing…" : "Download & Install",
                    symbol: "arrow.down.circle.fill",
                    prominent: true
                ) {
                    model.installWidgetFromURL(model.addWidgetURLText)
                }
                .disabled(model.addWidgetBusy || model.addWidgetURLText.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("SUPPORTED SOURCES")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.tertiary)
                Text("• GitHub repos (`https://github.com/owner/widget`) — auto-downloads main or master zip")
                Text("• Direct `.widget.zip` or Übersicht `.zip` release archives")
                Text("• Single `.jsx`, `.js`, `.coffee`, or `.html` widget files")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bentoCardSurface(radius: 12)

            Spacer(minLength: 0)
        }
    }

    private var localImportPane: some View {
        VStack(spacing: 12) {
            VStack(spacing: 8) {
                Image(systemName: "arrow.down.doc")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(AppColor.skyText(isDark: isDark))
                Text("Drop a .widget folder, .zip archive, .jsx, .coffee, or .html file")
                    .font(.callout.weight(.medium))
                Text("Widgets are copied cleanly into your Wijeti widgets folder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                BentoActionButton(title: "Choose Files…", symbol: "folder", prominent: true) {
                    model.chooseFilesToImport()
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(dropTargeted ? AppColor.skyAccent.opacity(0.12) : AppColor.bentoCard(isDark: isDark))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        dropTargeted ? AppColor.skyAccent : AppColor.bentoHairlineStrong(isDark: isDark),
                        style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                    )
            )
            .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                let group = DispatchGroup()
                var urls: [URL] = []
                let lock = NSLock()
                for provider in providers where provider.hasItemConformingToTypeIdentifier("public.file-url") {
                    group.enter()
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        if let url { lock.lock(); urls.append(url); lock.unlock() }
                        group.leave()
                    }
                }
                guard !providers.isEmpty else { return false }
                group.notify(queue: .main) {
                    model.importDropped(urls)
                    dismiss()
                }
                return true
            }
        }
    }

    private var quickPicksPane: some View {
        let picks = model.communityCatalog.widgets.filter(\.isKatiKati)
        return ScrollView {
            VStack(spacing: 8) {
                ForEach(picks) { widget in
                    let onDesktop = model.isCommunityWidgetInstalled(widget)
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(widget.name)
                                .font(.callout.weight(.semibold))
                            Text(widget.description)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if onDesktop {
                            AppStatusBadge(text: "On Desktop", tone: .positive)
                        } else {
                            BentoActionButton(title: "Add", symbol: "plus", prominent: true) {
                                model.installCommunityWidget(widget)
                            }
                        }
                    }
                    .padding(10)
                    .bentoCardSurface(radius: 10)
                }
            }
        }
    }
}

/// Command safety prompt shown before installing a non-bundled community widget with
/// `network`, `destructive`, or unreviewed shell commands.
struct CommunityCommandReviewSheet: View {
    let widget: CommunityWidget
    let onApprove: () -> Void
    let onCancel: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        let riskTone: AppTone = widget.commandRisk == "destructive" ? .negative : .warning
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "terminal")
                    .foregroundStyle(riskTone.color)
                Text("Review Shell Command Before Installing")
                    .font(.headline)
                Spacer()
                AppStatusBadge(text: widget.riskLabel, tone: riskTone)
            }

            Text("“\(widget.name)” by \(widget.author) runs the shell command below on a schedule. Confirm you trust this command before installing it.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                Text(widget.command ?? "")
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(maxHeight: 110)
            .background(RoundedRectangle(cornerRadius: 8).fill(AppColor.bentoStageWell(isDark: isDark)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(AppColor.bentoHairline(isDark: isDark), lineWidth: 1))

            HStack {
                Spacer()
                BentoActionButton(title: WijetiL10n.localized(.settingsCancel)) {
                    onCancel()
                }
                BentoActionButton(title: "Install & Run", symbol: "checkmark.circle.fill", prominent: true) {
                    onApprove()
                }
            }
        }
        .padding(18)
        .frame(width: 460)
        .background(AppColor.bentoCanvas(isDark: isDark))
    }
}
