import AppKit
import CoreLocation
import WijetiCore

/// State and actions for the Dynamic Creator: one pack being edited, the solar day used by the
/// timeline, and the two ways out (apply live or export a native HEIC).
@MainActor
final class DynamicStudioModel: ObservableObject {
    @Published var pack: DynamicWallpaperPack
    @Published var selectedFrameID: UUID?
    @Published var status = ""
    @Published var isDropTargeted = false
    @Published var isLive = false
    @Published var resolution: DynamicHeicResolution = .original
    @Published var quality: Double = 0.92
    @Published var latitudeText = ""
    @Published var longitudeText = ""
    @Published var locationQuery = ""
    @Published var locationResults: [CLPlacemark] = []
    @Published var isSearchingLocation = false
    /// When on, dropped photos with GPS + capture time get their sun angle automatically.
    @Published var autoMatchEXIF = true
    @Published var exportedURL: URL?
    @Published var exportMessage: String?

    /// 0…1 across the selected local day; drives the sun timeline and the live readouts.
    @Published var scrubFraction: Double = 0.5
    /// The day whose sun arc the timeline draws.
    @Published var selectedDate = Date()

    let host: HostApp
    private var didLoad = false
    private let locationFinder = StudioLocationFinder()

    init(host: HostApp) {
        self.host = host
        var initial = DynamicWallpaperPack(name: "My Dynamic Wallpaper", mode: .solar)
        if let latitude = host.wallpaper.settings.latitude,
           let longitude = host.wallpaper.settings.longitude {
            initial.latitude = latitude
            initial.longitude = longitude
        }
        pack = initial
        selectedDate = initial.captureDate ?? Date()
        if let latitude = initial.latitude { latitudeText = String(format: "%.4f", latitude) }
        if let longitude = initial.longitude { longitudeText = String(format: "%.4f", longitude) }
        let now = Date()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        scrubFraction = Double((parts.hour ?? 12) * 60 + (parts.minute ?? 0)) / 1440

        locationFinder.onLocation = { [weak self] location in
            guard let self else { return }
            self.pack.latitude = location.coordinate.latitude
            self.pack.longitude = location.coordinate.longitude
            self.pack.locationName = "Current Location"
            self.syncLocationText()
            self.status = "Location set to the current position."
        }
        locationFinder.onFailure = { [weak self] message in
            self?.status = message
        }
        host.dynamicWallpaper.onStateChange = { [weak self] in
            guard let self else { return }
            self.isLive = self.host.dynamicWallpaper.isActive
            if let live = self.host.dynamicWallpaper.activePack, live.id == self.pack.id {
                self.pack = live
                self.syncLocationText()
            }
        }
        didLoad = true
        isLive = host.dynamicWallpaper.isActive
    }

    // MARK: - Derived solar data

    var timeZone: TimeZone { .current }

