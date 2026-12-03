import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WijetiCore

/// Equinox-style studio: choose a dynamic type, drop photos, place them on the sun's arc or a
/// clock, then either play the pack inside Wijeti or export a native macOS `.heic`.
struct DynamicStudioView: View {
    @ObservedObject var model: DynamicStudioModel

    private static let gutter = AppMetrics.paneGutter
    @Environment(\.colorScheme) private var colorScheme
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    modePicker
                    if model.pack.mode == .solar {
                        solarSection
                    }
                    framesSection
                }
                .padding(.horizontal, Self.gutter)
                .padding(.top, 18)
                .padding(.bottom, 24)
            }
            Divider().overlay(AppColor.bentoHairline(isDark: isDark))
            actionBar
        }
        .background(AppColor.bentoCanvas(isDark: isDark))
        .onDrop(of: [.fileURL], isTargeted: $model.isDropTargeted) { providers in
            model.importProviders(providers)
            return true
        }
        .overlay(alignment: .center) {
            if model.isDropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.accentColor.opacity(0.12))
                    .overlay(
                        VStack(spacing: 8) {
                            Image(systemName: "photo.badge.plus").font(.system(size: 32))
                            Text("Drop images to add frames").font(.headline)
                        }
                        .foregroundStyle(Color.accentColor)
                    )
                    .padding(12)
                    .allowsHitTesting(false)
            }
        }
        .alert("Dynamic wallpaper", isPresented: Binding(
            get: { model.exportMessage != nil },
            set: { if !$0 { model.exportMessage = nil } }
        )) {
            if model.exportedURL != nil {
                Button("Set as macOS Wallpaper") { model.setExportedAsSystemWallpaper() }
                Button("Show in Finder") { model.revealExport() }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.exportMessage ?? "")
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("Dynamic Creator")
                        .font(.title2.weight(.semibold))
                    if model.isLive {
                        Text("LIVE")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.16), in: Capsule())
                            .foregroundStyle(.green)
                    }
                }
                Text("Build macOS Dynamic Desktop wallpapers that follow the sun, a clock, or Light and Dark Mode — then play them in Wijeti or export a native `.heic`.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            TextField("Pack name", text: Binding(
                get: { model.pack.name },
                set: { model.pack.name = $0 }
            ))
            .textFieldStyle(.roundedBorder)
            .frame(width: 220)
        }
    }

    // MARK: - Modes

    private var modePicker: some View {
        HStack(spacing: 10) {
            ForEach(DynamicWallpaperMode.allCases) { mode in
                Button { model.setMode(mode) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 7) {
                            Image(systemName: mode.symbol)
                                .foregroundStyle(model.pack.mode == mode ? Color.accentColor : .secondary)
                            Text(mode.title).font(.system(size: 13, weight: .semibold))
                            Spacer()
                            if model.pack.mode == mode {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        Text(mode.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: AppMetrics.smallRadius, style: .continuous)
                            .fill(model.pack.mode == mode
                                  ? Color.accentColor.opacity(0.1)
                                  : Color.primary.opacity(0.04))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AppMetrics.smallRadius, style: .continuous)
                            .stroke(model.pack.mode == mode
                                    ? Color.accentColor.opacity(0.45)
                                    : Color.primary.opacity(0.09), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Solar

    private var solarSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                locationControls
                Divider().frame(height: 76)
                timelineControls
            }
            .padding(14)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(spacing: 2) {
                SolarTimelineView(
                    day: model.solarDay,
                    scrubFraction: $model.scrubFraction,
                    current: model.currentSun,
                    timeZone: model.timeZone
                )
                .frame(height: 128)
                HStack {
                    TimelineMarker(label: "Sunrise", date: model.solarDay.sunrise, timeZone: model.timeZone)
                    Spacer()
                    Text(Self.clock(model.scrubDate, timeZone: model.timeZone))
                        .font(.caption.monospacedDigit().weight(.semibold))
                    Spacer()
                    TimelineMarker(label: "Sunset", date: model.solarDay.sunset, timeZone: model.timeZone)
                }
            }
            .padding(14)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var locationControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("LOCATION")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                TextField("Search a city", text: $model.locationQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.searchLocation() }
                Button(model.isSearchingLocation ? "…" : "Search") { model.searchLocation() }
                    .disabled(model.isSearchingLocation)
                if !model.locationResults.isEmpty {
                    Menu("Results") {
                        ForEach(Array(model.locationResults.enumerated()), id: \.offset) { _, placemark in
                            Button(placemark.name ?? placemark.locality ?? "Unnamed place") {
                                model.chooseLocation(placemark)
                            }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .frame(maxWidth: 84)
                }
            }
            HStack(spacing: 6) {
                TextField("Latitude", text: $model.latitudeText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 88)
                    .onSubmit { model.commitLocationText() }
                TextField("Longitude", text: $model.longitudeText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 88)
                    .onSubmit { model.commitLocationText() }
                Button("Apply") { model.commitLocationText() }
                    .fixedSize(horizontal: true, vertical: false)
            }
            HStack(spacing: 8) {
                Button("Use Current Location") { model.useCurrentLocation() }
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                Text(model.pack.locationName ?? "No place selected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                DatePicker("", selection: Binding(
                    get: { model.selectedDate },
                    set: { model.setDate($0) }
                ), displayedComponents: .date)
                .labelsHidden()
                .datePickerStyle(.compact)
                .controlSize(.small)
                .help("The day whose sun arc is shown")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var timelineControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SUN NOW")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(model.currentSunLabel)
                .font(.system(size: 15, weight: .medium).monospacedDigit())
            Text("\(Self.clock(model.scrubDate, timeZone: model.timeZone)) · \(model.solarDay.samples.isEmpty ? "" : "drag the timeline")")
                .font(.caption)
                .foregroundStyle(.secondary)
            Toggle("Auto-match EXIF", isOn: $model.autoMatchEXIF)
                .toggleStyle(.checkbox)
                .controlSize(.mini)
                .help("Use each photo's GPS and capture time to place it")
            if let selected = model.selectedFrameID {
                Button("Apply This Sun to Selected Frame") { model.applyCurrentSun(to: selected) }
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Frames

    private var framesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Frames")
                    .font(.headline)
                Text("\(model.pack.frames.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                if let issue = model.pack.validationIssue, !model.pack.frames.isEmpty {
                    Label(issue, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Button { model.chooseImages() } label: {
                    Label("Add Images…", systemImage: "plus")
                }
            }

            if model.pack.frames.isEmpty {
                emptyDropZone
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 244), spacing: 12)],
                    spacing: 12
                ) {
                    ForEach(model.pack.frames) { frame in
                        DynamicFrameCard(model: model, frameID: frame.id)
                    }
                }
            }
        }
    }

    private var emptyDropZone: some View {
        Button { model.chooseImages() } label: {
            VStack(spacing: 8) {
                Image(systemName: "photo.stack")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(.secondary)
                Text("Drop photos here, or choose files")
                    .font(.callout)
                Text("JPEG, PNG, HEIC or TIFF. EXIF GPS + capture time fills in the solar angle automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .foregroundStyle(Color.secondary.opacity(0.3))
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Action bar

    private var actionBar: some View {
        HStack(spacing: 10) {
            if model.isLive {
                Button("Stop Live") { model.stopLive() }
                    .controlSize(.small)
            } else {
                Button("Apply Live in Wijeti") { model.applyLive() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!model.canExport)
            }
            Button("Export .heic…") { exportHEIC() }
                .controlSize(.small)
                .disabled(!model.canExport)

            Divider().frame(height: 20)

            Picker("Resolution", selection: $model.resolution) {
                ForEach(DynamicHeicResolution.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 190)
            .help("Longest edge; images are never upscaled")

            HStack(spacing: 6) {
                Text("Quality")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                Slider(value: $model.quality, in: 0.75...1.0)
                    .frame(width: 100)
                Text("\(Int(model.quality * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .trailing)
            }

            Spacer()
            if !model.status.isEmpty {
                Text(model.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, Self.gutter)
        .padding(.vertical, 10)
    }

    private func exportHEIC() {
        let panel = NSSavePanel()
        panel.title = "Export Dynamic Wallpaper"
        panel.nameFieldStringValue = "\(model.pack.name).heic"
        panel.canCreateDirectories = true
        let heic = UTType(filenameExtension: "heic") ?? .image
        panel.allowedContentTypes = [heic]
        if panel.runModal() == .OK, let url = panel.url {
            model.export(to: url)
        }
    }

    static func clock(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}

// MARK: - Timeline

private struct TimelineMarker: View {
    let label: String
    let date: Date?
    let timeZone: TimeZone

    var body: some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            Text(date.map { DynamicStudioView.clock($0, timeZone: timeZone) } ?? "—")
                .monospacedDigit()
        }
        .font(.caption)
    }
}

private struct SolarTimelineView: View {
    let day: SolarDay
    @Binding var scrubFraction: Double
    let current: SolarPosition
    let timeZone: TimeZone

    var body: some View {
        GeometryReader { proxy in
            Canvas { context, size in
                let horizon = size.height / 2
                let inset: CGFloat = 8

                var horizonPath = Path()
                horizonPath.move(to: CGPoint(x: 0, y: horizon))
                horizonPath.addLine(to: CGPoint(x: size.width, y: horizon))
                context.stroke(horizonPath, with: .color(.secondary.opacity(0.3)),
                               style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                guard day.samples.count > 1 else { return }
                var arc = Path()
                for (index, sample) in day.samples.enumerated() {
                    let x = CGFloat(index) / CGFloat(day.samples.count - 1) * size.width
                    let y = horizon - CGFloat(sample.altitude / 90) * (horizon - inset)
                    if index == 0 { arc.move(to: CGPoint(x: x, y: y)) }
                    else { arc.addLine(to: CGPoint(x: x, y: y)) }
                }
                context.stroke(arc, with: .linearGradient(
                    Gradient(colors: [Color.orange.opacity(0.85), Color.accentColor.opacity(0.9), Color.orange.opacity(0.85)]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: size.width, y: 0)
                ), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))

                for marker in [day.sunrise, day.sunset] {
                    guard let marker else { continue }
                    let fraction = marker.timeIntervalSince(day.samples[0].timestamp) / 86_400
                    let x = CGFloat(min(max(fraction, 0), 1)) * size.width
                    var tick = Path()
                    tick.move(to: CGPoint(x: x, y: inset))
                    tick.addLine(to: CGPoint(x: x, y: size.height - inset))
                    context.stroke(tick, with: .color(.secondary.opacity(0.25)), lineWidth: 1)
                }

                let orbX = CGFloat(min(max(scrubFraction, 0), 1)) * size.width
                let orbY = horizon - CGFloat(current.altitude / 90) * (horizon - inset)
                let orbRect = CGRect(x: orbX - 6, y: orbY - 6, width: 12, height: 12)
                context.fill(Path(ellipseIn: orbRect), with: .color(.orange))
                context.stroke(Path(ellipseIn: orbRect.insetBy(dx: -3, dy: -3)),
                               with: .color(.orange.opacity(0.35)), lineWidth: 2)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                scrubFraction = min(max(Double(value.location.x / max(proxy.size.width, 1)), 0), 1)
            })
        }
        .accessibilityLabel("Solar timeline")
        .accessibilityValue("Altitude \(Int(current.altitude)) degrees, azimuth \(Int(current.azimuth)) degrees")
    }
}

// MARK: - Frame card

private struct DynamicFrameCard: View {
    @ObservedObject var model: DynamicStudioModel
    let frameID: UUID
    @State private var thumbnail: NSImage?

    private var frame: DynamicFrame? {
        model.pack.frames.first { $0.id == frameID }
    }

    private var isSelected: Bool { model.selectedFrameID == frameID }

    var body: some View {
        if let frame {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    Group {
                        if let thumbnail {
                            Image(nsImage: thumbnail)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        } else {
                            Rectangle().fill(Color.secondary.opacity(0.12))
                                .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
                        }
                    }
                    .frame(height: 104)
                    .clipped()
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: 4) {
                            if frame.source == .exif {
                                badge("EXIF MATCHED", color: .blue)
                            } else if frame.isSolarReady && model.pack.mode == .solar {
                                badge("MANUAL", color: .secondary)
                            }
                        }
                        .padding(6)
                    }
                    .onTapGesture { model.selectedFrameID = frameID }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
                )

                HStack(spacing: 4) {
                    Text(frame.fileName)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 2)
                    Image(systemName: "line.3.horizontal")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .help("Drag onto another card to reorder")
                        .onDrag { NSItemProvider(object: frameID.uuidString as NSString) }
                }

                controls(for: frame)

                HStack(spacing: 8) {
                    Button { model.setPrimaryLight(frameID) } label: {
                        Image(systemName: frame.isPrimaryLight ? "sun.max.fill" : "sun.max")
                            .foregroundStyle(frame.isPrimaryLight ? .orange : .secondary)
                    }
                    .help("Primary Light preview")
                    Button { model.setPrimaryDark(frameID) } label: {
                        Image(systemName: frame.isPrimaryDark ? "moon.fill" : "moon")
                            .foregroundStyle(frame.isPrimaryDark ? .indigo : .secondary)
                    }
                    .help("Primary Dark preview")
                    Spacer()
                    Button { model.moveFrame(id: frameID, by: -1) } label: {
                        Image(systemName: "arrow.up")
                    }
                    .help("Move earlier")
                    Button { model.moveFrame(id: frameID, by: 1) } label: {
                        Image(systemName: "arrow.down")
                    }
                    .help("Move later")
                    Button(role: .destructive) { model.removeFrame(id: frameID) } label: {
                        Image(systemName: "trash")
                    }
                    .help("Remove frame")
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
            .padding(10)
            .background(Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .onAppear { loadThumbnail(frame) }
            .onChange(of: frame.filePath) { _, _ in loadThumbnail(frame) }
            .dropDestination(for: String.self) { identifiers, _ in
                guard let first = identifiers.first, let source = UUID(uuidString: first) else {
                    return false
                }
                model.moveFrame(id: source, before: frameID)
                return true
            }
        }
    }

    @ViewBuilder
    private func controls(for frame: DynamicFrame) -> some View {
        switch model.pack.mode {
        case .solar:
            HStack(spacing: 4) {
                TextField("Alt", text: Binding(
                    get: { frame.altitude.map { String(format: "%.1f", $0) } ?? "" },
                    set: { model.setAltitude(Double($0), for: frameID) }
                ))
                .textFieldStyle(.roundedBorder)
                .frame(width: 54)
                TextField("Az", text: Binding(
                    get: { frame.azimuth.map { String(format: "%.0f", $0) } ?? "" },
                    set: { model.setAzimuth(Double($0), for: frameID) }
                ))
                .textFieldStyle(.roundedBorder)
                .frame(width: 50)
                Button("Use Sun") { model.applyCurrentSun(to: frameID) }
                    .controlSize(.mini)
            }
        case .time:
            HStack(spacing: 4) {
                TextField("HH:MM", text: Binding(
                    get: { frame.timeLabel },
                    set: { text in
                        let parts = text.split(separator: ":")
                        if parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]) {
                            model.setTime(minutes: hour * 60 + minute, for: frameID)
                        }
                    }
                ))
                .textFieldStyle(.roundedBorder)
                .frame(width: 62)
                Button("Use Timeline") { model.applyScrubbedTime(to: frameID) }
                    .controlSize(.mini)
            }
        case .appearance:
            Picker("Appearance", selection: Binding(
                get: { frame.appearance ?? .light },
                set: { model.setAppearance($0, for: frameID) }
            )) {
                Text("Light Mode").tag(DynamicAppearanceRole.light)
                Text("Dark Mode").tag(DynamicAppearanceRole.dark)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 8, weight: .bold))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(.regularMaterial, in: Capsule())
            .foregroundStyle(color)
    }

    private func loadThumbnail(_ frame: DynamicFrame) {
        thumbnail = NSImage(contentsOf: frame.url)
    }
}
