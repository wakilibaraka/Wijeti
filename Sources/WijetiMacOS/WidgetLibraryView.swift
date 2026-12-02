import SwiftUI
import WebKit
import WijetiCore

// MARK: - Library view

/// The Widget Library window's content: a native navigation sidebar, searchable widget gallery,
/// and an inspector that stays beside the live preview.
///
/// The sidebar navigates; the gallery previews and installs; the inspector manages installed
/// widgets. System controls handle the title bar, toolbar, selection, and search.
struct WidgetLibraryView: View {
    @ObservedObject var model: WidgetLibraryModel

    // Shared metrics: the library uses the same spacing and radii as Settings and onboarding.
    private static let gutter = AppMetrics.paneGutter
    private static let radius = AppMetrics.cardRadius
    private static let cardRadius = AppMetrics.smallRadius

    @AppStorage("library.viewMode") private var viewMode = "grid"
    @AppStorage("library.sidebarCollapsed") private var sidebarCollapsed = false

    private let l10n = WijetiLocalizedStrings.Key.self
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    /// The window's content width, used to decide whether the gallery and the preview can share
    /// the row or whether one has to take over the content area.
    @State private var contentWidth: CGFloat = 1400
    /// True while the sidebar was folded away by the narrow layout rather than by the user, so
    /// widening the window restores it without overruling a manual choice.
    @State private var autoCollapsedSidebar = false

    private var currentDisplaySize: CGSize {
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let frame = screen?.frame, frame.width > 1, frame.height > 1 else {
            return CGSize(width: 1710, height: 1112)
        }
        return frame.size
    }


    private var showsInspector: Bool {
        model.selectMode || model.selectedPreset != nil || model.selectedCustomFolder != nil
    }

