import AppKit
import Foundation
import WijetiCore

/// One sampler for the machine conditions Wijeti's guards run on.
///
/// The video engine had its own copy of this; the Vinyl surface needs the same answers (which
/// windows cover the desktop, whether the Mac is on battery, in Low Power Mode or under thermal
/// pressure). Both read it here so a change to the ignored-app list or the sampling rule lands in
/// one place.
enum DesktopGuardSampler {
    /// The worst coverage across the displays, 0…1.
    static func sampleCoverage() -> Double {
        let byDisplay = sampleCoverageByDisplay()
        if byDisplay.isEmpty { return 0 }
        return byDisplay.values.max() ?? 0
    }

    /// Coverage for each connected display, keyed by its UUID, so a surface on one screen reads
    /// only its own coverage. The calculator already drops windows that do not touch a display,
    /// so every display is measured against the same window list.
    static func sampleCoverageByDisplay() -> [String: Double] {
        let windows = occludingWindows()
        let ignored = Set(DesktopVideoUserDefaultsStrings.ignoredApps.map { $0.lowercased() })
        var byDisplay: [String: Double] = [:]
        for screen in NSScreen.screens {
            guard let uuid = WallpaperEngine.displayUUID(for: screen) else { continue }
            let report = OcclusionCalculator.report(
                display: screen.frame, windows: windows, ignored: ignored
            )
            byDisplay[uuid] = report.coverage
        }
        return byDisplay
    }

    /// Every on-screen normal window that could cover a display, in Cocoa (bottom-left) frames.
    private static func occludingWindows() -> [OccludingWindow] {
        let mainHeight = NSScreen.screens.first?.frame.maxY ?? 0
        let info = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] ?? []
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var windows: [OccludingWindow] = []
        for entry in info {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                  let boundsDict = entry[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  rect.width > 1, rect.height > 1,
                  let pid = entry[kCGWindowOwnerPID as String] as? Int32, pid != ownPID
            else { continue }
            let owner = entry[kCGWindowOwnerName as String] as? String ?? ""
            let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
            // CGWindow bounds are top-left origin; NSScreen frames are bottom-left.
            let converted = CGRect(x: rect.minX, y: mainHeight - rect.maxY,
                                   width: rect.width, height: rect.height)
            windows.append(OccludingWindow(frame: converted, bundleID: bundleID, ownerName: owner))
        }
        return windows
    }

    static var isUnderThermalPressure: Bool {
        ProcessInfo.processInfo.thermalState == .serious
            || ProcessInfo.processInfo.thermalState == .critical
    }

    static func onBatteryPower() -> Bool {
        BatteryReader.isOnBatteryPower()
    }

    static func conditions() -> MachineConditions {
        let byDisplay = sampleCoverageByDisplay()
        let worst = byDisplay.isEmpty ? sampleCoverage() : (byDisplay.values.max() ?? 0)
        return MachineConditions(
            onBattery: onBatteryPower(),
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalPressure: isUnderThermalPressure,
            cameraInUse: CameraActivity.isCameraInUse,
            coverage: worst,
            displayCoverage: byDisplay
        )
    }
}
