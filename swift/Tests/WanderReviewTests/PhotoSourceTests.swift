import Foundation
import Testing
import WanderModel
import WanderReview

// The source types as an adapter in `apple/` sees them: only what is `public`. A source
// that answers from memory is written here to show that one can be.

private struct MemorySource: PhotoSource {
    var photos: [PhotoAsset]
    var tells = OriginResolution.full
    var denied = false

    func describe() async throws(PhotoSourceError) -> SourceDescription {
        if denied { throw PhotoSourceError(.accessDenied, "Full Disk Access is not granted") }
        let days = photos.map(\.date).sorted()
        return SourceDescription(
            name: "photos in memory",
            coverage: Coverage(spans: days.isEmpty ? [] : [days.first!...days.last!]),
            tellsOrigin: tells, localClock: .recorded, excludesReceived: true,
            excludesScreenshots: true, writeEligible: tells != .none)
    }

    private func kept(_ window: PhotoWindow, _ origins: Set<Origin>?) throws(PhotoSourceError) -> [PhotoAsset] {
        if denied { throw PhotoSourceError(.accessDenied, "Full Disk Access is not granted") }
        let names = try Self.checked(origins, tells: tells)
        return photos.filter { window.contains($0.date) && (names?.contains($0.origin) ?? true) }
            .sorted { $0.taken < $1.taken }
    }

    func points(in window: PhotoWindow, origins: Set<Origin>?) async throws(PhotoSourceError) -> [PhotoPoint] {
        PhotoPoint.aggregate(try kept(window, origins))
    }

    func assets(in window: PhotoWindow, origins: Set<Origin>?) async throws(PhotoSourceError) -> [PhotoAsset] {
        try kept(window, origins)
    }

    func withoutLocation(in window: PhotoWindow, origins: Set<Origin>?)
        async throws(PhotoSourceError) -> [DatedPhoto] { [] }
}

/// 2024-03-29 22:30 UTC is the morning of the 30th at UTC+11.
private let sydney = PhotoAsset(id: "A", utcSeconds: 1_711_751_400, zone: 39600, lat: -33.8568,
                                lon: 151.2153, importer: "com.apple.camera", captured: false)
private let airdropped = PhotoAsset(id: "B", utcSeconds: 1_711_755_000, zone: 39600, lat: -33.8571,
                                    lon: 151.2149, importer: "com.apple.sharingd", captured: true)
private let old = PhotoAsset(id: "C", utcSeconds: 1_577_934_245.5, zone: nil, lat: 0.0,
                             lon: 37.07, importer: "", captured: true, camera: "iPhone 11 Pro")

@Test func aPhotoIsDatedByTheClockWhereItWasTaken() {
    #expect(sydney.date == Day(2024, 3, 30), "not the 29th, which is UTC's day")
    #expect(sydney.taken.description == "2024-03-30T09:30:00")
    #expect(sydney.takenUTC?.description == "2024-03-29T22:30:00")
    #expect(sydney.takenUTC!.seconds(since: sydney.taken) == -39600)
    #expect(sydney.clock == .recorded && sydney.clockFits)
    #expect(old.clock == .none && !old.clockFits, "a clock that was not recorded dates nothing")
    #expect(old.taken == old.takenUTC, "with no zone the time is UTC, which is nobody's clock")
    #expect(old.taken.description == "2020-01-02T03:04:05.500000")
}

@Test func theOriginIsTheImportersAndOnlyThenTheCaptureSources() {
    #expect(sydney.origin == .ownCamera && !sydney.byCaptureSource)
    #expect(airdropped.origin == .airdrop && !airdropped.byCaptureSource, "a bundle id always wins")
    #expect(old.origin == .ownCamera && old.byCaptureSource && old.importer == nil)
    #expect(Origin.of(importer: nil) == .unknown, "nothing says: never the owner's by default")
    #expect(Origin.of(importer: "com.facebook.stellaapp") == .glasses)
    #expect(Origin.of(importer: "ph.telegra.Telegraph", captured: true) == .other)
    #expect(Origin.python.map(\.rawValue) == ["own-camera", "glasses", "airdrop", "other", "unknown"])
    #expect(!Origin.python.contains(.addedWhenTaken) && Origin.established.contains(.addedWhenTaken))
    #expect(Origin.cameras == [.ownCamera, .glasses] && !Origin.established.contains(.glasses))
    #expect(byCaptureSource([sydney, airdropped, old]) == [2020: ["iPhone 11 Pro": 1]])
}

