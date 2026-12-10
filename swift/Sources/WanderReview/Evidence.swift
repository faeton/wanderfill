import Foundation
import WanderGeo
import WanderModel

// `wanderfill/evidence.py`: what a photo library can put in front of a verifier, region by
// region, and the dossier that says so (docs/swift-rebuild.md, phase 3). Read-only on both
// sides: it reads the profile and the library and writes local files.
//
// The thresholds, the grade and the three renderings are Python's to the byte; the
// recorded `evidence` fixtures hold them to it.

/// The thresholds a dossier was graded with: judgement calls about somebody's travel,
/// which is why the dossier prints them.
public struct EvidenceRules: Sendable, Hashable {
    /// Below this, "serial photos within the region" is not a phrase you can use.
    public var shots: Int
    /// One day in a region is one day; two is a stay.
    public var days: Int
    /// Photos in one spot are one photo with variations.
    public var spreadKm: Double
    /// Distinct places, at about a kilometre: a day trip's route to serial.
    public var spots: Int
    /// How long one day's photos must span before that day counts as a visit.
    public var singleDayHours: Double
    /// Distinct spots, at about 110 m, that qualify a region too small to cross.
    public var smallSpots: Int

    public init(shots: Int = 3, days: Int = 2, spreadKm: Double = 1.0, spots: Int = 3,
                singleDayHours: Double = 2.0, smallSpots: Int = 2) {
        self.shots = shots
        self.days = days
        self.spreadKm = spreadKm
        self.spots = spots
        self.singleDayHours = singleDayHours
        self.smallSpots = smallSpots
    }

    public static let standard = EvidenceRules()

    /// `Rules.as_dict()`
    public var asJSON: JSONValue {
        .object(JSONObject([
            ("min_shots", .int(shots)), ("min_days", .int(days)),
            ("min_spread_km", .double(spreadKm)), ("min_spots", .int(spots)),
            ("min_single_day_hours", .double(singleDayHours)),
            ("min_small_region_spots", .int(smallSpots)),
        ]))
    }
}

/// `evidence.Grade`, in NomadMania's own vocabulary.
public enum EvidenceGrade: String, Sendable, Hashable, CaseIterable {
    case strong, serial, thin, none

    /// `GRADE_MEANING`
    public var meaning: String {
        switch self {
        case .strong: "serial photos plus a front-camera shot — Class 1 if a landmark is in frame"
        case .serial:
            "≥3 photos, ≥1 km apart, over ≥2 days or ≥3 spots in a day spanning ≥2h; or ≥2 spots "
                + "over ≥2 days in a region too small to cross"
        case .thin: "photos exist but they are one day, one spot, or too few"
        case .none: "no photo in this library falls in this region"
        }
    }
}

/// One photo, put in one region. `nearBoundary` is a photo outside every polygon, given to
/// the nearest: it is carried to the dossier and never counted toward a grade.
public struct EvidenceShot: Sendable, Hashable {
    public let asset: PhotoAsset
    public let region: Int
    public let nearBoundary: Bool
    public let distanceDeg: Double

    public init(_ asset: PhotoAsset, region: Int, nearBoundary: Bool = false, distanceDeg: Double = 0) {
        self.asset = asset
        self.region = region
        self.nearBoundary = nearBoundary
        self.distanceDeg = distanceDeg
    }

    public var date: Day { asset.date }
}

/// The grading functions of `evidence.py`.
public enum Evidence {
    /// `SMALL_REGION_KM`: across the diagonal, below which the small-region route may apply.
    public static let smallRegionKm = 8.0

    /// `spots`: distinct places at about a kilometre (two decimals).
    public static func spots(_ shots: [EvidenceShot]) -> Int {
        Set(shots.map { CoordPair(round(2, $0.asset.lat), round(2, $0.asset.lon)) }).count
    }

