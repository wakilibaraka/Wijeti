import CoreLocation
import Foundation
import WebKit

/// Bridges `navigator.geolocation` to CoreLocation, mirroring `UBLocation`.
///
/// The injected JavaScript (a copy of `Uebersicht/geolocation.js`) replaces
/// `getCurrentPosition` / `watchPosition` with calls that post
/// `{type, callbackId}` to the `geolocation` message handler; responses come back as
/// `__UBCallbacks__.call(callbackId, <json>)`.
final class GeolocationBridge: NSObject, WKScriptMessageHandler, CLLocationManagerDelegate {
    private struct Pending {
        weak var webView: WKWebView?
        let callbackId: Int
    }

    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var pending: [Int: Pending] = [:]
    private var currentPosition: String?
    private var started = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    deinit {
        shutdown()
    }

    func shutdown() {
        pending.removeAll()
        currentPosition = nil
        if started {
            manager.stopUpdatingLocation()
            started = false
        }
        manager.delegate = nil
        geocoder.cancelGeocode()
    }

    func stopLocationUpdates() {
        pending.removeAll()
        currentPosition = nil
        if started {
            manager.stopUpdatingLocation()
            started = false
        }
        geocoder.cancelGeocode()
    }

    private func pruneDeadCallbacks() {
        pending = pending.filter { $0.value.webView != nil }
        if pending.isEmpty && started {
            manager.stopUpdatingLocation()
            currentPosition = nil
            started = false
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String,
              let callbackId = (body["callbackId"] as? NSNumber)?.intValue
        else { return }

        switch type {
        case "registerCallback":
            if !started {
                manager.startUpdatingLocation()
                started = true
            }
            pending[callbackId] = Pending(webView: message.webView, callbackId: callbackId)
            if let currentPosition {
                respond(Pending(webView: message.webView, callbackId: callbackId), currentPosition)
            }
        case "removeCallback":
            pending.removeValue(forKey: callbackId)
            pruneDeadCallbacks()
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        pruneDeadCallbacks()
        guard !pending.isEmpty, let location = locations.last else { return }
        geocoder.cancelGeocode()
        geocoder.reverseGeocodeLocation(location) { [weak self] placemarks, _ in
            let place = placemarks?.first
            let json = Self.positionJSON(location: location, place: place)
            DispatchQueue.main.async {
                guard let self else { return }
                self.pruneDeadCallbacks()
                self.currentPosition = json
                for entry in self.pending.values {
                    self.respond(entry, json)
                }
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        NSLog("geolocation failed: %@", error.localizedDescription)
        pruneDeadCallbacks()
        let messageData = try? JSONEncoder().encode(error.localizedDescription)
        let messageLiteral = messageData.flatMap { String(data: $0, encoding: .utf8) } ?? "\"Location unavailable\""
        let errorJSON = "{\"code\":2,\"message\":\(messageLiteral)}"
        let active = Array(pending.values)
        for entry in active {
            entry.webView?.evaluateJavaScript("__UBCallbacks__.fail(\(entry.callbackId), \(errorJSON))")
        }
    }

    private func respond(_ pending: Pending, _ json: String) {
        pending.webView?.evaluateJavaScript("__UBCallbacks__.call(\(pending.callbackId), \(json))")
    }

    /// The address payload widgets read.
    ///
    /// `CLPlacemark`'s own properties replace `addressDictionary`, which Apple deprecated
    /// back in macOS 10.13. The *keys* are unchanged because they are the widget-facing
    /// contract copied from `geolocation.js`, so existing widgets keep working. `street` is
    /// rebuilt from house number plus thoroughfare to match what `addressDictionary["Street"]`
    /// used to mean — a bare `thoroughfare` would silently drop the house number.
    private static func positionJSON(location: CLLocation, place: CLPlacemark?) -> String {
        func field(_ value: String?) -> String {
            // JSON-escape via the encoder so backslashes, quotes and newlines stay valid.
            let data = try? JSONEncoder().encode(value ?? "")
            let quoted = data.flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
            return String(quoted.dropFirst().dropLast())
        }
        let street = [place?.subThoroughfare, place?.thoroughfare]
            .compactMap { $0 }
            .joined(separator: " ")
        let coordinate = location.coordinate
        return """
        {"position":{"timestamp":\(location.timestamp.timeIntervalSince1970 * 1000),\
        "coords":{"latitude":\(coordinate.latitude),"longitude":\(coordinate.longitude),\
        "altitude":\(location.altitude),"accuracy":\(location.horizontalAccuracy),\
        "altitudeAccuracy":\(location.verticalAccuracy),"heading":\(location.course),\
        "speed":\(location.speed)}},"address":{"street":"\(field(street))",\
        "city":"\(field(place?.locality))","zip":"\(field(place?.postalCode))",\
        "country":"\(field(place?.country))","state":"\(field(place?.administrativeArea))",\
        "CountryCode":"\(field(place?.isoCountryCode))"}}
        """
    }
}

/// Copy of `Uebersicht/geolocation.js` from the Objective-C app, which is bundled from the
/// same file. Keep the two in step if the callback protocol ever changes.
let uebersichtGeolocationScript = #"""
window.__UBCallbacks__ = (function () {
    var api = {};
    var callbacks = {};
    var currentId = 0;

    api.register = function register(callback, errorCallback) {
        var id = currentId++;
        callbacks[id] = { success: callback, error: errorCallback };
        return id;
    }

    api.remove = function remove(id) {
        delete callbacks[id];
    }

    api.call = function call(id) {
        var entry = callbacks[id];
        if (entry && entry.success) {
            entry.success.apply(null, Array.prototype.slice.apply(arguments, [1]));
        }
    }

    api.fail = function fail(id, err) {
        var entry = callbacks[id];
        if (entry && entry.error) {
            entry.error(err);
        }
    }

    return api;
}());

(function() {
    var geolocation = window.navigator.geolocation;
    var messageHandler = window.webkit.messageHandlers.geolocation;

    geolocation.getCurrentPosition = function getCurrentPosition(onPos, onErr) {
        var callbackId = __UBCallbacks__.register(function (pos) {
            if (onPos) onPos(pos);
            __UBCallbacks__.remove(callbackId);
            geolocation.clearWatch(callbackId);
        }, function (err) {
            if (onErr) onErr(err);
            __UBCallbacks__.remove(callbackId);
            geolocation.clearWatch(callbackId);
        });

        messageHandler.postMessage({type: 'registerCallback', callbackId: callbackId});
    };

    geolocation.watchPosition = function watchPosition(onPos, onErr) {
        var callbackId = __UBCallbacks__.register(function (pos) {
            if (onPos) onPos(pos);
        }, function (err) {
            if (onErr) onErr(err);
        });

        messageHandler.postMessage({type: 'registerCallback', callbackId: callbackId});

        return callbackId;
    };

    geolocation.clearWatch = function clearWatch(callbackId) {
        messageHandler.postMessage({type: 'removeCallback', callbackId: callbackId});
    };

    window.geolocation = geolocation;
}());
"""#
