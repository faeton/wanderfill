import Foundation
import WanderModel
#if canImport(FoundationXML)
import FoundationXML
#endif

// An XML document as `xml.etree.ElementTree.parse` gives it to `sources/files.py`: the
// elements in document order, each with its name, its attributes, and the text before
// its first child. Read with Foundation's `XMLParser`, which is libxml2 on Linux.
//
// Python reads with expat, and the two parsers do not agree on every document. Worse,
// `XMLParser` in swift-corelibs-foundation ends the process on some: it unwraps a name
// that is not UTF-8, and hands libxml2's null pointers to `strlen`. So the parser is
// never given a file's own bytes. `XMLText` decodes them first, by the encoding the file
// declares, refuses what the parser cannot be trusted with, and gives it UTF-8:
//
// - an encoding other than UTF-8, UTF-16, ISO-8859-1 and US-ASCII is refused. Python
//   reads any single-byte encoding it has a codec for (`windows-1252`, `koi8-r`);
// - a document type with declarations of its own (`<!DOCTYPE gpx [ ... ]>`) is refused.
//   An entity declared there has its text put by expat where it is referred to;
//   `XMLParser` on Linux drops the reference without a word, and the date it was part
//   of would come out shorter and be counted as one that cannot be read. A notation, or
//   an attribute list with no default, is one of the null pointers;
// - a processing instruction with nothing after its name (`<?name?>`) is refused: the
//   other null pointer;
// - bytes that are not the encoding's, and characters XML does not have, are refused
//   here and not by the parser. Python refuses them too.
//
// So a file is read as Python reads it, or refused. What is refused here and read by
// Python is the first three kinds of document above and, on Linux, one that libxml2
// refuses by itself: a single piece of text of over ten million bytes. No fixture holds
// any of them. What is malformed is malformed for both, but in other words: Python's
// `ParseError` has expat's message, line and column, and this has its own words or
// `XMLParser`'s code.

/// One element. `tag` is the name without its namespace, which is what
/// `el.tag.rsplit("}", 1)[-1]` is in Python.
struct XMLElement {
    let tag: String
    /// By the name as written. An attribute with a prefix is under `prefix:name`, so
    /// that `lat` finds only the attribute in no namespace, as `el.attrib["lat"]` does.
    let attributes: [String: String]
    /// `el.text`: the text before the first child, CDATA included, comments and
    /// processing instructions passed over. `nil` when there is none.
    var text: String?
    /// The children, as indices into `XMLTree.elements`.
    var children: [Int] = []
}

struct XMLTree {
    /// Every element in document order, the root first: `tree.iter()`.
    let elements: [XMLElement]

    struct NotWellFormed: Error {
        let message: String
    }

    /// What `XMLParser` reports and expat does not mind: a version of XML it does not
    /// know (97), a catalogue instruction (93), an `xml:lang` or `xml:space` it does not
    /// like (98, 102), a namespace name that is not an absolute URI (99, 100), and a
    /// processing instruction whose name begins with `xml` (64). libxml2 calls them
    /// warnings and Foundation passes them on as errors. Under 64 it also refuses a
    /// declaration that is not at the start, which `XMLText` has refused before it.
    static let warnings: Set<Int> = [64, 93, 97, 98, 99, 100, 102]

    static func parse(_ bytes: [UInt8]) throws(NotWellFormed) -> XMLTree {
        let text = try XMLText.utf8(bytes)
        let builder = Builder()
        // From a stream, so that the parser is fed a piece at a time. Given the whole of
        // a document at once, libxml2 refuses one of over ten million bytes.
        let parser = XMLParser(stream: InputStream(data: Data(text)))
        parser.delegate = builder
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = true
        parser.shouldResolveExternalEntities = false
        let finished = parser.parse()
        // expat's own words for it. Asked before the parser's errors: on Linux libxml2
        // reports it too (201), on a Mac `XMLParser` reads such a document without a word.
        if builder.unbound { throw NotWellFormed(message: "unbound prefix") }
        var codes = builder.errors
        if let error = parser.parserError { codes.append((error as NSError).code) }
        if let code = codes.first(where: { !warnings.contains($0) }) {
            throw NotWellFormed(message: "not well-formed (XMLParser error \(code))")
        }
        // `parse()` answers true on Linux for a document that stops in the middle, and
        // says nothing at all of one that is empty or cut after its first tag.
        guard builder.closed, builder.open.isEmpty, !builder.elements.isEmpty else {
            throw NotWellFormed(message: "no element found")
        }
        // With only such warnings reported the document was read to its end, whatever
        // `parse()` says of it.
        guard finished || !codes.isEmpty else { throw NotWellFormed(message: "not well-formed") }
        return XMLTree(elements: builder.elements)
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var elements: [XMLElement] = []
        var open: [Int] = []
        /// The element whose `text` is still being gathered: the innermost open one,
        /// until its first child starts.
        var gathering: Int?
        var closed = false
        var errors: [Int] = []
        /// A name used a prefix that no element around it declares (`<g:gpx/>`,
        /// `<trkpt a:lat="1"/>`). expat refuses the document; `XMLParser` on a Mac does
        /// not (found by the macOS job, 2026-12-09), so the prefixes are followed here.
        var unbound = false
        /// How many open elements declare each prefix, as the parser reports them.
        private var mapped: [String: Int] = ["xml": 1]
        /// The prefixes each open element declares in attributes the parser hands over as
        /// they are (`xmlns:g`), for a parser that reports none.
        private var declared: [[String]] = []

        func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI namespaceURI: String) {
            mapped[prefix, default: 0] += 1
        }

