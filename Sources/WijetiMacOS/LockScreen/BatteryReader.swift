import Foundation
import IOKit.ps
import WijetiCore

/// Battery charge for the lock card.
///
/// A desktop Mac has no battery, so this returns nil and the card simply does not appear — the
/// alternative, drawing "100%" on a Mac mini, would be a lie.
enum BatteryReader {
    static func reading() -> BatterySnapshot? {
        for description in powerSources() {
            let current = description[kIOPSCurrentCapacityKey] as? Int
            let maximum = description[kIOPSMaxCapacityKey] as? Int
            let charging = description[kIOPSIsChargingKey] as? Bool ?? false
            if let current, let maximum, maximum > 0 {
                let percent = Int((Double(current) / Double(maximum) * 100).rounded())
                return BatterySnapshot(percent: min(100, max(0, percent)), isCharging: charging)
            }
            if let current {
                return BatterySnapshot(percent: min(100, max(0, current)), isCharging: charging)
            }
        }
        return nil
    }

    static func levelFraction() -> Double? {
        for description in powerSources() {
            guard let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0
            else { continue }
            return Double(current) / Double(maximum)
        }
        return nil
    }

    static func isOnBatteryPower() -> Bool {
        powerSources().contains {
            $0[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue as String
        }
    }

    private static func powerSources() -> [[String: Any]] {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return [] }
        return sources.compactMap {
            IOPSGetPowerSourceDescription(blob, $0)?.takeUnretainedValue() as? [String: Any]
        }
    }
}
