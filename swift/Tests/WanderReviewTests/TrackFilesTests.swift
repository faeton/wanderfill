import Foundation
import Testing
import WanderModel
@testable import WanderReview

// Track files and place names, directly. What they are held to is Python: every file and
// every date of `tests/test_tracks.py` is replayed in `ConformanceTests`. These say the
// same of a few by name, and cover what no fixture can: a document this reader refuses
// and Python reads, and the text of a path.

private func bytes(_ text: String) -> [UInt8] { Array(text.utf8) }

private func rows(_ track: Track) -> [String] {
    track.points.map { "\($0.date) \($0.lat) \($0.lon)" }
}

/// The error a call throws, as `Type: words`, or `nil` when it does not throw.
private func refusal(_ body: () throws -> Track) -> String? {
    do {
        _ = try body()
        return nil
    } catch let error as TrackFileError {
        return error.description
    } catch {
        return "not a TrackFileError: \(error)"
    }
}

private let day1 = Day(2024, 5, 1)

/// Both readers. Written out as closures: a reference to a function that throws one type
/// of error, put in an array, is more than this compiler will lower.
private let readers: [@Sendable ([UInt8], String) throws -> Track] = [
    { try TrackFiles.load($0, path: $1) }, { try TrackFiles.loadEvery($0, path: $1) },
]

// -- CSV ------------------------------------------------------------------------------------

@Test func aCSVOfDaysAndCoordinates() throws {
    let csv = "\u{FEFF}Date, LAT ,lng,City,Country\r\n"
        + "2024-05-01,48.1374,11.5755,\"Frankfurt, Main\",\"a \"\"free\"\" state\"\r\n"
        + "01.05.2024, 1_0.5 ,١٢,\"two\nlines\",x,and,more\r\n"
    let track = try TrackFiles.load(bytes(csv), path: "/tracks/./2024//mine.csv")
    #expect(rows(track) == ["2024-05-01 48.1374 11.5755", "2024-05-01 10.5 12.0"])
    #expect(track.points.map(\.place) == ["Frankfurt, Main", "two\nlines"])
    #expect(track.points.map(\.country) == ["a \"free\" state", "x"])
    #expect(track.points.allSatisfy { $0.source == "csv:mine.csv" && $0.weight == 1 })
    #expect(track.origin == "/tracks/2024/mine.csv" && track.skipped == 0)
    #expect(try TrackFiles.loadEvery(bytes(csv), path: "/tracks/2024/mine.csv") == track,
            "for a CSV the two readers are one")
}

@Test func skippedIsTheRowsThatSaidSomethingAndCouldNotBeRead() throws {
    let csv = ["date,lat,lon", "2024-05-01,1.5,2.5", "not a day,1.5,2.5", "2024-05-02,north,2.5",
               "2024-05-02", ",,", " ,\t, ", "", "2024-02-30,1.5,2.5", "2024-05-03,3.5,4.5"]
        .joined(separator: "\n")
    let track = try TrackFiles.load(bytes(csv), path: "t.csv")
    #expect(rows(track) == ["2024-05-01 1.5 2.5", "2024-05-03 3.5 4.5"])
    #expect(track.skipped == 4, "a blank row and a row of empty columns said nothing")
}

@Test func aShortRowEmptiesAColumnNamedTwice() throws {
    let csv = "date,lat,lon,date\n2024-05-01,1.5,2.5\n2024-05-09,3.5,4.5,2024-05-02\n"
    let track = try TrackFiles.load(bytes(csv), path: "t.csv")
    #expect(rows(track) == ["2024-05-02 3.5 4.5"] && track.skipped == 1)
}

@Test func aCSVWithoutItsColumnsIsRefusedInPythonsWords() {
    #expect(refusal { try TrackFiles.load(bytes("date;lat;lon\n"), path: "/a/t.csv") }
        == "ValueError: /a/t.csv: need date, lat and lon columns; saw ['date;lat;lon']")
    #expect(refusal { try TrackFiles.load([], path: "t.csv") }
        == "ValueError: t.csv: need date, lat and lon columns; saw []")
    #expect(refusal { try TrackFiles.load(bytes("latitude,when,it's\n"), path: "t.csv") }
        == "ValueError: t.csv: need date, lat and lon columns; saw ['latitude', 'when', \"it's\"]")
}

