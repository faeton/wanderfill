import Photos
import SwiftUI

@main
struct PhotoKitSpikeApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @State private var status = "Not run yet."
    @State private var rows: [Measured] = []
    @State private var running = false

    var table: String { ([Measure.header] + rows.map(\.row)).joined(separator: "\n") }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Reads the album “\(Measure.albumTitle)” only. Nothing leaves the device.")
                    Text(status).foregroundStyle(.secondary)
                    Button(running ? "Reading…" : "Read the album") { Task { await run() } }
                        .disabled(running)
                    if !rows.isEmpty {
                        Button("Copy the table (no values, only present/absent)") {
                            copy(table)
                        }
                    }
                }
                ForEach(rows) { r in
                    Section("#\(r.id)") {
                        Text(r.detail).font(.caption.monospaced()).textSelection(.enabled)
                        Text(r.row).font(.caption2.monospaced()).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("PhotoKit spike")
        }
    }

    @MainActor
    func run() async {
        running = true
        defer { running = false }
        let auth = await Measure.authorize()
        guard auth == .authorized || auth == .limited else {
            status = "Photo access: \(auth.rawValue) (not granted)."
            return
        }
        status = auth == .limited ? "Limited access: only the photos picked are seen." : "Full access."
        rows = await Measure.run()
        status += " \(rows.count) photos in the album."
        if rows.isEmpty { status += " Is the album named exactly \(Measure.albumTitle)?" }
        // The committable table only: present/absent, no values.
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? table.write(to: dir.appendingPathComponent("photokit-table.md"), atomically: true,
                         encoding: .utf8)
    }

    func copy(_ s: String) {
        #if os(iOS)
        UIPasteboard.general.string = s
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        #endif
    }
}