    /// `small_region_spots`: distinct spots at about 110 m (three decimals).
    public static func smallRegionSpots(_ shots: [EvidenceShot]) -> Int {
        Set(shots.map { CoordPair(round(3, $0.asset.lat), round(3, $0.asset.lon)) }).count
    }

    /// `diameter_km`: the furthest apart two of the photos are. Over `cap` photos, the
    /// extremes and an evenly spaced sample, which can only understate it.
    public static func diameterKm(_ shots: [EvidenceShot], cap: Int = 200) -> Double {
        guard shots.count >= 2 else { return 0 }
        var pts = shots.map { (lat: $0.asset.lat, lon: $0.asset.lon) }
        if pts.count > cap {
            // min() and max() of tuples, then by longitude; each the first of its equals.
            func tupleLess(_ a: (lat: Double, lon: Double), _ b: (lat: Double, lon: Double)) -> Bool {
                a.lat < b.lat || (!(b.lat < a.lat) && a.lon < b.lon)
            }
            func pick(_ better: ((lat: Double, lon: Double), (lat: Double, lon: Double)) -> Bool)
                -> (lat: Double, lon: Double)
            {
                var best = pts[0]
                for p in pts.dropFirst() where better(p, best) { best = p }
                return best
            }
            let extremes = [pick(tupleLess), pick { tupleLess($1, $0) },
                            pick { $0.lon < $1.lon }, pick { $1.lon < $0.lon }]
            let n = cap - extremes.count
            let step = Double(pts.count) / Double(n)
            pts = extremes + (0..<n).map { pts[Int(Double($0) * step)] }
        }
        var best = -Double.infinity
        for i in pts.indices {
            for b in pts[(i + 1)...] {
                let d = TileMath.haversineKm(pts[i].lat, pts[i].lon, b.lat, b.lon)
                if d > best || best.isNaN && !d.isNaN { best = d }
            }
        }
        return best
    }

    /// `gradable`: only photos inside a polygon may earn a grade.
    public static func gradable(_ shots: [EvidenceShot]) -> [EvidenceShot] { shots.filter { !$0.nearBoundary } }

    /// `hours_spanned`: hours between the first and last photo, on the clock they were taken.
    public static func hoursSpanned(_ shots: [EvidenceShot]) -> Double {
        guard shots.count >= 2 else { return 0 }
        let times = shots.map(\.asset.taken)
        return times.max()!.seconds(since: times.min()!) / 3600.0
    }

    /// `is_serial`
    public static func isSerial(_ shots: [EvidenceShot], _ rules: EvidenceRules = .standard,
                                small: Bool = false) -> Bool
    {
        let inside = gradable(shots)
        guard inside.count >= rules.shots else { return false }
        let days = Set(inside.map(\.date))
        if diameterKm(inside) < rules.spreadKm {
            return small && days.count >= rules.days && smallRegionSpots(inside) >= rules.smallSpots
        }
        if days.count >= rules.days { return true }
        return spots(inside) >= rules.spots && hoursSpanned(inside) >= rules.singleDayHours
    }

    /// `grade`
    public static func grade(_ shots: [EvidenceShot], _ rules: EvidenceRules = .standard,
                             small: Bool = false) -> EvidenceGrade
    {
        if shots.isEmpty { return .none }
        if !isSerial(shots, rules, small: small) { return .thin }
        return gradable(shots).contains { $0.asset.selfie } ? .strong : .serial
    }

