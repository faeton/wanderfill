import WanderModel

// What the reads return (docs/swift-rebuild.md, sections 5 and 11.2).
//
// Each type holds what the Python package relies on in that answer, typed, and beside it
// `raw`: the answer as the server sent it, for whatever is not typed yet. Every type has a
// public initialiser, so a client that answers from memory (a preview, a test) can make
// one without a network.
//
// Three rules hold for all of them:
//
// - an id is of its namespace (`RegionID`, `DareID`, ...), never a bare `Int`;
// - nothing is filled in: a field the server left out is `nil` or its own case, never a
//   default that reads as an answer (R8). A list that did not arrive is not a result at
//   all: the read throws `ReadError` of kind `unproven`;
// - the numbers of a profile are the server's own, quoted and never recomputed
//   (AGENTS.md section 6b).

// -- who ----------------------------------------------------------------------------------

/// `user/status-quick`: which account the token belongs to. Every plan is bound to `id`.
public struct Account: Sendable, Equatable {
    public let id: AccountID
    /// The whole answer: `uid`, `status`, `admin`, `messages`.
    public let raw: JSONObject

    public init(id: AccountID, raw: JSONObject = JSONObject()) {
        self.id = id
        self.raw = raw
    }
}

// -- the catalogue ------------------------------------------------------------------------

/// `regions/get-regions-list-2`: the live catalogue, the authority on which region ids
/// exist. Its size is read, never assumed (1,381 on 2026-11-25).
public struct RegionCatalogue: Sendable, Equatable {
    public struct Region: Sendable, Equatable, Identifiable {
        public let id: RegionID
        /// `name`, else `region_name`; `nil` when the row has neither as text. A region
        /// with no name is shown by its id, never by a guess.
        public let name: String?
        public let raw: JSONObject

        public init(id: RegionID, name: String?, raw: JSONObject = JSONObject()) {
            self.id = id
            self.name = name
            self.raw = raw
        }
    }

    public let regions: [RegionID: Region]

    public init(regions: [RegionID: Region]) { self.regions = regions }

    public init(_ regions: [Region]) {
        self.regions = Dictionary(regions.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    }

    public var count: Int { regions.count }
    public subscript(id: RegionID) -> Region? { regions[id] }
    public func contains(_ id: RegionID) -> Bool { regions[id] != nil }
    /// By id, ascending.
    public var sorted: [Region] { regions.values.sorted { $0.id.raw < $1.id.raw } }
}

// -- visits -------------------------------------------------------------------------------

/// One visit record, standalone or owned by a trip. Both kinds count toward the region:
/// filtering to `trip == nil` is how fifty duplicate visits were made (AGENTS.md section 3).
public struct Visit: Sendable, Hashable, Identifiable {
    public let id: VisitID
    public let region: RegionID
    /// Each end on its own: no date, a year only, or a day. A year only is not "undated":
    /// read as that, the next write would erase a year the owner recorded.
    public let from: VisitEnd
    public let to: VisitEnd
    /// 0 to 6 as the server stores it. 0 is "no visit" and 1 a transit, which is stored
    /// and does not mark the region.
    public let quality: StoredQuality
    public let trip: TripID?

    public init(id: VisitID, region: RegionID, from: VisitEnd, to: VisitEnd,
                quality: StoredQuality, trip: TripID?) {
        self.id = id
        self.region = region
        self.from = from
        self.to = to
        self.quality = quality
        self.trip = trip
    }
}

extension Visit {
    /// What makes two visits "the same visit" when a profile is compared with a plan: the
    /// region and the dates. Deliberately not the quality or the trip: both can change,
    /// and a change to either is an update of the visit, not another visit.
    public struct Signature: Sendable, Hashable {
        public let region: RegionID
        public let from: VisitEnd
        public let to: VisitEnd
    }

    public var signature: Signature { Signature(region: region, from: from, to: to) }
}

extension VisitEnd {
    /// `isoformat()` of a date or a `YearOnly`, `nil` for no date.
    public var iso: String? {
        switch self {
        case .absent: return nil
        case .year(let y): return String(y)
        case .day(let d): return d.description
        }
    }
}

// -- trips --------------------------------------------------------------------------------

/// A date the server states as text. A trip's header is `YYYY-MM-DD` or null; many older
/// trips have null at both ends.
public enum StatedDay: Sendable, Hashable {
    case day(Day)
    /// null, or the field is not there.
    case absent
    /// Something else. Not read as "no date".
    case unreadable(JSONValue)

    public var day: Day? {
        if case .day(let d) = self { return d }
        return nil
    }
}

/// `trips/get-trips-for-year-app {year}`: the trips listed under one year. Nothing says
/// which of its years a trip that crosses New Year is listed under, or that it is only
/// one. The order of the trips varies from read to read.
public struct TripsOfYear: Sendable, Equatable {
    public struct Trip: Sendable, Equatable, Identifiable {
        public let id: TripID
        public let from: StatedDay
        public let to: StatedDay
        public let description: String
        /// The regions of its rows, in the server's order: a row's `id`, else its `region`.
        /// A row with neither as a number is left out here and is still in `raw`.
        public let regions: [RegionID]
        public let raw: JSONObject

        public init(id: TripID, from: StatedDay, to: StatedDay, description: String = "",
                    regions: [RegionID] = [], raw: JSONObject = JSONObject()) {
            self.id = id
            self.from = from
            self.to = to
            self.description = description
            self.regions = regions
            self.raw = raw
        }
    }

