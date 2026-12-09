import Foundation
import Testing
@testable import WanderModel
@testable import WanderReview

// Phase 3's conformance suite (docs/swift-rebuild.md, section 7.2): what
// `tests/conformance_review.py` recorded, run through WanderReview.

/// `datetime.isoformat()` of a datetime with no zone, as the recorder wrote it.
func moment(_ v: JSONValue?) -> Moment? {
    guard let s = text(v) else { return nil }
    let parts = s.split(separator: "T")
    guard parts.count == 2, let day = try? Day.fromisoformat(JSONString(String(parts[0]))) else { return nil }
    let clock = parts[1].split(separator: ".")
    let hms = clock[0].split(separator: ":").compactMap { Int($0) }
    guard hms.count == 3 else { return nil }
    var micro = 0
    if clock.count == 2 {
        let digits = String(clock[1]) + String(repeating: "0", count: 6 - clock[1].count)
        micro = Int(digits) ?? 0
    }
    return Moment(day, hour: hms[0], minute: hms[1], second: hms[2], microsecond: micro)
}

func fixes(_ v: JSONValue?) -> [Fix] {
    array(v).map { row in
        let r = array(row)
        return Fix(lat: number(r[0])!, lon: number(r[1])!,
                   day: try! Day.fromisoformat(JSONString(text(r[2])!)), at: moment(r[3]))
    }
}

/// Text is compared as written and whole numbers as such; a float exactly on Linux, where
/// the C library is the one Python ran on, and to a part in a million million elsewhere.
func sameValue(_ got: JSONValue, _ want: JSONValue) -> Bool {
    #if os(Linux)
    let exact = true
    #else
    let exact = false
    #endif
    return sameJSON(got, want, exact: exact)
}

@Test func reviewFunctionsAnswerAsPythonDoes() throws {
    var m = Mismatches("review_fn")
    var seen: [String: Int] = [:]
    for row in try rows("review_fn") {
        let input = obj(row["in"]), out = obj(row["out"])
        let fn = text(input["fn"]) ?? ""
        seen[fn, default: 0] += 1
        guard let want = out["value"] else {
            m.check(false, "\(fn): Python raised \(text(out["error"]) ?? "?"), and no input "
                + "that makes it raise is meant to be recorded")
            continue
        }
        let got: JSONValue
        switch fn {
        case "grade":
            let a = obj(input["args"])
            let v = Grade.grade(fixes(a["fixes"]), fastKmh: number(a["fast_kmh"])!,
                                loneDayPoints: int(a["lone_day_points"])!,
                                loneDayHours: number(a["lone_day_hours"])!)
            got = .object(JSONObject([
                ("ok", .bool(v.ok)), ("reason", str(v.reason)), ("days", .int(v.days)),
                ("points", .int(v.points)), ("span_hours", .double(v.spanHours)),
                ("fast_legs", .int(v.fastLegs)), ("timed_legs", .int(v.timedLegs)),
                ("repeated", .int(v.repeated)),
            ]))
        case "looks_airborne":
            let a = obj(input["args"])
            let (fast, legs) = Grade.looksAirborne(fixes(a["fixes"]), fastKmh: number(a["fast_kmh"])!)
            got = .array([.int(fast), .int(legs)])
        case "km":
            let a = array(input["args"]).map { array($0).map { number($0)! } }
            got = .double(Grade.km((a[0][0], a[0][1]), (a[1][0], a[1][1])))
        case "decimals":
            got = .int(Grade.decimals(number(array(input["args"])[0])!))
        case "zone_fits":
            let a = array(input["args"])
            got = .bool(PhotoClock.zoneFits(int(a[0]), lon: number(a[1])!))
        case "origin_of":
            let a = array(input["args"])
            // `captured is True or captured == 1`
            let captured = a[1] == .bool(true) || a[1] == .int(1)
            got = str(Origin.of(importer: text(a[0]), captured: captured).rawValue)
        default:
            m.check(false, "a function the Swift suite does not know: \(fn)")
            continue
        }
        m.check(sameValue(got, want), "\(fn) \(Py.r(input["args"] ?? .null)): \(Py.r(got)) vs \(Py.r(want))")
    }
    m.report()
    for fn in ["grade", "looks_airborne", "km", "decimals", "zone_fits", "origin_of"] {
        #expect(seen[fn, default: 0] > 0, "no fixture of \(fn)")
    }
}