    /// A half-screen tile (or any narrow window) cannot hold a category sidebar, the gallery and
    /// the preview at once. Below this width the layout keeps a single content pane.
    private var isCompact: Bool {
        contentWidth > 0 && contentWidth < AppMetrics.librarySideBySideMinimum
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 260)
        } detail: {
            // The pane layout is driven from a measured box rather than from the column's own
            // proposal: the hosted preview is a real `WKWebView`, and handing it an unbounded
            // height let it size itself to its page content (measured at 1195pt tall inside a
            // 520pt window) and paint over the rest of the window.
            GeometryReader { proxy in
                detailContent(in: proxy.size)
            }
            .background(AppColor.windowSurface)
        }
        .navigationSplitViewStyle(.balanced)
        .searchable(text: $model.search, placement: .toolbar, prompt: WijetiL10n.localized(.widgetLibrarySearchPlaceholder))
        .background(widthReader)
        .onChange(of: contentWidth) { _, _ in updateLayoutForWidth() }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    withAnimation { columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly }
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .help(columnVisibility == .detailOnly ? WijetiL10n.localized(.widgetLibraryShowHidden) : WijetiL10n.localized(.widgetLibraryHideCategories))
                .accessibilityLabel(columnVisibility == .detailOnly ? WijetiL10n.localized(.widgetLibraryShowHidden) : WijetiL10n.localized(.widgetLibraryHideCategories))
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Picker(WijetiL10n.localized(.widgetLayoutPickerTitle), selection: $viewMode) {
                    Image(systemName: "square.grid.2x2").tag("grid")
                    Image(systemName: "list.bullet").tag("list")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 76)
                                    .help(WijetiL10n.localized(.widgetLayoutHelp))

                Button {
                    model.toggleLayoutEditing()
                } label: {
                    Label("Edit Layout", systemImage: "rectangle.3.group")
                }
                .help("Edit Desktop Layout (⌘E): drag, resize, snap and lock widgets on the desktop")

                if model.selectMode {
                    Button(WijetiL10n.localized(.genericDone)) { model.exitSelectMode() }
                        .keyboardShortcut(.escape, modifiers: [])
                } else {
                    Button(WijetiL10n.localized(.widgetLibrarySelectButton)) {
                        model.selectedPreset = nil
                        model.selectedCustomFolder = nil
                        model.selectMode = true
                    }
                    .help(WijetiL10n.localized(.widgetSelectHelp))
                }

                Button {
                    model.chooseFilesToImport()
                } label: {
                    Label(WijetiL10n.localized(.widgetLibraryImportButton), systemImage: "plus")
                }
                .help(WijetiL10n.localized(.widgetImportHelp))

                Menu {
                    if columnVisibility == .detailOnly {
                        Button(WijetiL10n.localized(.studioHomeSidebar)) { applySection(.home) }
                        Button(WijetiL10n.localized(.widgetLibraryAllWidgets)) { applySection(.allWidgets) }
                        Button(WijetiL10n.localized(.widgetLibraryInstalled)) { applySection(.installedWidgets) }
                        Divider()
                        ForEach(model.categories, id: \.self) { category in
                            Button(category) { applySection(.category(category)) }
                        }
                        Divider()
                    }
                    Button(WijetiL10n.localized(.widgetLibraryWallpaperCategory)) { applySection(.wallpapers) }
                    Button(WijetiL10n.localized(.studioLockScreenSidebar)) { applySection(.lockScreen) }
                    Button(WijetiL10n.localized(.widgetLibraryDynamicCreatorCategory)) { applySection(.dynamicCreator) }
                    Button(WijetiL10n.localized(.studioKatiKatiBridgeSidebar)) { applySection(.katikatiBridge) }
                    Button(WijetiL10n.localized(.settingsTitle)) { applySection(.settings) }
                    Button(WijetiL10n.localized(.widgetLibrarySelectAll)) { selectAll(items) }
                        .keyboardShortcut("a", modifiers: .command)
                    Divider()
                    Button(WijetiL10n.localized(.widgetLibraryShowAllWidgets)) { model.enableAllVisibleNow() }
                        .disabled(model.installed.isEmpty)
                    Button(WijetiL10n.localized(.widgetLibraryHideAllWidgets)) { model.disableAllNow() }
                        .disabled(model.installed.isEmpty)
                } label: {
                    Image(systemName: "ellipsis")
                }
                                 .help(WijetiL10n.localized(.widgetMoreActionsHelp))
                .accessibilityLabel(WijetiL10n.localized(.widgetMoreActionsHelp))
            }
        }
        .onAppear {
            columnVisibility = sidebarCollapsed ? .detailOnly : .all
            updateLayoutForWidth()
        }
        .onChange(of: columnVisibility) { _, value in
            // Only a change the user made is remembered as their preference.
            guard !autoCollapsedSidebar || value == .all else { return }
            sidebarCollapsed = (value == .detailOnly)
        }
        .frame(minWidth: AppMetrics.libraryMinimum.width, minHeight: AppMetrics.libraryMinimum.height)
        .background(AppColor.windowSurface)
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
        .alert(model.popupTitle, isPresented: $model.showPopup) {
            Button(model.popupActionLabel) { model.popupAction?() }
                                Button(WijetiL10n.localized(.settingsCancel), role: .cancel) {}
        } message: {
            Text(model.popupMessage)
        }
    }

    // MARK: Adaptation

    /// Reports the content width, so the layout can react to a tiled or resized window.
    private var widthReader: some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear { contentWidth = proxy.size.width }
                .onChange(of: proxy.size.width) { _, width in contentWidth = width }
        }
    }

    /// Folds the category sidebar away when there is not enough width for three columns, and
    /// restores it when the window grows again — unless the user had collapsed it themselves.
    private func updateLayoutForWidth() {
        guard contentWidth > 0 else { return }
        if isCompact {
            guard columnVisibility != .detailOnly else { return }
            autoCollapsedSidebar = true
            columnVisibility = .detailOnly
        } else if autoCollapsedSidebar {
            autoCollapsedSidebar = false
            columnVisibility = sidebarCollapsed ? .detailOnly : .all
        }
    }

    /// Gallery and inspector share the row when there is room; otherwise one takes over. Both
    /// branches pin their children to a definite box, so the preview always has a bounded frame.
    @ViewBuilder
    private func detailContent(in size: CGSize) -> some View {
        let width = max(size.width, 1)
        let height = max(size.height, 1)
        switch model.selectedSection {
        case .home:
            HomeCommandCenterView(
                model: model,
                desktop: model.desktopPicture,
                lockStudio: model.lockScreenStudio,
                probe: model.permissionProbe,
                bridge: model.bridgeHost,
                onNavigate: { applySection($0) }
            )
            .frame(width: width, height: height)
        case .wallpapers:
            DesktopPicturePane(model: model.desktopPicture)
                .frame(width: width, height: height)
        case .lockScreen:
            LockScreenStudioView(model: model.lockScreenStudio, display: currentDisplaySize)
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
        case .settings:
            WidgetSettingsView(
                model: model.preferencesModel,
                probe: model.permissionProbe,
                sources: model.dataSourceSettings,
                onOpenLibrary: { applySection(.allWidgets) },
                onShowOnboarding: {},
                showLibraryToolbarButton: false
            )
            .frame(width: width, height: height)
            .onAppear {
                model.preferencesModel.reload()
                model.permissionProbe.refresh()
            }
        case .allWidgets, .installedWidgets, .category:
            if isCompact {
                if showsInspector {
                    inspector
                        .frame(width: width, height: height)
                } else {
                    browser
                        .frame(width: width, height: height)
                }
            } else {
                HStack(spacing: 0) {
                    browser
                    if showsInspector {
                        Divider()
                        inspector
                            .frame(width: min(max(width * 0.42, 420), 680), height: height)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .frame(width: width, height: height)
                .animation(.easeInOut(duration: 0.2), value: showsInspector)
            }
        }
    }

    /// Leaves the preview/management pane and returns to the gallery — the compact layout shows
    /// one pane at a time, so there has to be a way back.
    private func closeInspector() {
        model.selectMode = false
        model.selection.clear()
        model.selectedPreset = nil
        model.selectedCustomFolder = nil
    }

    // MARK: Sidebar

    private func applySection(_ section: WidgetLibraryModel.StudioSection) {
        model.selectedSection = section
        model.showDynamicCreator = (section == .dynamicCreator)
        switch section {
        case .home, .wallpapers, .lockScreen, .dynamicCreator, .katikatiBridge, .settings:
            model.selectedCategory = nil
            model.selectedPreset = nil
            model.selectedCustomFolder = nil
        case .installedWidgets:
            model.selectedCategory = nil
            model.showRecentFirst = true
        case .category(let category):
            model.selectedCategory = category
            model.showRecentFirst = false
        case .allWidgets:
            model.selectedCategory = nil
            model.showRecentFirst = false
        }
    }

    private var sectionBinding: Binding<WidgetLibraryModel.StudioSection?> {
        Binding(
            get: { model.selectedSection },
            set: { item in applySection(item ?? .home) }
        )
    }

    private var sidebar: some View {
        List(selection: sectionBinding) {
            Section(WijetiL10n.localized(.studioSectionTitle)) {
                Label(WijetiL10n.localized(.studioHomeSidebar), systemImage: "house")
                    .tag(WidgetLibraryModel.StudioSection.home)
                Label(WijetiL10n.localized(.widgetLibraryWallpaperSection),
                      systemImage: "photo.on.rectangle.angled")
                    .tag(WidgetLibraryModel.StudioSection.wallpapers)
                    .help(WijetiL10n.localized(.widgetWallpaperHelp))
                Label(WijetiL10n.localized(.studioLockScreenSidebar),
                      systemImage: "lock.rectangle.stack")
                    .tag(WidgetLibraryModel.StudioSection.lockScreen)
                Label(WijetiL10n.localized(.widgetLibraryDynamicCreatorSection),
                      systemImage: "sun.horizon")
                    .tag(WidgetLibraryModel.StudioSection.dynamicCreator)
                    .help(WijetiL10n.localized(.widgetDynamicCreatorHelp))
            }
            Section(WijetiL10n.localized(.widgetSectionLibrary)) {
                Label(WijetiL10n.localized(.widgetLibraryAllWidgetsSidebar), systemImage: "square.grid.2x2")
                    .tag(WidgetLibraryModel.StudioSection.allWidgets)
                Label {
                    HStack {
                        Text(WijetiL10n.localized(.widgetLibraryInstalledSidebar))
                        Spacer()
                        Text("\(model.installed.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "checkmark.circle")
                }
                .tag(WidgetLibraryModel.StudioSection.installedWidgets)
            }
            Section(WijetiL10n.localized(.studioSystemSection)) {
                Label(WijetiL10n.localized(.studioKatiKatiBridgeSidebar),
                      systemImage: "arrow.left.arrow.right.square")
                    .tag(WidgetLibraryModel.StudioSection.katikatiBridge)
                Label(WijetiL10n.localized(.settingsTitle),
                      systemImage: "gearshape")
                    .tag(WidgetLibraryModel.StudioSection.settings)
            }
            Section(WijetiL10n.localized(.widgetSectionBrowseCategory)) {
                ForEach(model.categories, id: \.self) { category in
                    Label {
                        HStack(spacing: 6) {
                            Text(category)
                            Spacer(minLength: 6)
                            Text("\(model.countForCategory(category))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: Self.symbol(forCategory: category))
                    }
                    .tag(WidgetLibraryModel.StudioSection.category(category))
                    .help(WijetiL10n.localized(.widgetCategoryHelpWithCount))
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(VisualEffectView(material: .sidebar, blendingMode: .withinWindow))
    }

    private static func symbol(forCategory category: String) -> String {
        switch category {
        case "Calendar": return "calendar"
        case "Clock": return "clock"
        case "Finance": return "chart.line.uptrend.xyaxis"
        case "Fun": return "party.popper"
        case "Lyrics": return "music.mic"
        case "Music": return "music.note"
        case "Productivity": return "checklist"
        case "Quotes": return "quote.bubble"
        case "System": return "gauge.medium"
        case "Weather": return "cloud.sun"
        default: return "square.grid.2x2"
        }
    }

    // MARK: Items

    /// One thing in the library, whether bundled, imported, installed or not.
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

    private var items: [LibraryItem] {
        if model.showRecentFirst {
            let needle = model.search.lowercased()
            // This list is installed by definition, so the "free to add" filter empties it.
            guard model.installFilter != .available else { return [] }
            return model.installed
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

    // MARK: Browser (header + grid / list)

    private var browser: some View {
        let items = self.items
        return VStack(alignment: .leading, spacing: 0) {
            header(items)
            Divider()
            // A missing library used to look like a normal window whenever the desktop still
            // had imported widgets to list: the problem was only drawn on an empty gallery.
            // With nothing to list, the empty state below carries the same message in full.
            if model.catalogProblem != nil, !items.isEmpty {
                libraryProblemBanner
            }
            if items.isEmpty {
                ScrollView { emptyState }
            } else if viewMode == "list" {
                listView(items)
            } else {
                gridView(items)
            }
        }
        .frame(minWidth: 380, maxWidth: .infinity)
    }

    private var title: String {
        if model.showRecentFirst { return WijetiL10n.localized(.widgetLibraryRecentlyInstalledTitle) }
        return model.selectedCategory ?? WijetiL10n.localized(.widgetLibraryAllWidgetsTitle)
    }

    /// A one-line report of an unreadable library, with the same three ways out as the empty
    /// state, so the problem is visible whether or not the gallery has anything to list.
    private var libraryProblemBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(AppTone.warning.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(WijetiL10n.localized(.widgetLibraryMissingFolder))
                    .font(.callout.weight(.medium))
                Text(model.libraryDirectoryDisplayPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button(WijetiL10n.localized(.widgetLibraryChooseFolder)) { model.chooseLibraryDirectory() }
                .help(WijetiL10n.localized(.widgetLibraryChooseFolderHelp))
            Button(WijetiL10n.localized(.widgetRestoreBundledWidgets)) { model.restoreBundledLibrary() }
                .help(WijetiL10n.localized(.widgetRestoreHelp))
            Button(WijetiL10n.localized(.widgetCopyDiagnostics)) { model.copyLibraryDiagnostics() }
                .help(WijetiL10n.localized(.widgetCopyDiagnosticsHelp))
        }
        .controlSize(.small)
        .padding(.horizontal, Self.gutter)
        .padding(.vertical, 8)
        .background(AppTone.warning.fill)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .contain)
    }

    private func header(_ items: [LibraryItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.title2.weight(.semibold))
                Spacer(minLength: 8)
                                        Text("\(items.count)")
                    .font(.callout.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.secondary.opacity(0.1), in: Capsule())
                    .accessibilityLabel(WijetiL10n.localized(.widgetCountAccessibilityItems))
            }
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    if model.showRecentFirst {
                        Label(WijetiL10n.localized(.widgetLibraryYourWidgets), systemImage: "checkmark.circle")
                    } else if let category = model.selectedCategory {
                        Label(category, systemImage: Self.symbol(forCategory: category))
                    } else {
                        Label(WijetiL10n.localized(.widgetLibraryExploreLibrary), systemImage: "sparkles")
                    }
                    Text(WijetiL10n.localized(.widgetDivider))
                    Text(model.search.isEmpty ? WijetiL10n.localized(.widgetSelectToPreview) : WijetiL10n.localized(.widgetResultsUpdate))
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                Spacer(minLength: 8)

                // Search found widgets; this narrows them by whether they are already on the
                // desktop, which the sidebar's categories cannot express.
                Picker(WijetiL10n.localized(.widgetLibraryFilterPickerTitle), selection: $model.installFilter) {
                    ForEach(WidgetLibraryModel.LibraryFilter.allCases) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 250)
                .help(WijetiL10n.localized(.widgetLibraryFilterHelp))
            }
        }
        .padding(.horizontal, Self.gutter)
        .padding(.top, 18)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func selectAll(_ items: [LibraryItem]) {
        if case .category = model.selectedSection {} else if model.selectedSection != .installedWidgets {
            model.selectedSection = .allWidgets
        }
        model.showDynamicCreator = false
        model.selectedPreset = nil
        model.selectedCustomFolder = nil
        model.selectMode = true
        model.selection.selectAll(items.map(\.key))
    }

    // MARK: Selection and tap handling

    /// Click behaviour shared by cards and rows: ⌘ toggles, ⇧ extends a range, and in select
    /// mode every click toggles. Otherwise a click opens the single-item inspector.
    private func handleTap(_ item: LibraryItem, in items: [LibraryItem]) {
        model.showDynamicCreator = false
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
            model.select(preset)
        } else if let widget = item.widget {
            model.selectedPreset = nil
            model.selectedCustomFolder = widget.folder
        }
    }

    private func isSelected(_ item: LibraryItem) -> Bool {
        if model.selectMode { return model.selection.contains(item.key) }
        if let preset = item.preset { return model.selectedPreset?.id == preset.id }
        return model.selectedCustomFolder != nil && model.selectedCustomFolder == item.widget?.folder
    }

    private func leadingIcon(_ item: LibraryItem) -> some View {
        let chosen = model.selection.contains(item.key)
        return ZStack {
            RoundedRectangle(cornerRadius: Self.cardRadius)
                .fill(model.selectMode && chosen ? Color.accentColor : Color.accentColor.opacity(0.12))
            Image(systemName: model.selectMode
                ? (chosen ? "checkmark" : "circle")
                : Self.symbol(forCategory: item.category))
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(model.selectMode && chosen ? Color.white : Color.accentColor)
        }
        .frame(width: 38, height: 38)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func statusView(_ item: LibraryItem) -> some View {
        if let widget = item.widget {
                                AppStatusBadge(
                text: widget.visible ? WijetiL10n.localized(.widgetLibraryInstalled) : WijetiL10n.localized(.widgetLibraryHidden),
                tone: widget.visible ? .positive : .neutral,
                symbol: widget.visible ? "checkmark.circle.fill" : "eye.slash"
            )
        } else if let preset = item.preset {
                            Button {
                model.doInstall(preset)
            } label: {
                Label(WijetiL10n.localized(.widgetLibraryInstallButton), systemImage: "arrow.down.to.line")
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
            .help(WijetiL10n.localized(.widgetInstallHelpPreset))
        }
    }

    @ViewBuilder
    private func itemMenu(_ item: LibraryItem) -> some View {
        if let widget = item.widget {
            installedMenu(widget)
        } else if let preset = item.preset {
            Button(WijetiL10n.localized(.widgetLibraryAddToDesktop)) { model.doInstall(preset) }
        }
                    if let preset = item.preset {
            Divider()
            Button(WijetiL10n.localized(.widgetPreviewButton)) { model.select(preset) }
            Button(WijetiL10n.localized(.widgetRevealSourceButton)) { model.revealSource(for: preset) }
            Button(WijetiL10n.localized(.widgetEditSourceButton)) { model.openSource(for: preset) }
        }
        Divider()
        Button(model.selection.contains(item.key) ? WijetiL10n.localized(.widgetDeselectButton) : WijetiL10n.localized(.widgetLibrarySelectButton)) {
            model.selectMode = true
            model.selectedPreset = nil
            model.selectedCustomFolder = nil
            model.selection.toggle(item.key)
        }
    }

    // MARK: Grid

    private var columns: [GridItem] {
        // Wide enough that a tiled window gets two comfortable columns rather than three
        // cramped ones whose titles and status badges truncate.
        [GridItem(.adaptive(minimum: 240, maximum: 360), spacing: Self.gutter)]
    }

    private func gridView(_ items: [LibraryItem]) -> some View {
        let bundled = items.filter { !$0.isCustom }
        let custom = items.filter { $0.isCustom }
        return ScrollView {
            VStack(alignment: .leading, spacing: Self.gutter) {
                LazyVGrid(columns: columns, spacing: Self.gutter) {
                    ForEach(bundled) { card($0, in: items) }
                }
                if !custom.isEmpty {
                    AppSectionTitle(text: "Your widgets").padding(.top, 4)
                    LazyVGrid(columns: columns, spacing: Self.gutter) {
                        ForEach(custom) { card($0, in: items) }
                    }
                }
            }
            .padding(Self.gutter)
        }
    }

    private func card(_ item: LibraryItem, in items: [LibraryItem]) -> some View {
        let selected = isSelected(item)
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                handleTap(item, in: items)
            } label: {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 10) {
                        leadingIcon(item)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.headline)
                                // Was a single line, so "Day & Week Progress" read "Day & We…"
                                // at the default card width.
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                                .help(item.title)
                            Text(item.category)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                    }
                    Text(item.subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading)
                    HStack {
                        if selected {
                            Label(model.selectMode ? "Selected" : "Previewing", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.tint)
                        } else {
                            Text("Preview widget")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Preview \(item.title)")
            .accessibilityHint("Shows a live preview and widget options")

            HStack {
                Text(item.isCustom ? "YOUR WIDGET" : "WIDGET")
                    .font(.caption2.weight(.semibold))
                    .tracking(0.6)
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 8)
                // Every status lives in the footer, so a widget's name has the card's full
                // width instead of whatever the badge on its right left over.
                statusView(item)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 172, alignment: .topLeading)
        .appCardSurface(radius: Self.radius, selected: selected)
        .contentShape(RoundedRectangle(cornerRadius: Self.radius))
        .contextMenu { itemMenu(item) }
    }

    // MARK: List

    private func listView(_ items: [LibraryItem]) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    row(item, in: items)
                    if index < items.count - 1 { Divider().padding(.leading, 58) }
                }
            }
            .appCardSurface(radius: Self.radius, interactive: false)
            .padding(Self.gutter)
        }
    }

    private func row(_ item: LibraryItem, in items: [LibraryItem]) -> some View {
        HStack(spacing: 12) {
            leadingIcon(item)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .fontWeight(.medium)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(item.title)
                    tag(item.category)
                }
                Text(item.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            // No inline switches here: the inspector beside the preview is the one place a
            // widget's show/hide, placement and screen settings are changed, so the same
            // widget is not represented by two competing sets of controls.
            statusView(item)
                .fixedSize()
            if let widget = item.widget {
                Menu { installedMenu(widget) } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isSelected(item) ? Color.accentColor.opacity(0.12) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { handleTap(item, in: items) }
        .contextMenu { itemMenu(item) }
    }

    /// Shared right-click / ⋯ menu for anything installed.
    @ViewBuilder
    private func installedMenu(_ widget: WidgetLibraryModel.Installed) -> some View {
        Button(widget.visible ? WijetiL10n.localized(.widgetHideFromDesktop) : WijetiL10n.localized(.widgetShowOnDesktop)) {
            model.setVisible(!widget.visible, for: widget.id)
        }
        Toggle(WijetiL10n.localized(.widgetBehindOtherAppsToggle), isOn: Binding(
            get: { widget.inBackground }, set: { model.setInBackground($0, for: widget.id) }
        ))
        Toggle(WijetiL10n.localized(.widgetOnEveryScreenToggle), isOn: Binding(
            get: { widget.onAllScreens }, set: { model.setOnAllScreens($0, for: widget.id) }
        ))
        Divider()
        if widget.isCustom {
            Button(WijetiL10n.localized(.widgetSettingsButton)) { model.beginCustomize(widget) }
        }
        Button(WijetiL10n.localized(.widgetRevealInFinderButton)) { model.revealOnDisk(widget) }
        Divider()
        Button(WijetiL10n.localized(.widgetRemoveFromDesktopButton), role: .destructive) { model.confirmRemove(widget) }
    }

    // MARK: Empty state

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: model.showRecentFirst ? "tray" : (model.search.isEmpty ? "square.grid.2x2" : "magnifyingglass"))
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
            if model.showRecentFirst && model.search.isEmpty {
                Text(WijetiL10n.localized(.widgetEmptyNoWidgets))
                    .font(.headline)
                Text(WijetiL10n.localized(.widgetEmptyAddFromCatalog))
                    .font(.callout).foregroundStyle(.secondary)
                Button(WijetiL10n.localized(.widgetLibraryAddButton)) { model.chooseFilesToImport() }
                    .buttonStyle(.borderedProminent)
            } else if !model.search.isEmpty {
                Text(WijetiL10n.localized(.widgetNoResultsForSearchPlain))
                    .font(.headline)
                Button(WijetiL10n.localized(.widgetClearSearch)) { model.search = "" }
            } else if let problem = model.catalogProblem {
                VStack(spacing: 10) {
                    Text(WijetiL10n.localized(.widgetLibraryMissingFolder))
                        .font(.headline)
                    Text(problem)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(model.libraryDirectoryDisplayPath)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(AppColor.chipFill, in: RoundedRectangle(cornerRadius: 6))
                    HStack(spacing: 8) {
                        Button(WijetiL10n.localized(.widgetLibraryChooseFolder)) { model.chooseLibraryDirectory() }
                            .buttonStyle(.borderedProminent)
                            .help(WijetiL10n.localized(.widgetLibraryChooseFolderHelp))
                        Button(WijetiL10n.localized(.widgetRestoreBundledWidgets)) { model.restoreBundledLibrary() }
                            .buttonStyle(.bordered)
                            .help(WijetiL10n.localized(.widgetRestoreHelp))
                        Button(WijetiL10n.localized(.widgetCopyDiagnostics)) { model.copyLibraryDiagnostics() }
                            .buttonStyle(.bordered)
                            .help(WijetiL10n.localized(.widgetCopyDiagnosticsHelp))
                        Button(WijetiL10n.localized(.widgetLibraryRevealButton)) { model.revealLibraryDirectory() }
                            .buttonStyle(.link)
                    }
                    .controlSize(.small)
                    Text(WijetiL10n.localized(.widgetLibraryRestoreCaption))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: 640)
            } else {
                Text(WijetiL10n.localized(.widgetLibraryEmptyNoWidgets))
                    .font(.headline)
                Text(WijetiL10n.localized(.widgetLibraryEmptyHint))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
        .padding(.horizontal, 24)
    }

    // MARK: Inspector

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.selectMode {
                bulkPanel
            } else if let folder = model.selectedCustomFolder,
               let widget = model.installed.first(where: { $0.folder == folder }) {
                customInspector(widget)
            } else if let preset = model.selectedPreset {
                VStack(alignment: .leading, spacing: 6) {
                    if isCompact {
                        backToGalleryButton
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(preset.title)
                            .font(.title3.weight(.semibold))
                            .lineLimit(2)
                        Spacer(minLength: 8)
                        previewBadge
                        // In the compact layout the back button above already returns to the
                        // gallery, so a second control that does the same thing is left out.
                        if !isCompact {
                            Button { model.selectedPreset = nil } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .keyboardShortcut(.escape, modifiers: [])
                            .help("Close preview")
                        }
                    }
                    Text(preset.description)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        tag(preset.category)
                        if preset.source != "Wijeti" { tag("by \(preset.source)") }
                    }
                }
                .padding(Self.gutter)

                preview
                    .padding(.horizontal, Self.gutter)

                inspectorActions(preset)
                    .padding(Self.gutter)
            }
        }
    }

    /// Shown in the narrow layout, where the preview/management pane replaces the gallery.
    private var backToGalleryButton: some View {
        Button { closeInspector() } label: {
            Label("Library", systemImage: "chevron.left")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .help("Back to the widget gallery")
    }

    @ViewBuilder
    private func customInspector(_ widget: WidgetLibraryModel.Installed) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if isCompact {
                backToGalleryButton
            }
            HStack(alignment: .firstTextBaseline) {
                Text(widget.title)
                    .font(.title3.weight(.semibold))
                    .lineLimit(2)
                Spacer()
                if !isCompact {
                    Button { model.selectedCustomFolder = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.escape, modifiers: [])
                }
            }
            HStack(spacing: 6) {
                tag(widget.category ?? "Uncategorised")
                tag("Your widget")
            }
        }
        .padding(Self.gutter)

        VStack(spacing: 8) {
            Image(systemName: "sparkles.rectangle.stack").font(.system(size: 36, weight: .light))
            Text("Imported widgets run on your desktop")
                .font(.headline)
            Text("Use the switches below to show it, place it behind other apps or repeat it on every screen.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 240, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: Self.radius).fill(Color.secondary.opacity(0.08)))
        .padding(.horizontal, Self.gutter)

        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Visible on desktop", isOn: Binding(
                    get: { widget.visible }, set: { model.setVisible($0, for: widget.id) }
                ))
                Toggle("Behind other apps", isOn: Binding(
                    get: { widget.inBackground }, set: { model.setInBackground($0, for: widget.id) }
                ))
                Toggle("On every screen", isOn: Binding(
                    get: { widget.onAllScreens }, set: { model.setOnAllScreens($0, for: widget.id) }
                ))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            WidgetGeometryEditor(
                widgetID: widget.id,
                initial: model.geometry(for: widget.id)
                    ?? WidgetGeometry(frame: CGRect(x: 0, y: 0, width: 320, height: 180)),
                onApply: { model.applyGeometry($0, for: widget.id) },
                onCenter: { model.centerOnScreen(widget.id) },
                onReset: { model.resetGeometry(for: widget.id) }
            )
            HStack(spacing: 8) {
                Button(WijetiL10n.localized(.widgetSettingsButton)) { model.beginCustomize(widget) }
                Button("Reveal") { model.revealOnDisk(widget) }
                Spacer()
                Button("Remove from Desktop…", role: .destructive) { model.confirmRemove(widget) }
                    .foregroundStyle(.red)
                    .help("Takes \(widget.title) off the desktop and asks before deleting it")
            }
            .controlSize(.small)
        }
        .padding(Self.gutter)
    }

    // MARK: Bulk panel

    @State private var bulkCategory = ""
    @State private var creatingBulkCategory = false

    private var bulkPanel: some View {
        let count = model.selection.count
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(count == 0 ? "Select widgets" : "\(count) selected")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Done") { model.exitSelectMode() }
                    .controlSize(.small)
            }
            if count == 0 {
                Text("Click widgets to select them. ⌘-click toggles one, ⇧-click selects a range, ⌘A selects everything shown.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                let notInstalled = model.selectedPresets.filter { !model.isInstalled($0) }.count
                if notInstalled > 0 {
                    Button("Add \(notInstalled) to Desktop") { model.bulkInstall() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                }
                GroupBox("Show") {
                    HStack {
                        Button("Show") { model.bulkSetVisible(true) }
                        Button("Hide") { model.bulkSetVisible(false) }
                        Spacer()
                    }
                    .padding(.vertical, 4)
                }
                GroupBox("Placement") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Behind other apps").frame(width: 150, alignment: .leading)
                            Button("On") { model.bulkSetInBackground(true) }
                            Button("Off") { model.bulkSetInBackground(false) }
                        }
                        HStack {
                            Text("On every screen").frame(width: 150, alignment: .leading)
                            Button("On") { model.bulkSetOnAllScreens(true) }
                            Button("Off") { model.bulkSetOnAllScreens(false) }
                        }
                    }
                    .padding(.vertical, 4)
                }
                GroupBox("Category (imported widgets)") {
                    HStack {
                        if creatingBulkCategory {
                            TextField("New category", text: $bulkCategory)
                                .textFieldStyle(.roundedBorder)
                        } else {
                            Picker("Category", selection: $bulkCategory) {
                                Text("Choose…").tag("")
                                ForEach(model.assignableCategories, id: \.self) { Text($0).tag($0) }
                            }
                            .labelsHidden()
                        }
                        Button(creatingBulkCategory ? "Pick Existing" : "New…") {
                            creatingBulkCategory.toggle()
                            bulkCategory = ""
                        }
                        Button("Apply") { model.bulkSetCategory(bulkCategory) }
                            .disabled(bulkCategory.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(.vertical, 4)
                }
                Spacer(minLength: 0)
                Button("Remove \(model.selectedInstalled.count) Installed…", role: .destructive) {
                    model.confirmBulkRemove()
                }
                .foregroundStyle(.red)
                .disabled(model.selectedInstalled.isEmpty)
            }
            Spacer(minLength: 0)
        }
        .controlSize(.small)
        .padding(Self.gutter)
    }

    private func tag(_ text: String) -> some View {
        AppChip(text: text)
    }

    private var preview: some View {
        ZStack {
            Color.clear
            if model.previewReady {
                PreviewWebView(controller: model.previewController)
            } else if model.previewFailed {
                // A preview that cannot start explains itself and offers a way back, instead
                // of leaving the pane on "Preparing preview…" indefinitely.
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(AppTone.warning.color)
                        .accessibilityHidden(true)
                    Text(model.previewStatus.isEmpty ? "The preview didn’t start." : model.previewStatus)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                    Button("Try Again") { model.retryPreview() }
                        .controlSize(.small)
                }
                .padding(20)
            } else {
                VStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(model.previewStatus.isEmpty ? "Preparing preview…" : model.previewStatus)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                }
                .padding(20)
            }
        }
        .frame(minHeight: 280, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        .appCardSurface(radius: Self.radius, interactive: false)
    }

    /// Says whether what is in the pane is a live render, still starting, or broken — the pane
    /// used to look identical while loading and after a failure.
    @ViewBuilder
    private var previewBadge: some View {
        if model.previewReady {
            AppStatusBadge(text: "Live preview", tone: .positive, symbol: "dot.radiowaves.left.and.right")
        } else if model.previewFailed {
            AppStatusBadge(text: "Unavailable", tone: .negative, symbol: "exclamationmark.triangle.fill")
        } else {
            AppStatusBadge(text: "Loading", tone: .neutral, symbol: "clock")
        }
    }

    @ViewBuilder
    private func inspectorActions(_ preset: Preset) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let widget = model.installedWidget(for: preset) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Visible on desktop", isOn: Binding(
                        get: { widget.visible }, set: { model.setVisible($0, for: widget.id) }
                    ))
                    Toggle("Behind other apps", isOn: Binding(
                        get: { widget.inBackground }, set: { model.setInBackground($0, for: widget.id) }
                    ))
                    Toggle("On every screen", isOn: Binding(
                        get: { widget.onAllScreens }, set: { model.setOnAllScreens($0, for: widget.id) }
                    ))
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                WidgetGeometryEditor(
                    widgetID: widget.id,
                    initial: model.geometry(for: widget.id)
                        ?? WidgetGeometry(frame: CGRect(x: 0, y: 0, width: 320, height: 180)),
                    onApply: { model.applyGeometry($0, for: widget.id) },
                    onCenter: { model.centerOnScreen(widget.id) },
                    onReset: { model.resetGeometry(for: widget.id) }
                )
            } else if model.isInstalled(preset) {
                Text("Installed. Settings appear once the widget server picks it up.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Button(WijetiL10n.localized(.widgetLibraryAddToDesktop)) { model.doInstall(preset) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }

            HStack(spacing: 8) {
                Button("Reveal") { model.revealSource(for: preset) }
                Button(WijetiL10n.localized(.widgetLibraryEditSource)) { model.openSource(for: preset) }
                Spacer()
                if model.isInstalled(preset) {
                    Button("Remove from Desktop…", role: .destructive) { model.confirmRemoveInstalled(preset) }
                        .foregroundStyle(.red)
                        .help("Takes \(preset.title) off the desktop and asks before deleting it")
                }
            }
            .controlSize(.small)
        }
    }

    // MARK: Drop, toast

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
                    Text("Folders, .zip, .jsx and .js files")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .foregroundStyle(Color.accentColor)
            }
            .padding(8)
            .allowsHitTesting(false)
            .transition(.opacity)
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
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .animation(.easeInOut(duration: 0.2), value: model.status)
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

