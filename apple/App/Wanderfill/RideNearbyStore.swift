#if DEBUG
import CoreLocation
import Foundation
import WanderGeo

/// What the nearby section shows, kept outside its view so that a fold (a new layout)
/// keeps the list, its order and the object that is open. The catalogue is read once, off
/// the main thread; the lists are computed from it, the plan and the trip's fix.
///
/// Suggestions about places ahead, on a sketch: nothing here marks, ticks or adds a stop.
@MainActor final class RideNearbyStore: ObservableObject {
    static let shared = RideNearbyStore()

    enum Catalogue {
        case unread, loading
        /// No `series-objects.bin` on the phone, or it could not be read.
        case missing
        case ready(RideCatalogIndex, made: String)
    }

    @Published private(set) var catalogue: Catalogue = .unread
    /// Around the fix while a trip runs, in a stable order.
    @Published private(set) var around: [RideNearbyHit] = []
    /// Along the drawn route, in the order the route passes them.
    @Published private(set) var alongRoute: [RideNearbyHit] = []
    /// How many stops of the day shown the drawn route reaches at each radius.
    @Published private(set) var reach: (total: Int, reached: [(radius: Double, stops: Int)])?
    /// The object whose facts are open.
    @Published var opened: RideNearbyHit?
    @Published var showAllAlong = false
    /// The first line of each object's catalogue text, where the text cache has one.
    @Published private(set) var texts: [String: String] = [:]

    private var lastFix: (lat: Double, lon: Double, at: Date)?
    private var routeKey = ""
    private var reachKey = ""
    private var textSeries: Set<Int> = []

    func loadIfNeeded() {
        guard case .unread = catalogue else { return }
        catalogue = .loading
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-rideUITest") {
            // A made-up catalogue, or none: a UI test never reads the real file.
            let text = ProcessInfo.processInfo.environment["RIDE_TEST_OBJECTS"]
            let objects = text.map(RideNearby.parseTestObjects) ?? []
            catalogue = objects.isEmpty ? .missing : .ready(RideCatalogIndex(objects), made: "test")
            return
        }
        #endif
        Task {
            let loaded = await Task.detached(priority: .utility) { () -> (RideCatalogIndex, String)? in
                guard let url = ObjectPlaces.currentURL()?.url, let data = try? Data(contentsOf: url),
                      let file = try? SeriesObjects(decoding: [UInt8](data)) else { return nil }
                let objects = file.objects.map { RideCatalogObject(id: $0.id, series: $0.seriesID, lat: $0.lat, lon: $0.lon) }
                return (RideCatalogIndex(objects), file.made)
            }.value
            catalogue = loaded.map { .ready($0.0, made: $0.1) } ?? .missing
        }
    }

    var index: RideCatalogIndex? {
        if case .ready(let index, _) = catalogue { return index }
        return nil
    }

    /// A new list around the fix when the owner has moved far enough or long enough since
    /// the last. A fix that goes missing in a session keeps the last list (the view says it
    /// is from the last fix); a stopped trip has none.
    func update(fix: CLLocation?, running: Bool, plan: RidePlan) {
        guard running else { around = []; lastFix = nil; return }
        guard let index, let fix else { return }
        let lat = fix.coordinate.latitude, lon = fix.coordinate.longitude
        guard RideNearby.shouldRefresh(lastLat: lastFix?.lat, lastLon: lastFix?.lon, lastAt: lastFix?.at,
                                       lat: lat, lon: lon, at: fix.timestamp) else { return }
        lastFix = (lat, lon, fix.timestamp)
        let hits = RideNearby.around(index, lat: lat, lon: lon, radius: RideNearby.aroundRadius,
                                     excluding: RideNearby.tripKeys(plan.places), limit: RideNearby.aroundLimit)
        around = RideNearby.stableOrder(hits, previous: around.map(\.id))
        readTexts(for: around)
    }

    /// The objects along the drawn route, again only when the plan's lines or places change.
    func updateRoute(plan: RidePlan) {
        guard let index else { return }
        let key = Self.planKey(plan)
        guard key != routeKey else { return }
        routeKey = key
        let routes = plan.routes, excluded = RideNearby.tripKeys(plan.places)
        Task {
            let hits = await Task.detached(priority: .utility) {
                RideNearby.alongRoute(index, routes: routes, width: RideNearby.corridor, excluding: excluded)
            }.value
            guard routeKey == key else { return }
            alongRoute = hits
            readTexts(for: hits)
        }
    }

    func updateReach(stops: [RideStop], plan: RidePlan) {
        let key = Self.planKey(plan) + "|" + stops.map(\.id).joined(separator: ",")
        guard key != reachKey else { return }
        reachKey = key
        reach = plan.routes.isEmpty ? nil : RideReach.counts(stops, routes: plan.routes)
    }

    /// The catalogue text's first line for each object shown, from the text cache, read a
    /// series at a time off the main thread.
    private func readTexts(for hits: [RideNearbyHit]) {
        let series = Set(hits.map(\.object.series)).subtracting(textSeries)
        guard !series.isEmpty else { return }
        textSeries.formUnion(series)
        Task {
            let found = await Task.detached(priority: .utility) { () -> [String: String] in
                var out: [String: String] = [:]
                for s in series {
                    for (id, text) in ObjectTexts.load(s) ?? [:] {
                        if let line = text.description?.split(whereSeparator: \.isNewline).first {
                            out["nm:\(s):\(id)"] = String(line.prefix(90))
                        }
                    }
                }
                return out
            }.value
            texts.merge(found) { a, _ in a }
        }
    }

    /// Everything the lists and the reach depend on: every place's id and coordinate and
    /// every coordinate of every route line, in order. A moved middle vertex or a moved stop
    /// with a stable id makes a new key. Kept in memory only, so the process's hash seed
    /// does not matter.
    static func planKey(_ plan: RidePlan) -> String {
        var h = Hasher()
        h.combine(plan.places.count)
        for place in plan.places {
            h.combine(place.id); h.combine(place.style)
            h.combine(place.coordinate.latitude); h.combine(place.coordinate.longitude)
        }
        h.combine(plan.routes.count)
        for line in plan.routes {
            h.combine(line.count)
            for point in line { h.combine(point.latitude); h.combine(point.longitude) }
        }
        return String(h.finalize())
    }
}
#endif
