// What the catalogue says about each series object, kept on the device (the owner,
// 2026-12-09: "descriptions loading for objects, cached on devices").
//
// The text comes with the series lists the app reads for the ticks anyway (`/ajax/V2/`
// `seriesSingle`, `items2[].description` and `.link`): no request is made for it. Each
// series read writes its file in Caches, which iOS may empty; then the text comes back
// with the next read of that series. Public catalogue text only, nothing of the profile.
import Foundation

struct ObjectText: Codable, Sendable, Equatable {
    /// Plain text: tags taken out, entities read, blank lines collapsed.
    var description: String?
    var link: String?
}

enum ObjectTexts {
    private static func dir() -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory,
                                                    in: .userDomainMask).first else { return nil }
        let d = caches.appendingPathComponent("object-texts", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func save(_ series: Int, _ texts: [Int: ObjectText]) {
        guard let d = dir(), let data = try? JSONEncoder().encode(texts) else { return }
        try? data.write(to: d.appendingPathComponent("\(series).json"), options: .atomic)
    }

    /// Whether a series' text is on the device: one without is read again, once.
    static func has(_ series: Int) -> Bool {
        guard let d = dir() else { return false }
        return FileManager.default.fileExists(atPath: d.appendingPathComponent("\(series).json").path)
    }

    static func load(_ series: Int) -> [Int: ObjectText]? {
        guard let d = dir(),
              let data = try? Data(contentsOf: d.appendingPathComponent("\(series).json"))
        else { return nil }
        return try? JSONDecoder().decode([Int: ObjectText].self, from: data)
    }

    static func text(_ object: Int, series: Int) async -> ObjectText? {
        await Task.detached(priority: .userInitiated) { load(series)?[object] }.value
    }

    /// The catalogue's text as plain text, or nil when it says no more than the name.
    static func plain(_ raw: String?, name: String) -> String? {
        guard var s = raw else { return nil }
        s = s.replacingOccurrences(of: "<br\\s*/?>|</p>|</li>", with: "\n",
                                   options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, char) in [("&nbsp;", " "), ("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"),
                               ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">")] {
            s = s.replacingOccurrences(of: entity, with: char)
        }
        s = s.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s*\\n\\s*(\\n\\s*)*", with: "\n\n",
                                   options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let bare = name.split(separator: ":").last.map {
            $0.trimmingCharacters(in: .whitespaces) } ?? name
        if s.isEmpty || s == name || s.hasPrefix(name) && s.count < name.count + 12
            || s == bare { return nil }
        return s
    }
}
