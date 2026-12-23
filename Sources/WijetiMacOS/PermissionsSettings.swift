import AppKit
import CoreLocation
import Foundation
import SwiftUI
import WijetiCore

// MARK: - Data sources

/// Credentials and endpoints a widget may need, stored in `UserDefaults` rather than in
/// the settings file, so they never travel to the server or into `WidgetSettings.json`.
@MainActor
public final class DataSourceSettings: ObservableObject {
    private enum Key {
        static let openMeteoLatitude = "dataSource.openMeteo.latitude"
        static let openMeteoLongitude = "dataSource.openMeteo.longitude"
        static let openMeteoCity = "dataSource.openMeteo.city"
        static let units = "dataSource.units"
    }

    public enum Units: String, CaseIterable, Identifiable {
        case metric, imperial
        public var id: String { rawValue }
        public var title: String {
            self == .metric
                ? WijetiL10n.localized(.settingsCelsiusFahrenheit)
                : WijetiL10n.localized(.settingsFahrenheitMph)
        }
    }

    @Published public var openMeteoLatitude: String {
        didSet { defaults.set(openMeteoLatitude, forKey: Key.openMeteoLatitude) }
    }
    @Published public var openMeteoLongitude: String {
        didSet { defaults.set(openMeteoLongitude, forKey: Key.openMeteoLongitude) }
    }
    @Published public var openMeteoCity: String {
        didSet { defaults.set(openMeteoCity, forKey: Key.openMeteoCity) }
    }
    @Published public var units: Units {
        didSet { defaults.set(units.rawValue, forKey: Key.units) }
    }
    /// The last permission action the view tried, shown as a caption under the list.
    @Published public var lastAction = ""

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = AppDefaults.current) {
        self.defaults = defaults
        openMeteoLatitude = defaults.string(forKey: Key.openMeteoLatitude) ?? ""
        openMeteoLongitude = defaults.string(forKey: Key.openMeteoLongitude) ?? ""
        openMeteoCity = defaults.string(forKey: Key.openMeteoCity) ?? ""
        units = Units(rawValue: defaults.string(forKey: Key.units) ?? "") ?? .metric
    }

    public var hasOpenMeteoLocation: Bool {
        Double(openMeteoLatitude) != nil && Double(openMeteoLongitude) != nil
    }

    /// Fills the coordinates from CoreLocation, so the user does not have to type numbers.
    public func useCurrentLocation() async -> Bool {
        let service = LocationProvider()
        guard let location = await service.currentLocation() else {
            NSLog("weather: no location read; Open-Meteo coordinates left unchanged")
            return false
        }
        openMeteoLatitude = String(format: "%.4f", location.coordinate.latitude)
        openMeteoLongitude = String(format: "%.4f", location.coordinate.longitude)
        openMeteoCity = await service.placemark(for: location)
        NSLog(
            "weather: filled Open-Meteo coordinates %.4f, %.4f (%@)",
            location.coordinate.latitude,
            location.coordinate.longitude,
            openMeteoCity
        )
        return true
    }
}

/// A one-shot CoreLocation read, wrapped so the UI does not own the delegate dance.
@MainActor
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation?, Never>?
    private var authorizationWaiter: CheckedContinuation<Void, Never>?

    func currentLocation() async -> CLLocation? {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        if manager.authorizationStatus == .notDetermined {
            // An isolated run must not raise a TCC prompt for the real app.
            guard !AppDefaults.isIsolated else { return nil }
            manager.requestWhenInUseAuthorization()
            // Wait for the user's answer instead of giving up on the first run.
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                authorizationWaiter = continuation
            }
        }
        guard PermissionProbe.locationStatus(manager.authorizationStatus) == .granted else { return nil }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            manager.requestLocation()
        }
    }

    /// Resolves a human-readable place name. `CLGeocoder` is the reverse-geocoding entry
    /// point on macOS, and a failure here is not fatal — the coordinates are good enough.
    func placemark(for location: CLLocation) async -> String {
        let placemarks = try? await CLGeocoder().reverseGeocodeLocation(location)
        guard let placemark = placemarks?.first else { return "" }
        let parts = [placemark.locality, placemark.administrativeArea, placemark.country]
            .compactMap { $0 }
        return parts.joined(separator: ", ")
    }

    // The conformance is `nonisolated` because `CLLocationManagerDelegate` is: declaring these
    // without it made the whole conformance cross into main-actor code, which the compiler
    // flags as a data race and which becomes an error under the Swift 6 language mode. Each
    // callback hops back explicitly instead.
    nonisolated func locationManager(
        _ manager: CLLocationManager,
        didUpdateLocations locations: [CLLocation]
    ) {
        let latest = locations.last
        Task { @MainActor in
            self.continuation?.resume(returning: latest)
            self.continuation = nil
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard manager.authorizationStatus != .notDetermined else { return }
            self.authorizationWaiter?.resume()
            self.authorizationWaiter = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.continuation?.resume(returning: nil)
            self.continuation = nil
        }
    }

}