    /// `choose_exhibits`: the anchor (a selfie, else a favourite, else the first), then
    /// whichever photo is furthest from all chosen, a new day first; ties on the uuid.
    /// `onDisk` says whether a photo's original is on this disk (`library` in Python;
    /// `nil` is no library).
    public static func chooseExhibits(_ shots: [EvidenceShot], limit: Int = 5,
                                      onDisk: ((PhotoAsset) -> Bool)? = nil) -> [EvidenceShot]
    {
        guard !shots.isEmpty, limit >= 1 else { return [] }
        let pool = stableSorted(shots) { byDayAndID($0, $1) }
        let anchor = pool.first { $0.asset.selfie } ?? pool.first { $0.asset.favorite } ?? pool[0]
        var picked = [anchor]
        var seen: Set<String> = [anchor.asset.id]
        while picked.count < limit, picked.count < pool.count {
            var best: EvidenceShot?
            var bestScore: Score?
            let days = Set(picked.map(\.date))
            for s in pool where !seen.contains(s.asset.id) {
                let gap = picked.map {
                    TileMath.haversineKm(s.asset.lat, s.asset.lon, $0.asset.lat, $0.asset.lon)
                }.min()!
                let score = Score(newDay: !days.contains(s.date), gap: round(3, gap),
                                  selfie: s.asset.selfie, onDisk: onDisk?(s.asset) ?? false,
                                  favorite: s.asset.favorite, id: s.asset.id)
                if bestScore == nil || bestScore! < score {
                    best = s
                    bestScore = score
                }
            }
            guard let chosen = best else { break }
            picked.append(chosen)
            seen.insert(chosen.asset.id)
        }
        return stableSorted(picked) { byDayAndID($0, $1) }
    }

    private struct Score {
        let newDay: Bool, gap: Double, selfie: Bool, onDisk: Bool, favorite: Bool, id: String

        /// Tuple order, as Python compares them.
        static func < (a: Score, b: Score) -> Bool {
            if a.newDay != b.newDay { return !a.newDay }
            if a.gap != b.gap { return a.gap < b.gap }
            if a.selfie != b.selfie { return !a.selfie }
            if a.onDisk != b.onDisk { return !a.onDisk }
            if a.favorite != b.favorite { return !a.favorite }
            return codePointLess(a.id, b.id)
        }
    }

    private static func byDayAndID(_ a: EvidenceShot, _ b: EvidenceShot) -> Bool {
        a.date != b.date ? a.date < b.date : codePointLess(a.asset.id, b.asset.id)
    }

