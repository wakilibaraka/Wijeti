import Foundation

/// One-time import of KatiKati's wallpaper, music-wallpaper and lock-screen preferences.
///
/// KatiKati is retiring those surfaces, so a user who had them configured keeps the same choices
/// after the hand-off. Runs once, guarded by a completion flag in Wijeti's own defaults.
public struct KatiKatiImportedDefaults: Equatable, Sendable {
    public var wallpaperEnabled: Bool
    public var wallpaperMode: String?
    public var wallpaperFolder: String?
    public var wallpaperTerrain: String?
    public var wallpaperMood: String?
    public var wallpaperAnimate: Bool
    public var originalURLsByDisplayUUID: [String: String]
    public var musicWallpaperEnabled: Bool
    public var musicWallpaperAnimated: Bool
    public var lockScreenEnabled: Bool
    public var lockScreenDetail: String?

    public init(wallpaperEnabled: Bool = false, wallpaperMode: String? = nil,
                wallpaperFolder: String? = nil, wallpaperTerrain: String? = nil,
                wallpaperMood: String? = nil, wallpaperAnimate: Bool = false,
                originalURLsByDisplayUUID: [String: String] = [:],
                musicWallpaperEnabled: Bool = false, musicWallpaperAnimated: Bool = false,
                lockScreenEnabled: Bool = false, lockScreenDetail: String? = nil) {
        self.wallpaperEnabled = wallpaperEnabled
        self.wallpaperMode = wallpaperMode
        self.wallpaperFolder = wallpaperFolder
        self.wallpaperTerrain = wallpaperTerrain
        self.wallpaperMood = wallpaperMood
        self.wallpaperAnimate = wallpaperAnimate
        self.originalURLsByDisplayUUID = originalURLsByDisplayUUID
        self.musicWallpaperEnabled = musicWallpaperEnabled
        self.musicWallpaperAnimated = musicWallpaperAnimated
        self.lockScreenEnabled = lockScreenEnabled
        self.lockScreenDetail = lockScreenDetail
    }
}

public enum KatiKatiDefaultsImporter {
    public static let completedKey = "com.wijeti.migrated.katikatiDefaults.v1"
    public static let katiKatiDomain = "com.katikati.app"

    /// Returns the imported values once, then writes the completion flag. Returns nil on later runs.
    public static func runIfNeeded(
        wijetiDefaults: UserDefaults = AppDefaults.current,
        katiKatiDefaults: UserDefaults? = UserDefaults(suiteName: katiKatiDomain)
    ) -> KatiKatiImportedDefaults? {
        // An isolated run must not read or adopt the user's real KatiKati preferences.
        guard !AppDefaults.isIsolated else { return nil }
        guard !wijetiDefaults.bool(forKey: completedKey) else { return nil }
        guard let source = katiKatiDefaults else {
            wijetiDefaults.set(true, forKey: completedKey)
            return nil
        }
        let enabled = source.bool(forKey: "com.katikati.wallpaper.enabled")
        let rawMode = source.string(forKey: "com.katikati.wallpaper.mode")
        let folder = source.string(forKey: "com.katikati.wallpaper.folder")
        let terrain = source.string(forKey: "com.katikati.wallpaper.terrain")
        let mood = source.string(forKey: "com.katikati.wallpaper.mood")
        let animate = source.bool(forKey: "com.katikati.wallpaper.animate")
        let result = KatiKatiImportedDefaults(
            wallpaperEnabled: enabled,
            wallpaperMode: rawMode,
            wallpaperFolder: folder?.isEmpty == true ? nil : folder,
            wallpaperTerrain: terrain,
            wallpaperMood: mood,
            wallpaperAnimate: animate,
            originalURLsByDisplayUUID: parseOriginals(source.object(forKey: "com.katikati.wallpaper.original.v1")),
            musicWallpaperEnabled: source.bool(forKey: "com.katikati.music.wallpaperEnabled"),
            musicWallpaperAnimated: source.bool(forKey: "com.katikati.music.wallpaperAnimated"),
            lockScreenEnabled: source.bool(forKey: "com.katikati.liquid.lockScreenEnabled"),
            lockScreenDetail: source.string(forKey: "com.katikati.lockscreen.calendarDetail")
        )
        wijetiDefaults.set(true, forKey: completedKey)
        return result
    }

    /// Accepts either a JSON object keyed by display id, or KatiKati's archived array of
    /// `{screenKey, url}` records. Anything else is ignored instead of failing the import.
    public static func parseOriginals(_ raw: Any?) -> [String: String] {
        if let data = raw as? Data {
            if let object = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
                return object
            }
            if let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                return Self.dictionary(from: array)
            }
        }
        if let array = raw as? [[String: Any]] {
            return dictionary(from: array)
        }
        return [:]
    }

    private static func dictionary(from array: [[String: Any]]) -> [String: String] {
        var result: [String: String] = [:]
        for entry in array {
            if let key = entry["screenKey"] as? String, let url = entry["url"] as? String {
                result[key] = url
            }
        }
        return result
    }
}