@Test func whatIsWrongWithALongFileIsFoundInPythonsOrder() {
    // Decoded 8192 bytes at a time: the header is judged before a byte further on is
    // looked at, and within its own piece the byte is found first.
    let far = bytes("a,b\n") + [UInt8](repeating: 0x78, count: 9000) + [0xFF, 0x0A]
    #expect(refusal { try TrackFiles.load(far, path: "t.csv") }
        == "ValueError: t.csv: need date, lat and lon columns; saw ['a', 'b']")
    let near = bytes("a,b\n") + [UInt8](repeating: 0x78, count: 900) + [0xFF, 0x0A]
    #expect(refusal { try TrackFiles.load(near, path: "t.csv") }
        == "UnicodeDecodeError: 'utf-8' codec can't decode byte 0xff in position 904: invalid start byte")
    let cut = bytes("date,lat,lon\n2024-05-01,1,2,Z") + [0xC3]
    #expect(refusal { try TrackFiles.load(cut, path: "t.csv") }
        == "UnicodeDecodeError: 'utf-8' codec can't decode byte 0xc3 in position 0: unexpected end of data")
    #expect(refusal { try TrackFiles.load([0xEF, 0xBB], path: "t.csv") }
        == "ValueError: t.csv: need date, lat and lon columns; saw []",
        "two bytes of a byte-order mark are an empty file to Python")
}

@Test func aFieldTooLongForPythonsReaderIsAnError() throws {
    let head = "date,lat,lon,place\n2024-05-01,1.5,2.5,"
    let fits = try TrackFiles.load(bytes(head + String(repeating: "x", count: 131_072)), path: "t.csv")
    #expect(fits.points[0].place.count == 131_072)
    let long = bytes(head + String(repeating: "x", count: 131_073))
    #expect(refusal { try TrackFiles.load(long, path: "t.csv") }
        == "Error: field larger than field limit (131072)")
}

// -- float ----------------------------------------------------------------------------------

@Test func aNumberAsPythonReadsAFloat() {
    func f(_ s: String) -> Double? { PyText.float(s.unicodeScalars.map(\.value)) }
    #expect(f("1.5") == 1.5 && f(" 1.5\t") == 1.5 && f("+1.5") == 1.5 && f("-1.5") == -1.5)
    #expect(f("1.") == 1.0 && f(".5") == 0.5 && f("-.5e1") == -5.0 && f("1E+1") == 10.0)
    #expect(f("1_0.2_5") == 10.25 && f("1_0e0_1") == 100.0)
    #expect(f("٤٨.٥") == 48.5 && f("４８") == 48.0 && f("1.5\u{A0}") == 1.5 && f("\u{3000}1.5") == 1.5)
    #expect(f("inf") == .infinity && f("-Infinity") == -.infinity && f("+INF") == .infinity)
    #expect(f("nan")?.isNaN == true && f("-NaN")?.isNaN == true)
    #expect(f("1e400") == .infinity && f("-1e400") == -.infinity && f("1e-400") == 0.0)
    #expect(f("-0")?.sign == .minus && f("-1e-400")?.sign == .minus)
    #expect(f("4.9e-324") == 5e-324 && f("2.4703282292062328e-324") == 5e-324)
    #expect(f("2.4703282292062327e-324") == 0.0, "half the smallest double goes to even")
    #expect(f("1.7976931348623157e308") == .greatestFiniteMagnitude)
    #expect(f("1.7976931348623159e308") == .infinity)
    #expect(f("9007199254740993") == 9007199254740992.0 && f("179.99999999999999") == 180.0)
    #expect(f(String(repeating: "9", count: 400)) == .infinity)
    #expect(f("0." + String(repeating: "0", count: 400) + "1") == 0.0)
    #expect(f("1e99999999999999999999") == .infinity && f("1e-99999999999999999999") == 0.0)
    for refused in ["", " ", ".", "+", "e1", "1e", "1e+", "0x10", "1,5", "1 5", "1__0", "_1", "1_",
                    "1_.5", "1._5", "1e_1", "1_e1", "infinit", "nan()", "1.5\u{0}", "\u{1C}1.5",
                    "1.5\u{1F}", "\u{2212}1.5", "1.5é", "--1", "1.5.5", "1d5", "½"]
    {
        #expect(f(refused) == nil, "\(refused.debugDescription) is not a float")
    }
    #expect(f("\u{1C}1.5\u{A0}") == nil, "a separator below 127 is itself, and is no space of C")
}

// -- dates ----------------------------------------------------------------------------------

