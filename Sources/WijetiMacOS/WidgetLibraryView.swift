import AppKit
import SwiftUI
import WebKit
import WijetiCore

// MARK: - Unified 3-Zone Obsidian Bento Studio View

/// Main Wijeti window content: a `210pt` Left Navigation Rail (`STUDIO`, `WIDGETS`, `SYSTEM`,
/// `SCENE PRESETS`), fluid Center Workspace (`48pt` contextual sub-tabs + `⌘K` search + active view),
/// and a collapsible `280pt` Right Contextual Live Inspector (`Layer Inspector`).
struct WidgetLibraryView: View {
    @ObservedObject var model: WidgetLibraryModel

    private static let gutter = AppMetrics.paneGutter
    private static let radius = AppMetrics.cardRadius
    private static let cardRadius = AppMetrics.smallRadius

    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("library.viewMode") private var viewMode = "grid"

    @State private var contentWidth: CGFloat = 1360
    @State private var sidebarOpen = true
    @State private var searchPopoverOpen = false
    @FocusState private var searchFocused: Bool

    private var isDark: Bool { colorScheme == .dark }

    private var currentDisplaySize: CGSize {
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let frame = screen?.frame, frame.width > 1, frame.height > 1 else {
            return CGSize(width: 1440, height: 900)
        }
        return frame.size
    }

    private var isCompact: Bool {
        contentWidth > 0 && contentWidth < AppMetrics.librarySideBySideMinimum
    }

    private var showsRightInspector: Bool {
        (model.inspectorVisible && !isCompact) || (model.selectedPreset != nil && isCompact)
    }

    private var formattedInspectorTime: String {
        model.desktopPicture.depth.scrubberMinutes.map {
            DepthWallpaperSettings.formattedClockTime(
                minutes: $0,
                use24Hour: model.desktopPicture.depth.clockStyle.use24Hour
            )
        } ?? "9:19"
    }

