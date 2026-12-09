import WanderModel

/// Every request the read path can send, as a closed list (docs/swift-rebuild.md,
/// section 5.5). There is no way to post an action that is not a case here, so nothing in
/// this module can send a write: the write endpoints are another type in another module.
///
/// The fields are in the order the Python client sends them (`api/client.py`).
enum ReadEndpoint: Sendable, Equatable {
    case status
    case statusQuick
    case settings
    case profile(Int)
    case regionsList
    case megaregions
    case slowApp
    case visitedRegionIDs
    case visitedDareIDs
    case visitedCountryIDs
    /// `quickEnter/get-regions {megaregion}`: region summaries, and the TCC rows beside them.
    case regionsOfMega(Int)
    case visitsToRegion(Int)
    /// The geocoder. `share=0` is part of the case and not a parameter: without it the
    /// server publishes the coordinate as the owner's live location (AGENTS.md section 4).
    case regionAt(lat: Double, lon: Double)
    case kye
    case tripsForYear(Int)
    case trip(Int)
    case seriesList
    /// Every series' ticked count for the account, in one answer (the site's Series page).
    case seriesTickCounts
    /// The legacy surface: `/ajax/V2/`, where the token goes in the body.
    case seriesSingle(Int, lang: String)

    enum Surface: Sendable { case webapi, ajax }

    var surface: Surface {
        if case .seriesSingle = self { return .ajax }
        return .webapi
    }

    /// The action of the modern API, or the path of the legacy one.
    var action: String {
        switch self {
        case .status: return "user/status"
        case .statusQuick: return "user/status-quick"
        case .settings: return "user/get-settings"
        case .profile: return "profile/get-profile-data"
        case .regionsList: return "regions/get-regions-list-2"
        case .megaregions: return "regions/get-megaregions"
        case .slowApp: return "slow/get-slow-app"
        case .visitedRegionIDs: return "maps/get-visited-regions-ids-simple"
        case .visitedDareIDs: return "maps/get-visited-dare-ids-simple"
        case .visitedCountryIDs: return "maps/get-visited-countries-ids-simple"
        case .regionsOfMega: return "quickEnter/get-regions"
        case .visitsToRegion: return "quickEnter/get-visits-to-region"
        case .regionAt: return "location/get-region"
        case .kye: return "kye/get-kye"
        case .tripsForYear: return "trips/get-trips-for-year-app"
        case .trip: return "trips/get-trip"
        case .seriesList: return "series/get-list"
        case .seriesTickCounts: return "series/get-series-with-group"
        case .seriesSingle: return "V2/"
        }
    }

    var fields: [(String, FormValue)] {
        switch self {
        case .profile(let id): return [("profile_id", .int(id))]
        case .regionsOfMega(let mega): return [("megaregion", .int(mega))]
        case .visitsToRegion(let region): return [("region", .int(region))]
        case let .regionAt(lat, lon):
            return [("lat", .double(lat)), ("lng", .double(lon)), ("share", .int(0))]
        case .tripsForYear(let year): return [("year", .int(year))]
        case .trip(let id): return [("trip_id", .int(id))]
        // What the page sends for its "All series" group: every series, 76 on 2026-12-09.
        case .seriesTickCounts: return [("group", .text("all"))]
        case let .seriesSingle(id, lang):
            return [("action", .text("getData")), ("type", .text("seriesSingle")),
                    ("id", .int(id)), ("lang", .text(lang))]
        default: return []
        }
    }

    /// The body, without the token (which the legacy surface adds last).
    var body: String { Form.encode(fields) }
}

/// A form field's value, written as Python's `str()` writes it.
enum FormValue: Sendable, Equatable {
    case int(Int)
    case double(Double)
    case text(String)

    var text: String {
        switch self {
        case .int(let n): return String(n)
        case .double(let d): return PythonFloat.repr(d)
        case .text(let s): return s
        }
    }
}

/// `urllib.parse.urlencode`: each name and value through `quote_plus`.
enum Form {
    static func encode(_ fields: [(String, FormValue)]) -> String {
        fields.map { quotePlus($0.0) + "=" + quotePlus($0.1.text) }.joined(separator: "&")
    }

    /// Letters, digits and `_.-~` as they are, a space as `+`, every other byte of the
    /// UTF-8 as `%XX` in capitals.
    static func quotePlus(_ s: String) -> String {
        var out = ""
        for b in s.utf8 {
            switch b {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x5F, 0x2E, 0x2D, 0x7E:
                out.unicodeScalars.append(Unicode.Scalar(b))
            case 0x20: out += "+"
            default:
                let h = String(b, radix: 16, uppercase: true)
                out += "%" + (h.count == 1 ? "0" + h : h)
            }
        }
        return out
    }
}