@Test func theDayATrackGives() {
    for text in ["2024-05-01", "2024/05/01", "01.05.2024", "2024-05-01T10:20:30", " 2024-5-1\n",
                 "1.5.2024", "2024-05-01T99:99:99", "2024-05-01 and the rest", "2024-5-1t1:2:3",
                 "20240501", "2024-W18-3", "2024W183", "20240501T102030.5+02:00", "20240501Z",
                 "20240501é10:20", "20240501T10:20:30:12", "20240501T10:20 +02:00", "٢٠٢٤-05-01"]
    {
        #expect(TrackFiles.asDate(text) == day1, "\(text.debugDescription)")
    }
    for text in ["", "  ", "yesterday", "2024-13-01", "2024-02-30", "0000-05-01", "05/01/2024",
                 "2024-5-1T10:20:60", "20240501T240000", "20240501T10:20+24:00", "20240501T10:20z",
                 "2024-122", "2024-W53-1", "1714557600", "2024-٠٥-01", "20240501TZ"]
    {
        #expect(TrackFiles.asDate(text) == nil, "\(text.debugDescription)")
    }
    #expect(TrackFiles.asDate(nil as String?) == nil)
    #expect(TrackFiles.asDate("2024-W18") == Day(2024, 4, 29), "a week with no day is its Monday")
    #expect(TrackFiles.asDate("2020-W53-7") == Day(2021, 1, 3))
    #expect(TrackFiles.asDate("2024-05-01T23:30:00-11:00") == day1, "an offset does not move the day")
    // Half a surrogate pair, which a JSON file can hold, is read where the clock begins.
    let digits = "20240501".unicodeScalars.map(\.value)
    #expect(TrackFiles.asDate(digits + [0xD800] + "10:20".unicodeScalars.map(\.value)) == day1)
    #expect(TrackFiles.asDate(digits + "T10:20".unicodeScalars.map(\.value) + [0xD800]) == nil)
}

// -- GPX ------------------------------------------------------------------------------------

private func point(_ lat: String, _ lon: String, _ time: String? = "2024-05-01T08:00:00Z",
                   tag: String = "trkpt") -> String
{
    "<\(tag) lat=\"\(lat)\" lon=\"\(lon)\">" + (time.map { "<time>\($0)</time>" } ?? "") + "</\(tag)>"
}

@Test func aGPXTrackIsOnePointADayForLoadAndEveryPlaceForLoadEvery() throws {
    let doc = "<?xml version=\"1.0\"?><gpx xmlns=\"http://www.topografix.com/GPX/1/1\"><trk><trkseg>"
        + point("48.5", "11.5") + point("48.1", "11.9") + point("48.9", "11.2") + point("48.1", "11.9")
        + point("48.3", "11.1", "2024-05-02") + point("1", "2", nil) + point("x", "2")
        + "</trkseg></trk>" + point("3", "4", nil, tag: "wpt") + "</gpx>"
    let one = try TrackFiles.load(bytes(doc), path: "walk.gpx")
    #expect(rows(one) == ["2024-05-01 48.5 11.5", "2024-05-02 48.3 11.1"])
    #expect(one.points.map(\.weight) == [4, 1] && one.points[0].source == "gpx:walk.gpx")
    #expect(one.skipped == 0, "load passes by what it cannot read")
    let every = try TrackFiles.loadEvery(bytes(doc), path: "walk.gpx")
    #expect(rows(every) == ["2024-05-01 48.5 11.5", "2024-05-01 48.1 11.9", "2024-05-01 48.9 11.2",
                            "2024-05-02 48.3 11.1"])
    #expect(every.skipped == 2, "a track point with no time and one with no latitude; not the bookmark")
    #expect(every.points.allSatisfy { $0.source == "walk.gpx" && $0.weight == 1 })
}

@Test func theTextOfATimeRunsAcrossACommentAndStopsAtAnElement() throws {
    let times = ["2024-<!-- c -->05-01", "<![CDATA[2024-05-01]]>", "2024-05<?pi x?>-01", "2024-05-0<b/>1"]
    let doc = "<gpx>" + times.enumerated().map { point("\($0.offset).5", "1", $0.element) }.joined() + "</gpx>"
    let every = try TrackFiles.loadEvery(bytes(doc), path: "t.gpx")
    #expect(rows(every) == ["2024-05-01 0.5 1.0", "2024-05-01 1.5 1.0", "2024-05-01 2.5 1.0"])
    #expect(every.skipped == 1)
}

/// Found by the macOS job on 2026-12-09: `XMLParser` on a Mac reads a name whose prefix
/// nothing declares, where expat, and so Python, refuses the document. The prefixes are
/// followed here, whichever parser is underneath.
@Test func aPrefixThatNothingDeclaresIsRefusedAndOneThatIsDeclaredIsRead() throws {
    for doc in ["<g:gpx/>", "<gpx><trkpt a:lat=\"1\"/></gpx>", "<gpx xmlns:g=\"u\"><g:trk/><h:trk/></gpx>",
                "<gpx><trk xmlns:g=\"u\"/><g:trkpt/></gpx>"]
    {
        for read in readers {
            #expect(refusal { try read(bytes(doc), "t.gpx") } == "ParseError: unbound prefix", "\(doc)")
        }
    }
    let time = "<g:time>2024-05-01T10:00:00Z</g:time>"
    for doc in [
        "<g:gpx xmlns:g=\"http://www.topografix.com/GPX/1/1\"><g:trkpt lat=\"1.5\" lon=\"2\">\(time)</g:trkpt></g:gpx>",
        "<gpx xmlns:g=\"u\" xmlns:x=\"v\"><g:trkpt lat=\"1.5\" lon=\"2\" x:note=\"n\" xml:lang=\"en\">\(time)</g:trkpt></gpx>",
        "<gpx><trk xmlns:g=\"u\"><g:trkpt lat=\"1.5\" lon=\"2\">\(time)</g:trkpt></trk></gpx>",
    ] {
        #expect(rows(try TrackFiles.loadEvery(bytes(doc), path: "t.gpx")) == ["2024-05-01 1.5 2.0"], "\(doc)")
    }
}