    var body: some View {
        HStack(spacing: 0) {
            if sidebarOpen && !isCompact {
                leftNavigationRail
                Divider().overlay(AppColor.bentoHairline(isDark: isDark))
            }

            VStack(spacing: 0) {
                centerTopBar
                Divider().overlay(AppColor.bentoHairline(isDark: isDark))
                GeometryReader { proxy in
                    detailContent(in: proxy.size)
                }
                .background(AppColor.bentoCanvas(isDark: isDark))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showsRightInspector {
                Divider().overlay(AppColor.bentoHairline(isDark: isDark))
                RightContextualInspectorView(
                    model: model,
                    desktop: model.desktopPicture,
                    formattedTime: formattedInspectorTime,
                    previewContent: { AnyView(preview) },
                    bundledWidgetActions: { preset in AnyView(inspectorActions(preset)) },
                    bulkPanel: { AnyView(bulkPanel) },
                    customInspectorPanel: { widget in AnyView(customInspector(widget)) }
                )
            }
        }
        .background(widthReader)
        .background(AppColor.bentoCanvas(isDark: isDark))
        .frame(minWidth: AppMetrics.libraryMinimum.width, minHeight: AppMetrics.libraryMinimum.height)
        .onDrop(of: [.fileURL], isTargeted: $model.isDropTargeted) { providers in
            handleDrop(providers)
        }
        .overlay { dropOverlay }
        .overlay(alignment: .bottom) { toast }
        .animation(.easeInOut(duration: 0.15), value: model.isDropTargeted)
        .sheet(item: $model.customizing) { target in
            CustomizeSheet(
                target: target,
                categories: model.assignableCategories,
                onSave: { model.saveCustomization($0) },
                onSkip: { model.skipCustomization() }
            )
        }
        .sheet(isPresented: $model.showAddWidgetSheet) {
            AddWidgetSheet(model: model) {
                applySection(.allWidgets)
            }
        }
        .sheet(item: $model.pendingCommandReviewWidget) { widget in
            CommunityCommandReviewSheet(
                widget: widget,
                onApprove: {
                    let approved = widget
                    model.pendingCommandReviewWidget = nil
                    model.installCommunityWidget(approved, bypassReview: true)
                },
                onCancel: {
                    model.pendingCommandReviewWidget = nil
                }
            )
        }
        .alert(model.popupTitle, isPresented: $model.showPopup) {
            Button(model.popupActionLabel) { model.popupAction?() }
            Button(WijetiL10n.localized(.settingsCancel), role: .cancel) {}
        } message: {
            Text(model.popupMessage)
        }
        // Hidden keyboard shortcut buttons for ⌘K search and ⌘E layout editing
        .background {
            Button("") { searchFocused = true }
                .keyboardShortcut("k", modifiers: .command)
                .hidden()
            Button("") { model.toggleLayoutEditing() }
                .keyboardShortcut("e", modifiers: .command)
                .hidden()
        }
    }

    private var widthReader: some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear { contentWidth = proxy.size.width }
                .onChange(of: proxy.size.width) { _, width in contentWidth = width }
        }
    }

    // MARK: - Zone 1: Left Navigation Rail (210pt)

    private var leftNavigationRail: some View {
        let appVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0"
        return VStack(alignment: .leading, spacing: 0) {
            // Clearance for native macOS traffic lights under .fullSizeContentView
            Spacer().frame(height: 32)

            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(AppGradient.brand)
                    .frame(width: 26, height: 26)
                    .overlay {
                        Image(systemName: "square.grid.2x2.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color(red: 0.02, green: 0.07, blue: 0.10))
                    }
                Text("Wijeti")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("v\(appVersion.split(separator: "-").first.map(String.init) ?? appVersion)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(AppColor.bentoPill(isDark: isDark)))
                Spacer(minLength: 4)
                VideoStatusDot(telemetry: model.desktopPicture.videoTelemetry)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)

            Divider().overlay(AppColor.bentoHairline(isDark: isDark))

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    railSectionHeader(WijetiL10n.localized(.studioSectionTitle)) {
                        railNavButton(.home, title: WijetiL10n.localized(.studioHomeSidebar), symbol: "house")
                        railNavButton(.wallpapers, title: WijetiL10n.localized(.widgetLibraryWallpaperSection), symbol: "photo.on.rectangle.angled")
                        railNavButton(.lockScreen, title: WijetiL10n.localized(.studioLockScreenSidebar), symbol: "lock.rectangle.stack")
                        railNavButton(.dynamicCreator, title: WijetiL10n.localized(.widgetLibraryDynamicCreatorSection), symbol: "sun.horizon")
                    }

                    let totalWidgets = max(model.communityCatalog.widgets.count, model.catalog.presets.count)
                    let kkCount = model.communityCatalog.widgets.filter(\.isKatiKati).count
                    railSectionHeader(WijetiL10n.localized(.widgetSectionLibrary)) {
                        railNavButton(.allWidgets, title: WijetiL10n.localized(.studioCommunitySidebar), symbol: "square.grid.2x2", badge: "\(totalWidgets)")
                        railNavButton(.katikatiOriginals, title: "KatiKati Originals", symbol: "star.fill", badge: "\(max(kkCount, 6))", badgePositive: true)
                        railNavButton(.installedWidgets, title: WijetiL10n.localized(.widgetLibraryInstalledSidebar), symbol: "checkmark.circle", badge: "\(model.installed.count)")
                    }

                    railSectionHeader(WijetiL10n.localized(.studioSystemSection)) {
                        let peer = model.bridgeHost.katiKatiStatus()
                        let delegated = model.bridgeHost.katiKatiState?.delegatedSurfaces ?? []
                        let overlap = TakeoverAssessment(peerStatus: peer, delegatedSurfaces: delegated).needsTakeover
                        railNavButton(
                            .katikatiBridge,
                            title: WijetiL10n.localized(.studioKatiKatiBridgeSidebar),
                            symbol: "arrow.left.arrow.right.square",
                            badge: overlap ? "Overlap" : (peer == .running ? "Synced" : "Idle"),
                            badgeWarn: overlap,
                            badgePositive: !overlap && peer == .running
                        )
                        railNavButton(
                            .settings,
                            title: WijetiL10n.localized(.settingsTitle),
                            symbol: "gearshape"
                        )
                    }

                    railSectionHeader("Scene Presets") {
                        VStack(spacing: 3) {
                            ForEach(model.scenePresets) { preset in
                                let active = model.activeScenePresetID == preset.id
                                Button {
                                    model.applyScenePreset(preset.id)
                                    applySection(.home)
                                } label: {
                                    HStack(spacing: 8) {
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(Color(wijetiHex: preset.swatchHex, fallback: AppColor.skyAccent))
                                            .frame(width: 10, height: 10)
                                        Text(preset.name)
                                            .font(.system(size: 12))
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(active ? AppColor.bentoPill(isDark: isDark) : Color.clear)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(active ? AppColor.bentoHairlineStrong(isDark: isDark) : Color.clear, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        VStack(spacing: 5) {
                            Button("+ Save Current Theme") {
                                model.saveCurrentScenePreset()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)

                            HStack(spacing: 5) {
                                Button("Export") { model.exportScenePresetJSON() }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .frame(maxWidth: .infinity)
                                Button("Import") { model.importScenePresetJSON() }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .frame(maxWidth: .infinity)
                            }
                            HStack(spacing: 5) {
                                Button("Theme…") { model.exportThemeBundle() }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .frame(maxWidth: .infinity)
                                    .help("Export this look as one shareable .wijeti file")
                                Button("Import Theme…") { model.importThemeBundle() }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .frame(maxWidth: .infinity)
                                    .help("Open a .wijeti theme from someone else")
                            }
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }
        }
        .frame(width: 220)
        .background(AppColor.bentoRail(isDark: isDark))
    }

    private func railSectionHeader<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 8)
                .padding(.bottom, 2)
            content()
        }
    }

    private func railNavButton(
        _ section: WidgetLibraryModel.StudioSection,
        title: String,
        symbol: String,
        badge: String? = nil,
        badgeWarn: Bool = false,
        badgePositive: Bool = false
    ) -> some View {
        let selected = model.selectedSection == section
        return Button {
            applySection(section)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(selected ? AppColor.skyAccent : .secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let badge {
                    Text(badge)
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule().fill(
                                badgeWarn
                                    ? AppTone.warning.fill
                                    : (badgePositive ? AppTone.positive.fill : Color.primary.opacity(0.06))
                            )
                        )
                        .foregroundStyle(
                            badgeWarn
                                ? AppTone.warning.color
                                : (badgePositive ? AppTone.positive.color : .secondary)
                        )
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? AppColor.skyAccent.opacity(0.14) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? AppColor.skyAccent.opacity(0.30) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(badge ?? "")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    // MARK: - Zone 2 Top Bar (Contextual Sub-Tabs + Global ⌘K Search + Quick Toggles)

    private var centerTopBar: some View {
        HStack(spacing: 10) {
            if isCompact || !sidebarOpen {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { sidebarOpen.toggle() }
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .buttonStyle(.borderless)
                .padding(.leading, isCompact ? 68 : 0)
            }

            // The rail is the only navigation. The identical tab strip that used to sit here
            // was a second way to reach the same sections.
            Text(sectionLabel)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .frame(minWidth: 160, maxWidth: .infinity, alignment: .leading)

            // Global ⌘K Search Pill
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Search 555+ widgets…", text: $model.search)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($searchFocused)
                    .onSubmit {
                        if model.selectedSection == .home || model.selectedSection == .settings {
                            applySection(.allWidgets)
                        }
                    }
                    .onChange(of: model.search) { _, text in
                        searchPopoverOpen = !text.trimmingCharacters(in: .whitespaces).isEmpty
                    }
                    .accessibilityLabel("Search widgets")
                Text("⌘K")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(minWidth: 150, maxWidth: 220)
            .background(Capsule().fill(AppColor.bentoPill(isDark: isDark)))
            .overlay(Capsule().strokeBorder(AppColor.bentoHairlineStrong(isDark: isDark), lineWidth: 1))
            .popover(isPresented: $searchPopoverOpen, arrowEdge: .bottom) {
                globalSearchPopover
            }

            Toggle("Calm", isOn: $model.calmDesktop)
                .toggleStyle(.button)
                .controlSize(.small)
                .tint(model.calmDesktop ? AppColor.skyAccent : nil)
                .help("Calm Desktop: subtly dim desktop widgets")

            Button {
                model.toggleLayoutEditing()
            } label: {
                Text("Edit ⌘E")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Edit Desktop Layout (⌘E)")

            Button {
                model.inspectorVisible.toggle()
            } label: {
                Image(systemName: "sidebar.right")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(model.inspectorVisible ? AppColor.skyAccent : nil)
            .help("Toggle Right Live Inspector")
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
        .background(AppColor.bentoRail(isDark: isDark).opacity(0.9))
    }

    /// The current section, named once in the toolbar. The rail carries the navigation.
    private var sectionLabel: String {
        switch model.selectedSection {
        case .home: return "Overview"
        case .wallpapers: return "Wallpapers"
        case .lockScreen: return "Lock Screen"
        case .dynamicCreator: return "Dynamic Studio"
        case .allWidgets, .category: return "Widgets"
        case .katikatiOriginals: return "KatiKati Originals"
        case .installedWidgets: return "Installed"
        case .katikatiBridge: return "KatiKati Bridge"
        case .settings: return "Settings"
        }
    }

    private var globalSearchPopover: some View {
        let needle = model.search.trimmingCharacters(in: .whitespaces).lowercased()
        let sceneHits = model.scenePresets.filter { $0.name.lowercased().contains(needle) }.prefix(3)
        let commHits = model.communityCatalog.widgets.filter {
            $0.name.lowercased().contains(needle) || $0.author.lowercased().contains(needle) || $0.category.lowercased().contains(needle)
        }.prefix(6)

        return VStack(alignment: .leading, spacing: 6) {
            ForEach(sceneHits) { s in
                Button {
                    model.applyScenePreset(s.id)
                    searchPopoverOpen = false
                    applySection(.home)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.name).font(.callout.weight(.semibold))
                            Text("Whole-Mac Scene Preset").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        AppChip(text: "Scene")
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            ForEach(commHits) { w in
                Button {
                    model.selectCommunityWidget(w)
                    searchPopoverOpen = false
                    applySection(.allWidgets)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(w.name).font(.callout.weight(.semibold))
                            Text("\(w.category) · \(w.author)").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        AppChip(text: "Widget")
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if sceneHits.isEmpty && commHits.isEmpty {
                Text("No matching scenes or widgets.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(6)
            }
        }
        .padding(10)
        .frame(width: 300)
    }

    // MARK: - Detail Routing

    @ViewBuilder
    private func detailContent(in size: CGSize) -> some View {
        let width = max(size.width, 1)
        let height = max(size.height, 1)
        switch model.selectedSection {
        case .home, .settings:
            HomeCommandCenterView(
                model: model,
                desktop: model.desktopPicture,
                lockStudio: model.lockScreenStudio,
                probe: model.permissionProbe,
                bridge: model.bridgeHost,
                topology: model.topology,
                onNavigate: { applySection($0) }
            )
            .frame(width: width, height: height)
        case .wallpapers:
            DesktopPicturePane(model: model.desktopPicture) { tab in
                model.inspectorTab = tab
                model.inspectorVisible = true
            }
            .frame(width: width, height: height)
        case .lockScreen:
            LockScreenStudioView(
                model: model.lockScreenStudio,
                topology: model.topology,
                showsEmbeddedInspector: false
            )
            .frame(width: width, height: height)
        case .dynamicCreator:
            DynamicStudioView(model: model.dynamicStudio)
                .frame(width: width, height: height)
        case .katikatiBridge:
            KatiKatiBridgePane(
                model: model,
                bridge: model.bridgeHost,
                onNavigate: { applySection($0) }
            )
            .frame(width: width, height: height)
        case .installedWidgets, .category:
            browser
                .frame(width: width, height: height)
        case .allWidgets, .katikatiOriginals:
            if model.communityCatalog.widgets.isEmpty {
                browser
                    .frame(width: width, height: height)
            } else {
                communityGalleryPane
                    .frame(width: width, height: height)
            }
        }
    }

    private func applySection(_ section: WidgetLibraryModel.StudioSection) {
        if section == .settings {
            model.selectedSection = .settings
            model.showDynamicCreator = false
            model.selectedCategory = nil
            model.preferencesModel.reload()
            model.permissionProbe.refresh()
            model.settingsFocusRequestID += 1
            return
        }
        model.selectedSection = section
        model.showDynamicCreator = (section == .dynamicCreator)
        switch section {
        case .home:
            model.selectedCategory = nil
            model.homeScrollToTopRequestID += 1
        case .wallpapers, .lockScreen, .dynamicCreator, .katikatiBridge, .settings:
            model.selectedCategory = nil
        case .katikatiOriginals:
            model.communitySourceFilter = .katikati
            model.communityCategory = "All"
            model.communityLimit = 60
        case .installedWidgets:
            model.selectedCategory = nil
            model.showRecentFirst = true
        case .category(let category):
            model.selectedCategory = category
            model.showRecentFirst = false
        case .allWidgets:
            model.communitySourceFilter = .all
            model.selectedCategory = nil
            model.showRecentFirst = false
        }
    }

    // MARK: - 555+ Community & KatiKati Gallery (16:10 Dark-Gradient Cards)

    private var filteredCommunityWidgets: [CommunityWidget] {
        let needle = model.search.trimmingCharacters(in: .whitespaces).lowercased()
        return model.communityCatalog.widgets.filter { w in
            if model.selectedSection == .katikatiOriginals && !w.isKatiKati { return false }
            switch model.communitySourceFilter {
            case .all: break
            case .katikati: if !w.isKatiKati { return false }
            case .official: if !w.inOfficialRepo { return false }
            case .hosted: if !w.hosted { return false }
            case .installed:
                guard let b = model.matchingBundledPreset(for: w), model.isInstalled(b) else { return false }
            }
            if model.communityCategory != "All" && w.category != model.communityCategory { return false }
            if !needle.isEmpty {
                let hay = "\(w.name) \(w.author) \(w.description) \(w.category)".lowercased()
                if !hay.contains(needle) { return false }
            }
            return true
        }
        .sorted { ($0.featured ? 1 : 0, $1.name) > ($1.featured ? 1 : 0, $0.name) }
    }

    private var communityGalleryPane: some View {
        let isKatiKatiView = model.selectedSection == .katikatiOriginals
        let filtered = filteredCommunityWidgets
        let shown = Array(filtered.prefix(model.communityLimit))
        let total = model.communityCatalog.widgets.count
        let kkCount = model.communityCatalog.widgets.filter(\.isKatiKati).count

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(isKatiKatiView ? "KatiKati Originals" : "Community Widget Library")
                                .font(.title2.weight(.semibold))
                            if isKatiKatiView {
                                AppStatusBadge(text: "\(filtered.count)", tone: .positive)
                            }
                        }
                        Text(
                            isKatiKatiView
                                ? WijetiL10n.localized(.katikatiOriginalsSubtitle)
                                : "\(total) community widgets · \(kkCount) KatiKati Originals · \(model.catalog.presets.count) locally bundled presets"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    BentoActionButton(title: "Add Widget…", symbol: "plus", prominent: true) {
                        model.showAddWidgetSheet = true
                    }
                }

                if !isKatiKatiView {
                    // Source filter chips
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(WidgetLibraryModel.CommunitySourceFilter.allCases) { src in
                                let on = model.communitySourceFilter == src
                                Button {
                                    model.communitySourceFilter = src
                                    model.communityLimit = 60
                                } label: {
                                    Text(src.rawValue)
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(Capsule().fill(on ? AppColor.skyAccent.opacity(isDark ? 0.22 : 0.16) : AppColor.bentoPill(isDark: isDark)))
                                        .overlay(Capsule().strokeBorder(on ? AppColor.skyAccent.opacity(0.5) : AppColor.bentoHairline(isDark: isDark), lineWidth: 1))
                                        .foregroundStyle(on ? AppColor.skyText(isDark: isDark) : .secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.trailing, 20)
                    }

                    // Category chips (horizontally scrollable with smooth trailing edge fade)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            let cats = ["All"] + CommunityWidgetCatalog.preferredCategoryOrder
                            ForEach(cats, id: \.self) { cat in
                                let on = model.communityCategory == cat
                                Button {
                                    model.communityCategory = cat
                                    model.communityLimit = 60
                                } label: {
                                    Text(cat)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(Capsule().fill(on ? AppColor.mintAccent.opacity(isDark ? 0.22 : 0.16) : AppColor.bentoPill(isDark: isDark)))
                                        .overlay(Capsule().strokeBorder(on ? AppColor.mintAccent.opacity(0.5) : AppColor.bentoHairline(isDark: isDark), lineWidth: 1))
                                        .foregroundStyle(on ? AppColor.mintText(isDark: isDark) : .secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.trailing, 28)
                    }
                    .mask(
                        HStack(spacing: 0) {
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 28)
                        }
                    )
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 12)], spacing: 12) {
                    ForEach(shown) { widget in
                        communityCard(widget)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Widget grid")

                if shown.count < filtered.count {
                    HStack {
                        Text("Showing \(shown.count) of \(filtered.count) widgets")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Show 60 more") { model.communityLimit += 60 }
                            .controlSize(.small)
                        Button("Load all \(filtered.count)") { model.communityLimit = filtered.count }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                    .padding(.top, 6)
                }
            }
            .padding(18)
        }
    }

    private func categorySymbol(for category: String) -> String {
        let lower = category.lowercased()
        if lower.contains("clock") || lower.contains("calendar") { return "clock" }
        if lower.contains("weather") { return "cloud.sun" }
        if lower.contains("system") || lower.contains("telemetry") { return "cpu" }
        if lower.contains("music") || lower.contains("media") || lower.contains("playing") { return "music.note" }
        if lower.contains("network") { return "network" }
        if lower.contains("productivity") || lower.contains("task") { return "checklist" }
        if lower.contains("finance") || lower.contains("crypto") { return "chart.line.uptrend.xyaxis" }
        if lower.contains("developer") { return "chevron.left.forwardslash.chevron.right" }
        return "sparkles"
    }

    private func communityCard(_ w: CommunityWidget) -> some View {
        let selected = model.selectedCommunityWidget?.id == w.id
        let isOnDesktop = model.isCommunityWidgetInstalled(w)
        let isInstalling = model.installingWidgetIDs.contains(w.id)
        let thumbURL = model.resolveCommunityThumbnailURL(w.screenshot)

        let badgeText = isOnDesktop ? "On desktop" : (w.isKatiKati ? "KatiKati" : (model.matchingBundledPreset(for: w) != nil ? "Bundled" : (w.inOfficialRepo ? "Official" : "Community")))
        let badgeTone: AppTone = isOnDesktop ? .positive : (w.isKatiKati ? .positive : .accent)

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                model.selectCommunityWidget(w)
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    ZStack(alignment: .topTrailing) {
                        Color.clear
                            .aspectRatio(16 / 10, contentMode: .fit)
                            .overlay {
                                CachedThumbnailView(
                                    url: (thumbURL?.isFileURL == true) ? thumbURL : nil,
                                    maxPixelSize: 480
                                ) {
                                    LinearGradient(
                                        colors: isDark
                                            ? [Color(red: 0.118, green: 0.145, blue: 0.204), Color(red: 0.055, green: 0.067, blue: 0.094)]
                                            : [Color(red: 0.89, green: 0.91, blue: 0.95), Color(red: 0.83, green: 0.86, blue: 0.91)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                    .overlay {
                                        VStack(spacing: 6) {
                                            Image(systemName: categorySymbol(for: w.category))
                                                .font(.system(size: 24, weight: .light))
                                                .foregroundStyle(AppColor.skyText(isDark: isDark).opacity(0.75))
                                            Text(w.category.uppercased())
                                                .font(.system(size: 9.5, weight: .bold))
                                                .tracking(0.8)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                            .background(AppColor.bentoStageWell(isDark: isDark))
                            .clipped()

                        AppStatusBadge(text: badgeText, tone: badgeTone)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(8)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(w.name)
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                        Text(w.description.isEmpty ? "Community desktop widget." : w.description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .frame(minHeight: 30, alignment: .topLeading)
                    }
                    .padding(.horizontal, 11)
                    .padding(.top, 10)
                    .padding(.bottom, 6)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(w.name), \(w.category)")
            .accessibilityValue(w.description.isEmpty ? badgeText : "\(badgeText). \(w.description)")

            HStack {
                Text(w.author)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer()
                if isOnDesktop {
                    Button("Inspect") {
                        model.selectCommunityWidget(w)
                    }
                    .buttonStyle(.plain)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTone.positive.color)
                } else {
                    Button {
                        model.installCommunityWidget(w)
                    } label: {
                        Text(isInstalling ? "Installing…" : "+ Install")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppColor.skyText(isDark: isDark))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(AppColor.skyAccent.opacity(isDark ? 0.16 : 0.12)))
                            .overlay(Capsule().strokeBorder(AppColor.skyAccent.opacity(0.35), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(isInstalling)
                    .accessibilityLabel(isInstalling ? "Installing \(w.name)" : "Install \(w.name)")
                }
            }
            .padding(.horizontal, 11)
            .padding(.bottom, 10)
        }
        .bentoCardSurface(radius: 14, selected: selected)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Installed / Bundled Legacy Browser (Used when viewing Installed or Category or fallback)

    private struct LibraryItem: Identifiable {
        let key: String
        var id: String { key }
        let title: String
        let subtitle: String
        let category: String
        let preset: Preset?
        let widget: WidgetLibraryModel.Installed?
        var isCustom: Bool { preset == nil }
    }

    private var isInstalledSection: Bool {
        model.selectedSection == .installedWidgets || model.showRecentFirst
    }

    private var items: [LibraryItem] {
        if isInstalledSection {
            let needle = model.search.lowercased()
            return model.recentlyInstalled
                .filter { needle.isEmpty || $0.title.lowercased().contains(needle) }
                .map { widget in
                    let preset = widget.folder.flatMap { model.preset(forKey: $0) }
                    return LibraryItem(
                        key: widget.folder ?? widget.id,
                        title: widget.title,
                        subtitle: preset?.description ?? "Your widget",
                        category: preset?.category ?? widget.category ?? "Other",
                        preset: preset,
                        widget: widget
                    )
                }
        }
        let bundled = model.filteredPresets.map { preset in
            LibraryItem(
                key: preset.id, title: preset.title, subtitle: preset.description,
                category: preset.category, preset: preset, widget: model.installedWidget(for: preset)
            )
        }
        let custom = model.filteredCustomWidgets.map { widget in
            LibraryItem(
                key: widget.folder ?? widget.id, title: widget.title, subtitle: "Your widget",
                category: widget.category ?? "Other", preset: nil, widget: widget
            )
        }
        return bundled + custom
    }

    private var browser: some View {
        let items = self.items
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(isInstalledSection ? WijetiL10n.localized(.widgetLibraryRecentlyInstalledTitle) : (model.selectedCategory ?? WijetiL10n.localized(.widgetLibraryAllWidgetsTitle)))
                    .font(.title2.weight(.semibold))
                Spacer()
                AppStatusBadge(text: "\(items.count)", tone: .neutral)
                BentoActionButton(title: "Add Widget…", symbol: "plus", prominent: true) {
                    model.showAddWidgetSheet = true
                }
            }
            .padding(.horizontal, Self.gutter)
            .padding(.vertical, 14)

            Divider().overlay(AppColor.bentoHairline(isDark: isDark))

            if model.catalogProblem != nil, !items.isEmpty {
                libraryProblemBanner
            }

            if items.isEmpty {
                ScrollView { emptyState }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 12)], spacing: 12) {
                        ForEach(items) { item in
                            bundledCard(item, in: items)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Widget grid")
                    .padding(Self.gutter)
                }
            }
        }
    }

    private func bundledCard(_ item: LibraryItem, in items: [LibraryItem]) -> some View {
        let selected: Bool = {
            if model.selectMode { return model.selection.contains(item.key) }
            if let preset = item.preset { return model.selectedPreset?.id == preset.id }
            return model.selectedCustomFolder != nil && model.selectedCustomFolder == item.widget?.folder
        }()
        return Button {
            handleTap(item, in: items)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(item.category.uppercased())
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    statusView(item)
                }
                Text(item.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(item.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
            .bentoCardSurface(radius: 14, selected: selected)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.title), \(item.category)")
        .accessibilityValue(item.subtitle.isEmpty ? item.category : item.subtitle)
        .accessibilityHint(item.widget?.visible == true
            ? "Press Return to open this widget's inspector."
            : "Press Return to add this widget to the desktop.")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .contextMenu { itemMenu(item) }
    }

    private func handleTap(_ item: LibraryItem, in items: [LibraryItem]) {
        model.showDynamicCreator = false
        model.inspectorVisible = true
        model.inspectorTab = .widget
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift), model.selectMode || !model.selection.isEmpty {
            model.selectMode = true
            model.selection.extend(to: item.key, in: items.map(\.key))
        } else if flags.contains(.command) || model.selectMode {
            model.selectMode = true
            model.selectedPreset = nil
            model.selectedCustomFolder = nil
            model.selection.toggle(item.key)
        } else if let preset = item.preset {
            model.select(preset, navigateToGallery: false)
        } else if let widget = item.widget {
            model.selectedPreset = nil
            model.selectedCustomFolder = widget.folder
        }
    }

    @ViewBuilder
    private func statusView(_ item: LibraryItem) -> some View {
        if let widget = item.widget {
            AppStatusBadge(
                text: widget.visible ? WijetiL10n.localized(.widgetLibraryInstalled) : WijetiL10n.localized(.widgetLibraryHidden),
                tone: widget.visible ? .positive : .neutral
            )
        } else if let preset = item.preset {
            Button(WijetiL10n.localized(.widgetLibraryInstallButton)) {
                model.doInstall(preset)
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private func itemMenu(_ item: LibraryItem) -> some View {
        if let widget = item.widget {
            Button(widget.visible ? WijetiL10n.localized(.widgetHideFromDesktop) : WijetiL10n.localized(.widgetShowOnDesktop)) {
                model.setVisible(!widget.visible, for: widget.id)
            }
            Button("Edit Code…") { model.editSource(for: widget) }
            Button(WijetiL10n.localized(.widgetRemoveFromDesktopButton), role: .destructive) {
                model.confirmRemove(widget)
            }
        } else if let preset = item.preset {
            Button(WijetiL10n.localized(.widgetLibraryAddToDesktop)) { model.doInstall(preset) }
            Button(WijetiL10n.localized(.widgetPreviewButton)) { model.select(preset) }
            Button("Edit Code…") { model.openSource(for: preset) }
            Button(WijetiL10n.localized(.widgetRevealSourceButton)) { model.revealSource(for: preset) }
        }
    }

    private var libraryProblemBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(AppTone.warning.color)
            VStack(alignment: .leading, spacing: 1) {
                Text(WijetiL10n.localized(.widgetLibraryMissingFolder))
                    .font(.callout.weight(.medium))
                Text(model.libraryDirectoryDisplayPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button(WijetiL10n.localized(.widgetLibraryChooseFolder)) { model.chooseLibraryDirectory() }
            Button(WijetiL10n.localized(.widgetRestoreBundledWidgets)) { model.restoreBundledLibrary() }
        }
        .controlSize(.small)
        .padding(.horizontal, Self.gutter)
        .padding(.vertical, 8)
        .background(AppTone.warning.fill)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
            Text(isInstalledSection ? WijetiL10n.localized(.installedEmptyTitle) : WijetiL10n.localized(.widgetEmptyNoWidgets))
                .font(.headline)
            Text(
                isInstalledSection
                    ? WijetiL10n.localized(.installedEmptySubtitle)
                    : WijetiL10n.localized(.widgetEmptyAddFromCatalog)
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 400)
            HStack(spacing: 10) {
                if isInstalledSection {
                    BentoActionButton(
                        title: WijetiL10n.localized(.installedBrowseCommunityButton),
                        symbol: "square.grid.2x2",
                        prominent: true
                    ) {
                        applySection(.allWidgets)
                    }
                }
                BentoActionButton(
                    title: "Add from URL / File…",
                    symbol: "plus",
                    prominent: !isInstalledSection
                ) {
                    model.showAddWidgetSheet = true
                }
            }
            .padding(.top, 4)
        }
        .padding(32)
        .frame(maxWidth: 480)
        .bentoCardSurface(radius: 16)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    // MARK: - Inspector Subpanels (Preserved for PreviewWebView, Custom, Bulk)

    @ViewBuilder
    private func customInspector(_ widget: WidgetLibraryModel.Installed) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(widget.title).font(.callout.weight(.semibold))
                Spacer()
                Button { model.selectedCustomFolder = nil } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            Toggle("Visible on desktop", isOn: Binding(
                get: { widget.visible }, set: { model.setVisible($0, for: widget.id) }
            ))
            Toggle("Behind other apps", isOn: Binding(
                get: { widget.inBackground }, set: { model.setInBackground($0, for: widget.id) }
            ))
            Toggle("On every screen", isOn: Binding(
                get: { widget.onAllScreens }, set: { model.setOnAllScreens($0, for: widget.id) }
            ))
            WidgetGeometryEditor(
                widgetID: widget.id,
                initial: model.geometry(for: widget.id) ?? WidgetGeometry(frame: CGRect(x: 0, y: 0, width: 320, height: 180)),
                onApply: { model.applyGeometry($0, for: widget.id) },
                onCenter: { model.centerOnScreen(widget.id) },
                onReset: { model.resetGeometry(for: widget.id) }
            )
            Toggle(WijetiL10n.localized(.widgetInteractiveButtonsTitle), isOn: Binding(
                get: { model.areWidgetsInteractive },
                set: { model.setWidgetsInteractive($0) }
            ))
            .help(WijetiL10n.localized(.widgetInteractiveButtonsHelp))
            HStack {
                Button(WijetiL10n.localized(.widgetEditCodeButton)) { model.editSource(for: widget) }
                Button("Reveal") { model.revealOnDisk(widget) }
                Spacer()
                Button("Remove…", role: .destructive) { model.confirmRemove(widget) }
            }
            .controlSize(.small)
        }
        .font(.caption)
    }

    @State private var bulkCategory = ""
    @State private var creatingBulkCategory = false

    private var bulkPanel: some View {
        let count = model.selection.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(count) selected").font(.callout.weight(.semibold))
                Spacer()
                Button("Done") { model.exitSelectMode() }.controlSize(.small)
            }
            if count > 0 {
                let notInstalled = model.selectedPresets.filter { !model.isInstalled($0) }.count
                if notInstalled > 0 {
                    Button("Add \(notInstalled) to Desktop") { model.bulkInstall() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
                HStack {
                    Button("Show") { model.bulkSetVisible(true) }
                    Button("Hide") { model.bulkSetVisible(false) }
                }
                .controlSize(.small)
            }
        }
    }

    private var preview: some View {
        ZStack {
            Color.clear
            if model.previewReady {
                PreviewWebView(controller: model.previewController)
                    // Re-mount when the selection's surface changes: the pane can go from a web
                    // page to a native card (or card to card), and SwiftUI would otherwise keep
                    // the previous `NSView` on screen.
                    .id(model.previewSurfaceGeneration)
            } else if model.previewFailed {
                VStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(AppTone.warning.color)
                    Text(model.previewStatus.isEmpty ? "Unavailable" : model.previewStatus)
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Try Again") { model.retryPreview() }.controlSize(.small)
                }
                .padding(10)
            } else {
                VStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(model.previewStatus.isEmpty ? "Preparing preview…" : model.previewStatus)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func inspectorActions(_ preset: Preset) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let widget = model.installedWidget(for: preset) {
                Toggle("Visible on desktop", isOn: Binding(
                    get: { widget.visible }, set: { model.setVisible($0, for: widget.id) }
                ))
                Toggle("Behind other apps", isOn: Binding(
                    get: { widget.inBackground }, set: { model.setInBackground($0, for: widget.id) }
                ))
                Toggle("On every screen", isOn: Binding(
                    get: { widget.onAllScreens }, set: { model.setOnAllScreens($0, for: widget.id) }
                ))
                WidgetGeometryEditor(
                    widgetID: widget.id,
                    initial: model.geometry(for: widget.id) ?? WidgetGeometry(frame: CGRect(x: 0, y: 0, width: 320, height: 180)),
                    onApply: { model.applyGeometry($0, for: widget.id) },
                    onCenter: { model.centerOnScreen(widget.id) },
                    onReset: { model.resetGeometry(for: widget.id) }
                )
            } else {
                Button(WijetiL10n.localized(.widgetLibraryAddToDesktop)) { model.doInstall(preset) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
            }

            HStack {
                Button("Edit Code…") { model.openSource(for: preset) }
                Button("Reveal") { model.revealSource(for: preset) }
                Spacer()
                if model.isInstalled(preset) {
                    Button("Remove…", role: .destructive) { model.confirmRemoveInstalled(preset) }
                }
            }
            .controlSize(.small)
        }
        .font(.caption)
    }

    @ViewBuilder
    private var dropOverlay: some View {
        if model.isDropTargeted {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(Color.accentColor.opacity(0.12))
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                VStack(spacing: 8) {
                    Image(systemName: "arrow.down.doc.fill").font(.system(size: 40))
                    Text("Drop to install").font(.title3.weight(.semibold))
                }
                .foregroundStyle(Color.accentColor)
            }
            .padding(8)
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var toast: some View {
        if !model.status.isEmpty {
            Text(model.status)
                .font(.callout)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1)))
                .padding(.bottom, 18)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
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
        group.notify(queue: .main) { model.importDropped(urls) }
        return true
    }
}

private struct PreviewWebView: NSViewRepresentable {
    let controller: WidgetPreviewController

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        let surface = controller.surface
        surface.frame = container.bounds
        surface.autoresizingMask = [.width, .height]
        container.addSubview(surface)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let wanted = controller.surface
        guard nsView.subviews.first !== wanted else { return }
        nsView.subviews.forEach { $0.removeFromSuperview() }
        wanted.frame = nsView.bounds
        wanted.autoresizingMask = [.width, .height]
        nsView.addSubview(wanted)
    }
}

private struct CustomizeSheet: View {
    @State var target: WidgetLibraryModel.CustomizeTarget
    let categories: [String]
    let onSave: (WidgetLibraryModel.CustomizeTarget) -> Void
    let onSkip: () -> Void

    @State private var creatingCategory = false
    @State private var newCategory = ""

    init(
        target: WidgetLibraryModel.CustomizeTarget,
        categories: [String],
        onSave: @escaping (WidgetLibraryModel.CustomizeTarget) -> Void,
        onSkip: @escaping () -> Void
    ) {
        _target = State(initialValue: target)
        self.categories = categories
        self.onSave = onSave
        self.onSkip = onSkip
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Name your widget").font(.title3.weight(.semibold))
            TextField("Widget name", text: $target.title).textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Skip") { onSkip() }
                Button("Save") { onSave(target) }.buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 360)
    }
}

private struct VideoStatusDot: View {
    @ObservedObject var telemetry: DesktopVideoTelemetry

    var body: some View {
        Circle()
            .fill(telemetry.videoPaused ? AppTone.warning.color : AppTone.positive.color)
            .frame(width: 7, height: 7)
    }
}
