import Foundation

/// A binding from a macOS Space to a scene preset.
///
/// The platform reports *when* the active Space changes but does not publish a stable per-Space
/// identifier through public API, so the map is keyed by whatever id the active-Space provider
/// can produce (`ActiveSpaceID` in the macOS layer). When no id is available the map is inert and
/// the global scene stays in charge — the fallback is part of the model, not a caller's problem.
public struct SpaceSceneMap: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let fileName = "SpaceScenes.json"
    public var version: Int
    /// Space id → scene preset id.
    public var scenesBySpace: [Int: String]

    public init(version: Int = SpaceSceneMap.currentVersion,
                scenesBySpace: [Int: String] = [:]) {
        self.version = version
        self.scenesBySpace = scenesBySpace
    }

    public func scene(for spaceID: Int?) -> String? {
        guard let spaceID else { return nil }
        let id = scenesBySpace[spaceID]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (id?.isEmpty ?? true) ? nil : id
    }

    /// The scene a switch to `spaceID` should apply: the Space's own scene, or the global scene.
    public func resolvedScene(for spaceID: Int?, globalSceneID: String?) -> String? {
        scene(for: spaceID) ?? globalSceneID
    }

    public mutating func bind(spaceID: Int, sceneID: String?) {
        let trimmed = sceneID?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty {
            scenesBySpace[spaceID] = trimmed
        } else {
            scenesBySpace.removeValue(forKey: spaceID)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        scenesBySpace = try container.decodeIfPresent([Int: String].self, forKey: .scenesBySpace) ?? [:]
    }
}

public final class SpaceSceneMapStore {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func load() -> SpaceSceneMap {
        guard let data = try? Data(contentsOf: url) else { return SpaceSceneMap() }
        return (try? JSONDecoder().decode(SpaceSceneMap.self, from: data)) ?? SpaceSceneMap()
    }

    public func save(_ map: SpaceSceneMap) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(map).write(to: url, options: .atomic)
    }

    public func bind(spaceID: Int, sceneID: String?) throws {
        var map = load()
        map.bind(spaceID: spaceID, sceneID: sceneID)
        try save(map)
    }
}
