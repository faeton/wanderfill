#if DEBUG
import CoreLocation
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Proof photos of a trip's places: a local checklist with pictures, never a claim.
///
/// What `Documents/ride-proofs.json` holds, beside `ride-state.json`, with small thumbnails
/// in `Documents/ride-proofs/`, so a relaunch with no network and no library permission
/// still shows them. Everything is keyed by place ID (`RidePlace.id`), which survives a
/// revised import; a stop's ID does not. A place that leaves the plan keeps its entry.
///
/// Nothing here is evidence of a visit, nothing leaves the phone, and nothing is written to
/// the photo library. The facts are read from each picture's own metadata (ImageIO), never
/// from the phone's position, and whose camera took a picture is left to the review.
struct RideProofFile: Codable, Equatable {
    var places: [String: RidePlaceProof] = [:]

    init(places: [String: RidePlaceProof] = [:]) { self.places = places }
    private enum CodingKeys: String, CodingKey { case places }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        places = try values.decodeIfPresent([String: RidePlaceProof].self, forKey: .places) ?? [:]
    }

    func proof(_ placeID: String) -> RidePlaceProof { places[placeID] ?? RidePlaceProof() }
    func status(of place: RidePlace) -> RideProofStatus { proof(place.id).status(notes: place.notes) }
    /// Over the stop's arrival points; an area or event label asks for no proof.
    func status(of stop: RideStop) -> RideProofStatus {
        let statuses = stop.places.filter { !$0.isReference }.map { status(of: $0) }
        if statuses.isEmpty || statuses.allSatisfy({ $0 == .none }) { return .none }
        return statuses.allSatisfy { $0 == .ready } ? .ready : .partial
    }
}

/// One place's pictures and the owner's own tick that its notes were followed.
struct RidePlaceProof: Codable, Equatable {
    var photos: [RideProofPhoto] = []
    var conditionsDone = false
    var conditionsAt: Date?
    /// What the tick was given against: `notesHash` of the place's notes at that moment.
    /// Nil in a file from before it was kept, read as given for the notes as they are now.
    var conditionsNotes: String?

    init() {}
    private enum CodingKeys: String, CodingKey { case photos, conditionsDone, conditionsAt, conditionsNotes }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        photos = try values.decodeIfPresent([RideProofPhoto].self, forKey: .photos) ?? []
        conditionsDone = try values.decodeIfPresent(Bool.self, forKey: .conditionsDone) ?? false
        conditionsAt = try values.decodeIfPresent(Date.self, forKey: .conditionsAt)
        conditionsNotes = try values.decodeIfPresent(String.self, forKey: .conditionsNotes)
    }
    /// The tick, for these notes: one given against other notes (a revised import) is not.
    func ticked(notes: String) -> Bool {
        conditionsDone && (conditionsNotes == nil || conditionsNotes == Self.notesHash(notes))
    }
    /// A tick that was given against notes that have since changed.
    func tickedOtherNotes(notes: String) -> Bool {
        conditionsDone && conditionsNotes != nil && conditionsNotes != Self.notesHash(notes)
    }
    /// Ready is a picture and the tick for these notes, both. Either alone is partial. Never a visit.
    func status(notes: String) -> RideProofStatus {
        switch (photos.isEmpty, ticked(notes: notes)) {
        case (false, true): .ready
        case (true, false): .none
        default: .partial
        }
    }
}

