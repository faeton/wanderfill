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

    /// A Core Location reading as this takes it. `headingAccuracy` negative is no heading
    /// (CLHeading.h). `trueHeading` is documented there only as 0.0-359.9 from true north;
    /// Core Location gives it as negative when it cannot tell true north (no position), so
    /// anything outside that range is taken as not true, and the magnetic one is kept, marked.
    static func from(trueHeading: Double, magneticHeading: Double, accuracy: Double) -> RideHeading? {
        guard accuracy >= 0 else { return nil }
        if (0..<360).contains(trueHeading) {
            return RideHeading(degrees: trueHeading, accuracy: accuracy, isTrue: true)
        }
        guard (0..<360).contains(magneticHeading) else { return nil }
        return RideHeading(degrees: magneticHeading, accuracy: accuracy, isTrue: false)
    }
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
        onHeading?(RideHeading.from(trueHeading: newHeading.trueHeading, magneticHeading: newHeading.magneticHeading,
                                    accuracy: newHeading.headingAccuracy))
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

    /// Whether the compass should run: the section on screen, a trip running and the
    /// scene active. Inactive or in the background (the phone locked with the detail open)
    /// it stops, and it starts again on return.
    nonisolated static func shouldRun(visible: Bool, running: Bool, sceneActive: Bool) -> Bool {
        visible && running && sceneActive
    }

    func update(visible: Bool, running: Bool, sceneActive: Bool) {
        set(active: Self.shouldRun(visible: visible, running: running, sceneActive: sceneActive))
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
            // `-rideHeadingMagnetic`: a compass with no true north, as with no position.
            return FixedHeadingSource(RideHeading(degrees: degrees, accuracy: 5,
                                                  isTrue: !args.contains("-rideHeadingMagnetic")))
        }
        #endif
        return CompassHeadingSource()
    }
}
#endif
