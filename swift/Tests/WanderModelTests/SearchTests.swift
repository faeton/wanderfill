import Testing
@testable import WanderModel

private let chile = RegionID(raw: 301), valpo = RegionID(raw: 302), cuba = RegionID(raw: 310)
private let abidjan = RegionID(raw: 570), tonga = RegionID(raw: 7), iceland = RegionID(raw: 181)
private let spain = RegionID(raw: 400), sao = RegionID(raw: 420), syria = RegionID(raw: 82)

private func item(_ series: Int, _ id: Int) -> SeriesItem {
    SeriesItem(series: SeriesID(raw: series), item: id)
}

private let names: [RegionID: String] = [
    chile: "Chile – Santiago", valpo: "Chile – Valparaíso", cuba: "Cuba – Santiago de Cuba",
    abidjan: "Côte d’Ivoire – Abidjan", tonga: "Tonga – Nukuʻalofa", iceland: "Iceland",
    spain: "Spain – Galicia (Santiago de Compostela)", sao: "São Tomé and Príncipe",
    syria: "Syria - Southwest (Damascus)",
]

private let index: SearchIndex = {
    var entries = names.sorted { $0.key.raw < $1.key.raw }.map { SearchIndex.Entry.region($0.key, $0.value) }
    entries += SearchIndex.countries(fromRegionNames: names)
    entries += [
        .object(item(58, 1), "Santiago de Chile: Plaza de Armas", series: "Urban Legends"),
        .object(item(1, 2), "Santiago", series: "World Capitals"),
        .object(item(22, 3), "Santiago de Compostela (Old Town)", series: "World Heritage Sites"),
        .object(item(1, 4), "Reykjavík", series: "World Capitals"),
        .object(item(5, 5), "Łódź Władysław Reymont Airport", series: "Airports"),
        .object(item(21, 6), "Hagia Sophia / Αγία Σοφία", series: "Religious Temples"),
        .object(item(1, 7), "Straße des 17. Juni", series: "Urban Legends"),
    ]
    return SearchIndex(entries)
}()

private func found(_ query: String, limit: Int = 50, kinds: Set<SearchIndex.Kind>? = nil) -> [String] {
    index.search(query, limit: limit, kinds: kinds).map(\.entry.name)
}

/// The case the Mac side named: "Santiago" has to match "Santiago de Chile: …".
@Test func aWordFindsEveryNameThatHasIt() {
    let hits = index.search("Santiago")
    #expect(hits.first?.entry.name == "Santiago" && hits.first?.match == .exact)
    let all = Set(hits.map(\.entry.name))
    #expect(all == ["Santiago", "Santiago de Chile: Plaza de Armas", "Santiago de Compostela (Old Town)",
                    "Chile – Santiago", "Cuba – Santiago de Cuba",
                    "Spain – Galicia (Santiago de Compostela)"])
    #expect(hits[1].match == .prefix, "names that begin with it come before names that hold it")
    #expect(hits.last?.match == .words)
}

@Test func accentsAndCaseAreNotCompared() {
    #expect(found("valparaiso") == ["Chile – Valparaíso"])
    #expect(found("VALPARAÍSO") == ["Chile – Valparaíso"])
    #expect(found("reykjavik") == ["Reykjavík"])
    #expect(found("sao tome") == ["São Tomé and Príncipe"])
    #expect(found("lodz") == ["Łódź Władysław Reymont Airport"], "a stroke is not a mark and is still folded")
    #expect(found("strasse") == ["Straße des 17. Juni"])
    #expect(found("αγια σοφια") == ["Hagia Sophia / Αγία Σοφία"], "not only Latin letters")
    // A name written with a combining mark and the query with one letter, and the other way.
    #expect(found("Valparai\u{301}so") == ["Chile – Valparaíso"])
}

@Test func anApostropheJoinsAndSeparates() {
    for query in ["cote d'ivoire", "cote divoire", "ivoire", "Côte d’Ivoire", "d ivoire"] {
        #expect(found(query).contains("Côte d’Ivoire – Abidjan"), "\(query)")
    }
    for query in ["nukualofa", "Nukuʻalofa", "nuku'alofa", "alofa"] {
        #expect(found(query) == ["Tonga – Nukuʻalofa"], "\(query)")
    }
}

