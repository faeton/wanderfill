#if DEBUG
import Foundation

/// An invented trip day around -27.1, -109.4: no real itinerary, no place anyone stays.
/// Used by the watch app's scenarios and by the phone test host, never by the phone app.
enum WatchFixtureDay {
    static let centre = WatchPoint(latitude: -27.1, longitude: -109.4)

    /// One invented day, built through the phone's own `make`, a label included (dropped).
    static func day(now: Date) -> WatchDay {
        func p(_ dlat: Double, _ dlon: Double) -> WatchPoint {
            WatchPoint(latitude: centre.latitude + dlat, longitude: centre.longitude + dlon)
        }
        func stop(_ order: Int, _ name: String, _ points: [WatchPoint], _ progress: String = "To go",
                  notes: String = "", label: Bool = false) -> PhoneStopInput {
            PhoneStopInput(id: "fixture:\(order)", order: order, name: name, points: points, notes: notes,
                           progress: progress, isReference: label)
        }
        return WatchDay.make(day: dayKey(now), title: "Invented island day", alertRadius: 100, stops: [
            stop(1, "North platform", [p(0.0021, 0.0002)],
                 notes: "Path from the small car park, 5 min on foot.\nKeep to the marked path.\nNo drones."),
            stop(2, "Lava cave", [p(-0.0030, 0.0035)], notes: "Entrance behind the boulders. Bring a torch."),
            stop(3, "Crater rim", [p(0.0060, -0.0060)]),
            stop(4, "Twin stones", [p(0.0, 0.0065), p(0.0001, 0.0066)], notes: "Two objects 15 m apart."),
            stop(5, "Bay lookout", [p(0.0040, 0.0015)], "Done"),
            stop(6, "Old wall", [p(0.0, -0.0045)], "Later"),
            stop(7, "Quarry trail", [p(-0.0120, -0.0180)]),
            stop(8, "Hill spring", [p(0.0250, 0.0300)]),
            stop(9, "Park area", [p(0.001, 0.001)], label: true),
        ], now: now)
    }

    static func dayKey(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current; f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
}
#endif
