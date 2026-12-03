import Foundation

/// Metadata entry for one of the 555+ community and KatiKati widgets in `catalog/widgets.json`.
public struct CommunityWidget: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let author: String
    public let description: String
    public let category: String
    public let screenshot: String?
    public let repoUrl: String?
    public let downloadUrl: String?
    public let command: String?
    public let commandRisk: String?
    public let collection: String?
    public let inOfficialRepo: Bool
    public let hosted: Bool
    public let featured: Bool
    public let anchorLabel: String?
    public let modifiedAt: Double?

    public var isKatiKati: Bool { collection == "katikati" }

    /// True when the widget runs a non-trivial or unreviewed shell command (`network`, `destructive`,
    /// or `unknown`) and should show a quick command-review prompt before running.
    public var needsCommandReview: Bool {
        guard let command, !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        switch commandRisk {
        case "none", "read-only":
            return false
        default:
            return true
        }
    }

    public var riskLabel: String {
        guard command != nil else { return "No shell command" }
        switch commandRisk {
        case "read-only": return "Read-only"
        case "network": return "Uses network"
        case "destructive": return "Can change your Mac"
        default: return "Not reviewed"
        }
    }

    public init(
        id: String,
        name: String,
        author: String,
        description: String,
        category: String,
        screenshot: String? = nil,
        repoUrl: String? = nil,
        downloadUrl: String? = nil,
        command: String? = nil,
        commandRisk: String? = nil,
        collection: String? = nil,
        inOfficialRepo: Bool = false,
        hosted: Bool = false,
        featured: Bool = false,
        anchorLabel: String? = nil,
        modifiedAt: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.author = author
        self.description = description
        self.category = category
        self.screenshot = screenshot
        self.repoUrl = repoUrl
        self.downloadUrl = downloadUrl
        self.command = command
        self.commandRisk = commandRisk
        self.collection = collection
        self.inOfficialRepo = inOfficialRepo
        self.hosted = hosted
        self.featured = featured
        self.anchorLabel = anchorLabel
        self.modifiedAt = modifiedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, author, description, category, screenshot
        case repoUrl, downloadUrl, command, commandRisk, collection
        case inOfficialRepo, hosted, featured, anchorLabel, modifiedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        author = try c.decodeIfPresent(String.self, forKey: .author) ?? "Community"
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? "Other"
        screenshot = try c.decodeIfPresent(String.self, forKey: .screenshot)
        repoUrl = try c.decodeIfPresent(String.self, forKey: .repoUrl)
        downloadUrl = try c.decodeIfPresent(String.self, forKey: .downloadUrl)
        command = try c.decodeIfPresent(String.self, forKey: .command)
        commandRisk = try c.decodeIfPresent(String.self, forKey: .commandRisk)
        collection = try c.decodeIfPresent(String.self, forKey: .collection)
        inOfficialRepo = try c.decodeIfPresent(Bool.self, forKey: .inOfficialRepo) ?? false
        hosted = try c.decodeIfPresent(Bool.self, forKey: .hosted) ?? false
        featured = try c.decodeIfPresent(Bool.self, forKey: .featured) ?? false
        anchorLabel = try c.decodeIfPresent(String.self, forKey: .anchorLabel)
        modifiedAt = try c.decodeIfPresent(Double.self, forKey: .modifiedAt)
    }
}

/// Loader for `catalog/widgets.json` (bundled inside `.app/Contents/Resources/catalog/` or source tree).
public struct CommunityWidgetCatalog: Equatable, Sendable {
    public struct SourceMeta: Codable, Equatable, Sendable {
        public let commit: String?
    }

    private struct Document: Codable {
        let version: Int?
        let source: SourceMeta?
        let widgets: [CommunityWidget]
    }

    public let widgets: [CommunityWidget]
    public let commit: String?

    public static let preferredCategoryOrder: [String] = [
        "Clock & Calendar",
        "System & Telemetry",
        "Weather",
        "Now Playing & Media",
        "Network & IP",
        "Productivity & Tasks",
        "Finance & Crypto",
        "Developer & Git",
        "Minimal & Quotes",
        "Other",
    ]

    public init(widgets: [CommunityWidget] = [], commit: String? = nil) {
        self.widgets = widgets
        self.commit = commit
    }

    public static func load(from fileURL: URL) -> CommunityWidgetCatalog {
        guard let data = try? Data(contentsOf: fileURL),
              let doc = try? JSONDecoder().decode(Document.self, from: data)
        else { return CommunityWidgetCatalog() }
        return CommunityWidgetCatalog(widgets: doc.widgets, commit: doc.source?.commit)
    }

    /// Resolves `catalog/widgets.json` across the app bundle and development workspace roots.
    public static func locateCatalogURL(bundle: Bundle = .main) -> URL? {
        var candidates: [URL] = []
        if let res = bundle.resourceURL {
            candidates.append(res.appendingPathComponent("catalog/widgets.json"))
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        candidates.append(cwd.appendingPathComponent("catalog/widgets.json"))
        candidates.append(cwd.deletingLastPathComponent().appendingPathComponent("catalog/widgets.json"))
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