        func parser(_ parser: XMLParser, didEndMappingPrefix prefix: String) {
            mapped[prefix, default: 0] -= 1
        }

        /// The prefix of a name as written, if it has one.
        private static func prefix(of name: String) -> String? {
            guard let colon = name.firstIndex(of: ":") else { return nil }
            return String(name[..<colon])
        }

        private func noteUnbound(_ qName: String?, _ attributes: [String: String]) {
            var here: [String] = []
            for key in attributes.keys where key.hasPrefix("xmlns:") {
                here.append(String(key.dropFirst(6)))
            }
            declared.append(here)
            for prefix in here { mapped[prefix, default: 0] += 1 }
            var names = attributes.keys.filter { $0 != "xmlns" && !$0.hasPrefix("xmlns:") }
            if let qName { names.append(qName) }
            for name in names {
                if let prefix = Self.prefix(of: name), mapped[prefix, default: 0] <= 0 { unbound = true }
            }
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String])
        {
            noteUnbound(qName, attributeDict)
            let index = elements.count
            elements.append(XMLElement(tag: elementName, attributes: attributeDict))
            if let parent = open.last { elements[parent].children.append(index) }
            open.append(index)
            gathering = index
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?)
        {
            if !open.isEmpty { open.removeLast() }
            for prefix in declared.popLast() ?? [] { mapped[prefix, default: 0] -= 1 }
            gathering = nil  // what follows is the tail of this element, which nobody reads
            if open.isEmpty { closed = true }
        }

        private func add(_ text: String) {
            guard let index = gathering, !text.isEmpty else { return }
            if elements[index].text == nil {
                elements[index].text = text
            } else {
                elements[index].text!.append(text)  // in place: it comes in many pieces
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { add(string) }

        func parser(_ parser: XMLParser, foundIgnorableWhitespace whitespaceString: String) {
            add(whitespaceString)
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            add(String(decoding: CDATABlock, as: UTF8.self))
        }

        func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
            errors.append((parseError as NSError).code)
        }
    }
}

/// A document's bytes made the text the parser is given: decoded by the encoding the
/// document declares, checked, and written as UTF-8 that says it is UTF-8.
enum XMLText {
    typealias Refused = XMLTree.NotWellFormed

    static let invalid = Refused(message: "not well-formed (invalid token)")
    static let wrongEncoding = Refused(message: "encoding specified in XML declaration is incorrect")

