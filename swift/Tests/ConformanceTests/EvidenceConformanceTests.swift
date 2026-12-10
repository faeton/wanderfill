import Foundation
import Testing
@testable import WanderModel
@testable import WanderReview

// `evidence` fixtures: `wanderfill/evidence.py` replayed through WanderReview. A photo's
// original is on the disk exactly when the recorder said so.

private func shots(_ v: JSONValue?) -> [EvidenceShot] {
    array(v).map { row in
        let r = obj(row)
        let asset = PhotoAsset(
            id: text(r["uuid"])!, taken: moment(r["taken"])!, takenUTC: nil, zone: nil,
            lat: number(r["lat"])!, lon: number(r["lon"])!, origin: .unknown,
            originalName: text(r["original_name"])!, place: text(r["place"])!,
            selfie: r["selfie"] == .bool(true), favorite: r["favorite"] == .bool(true),
            video: r["video"] == .bool(true), directory: text(r["directory"])!,
            filename: text(r["filename"])!)
        return EvidenceShot(asset, region: int(r["region"])!, nearBoundary: r["near_boundary"] == .bool(true),
                    distanceDeg: number(r["distance_deg"])!)
    }
}

private func rules(_ v: JSONValue?) -> EvidenceRules {
    let r = obj(v)
    return EvidenceRules(shots: int(r["shots"])!, days: int(r["days"])!, spreadKm: number(r["spread_km"])!,
                         spots: int(r["spots"])!, singleDayHours: number(r["single_day_hours"])!,
                         smallSpots: int(r["small_spots"])!)
}

private func onDisk(_ v: JSONValue?) -> @Sendable (PhotoAsset) -> Bool {
    let ids = Set(array(v).compactMap { text($0) })
    return { ids.contains($0.id) }
}

private func dossier(_ v: JSONValue?) -> Dossier {
    let d = obj(v)
    let regions = array(d["regions"]).map { row -> RegionEvidence in
        let r = obj(row)
        let all = shots(r["shots"])
        let byID = Dictionary(all.map { ($0.asset.id, $0) }, uniquingKeysWith: { a, _ in a })
        return RegionEvidence(
            region: int(r["region"])!, name: text(r["name"])!, claimed: r["claimed"] == .bool(true),
            shots: all, exhibits: array(r["exhibits"]).map { byID[text($0)!]! },
            visitWindows: array(r["visit_windows"]).map { w in
                let a = array(w)
                return VisitWindow(try! Day.fromisoformat(JSONString(text(a[0])!)), try! Day.fromisoformat(JSONString(text(a[1])!)))
            },
            rules: rules(r["rules"]), small: r["small"] == .bool(true),
            documents: array(r["documents"]).map { text($0)! })
    }
    return Dossier(account: int(d["account"])!, library: text(d["library"])!, regions: regions,
                   rules: rules(d["rules"]), generated: text(d["generated"])!, params: obj(d["params"]),
                   assetsSeen: int(d["assets_seen"])!, assetsUnplaced: int(d["assets_unplaced"])!,
                   assetsUnread: int(d["assets_unread"])!, tilesUnread: int(d["tiles_unread"])!,
                   onDisk: onDisk(d["on_disk"]))
}

func written(_ v: JSONValue) -> String {
    String(decoding: (try? JSONWriter.encode(v, JSONDialect(indent: 1, ensureASCII: false))) ?? [], as: UTF8.self)
}

@Test func evidenceIsGradedAndWrittenAsPythonDoes() throws {
    var m = Mismatches("evidence")
    var seen: [String: Int] = [:]
    for row in try rows("evidence") {
        let input = obj(row["in"]), out = obj(row["out"])
        let fn = text(input["fn"]) ?? ""
        seen[fn, default: 0] += 1
        guard let want = out["value"] else {
            m.check(false, "\(fn): Python raised \(text(out["error"]) ?? "?")")
            continue
        }
        let got: JSONValue
        switch fn {
        case "grade":
            got = str(Evidence.grade(shots(input["shots"]), rules(input["rules"]),
                                     small: input["small"] == .bool(true)).rawValue)
        case "diameter_km":
            got = .double(Evidence.diameterKm(shots(input["shots"]), cap: int(input["cap"])!))
        case "choose_exhibits":
            let disk = array(input["on_disk"]).isEmpty ? nil : onDisk(input["on_disk"])
            got = .array(Evidence.chooseExhibits(shots(input["shots"]), limit: int(input["limit"])!,
                                                 onDisk: disk).map { str($0.asset.id) })
        case "markdown":
            got = str(dossier(input["dossier"]).markdown())
        case "json":
            // Key order and number types too: the file as `json.dumps(indent=1)` writes it.
            let mine = dossier(input["dossier"]).json()
            m.check(written(mine) == written(want), "json:\n\(written(mine))\nvs\n\(written(want))")
            continue
        case "applescript":
            got = str(dossier(input["dossier"]).appleScript(destination: text(input["destination"])!))
        default:
            m.check(false, "a function the Swift suite does not know: \(fn)")
            continue
        }
        m.check(sameValue(got, want), "\(fn):\n\(text(got) ?? Py.r(got))\nvs\n\(text(want) ?? Py.r(want))")
    }
    m.report()
    for fn in ["grade", "diameter_km", "choose_exhibits", "markdown", "json", "applescript"] {
        #expect(seen[fn, default: 0] > 0, "no fixture of \(fn)")
    }
}
