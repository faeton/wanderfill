// Compiled into the watch app always, and into the phone app only in Debug (the trip
// feature is Debug-only there): the watch target defines WATCH_APP.
#if DEBUG || WATCH_APP
import Foundation

/// What crosses from the phone to the watch: one day of a trip's stops, as the phone holds
/// them. A sketch, never evidence: it carries where planned stops are and the owner's own
/// Done / Later taps, and nothing that says a place was visited.
struct WatchDay: Codable, Equatable, Sendable {
    /// Bumped when the encoding changes in a way an older reader cannot follow.
    static let currentVersion = 1
    /// The key under which the encoded day travels in the application context.
    static let contextKey = "wanderfill.watch.day"
    /// The most of a stop's access notes that crosses: the watch shows the first lines.
    static let notesLimit = 280

    var version: Int = WatchDay.currentVersion
    /// The trip day these stops belong to, `yyyy-MM-dd` in the phone's time zone.
    var day: String
    var title: String
    /// The phone's alert radius in metres (20, 50, 100 or 200).
    var alertRadius: Double
    /// When the phone made this, so the watch can say how old its copy is.
    var sentAt: Date
    var stops: [WatchStop]

    var pending: [WatchStop] { stops.filter { $0.progress == .pending } }
}

enum WatchProgress: String, Codable, Sendable {
    // The phone's `RideProgress` raw values, so the adapter is a plain rawValue copy.
    case pending = "To go", done = "Done", later = "Later"
}

struct WatchPoint: Codable, Equatable, Sendable {
    var latitude: Double
    var longitude: Double
}

struct WatchStop: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var order: Int
    var name: String
    /// Every place of the stop: co-located series objects share one stop number.
    var points: [WatchPoint]
    var notes: String
    var progress: WatchProgress

    /// The nearest of the stop's points, as the phone's `RideStop.distance` measures.
    func nearest(to here: WatchPoint) -> (point: WatchPoint, distance: Double)? {
        points.map { ($0, RadarGeometry.distance(here, $0)) }.min { $0.1 < $1.1 }
    }
}

enum WatchDayError: Error, Equatable {
    case missing
    case unreadable
    case newerVersion(Int)
}

extension WatchDay {
    /// The application-context dictionary: one property-list value, the JSON of the day.
    func context() throws -> [String: Any] {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return [Self.contextKey: try encoder.encode(self)]
    }

    init(context: [String: Any]) throws {
        guard let data = context[Self.contextKey] as? Data else { throw WatchDayError.missing }
        try self.init(json: data)
    }

    init(json data: Data) throws {
        struct Header: Decodable { let version: Int }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let header = try? decoder.decode(Header.self, from: data) else { throw WatchDayError.unreadable }
        guard header.version <= Self.currentVersion else { throw WatchDayError.newerVersion(header.version) }
        do { self = try decoder.decode(Self.self, from: data) } catch { throw WatchDayError.unreadable }
    }

    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    /// The same day with `sentAt` ignored: two sends that differ only in time are one.
    func sameContent(as other: WatchDay) -> Bool {
        var a = self, b = other
        a.sentAt = .distantPast; b.sentAt = .distantPast
        return a == b
    }
}

/// The phone's side of a stop, in plain values, so this file needs none of the phone's
/// types. The phone's adapter fills it from a `RideStop` and its `RideProgress`.
struct PhoneStopInput: Equatable, Sendable {
    var id: String
    var order: Int
    var name: String
    var points: [WatchPoint]
    var notes: String
    /// `RideProgress.rawValue`: "To go", "Done" or "Later".
    var progress: String
    /// Area and event labels: they never cross.
    var isReference: Bool
}

extension WatchDay {
    /// Builds the day the phone sends: labels dropped, notes cut to their first lines, an
    /// unknown progress value kept as pending (it is the owner's to change, not ours).
    static func make(day: String, title: String, alertRadius: Double, stops: [PhoneStopInput],
                     now: Date) -> WatchDay {
        let crossing = stops.filter { !$0.isReference && !$0.points.isEmpty }.map { stop in
            WatchStop(id: stop.id, order: stop.order, name: stop.name, points: stop.points,
                      notes: firstLines(of: stop.notes), progress: WatchProgress(rawValue: stop.progress) ?? .pending)
        }
        return WatchDay(day: day, title: title, alertRadius: alertRadius, sentAt: now, stops: crossing)
    }

    /// At most three non-empty lines and `notesLimit` characters, cut at a word.
    static func firstLines(of notes: String) -> String {
        let lines = notes.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(3)
        let joined = lines.joined(separator: "\n")
        guard joined.count > notesLimit else { return joined }
        let cut = joined.prefix(notesLimit)
        let atWord = cut.lastIndex(where: \.isWhitespace).map { cut[..<$0] } ?? cut
        return atWord.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}
#endif
