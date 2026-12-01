import Foundation
import IOKit.ps
import WijetiCore

/// Battery charge for the lock card.
///
/// A desktop Mac has no battery, so this returns nil and the card simply does not appear — the
/// alternative, drawing "100%" on a Mac mini, would be a lie.
enum BatteryReader {
    static func reading() -> BatterySnapshot? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }

        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(blob, source)?
                .takeUnretainedValue() as? [String: Any] else { continue }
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
}
