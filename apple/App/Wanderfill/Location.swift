// "Around me" (section 11.2). Location is asked for only when the owner presses the button,
// when in use only. The position stays on the device: it moves the map and nothing else. It
// is never sent to NomadMania (`location/get-region` without `share=0` would publish it).
// The map tiles for the area in view are still fetched, so the tile hosts see the area and
// the IP; the first press says so once.
import CoreLocation
import Observation

@MainActor
@Observable
final class LocationAsk: NSObject, @preconcurrency CLLocationManagerDelegate {
    enum Status: Equatable { case unknown, allowed, denied }

    private(set) var status: Status = .unknown
    private let manager = CLLocationManager()
    private var pending: ((CLLocationCoordinate2D) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        status = Self.status(manager.authorizationStatus)
    }

    func locate(_ done: @escaping (CLLocationCoordinate2D) -> Void) {
        pending = done
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        default: status = .denied; pending = nil
        }
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        status = Self.status(m.authorizationStatus)
        if status == .allowed, pending != nil { m.requestLocation() }
        if status == .denied { pending = nil }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        pending?(last.coordinate)
        pending = nil
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: any Error) {
        pending = nil
    }

    private static func status(_ s: CLAuthorizationStatus) -> Status {
        switch s {
        case .authorizedWhenInUse, .authorizedAlways: .allowed
        case .denied, .restricted: .denied
        default: .unknown
        }
    }
}