@Test func whatIsNotXMLIsRefusedAndSoIsADocumentThatStops() {
    for doc in ["", " ", "not xml", "<gpx>", "<gpx><trkpt>", "<gpx></gpy>", "<gpx/><gpx/>", "<gpx/>x",
                "<g:gpx/>", "<gpx a='1' a='2'/>", "<gpx>&nbsp;</gpx>", "<gpx><trk></gpx>"]
    {
        for read in readers {
            let said = refusal { try read(bytes(doc), "t.gpx") }
            #expect(said?.hasPrefix("ParseError: ") == true, "\(doc.debugDescription): \(said ?? "read")")
        }
    }
}

@Test func whatXMLParserOnlyWarnsOfIsRead() throws {
    // A version of XML it does not know, a namespace that is no absolute URI, and an
    // `xml:lang` and `xml:space` it does not like. Python reads all of these.
    for root in ["<?xml version=\"1.1\"?><gpx xmlns=\"gpx/1/1\">", "<gpx xmlns=\"not a uri %%\">",
                 "<gpx xml:lang=\"!!\" xml:space=\"x\">", "<!DOCTYPE gpx><gpx>"]
    {
        let track = try TrackFiles.load(bytes(root + point("1.5", "2.5") + "</gpx>"), path: "t.gpx")
        #expect(rows(track) == ["2024-05-01 1.5 2.5"], "\(root)")
    }
}

/// Python puts a declared entity's text where it is referred to. `XMLParser` on Linux
/// drops the reference in silence, and the date would come out as `-05-01`; on other
/// declarations, and on a processing instruction with no data, it takes the process
/// down. So such a document is refused before it is parsed: a deliberate difference,
/// and no fixture holds one.
@Test func whatXMLParserCannotBeTrustedWithIsRefusedBeforeItIsParsed() {
    let fix = point("1.5", "2.5")
    let subset = "ParseError: a document type with declarations of its own, which this reader "
        + "does not take"
    for doc in ["<!DOCTYPE gpx [<!ENTITY y '2024'>]><gpx>" + point("1.5", "2.5", "&y;-05-01") + "</gpx>",
                "<!DOCTYPE gpx [<!ENTITY y '2024'>]><gpx>\(fix)</gpx>",
                "<!DOCTYPE gpx [<!ATTLIST trkpt lat CDATA #IMPLIED>]><gpx>\(fix)</gpx>",
                "<!DOCTYPE gpx [<!NOTATION n SYSTEM 'x'>]><gpx>\(fix)</gpx>",
                "<!DOCTYPE gpx SYSTEM \"gpx.dtd\" [ ]><gpx>\(fix)</gpx>",
                // A `>` inside a quoted literal does not end the search for the `[`.
                "<!DOCTYPE gpx SYSTEM \"a>b\" [<!NOTATION n SYSTEM 'x'>]><gpx>\(fix)</gpx>",
                "<!DOCTYPE gpx PUBLIC 'p>q' 'r>s' [<!ENTITY y '2024'>]><gpx>\(fix)</gpx>"]
    {
        for read in readers {
            #expect(refusal { try read(bytes(doc), "t.gpx") } == subset, "\(doc)")
        }
    }
    let instruction = "ParseError: a processing instruction with no data, which this reader cannot take"
    for doc in ["<?first?><gpx>\(fix)</gpx>", "<gpx><?inside?>\(fix)</gpx>", "<gpx>\(fix)</gpx><?after?>",
                "<?xml version=\"1.0\"?>\n<?xml-stylesheet?><gpx>\(fix)</gpx>"]
    {
        #expect(refusal { try TrackFiles.loadEvery(bytes(doc), path: "t.gpx") } == instruction, "\(doc)")
    }
    // In UTF-16 too, with a byte-order mark and without.
    let doc = "<gpx><?inside?>\(fix)</gpx>"
    var little: [UInt8] = [], big: [UInt8] = []
    for unit in doc.utf16 {
        little += [UInt8(unit & 0xFF), UInt8(unit >> 8)]
        big += [UInt8(unit >> 8), UInt8(unit & 0xFF)]
    }
    for wide in [little, big, [0xFF, 0xFE] + little, [0xFE, 0xFF] + big] {
        #expect(refusal { try TrackFiles.load(wide, path: "t.gpx") } == instruction)
    }
}