@Test func theWordsOfAQueryMayComeInAnyOrderAndTheLastMayBeUnfinished() {
    #expect(found("chile santiago").contains("Santiago de Chile: Plaza de Armas"))
    #expect(found("chile santiago").contains("Chile – Santiago"))
    #expect(found("compostela santi") == ["Santiago de Compostela (Old Town)",
                                          "Spain – Galicia (Santiago de Compostela)"])
    #expect(found("santiago cuba") == ["Cuba – Santiago de Cuba"])
    #expect(found("santiago tonga").isEmpty, "every word has to be there")
}

@Test func aWordInsideAnotherIsFoundAfterTheOnesThatBeginWithIt() {
    let hits = index.search("iago")
    #expect(!hits.isEmpty && hits.allSatisfy { $0.match == .inside })
}

@Test func aLetterOrTwoWrongIsFoundLastAndOnlyInALongEnoughWord() {
    #expect(index.search("santigo").map(\.match).allSatisfy { $0 == .close })
    #expect(found("santigo").contains("Santiago de Chile: Plaza de Armas"))
    #expect(found("reykjavyk") == ["Reykjavík"])
    #expect(found("valpraiso") == ["Chile – Valparaíso"], "two letters swapped is one mistake")
    #expect(found("cubx").isEmpty == false, "one letter of four")
    #expect(found("cux").isEmpty, "none of three")
    #expect(found("xantiago").isEmpty, "the first letter is taken to be right")
    // An exact match is never pushed down by a close one.
    #expect(index.search("cuba").first?.match != .close)
}

@Test func countriesAreTheWordsBeforeTheDashOfTheirRegions() {
    let countries = SearchIndex.countries(fromRegionNames: names)
    #expect(countries.map(\.name) == ["Chile", "Cuba", "Côte d’Ivoire", "Spain", "Syria", "Tonga"])
    let found = countries.first { $0.name == "Chile" }
    #expect(found?.target == .country("Chile") && found?.regions == [chile, valpo])
    #expect(countries.first { $0.name == "Syria" }?.regions == [syria], "a plain hyphen between spaces too")
    #expect(!countries.contains { $0.name == "Iceland" }, "a region that is its whole name is found as a region")
    #expect(!countries.contains { $0.name.hasPrefix("São") })
    let hits = index.search("chile")
    #expect(hits.first?.entry.target == .country("Chile") && hits.first?.match == .exact)
}

@Test func theKindsCanBeNarrowedAndTheListCut() {
    #expect(found("santiago", kinds: [.region]).allSatisfy { names.values.contains($0) })
    #expect(found("santiago", kinds: [.object]).count == 3)
    #expect(found("santiago", limit: 2).count == 2)
    #expect(found("").isEmpty && found("  –  ").isEmpty && found("santiago", limit: 0).isEmpty)
}

@Test func theSameQueryGivesTheSameOrder() {
    let once = found("san"), again = found("san")
    #expect(once == again && once.count > 3)
    // Shorter first within one kind of match.
    let words = index.search("de").filter { $0.match == .words }.map(\.entry.name)
    #expect(words == words.sorted { SearchIndex.fold($0).joined(separator: " ").utf8.count
        < SearchIndex.fold($1).joined(separator: " ").utf8.count })
}

@Test func foldingIsWhatItSays() {
    #expect(SearchIndex.fold("Côte d’Ivoire – Abidjan") == ["cote", "divoire", "abidjan"])
    #expect(SearchIndex.fold("São Tomé & Príncipe (STP)") == ["sao", "tome", "principe", "stp"])
    #expect(SearchIndex.fold("Ærø, Øresund") == ["aero", "oresund"])
    #expect(SearchIndex.fold("ﬁn Ｔｏｋｙｏ 東京") == ["fin", "tokyo", "東京"])
    #expect(SearchIndex.fold("…") == [])
}

@Test func anObjectCarriesItsSeriesAndIsNotSearchedByIt() {
    let hit = index.search("plaza de armas").first
    #expect(hit?.entry.context == "Urban Legends" && hit?.entry.target == .object(item(58, 1)))
    #expect(found("urban legends").isEmpty)
}
