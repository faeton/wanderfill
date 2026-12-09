import WanderModel

/// One day, one coordinate, and where it came from (`DayPoint` in `sources/base.py`):
/// the shape every location history reduces to, a photo library, a GPX file or a CSV
/// somebody typed by hand.
public struct DayPoint: Sendable, Hashable {
    public let date: Day
    public let lat: Double
    public let lon: Double
    /// A place name the source gave. For a series about being in a city it is stronger
    /// evidence than a distance between two coordinates.
    public let place: String
    public let country: String
    public let source: String
    /// How many observations back this point: photos, or fixes of a day.
    public let weight: Int

    public init(date: Day, lat: Double, lon: Double, place: String = "", country: String = "",
                source: String = "", weight: Int = 1) {
        self.date = date
        self.lat = lat
        self.lon = lon
        self.place = place
        self.country = country
        self.source = source
        self.weight = weight
    }

    /// The coordinate rounded for deduplication before the map is asked. A track of
    /// 4,868 days is usually only about two thousand distinct points.
    public var key: CoordKey { CoordKey(lat: lat, lon: lon) }
}

extension PhotoPoint {
    /// As a point of a track, from a source of this name.
    public func dayPoint(source: String) -> DayPoint {
        DayPoint(date: day, lat: lat, lon: lon, source: source, weight: count)
    }
}

/// A whole location history, and what a plan file has to say of where it came from
/// (`Track`). A track never makes a plan on its own (AGENTS.md section 0a).
public struct Track: Sendable, Equatable {
    public var points: [DayPoint]
    public var origin: String
    /// Rows with something in them that could not be read as a day and a coordinate.
    /// With any, the track is not all of the file.
    public var skipped: Int

    public init(points: [DayPoint] = [], origin: String = "", skipped: Int = 0) {
        self.points = points
        self.origin = origin
        self.skipped = skipped
    }

    public var count: Int { points.count }

    /// First and last day; `nil` for a track with nothing in it, which covers no day and
    /// is not evidence of anything.
    public var span: ClosedRange<Day>? {
        guard let first = points.map(\.date).min(), let last = points.map(\.date).max() else { return nil }
        return first...last
    }

    /// `distinct_coords`: the points at each rounded coordinate, in the order they were
    /// first seen.
    public func distinctCoords() -> [(key: CoordKey, points: [DayPoint])] {
        var order: [CoordKey] = []
        var by: [CoordKey: [DayPoint]] = [:]
        for p in points {
            if by[p.key] == nil { order.append(p.key) }
            by[p.key, default: []].append(p)
        }
        return order.map { ($0, by[$0]!) }
    }
}