    static func utf8(_ bytes: [UInt8]) throws(Refused) -> [UInt8] {
        func starts(_ prefix: [UInt8]) -> Bool { bytes.starts(with: prefix) }
        // UTF-16 is told as expat tells it: by a byte-order mark, or by a zero in one of
        // the first two bytes, which a document that begins with ASCII has in UTF-16 and
        // in nothing else that is read here.
        let marked = starts([0xFF, 0xFE]) || starts([0xFE, 0xFF])
        if marked || (bytes.count >= 2 && (bytes[0] == 0 || bytes[1] == 0)) {
            let little = marked ? bytes[0] == 0xFF : bytes[0] != 0
            let text = try utf16(bytes.dropFirst(marked ? 2 : 0), little: little)
            if let range = declaration(text) {
                switch name(text[range]) {
                case "utf-16": break
                case "utf-16le": if !little { throw wrongEncoding }
                case "utf-16be": if little { throw wrongEncoding }
                default: throw wrongEncoding
                }
            }
            return try written(text)
        }
        // Anything else is the encoding its declaration names, and UTF-8 when it names
        // none. The declaration is ASCII in every encoding that is read here.
        let body = Array(bytes.dropFirst(starts([0xEF, 0xBB, 0xBF]) ? 3 : 0))
        var encoding = "utf-8"
        if let range = declaration(Array(body.prefix(4096))) { encoding = name(body[range]) }
        switch encoding {
        case "utf-8":
            try validate(body)
            try trusted(body)
            return body
        case "iso-8859-1", "iso8859-1", "iso_8859-1", "latin-1", "latin1", "latin_1", "l1", "cp819":
            return try written(body.map { UInt32($0) })
        case "us-ascii", "ascii", "ansi_x3.4-1968", "utf8", "utf_8", "u8":
            // The last three are not expat's name for UTF-8. Python then asks its own
            // codec about one byte at a time, and no byte over 127 is a character alone.
            if body.contains(where: { $0 >= 0x80 }) { throw invalid }
            return try written(body.map { UInt32($0) })
        case "utf-16", "utf-16le", "utf-16be":
            throw wrongEncoding
        default:
            throw Refused(message: "an encoding this reader does not read: \(encoding)")
        }
    }

    /// Text in another encoding, written as UTF-8 with its declaration saying so.
    static func written(_ decoded: [UInt32]) throws(Refused) -> [UInt8] {
        var text = decoded
        for c in text where !isChar(c) { throw invalid }
        try trusted(text)
        if let range = declaration(text) {
            text.replaceSubrange(range, with: "UTF-8".unicodeScalars.map(\.value))
        }
        var out: [UInt8] = []
        out.reserveCapacity(text.count)
        for c in text { out.append(contentsOf: Array(String(Unicode.Scalar(c)!).utf8)) }
        return out
    }

    /// XML's `Char`: no control character but tab, line feed and carriage return, no
    /// half of a surrogate pair, and not U+FFFE or U+FFFF.
    static func isChar(_ c: UInt32) -> Bool {
        switch c {
        case 0x09, 0x0A, 0x0D, 0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF: return true
        default: return false
        }
    }

    /// Strict UTF-8, as Python decodes it, of nothing but XML's characters.
    static func validate(_ b: [UInt8]) throws(Refused) {
        var i = 0
        while i < b.count {
            let c0 = b[i]
            if c0 < 0x80 {
                if c0 < 0x20, c0 != 0x09, c0 != 0x0A, c0 != 0x0D { throw invalid }
                i += 1
                continue
            }
            // The lead byte fixes the length and the range of the second byte, which
            // keeps out overlongs, surrogates and anything past U+10FFFF.
            let need: Int, second: ClosedRange<UInt8>
            switch c0 {
            case 0xC2...0xDF: (need, second) = (1, 0x80...0xBF)
            case 0xE0: (need, second) = (2, 0xA0...0xBF)
            case 0xED: (need, second) = (2, 0x80...0x9F)
            case 0xE1...0xEF: (need, second) = (2, 0x80...0xBF)
            case 0xF0: (need, second) = (3, 0x90...0xBF)
            case 0xF4: (need, second) = (3, 0x80...0x8F)
            case 0xF1...0xF3: (need, second) = (3, 0x80...0xBF)
            default: throw invalid
            }
            guard i + need < b.count, second.contains(b[i + 1]),
                  b[(i + 2)..<(i + 1 + need)].allSatisfy({ (0x80...0xBF).contains($0) }) else { throw invalid }
            // U+FFFE and U+FFFF
            if c0 == 0xEF, b[i + 1] == 0xBF, b[i + 2] >= 0xBE { throw invalid }
            i += need + 1
        }
    }

