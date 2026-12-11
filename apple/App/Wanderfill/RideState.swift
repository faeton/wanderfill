#if DEBUG
import Foundation

enum RideProgress: String, Codable, CaseIterable {
    case pending = "To go", done = "Done", later = "Later"
}

/// What `Documents/ride-state.json` holds. Every key is optional on reading, so a file
/// written by an older build keeps its Done, Later, radius and alert history.
/// A feature that needs its own data keeps it in its own file beside this one.
struct RideSavedState: Codable {
    static let radii: [Double] = [20, 50, 100, 200, 300, 500]

    var progress: [String: RideProgress] = [:]
    var notified: Set<String> = []
    var radius: Double = 100
    var firstDay: String?
    var days: [String: String] = [:]

    init() {}
    private enum CodingKeys: String, CodingKey { case progress, notified, radius, firstDay, days }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        progress = try values.decodeIfPresent([String: RideProgress].self, forKey: .progress) ?? [:]
        notified = try values.decodeIfPresent(Set<String>.self, forKey: .notified) ?? []
        radius = try values.decodeIfPresent(Double.self, forKey: .radius) ?? 100
        firstDay = try values.decodeIfPresent(String.self, forKey: .firstDay)
        days = try values.decodeIfPresent([String: String].self, forKey: .days) ?? [:]
    }
}
#endif