@Test func aMomentRoundsAFloatOfSecondsAsPythonDoes() {
    // datetime.fromtimestamp(x, timezone.utc): a half goes to the even microsecond.
    #expect(Moment(unixSeconds: 0.0000005).micros == 0)
    #expect(Moment(unixSeconds: 0.0000015).micros == 2)
    #expect(Moment(unixSeconds: 0.0000025).micros == 2)
    #expect(Moment(unixSeconds: 1.9999996).micros == 2_000_000, "carried into the second")
    #expect(Moment(unixSeconds: -0.0000004).micros == 0)
    #expect(Moment(unixSeconds: -1.5).micros == -1_500_000)
    #expect(Moment(unixSeconds: -1.5).description == "1969-12-31T23:59:58.500000")
    #expect(Moment(unixSeconds: -86400).day == Day(1969, 12, 31))
    #expect(Moment(Day(2024, 2, 29), hour: 23, minute: 59, second: 59).adding(seconds: 1).day == Day(2024, 3, 1))
    #expect(Moment(Day(1970, 1, 1)).micros == 0 && Day(daysSince1970: 0) == Day(1970, 1, 1))
    #expect(Day(2024, 3, 1).days(since: Day(2024, 2, 1)) == 29 && Day(2023, 12, 31).adding(days: 1) == Day(2024, 1, 1))
}

@Test func theWindowIsDrawnInThePhotosOwnDays() async throws {
    let source = MemorySource(photos: [sydney, airdropped, old])
    // Since the 30th: the photo taken at 22:30 UTC on the 29th is in, for it was the 30th there.
    let since = try await source.assets(in: PhotoWindow(since: Day(2024, 3, 30)), origins: nil)
    #expect(since.map(\.id) == ["A", "B"])
    let until = try await source.assets(in: PhotoWindow(until: Day(2024, 3, 29)), origins: nil)
    #expect(until.map(\.id) == ["C"])
    #expect(PhotoWindow.everything.contains(Day(1960, 1, 1)))
    let one = PhotoWindow(since: Day(2024, 3, 30), until: Day(2024, 3, 30))
    #expect(one.contains(Day(2024, 3, 30)) && !one.contains(Day(2024, 3, 31)), "both ends are days, inclusive")
}

@Test func onlyTheOriginsAskedForAreReadAndAnEmptySetIsRefused() async throws {
    let source = MemorySource(photos: [sydney, airdropped, old])
    let own = try await source.assets(in: .everything, origins: [.ownCamera])
    #expect(own.map(\.id) == ["C", "A"], "by the clock")
    let points = try await source.points(in: .everything, origins: [.ownCamera, .airdrop])
    #expect(points.map(\.count) == [1, 2], "the two of one morning are within a hundred metres")
    do {
        _ = try await source.assets(in: .everything, origins: [])
        Issue.record("an empty set read as an empty library")
    } catch {
        #expect(error.kind == .refused)
    }
}

/// A source that cannot tell an origin says so, and is not asked for one it cannot tell.
@Test func aSourceIsNotAskedForAnOriginItCannotTell() async throws {
    let phone = MemorySource(photos: [], tells: .arrivalOnly)
    #expect(OriginResolution.arrivalOnly.origins == [.addedWhenTaken, .unknown])
    #expect(OriginResolution.captureSourceOnly.origins == [.ownCamera, .unknown])
    #expect(OriginResolution.none.origins == [.unknown])
    do {
        _ = try await phone.assets(in: .everything, origins: [.ownCamera])
        Issue.record("an origin the source cannot tell read as an empty library")
    } catch {
        #expect(error.kind == .refused && error.message.contains("own-camera"))
    }
    #expect(try await phone.assets(in: .everything, origins: [.addedWhenTaken]).isEmpty)
    let blind = try await MemorySource(photos: [], tells: .none).describe()
    #expect(!blind.writeEligible && blind.coverage == .nothing)
}

