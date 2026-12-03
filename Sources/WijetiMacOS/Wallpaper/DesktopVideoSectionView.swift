import SwiftUI
import WijetiCore

/// Live video wallpaper, playback/guard controls, Aerial catalogue, cache and feeds.
struct DesktopVideoSectionView: View {
    @ObservedObject var model: DesktopPictureModel
    @ObservedObject var telemetry: DesktopVideoTelemetry

    var body: some View {
        VStack(alignment: .leading, spacing: AppMetrics.sectionSpacing) {
            videoCard
            AerialCatalogueCard(model: model)
            VideoCacheCard(model: model)
            playbackCard
            guardsCard
        }
    }

    private var videoCard: some View {
        PaneCard(
            title: "Live video",
            note: "A video plays behind your widgets on every display, hardware-decoded and looped. Turning it on turns the still picture off; turning it off restores your own wallpaper."
        ) {
            Toggle("Live video wallpaper", isOn: Binding(
                get: { model.video.isEnabled },
                set: { model.setVideoEnabled($0) }
            ))

            Text(telemetry.videoStatus)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button(model.video.videosFolder == nil ? "Choose Videos Folder…" : "Change Videos Folder…") {
                    model.chooseVideosFolder()
                }
                Button("Import Aerial Catalogue…") { model.importCatalogue() }
                if model.video.videosFolder != nil {
                    Button("No Folder") { model.clearVideosFolder() }
                }
                if !model.video.playlist.isEmpty {
                    Button("Clear Catalogue") { model.clearCatalogue() }
                }
                Spacer(minLength: 0)
            }

            if let path = model.video.videosFolder {
                Text((path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(path)
            }
            if let path = model.video.cataloguePath {
                HStack(spacing: 6) {
                    Text("Catalogue: \((path as NSString).lastPathComponent)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Button("Reveal") { model.revealCatalogue() }
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }
            if !model.videoMessage.isEmpty {
                Text(model.videoMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            SettingsPickerRow(title: "Displays") {
                Picker("Displays", selection: Binding(
                    get: { model.video.arrangement },
                    set: { arrangement in model.updateVideo { $0.arrangement = arrangement } }
                )) {
                    ForEach(DisplayArrangement.allCases, id: \.self) { arrangement in
                        Text(arrangement.title).tag(arrangement)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 360)
            }

            SliderRow(
                title: "Speed",
                value: model.video.clampedRate,
                range: 0.25...2.0,
                step: 0.05,
                valueText: String(format: "%.2f×", model.video.clampedRate),
                set: { rate in model.updateVideo { $0.playbackRate = rate } }
            )

            SettingsPickerRow(title: "Rotation") {
                Picker("Rotation", selection: Binding(
                    get: { model.video.clampedRotation },
                    set: { rotation in model.updateVideo { $0.rotation = rotation } }
                )) {
                    Text("0°").tag(0)
                    Text("90°").tag(90)
                    Text("180°").tag(180)
                    Text("270°").tag(270)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 260)
            }

            SettingsPickerRow(title: "Transition") {
                Picker("Transition", selection: Binding(
                    get: { model.video.transition },
                    set: { transition in model.updateVideo { $0.transition = transition } }
                )) {
                    Text("Cut").tag(DesktopVideoSettings.Transition.cut)
                    Text("Cross-fade").tag(DesktopVideoSettings.Transition.crossfade)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 220)
            }

            if model.video.transition == .crossfade {
                SliderRow(
                    title: "Fade",
                    value: model.video.transitionDuration,
                    range: 0.2...3,
                    step: 0.1,
                    valueText: String(format: "%.1f s", model.video.transitionDuration),
                    set: { duration in model.updateVideo { $0.transitionDuration = duration } }
                )
            }
        }
    }

    private var playbackCard: some View {
        PaneCard(
            title: "Playlist & playback",
            note: "Advances the playlist on every display at the chosen interval — even while paused or auto-paused, so a paused wallpaper doesn’t show the same frame forever."
        ) {
            Toggle("Change video periodically", isOn: Binding(
                get: { model.video.autoAdvance },
                set: { on in model.updateVideo { $0.autoAdvance = on } }
            ))
            if model.video.autoAdvance {
                SliderRow(
                    title: "Every",
                    value: model.video.clampedInterval,
                    range: 30...600,
                    step: 15,
                    valueText: DesktopPicturePane.formatDuration(model.video.clampedInterval),
                    set: { interval in model.updateVideo { $0.autoAdvanceInterval = interval } }
                )
            }
            Toggle("Advance while paused", isOn: Binding(
                get: { model.video.advanceWhilePaused },
                set: { on in model.updateVideo { $0.advanceWhilePaused = on } }
            ))

            HStack(spacing: 10) {
                Button(telemetry.videoPaused ? "Play" : "Pause") { model.primaryPlaybackAction() }
                    .disabled(!model.video.isEnabled)
                Button("Previous") { model.previousVideo() }
                    .disabled(!model.video.isEnabled || telemetry.videoCount == 0)
                Button("Next") { model.nextVideo() }
                    .disabled(!model.video.isEnabled || telemetry.videoCount == 0)
                if telemetry.isOverriding {
                    Button("Let Guards Pause Again") { model.overrideGuards() }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var guardsCard: some View {
        PaneCard(
            title: "Auto-pause",
            note: "Stops decoding when the picture is not being looked at, or when the Mac needs the cycles. Playback resumes as soon as the condition clears."
        ) {
            Toggle("Pause when wallpaper is hidden", isOn: Binding(
                get: { model.video.guards.pauseWhenCovered },
                set: { on in model.updateGuards { $0.pauseWhenCovered = on } }
            ))
            if model.video.guards.pauseWhenCovered {
                SliderRow(
                    title: "Covered",
                    value: model.video.guards.clampedThreshold,
                    range: 0.2...1.0,
                    step: 0.05,
                    valueText: "\(Int((model.video.guards.clampedThreshold * 100).rounded()))%",
                    set: { threshold in model.updateGuards { $0.coverageThreshold = threshold } }
                )
                Text(String(format: "Right now: %.0f%% of the busiest display is covered.", telemetry.videoCoverage * 100))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            Divider()

            Toggle("Pause on battery", isOn: Binding(
                get: { model.video.guards.pauseOnBattery },
                set: { on in model.updateGuards { $0.pauseOnBattery = on } }
            ))
            Toggle("Pause in Low Power Mode", isOn: Binding(
                get: { model.video.guards.pauseInLowPowerMode },
                set: { on in model.updateGuards { $0.pauseInLowPowerMode = on } }
            ))
            Toggle("Pause under thermal pressure", isOn: Binding(
                get: { model.video.guards.pauseUnderThermalPressure },
                set: { on in model.updateGuards { $0.pauseUnderThermalPressure = on } }
            ))
            Toggle("Pause while the camera is in use", isOn: Binding(
                get: { model.video.guards.pauseWhileCameraInUse },
                set: { on in model.updateGuards { $0.pauseWhileCameraInUse = on } }
            ))

            if !telemetry.pauseReasons.isEmpty, model.video.isEnabled {
                Text("Paused: " + telemetry.pauseReasons.map(\.title).joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(AppTone.warning.color)
            }
        }
    }
}

private struct AerialCatalogueCard: View {
    @ObservedObject var model: DesktopPictureModel
    @State private var tab = 0
    @State private var url = ""
    @State private var title = ""
    @State private var duration = ""

    var body: some View {
        PaneCard(
            title: "Aerial catalogue",
            note: "Browse imported Aerial packs by time of day, scene or pack; cache a scene for offline playback, or add a live mp4/HLS stream."
        ) {
            Picker("Section", selection: $tab) {
                Text("Catalogue").tag(0)
                Text("Live Feeds").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 280)

            if tab == 0 { catalogue } else { feeds }
        }
    }

    private var catalogue: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.catalogueVideos.isEmpty {
                Text("No Aerial catalogue yet. Import a videos.json or a community entries.json above; packs add to each other and keep their own name for filtering.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                filterBar
                if model.filteredCatalogue.isEmpty {
                    Text("No scenes match these filters.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 10)],
                                  alignment: .leading, spacing: 10) {
                            ForEach(model.filteredCatalogue) { video in
                                CachedSceneTile(model: model, video: video)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(maxHeight: 320)
                }
                licenceNotice
            }
        }
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            Menu("Time: \(model.catalogFilter.phase?.title ?? "Any")") {
                Button("Any time") { model.catalogFilter.phase = nil }
                ForEach(model.cataloguePhases, id: \.self) { phase in
                    Button(phase.title) { model.catalogFilter.phase = phase }
                }
            }
            .frame(maxWidth: 170)

            Menu("Scene: \(model.catalogFilter.scene ?? "Any")") {
                Button("Any scene") { model.catalogFilter.scene = nil }
                ForEach(model.catalogueScenes, id: \.self) { scene in
                    Button(scene.capitalized) { model.catalogFilter.scene = scene }
                }
            }
            .frame(maxWidth: 180)

            Menu("Pack: \(model.catalogFilter.pack ?? "All")") {
                Button("All packs") { model.catalogFilter.pack = nil }
                ForEach(model.cataloguePacks, id: \.self) { pack in
                    Button(pack) { model.catalogFilter.pack = pack }
                }
            }
            .frame(maxWidth: 180)

            Toggle("Cached only", isOn: $model.catalogFilter.cachedOnly)
                .toggleStyle(.checkbox)

            Spacer(minLength: 0)

            Text("\(model.filteredCatalogue.count) of \(model.catalogueVideos.count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            if model.catalogFilter.isActive {
                Button("Reset") { model.catalogFilter = AerialCatalogFilter() }
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
    }

    private var licenceNotice: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            Text("Licence notices")
                .font(.caption.weight(.semibold))
            Text("Aerial footage remains the property of its rights holders (Apple's aerial screensavers). Wijeti uses the MIT-licensed Aerial project's manifest format and does not redistribute footage. Community expansion packs are third-party works under their own licences; check a pack's terms before caching or redistributing its scenes.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !model.cataloguePacks.isEmpty {
                Text("Loaded packs: \(model.cataloguePacks.joined(separator: ", "))")
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
            }
        }
    }

    private var feeds: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("https://example.com/live.m3u8 or .mp4", text: $url)
                    .textFieldStyle(.roundedBorder)
                TextField("Title", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 130)
                TextField("Minutes", text: $duration)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 70)
                Button("Add") {
                    model.addFeed(title: title, urlString: url, durationMinutes: duration)
                    url = ""; title = ""; duration = ""
                }
                .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if model.video.feeds.isEmpty {
                Text("No live feeds yet. Direct mp4 and HLS (.m3u8) URLs play in the wallpaper like a normal scene.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.video.feeds) { feed in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(feed.title).font(.callout.weight(.medium))
                                Text(feed.kind.title)
                                    .font(.system(size: 9, weight: .semibold))
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(Capsule().fill(AppColor.chipFill))
                                if let duration = feed.duration {
                                    Text(DesktopPicturePane.formatDuration(duration))
                                        .font(.caption).foregroundStyle(.tertiary)
                                }
                            }
                            Text(feed.url.absoluteString)
                                .font(.caption.monospaced())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 0)
                        Button("Remove") { model.removeFeed(feed.id) }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                }
            }

            if !model.feedToolRequirements.isEmpty {
                Divider()
                ForEach(model.feedToolRequirements, id: \.tool) { requirement in
                    HStack(spacing: 8) {
                        Text(requirement.tool)
                            .font(.callout.monospaced())
                        Text(requirement.installed ? "Installed" : "Not installed")
                            .font(.caption)
                            .foregroundStyle(requirement.installed ? Color.green : Color.orange)
                        Spacer(minLength: 0)
                        if !requirement.installed {
                            Text(FeedToolchain.installCommand(for: requirement.tool))
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                            Button("Copy") { model.copyInstallCommand(for: requirement.tool) }
                                .buttonStyle(.link)
                                .font(.caption)
                        }
                    }
                }
            }

            Text("RTSP cameras and YouTube Live are remembered here, but this build does not pipe them into AVPlayer: they need ffmpeg or yt-dlp, and honest playback needs more than detection. Direct mp4 and HLS feeds play now.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            if !model.feedMessage.isEmpty {
                Text(model.feedMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct CachedSceneTile: View {
    @ObservedObject var model: DesktopPictureModel
    let video: WallpaperVideo

    private var key: String { video.url.absoluteString }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(video.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                Spacer(minLength: 0)
                if model.isCached(video) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(.green)
                        .help("Cached on disk")
                }
            }
            if let caption = video.caption, !caption.isEmpty {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            HStack(spacing: 4) {
                if let phase = video.timeOfDay {
                    badge(phase.title)
                }
                if let scene = video.scene {
                    badge(scene.capitalized)
                }
            }
            HStack(spacing: 8) {
                Button("Use") { model.play(video) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                if let progress = model.cacheProgress[key] {
                    ProgressView(value: progress)
                        .frame(width: 72)
                        .controlSize(.small)
                } else if model.isCached(video) {
                    Button("Remove") { model.removeCachedVideo(video) }
                        .buttonStyle(.link)
                        .font(.caption)
                } else {
                    Button("Cache") { model.cacheVideo(video) }
                        .buttonStyle(.link)
                        .font(.caption)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(AppColor.chipFill)
        )
        .contextMenu {
            Button("Play") { model.play(video) }
            if model.isCached(video) {
                Button("Remove from Cache") { model.removeCachedVideo(video) }
            } else {
                Button("Cache Locally") { model.cacheVideo(video) }
            }
        }
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .medium))
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(Capsule().fill(AppColor.chipFill))
            .foregroundStyle(.secondary)
    }
}

private struct VideoCacheCard: View {
    @ObservedObject var model: DesktopPictureModel

    var body: some View {
        PaneCard(
            title: "Video cache",
            note: "Cached scenes play from disk and survive relaunches. The quota is enforced least-recently-used first, and clearing the cache never touches your own files."
        ) {
            SettingsPickerRow(title: "Playback") {
                Picker("Playback", selection: Binding(
                    get: { model.video.playbackSource },
                    set: { model.setPlaybackSource($0) }
                )) {
                    Text("Stream").tag(DesktopVideoSettings.PlaybackSource.stream)
                    Text("Cache locally").tag(DesktopVideoSettings.PlaybackSource.cache)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 240)
            }

            SliderRow(
                title: "Quota",
                value: Double(model.video.clampedCacheQuota) / 1_073_741_824,
                range: 1...100,
                step: 1,
                valueText: "\(Int(Double(model.video.clampedCacheQuota) / 1_073_741_824)) GB",
                set: { gigabytes in
                    model.setCacheQuota(Int64(gigabytes.rounded()) * 1_073_741_824)
                }
            )

            HStack(spacing: 10) {
                Text("Cached: \(DesktopPictureModel.bytesText(model.cacheBytes))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Clear Cache") { model.clearCache() }
                    .disabled(model.cacheBytes == 0)
            }

            if !model.videoMessage.isEmpty {
                Text(model.videoMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
