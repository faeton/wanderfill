// A visit as the profile holds it (`Visit` in `api/client.py`).
//
// Here and not in WanderRead, which reads it: the review code compares a stay with the
// visits that are already there, and the module graph keeps it from the read client
// (docs/swift-rebuild.md, section 4.2). WanderRead names it `Visit` too.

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
