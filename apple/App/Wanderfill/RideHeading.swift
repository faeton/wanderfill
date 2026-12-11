#if DEBUG
import Combine
import CoreLocation
import UIKit

/// Where the top of the phone points, for the approach arrow.
struct RideHeading: Equatable {
    /// Degrees clockwise from north.
    let degrees: Double
    /// The compass's own error in degrees, as Core Location reports it.
    let accuracy: Double
    /// From true north (Core Location had a position), else magnetic north.
    let isTrue: Bool
}

/// A source of headings, so that a simulator (which has no compass) and the tests can be
/// given one.
@MainActor protocol RideHeadingSource: AnyObject {
    /// Called with each heading, and with nil when there is none (no compass, an invalid
    /// reading, or stopped).
    var onHeading: ((RideHeading?) -> Void)? { get set }
    func start()
    func stop()
}

/// The phone's compass. Its manager asks for nothing: heading updates need no location
/// permission, and the trip session's own manager already has it (true north needs it).
@MainActor final class CompassHeadingSource: NSObject, RideHeadingSource, @preconcurrency CLLocationManagerDelegate {
    var onHeading: ((RideHeading?) -> Void)?
    private var manager: CLLocationManager?

    func start() {
        guard manager == nil, CLLocationManager.headingAvailable() else { onHeading?(nil); return }
        let m = CLLocationManager()
        m.delegate = self
        m.headingFilter = 2
        manager = m
        m.startUpdatingHeading()
    }
    func stop() {
        manager?.stopUpdatingHeading(); manager?.delegate = nil; manager = nil
        onHeading?(nil)
    }
    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        guard newHeading.headingAccuracy >= 0 else { onHeading?(nil); return }
        let isTrue = newHeading.trueHeading >= 0
        onHeading?(RideHeading(degrees: isTrue ? newHeading.trueHeading : newHeading.magneticHeading,
                               accuracy: newHeading.headingAccuracy, isTrue: isTrue))
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) { onHeading?(nil) }
    /// No calibration screen over the trip: the section says when the compass is unsure.
    func locationManagerShouldDisplayHeadingCalibration(_ manager: CLLocationManager) -> Bool { false }
}

/// A fixed heading, for the simulator's UI tests (`-rideHeading <degrees>`).
@MainActor final class FixedHeadingSource: RideHeadingSource {
    var onHeading: ((RideHeading?) -> Void)?
    let heading: RideHeading
    init(_ heading: RideHeading) { self.heading = heading }
    func start() { onHeading?(heading) }
    func stop() { onHeading?(nil) }
}

/// The heading the approach section shows, running only while it is asked to: the
/// section starts it while a stop's detail is open during a trip, and stops it otherwise.
@MainActor final class RideHeadingTracker: ObservableObject {
    @Published private(set) var heading: RideHeading?
    /// Whether the window is upright: the compass measures from the top of the phone held
    /// upright, so in landscape the arrow would point 90° off and is not drawn.
    @Published private(set) var upright = true
    private let source: any RideHeadingSource
    private(set) var active = false
    private var orientation: AnyCancellable?

    init(source: (any RideHeadingSource)? = nil) {
        self.source = source ?? Self.defaultSource()
        self.source.onHeading = { [weak self] in self?.heading = $0 }
    }

    func set(active on: Bool) {
        guard on != active else { return }
        active = on
        if on {
            readOrientation()
            orientation = NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)
                .sink { [weak self] _ in self?.readOrientation() }
            source.start()
        } else {
            orientation = nil
            source.stop()
            heading = nil
        }
    }

    private func readOrientation() {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        upright = scene.map { $0.effectiveGeometry.interfaceOrientation == .portrait } ?? true
    }

    private static func defaultSource() -> any RideHeadingSource {
        #if targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-rideUITest"), let i = args.firstIndex(of: "-rideHeading"), i + 1 < args.count,
           let degrees = Double(args[i + 1]) {
            return FixedHeadingSource(RideHeading(degrees: degrees, accuracy: 5, isTrue: true))
        }
        #endif
        return CompassHeadingSource()
    }
}
#endif
