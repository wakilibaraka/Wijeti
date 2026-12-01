import SwiftUI

/// Per-process app state shared across surfaces.
///
/// This is the place where the review-locale observable lives so every surface
/// can read the effective locale from one source of truth.
@Observable
final class AppState {
    static let shared = AppState()

    let wijetiLocale = WijetiLocale()

    private init() {
        // Restore any previously chosen review locale on launch.
        wijetiLocale.reviewLocale = WijetiLocalePreferences.load()
    }

    /// Persist the review locale so it survives a relaunch.
    func persistReviewLocale() {
        WijetiLocalePreferences.store(wijetiLocale.reviewLocale)
    }
}
