#if DEBUG
import SwiftUI

/// What a chosen or pasted KML holds, shown before it is saved. Over a trip already on
/// the phone it shows what changes, stop by stop (`RidePlanDiff`): New, Changed, Gone,
/// and the day each stop gets. Cancel leaves everything as it was.
struct RideImportPreview: View {
    @ObservedObject var model: RideModel
    @Environment(AppModel.self) private var app

    var body: some View {
        NavigationStack {
            if let plan = model.preview, let diff = model.importDiff {
                List {
                    summary(plan, diff)
                    if !diff.isFirst && (diff.fileDaysDiffer || model.useFileDays) { days }
                    if !plan.warnings.isEmpty {
                        Section {
                            ForEach(Array(plan.warnings.enumerated()), id: \.offset) { _, warning in
                                Text(warning).font(.callout)
                            }
                        } header: { header("Warnings from the file", "exclamationmark.triangle", Brand.parcel) }
                            .accessibilityIdentifier("ride.preview.warnings")
                    }
                    if diff.isFirst {
                        Section { rows(diff.incoming, "stop", detailed: true) } header: { Text("Stops") }
                    } else {
                        if !diff.added.isEmpty {
                            Section { rows(diff.added, "new", detailed: true) } header: {
                                header("New · \(diff.added.count)", "plus.circle", Brand.river)
                            }
                        }
                        if !diff.changed.isEmpty {
                            Section { rows(diff.changed, "changed", detailed: true) } header: {
                                header("Changed · \(diff.changed.count)", "pencil.circle", Brand.river)
                            }
                        }
                        if !diff.gone.isEmpty {
                            Section { rows(diff.gone, "gone", detailed: true) } header: {
                                header("Gone · \(diff.gone.count)", "minus.circle", Brand.parcel)
                            } footer: {
                                Text("Not in the new file. Their Done and Later stay saved on this phone and come back if a later file has the stop again.")
                            }
                        }
                        if !diff.unchanged.isEmpty {
                            Section { rows(diff.unchanged, "same", detailed: false) } header: {
                                Text("Unchanged · \(diff.unchanged.count)")
                            }
                        }
                    }
                }
                .navigationTitle(diff.isFirst ? "Import preview" : "Revised plan").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if app.chrome == .top {
                        ToolbarItem(placement: .cancellationAction) { cancel(wide: false) }
                        ToolbarItem(placement: .confirmationAction) { save(diff, wide: false) }
                    }
                }
                // Where the system takes a side (the folded Duo) a scrolled sheet loses its
                // navigation bar, and Save with it: there the two are a bar under the list.
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if app.chrome != .top {
                        HStack(spacing: 12) {
                            cancel(wide: true).buttonStyle(.bordered)
                            save(diff, wide: true).buttonStyle(.borderedProminent)
                        }
                        .controlSize(.large)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        .background(Brand.sheet)
                        .overlay(alignment: .top) { Rectangle().fill(Brand.contour).frame(height: 0.5) }
                    }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func cancel(wide: Bool) -> some View {
        Button { model.cancelImport() } label: { Text("Cancel").frame(maxWidth: wide ? .infinity : nil, minHeight: wide ? 28 : nil) }
            .accessibilityIdentifier("ride.preview.cancel")
    }
    private func save(_ diff: RidePlanDiff, wide: Bool) -> some View {
        Button { model.confirmImport() } label: {
            Text(diff.isFirst ? "Save trip" : "Save").frame(maxWidth: wide ? .infinity : nil, minHeight: wide ? 28 : nil)
        }
        .accessibilityIdentifier("ride.preview.save")
        .accessibilityHint(diff.isFirst ? "Saves this trip on the phone" : "Replaces the trip's plan; keeps your marks as listed")
    }

    private func summary(_ plan: RidePlan, _ diff: RidePlanDiff) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(plan.title).font(.headline)
                Text("\(plan.places.count) places · \(plan.stops.count) stops · \(plan.routes.count) routes")
                    .font(.subheadline)
                Text("\(plan.polygons.count) park outlines · \(plan.stops.filter(\.isReference).count) area / event labels")
                    .font(.subheadline).foregroundStyle(.secondary)
            }.accessibilityElement(children: .combine)
            if diff.isFirst {
                Text("Saved on this phone as your trip. Nothing goes to your profile.")
                    .font(.callout).foregroundStyle(.secondary)
            } else if diff.changesNothing {
                Text("Same content as the trip on this phone. Saving changes nothing.")
                    .font(.callout).accessibilityIdentifier("ride.preview.identical")
            } else {
                Text("\(diff.added.count) new · \(diff.changed.count) changed · \(diff.gone.count) gone · \(diff.unchanged.count) unchanged")
                    .font(.callout.weight(.semibold)).accessibilityIdentifier("ride.preview.counts")
                Text(diff.identical ? "The plan is the same as on this phone; only the days and marks listed below change."
                     : "Replaces the trip's plan. Done, Later, days and alerts stay with their stops.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var days: some View {
        Section {
            Toggle("Use the file's days", isOn: Binding(get: { model.useFileDays }, set: { model.setUseFileDays($0) }))
                .accessibilityIdentifier("ride.preview.useFileDays")
        } footer: {
            Text(model.useFileDays ? "Stops take the day the file gives them, over the day you chose."
                 : "Off: a stop you put on a day keeps it, whatever the file says.")
        }
    }

    private func header(_ title: String, _ symbol: String, _ color: Color) -> some View {
        Label { Text(title) } icon: { Image(systemName: symbol).foregroundStyle(color) }
    }

    private func rows(_ entries: [RidePlanDiff.Entry], _ kind: String, detailed: Bool) -> some View {
        ForEach(entries) { entry in
            VStack(alignment: .leading, spacing: 3) {
                Text("\(entry.order). \(entry.name)").font(.body)
                Text(status(entry, gone: kind == "gone")).font(.subheadline).foregroundStyle(.secondary)
                if detailed {
                    ForEach(Array(lines(entry).enumerated()), id: \.offset) { _, line in
                        Text(line).font(.subheadline)
                    }
                }
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ride.preview.\(kind).\(entry.order)")
        }
    }

    private func dayName(_ index: Int) -> String { model.dayTitle(model.tripDays[min(max(index, 0), 1)]) }

    /// The day it gets and what becomes of its marks, on one line.
    private func status(_ entry: RidePlanDiff.Entry, gone: Bool) -> String {
        var parts: [String] = []
        if gone {
            parts.append("Was \(dayName(entry.day))")
        } else {
            switch entry.daySource {
            case .owner: parts.append(entry.fileDayOverruled.map { "\(dayName(entry.day)), your choice (file: \(dayName($0)))" }
                                      ?? "\(dayName(entry.day)), your choice")
            case .file: parts.append("\(dayName(entry.day)), from the file")
            case .first: parts.append(dayName(entry.day))
            }
        }
        if entry.isReference { parts.append("Area / event label"); return parts.joined(separator: " · ") }
        switch entry.state {
        case .fresh: parts.append("To go")
        case .kept(let progress): parts.append(gone ? progress.rawValue : "\(progress.rawValue), kept")
        case .restored(let progress): parts.append("\(progress.rawValue), from an earlier file")
        case .carried(let progress): parts.append("\(progress.rawValue), carried over")
        case .laterMoved: parts.append("To go (was Later; its day changes)")
        case .reset(let was):
            let marks = Set(was.filter { $0 != .pending }.map(\.rawValue)).sorted().joined(separator: " and ")
            parts.append("To go (\(marks) not carried)")
        }
        return parts.joined(separator: " · ")
    }

    /// One plain sentence per change.
    private func lines(_ entry: RidePlanDiff.Entry) -> [String] {
        entry.changes.flatMap { change -> [String] in
            switch change {
            case .renamed(let from): ["Renamed from “\(from)”"]
            case .moved(let metres): ["Pin moved \(metres >= 1000 ? String(format: "%.1f km", Double(metres) / 1000) : "\(metres) m")"]
            case .notes: ["Access notes changed"]
            case .reordered(let from, let to): ["Now stop \(to) in the order, was \(from)"]
            case .day(let from, let to): ["Day: \(dayName(from)) → \(dayName(to))"]
            case .regrouped(let from, let left, let joined):
                ["Regrouped from: \(from.joined(separator: "; "))"]
                    + (left.isEmpty ? [] : ["Left this stop: \(left.joined(separator: ", "))"])
                    + (joined.isEmpty ? [] : ["New in this stop: \(joined.joined(separator: ", "))"])
            }
        }
    }
}
#endif