@Test func aDocumentTypeOrAnInstructionThatIsNoTroubleIsRead() throws {
    let fix = point("1.5", "2.5")
    for doc in ["<!DOCTYPE gpx><gpx>\(fix)</gpx>", "<!DOCTYPE gpx SYSTEM \"gpx.dtd\"><gpx>\(fix)</gpx>", "<!DOCTYPE gpx SYSTEM \"a>b\"><gpx>\(fix)</gpx>",
                "<?xml version=\"1.0\"?><?xml-stylesheet href=\"a.xsl\"?><gpx><?note to self?>\(fix)</gpx>",
                "<gpx>\(fix)<?end ?></gpx>", "\u{FEFF}  \n<gpx>\(fix)</gpx>",
                "<?xmlish a?><gpx><?XML-like b?>\(fix)</gpx>"]
    {
        #expect(rows(try TrackFiles.load(bytes(doc), path: "t.gpx")) == ["2024-05-01 1.5 2.5"], "\(doc)")
    }
    var wide: [UInt8] = [0xFF, 0xFE]
    for unit in "<gpx><?note x?>\(fix)</gpx>".utf16 { wide += [UInt8(unit & 0xFF), UInt8(unit >> 8)] }
    #expect(rows(try TrackFiles.load(wide, path: "t.gpx")) == ["2024-05-01 1.5 2.5"])
}

@Test func theDeclarationStandsOnlyAtTheStart() {
    let fix = point("1.5", "2.5")
    for doc in [" <?xml version=\"1.0\"?><gpx>\(fix)</gpx>", "<gpx><?xml version=\"1.0\"?>\(fix)</gpx>",
                "<?XML version=\"1.0\"?><gpx>\(fix)</gpx>", "<gpx>\(fix)</gpx><?Xml x?>"]
    {
        #expect(refusal { try TrackFiles.load(bytes(doc), path: "t.gpx") }
            == "ParseError: XML or text declaration not at start of entity", "\(doc)")
    }
}

@Test func utf32IsRefusedAsPythonRefusesIt() {
    var wide: [UInt8] = []
    for scalar in "<gpx/>".unicodeScalars { wide += [UInt8(scalar.value), 0, 0, 0] }
    for doc in [wide, [0xFF, 0xFE, 0, 0] + wide, bytes("x<gpx/>")] {
        #expect(refusal { try TrackFiles.load(doc, path: "t.gpx") }?.hasPrefix("ParseError: ") == true)
    }
}

@Test func aDocumentIsDecodedByTheEncodingItDeclares() throws {
    // Latin-1 by any of its names, and ASCII. The parser is given UTF-8 whatever the
    // file was, and is never left to make sense of the bytes.
    let body = "<gpx>" + point("1.5", "2.5", "2024-05-01") + "<name>Z\u{FC}rich\u{85}</name></gpx>"
    func latin(_ name: String) -> [UInt8] {
        ("<?xml version=\"1.0\" encoding=\"\(name)\"?>" + body).unicodeScalars.map { UInt8($0.value) }
    }
    for name in ["ISO-8859-1", "iso-8859-1", "latin-1", "Latin1", "L1", "cp819"] {
        #expect(rows(try TrackFiles.load(latin(name), path: "t.gpx")) == ["2024-05-01 1.5 2.5"], "\(name)")
    }
    let tree = try XMLTree.parse(latin("latin-1"))
    #expect(tree.elements.last?.text == "Z\u{FC}rich\u{85}")
    // A byte over 127 is nothing in ASCII, and not UTF-8 on its own.
    for name in ["us-ascii", "ASCII", "utf8", "UTF-8"] {
        #expect(refusal { try TrackFiles.load(latin(name), path: "t.gpx") }
            == "ParseError: not well-formed (invalid token)", "\(name)")
    }
    let plain = bytes("<?xml version='1.0' encoding='us-ascii'?><gpx>" + point("1.5", "2.5") + "</gpx>")
    #expect(rows(try TrackFiles.load(plain, path: "t.gpx")) == ["2024-05-01 1.5 2.5"])
    // Python reads these two with a codec of its own. Here they are refused.
    for name in ["windows-1252", "koi8-r"] {
        #expect(refusal { try TrackFiles.load(latin(name), path: "t.gpx") }
            == "ParseError: an encoding this reader does not read: \(name)")
    }
    // What the bytes are and what the declaration says have to agree.
    #expect(refusal { try TrackFiles.load(latin("UTF-16"), path: "t.gpx") }
        == "ParseError: encoding specified in XML declaration is incorrect")
    var wide: [UInt8] = [0xFF, 0xFE]
    for unit in ("<?xml version=\"1.0\" encoding=\"utf-8\"?>" + body).utf16 {
        wide += [UInt8(unit & 0xFF), UInt8(unit >> 8)]
    }
    #expect(refusal { try TrackFiles.load(wide, path: "t.gpx") }
        == "ParseError: encoding specified in XML declaration is incorrect")
}

