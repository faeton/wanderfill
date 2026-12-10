import Foundation
import WanderModel

// The three files `wanderfill evidence` writes, as `render_markdown`, `render_json` and
// `render_applescript` write them.

extension Dossier {
    /// `render_markdown`: the dossier a person reads, and searches when the sample arrives.
    public func markdown() -> String {
        let counts = counts()
        let p = projection()
        let claimed = self.claimed
        var lines: [String] = []
        func add(_ s: String = "") { lines.append(s) }
        func n(_ count: Int, _ noun: String) -> String { count == 1 ? "\(count) \(noun)" : "\(count) \(noun)s" }

        add("# Evidence dossier")
        add()
        add("NomadMania account **\(account)** · generated \(generated)")
        add("Library `\(library)`")
        add("\(grouped(assetsSeen)) photos read, \(grouped(assetsUnplaced - assetsUnread)) in no region "
            + "(flights, open water, bad fixes)")
        if assetsUnread != 0 {
            add()
            add("**\(n(assetsUnread, "photo")) could not be placed: the map tiles were not read.** "
                + "Every grade and count below is without them. Re-running (without `--no-resolve`) "
                + "retries them.")
        }
        add()
        add("## Where you stand")
        add()
        add("| grade | claimed regions | meaning |")
        add("|---|---:|---|")
        for g in EvidenceGrade.allCases {
            add("| \(g.rawValue) | \(counts[g] ?? 0) | \(g.meaning) |")
        }
        add()
        add("Of **\(claimed.count)** claimed regions, **\((counts[.strong] ?? 0) + (counts[.serial] ?? 0))** "
            + "can put serial photos in front of a verifier out of this library alone. Whether any "
            + "given set *passes* is their call, not this file's: `strong` means a front-camera "
            + "photo is in the set, not that a landmark is in the frame.")
        add()
        add("Attribution is done at about a hundred metres' resolution, so a photo taken within "
            + "roughly that distance of a border may be counted on the wrong side of it. Photos that "
            + "fell outside every polygon are marked and never counted toward a grade.")
        add()
        add("### If they drew \(p.sample) regions tomorrow")
        add()
        add("| draw | photo-backed answers |")
        add("|---|---:|")
        add("| even — every claimed region equally likely | **\(p.even)** of \(p.sample) |")
        add("| leaning hard — drawn from your thinnest half | **\(p.weighted)** of \(p.sample) |")
        add()
        add("They ask for \(p.needed) Class 1. **Neither number is a verdict, and this file does not "
            + "offer one.** A serial photo set is evidence you can hand over; whether it is accepted "
            + "turns on landmarks and faces, which is the committee's call. The second row exists "
            + "because their sample \"always includes some of the most difficult countries on the "
            + "planet\" — and difficult places are where photo libraries are thinnest. Treat the gap "
            + "between the rows as the size of your exposure.")
        if p.excludedDateConflict != 0 {
            add()
            add("\(n(p.excludedDateConflict, "region")) with serial photos counted toward neither "
                + "number: their photos contradict the dates on the profile, and a photo set that "
                + "argues with your own record is not an answer. They are listed below.")
        }
        add()
        add("Photo evidence is only half of it. Hotel bills in your name, ATM withdrawals with a "
            + "location and date, and dated diary entries are all Class 1 and none of them are in a "
            + "photo library. The regions listed as `none` and `thin` below are exactly where "
            + "digging those out pays.")
        add()

        let total = claimed.filter(\.datesDisagree)
        let partial = claimed.filter { !$0.daysOutside.isEmpty && !$0.datesDisagree }
        if !total.isEmpty || !partial.isEmpty {
            add("## Dates that disagree with the photos")
            add()
            add("**Total** means every photo day in that region falls outside every visit on your "
                + "profile: the visit is dated wrong, or those photos are from a trip that was never "
                + "recorded. That is the one a committee would ask about, so it is listed in full.")
            add()
            if !total.isEmpty {
                add("| region | visit dates on file | photo dates |")
                add("|---|---|---|")
                for r in Evidence.stableSorted(total, by: { Evidence.codePointLess($0.name, $1.name) }) {
                    let windows = r.visitWindows.prefix(3).map { "\($0.lowerBound)→\($0.upperBound)" }
                        .joined(separator: ", ")
                    let d = r.days
                    add("| \(r.name) (\(r.region)) | \(windows) | \(d[0]) → \(d[d.count - 1]) |")
                }
                add()
            } else {
                add("No region's photos contradict its recorded dates outright.")
                add()
            }
            if !partial.isEmpty {
                add("A further **\(partial.count)** regions have *some* photo days outside their "
                    + "recorded visits — almost always a later return trip that was never entered "
                    + "rather than a wrong date. Those are material for the importer, not for a "
                    + "verification, and the full list with the exact days is in `evidence.json` "
                    + "under `days_outside_visits`. The ten with the most unrecorded days:")
                add()
                add("| region | photo days outside a visit |")
                add("|---|---:|")
                let ranked = Evidence.stableSorted(partial) { a, b in
                    a.daysOutside.count != b.daysOutside.count ? a.daysOutside.count > b.daysOutside.count
                        : Evidence.codePointLess(a.name, b.name)
                }
                for r in ranked.prefix(10) {
                    add("| \(r.name) (\(r.region)) | \(r.daysOutside.count) of \(r.days.count) |")
                }
                add()
            }
            add("Either way, changing a visit is a write. It goes through a plan, not through this file.")
            add()
        }

        let nothing = claimed.filter { $0.grade == .none }
        if !nothing.isEmpty {
            add("## Claimed, with nothing in this library")
            add()
            add("\(nothing.count) regions. This is the list to attack first: find the boarding pass, "
                + "the hotel bill, the other camera, the friend who was there — or, if the memory "
                + "does not survive contact with the evidence, take the region off the profile "
                + "yourself. Doing that voluntarily is a different conversation from having it done "
                + "for you.")
            add()
            if assetsUnread != 0 {
                add("Not yet, though: \(n(assetsUnread, "photo")) could not be read in this run, and "
                    + "these regions' photos may be among them.")
                add()
            }
            for r in nothing {
                let filed = r.documents.isEmpty ? "" : " — \(n(r.documents.count, "document")) filed"
                add("- \(r.name) (\(r.region))\(filed)")
            }
            add()
        }

        let thin = claimed.filter { $0.grade == .thin }
        if !thin.isEmpty {
            add("## Claimed, thin")
            add()
            add("Photos exist, but not the kind that answers a verification on its own. Usually one "
                + "of these is a photo stop on a drive, and the fix is a bill or a stamp rather than "
                + "another photo.")
            add()
            add("| region | photos | days | spots | spread km | hours | why it is thin |")
            add("|---|---:|---:|---:|---:|---:|---|")
            let ordered = Evidence.stableSorted(thin) { a, b in
                a.shots.count != b.shots.count ? a.shots.count < b.shots.count
                    : Evidence.codePointLess(a.name, b.name)
            }
            for r in ordered {
                var why: [String] = []
                if r.shots.count < rules.shots {
                    why.append("too few photos")
                } else if r.spreadKm < rules.spreadKm {
                    why.append(r.smallSpots < rules.smallSpots ? "one spot"
                        : "too small to cross, and only one day")
                } else if r.days.count < rules.days {
                    why.append(r.spots < rules.spots ? "one day, barely moved"
                        : "one day, only \(fixed(r.hours, 1))h — reads as transit")
                }
                let hours = r.days.count == 1 ? fixed(r.hours, 1) : "—"
                add("| \(r.name) (\(r.region)) | \(r.shots.count) | \(r.days.count) | \(r.spots) | "
                    + "\(fixed(r.spreadKm, 1)) | \(hours) | \(why.joined(separator: ", ")) |")
            }
            add()
        }

        let unclaimed = unclaimedWithEvidence
        if !unclaimed.isEmpty {
            add("## Photographed but not claimed")
            add()
            add("The audit runs both ways. These regions have photos in them and no visit on your "
                + "profile. Do not click them off this table — resolve them through the importer, "
                + "which checks the polygon against the live catalogue rather than against a dossier.")
            add()
            add("| region | photos | days | first | last |")
            add("|---|---:|---:|---|---|")
            for r in Evidence.stableSorted(unclaimed, by: { $0.shots.count > $1.shots.count }) {
                let d = r.days
                add("| \(r.name) (\(r.region)) | \(r.shots.count) | \(d.count) | \(d[0]) | \(d[d.count - 1]) |")
            }
            add()
        }

        add("## Region by region")
        add()
        add("Search this section by name when a verification request arrives. Each exhibit list is "
            + "chosen for spread — different days, different places inside the region — because "
            + "that is what *serial photos within the region* means.")
        add()
        for r in byLowerName where !(r.shots.isEmpty && r.documents.isEmpty) {
            let d = r.days
            var head = "### \(r.name) (\(r.region)) — \(r.grade.rawValue)"
            if !r.claimed { head += " · NOT ON PROFILE" }
            add(head)
            add()
            if !r.documents.isEmpty {
                add("Filed by hand — usually the stronger evidence of the two:")
                add()
                for doc in r.documents { add("- `\(doc)`") }
                add()
            }
            if r.shots.isEmpty { continue }
            add("\(n(r.shots.count, "photo")) · \(n(d.count, "day")) · \(n(r.spots, "spot")) · "
                + "\(d[0]) → \(d[d.count - 1]) · \(fixed(r.spreadKm, 1)) km across · \(n(r.selfies, "selfie"))"
                + (r.nearBoundary != 0 ? " · \(r.nearBoundary) near a border" : ""))
            let places = r.places
            if !places.isEmpty {
                add()
                add("Places: \(places.prefix(6).joined(separator: ", "))")
            }
            add()
            for s in r.exhibits { add("- \(exhibitLine(s))") }
            add()
        }

        add("## The thresholds this was graded with")
        add()
        add("These are judgement calls about how *you* travel, not facts about evidence. If a region "
            + "you know well came out `thin`, the numbers are probably wrong for you rather than the "
            + "memory being wrong — change them and run it again.")
        add()
        add("| setting | value | flag |")
        add("|---|---:|---|")
        for (label, value, flag) in [
            ("photos in the region", "\(rules.shots)", "--min-shots"),
            ("days, for the plain route", "\(rules.days)", "--min-days"),
            ("km between the furthest two", general(rules.spreadKm), "--min-spread-km"),
            ("spots, for a single-day visit", "\(rules.spots)", "--min-spots"),
            ("hours spanned, single day", general(rules.singleDayHours), "--min-hours"),
            ("spots, region too small to cross", "\(rules.smallSpots)", "--min-small-spots"),
        ] {
            add("| \(label) | \(value) | `\(flag)` |")
        }
        add()
        let tiny = regions.filter(\.small)
        if !tiny.isEmpty {
            add("Measured against the polygons, "
                + Evidence.stableSorted(tiny, by: { Evidence.codePointLess($0.name, $1.name) })
                    .map { "\($0.name) (\($0.region))" }.joined(separator: ", ")
                + " are too small to cross and were graded on the two-spot rule instead.")
        }
        if tilesUnread != 0 {
            add("The two-spot exemption was not granted\(tiny.isEmpty ? "" : " to any other") because "
                + "\(n(tilesUnread, "map tile")) could not be read. A region there may be small enough "
                + "for it. Re-running retries them.")
        } else if tiny.isEmpty {
            add("No region here was small enough to need the two-spot exemption. That rule exists "
                + "for the Vaticans and Monacos; it is granted by measuring the region, never by "
                + "noticing that the photos are clustered — two days in one hotel looks identical in "
                + "the data.")
        }
        add()
        return lines.joined(separator: "\n") + "\n"
    }