    /// `collect_documents`: what the owner filed under `<root>/<region id>-anything/`, by
    /// region, each path relative to `root`; hidden files left out.
    public static func collectDocuments(_ root: String) -> [Int: [String]] {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root, isDirectory: &isDir), isDir.boolValue,
              let children = try? fm.contentsOfDirectory(atPath: root) else { return [:] }
        var out: [Int: [String]] = [:]
        for child in children.sorted(by: codePointLess) {
            let path = root + "/" + child
            guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
            let digits = child.unicodeScalars.prefix { ("0"..."9").contains($0) }
            guard !digits.isEmpty, let id = Int(String(String.UnicodeScalarView(digits))) else { continue }
            var files: [String] = []
            if let walk = fm.enumerator(atPath: path) {
                for case let rel as String in walk {
                    let full = path + "/" + rel
                    guard fm.fileExists(atPath: full, isDirectory: &isDir), !isDir.boolValue,
                          !(rel.split(separator: "/").last ?? "").hasPrefix(".") else { continue }
                    files.append(child + "/" + rel)
                }
            }
            if !files.isEmpty { out[id] = files.sorted(by: codePointLess) }
        }
        return out
    }

    /// `str(Path(text))`: the path as Python writes it back.
    public static func pathText(_ text: String) -> String { PosixPath(text).text }

    /// `slug`: lower case, every run of anything but `a-z0-9` a dash, at most `limit`.
    public static func slug(_ text: String, limit: Int = 40) -> String {
        var out: [Unicode.Scalar] = []
        var dash = false
        for u in text.lowercased().unicodeScalars {
            if ("a"..."z").contains(u) || ("0"..."9").contains(u) {
                if dash, !out.isEmpty { out.append("-") }
                dash = false
                out.append(u)
            } else {
                dash = true
            }
        }
        let s = String(String.UnicodeScalarView(out.prefix(limit)))
        return s.isEmpty ? "region" : s
    }

    /// `build`: an entry for every claimed region, photographed or not, every region with
    /// photos, and every region with filed documents.
    public static func build(_ shotsByRegion: [Int: [EvidenceShot]], names: [Int: String], claimed: Set<Int>,
                             account: Int, library: String, exhibits: Int = 5,
                             visits: [Int: [VisitWindow]] = [:], documents: [Int: [String]] = [:],
                             rules: EvidenceRules = .standard, small: Set<Int> = [],
                             assetsSeen: Int = 0, assetsUnplaced: Int = 0, assetsUnread: Int = 0,
                             tilesUnread: Int = 0, params: JSONObject = JSONObject(),
                             generated: String, onDisk: (@Sendable (PhotoAsset) -> Bool)? = nil) -> Dossier
    {
        let disk = onDisk ?? Dossier.filesOn(library)
        let ids = claimed.union(shotsByRegion.keys).union(documents.keys).sorted()
        let regions = ids.map { rid in
            let shots = shotsByRegion[rid] ?? []
            return RegionEvidence(
                region: rid, name: names[rid] ?? "region \(rid)", claimed: claimed.contains(rid),
                shots: shots, exhibits: chooseExhibits(shots, limit: exhibits, onDisk: disk),
                visitWindows: visits[rid] ?? [], rules: rules, small: small.contains(rid),
                documents: (documents[rid] ?? []).sorted(by: codePointLess))
        }
        return Dossier(account: account, library: library, regions: regions, rules: rules,
                       generated: generated, params: params, assetsSeen: assetsSeen,
                       assetsUnplaced: assetsUnplaced, assetsUnread: assetsUnread,
                       tilesUnread: tilesUnread, onDisk: disk)
    }

    // MARK: Python's arithmetic

    /// `round(x, n)` for n of 2 or 3: to the nearest as the exact value says, a half to
    /// the even one, which is what printing with n decimals and reading back does.
    static func round(_ n: Int, _ x: Double) -> Double {
        guard x.isFinite else { return x }
        return Double(String(format: "%.\(n)f", x)) ?? x
    }

    /// `round(x)` of a float: a half to the even whole number.
    static func roundHalfEven(_ x: Double) -> Int { Int(x.rounded(.toNearestOrEven)) }

    /// Python's `<` between two strings: by code point.
    static func codePointLess(_ a: String, _ b: String) -> Bool {
        a.unicodeScalars.lexicographicallyPrecedes(b.unicodeScalars) { $0.value < $1.value }
    }

    /// Python's `sorted`, which keeps equals in the order given.
    static func stableSorted<T>(_ items: [T], by less: (T, T) -> Bool) -> [T] {
        items.enumerated().sorted { a, b in
            less(a.element, b.element) || (!less(b.element, a.element) && a.offset < b.offset)
        }.map(\.element)
    }

    struct CoordPair: Hashable {
        let a: Double, b: Double
        init(_ a: Double, _ b: Double) {
            // As a Python set: -0.0 and 0.0 are one key.
            self.a = a == 0 ? 0 : a
            self.b = b == 0 ? 0 : b
        }
    }
}

/// A dated visit's first and last day, as `evidence` compares photos with it. Not a
/// `ClosedRange`: a visit dated the wrong way round is a window too, one that holds no day,
/// so every photo day is outside it.
public struct VisitWindow: Sendable, Hashable {
    public let lowerBound: Day
    public let upperBound: Day
    public init(_ first: Day, _ last: Day) {
        lowerBound = first
        upperBound = last
    }
    public func contains(_ d: Day) -> Bool { lowerBound <= d && d <= upperBound }
}

/// `RegionEvidence`: everything the library says about one region.
public struct RegionEvidence: Sendable {
    public let region: Int
    public let name: String
    public let claimed: Bool
    public let shots: [EvidenceShot]
    public let exhibits: [EvidenceShot]
    /// The dated visits on the profile, as first and last day. Undated ones are left out
    /// before: they cannot disagree with anything.
    public let visitWindows: [VisitWindow]
    public let rules: EvidenceRules
    /// Measured against the polygon as too small to cross; never inferred from the photos.
    public let small: Bool
    /// What the owner filed by hand. Never graded.
    public let documents: [String]