    public let year: Int
    public let trips: [Trip]
    /// The whole answer, `statistics` included.
    public let raw: JSONObject

    public init(year: Int, trips: [Trip], raw: JSONObject = JSONObject()) {
        self.year = year
        self.trips = trips
        self.raw = raw
    }
}

// -- series -------------------------------------------------------------------------------

/// `series/get-list`: every series there is (69 on 2026-11-24).
///
/// The keys of a row were recorded on 2026-12-09 (docs/nomadmania-api.md): every one of
/// the 69 rows had exactly `id`, `name`, `count`, `icon`, `new_icon`, `label` and `new`.
/// `id` and `name` are required here: a row without them is not a series, and the read
/// throws. The others are `nil` when a row leaves one out or sends another type; none is
/// filled in. What `label` and `new` mean was not established, so they keep the server's
/// names and are not read as anything.
public struct SeriesIndex: Sendable, Equatable {
    public struct Row: Sendable, Equatable, Identifiable {
        public let id: SeriesID
        public let name: String
        /// How many objects the series has (1,273 for World Heritage Sites). Not how many
        /// are ticked.
        public let count: Int?
        public let icon: String?
        public let newIcon: String?
        public let label: Bool?
        public let new: Int?
        public let raw: JSONObject

        public init(id: SeriesID, name: String, count: Int? = nil, icon: String? = nil,
                    newIcon: String? = nil, label: Bool? = nil, new: Int? = nil,
                    raw: JSONObject = JSONObject()) {
            self.id = id
            self.name = name
            self.count = count
            self.icon = icon
            self.newIcon = newIcon
            self.label = label
            self.new = new
            self.raw = raw
        }
    }

    /// In the server's order, each id once.
    public let rows: [Row]
    /// The whole answer.
    public let raw: JSONValue

    public init(rows: [Row], raw: JSONValue = .null) {
        self.rows = rows
        self.raw = raw
    }

    public var count: Int { rows.count }
    public var ids: [SeriesID] { rows.map(\.id) }
    public subscript(id: SeriesID) -> Row? { rows.first { $0.id == id } }
}

/// One series, from `/ajax/V2/` (`seriesSingle`): what is in it, and what is ticked.
public struct Series: Sendable, Equatable, Identifiable {
    public struct Item: Sendable, Equatable, Identifiable {
        /// The object's id: what a tick names, and what the `series2` tiles carry.
        public let id: Int
        public let name: String

        public init(id: Int, name: String) {
            self.id = id
            self.name = name
        }
    }

    public let id: SeriesID
    public let title: String
    /// In the server's order, each id once.
    public let items: [Item]
    public let ticked: Set<Int>
    /// `score` and `max` as the server counts them, where it sent whole numbers.
    public let score: Int?
    public let max: Int?
    public let raw: JSONObject

    public init(id: SeriesID, title: String, items: [Item], ticked: Set<Int>,
                score: Int? = nil, max: Int? = nil, raw: JSONObject = JSONObject()) {
        self.id = id
        self.title = title
        self.items = items
        self.ticked = ticked
        self.score = score
        self.max = max
        self.raw = raw
    }

    public func isTicked(_ item: Int) -> Bool { ticked.contains(item) }
}

// -- the numbers --------------------------------------------------------------------------

/// `profile/get-profile-data`: the numbers the profile page shows. Quoted, never recomputed.
///
/// `un`, `atlas`, `atlasTotal` and `nm` are required: a profile without one of them is an
/// error, not a zero. The rest are `nil` when the server left them out, sent something
/// that is not a number, or sent a negative one (a rank of -1 is "unranked").
///
/// UN is out of the 193 member states (`unTotal`). ATLAS is out of `atlasTotal`, the
/// profile's own `atlas_count`. NM is out of the size of the catalogue, which is another
/// read (`RegionCatalogue.count`). `score_unp` (UN+), which the API still answers after the
/// site dropped the list on 2026-11-11, is deliberately not here.
public struct ProfileNumbers: Sendable, Equatable {
    public static let unTotal = 193

    public let un: Int
    public let atlas: Int
    public let atlasTotal: Int
    public let nm: Int
    public let rank: Int?
    public let countryRank: Int?
    public let dare: Int?
    public let kye: Int?
    public let tcc: Int?
    public let yes: Int?
    public let slow11: Int?
    public let slow31: Int?
    public let slow101: Int?
    /// `data` of the answer: `scores`, `atlas_count`, `user_data`, `friends`, `series`.
    public let raw: JSONObject

    public init(un: Int, atlas: Int, atlasTotal: Int, nm: Int, rank: Int? = nil,
                countryRank: Int? = nil, dare: Int? = nil, kye: Int? = nil, tcc: Int? = nil,
                yes: Int? = nil, slow11: Int? = nil, slow31: Int? = nil, slow101: Int? = nil,
                raw: JSONObject = JSONObject()) {
        self.un = un
        self.atlas = atlas
        self.atlasTotal = atlasTotal
        self.nm = nm
        self.rank = rank
        self.countryRank = countryRank
        self.dare = dare
        self.kye = kye
        self.tcc = tcc
        self.yes = yes
        self.slow11 = slow11
        self.slow31 = slow31
        self.slow101 = slow101
        self.raw = raw
    }
}
