import Foundation

/// The three macOS dynamic-desktop types, using the XMP keys macOS already understands.
public enum DynamicWallpaperMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case solar
    case time
    case appearance

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .solar: return "Solar"
        case .time: return "Time"
        case .appearance: return "Appearance"
        }
    }

    public var detail: String {
        switch self {
        case .solar: return "Frames follow the sun's altitude and azimuth at your location."
        case .time: return "Frames follow a 24-hour schedule you set."
        case .appearance: return "One frame for Light Mode, one for Dark Mode."
        }
    }

    public var symbol: String {
        switch self {
        case .solar: return "sun.max"
        case .time: return "clock"
        case .appearance: return "circle.lefthalf.filled"
        }
    }

    /// The XMP tag macOS reads for this mode.
    public var metadataKey: String {
        switch self {
        case .solar: return "solar"
        case .time: return "h24"
        case .appearance: return "apr"
        }
    }
}

public enum DynamicAppearanceRole: String, Codable, CaseIterable, Sendable {
    case light
    case dark
}

public enum DynamicFrameSource: String, Codable, Sendable {
    case manual
    /// Altitude, azimuth and time came from the photo's EXIF GPS + capture time.
    case exif
}

/// One frame of a dynamic pack. The array order is the image index in the exported HEIC, so a
/// reorder in the studio is a reorder in the file.
public struct DynamicFrame: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var filePath: String
    public var altitude: Double?
    public var azimuth: Double?
    /// Minutes after midnight, 0…1439.
    public var timeMinutes: Int?
    public var appearance: DynamicAppearanceRole?
    public var source: DynamicFrameSource
    public var isPrimaryLight: Bool
    public var isPrimaryDark: Bool

    public init(
        id: UUID = UUID(),
        filePath: String,
        altitude: Double? = nil,
        azimuth: Double? = nil,
        timeMinutes: Int? = nil,
        appearance: DynamicAppearanceRole? = nil,
        source: DynamicFrameSource = .manual,
        isPrimaryLight: Bool = false,
        isPrimaryDark: Bool = false
    ) {
        self.id = id
        self.filePath = filePath
        self.altitude = altitude
        self.azimuth = azimuth
        self.timeMinutes = timeMinutes
        self.appearance = appearance
        self.source = source
        self.isPrimaryLight = isPrimaryLight
        self.isPrimaryDark = isPrimaryDark
    }

    public var url: URL { URL(fileURLWithPath: (filePath as NSString).expandingTildeInPath) }
    public var fileName: String { url.lastPathComponent }

    public var timeFraction: Double? {
        guard let timeMinutes else { return nil }
        return min(max(Double(timeMinutes) / 1440.0, 0), 1)
    }

    public var timeLabel: String {
        guard let timeMinutes else { return "—" }
        return String(format: "%02d:%02d", timeMinutes / 60, timeMinutes % 60)
    }

    public var isSolarReady: Bool { altitude != nil && azimuth != nil }
}

