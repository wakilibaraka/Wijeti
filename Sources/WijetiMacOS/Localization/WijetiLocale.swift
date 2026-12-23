import SwiftUI
import WijetiCore

/// Review-locale holder at AppState level.
///
/// This is the on/off switch that lets QA flip the app into a non-English
/// locale while the system stays in its real locale. The loader prefers an
/// explicitly chosen review locale; when none is chosen it falls back to
/// Locale.current.
@Observable
final class WijetiLocale {
    // Nil means "not overridden" -> use system current.
    private var storage: Locale?

    var reviewLocale: Locale? {
        get { storage }
        set { storage = newValue }
    }

    /// Reset to "follow the system".
    func reset() {
        storage = nil
    }

    /// The effective locale for localization lookups.
    /// Preferred order: review override > system current.
    var effectiveLocale: Locale {
        storage ?? Locale.current
    }
}

/// UserDefaults-backed preference so the review locale survives a relaunch.
enum WijetiLocalePreferences {
    private static let key = "wijeti.reviewLocaleIdentifier"

    static func store(_ locale: Locale?) {
        AppDefaults.current.set(locale.map(\.identifier), forKey: key)
    }

    static func load() -> Locale? {
        guard let identifier = AppDefaults.current.string(forKey: key) else { return nil }
        let locale = Locale(identifier: identifier)
        return locale
    }
}
