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

    /// The explicit-locale variant used by the acceptance diagnostic.
    static func localizedFor(locale: Locale, key: WijetiLocalizedStrings.Key) -> String {
        if let onDisk = loadOnDisk(locale: locale, key: key) {
            return onDisk
        }
        return key.defaultEnglish
    }

    /// On-disk .strings table lookup for the given locale.
    private static func loadOnDisk(locale: Locale, key: WijetiLocalizedStrings.Key) -> String? {
        // Construct the bundle path resources/WijetiLocalizedStrings.lproj/<locale>.strings
        let identifier = locale.identifier
        let path = Bundle.main.resourcePath?
            .appending("/WijetiLocalizedStrings.lproj/\(identifier).strings")
        guard let path else { return nil }
        let file = NSDictionary(contentsOfFile: path)
        return file?[key.rawValue] as? String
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

extension WijetiLocalizedStrings.Key: CaseIterable {
    static var allCases: [WijetiLocalizedStrings.Key] {
        [
            .trayMenuTitle, .trayOpen, .trayPreferences, .trayShowLibrary,
            .trayDynamicStudio, .trayQuit, .trayResetReviewLocale,
            .onboardingTitle, .onboardingFirstRun, .onboardingAllowAccess,
            .onboardingGrantPermission, .onboardingContinue, .onboardingSkip,
            .onboardingGrantLater,
            .settingsTitle, .settingsGeneral, .settingsAppearance, .settingsWallpaper,
            .settingsPrivacy, .settingsAdvanced, .settingsLanguage, .settingsLanguageSystem,
            .settingsReviewLocaleDescription, .settingsResetLocale, .settingsCelsiusFahrenheit,
            .settingsFahrenheitMph, .settingsPlaybackSpeed, .settingsPlaybackSpeedRealTime,
            .settingsPlaybackSpeedFaster, .settingsPlaybackSpeedSlower, .settingsCache,
            .settingsCacheSize, .settingsClearCache, .settingsCacheNever, .settingsQuota,
            .settingsDisplayArrangement, .settingsOK, .settingsCancel, .settingsApply,
            .settingsRestore,
            .widgetLibraryTitle, .widgetLibrarySearchPlaceholder, .widgetLibraryEmpty,
            .widgetLibraryEmptyHint, .widgetLibraryDropHint, .widgetLibraryAdd,
            .widgetLibraryImport, .widgetLibraryDelete, .widgetLibraryInstalled,
            .widgetLibraryHidden, .widgetLibraryShowHidden, .widgetLibraryHandoff,
            .widgetLibraryPresets, .widgetLibrarySearchWidgets,
            .takeoverTitle, .takeoverBody, .takeoverTakeOver, .takeoverLeaveAlone,
            .takeoverNeverRemind, .takeoverKatiKati,
            .desktopPictureTitle, .desktopPictureSource, .desktopPictureFit,
            .desktopPictureFill, .desktopPictureStretch, .desktopPictureTile,
            .desktopPictureCenter, .desktopPictureSpan, .desktopPictureSolid,
            .desktopPictureChoose, .desktopPictureSolidColor,
            .overlayTitle, .overlayClock, .overlayWeather, .overlayCalendar,
            .overlayCustom, .overlayEnabled, .overlayDisabled, .overlayPosition,
            .overlayPositionTopLeft, .overlayPositionTopRight, .overlayPositionBottomLeft,
            .overlayPositionBottomRight, .overlayPositionHidden,
            .permissionsTitle, .permissionsMicrophone, .permissionsCamera,
            .permissionsLocation, .permissionsContacts, .permissionsPhotos,
            .permissionsReminders, .permissionsFullDisk, .permissionsAccessibility,
            .permissionsAutomation, .permissionsScreenRecording,             .permissionsGranted,
            .permissionsDeniedStatus, .permissionsNotDeterminedStatus, .permissionsUnknownStatus, .permissionsPrompt,
            .permissionsRequired,
            .dynamicStudioTitle, .dynamicStudioMode, .dynamicStudioSolar,
            .dynamicStudioTime, .dynamicStudioAppearance, .dynamicStudioLocation,
            .dynamicStudioLocationPlaceholder, .dynamicStudioCurrentLocation,
            .dynamicStudioTimeline, .dynamicStudioFrames, .dynamicStudioAddFrame,
            .dynamicStudioRemoveFrame, .dynamicStudioExportHeic, .dynamicStudioApplyLive,
            .dynamicStudioSetAsWallpaper, .dynamicStudioQuality, .dynamicStudioResolution,
            .dynamicStudioResolutionOriginal, .dynamicStudioResolution5K,
            .dynamicStudioResolution4K, .dynamicStudioPrimaries, .dynamicStudioPrimariesLight,
            .dynamicStudioPrimariesDark, .dynamicStudioDragDropHint, .dynamicStudioSamples,
            .genericConfirm, .genericDone, .genericClose, .genericSave, .genericDiscard,
            .genericCancel, .genericYes, .genericNo, .genericSearch, .genericNoResults,
            .genericLoading, .genericError, .genericRetry, .genericCopied,
            .genericCopiedToast, .genericSearchPrompt
        ]
    }
}
