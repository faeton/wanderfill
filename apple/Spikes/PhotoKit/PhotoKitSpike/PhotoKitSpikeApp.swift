import Photos
import SwiftUI

@main
struct PhotoKitSpikeApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

/// One button: read the album, write the JSON. `-auto YES` runs it at launch and quits.
struct ContentView: View {
    @State private var status = "Not run yet."
    @State private var running = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("PhotoKit spike").font(.title2.bold())
            Text("Reads the album “\(Measure.albumTitle)” and a few photos of each shared album. Nothing leaves the device.")
            Text(status).foregroundStyle(.secondary).textSelection(.enabled)
            Button(running ? "Reading…" : "Read") { Task { await run() } }
                .buttonStyle(.borderedProminent)
                .disabled(running)
            Spacer()
        }
        .padding()
        .frame(maxWidth: 600, alignment: .leading)
        .task {
            if UserDefaults.standard.bool(forKey: "auto") {
                await run()
                #if os(macOS)
                NSApplication.shared.terminate(nil)
                #endif
            }
        }
    }

    @MainActor
    func run() async {
        running = true
        defer { running = false }
        let auth = await Measure.authorize()
        guard auth == .authorized || auth == .limited else {
            status = "Photo access not granted (\(auth.rawValue))."
            NSLog("[PhotoKitSpike] %@", status)
            return
        }
        let rows = await Measure.run { done, total in status = "Reading \(done + 1) of \(total)…" }
        do {
            let url = try Measure.write(rows)
            status = "\(auth == .limited ? "Limited" : "Full") access. \(rows.count) photos. Written to \(url.path)"
        } catch {
            status = "Could not write: \(error.localizedDescription)"
        }
        NSLog("[PhotoKitSpike] %@", status)
    }
}
