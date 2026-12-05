import Foundation
import SwiftUI

/// Loader accessor so SwiftUI views can be converted to the shared key system.
///
/// Priority:
/// 1) If the chosen review locale has an on-disk table at
///    Resources/WijetiLocalizedStrings.lproj/<locale>.strings, use it.
/// 2) Else fall back to the canonical English table.
///
/// This is intentionally buildable without a full .lproj bundle: when there
/// is no on-disk table for a locale, the loader returns the canonical English
/// string. The review-locale diagnostic then diffs the on-disk value (when
/// present) against the English value to confirm the on-disk table is actually
/// being used.
enum WijetiL10n {
    /// The shared key -> localized string function used by all surfaces.
    static func localized(_ key: WijetiLocalizedStrings.Key) -> String {
        let reviewLocale = AppState.shared.wijetiLocale.effectiveLocale
        return localizedFor(locale: reviewLocale, key: key)
    }

    /// Localized text with `{token}` placeholders substituted.
    ///
    /// Dynamic copy ("3 widget pairs overlap (a and b)") has to be translated as a whole, not
    /// concatenated from English fragments, so the table owns the sentence and the caller only
    /// supplies the numbers and names.
    static func localized(
        _ key: WijetiLocalizedStrings.Key,
        _ values: [String: String]
    ) -> String {
        var text = localized(key)
        for (token, value) in values {
            text = text.replacingOccurrences(of: "{\(token)}", with: value)
        }
        return text
    }

    /// The explicit-locale variant used by the acceptance diagnostic.
    static func localizedFor(
        locale: Locale,
        key: WijetiLocalizedStrings.Key,
        stringsDirectory: URL? = nil
    ) -> String {
        if let onDisk = loadOnDisk(locale: locale, key: key, stringsDirectory: stringsDirectory) {
            return onDisk
        }
        return key.defaultEnglish
    }

    static func candidateTableNames(for locale: Locale) -> [String] {
        let normalized = locale.identifier.replacingOccurrences(of: "_", with: "-")
        var candidates: [String] = []
        func appendUnique(_ name: String?) {
            guard let name, !name.isEmpty, !candidates.contains(name) else { return }
            candidates.append(name)
        }
        appendUnique(normalized)
        let language = locale.language.languageCode?.identifier
        let script = locale.language.script?.identifier
        let region = locale.region?.identifier
        if let language, let script {
            appendUnique("\(language)-\(script)")
        }
        if let language, let region {
            appendUnique("\(language)-\(region)")
        }
        appendUnique(language)
        return candidates
    }

    private static let tableLock = NSLock()
    private static var tableCache: [String: [String: String]] = [:]

    /// On-disk .strings table lookup for the given locale, normalized and cached per locale.
    private static func loadOnDisk(
        locale: Locale,
        key: WijetiLocalizedStrings.Key,
        stringsDirectory: URL? = nil
    ) -> String? {
        guard let directory = stringsDirectory
            ?? Bundle.main.resourceURL?.appendingPathComponent("WijetiLocalizedStrings.lproj")
        else { return nil }
        let cacheKey = "\(directory.path)|\(locale.identifier)"

        tableLock.lock()
        let cached = tableCache[cacheKey]
        tableLock.unlock()
        if let cached {
            return (cached["\(key)"] ?? cached[key.rawValue])
                .map(WijetiLocalizedStrings.Key.strippingScaffolding)
        }

        var loadedTable: [String: String] = [:]
        for name in candidateTableNames(for: locale) {
            let fileURL = directory.appendingPathComponent("\(name).strings")
            if let dict = NSDictionary(contentsOf: fileURL) as? [String: String] {
                loadedTable = dict
                break
            }
        }

        tableLock.lock()
        tableCache[cacheKey] = loadedTable
        tableLock.unlock()
        return (loadedTable["\(key)"] ?? loadedTable[key.rawValue])
            .map(WijetiLocalizedStrings.Key.strippingScaffolding)
    }

    /// Build a SwiftUI LocalizedStringKey when a view prefers the SwiftUI path.
    static func localizedKey(_ key: WijetiLocalizedStrings.Key) -> LocalizedStringKey {
        LocalizedStringKey(key.rawValue)
    }
}

/// Tiny acceptance diagnostic: assert that the chosen locale actually changes
/// visible text for at least one on-disk translated key.
enum WijetiLocalizationDiagnostics {
    /// Returns (didChange, sampleKey, englishValue, localizedValue) for QA.
    static func snapshot(locale: Locale) -> (didChange: Bool, key: WijetiLocalizedStrings.Key, english: String, localized: String)? {
        let sampleKey: WijetiLocalizedStrings.Key = .trayMenuTitle
        let english = sampleKey.defaultEnglish
        let localized = WijetiL10n.localizedFor(locale: locale, key: sampleKey)
        return (localized != english, sampleKey, english, localized)
    }

    /// Returns the count of keys whose on-disk value differs from English for
    /// a given locale, as a quick coverage signal.
    static func translatedKeyCount(for locale: Locale) -> Int {
        let allKeys = WijetiLocalizedStrings.Key.allCases
        return allKeys.filter { key in
            WijetiL10n.localizedFor(locale: locale, key: key) != key.defaultEnglish
        }.count
    }
}