public struct DynamicWallpaperPack: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var mode: DynamicWallpaperMode
    public var frames: [DynamicFrame]
    public var latitude: Double?
    public var longitude: Double?
    public var locationName: String?
    /// The day the photographs were taken, used when EXIF has no timestamp.
    public var captureDate: Date?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String = "Untitled",
        mode: DynamicWallpaperMode = .solar,
        frames: [DynamicFrame] = [],
        latitude: Double? = nil,
        longitude: Double? = nil,
        locationName: String? = nil,
        captureDate: Date? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.mode = mode
        self.frames = frames
        self.latitude = latitude
        self.longitude = longitude
        self.locationName = locationName
        self.captureDate = captureDate
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var lightIndex: Int {
        frames.firstIndex(where: \.isPrimaryLight) ?? 0
    }

    public var darkIndex: Int {
        frames.firstIndex(where: \.isPrimaryDark) ?? max(0, frames.count - 1)
    }

    /// Keeps exactly one primary light and one primary dark frame. Without this, deleting the
    /// chosen frame would silently make macOS preview a different one than the studio shows.
    public mutating func normalizePrimaryFlags() {
        guard !frames.isEmpty else { return }
        var light = frames.firstIndex(where: \.isPrimaryLight)
        var dark = frames.firstIndex(where: \.isPrimaryDark)
        if light == nil {
            light = 0
            frames[0].isPrimaryLight = true
        }
        if dark == nil {
            dark = min(frames.count - 1, max(0, light ?? 0))
            frames[dark!].isPrimaryDark = true
        }
        for index in frames.indices where index != light {
            frames[index].isPrimaryLight = false
        }
        for index in frames.indices where index != dark {
            frames[index].isPrimaryDark = false
        }
    }

    public mutating func setPrimaryLight(_ index: Int) {
        guard frames.indices.contains(index) else { return }
        for position in frames.indices { frames[position].isPrimaryLight = position == index }
    }

    public mutating func setPrimaryDark(_ index: Int) {
        guard frames.indices.contains(index) else { return }
        for position in frames.indices { frames[position].isPrimaryDark = position == index }
    }

    /// Problems that would make an export meaningless, phrased for the studio.
    public var validationIssue: String? {
        guard !frames.isEmpty else { return "Add at least one image." }
        switch mode {
        case .appearance:
            let lights = frames.filter { $0.appearance == .light }.count
            let darks = frames.filter { $0.appearance == .dark }.count
            if lights == 0 || darks == 0 {
                return "Appearance packs need one Light frame and one Dark frame."
            }
            return nil
        case .solar:
            return frames.contains(where: { !$0.isSolarReady })
                ? "Every Solar frame needs an altitude and azimuth."
                : nil
        case .time:
            return frames.contains(where: { $0.timeMinutes == nil })
                ? "Every Time frame needs a clock time."
                : nil
        }
    }
}

/// Where packs and their compiled output live. A pack's frames are copied into its folder on
/// apply/export so a moved or deleted original cannot break a wallpaper that is already running.
public final class DynamicPackStore {
    public let root: URL
    private let fileManager = FileManager.default

    public init(root: URL) {
        self.root = root
    }

    public static func standard(settingsDirectory: URL) -> DynamicPackStore {
        DynamicPackStore(root: settingsDirectory.appendingPathComponent("DynamicPacks", isDirectory: true))
    }

    public func packDirectory(for pack: DynamicWallpaperPack) -> URL {
        root.appendingPathComponent(pack.id.uuidString, isDirectory: true)
    }

    public func imagesDirectory(for pack: DynamicWallpaperPack) -> URL {
        packDirectory(for: pack).appendingPathComponent("Frames", isDirectory: true)
    }

    /// Copies each frame into the pack folder, rewriting paths to the copies. Returns the pack
    /// that was written; callers should use that, not the one they passed in.
    @discardableResult
    public func save(_ pack: DynamicWallpaperPack) throws -> DynamicWallpaperPack {
        let directory = packDirectory(for: pack)
        let images = imagesDirectory(for: pack)
        try fileManager.createDirectory(at: images, withIntermediateDirectories: true)

        var stored = pack
        stored.updatedAt = Date()
        for index in stored.frames.indices {
            let source = stored.frames[index].url
            // Presets can already point inside the pack folder (a second save); do not copy them
            // onto themselves.
            if source.path.hasPrefix(images.path) { continue }
            let destination = images.appendingPathComponent(
                String(format: "%02d-%@", index, source.lastPathComponent)
            )
            if fileManager.fileExists(atPath: destination.path) {
                try? fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: source, to: destination)
            stored.frames[index].filePath = destination.path
        }
        stored.normalizePrimaryFlags()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(stored).write(
            to: directory.appendingPathComponent("Pack.json"), options: .atomic
        )
        return stored
    }

    public func load(id: UUID) -> DynamicWallpaperPack? {
        let url = root
            .appendingPathComponent(id.uuidString, isDirectory: true)
            .appendingPathComponent("Pack.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(DynamicWallpaperPack.self, from: data)
    }

    public func allPacks() -> [DynamicWallpaperPack] {
        guard let names = try? fileManager.contentsOfDirectory(atPath: root.path) else { return [] }
        return names.compactMap { UUID(uuidString: $0) }.compactMap(load(id:))
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    public func delete(id: UUID) {
        try? fileManager.removeItem(at: root.appendingPathComponent(id.uuidString, isDirectory: true))
    }

    public func exportURL(for pack: DynamicWallpaperPack) -> URL {
        packDirectory(for: pack).appendingPathComponent("\(pack.name).heic")
    }
}