    var dayStart: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.startOfDay(for: pack.captureDate ?? Date())
    }

    var scrubDate: Date {
        dayStart.addingTimeInterval(min(max(scrubFraction, 0), 1) * 86_400)
    }

    var solarDay: SolarDay {
        SolarCalculator.day(
            latitude: currentLatitude ?? 42.42,
            longitude: currentLongitude ?? 12.10,
            date: pack.captureDate ?? Date(),
            timeZone: timeZone
        )
    }

    var currentSun: SolarPosition {
        SolarCalculator.position(
            latitude: currentLatitude ?? 42.42,
            longitude: currentLongitude ?? 12.10,
            date: scrubDate,
            timeZone: timeZone
        )
    }

    var currentSunLabel: String {
        String(format: "Altitude %+.1f°   Azimuth %.1f°", currentSun.altitude, currentSun.azimuth)
    }

    var solarFrameCount: Int { pack.frames.filter(\.isSolarReady).count }
    var canExport: Bool { pack.validationIssue == nil }

    var currentLatitude: Double? { pack.latitude ?? Double(latitudeText) }
    var currentLongitude: Double? { pack.longitude ?? Double(longitudeText) }

    // MARK: - Mode + location

    func setMode(_ mode: DynamicWallpaperMode) {
        guard mode != pack.mode else { return }
        pack.mode = mode
        ensureModeDefaults()
        status = "\(mode.title) mode selected."
    }

    /// Fills the fields the newly chosen mode needs, so switching modes never leaves a pack that
    /// looks ready but has no values to export.
    private func ensureModeDefaults() {
        guard didLoad, !pack.frames.isEmpty else { return }
        switch pack.mode {
        case .solar:
            let sun = currentSun
            for index in pack.frames.indices where !pack.frames[index].isSolarReady {
                pack.frames[index].altitude = sun.altitude
                pack.frames[index].azimuth = sun.azimuth
            }
        case .time:
            let step = max(1, 1440 / max(pack.frames.count, 1))
            for index in pack.frames.indices where pack.frames[index].timeMinutes == nil {
                pack.frames[index].timeMinutes = min(1439, index * step)
            }
        case .appearance:
            for index in pack.frames.indices where pack.frames[index].appearance == nil {
                pack.frames[index].appearance = index.isMultiple(of: 2) ? .light : .dark
            }
            pack.normalizePrimaryFlags()
        }
    }

    func setDate(_ date: Date) {
        selectedDate = date
        pack.captureDate = date
    }

    func setLocation(latitude: Double, longitude: Double, name: String? = nil) {
        pack.latitude = latitude
        pack.longitude = longitude
        if let name { pack.locationName = name }
        syncLocationText()
    }

    func commitLocationText() {
        if let latitude = Double(latitudeText.trimmingCharacters(in: .whitespaces)),
           let longitude = Double(longitudeText.trimmingCharacters(in: .whitespaces)),
           (-90...90).contains(latitude), (-180...180).contains(longitude) {
            pack.latitude = latitude
            pack.longitude = longitude
            pack.locationName = "Custom coordinates"
            status = "Location updated."
        } else {
            status = "Latitude must be −90…90 and longitude −180…180."
        }
    }

    func useCurrentLocation() {
        locationFinder.request()
    }

    func searchLocation() {
        let query = locationQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        isSearchingLocation = true
        CLGeocoder().geocodeAddressString(query) { [weak self] placemarks, error in
            Task { @MainActor in
                guard let self else { return }
                self.isSearchingLocation = false
                if let error {
                    self.status = "Location search failed: \(error.localizedDescription)"
                    return
                }
                self.locationResults = Array((placemarks ?? []).prefix(8))
                if self.locationResults.isEmpty { self.status = "No places matched \"\(query)\"." }
            }
        }
    }

    func chooseLocation(_ placemark: CLPlacemark) {
        guard let coordinate = placemark.location?.coordinate else { return }
        setLocation(latitude: coordinate.latitude, longitude: coordinate.longitude, name: placemark.name)
        status = "Location set to \(placemark.name ?? "the selected place")."
    }

    private func syncLocationText() {
        if let latitude = pack.latitude { latitudeText = String(format: "%.4f", latitude) }
        if let longitude = pack.longitude { longitudeText = String(format: "%.4f", longitude) }
    }

    // MARK: - Frames

    func addImages(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        // A dynamic HEIC already contains a whole pack: unpack it instead of treating it as one
        // still frame. A static HEIC falls through and is added like any other photo.
        if let dynamic = urls.first(where: { $0.pathExtension.lowercased() == "heic" }),
           let imported = try? DynamicHeicImporter.importPack(from: dynamic) {
            var restored = imported
            restored.latitude = pack.latitude
            restored.longitude = pack.longitude
            restored.locationName = pack.locationName
            restored.captureDate = pack.captureDate
            pack = restored
            selectedDate = pack.captureDate ?? Date()
            selectedFrameID = pack.frames.first?.id
            status = "Unpacked \(pack.frames.count) frames from \(dynamic.lastPathComponent) (\(pack.mode.title) metadata)."
            return
        }
        let startIndex = pack.frames.count
        for (offset, url) in urls.enumerated() {
            let index = startIndex + offset
            let metadata = PhotoSolarMetadataReader.read(url: url)
            var frame = DynamicFrame(filePath: url.path)

            switch pack.mode {
            case .solar:
                if autoMatchEXIF,
                   let latitude = metadata.latitude, let longitude = metadata.longitude,
                   let date = metadata.captureDate {
                    let sun = SolarCalculator.position(
                        latitude: latitude, longitude: longitude, date: date,
                        timeZone: metadata.timeZone ?? timeZone
                    )
                    frame.altitude = sun.altitude
                    frame.azimuth = sun.azimuth
                    frame.source = .exif
                } else {
                    let sun = currentSun
                    frame.altitude = sun.altitude
                    frame.azimuth = sun.azimuth
                    frame.source = .manual
                }
            case .time:
                if autoMatchEXIF, let date = metadata.captureDate {
                    var calendar = Calendar(identifier: .gregorian)
                    calendar.timeZone = metadata.timeZone ?? timeZone
                    let parts = calendar.dateComponents([.hour, .minute], from: date)
                    frame.timeMinutes = (parts.hour ?? 12) * 60 + (parts.minute ?? 0)
                    frame.source = .exif
                } else {
                    let step = max(1, 1440 / max(pack.frames.count + urls.count, 1))
                    frame.timeMinutes = min(1439, index * step)
                }
            case .appearance:
                frame.appearance = index.isMultiple(of: 2) ? .light : .dark
            }
            pack.frames.append(frame)
        }
        if pack.mode == .appearance || pack.mode == .solar || pack.mode == .time {
            pack.normalizePrimaryFlags()
        }
        selectedFrameID = pack.frames.last?.id
        status = urls.count == 1 ? "Added \(urls[0].lastPathComponent)." : "Added \(urls.count) images."
    }

    func removeFrame(id: UUID) {
        pack.frames.removeAll { $0.id == id }
        pack.normalizePrimaryFlags()
        if selectedFrameID == id { selectedFrameID = pack.frames.first?.id }
    }

    /// Drag-and-drop reorder: inserts `source` immediately before `target`.
    func moveFrame(id source: UUID, before target: UUID) {
        guard source != target,
              let from = pack.frames.firstIndex(where: { $0.id == source }),
              let to = pack.frames.firstIndex(where: { $0.id == target })
        else { return }
        let frame = pack.frames.remove(at: from)
        let insertion = from < to ? to - 1 : to
        pack.frames.insert(frame, at: min(max(insertion, 0), pack.frames.count))
    }

    func moveFrame(id: UUID, by offset: Int) {
        guard let index = pack.frames.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard pack.frames.indices.contains(target) else { return }
        pack.frames.swapAt(index, target)
    }

    func setAltitude(_ value: Double?, for id: UUID) {
        guard let index = pack.frames.firstIndex(where: { $0.id == id }) else { return }
        pack.frames[index].altitude = value.map { min(max($0, -90), 90) }
        pack.frames[index].source = .manual
    }

    func setAzimuth(_ value: Double?, for id: UUID) {
        guard let index = pack.frames.firstIndex(where: { $0.id == id }) else { return }
        guard let value else { pack.frames[index].azimuth = nil; return }
        var wrapped = value.truncatingRemainder(dividingBy: 360)
        if wrapped < 0 { wrapped += 360 }
        pack.frames[index].azimuth = wrapped
        pack.frames[index].source = .manual
    }

    func setTime(minutes: Int?, for id: UUID) {
        guard let index = pack.frames.firstIndex(where: { $0.id == id }) else { return }
        pack.frames[index].timeMinutes = minutes.map { min(max($0, 0), 1439) }
        pack.frames[index].source = .manual
    }

    func setAppearance(_ role: DynamicAppearanceRole?, for id: UUID) {
        guard let index = pack.frames.firstIndex(where: { $0.id == id }) else { return }
        pack.frames[index].appearance = role
    }

    func setPrimaryLight(_ id: UUID) {
        guard let index = pack.frames.firstIndex(where: { $0.id == id }) else { return }
        pack.setPrimaryLight(index)
    }

    func setPrimaryDark(_ id: UUID) {
        guard let index = pack.frames.firstIndex(where: { $0.id == id }) else { return }
        pack.setPrimaryDark(index)
    }

    /// Applies the timeline's scrubbed sun to one frame.
    func applyCurrentSun(to id: UUID) {
        guard let index = pack.frames.firstIndex(where: { $0.id == id }) else { return }
        let sun = currentSun
        pack.frames[index].altitude = sun.altitude
        pack.frames[index].azimuth = sun.azimuth
        pack.frames[index].source = .manual
        status = "Sun angle applied to \(pack.frames[index].fileName)."
    }

    func applyScrubbedTime(to id: UUID) {
        guard let index = pack.frames.firstIndex(where: { $0.id == id }) else { return }
        pack.frames[index].timeMinutes = min(1439, Int(scrubFraction * 1440))
        pack.frames[index].source = .manual
    }

    func chooseImages() {
        let panel = NSOpenPanel()
        panel.title = "Add images to the dynamic wallpaper"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.jpeg, .png, .heic, .tiff, .image]
        if panel.runModal() == .OK {
            addImages(panel.urls)
        }
    }

    func importProviders(_ providers: [NSItemProvider]) {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                guard let url, url.isFileURL else { return }
                Task { @MainActor in self?.addImages([url]) }
            }
        }
    }

    /// Diagnostic helper for `--dynamic-studio-samples`: draws four gradient frames in the temp
    /// folder and places them on the sun arc, so the grid can be reviewed without real photos.
    func addSampleFrames() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WijetiDynamicSamples", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let palette: [(String, NSColor, NSColor)] = [
            ("Dawn.jpg", NSColor(calibratedRed: 0.16, green: 0.22, blue: 0.42, alpha: 1),
             NSColor(calibratedRed: 0.96, green: 0.62, blue: 0.38, alpha: 1)),
            ("Morning.jpg", NSColor(calibratedRed: 0.35, green: 0.62, blue: 0.86, alpha: 1),
             NSColor(calibratedRed: 0.93, green: 0.86, blue: 0.62, alpha: 1)),
            ("Noon.jpg", NSColor(calibratedRed: 0.20, green: 0.53, blue: 0.86, alpha: 1),
             NSColor(calibratedRed: 0.82, green: 0.93, blue: 1.0, alpha: 1)),
            ("Evening.jpg", NSColor(calibratedRed: 0.24, green: 0.20, blue: 0.36, alpha: 1),
             NSColor(calibratedRed: 0.91, green: 0.45, blue: 0.36, alpha: 1))
        ]
        var urls: [URL] = []
        for (name, top, bottom) in palette {
            let size = NSSize(width: 1280, height: 720)
            let image = NSImage(size: size)
            image.lockFocus()
            NSGradient(starting: bottom, ending: top)?
                .draw(in: NSRect(origin: .zero, size: size), angle: 90)
            image.unlockFocus()
            guard let tiff = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff),
                  let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
            else { continue }
            let url = directory.appendingPathComponent(name)
            try? data.write(to: url)
            urls.append(url)
        }
        addImages(urls)
        let sunAngles: [(Double, Double)] = [(-9, 96), (7, 112), (44, 168), (11, 242)]
        for (index, angles) in sunAngles.enumerated() where pack.frames.indices.contains(index) {
            pack.frames[index].altitude = angles.0
            pack.frames[index].azimuth = angles.1
            pack.frames[index].source = .exif
        }
        pack.latitude = 41.90
        pack.longitude = 12.50
        pack.locationName = "Rome"
        pack.captureDate = Date()
        pack.name = "Sample Solar Pack"
        pack.normalizePrimaryFlags()
        syncLocationText()
        status = "Loaded four sample frames."
    }

    // MARK: - Apply / export

    func applyLive() {
        if pack.latitude == nil || pack.longitude == nil { commitLocationText() }
        if pack.mode == .solar, pack.latitude == nil || pack.longitude == nil, pack.validationIssue == nil {
            status = "Set a location first so Wijeti can follow the sun."
            return
        }
        guard let issue = pack.validationIssue else {
            do {
                host.videoWallpaper.setEnabled(false)
                host.wallpaper.setMode(.off)
                let stored = try host.dynamicWallpaper.apply(pack)
                pack = stored
                isLive = true
                status = "Live on the desktop — \(stored.frames.count) frame(s), \(stored.mode.title) mode."
            } catch {
                status = "Could not apply the pack: \(error.localizedDescription)"
            }
            return
        }
        status = issue
    }

    func stopLive() {
        host.dynamicWallpaper.deactivate(restore: true)
        isLive = false
        status = "Stopped; your original desktop pictures are back."
    }

    func export(to url: URL) {
        guard let issue = pack.validationIssue else {
            var exportPack = pack
            exportPack.normalizePrimaryFlags()
            do {
                var isDirectory: ObjCBool = false
                let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                if exists, isDirectory.boolValue {
                    exportPack.name = url.deletingPathExtension().lastPathComponent
                } else {
                    exportPack.name = url.deletingPathExtension().lastPathComponent
                }
                try DynamicHeicEncoder.encode(
                    pack: exportPack, to: url,
                    options: DynamicHeicOptions(resolution: resolution, quality: quality)
                )
                exportedURL = url
                exportMessage = "Exported \(url.lastPathComponent) — \(exportPack.frames.count) frames, \(exportPack.mode.title) metadata."
            } catch {
                exportMessage = "Export failed: \(error.localizedDescription)"
            }
            return
        }
        exportMessage = issue
    }

    func setExportedAsSystemWallpaper() {
        guard let exportedURL else { return }
        var painted = 0
        for screen in NSScreen.screens {
            do {
                try NSWorkspace.shared.setDesktopImageURL(exportedURL, for: screen, options: [:])
                painted += 1
            } catch {
                NSLog("dynamic wallpaper: system apply failed on %@: %@",
                      screen.localizedName, error.localizedDescription)
            }
        }
        status = painted > 0
            ? "Set \(exportedURL.lastPathComponent) as the macOS desktop picture."
            : "macOS would not accept the file as a desktop picture."
    }

    func revealExport() {
        guard let exportedURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([exportedURL])
    }
}

/// One-shot CoreLocation bridge for "Use Current Location". Kept separate so the studio model
/// does not have to be a delegate (and so a refused permission produces a sentence, not a crash).
final class StudioLocationFinder: NSObject, CLLocationManagerDelegate {
    var onLocation: ((CLLocation) -> Void)?
    var onFailure: ((String) -> Void)?
    private let manager = CLLocationManager()

    func request() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            onFailure?("Location access is off. Allow it in System Settings → Privacy & Security → Location Services.")
        default:
            manager.requestLocation()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorized:
            manager.requestLocation()
        case .denied, .restricted:
            onFailure?("Location access is off. Allow it in System Settings → Privacy & Security → Location Services.")
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        onLocation?(location)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        onFailure?("Could not read the current location: \(error.localizedDescription)")
    }
}