@Test func utf16IsReadWithItsMarkAndWithout() throws {
    let doc = "<?xml version=\"1.0\" encoding=\"UTF-16\"?>\n<gpx>" + point("1.5", "2.5")
        + "<name>Z\u{FC}rich \u{1F600}</name></gpx>"
    var little: [UInt8] = [], big: [UInt8] = []
    for unit in doc.utf16 {
        little += [UInt8(unit & 0xFF), UInt8(unit >> 8)]
        big += [UInt8(unit >> 8), UInt8(unit & 0xFF)]
    }
    for wide in [little, big, [0xFF, 0xFE] + little, [0xFE, 0xFF] + big] {
        #expect(try XMLTree.parse(wide).elements.last?.text == "Z\u{FC}rich \u{1F600}")
        #expect(rows(try TrackFiles.load(wide, path: "t.gpx")) == ["2024-05-01 1.5 2.5"])
    }
    // Half a pair, and half a unit.
    let cut = Array(little.dropLast(1))
    #expect(refusal { try TrackFiles.load(cut, path: "t.gpx") } == "ParseError: unclosed token")
    let lone = Array(little.prefix(80)) + [0x00, 0xD8] + Array(little.dropFirst(80))
    #expect(refusal { try TrackFiles.load(lone, path: "t.gpx") }
        == "ParseError: not well-formed (invalid token)")
}

@Test func charactersXMLDoesNotHaveAreRefusedBeforeTheParserSeesThem() {
    func ch(_ value: UInt32) -> String { String(Unicode.Scalar(value)!) }
    for bad in [0x0, 0x1, 0xB, 0x1F, 0xFFFE, 0xFFFF].map(ch) {
        let doc = "<gpx>" + point("1.5", "2.5") + "<name>a\(bad)b</name></gpx>"
        #expect(refusal { try TrackFiles.load(bytes(doc), path: "t.gpx") }
            == "ParseError: not well-formed (invalid token)", "\(bad.debugDescription)")
    }
    for fine in [0x7F, 0x85, 0xFDD0, 0x1FFFE, 0x9, 0xD].map(ch) {
        let doc = "<gpx>" + point("1.5", "2.5") + "<name>a\(fine)b</name></gpx>"
        #expect(refusal { try TrackFiles.load(bytes(doc), path: "t.gpx") } == nil, "\(fine.debugDescription)")
    }
    // Bytes that are not UTF-8, in a name and in text.
    for bad: [UInt8] in [[0xE9], [0xFF], [0xC3], [0xED, 0xA0, 0x80], [0xC0, 0xAF], [0xF4, 0x90, 0x80, 0x80]] {
        for doc in [bytes("<gpx><n") + bad + bytes("/></gpx>"), bytes("<gpx>") + bad + bytes("</gpx>"),
                    bytes("<gpx><!--") + bad + bytes("--></gpx>"), bytes("<gpx a") + bad + bytes("='1'/>")]
        {
            #expect(refusal { try TrackFiles.load(doc, path: "t.gpx") }
                == "ParseError: not well-formed (invalid token)")
        }
    }
}

@Test func aDayOfFixesWithNotANumberAmongThemHasPythonsMiddle() throws {
    // Python's sort of what has no order: 2, nan, 1, nan, 3 stays as it is but for the 1.
    let doc = "<gpx>" + ["2", "nan", "1", "nan", "3"].map { point($0, "1") }.joined() + "</gpx>"
    let one = try TrackFiles.load(bytes(doc), path: "t.gpx")
    #expect(one.points.count == 1 && one.points[0].lat == 1.0 && one.points[0].weight == 5)
    #expect(try TrackFiles.loadEvery(bytes(doc), path: "t.gpx").count == 5, "two fixes at nan are two")
}

// -- GeoJSON --------------------------------------------------------------------------------

private let feature = "{\"properties\": {\"date\": \"2024-05-01\", \"name\": null}, "
    + "\"geometry\": {\"coordinates\": [[10.5, 1.25], [11.5, 2.25]]}}"

@Test func aFeatureCollectionForBothReaders() throws {
    let doc = "{\"type\": \"FeatureCollection\", \"features\": [\(feature)]}"
    let one = try TrackFiles.load(bytes(doc), path: "t.geojson")
    #expect(rows(one) == ["2024-05-01 1.25 10.5"] && one.points[0].source == "geojson:t.geojson")
    #expect(one.points[0].place == "None", "Python writes a name that is null as the word")
    let every = try TrackFiles.loadEvery(bytes(doc), path: "t.geojson")
    #expect(rows(every) == ["2024-05-01 1.25 10.5", "2024-05-01 2.25 11.5"])
    #expect(every.points[0].source == "t.geojson" && every.points[0].place == "" && every.skipped == 0)
}

