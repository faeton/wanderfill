import WanderModel

/// The reads an app makes, and nothing that writes (docs/swift-rebuild.md, sections 4.2
/// and 5.5).
///
/// This protocol is all an app target needs from the network: it links `WanderReadKit`,
/// codes against `ReadClient`, and is handed a live client or one that answers from
/// memory. There is no "post this action" here and no way to add one from outside: the
/// transport under the live client is internal to this module and takes a closed list of
/// read endpoints.
///
/// **Every read here is strict.** A list that did not arrive throws
/// (`ReadError.Kind.unproven`); it is never an empty list, because an empty list reads as
/// "nothing visited" and draws an empty map (R8). An id that is not a whole number
/// throws too, instead of being dropped.
///
/// **None of these is cached.** What a plan is made from or checked against always sees
/// the server. The cached client is another type, for the reporting commands only.
public protocol ReadClient: Sendable {
    /// `user/status-quick`: the account of the token. Not `user/status`, which has no id.
    func whoami() async throws(ReadError) -> Account

    /// `regions/get-regions-list-2`: which region ids exist, and their names.
    func regionCatalogue() async throws(ReadError) -> RegionCatalogue

    /// `maps/get-visited-regions-ids-simple`: the regions that count as visited. A region
    /// whose best visit is a transit is not among them.
    func visitedRegionIDs() async throws(ReadError) -> Set<RegionID>

    /// `maps/get-visited-dare-ids-simple`. Trust this over `get-regions-mqp`, whose
    /// `visited` is the area's own id as a string.
    func visitedDareIDs() async throws(ReadError) -> Set<DareID>

    /// `quickEnter/get-visits-to-region`: every visit of one region, standalone and
    /// trip-owned alike.
    func visits(in region: RegionID) async throws(ReadError) -> [Visit]

    /// `trips/get-trips-for-year-app`: the trips listed under one year.
    func trips(year: Int) async throws(ReadError) -> TripsOfYear

    /// `series/get-list`: every series there is, with its name and how many objects it has.
    func seriesIndex() async throws(ReadError) -> SeriesIndex

    /// `series/get-series-with-group` with `group=all`: how many objects of each series
    /// the account has ticked, every series in one answer, including series that
    /// `series/get-list` does not name. A count equal to an earlier one does not show that
    /// the same objects are ticked (an untick and a tick keep it): it says which lists to
    /// read again, and is never what a plan is made from or checked against.
    func seriesTickCounts() async throws(ReadError) -> SeriesTickCounts

    /// `/ajax/V2/` `seriesSingle`: one series, its items and what is ticked in it.
    func series(_ id: SeriesID) async throws(ReadError) -> Series

    /// `profile/get-profile-data`: the numbers on the profile page.
    func profile(_ account: AccountID) async throws(ReadError) -> ProfileNumbers
}