    /// `_exhibit_line`
    func exhibitLine(_ s: EvidenceShot) -> String {
        var bits = ["`\(s.asset.originalName)`", "\(s.date)",
                    "\(fixed(s.asset.lat, 4)),\(fixed(s.asset.lon, 4))"]
        if !s.asset.place.isEmpty { bits.append(s.asset.place) }
        if s.asset.selfie { bits.append("**front camera**") }
        if s.asset.video { bits.append("video") }
        if s.nearBoundary { bits.append("⚠ OUTSIDE every polygon, nearest by \(fixed(s.distanceDeg, 3))°") }
        bits.append(onDisk(s.asset) ? "on disk" : "in iCloud — needs export")
        return bits.joined(separator: " · ") + "  \n  `\(s.asset.id)`"
    }

    /// `render_json`: the same dossier for machines, stable enough to diff.
    public func json() -> JSONValue {
        let counts = counts()
        func iso(_ d: Day) -> JSONValue { .string(JSONString("\(d)")) }
        func str(_ s: String) -> JSONValue { .string(JSONString(s)) }
        let regionRows: [JSONValue] = byLowerName.map { r in
            let days = r.days
            let exhibits: [JSONValue] = r.exhibits.map { s in
                .object(JSONObject([
                    ("uuid", str(s.asset.id)), ("applescript_id", str("\(s.asset.id)/L0/001")),
                    ("name", str(s.asset.originalName)), ("taken", str("\(s.asset.taken)")),
                    ("lat", .double(s.asset.lat)), ("lon", .double(s.asset.lon)),
                    ("place", str(s.asset.place)), ("selfie", .bool(s.asset.selfie)),
                    ("video", .bool(s.asset.video)), ("near_boundary", .bool(s.nearBoundary)),
                    ("on_disk", .bool(onDisk(s.asset))),
                    ("path", str(Dossier.originalPath(s.asset, library))),
                ]))
            }
            return .object(JSONObject([
                ("region", .int(r.region)), ("name", str(r.name)), ("claimed", .bool(r.claimed)),
                ("grade", str(r.grade.rawValue)), ("photos", .int(r.shots.count)),
                ("days", .int(days.count)),
                ("first", r.shots.isEmpty ? .null : iso(days[0])),
                ("last", r.shots.isEmpty ? .null : iso(days[days.count - 1])),
                ("spread_km", .double(Evidence.round(3, r.spreadKm))), ("spots", .int(r.spots)),
                ("hours_single_day", .double(Evidence.round(2, r.hours))),
                ("selfies", .int(r.selfies)), ("near_boundary", .int(r.nearBoundary)),
                ("places", .array(r.places.prefix(6).map(str))),
                ("documents", .array(r.documents.map(str))),
                ("dates_disagree", .bool(r.datesDisagree)),
                ("days_outside_visits", .array(r.daysOutside.map(iso))),
                ("visit_windows", .array(r.visitWindows.map { .array([iso($0.lowerBound), iso($0.upperBound)]) })),
                ("exhibits", .array(exhibits)),
            ]))
        }
        return .object(JSONObject([
            ("tool", str("wanderfill evidence")), ("generated", str(generated)),
            ("account", .int(account)), ("library", str(library)), ("params", .object(params)),
            ("rules", rules.asJSON), ("projection", projectionJSON()),
            ("assets_seen", .int(assetsSeen)), ("assets_unplaced", .int(assetsUnplaced)),
            ("assets_unread", .int(assetsUnread)), ("tiles_unread", .int(tilesUnread)),
            ("counts", .object(JSONObject(EvidenceGrade.allCases.map { ($0.rawValue, .int(counts[$0] ?? 0)) }))),
            ("regions", .array(regionRows)),
        ]))
    }