// MARK: - View

struct PermissionsView: View {
    @ObservedObject var probe: PermissionProbe
    @ObservedObject var sources: DataSourceSettings
    var permissionUsage: [String: [String]] = [:]
    @State private var query = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // No second "Permissions" heading here: the pane heading above already names the
                // pane, so this row is the explanation plus its one action.
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(WijetiL10n.localized(.permissionsDescription))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(WijetiL10n.localized(.permissionsRefresh)) { probe.refresh() }
                        .controlSize(.small)
                }

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(WijetiL10n.localized(.permissionsSearchPlaceholder), text: $query)
                        .textFieldStyle(.plain)
                }
                .padding(7)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(AppColor.chipFill))

                ForEach(PermissionSpec.Group.allCases, id: \.self) { group in
                    let specs = PermissionCatalog.specs(in: group).filter { $0.matches(query) }
                    if !specs.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            AppSectionTitle(text: group.rawValue)
                            VStack(spacing: 0) {
                                ForEach(Array(specs.enumerated()), id: \.element.id) { index, spec in
                                    permissionRow(spec)
                                    if index < specs.count - 1 { Divider().padding(.leading, 12) }
                                }
                            }
                            .appCardSurface(radius: AppMetrics.smallRadius, interactive: false)
                            if group == .automation {
                                Text("Automation targets are listed under System Settings → Privacy & Security → Automation only after you press Allow here.")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }

                Divider()

                // The TCC entry is keyed to a code identity. An ad-hoc rebuild changes that
                // identity, so macOS keeps an old switch on that no longer applies. Explaining
                // the cause and offering a reset is the only honest fix; the app cannot silently
                // re-grant its own permissions.
                Text(WijetiL10n.localized(.permissionsFixStaleTitle)).font(.headline)

                Text(WijetiL10n.localized(.permissionsFixStaleDescription))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button(WijetiL10n.localized(.permissionsFixStaleOpen)) {
                        openPrivacySettings()
                    }
                    Button(WijetiL10n.localized(.permissionsFixStaleReset)) {
                        confirmResetStalePermissions()
                    }
                    .controlSize(.small)
                }

                Divider()

                Text(WijetiL10n.localized(.permissionsDataSources)).font(.headline)

                Text(WijetiL10n.localized(.permissionsDataSourcesDescription))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                openMeteoSection
                unitsSection

                if !sources.lastAction.isEmpty {
                    Text(sources.lastAction)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { probe.refresh() }
        .task { await fillOpenMeteoIfPossible() }
        // Granting Location from this pane used to need a second visit: the one-shot task had
        // already run while the status was notDetermined, so the card kept saying "Set your
        // location" even though the permission had just been granted.
        .onChange(of: locationStatus) { _, status in
            guard status == .granted else { return }
            Task { await fillOpenMeteoIfPossible() }
        }
    }

    private var locationSpec: PermissionSpec? {
        PermissionCatalog.specs(in: .essentials).first { $0.id == "location" }
    }

    private var locationStatus: PermissionStatus {
        guard let locationSpec else { return .unknown }
        return probe.status(for: locationSpec)
    }

    /// The weather card's "Set your location" is not a TCC prompt: it means Open-Meteo has no
    /// coordinates. Once Location is granted, fill them once so the card clears.
    private func fillOpenMeteoIfPossible() async {
        guard !sources.hasOpenMeteoLocation else { return }
        guard locationStatus == .granted else { return }
        if await sources.useCurrentLocation() {
            sources.lastAction = WijetiL10n.localized(.permissionsLocationSetTo)
        } else {
            sources.lastAction = WijetiL10n.localized(.permissionsLocationUnavailable)
        }
    }

    private func openPrivacySettings() {
        PermissionResetter.openPrivacySettings()
    }

    private func confirmResetStalePermissions() {
        PermissionResetter.confirmAndResetStalePermissions(probe: probe) { message in
            sources.lastAction = message
        }
    }

    private func permissionRow(_ spec: PermissionSpec) -> some View {
        let status = probe.status(for: spec)
        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(spec.title).font(.callout.weight(.medium))
                Text(spec.reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let users = permissionUsage[spec.id], !users.isEmpty {
                    Text(WijetiL10n.localized(.permissionsUsedBy, ["names": users.joined(separator: ", ")]))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            PermissionBadge(status: status)

            Button(probe.actionTitle(for: spec)) {
                probe.request(spec)
                sources.lastAction = "Asked macOS for \(spec.title)."
            }
            .controlSize(.small)
        }
        .padding(12)
    }

    private var openMeteoSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(WijetiL10n.localized(.dataSourceOpenMeteo), systemImage: "cloud.sun")
                    .font(.callout.weight(.medium))
                Spacer()
                Text(WijetiL10n.localized(.dataSourceNoKeyNeededCap))
                    .font(.caption2)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.green.opacity(0.18)))
            }
            Text(WijetiL10n.localized(.dataSourceOpenMeteoDescription))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                TextField(WijetiL10n.localized(.permissionsLatitude), text: $sources.openMeteoLatitude)
                    .textFieldStyle(.roundedBorder)
                TextField(WijetiL10n.localized(.permissionsLongitude), text: $sources.openMeteoLongitude)
                    .textFieldStyle(.roundedBorder)
                Button(WijetiL10n.localized(.permissionsUseMyLocation)) {
                    Task {
                        let ok = await sources.useCurrentLocation()
                        sources.lastAction = ok
                            ? WijetiL10n.localized(.permissionsLocationSetTo)
                            : WijetiL10n.localized(.permissionsLocationUnavailable)
                    }
                }
            }
            if !sources.openMeteoCity.isEmpty {
                Text(sources.openMeteoCity)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var unitsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(WijetiL10n.localized(.permissionsUnits)).font(.callout.weight(.medium))
            Picker("Units", selection: $sources.units) {
                ForEach(DataSourceSettings.Units.allCases) { unit in
                    Text(unit.title).tag(unit)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 300)
        }
    }
}