    static func isSpace<T: BinaryInteger>(_ c: T) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D }

    /// An encoding's name as it is compared: without regard to case.
    static func name<T: BinaryInteger>(_ text: ArraySlice<T>) -> String {
        var out = String.UnicodeScalarView()
        for c in text {
            let v = UInt32(c)
            out.append(Unicode.Scalar((0x41...0x5A).contains(v) ? v + 0x20 : v) ?? "?")
        }
        return String(out)
    }

    static func utf16(_ bytes: ArraySlice<UInt8>, little: Bool) throws(Refused) -> [UInt32] {
        if bytes.count % 2 != 0 { throw Refused(message: "unclosed token") }
        var out: [UInt32] = []
        out.reserveCapacity(bytes.count / 2)
        var i = bytes.startIndex
        func unit(_ at: Int) -> UInt32 {
            little ? UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8
                : UInt32(bytes[at]) << 8 | UInt32(bytes[at + 1])
        }
        while i < bytes.endIndex {
            let u = unit(i)
            i += 2
            if (0xD800...0xDBFF).contains(u) {
                guard i < bytes.endIndex, (0xDC00...0xDFFF).contains(unit(i)) else { throw invalid }
                out.append(0x10000 + ((u - 0xD800) << 10) + (unit(i) - 0xDC00))
                i += 2
            } else if (0xDC00...0xDFFF).contains(u) {
                throw invalid
            } else {
                out.append(u)
            }
        }
        return out
    }

    /// Where the value of `encoding` stands in the XML declaration, if the text begins
    /// with one that has it. A declaration that is not written as one is left to the
    /// parser to refuse.
    static func declaration<T: BinaryInteger>(_ text: [T]) -> Range<Int>? {
        let opening = Array("<?xml".utf8)
        guard text.count > opening.count, isSpace(text[opening.count]),
              zip(text, opening).allSatisfy({ $0 == $1 }) else { return nil }
        var i = opening.count
        var encoding: Range<Int>?
        while true {
            while i < text.count, isSpace(text[i]) { i += 1 }
            if i + 1 < text.count, text[i] == 0x3F, text[i + 1] == 0x3E { return encoding }
            let from = i
            while i < text.count, text[i] >= 0x61, text[i] <= 0x7A { i += 1 }
            let key = name(text[from..<i])
            while i < text.count, isSpace(text[i]) { i += 1 }
            guard i < text.count, text[i] == 0x3D, !key.isEmpty else { return nil }
            i += 1
            while i < text.count, isSpace(text[i]) { i += 1 }
            guard i < text.count, text[i] == 0x22 || text[i] == 0x27 else { return nil }
            let quote = text[i]
            i += 1
            let value = i
            while i < text.count, text[i] != quote { i += 1 }
            guard i < text.count else { return nil }
            if key == "encoding", encoding == nil { encoding = value..<i }
            i += 1
        }
    }

    /// Refuse what the parser cannot be trusted with: text that does not begin with a
    /// tag, a processing instruction with no data, a document type with declarations.
    ///
    /// The text is searched without being parsed, so a comment or a CDATA section that
    /// holds `<?name?>` or `<!DOCTYPE x [` is refused with the rest: it errs to refusing.
    static func trusted<T: BinaryInteger>(_ text: [T]) throws(Refused) {
        guard let first = text.first(where: { !isSpace($0) }) else {
            throw Refused(message: "no element found")
        }
        if first != 0x3C { throw invalid }
        func at(_ k: Int) -> T { k < text.count ? text[k] : 0 }
        let doctype = Array("!DOCTYPE".utf8)
        var i = 0
        while i < text.count {
            guard text[i] == 0x3C else {  // <
                i += 1
                continue
            }
            if at(i + 1) == 0x3F {  // <?
                var k = i + 2
                while k < text.count, !isSpace(text[k]), !(text[k] == 0x3F && at(k + 1) == 0x3E) {
                    k += 1
                }
                // `xml` in any case is the declaration's name, and stands only at the very
                // start, in lower case. Both parsers refuse it anywhere else, and libxml2
                // does so under the number it gives a mere warning (see `warnings`).
                let target = text[(i + 2)..<k]
                if name(target) == "xml", i != 0 || !zip(target, "xml".utf8).allSatisfy({ $0 == $1 }) {
                    throw Refused(message: "XML or text declaration not at start of entity")
                }
                if k < text.count, text[k] == 0x3F {
                    throw Refused(message: "a processing instruction with no data, which this "
                        + "reader cannot take")
                }
                i = k
            } else if zip(text[(i + 1)...], doctype).allSatisfy({ $0 == $1 }),
                      text.count - i - 1 >= doctype.count
            {
                var k = i + 1 + doctype.count
                // A system literal may hold a `>` (`SYSTEM "a>b"`): a quoted literal is
                // passed over whole, or the `[` after it would go unseen.
                while k < text.count, text[k] != 0x3E, text[k] != 0x5B {
                    if text[k] == 0x22 || text[k] == 0x27 {
                        let quote = text[k]
                        k += 1
                        while k < text.count, text[k] != quote { k += 1 }
                    }
                    k += 1
                }
                if at(k) == 0x5B {
                    throw Refused(message: "a document type with declarations of its own, which "
                        + "this reader does not take")
                }
                i = k
            } else {
                i += 1
            }
        }
    }
}