    public init(region: Int, name: String, claimed: Bool, shots: [EvidenceShot] = [], exhibits: [EvidenceShot] = [],
                visitWindows: [VisitWindow] = [], rules: EvidenceRules = .standard,
                small: Bool = false, documents: [String] = []) {
        self.region = region
        self.name = name
        self.claimed = claimed
        self.shots = shots
        self.exhibits = exhibits
        self.visitWindows = visitWindows
        self.rules = rules
        self.small = small
        self.documents = documents
    }

    public var days: [Day] { Set(shots.map(\.date)).sorted() }
    public var spots: Int { Evidence.spots(shots) }
    public var smallSpots: Int { Evidence.smallRegionSpots(shots) }
    public var selfies: Int { shots.filter(\.asset.selfie).count }
    public var nearBoundary: Int { shots.filter(\.nearBoundary).count }
    public var spreadKm: Double { Evidence.diameterKm(shots) }

    /// The photos' own names for where they were taken, commonest first, then by name.
    public var places: [String] {
        var counts: [String: Int] = [:]
        for s in shots where !s.asset.place.isEmpty { counts[s.asset.place, default: 0] += 1 }
        return counts.sorted { a, b in
            a.value != b.value ? a.value > b.value : Evidence.codePointLess(a.key, b.key)
        }.map(\.key)
    }

    /// Hours between the first and the last photo, on a region seen in one day only.
    public var hours: Double { days.count == 1 ? Evidence.hoursSpanned(shots) : 0 }

    public var grade: EvidenceGrade { Evidence.grade(shots, rules, small: small) }

    /// Photo days inside none of the recorded visits.
    public var daysOutside: [Day] {
        guard !visitWindows.isEmpty, !shots.isEmpty else { return [] }
        return days.filter { d in !visitWindows.contains { $0.contains(d) } }
    }

    /// No photo day inside any recorded visit.
    public var datesDisagree: Bool {
        !shots.isEmpty && !visitWindows.isEmpty && daysOutside.count == days.count
    }
}

/// `Dossier`: the whole audit, one entry per region.
public struct Dossier: Sendable {
    public let account: Int
    public let library: String
    public let regions: [RegionEvidence]
    public let rules: EvidenceRules
    /// When it was made, as `isoformat(timespec="seconds")` on this device's clock.
    public let generated: String
    public let params: JSONObject
    public let assetsSeen: Int
    public let assetsUnplaced: Int
    /// Of those, the ones whose map tiles were not read: not open water.
    public let assetsUnread: Int
    /// Tiles that failed while measuring which regions are too small to cross.
    public let tilesUnread: Int
    /// Whether a photo's original is in the library on this disk.
    public let onDisk: @Sendable (PhotoAsset) -> Bool

    public init(account: Int, library: String, regions: [RegionEvidence], rules: EvidenceRules = .standard,
                generated: String, params: JSONObject = JSONObject(), assetsSeen: Int = 0,
                assetsUnplaced: Int = 0, assetsUnread: Int = 0, tilesUnread: Int = 0,
                onDisk: (@Sendable (PhotoAsset) -> Bool)? = nil) {
        self.account = account
        self.library = library
        self.regions = regions
        self.rules = rules
        self.generated = generated
        self.params = params
        self.assetsSeen = assetsSeen
        self.assetsUnplaced = assetsUnplaced
        self.assetsUnread = assetsUnread
        self.tilesUnread = tilesUnread
        self.onDisk = onDisk ?? Self.filesOn(library)
    }

    /// `PhotoAsset.on_disk(library)`: the original exists under `originals/`.
    public static func filesOn(_ library: String) -> @Sendable (PhotoAsset) -> Bool {
        { FileManager.default.fileExists(atPath: originalPath($0, library)) }
    }

