// Writes the made-up photos the photo-layer UI test reads, into the folder given:
//
//   swift apple/Tools/sim-photos.swift <folder> [name...]
//
// With names, only those are written (`sim-photos.sh` writes and adds one at a time, so each
// is added within seconds of its time).
// Seven small JPEGs at sea off an invented spot (-27.1, -109.5), apart from the map's objects, with and without a location, a
// camera name, a camera model, `OffsetTimeOriginal` and a fresh `DateTimeOriginal`. Added to a simulator
// within the minute (`sim-photos.sh` does both), four of them are "added when taken" by
// section 9.3's rule and three are not. Nothing here is anybody's real photo or place.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".")
let only = Set(CommandLine.arguments.dropFirst(2))
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func wall(_ date: Date, _ zone: TimeZone) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = zone
    f.dateFormat = "yyyy:MM:dd HH:mm:ss"
    return f.string(from: date)
}

func write(_ name: String, at: (Double, Double)?, offset: String?, taken: Date?, make: String?,
           model: String?, shade: CGFloat) throws {
    guard only.isEmpty || only.contains(name) else { return }
    let ctx = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(CGColor(red: 0.2, green: shade, blue: 0.5, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
    let image = ctx.makeImage()!
    var exif: [CFString: Any] = [:], tiff: [CFString: Any] = [:]
    if let taken {
        // The wall clock where it was "taken": the offset's, or this Mac's when there is none,
        // which is how the simulator reads a time with no offset.
        let zone = offset.flatMap { o -> TimeZone? in
            let sign = o.hasPrefix("-") ? -1 : 1
            let p = o.dropFirst().split(separator: ":").compactMap { Int($0) }
            return p.count == 2 ? TimeZone(secondsFromGMT: sign * (p[0] * 3600 + p[1] * 60)) : nil
        } ?? .current
        exif[kCGImagePropertyExifDateTimeOriginal] = wall(taken, zone)
        exif[kCGImagePropertyExifDateTimeDigitized] = wall(taken, zone)
    }
    if let offset { exif[kCGImagePropertyExifOffsetTimeOriginal] = offset }
    if let make { tiff[kCGImagePropertyTIFFMake] = make }
    if let model { tiff[kCGImagePropertyTIFFModel] = model }
    var props: [CFString: Any] = [:]
    if !exif.isEmpty { props[kCGImagePropertyExifDictionary] = exif }
    if !tiff.isEmpty { props[kCGImagePropertyTIFFDictionary] = tiff }
    if let (lat, lon) = at {
        props[kCGImagePropertyGPSDictionary] = [
            kCGImagePropertyGPSLatitude: abs(lat), kCGImagePropertyGPSLatitudeRef: lat < 0 ? "S" : "N",
            kCGImagePropertyGPSLongitude: abs(lon), kCGImagePropertyGPSLongitudeRef: lon < 0 ? "W" : "E",
        ]
    }
    let url = out.appendingPathComponent(name)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, props as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    print(url.path)
}

let now = Date()
let old = Date(timeIntervalSince1970: 1_560_000_000)  // 2019
let cam = (make: "Apple", model: "Test Camera")
try write("IMG_0101.JPG", at: (-27.10, -109.52), offset: "-05:00", taken: now, make: cam.make, model: cam.model, shade: 0.3)
// No camera model. Every fresh one has an offset: without one the simulator's import reads
// the time in a zone of its own (Pacific on 2026-12-11), not this Mac's.
try write("IMG_0102.JPG", at: (-27.14, -109.55), offset: "-05:00", taken: now, make: nil, model: nil, shade: 0.4)
try write("IMG_0103.JPG", at: nil, offset: "-05:00", taken: now, make: cam.make, model: cam.model, shade: 0.5)
try write("glasses-0104.jpg", at: (-27.102, -109.523), offset: nil, taken: now, make: "Meta AI", model: "Test Glasses", shade: 0.6)
try write("IMG_0105.JPG", at: (-27.17, -109.58), offset: "-05:00", taken: old, make: cam.make, model: cam.model, shade: 0.7)
try write("download-0106.jpg", at: nil, offset: nil, taken: nil, make: nil, model: nil, shade: 0.8)
try write("IMG_0107.JPG", at: (-27.06, -109.50), offset: "-05:00", taken: now, make: cam.make, model: cam.model, shade: 0.9)