@Test func aBareListIsReadByLoadEveryAndIsAnErrorForLoadAsInPython() throws {
    let doc = "[\(feature)]"
    #expect(try TrackFiles.loadEvery(bytes(doc), path: "t.json").count == 2)
    #expect(refusal { try TrackFiles.load(bytes(doc), path: "t.json") }
        == "AttributeError: 'list' object has no attribute 'get'")
}

@Test func aStayIsEveryDayOfItUpToAThousand() throws {
    func stay(_ end: String) -> [UInt8] {
        bytes("[{\"startTime\": \"2020-01-01\", \"endTime\": \"\(end)\", \"geometry\": {\"coordinates\": [1, 2]}}]")
    }
    let fits = try TrackFiles.loadEvery(stay("2022-09-27"), path: "t.json")
    #expect(fits.count == 1001 && fits.skipped == 0 && fits.span == Day(2020, 1, 1)...Day(2022, 9, 27))
    let over = try TrackFiles.loadEvery(stay("2022-09-28"), path: "t.json")
    #expect(over.points.map(\.date) == [Day(2020, 1, 1), Day(2022, 9, 28)] && over.skipped == 1)
    let backwards = try TrackFiles.loadEvery(
        bytes("[{\"startTime\": \"2024-05-03\", \"endTime\": \"2024-05-01\", "
            + "\"geometry\": {\"coordinates\": [1, 2]}}]"),
        path: "t.json")
    #expect(backwards.count == 3 && backwards.skipped == 1)
}

@Test func theShapesPythonFallsOverAreErrorsOfTheSameName() {
    func load(_ doc: String) -> String? {
        refusal { try TrackFiles.load(bytes(doc), path: "t.json") }
    }
    func every(_ doc: String) -> String? {
        refusal { try TrackFiles.loadEvery(bytes(doc), path: "t.json") }
    }
    #expect(every("{}") == "KeyError: 'features'" && load("{}") == nil)
    #expect(every("5") == "TypeError: 'int' object is not subscriptable")
    #expect(every("\"x\"") == "TypeError: string indices must be integers, not 'str'")
    #expect(load("{\"features\": null}") == "TypeError: 'NoneType' object is not iterable")
    #expect(load("{\"features\": [1.5]}") == "AttributeError: 'float' object has no attribute 'get'")
    func coordinates(_ c: String) -> String {
        "{\"features\": [{\"date\": \"2024-05-01\", \"geometry\": {\"coordinates\": \(c)}}]}"
    }
    #expect(load(coordinates("5")) == "TypeError: 'int' object is not subscriptable")
    #expect(load(coordinates("{\"a\": 1}")) == "KeyError: 0")
    #expect(load(coordinates("[[]]")) == "IndexError: list index out of range")
    #expect(load(coordinates("\"9\"")) == "IndexError: string index out of range")
    #expect(load(coordinates("[1, null]"))
        == "TypeError: float() argument must be a string or a real number, not 'NoneType'")
    #expect(load(coordinates("[1, \"north\"]")) == "ValueError: could not convert string to float: 'north'")
    let huge = "1" + String(repeating: "0", count: 400)
    #expect(load(coordinates("[\(huge), 1]")) == "OverflowError: int too large to convert to float")
    #expect(every(coordinates("[\(huge), 1]")) == "OverflowError: int too large to convert to float")
    #expect(load("{") == "JSONDecodeError: Expecting property name enclosed in double quotes: "
        + "line 1 column 2 (char 1)")
    #expect(load("\u{FEFF}[]") == "JSONDecodeError: Unexpected UTF-8 BOM (decode using utf-8-sig): "
        + "line 1 column 1 (char 0)")
}

@Test func coordinatesNestedPastTheLimitAreAnErrorForLoadEveryOnly() throws {
    func nested(_ depth: Int) -> [UInt8] {
        bytes("{\"features\": [{\"date\": \"2024-05-01\", \"geometry\": {\"coordinates\": "
            + String(repeating: "[", count: depth) + "10.5, 1.25" + String(repeating: "]", count: depth)
            + "}}]}")
    }
    #expect(rows(try TrackFiles.loadEvery(nested(TrackFiles.maxNesting + 1), path: "t.json"))
        == ["2024-05-01 1.25 10.5"])
    #expect(refusal { try TrackFiles.loadEvery(nested(TrackFiles.maxNesting + 2), path: "t.json") }
        == "RecursionError: maximum recursion depth exceeded")
    #expect(rows(try TrackFiles.load(nested(3000), path: "t.json")) == ["2024-05-01 1.25 10.5"])
}