    /// `PhotoAsset.original_path(library)`, as `str(Path(...))` writes it.
    public static func originalPath(_ asset: PhotoAsset, _ library: String) -> String {
        PosixPath.join(library, "originals", asset.directory, asset.filename)
    }

    public var claimed: [RegionEvidence] { regions.filter(\.claimed) }
    public var unclaimedWithEvidence: [RegionEvidence] { regions.filter { !$0.claimed && !$0.shots.isEmpty } }

    /// Claimed regions by grade.
    public func counts() -> [EvidenceGrade: Int] {
        var out = Dictionary(uniqueKeysWithValues: EvidenceGrade.allCases.map { ($0, 0) })
        for r in claimed { out[r.grade, default: 0] += 1 }
        return out
    }

    /// `projection`: two numbers for a draw of `sample`, and no verdict.
    public struct Projection: Sendable, Hashable {
        public let sample: Int, needed: Int, claimed: Int, provable: Int, excludedDateConflict: Int
        public let even: Int, weighted: Int
    }

    public func projection(sample: Int = 60, class1Needed: Int = 45) -> Projection {
        let claimed = self.claimed
        guard !claimed.isEmpty else {
            return Projection(sample: sample, needed: class1Needed, claimed: 0, provable: 0,
                              excludedDateConflict: 0, even: 0, weighted: 0)
        }
        let grades = claimed.map(\.grade)
        let disagree = claimed.map(\.datesDisagree)
        func serial(_ i: Int) -> Bool { grades[i] == .strong || grades[i] == .serial }
        func usable(_ i: Int) -> Bool { serial(i) && !disagree[i] }
        let conflicted = claimed.indices.filter { disagree[$0] && serial($0) }.count
        let provable = claimed.indices.filter(usable).count
        let ranked = Evidence.stableSorted(Array(claimed.indices)) { a, b in
            let (x, y) = (claimed[a], claimed[b])
            return x.shots.count != y.shots.count ? x.shots.count < y.shots.count
                : x.days.count < y.days.count
        }
        let lean = ranked.prefix(max(1, ranked.count / 2))
        return Projection(
            sample: sample, needed: class1Needed, claimed: claimed.count, provable: provable,
            excludedDateConflict: conflicted,
            even: Evidence.roundHalfEven(Double(sample * provable) / Double(claimed.count)),
            weighted: Evidence.roundHalfEven(
                Double(sample * lean.filter(usable).count) / Double(lean.count)))
    }

    /// The projection as `projection()` returns it, keys in Python's order.
    func projectionJSON() -> JSONValue {
        let p = projection()
        if claimed.isEmpty {
            return .object(JSONObject([
                ("sample", .int(p.sample)), ("needed", .int(p.needed)), ("even", .int(0)),
                ("weighted", .int(0)), ("provable", .int(0)), ("claimed", .int(0)),
                ("excluded_date_conflict", .int(0)),
            ]))
        }
        return .object(JSONObject([
            ("sample", .int(p.sample)), ("needed", .int(p.needed)), ("claimed", .int(p.claimed)),
            ("provable", .int(p.provable)), ("excluded_date_conflict", .int(p.excludedDateConflict)),
            ("even", .int(p.even)), ("weighted", .int(p.weighted)),
        ]))
    }

    /// The regions in the order the dossier lists them: by `name.lower()`.
    var byLowerName: [RegionEvidence] {
        Evidence.stableSorted(regions) { Evidence.codePointLess($0.name.lowercased(), $1.name.lowercased()) }
    }
}

extension PosixPath {
    /// `str(PurePosixPath(*parts))`: an absolute part starts the path again.
    static func join(_ parts: String...) -> String {
        var acc = ""
        for part in parts {
            acc = part.hasPrefix("/") || acc.isEmpty ? part : acc + "/" + part
        }
        return PosixPath(acc).text
    }
}