/// Mounts the preview controller's web view into SwiftUI. The controller owns the view
/// (it must survive window close/reopen), so `make`/`update` are no-ops beyond mounting.
private struct PreviewWebView: NSViewRepresentable {
    let controller: WidgetPreviewController

    /// A container, because the surface changes: a native preset swaps the web view for a
    /// SwiftUI hosting view, so the representable's own view has to outlive both.
    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        mount(into: container)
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

    private func mount(into container: NSView) {
        let surface = controller.surface
        surface.frame = container.bounds
        surface.autoresizingMask = [.width, .height]
        container.addSubview(surface)
    }
}

// MARK: - Rename / classify sheet

/// Names and files an imported widget. Shown after an import and from the right-click menu.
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
            Text("Name your widget")
                .font(.title3.weight(.semibold))
            Text("Choose how it appears in the library. The files on disk are not renamed.")
                .font(.callout)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("Name").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                TextField("Widget name", text: $target.title)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Category").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                if creatingCategory {
                    HStack {
                        TextField("New category", text: $newCategory)
                            .textFieldStyle(.roundedBorder)
                        Button("Cancel") { creatingCategory = false; newCategory = "" }
                    }
                } else {
                    Picker("Category", selection: $target.category) {
                        ForEach(options, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    Button("New Category…") { creatingCategory = true }
                        .buttonStyle(.link)
                        .controlSize(.small)
                }
            }

            HStack {
                Spacer()
                Button("Skip") { onSkip() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    var result = target
                    if creatingCategory, !newCategory.trimmingCharacters(in: .whitespaces).isEmpty {
                        result.category = newCategory
                    }
                    onSave(result)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(target.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private var options: [String] {
        categories.contains(target.category) ? categories : categories + [target.category]
    }
}