@Test func mayNotReadIsNotAnEmptyLibrary() async {
    let source = MemorySource(photos: [sydney], denied: true)
    do {
        _ = try await source.assets(in: .everything, origins: nil)
        Issue.record("a library that may not be read gave photos")
    } catch {
        #expect(error.kind == .accessDenied)
    }
}

@Test func coverageSaysWhichDaysASourceCanSeeAndWhetherItVouchesForThem() async throws {
    let d = try await MemorySource(photos: [sydney, old]).describe()
    #expect(d.coverage.spans == [Day(2020, 1, 2)...Day(2024, 3, 30)])
    #expect(d.coverage.covers(Day(2022, 6, 1)) && !d.coverage.covers(Day(2019, 12, 31)))
    #expect(d.coverage.sees(year: 2020) && !d.coverage.sees(year: 2013),
            "a source that cannot see a year is not evidence of absence")
    let limited = Coverage(spans: d.coverage.spans, holes: .limitedAccess)
    #expect(limited != d.coverage && limited.holes == .limitedAccess)
}

@Test func pointsAreOnePerDayAndRoundedCoordinate() {
    func photo(_ id: String, _ lat: Double, _ lon: Double, _ utc: Double) -> PhotoAsset {
        PhotoAsset(id: id, utcSeconds: utc, zone: 0, lat: lat, lon: lon, importer: "com.apple.camera",
                   captured: false)
    }
    let points = PhotoPoint.aggregate([
        photo("1", 48.85661, 2.35222, 1_700_000_000), photo("2", 48.85672, 2.35178, 1_700_000_600),
        photo("3", 48.86, 2.34, 1_700_000_900), photo("4", 48.85661, 2.35222, 1_700_090_000),
    ])
    #expect(points == [
        PhotoPoint(day: Day(2023, 11, 14), lat: 48.857, lon: 2.352, count: 2),
        PhotoPoint(day: Day(2023, 11, 14), lat: 48.86, lon: 2.34, count: 1),
        PhotoPoint(day: Day(2023, 11, 15), lat: 48.857, lon: 2.352, count: 1),
    ])
    #expect(points[0].dayPoint(source: "photos").weight == 2)
    // round(x, 3) as Python rounds: by the exact value, a half to the even one.
    #expect(CoordKey.round3(0.0625) == 0.062 && CoordKey.round3(0.1875) == 0.188)
    #expect(CoordKey.round3(2.0005) == 2.001, "2.0005 is held as a little more")
    #expect(CoordKey.round3(-0.0004) == 0 && CoordKey.round3(-0.0004).sign == .minus)
    #expect(CoordKey(lat: 48.85661, lon: 2.35222) == CoordKey(lat: 48.8567, lon: 2.3518))
}

@Test func aTrackKnowsItsSpanAndItsDistinctPlaces() {
    var track = Track(origin: "track.csv")
    #expect(track.span == nil && track.count == 0)
    track.points = [
        DayPoint(date: Day(2013, 5, 2), lat: 48.2082, lon: 16.3738, place: "Vienna"),
        DayPoint(date: Day(2013, 5, 1), lat: 48.20841, lon: 16.37401),
        DayPoint(date: Day(2013, 5, 9), lat: 47.4979, lon: 19.0402),
    ]
    #expect(track.span == Day(2013, 5, 1)...Day(2013, 5, 9))
    let places = track.distinctCoords()
    #expect(places.map(\.points.count) == [2, 1] && places[0].key == CoordKey(lat: 48.208, lon: 16.374))
}

// -- grade, by hand; every recorded call is replayed in ConformanceTests ------------------

@Test func twoPointsOverTheOceanAreAFlightAndAreHeld() {
    let d = Day(2020, 5, 22)
    let v = Grade.grade([
        Fix(lat: -18.265, lon: -133.905, day: d, at: Moment(d, hour: 12, minute: 59)),
        Fix(lat: -18.318, lon: -123.413, day: d, at: Moment(d, hour: 15, minute: 28)),
    ])
    #expect(!v.ok && v.reason == "1/1 legs above 200 km/h — airborne, or high-speed rail")
    #expect(Grade.grade([]).reason == "no coordinates")
    #expect(Grade.looksAirborne([Fix(lat: 40.4, lon: 10.5, day: d), Fix(lat: 16.8, lon: 80.1, day: d)]) == (0, 0),
            "no speed between rows that have no clock")
}