    /// `render_applescript`: a script that has Photos export the exhibits not on this disk,
    /// downloading them from iCloud. The id is `<UUID>/L0/001`; a bare UUID fails with -1728.
    public func appleScript(destination: String) -> String {
        var order: [String] = []
        var byFolder: [String: [String]] = [:]
        for r in byLowerName where !r.exhibits.isEmpty {
            let folder = String(format: "%04d", r.region) + "-" + Evidence.slug(r.name)
            for s in r.exhibits where !onDisk(s.asset) {
                if byFolder[folder] == nil { order.append(folder) }
                byFolder[folder, default: []].append("\(s.asset.id)/L0/001")
            }
        }
        var lines = [
            "-- Exports the dossier's exhibits out of Photos, downloading from",
            "-- iCloud as needed. Generated by wanderfill evidence; safe to re-run.",
            "-- Photos must be running and will ask for permission the first time.",
            "set destRoot to \"\(destination)\"",
            "do shell script \"mkdir -p \" & quoted form of destRoot",
            "",
        ]
        for folder in order {
            let joined = byFolder[folder]!.map { "\"\($0)\"" }.joined(separator: ", ")
            lines += [
                "set folderPath to destRoot & \"/\(folder)\"",
                "do shell script \"mkdir -p \" & quoted form of folderPath",
                "set theIds to {\(joined)}",
                "tell application \"Photos\"",
                "  set theItems to {}",
                "  repeat with anId in theIds",
                "    try",
                "      set end of theItems to media item id anId",
                "    end try",
                "  end repeat",
                "  if theItems is not {} then",
                "    export theItems to (POSIX file folderPath) with using originals",
                "  end if",
                "end tell",
                "",
            ]
        }
        if order.isEmpty { lines.append("-- Nothing to do: every exhibit is already on this disk.") }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// `f"{x:.Nf}"`
func fixed(_ x: Double, _ places: Int) -> String {
    if x.isNaN { return "nan" }
    if x.isInfinite { return x > 0 ? "inf" : "-inf" }
    return String(format: "%.\(places)f", x)
}

/// `f"{x:g}"`
func general(_ x: Double) -> String {
    if x.isNaN { return "nan" }
    if x.isInfinite { return x > 0 ? "inf" : "-inf" }
    return String(format: "%g", x)
}

/// `f"{n:,}"`
func grouped(_ n: Int) -> String {
    let digits = String(n.magnitude)
    var out = ""
    for (i, c) in digits.enumerated() {
        if i > 0, (digits.count - i) % 3 == 0 { out.append(",") }
        out.append(c)
    }
    return (n < 0 ? "-" : "") + out
}