extension RidePlaceProof {
    /// The notes as the replan compares them (`RidePlanDiff.normalizedNotes`: no stop number,
    /// no day markers, no spacing), hashed, so a reorder does not unsettle a tick.
    static func notesHash(_ notes: String) -> String {
        SHA256.hash(data: Data(RidePlanDiff.normalizedNotes(notes).utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

enum RideProofStatus: Equatable { case none, partial, ready }

/// One attached picture, as the file itself describes it.
struct RideProofPhoto: Codable, Equatable, Identifiable {
    var id: String
    /// The library's identifier when the picker gave one; nothing is read through it.
    var assetID: String?
    /// The picture's own clock, `yyyy-MM-dd'T'HH:mm:ss`, as EXIF wrote it: no zone applied.
    var localTime: String?
    /// The offset EXIF gave with it, such as `-05:00`; nil when the file has none.
    var zone: String?
    var latitude: Double?
    var longitude: Double?
    var isScreenshot = false
    var attached: Date

    init(id: String = UUID().uuidString, assetID: String?, metadata: RideProofMetadata, attached: Date) {
        self.id = id; self.assetID = assetID; self.attached = attached
        localTime = metadata.localTime; zone = metadata.zone
        latitude = metadata.latitude; longitude = metadata.longitude; isScreenshot = metadata.isScreenshot
    }
    private enum CodingKeys: String, CodingKey {
        case id, assetID, localTime, zone, latitude, longitude, isScreenshot, attached
    }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        assetID = try values.decodeIfPresent(String.self, forKey: .assetID)
        localTime = try values.decodeIfPresent(String.self, forKey: .localTime)
        zone = try values.decodeIfPresent(String.self, forKey: .zone)
        latitude = try values.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try values.decodeIfPresent(Double.self, forKey: .longitude)
        isScreenshot = try values.decodeIfPresent(Bool.self, forKey: .isScreenshot) ?? false
        attached = try values.decodeIfPresent(Date.self, forKey: .attached) ?? .distantPast
    }

    var hasLocation: Bool { latitude != nil && longitude != nil }
    /// The moment, when the file gave both a time and its offset; never guessed from the phone's zone.
    var captured: Date? {
        guard let localTime, let zone, let offset = RideProofMetadata.offsetSeconds(zone),
              let clock = RideProofMetadata.clockFormatter.date(from: localTime) else { return nil }
        return clock.addingTimeInterval(TimeInterval(-offset))
    }
    /// Metres from the picture's own location to the pin, or nil when it has none.
    func distance(to pin: RideCoordinate) -> Double? {
        guard let latitude, let longitude else { return nil }
        return CLLocation(latitude: latitude, longitude: longitude).distance(from: pin.location)
    }

    /// Facts, never a judgment: "taken 10 Dec 14:02 · 40 m from the pin".
    func facts(pin: RideCoordinate) -> String {
        var parts: [String] = []
        if isScreenshot { parts.append("a screenshot") }
        if let time = RideProofMetadata.shown(localTime) {
            parts.append("taken \(time)" + (zone.map { " UTC\($0)" } ?? ""))
        } else {
            parts.append("no capture time in this picture")
        }
        if let metres = distance(to: pin) {
            parts.append("\(Self.distanceText(metres)) from the pin")
        } else {
            parts.append("no location in this picture")
        }
        let text = parts.joined(separator: " · ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }
    static func distanceText(_ metres: Double) -> String {
        // A no-break space, so a number never wraps away from its unit.
        if metres < 1000 { return "\(Int(metres.rounded()))\u{00A0}m" }
        if metres < 100_000 { return String(format: "%.1f\u{00A0}km", metres / 1000) }
        return "\(Int((metres / 1000).rounded()))\u{00A0}km"
    }
}

/// What a picture's own file says about it, read with ImageIO.
struct RideProofMetadata: Equatable, Sendable {
    var localTime: String?
    var zone: String?
    var latitude: Double?
    var longitude: Double?
    var isScreenshot = false

    /// Nil when the data is not an image ImageIO can open.
    static func read(_ data: Data) -> RideProofMetadata? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        var result = RideProofMetadata()
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        if let raw = exif[kCGImagePropertyExifDateTimeOriginal] as? String,
           let clock = exifFormatter.date(from: raw.trimmingCharacters(in: .whitespaces)) {
            result.localTime = clockFormatter.string(from: clock)
            if let zone = exif[kCGImagePropertyExifOffsetTimeOriginal] as? String, offsetSeconds(zone) != nil {
                result.zone = zone
            }
        }
        if let comment = exif[kCGImagePropertyExifUserComment] as? String,
           comment.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Screenshot") == .orderedSame {
            result.isScreenshot = true
        }
        if let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any],
           let lat = number(gps[kCGImagePropertyGPSLatitude]), let lon = number(gps[kCGImagePropertyGPSLongitude]) {
            let latitude = (gps[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased() == "S" ? -lat : lat
            let longitude = (gps[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased() == "W" ? -lon : lon
            if latitude.isFinite, longitude.isFinite, (-90...90).contains(latitude), (-180...180).contains(longitude) {
                result.latitude = latitude; result.longitude = longitude
            }
        }
        return result
    }

    /// A small JPEG, oriented, with no metadata of its own; nil when the data is no image.
    static func thumbnail(_ data: Data, maxPixels: Int = 360) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    static func offsetSeconds(_ zone: String) -> Int? {
        let text = zone.trimmingCharacters(in: .whitespaces)
        guard text.count == 6, let sign = text.first, sign == "+" || sign == "-",
              text[text.index(text.startIndex, offsetBy: 3)] == ":",
              let hours = Int(text.dropFirst().prefix(2)), let minutes = Int(text.suffix(2)),
              hours <= 14, minutes < 60 else { return nil }
        return (sign == "-" ? -1 : 1) * (hours * 3600 + minutes * 60)
    }
    /// The picture's clock as a person reads it, "10 Dec 14:02", with no zone conversion.
    static func shown(_ localTime: String?) -> String? {
        guard let localTime, let clock = clockFormatter.date(from: localTime) else { return nil }
        return shownFormatter.string(from: clock)
    }

    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init)
    }
    // Clocks are handled as faces in UTC, so no zone of the phone's is ever applied to them.
    nonisolated(unsafe) static let exifFormatter = fixed("yyyy:MM:dd HH:mm:ss")
    nonisolated(unsafe) static let clockFormatter = fixed("yyyy-MM-dd'T'HH:mm:ss")
    nonisolated(unsafe) static let shownFormatter = fixed("d MMM HH:mm")
    private static func fixed(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = format
        return formatter
    }
}

/// "Reading 3 of 10" while pictures are attached.
struct RideProofReading: Equatable {
    let number: Int
    let total: Int
}

/// The photo the owner asked to remove, held here so a fold keeps the question open.
struct RideProofRemoval: Equatable {
    let placeID: String
    let photoID: String
}

/// Reads and writes `ride-proofs.json` and its thumbnails. One per directory, shared by the
/// stop's detail and the list's badge (`shared(for:)`), so neither touches `RideModel`.
@MainActor final class RideProofStore: ObservableObject {
    @Published private(set) var file = RideProofFile()
    @Published var error: String?
    @Published var removal: RideProofRemoval?
    /// Places whose pictures are being read.
    @Published private(set) var attaching: Set<String> = []
    /// Which picture of how many is being read, per place, while attaching.
    @Published private(set) var reading: [String: RideProofReading] = [:]
    let directory: URL
    private let now: () -> Date

    init(directory: URL, now: @escaping () -> Date = Date.init) {
        // Whole seconds, as the file keeps them, so what is shown is what a relaunch reads.
        self.directory = directory; self.now = { Date(timeIntervalSince1970: now().timeIntervalSince1970.rounded(.down)) }
        load()
    }
    private static var stores: [URL: RideProofStore] = [:]
    static func shared(for directory: URL) -> RideProofStore {
        let key = directory.standardizedFileURL
        if let store = stores[key] { return store }
        let store = RideProofStore(directory: key)
        stores[key] = store
        return store
    }

    var fileURL: URL { directory.appendingPathComponent("ride-proofs.json") }
    var thumbnails: URL { directory.appendingPathComponent("ride-proofs", isDirectory: true) }
    func thumbnailURL(_ photo: RideProofPhoto) -> URL { thumbnails.appendingPathComponent("\(photo.id).jpg") }
    func proof(_ placeID: String) -> RidePlaceProof { file.proof(placeID) }

    func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do { file = try Self.decoder.decode(RideProofFile.self, from: Data(contentsOf: fileURL)) }
        catch { self.error = "Proof photos could not be read: \(error.localizedDescription)" }
    }

    /// Attaches one picture's bytes to a place; returns false when it was not added. The
    /// same library picture is not attached twice to one place.
    @discardableResult
    func attach(_ data: Data, assetID: String?, to placeID: String) -> Bool {
        if let assetID, proof(placeID).photos.contains(where: { $0.assetID == assetID }) { return false }
        guard let metadata = RideProofMetadata.read(data), let thumbnail = RideProofMetadata.thumbnail(data) else {
            error = "That file could not be read as a picture."; return false
        }
        return add(metadata: metadata, thumbnail: thumbnail, assetID: assetID, to: placeID)
    }
    /// Pictures already in memory (the tests' and the simulator feed's), one by one.
    func attach(_ pictures: [(data: Data, assetID: String?)], to placeID: String) async {
        await attach(pictures.map(\.assetID), to: placeID) { pictures[$0].data }
    }
    /// Attaches pictures one at a time, in order: each is loaded, read, thumbnailed and let
    /// go before the next is loaded, so ten large originals are never in memory together.
    /// `load` returns a picture's bytes, or nil when the library could not give them; a
    /// picture that fails is reported and the rest go on.
    func attach(_ assetIDs: [String?], to placeID: String, load: (Int) async -> Data?) async {
        attaching.insert(placeID)
        defer { attaching.remove(placeID); reading[placeID] = nil }
        for (index, assetID) in assetIDs.enumerated() {
            reading[placeID] = RideProofReading(number: index + 1, total: assetIDs.count)
            if let assetID, proof(placeID).photos.contains(where: { $0.assetID == assetID }) { continue }
            guard let data = await load(index) else {
                error = "A picture was not available from the library, so it was not attached."; continue
            }
            let read = await Task.detached(priority: .userInitiated) {
                (RideProofMetadata.read(data), RideProofMetadata.thumbnail(data))
            }.value
            guard let metadata = read.0, let thumbnail = read.1 else {
                error = "A picture could not be read, so it was not attached."; continue
            }
            add(metadata: metadata, thumbnail: thumbnail, assetID: assetID, to: placeID)
        }
    }
    @discardableResult
    private func add(metadata: RideProofMetadata, thumbnail: Data, assetID: String?, to placeID: String) -> Bool {
        let photo = RideProofPhoto(assetID: assetID, metadata: metadata, attached: now())
        do {
            try FileManager.default.createDirectory(at: thumbnails, withIntermediateDirectories: true)
            try thumbnail.write(to: thumbnailURL(photo), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch { self.error = "The photo could not be saved: \(error.localizedDescription)"; return false }
        var next = file
        next.places[placeID, default: RidePlaceProof()].photos.append(photo)
        return save(next)
    }

    func remove(photoID: String, from placeID: String) {
        guard var proof = file.places[placeID], let index = proof.photos.firstIndex(where: { $0.id == photoID }) else { return }
        let photo = proof.photos.remove(at: index)
        var next = file
        next.places[placeID] = proof
        if save(next) { try? FileManager.default.removeItem(at: thumbnailURL(photo)) }
        if removal?.photoID == photoID { removal = nil }
    }

    /// The owner's own tick that the place's notes were followed. It never touches Done.
    /// The owner's own tick that the place's notes were followed, kept with the notes it was
    /// given against. It never touches Done.
    func setConditions(_ done: Bool, for place: RidePlace) {
        var next = file
        next.places[place.id, default: RidePlaceProof()].conditionsDone = done
        next.places[place.id, default: RidePlaceProof()].conditionsAt = done ? now() : nil
        next.places[place.id, default: RidePlaceProof()].conditionsNotes = done ? RidePlaceProof.notesHash(place.notes) : nil
        save(next)
    }
    /// A tick from a file written before the notes were kept with it counts once for the
    /// notes as they are now, and from then on for those notes only.
    func adoptOldTicks(for places: [RidePlace]) {
        var next = file
        for place in places where next.places[place.id]?.conditionsDone == true && next.places[place.id]?.conditionsNotes == nil {
            next.places[place.id]?.conditionsNotes = RidePlaceProof.notesHash(place.notes)
        }
        if next != file { save(next) }
    }

    @discardableResult
    private func save(_ next: RideProofFile) -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Self.encoder.encode(next).write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            file = next
            return true
        } catch {
            self.error = "Proof could not be saved: \(error.localizedDescription)"
            return false
        }
    }
    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
#endif
