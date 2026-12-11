import CoreLocation
import Foundation
import WatchKit

/// Where the radar's positions come from. The watch's own Core Location is the first;
/// a source relaying the phone's fixes over WatchConnectivity would be another, and the
/// model takes either without change.
@MainActor protocol FixSource: AnyObject {
    var onFix: ((WatchFix) -> Void)? { get set }
    func start()
    func stop()
}

/// Which way the wrist points. Only the watch can know it.
@MainActor protocol HeadingSource: AnyObject {
    /// nil when the compass stops or is unavailable.
    var onHeading: ((WatchHeading?) -> Void)? { get set }
    func start()
    func stop()
}

/// The wrist tap. One kind only: the stop alert.
@MainActor protocol HapticPlaying: AnyObject {
    func stopNearby()
}

final class WristHaptics: HapticPlaying {
    func stopNearby() {
        // `.notification` is the strongest of WKHapticType in the watchOS 27.2 SDK
        // (WKInterfaceDevice.h): the one a walker notices through a sleeve.
        WKInterfaceDevice.current().play(.notification)
    }
}

/// The watch's own GPS and compass, while the app is in use. No background mode: when
/// the screen goes down the app is suspended and the radar waits for the next raise.
final class WatchLocation: NSObject, FixSource, HeadingSource, @preconcurrency CLLocationManagerDelegate {
    var onFix: ((WatchFix) -> Void)?
    var onHeading: ((WatchHeading?) -> Void)?
    private let manager = CLLocationManager()
    private var wanted = 0

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        // Every fix, not only on moving: standing still must not age the fix into "lost"
        // (seen on the simulator, whose fixed location is delivered once).
        manager.distanceFilter = kCLDistanceFilterNone
        manager.headingFilter = 2
    }

    func start() {
        wanted += 1
        guard wanted == 1 else { return }
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.startUpdatingLocation()
        if CLLocationManager.headingAvailable() { manager.startUpdatingHeading() } else { onHeading?(nil) }
    }

    func stop() {
        wanted = max(0, wanted - 1)
        guard wanted == 0 else { return }
        manager.stopUpdatingLocation(); manager.stopUpdatingHeading()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        onFix?(WatchFix(point: WatchPoint(latitude: l.coordinate.latitude, longitude: l.coordinate.longitude),
                        accuracy: l.horizontalAccuracy, timestamp: l.timestamp))
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading h: CLHeading) {
        // trueHeading is negative until a position is known: magnetic is then the best there is.
        let degrees = h.trueHeading >= 0 ? h.trueHeading : h.magneticHeading
        onHeading?(WatchHeading(degrees: degrees, accuracy: h.headingAccuracy))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {}
}