// -- the name of the file ---------------------------------------------------------------------

@Test func theReaderIsPickedByTheEndOfTheName() {
    #expect(PosixPath("t.CSV").suffix == ".csv" && PosixPath("a.b.GeoJson").suffix == ".geojson")
    #expect(PosixPath("..csv").suffix == ".csv" && PosixPath("dir.d/a").suffix == "")
    for name in [".csv", "csv", "t.", "t", "...", "t.csv/x"] {
        #expect(PosixPath(name).suffix == "", "\(name)")
    }
    for name in ["t.txt", ".csv", "t.csv ", "t.kml", "t"] {
        for read in readers {
            #expect(refusal { try read([], "/somewhere/\(name)") }
                == "ValueError: no parser for \(name); supported: .csv .gpx .json .geojson")
        }
    }
}

/// `str(pathlib.Path(text))` and its `.name`, as CPython 3.13 gives them on a POSIX
/// system.
@Test func aPathAsPythonWritesItBack() {
    let cases: [(String, String, String)] = [
        ("a.csv", "a.csv", "a.csv"), ("a//b.csv", "a/b.csv", "b.csv"), ("./a.csv", "a.csv", "a.csv"),
        ("/a/./b/../c.csv", "/a/b/../c.csv", "c.csv"), ("//a/b", "//a/b", "b"), ("///a/b", "/a/b", "b"),
        ("a/", "a", "a"), ("/", "/", ""), (".", ".", ""), ("", ".", ""), ("a/..", "a/..", ".."),
        ("//", "//", ""), ("a\\b.csv", "a\\b.csv", "a\\b.csv"), ("a.csv/", "a.csv", "a.csv"),
        ("x/.gpx", "x/.gpx", ".gpx"),
    ]
    for (given, text, name) in cases {
        let p = PosixPath(given)
        #expect(p.text == text && p.name == name, "\(given.debugDescription): \(p.text) \(p.name)")
    }
}

// -- place names ------------------------------------------------------------------------------

@Test func aNameFoldedToItsLatinLetters() {
    #expect(PlaceNames.fold("Nukuʻalofa") == PlaceNames.fold("Nukualofa"))
    #expect(PlaceNames.fold("Jönköping") == "jonkoping" && PlaceNames.fold("Zu\u{308}rich") == "zurich")
    #expect(PlaceNames.fold("Łódź") == "odz" && PlaceNames.fold("Straße") == "strae",
            "a letter with no plain form is dropped, as in Python")
    #expect(PlaceNames.fold("ﬁord Ⅷ ½ A1") == "fiordviiia" && PlaceNames.fold("東京") == "")
    #expect(PlaceNames.components("La Paz/El Alto (BO)") == ["lapaz", "elalto"])
    #expect(PlaceNames.components("Köln–Bonn, Ulm—Saint-Denis") == ["koln", "bonn", "saint", "denis"])
    #expect(PlaceNames.components("A−B ｜ Ｃ／Ｄ long") == ["abcdlong"], "only the seven characters split")
}

// -- a file cannot end the process ------------------------------------------------------------

/// Found by the macOS job on 2026-12-09, as a bus error: a thread that is not the main one
/// has half a megabyte of stack on a Mac or a phone, and a GeoJSON file nested three
/// thousand deep overran it twice over, once in a function that called itself for each
/// level and once in Swift letting go of the value. Linux gives a thread eight megabytes
/// and saw nothing. So this reads such files on a thread as small as a Mac's.
@Test func aDeeplyNestedFileIsReadOnAThreadWithASmallStack() {
    @Sendable func nested(_ depth: Int) -> [UInt8] {
        Array(("{\"features\": [{\"date\": \"2024-05-01\", \"geometry\": {\"coordinates\": "
            + String(repeating: "[", count: depth) + "10.5, 1.25" + String(repeating: "]", count: depth)
            + "}}]}").utf8)
    }
    final class Seen: @unchecked Sendable {
        var loaded = 0
        var refused = ""
    }
    let seen = Seen()
    let done = DispatchSemaphore(value: 0)
    let thread = Thread {
        // Python reads nearly ten thousand levels; so does this, with room to spare.
        for depth in [3000, 9000] {
            seen.loaded += (try? TrackFiles.load(nested(depth), path: "t.json"))?.count ?? 0
        }
        do throws(TrackFileError) {
            _ = try TrackFiles.loadEvery(nested(9000), path: "t.json")
        } catch {
            seen.refused = error.pythonType
        }
        done.signal()
    }
    thread.stackSize = 512 << 10
    thread.start()
    done.wait()
    #expect(seen.loaded == 2 && seen.refused == "RecursionError")
}