/// Shared TCC helper for resetting stale local-build Accessibility & Screen Recording grants.
@MainActor
enum PermissionResetter {
    static func openPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    /// Builds the confirmation alert with Cancel as the default button: a destructive reset
    /// must need a deliberate click on Reset, never a stray Return.
    static func makeResetAlert() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = WijetiL10n.localized(.permissionsFixStaleTitle)
        alert.informativeText = WijetiL10n.localized(.permissionsFixStaleDescription)
        alert.addButton(withTitle: WijetiL10n.localized(.genericCancel))
        alert.addButton(withTitle: WijetiL10n.localized(.permissionsFixStaleReset))
        alert.buttons.first?.keyEquivalent = "\r"
        alert.buttons.last?.keyEquivalent = ""
        return alert
    }

    static func confirmAndResetStalePermissions(
        probe: PermissionProbe,
        onComplete: ((String) -> Void)? = nil
    ) {
        let alert = makeResetAlert()
        // NSAlert does not bind Escape to Cancel for an accessory app, and the alert has no
        // cancel button cell. A local monitor aborts the modal loop on Escape so Cancel works
        // from both Return and Escape.
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                NSApp.abortModal()
                return nil
            }
            return event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        // Cancel is the first button, so only the second button may start the reset.
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        resetStalePermissions(probe: probe, onComplete: onComplete)
    }

    static func resetStalePermissions(
        probe: PermissionProbe,
        onComplete: ((String) -> Void)? = nil
    ) {
        guard !AppDefaults.isIsolated else {
            NSLog("permissions: isolated run, skipped stale-permission reset")
            onComplete?("Isolated run — macOS permissions were not changed.")
            probe.refresh()
            return
        }
        let bundleID = Bundle.main.bundleIdentifier ?? "com.wijeti.Wijeti"
        for service in ["Accessibility", "ScreenCapture"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = ["reset", service, bundleID]
            do {
                try process.run()
                process.waitUntilExit()
            } catch {
                NSLog("permissions: tccutil reset %@ failed: %@", service, error.localizedDescription)
            }
        }
        onComplete?(WijetiL10n.localized(.permissionsStaleResetDone))
        probe.refresh()
    }
}
