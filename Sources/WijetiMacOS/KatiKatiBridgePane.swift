import SwiftUI
import WijetiCore

/// Embedded KatiKati Bridge & Surface Delegation pane inside the unified Wijeti Studio.
struct KatiKatiBridgePane: View {
    @ObservedObject var model: WidgetLibraryModel
    let bridge: BridgeHost
    let onNavigate: (WidgetLibraryModel.StudioSection) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var peerStatus: BridgePeerStatus = .notInstalled
    @State private var delegatedSurfaces: [BridgeSurface] = []
    @State private var statusMessage = ""

    private var isDark: Bool { colorScheme == .dark }

    private var assessment: TakeoverAssessment {
        TakeoverAssessment(peerStatus: peerStatus, delegatedSurfaces: delegatedSurfaces)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppMetrics.sectionSpacing) {
                AppPaneHeading(
                    title: "KatiKati Bridge & Hand-Off",
                    subtitle: "Coordinates wallpaper, desktop widgets, and lock screen ownership between Wijeti and KatiKati."
                )

                peerCard

                if assessment.needsTakeover {
                    overlapBanner
                }

                surfacesCard

                if !katikatiPresets.isEmpty {
                    domesticatedCard
                }
            }
            .padding(AppMetrics.windowGutter)
        }
        .background(AppColor.bentoCanvas(isDark: isDark))
        .onAppear { refresh() }
    }

    private func refresh() {
        peerStatus = bridge.katiKatiStatus()
        delegatedSurfaces = bridge.katiKatiState?.delegatedSurfaces ?? []
    }

    private var peerCard: some View {
        HStack(spacing: 12) {
            AppStatusBadge(
                text: peerLabel,
                tone: peerStatus == .running ? .positive : .neutral,
                symbol: peerStatus == .running ? "dot.radiowaves.left.and.right" : "pause.circle"
            )
            VStack(alignment: .leading, spacing: 2) {
                Text("Bridge Directory")
                    .font(.callout.weight(.medium))
                Text(bridge.paths.directory.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button("Refresh") { refresh() }
                .controlSize(.small)
            Button("Open KatiKati") { TakeoverWindowController.openKatiKati() }
                .controlSize(.small)
        }
        .padding(14)
        .bentoCardSurface()
    }

    private var overlapBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(AppTone.warning.color)
            VStack(alignment: .leading, spacing: 2) {
                Text("Contested surfaces detected")
                    .font(.callout.weight(.semibold))
                Text("Both apps can paint \(assessment.overlap.map(\.title).joined(separator: " & ")). Hand them to Wijeti to avoid overlap.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Take Over Contested") {
                let surfaces = assessment.overlap.map(\.bridgeSurface)
                TakeoverHandoff.delegateToWijeti(surfaces)
                bridge.claim(surfaces)
                statusMessage = "Handed contested surfaces to Wijeti."
                refresh()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(AppTone.warning.fill)
        )
    }

    private var surfacesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Surface Ownership")
                .font(.headline)

            ForEach(TakeoverSurface.allCases) { surface in
                let owned = delegatedSurfaces.contains(surface.bridgeSurface)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(surface.title)
                            .font(.callout.weight(.medium))
                        Text(surface.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    AppStatusBadge(
                        text: owned ? "Wijeti Owns" : "KatiKati Owns",
                        tone: owned ? .positive : .warning
                    )
                    if !owned {
                        Button("Take Over") {
                            TakeoverHandoff.delegateToWijeti([surface.bridgeSurface])
                            bridge.claim([surface.bridgeSurface])
                            statusMessage = "Delegated \(surface.title) to Wijeti."
                            refresh()
                        }
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 4)
                if surface != TakeoverSurface.allCases.last {
                    Divider()
                }
            }

            if !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .bentoCardSurface()
    }

    private var katikatiPresets: [Preset] {
        model.catalog.presets.filter { $0.id.lowercased().contains("katikati") }
    }

    private var domesticatedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(WijetiL10n.localized(.katikatiBuiltInWidgetsTitle))
                    .font(.headline)
                Spacer()
                Button("Browse All Widgets") {
                    onNavigate(.allWidgets)
                }
                .controlSize(.small)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
                ForEach(katikatiPresets) { preset in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(preset.title)
                            .font(.callout.weight(.semibold))
                        Text(preset.description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        HStack {
                            Spacer()
                            Button(model.installedPresetIDs.contains(preset.id) ? "Installed" : "Preview") {
                                model.select(preset)
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppColor.bentoElevated(isDark: isDark), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .padding(14)
        .bentoCardSurface()
    }

    private var peerLabel: String {
        switch peerStatus {
        case .running: return "KatiKati Running"
        case .stopped: return "KatiKati Stopped"
        case .notInstalled: return "Not Installed"
        }
    }
}
