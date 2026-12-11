#if DEBUG
import SwiftUI

/// The trip log's rows in the stops list: today's trips in a few lines of facts, the stops
/// with an alert or a tap today, why a stop marked Done had no alert, and Share and Clear.
/// Facts only: an alert, a distance or a Done is never shown as a visit.
struct RideLogSection: View {
    @ObservedObject var model: RideModel

    var body: some View {
        if let log = model.events as? RideLog { RideLogRows(log: log, running: model.running) }
    }
}

private struct RideLogRows: View {
    @ObservedObject var log: RideLog
    let running: Bool

    var body: some View {
        Section {
            if let summary = log.summary {
                facts(summary)
                ForEach(summary.stops.filter { !$0.alerts.isEmpty || !$0.marks.isEmpty }) { stop in
                    stopRow(stop)
                }
            } else {
                Text("Reading the log…").font(.caption).foregroundStyle(Brand.muted)
            }
            if let error = log.writeError {
                Text(error).font(.caption).foregroundStyle(Brand.parcel).accessibilityIdentifier("ride.log.error")
            }
            HStack(spacing: 12) {
                ShareLink(items: log.files) {
                    Label("Share log", systemImage: "square.and.arrow.up").frame(minHeight: 44)
                }
                .disabled(log.files.isEmpty)
                .accessibilityIdentifier("ride.log.share")
                Spacer(minLength: 8)
                Button(role: .destructive) { log.clearAsked = true } label: {
                    Label("Clear log", systemImage: "trash").frame(minHeight: 44)
                        .foregroundStyle(running ? Color.secondary : Color.red)
                }
                .disabled(running)
                .accessibilityIdentifier("ride.log.clear")
            }
            .buttonStyle(.borderless)
            .confirmationDialog("Clear the trip log?", isPresented: $log.clearAsked, titleVisibility: .visible) {
                Button("Clear log", role: .destructive) { log.clear() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Removes the log of every trip on this phone. Done, Later and the alerts already sent are kept.")
            }
            Text("Kept on this phone. Times, distances and GPS of trips; not a record of visits.")
                .font(.caption2).foregroundStyle(Brand.muted)
        } header: {
            Text("Trip log").accessibilityIdentifier("ride.log")
        }
        .onAppear { log.refresh() }
    }

    @ViewBuilder private func facts(_ summary: RideLogSummary) -> some View {
        if summary.sessions.isEmpty {
            Text("No trip today.").font(.callout).accessibilityIdentifier("ride.log.sessions")
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(summary.sessions.enumerated()), id: \.offset) { index, session in
                    Text(sessionLine(session, last: index == summary.sessions.count - 1))
                        .font(.callout.monospacedDigit())
                }
                Text(gpsLine(summary)).font(.caption).foregroundStyle(Brand.muted)
                Text(alertLine(summary)).font(.caption).foregroundStyle(Brand.muted)
                if summary.unreadable > 0 {
                    Text("\(summary.unreadable) unreadable \(summary.unreadable == 1 ? "line" : "lines") skipped")
                        .font(.caption).foregroundStyle(Brand.muted)
                }
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ride.log.sessions")
        }
    }

    private func stopRow(_ stop: RideLogSummary.Stop) -> some View {
        let id = stop.order.map(String.init) ?? stop.id
        return VStack(alignment: .leading, spacing: 3) {
            Text(stop.order.map { "\($0) · \(stop.name)" } ?? stop.name).font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("ride.log.stop.\(id)")
            Text(stopFacts(stop)).font(.caption.monospacedDigit()).foregroundStyle(Brand.muted)
                .accessibilityIdentifier("ride.log.facts.\(id)")
            if let reason = stop.reason {
                Text("No alert: \(reason)").font(.caption).foregroundStyle(Brand.ink)
                    .accessibilityIdentifier("ride.log.reason.\(id)")
            }
        }
        .padding(.vertical, 2)
    }

    private func time(_ date: Date) -> String { date.formatted(.dateTime.hour().minute()) }

    private func sessionLine(_ session: RideLogSummary.Session, last: Bool) -> String {
        var parts: [String] = []
        if session.stop == nil && last && running {
            parts.append("\(time(session.start))–now")
        } else {
            parts.append("\(time(session.start))–\(time(session.end))" + (session.stop == nil ? " (no Stop logged)" : ""))
        }
        parts.append(RideLogSummary.duration(session.duration))
        if let start = session.batteryStart {
            parts.append("battery \(start)%" + (session.batteryEnd.map { " → \($0)%" } ?? ""))
        }
        if session.notifications == false { parts.append("notifications off") }
        return parts.joined(separator: " · ")
    }

    private func gpsLine(_ summary: RideLogSummary) -> String {
        var parts: [String] = []
        if let gap = summary.longestGap, gap >= RideLog.gapSeconds {
            parts.append("Longest without an accepted fix \(RideLogSummary.duration(gap))")
        } else {
            parts.append("No GPS gap over 30 s")
        }
        parts.append("\(summary.rejected) rejected \(summary.rejected == 1 ? "fix" : "fixes")")
        if let share = summary.backgroundShare { parts.append("\(Int((share * 100).rounded()))% in background") }
        if summary.gpsErrors > 0 { parts.append("\(summary.gpsErrors) GPS \(summary.gpsErrors == 1 ? "error" : "errors")") }
        return parts.joined(separator: " · ")
    }

    private func alertLine(_ summary: RideLogSummary) -> String {
        let count = "\(summary.alerts) \(summary.alerts == 1 ? "alert" : "alerts")"
        let repeated = summary.repeated
        if repeated.isEmpty { return summary.alerts == 0 ? count : count + ", none repeated" }
        let which = repeated.map { "stop \($0.order.map(String.init) ?? $0.name) ×\($0.alerts.count)" }
        return count + "; repeated: " + which.joined(separator: ", ")
    }

    private func stopFacts(_ stop: RideLogSummary.Stop) -> String {
        var parts = stop.alerts.map { alert in
            "Alert \(time(alert.time))" + (alert.distance.map { " at \(RideLogSummary.metres($0))" } ?? "")
        }
        if let mark = stop.lastMark {
            let label = ["done": "Done", "later": "Later", "pending": "To go"][mark.to] ?? mark.to
            parts.append("\(label) \(time(mark.time))" + (mark.distance.map { " at \(RideLogSummary.metres($0))" } ?? ""))
        }
        if let closest = stop.closest { parts.append("closest accepted fix \(RideLogSummary.metres(closest))") }
        return parts.joined(separator: " · ")
    }
}
#endif
