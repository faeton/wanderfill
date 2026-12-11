#if DEBUG
import CoreLocation
import SwiftUI

/// Distance, direction and conditions of a stop in its detail (its own Section, or nothing).
///
/// From the trip's current fix only: with no session there is no fix, and the section says
/// how to get one. Distance and direction are facts about two coordinates; nothing here
/// says the owner is at the place or has been there.
struct RideApproachSection: View {
    @ObservedObject var model: RideModel
    let stop: RideStop
    @StateObject private var compass = RideHeadingTracker()

    var body: some View {
        if !stop.isReference {
            Section {
                content
                pinFacts
            } header: {
                Text("Approach")
            }
            .onAppear { compass.set(active: model.running) }
            .onDisappear { compass.set(active: false) }
            .onChange(of: model.running) { _, running in compass.set(active: running) }
            .dynamicTypeSize(Self.testTypeSize)
        }
    }

    /// The largest text size for this section alone, in the simulator's UI tests
    /// (`-rideApproachLargestText`): at that size for the whole app, the trip's controls
    /// leave no room to reach a stop's row, which is the layout's to solve, not this one's.
    private static var testTypeSize: ClosedRange<DynamicTypeSize> {
        #if targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-rideUITest"), args.contains("-rideApproachLargestText") {
            return .accessibility5 ... .accessibility5
        }
        #endif
        return DynamicTypeSize.xSmall ... DynamicTypeSize.accessibility5
    }

    @ViewBuilder private var content: some View {
        if !model.running {
            Label("No position while the trip is stopped. Start trip to see the distance and direction from here.",
                  systemImage: "location.slash")
                .font(.callout).foregroundStyle(Brand.muted)
                .accessibilityIdentifier("ride.approach.none")
        } else if let fix = model.fix {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let targets = RideApproach.targets(stop.places, latitude: fix.coordinate.latitude,
                                                   longitude: fix.coordinate.longitude)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(targets.enumerated()), id: \.element.id) { index, place in
                        let reading = RideApproach.reading(
                            fixLatitude: fix.coordinate.latitude, fixLongitude: fix.coordinate.longitude,
                            accuracy: fix.horizontalAccuracy, age: context.date.timeIntervalSince(fix.timestamp),
                            place: place.coordinate, heading: compass.upright ? compass.heading?.degrees : nil)
                        if index == 0 {
                            if targets.count > 1 { Text(place.displayName).font(.headline).foregroundStyle(Brand.ink) }
                            primary(reading)
                            fixLine(reading)
                        } else {
                            secondary(place, reading)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        } else {
            Label("Waiting for an accurate GPS fix (±\(Int(RideAlertGate.worstAccuracy)) m or better).",
                  systemImage: "location")
                .font(.callout).foregroundStyle(Brand.muted)
                .accessibilityIdentifier("ride.approach.waiting")
        }
    }

    /// The arrow and the distance, as large as the width allows.
    private func primary(_ reading: RideApproach.Reading) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 16) {
                arrow(reading)
                numbers(reading)
            }
            VStack(alignment: .leading, spacing: 8) {
                arrow(reading)
                numbers(reading)
            }
        }
    }

    @ViewBuilder private func arrow(_ reading: RideApproach.Reading) -> some View {
        if let turn = reading.arrow {
            ZStack {
                Circle().fill(Brand.sheet)
                Circle().strokeBorder(Brand.ink, lineWidth: 3)
                Image(systemName: "location.north.fill")
                    .resizable().scaledToFit()
                    .padding(22)
                    .foregroundStyle(Brand.ink)
                    .rotationEffect(.degrees(turn))
            }
            .frame(width: 112, height: 112)
            .accessibilityElement()
            .accessibilityLabel(Self.turnWords(turn))
            .accessibilityIdentifier("ride.approach.arrow")
        }
    }

    private func numbers(_ reading: RideApproach.Reading) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(reading.distanceText)
                .font(.system(.largeTitle, design: .rounded).weight(.bold))
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ride.approach.distance")
            if let word = reading.word {
                Text(word.capitalized(with: Locale(identifier: "en_US_POSIX")))
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Brand.ink)
                    .accessibilityLabel("To the \(word)")
                    .accessibilityIdentifier("ride.approach.direction")
            } else {
                Text("Too close to tell the direction")
                    .font(.callout).foregroundStyle(Brand.muted)
                    .accessibilityIdentifier("ride.approach.direction")
            }
        }
    }

    @ViewBuilder private func fixLine(_ reading: RideApproach.Reading) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(reading.fixText).font(.callout.monospacedDigit()).foregroundStyle(Brand.ink)
                .accessibilityIdentifier("ride.approach.accuracy")
            if reading.oldFix {
                Text("An old fix: the distance may be out of date.").font(.callout).foregroundStyle(Brand.parcel)
            }
            if !reading.withinError, reading.distance < pinPrecision {
                Text("The pin itself is only good to about \(RideApproach.distanceText(pinPrecision)).")
                    .font(.callout).foregroundStyle(Brand.ink)
            }
            if reading.word != nil {
                Text(compassLine).font(.caption).foregroundStyle(Brand.muted)
                    .accessibilityIdentifier("ride.approach.compass")
            }
        }
    }

    private var compassLine: String {
        guard compass.upright else { return "Hold the phone upright for the arrow; the direction is from north." }
        guard let heading = compass.heading else {
            return "No compass reading: the direction is from north, not from where the phone points."
        }
        let north = heading.isTrue ? "true north" : "magnetic north"
        if heading.accuracy > 30 {
            return "Compass unsure (±\(Int(heading.accuracy))°): move the phone in a figure eight. Arrow from \(north)."
        }
        return "Arrow from the top of the phone · compass ±\(Int(heading.accuracy))°, \(north)."
    }

    private func secondary(_ place: RidePlace, _ reading: RideApproach.Reading) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(place.displayName).font(.subheadline.weight(.semibold)).foregroundStyle(Brand.ink)
            Text([reading.distanceText, reading.word].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(Brand.ink)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ride.approach.other")
    }

    /// The coarsest decimals among the stop's pins.
    private var decimals: Int {
        stop.places.filter { !$0.isReference }
            .map { RideApproach.decimals(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) }
            .min() ?? 0
    }
    private var pinPrecision: Double { RideApproach.precisionMetres(decimals: decimals) }

    /// What the pin is and what the notes say about getting there.
    @ViewBuilder private var pinFacts: some View {
        let places = stop.places.filter { !$0.isReference }
        VStack(alignment: .leading, spacing: 4) {
            Text("The catalogue's pin for the object, not an entrance or parking.")
                .font(.callout).foregroundStyle(Brand.ink)
            Text(RideApproach.precisionText(decimals: decimals) + ".")
                .font(.callout).foregroundStyle(Brand.muted)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ride.approach.pin")
        if let first = places.lazy.compactMap({ RideApproach.conditions($0.notes) }).first {
            VStack(alignment: .leading, spacing: 4) {
                Text("From the imported notes, not rechecked").font(.caption).foregroundStyle(Brand.muted)
                Text(first).font(.callout).foregroundStyle(Brand.ink).lineLimit(4)
                Text("All notes are below.").font(.caption).foregroundStyle(Brand.muted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ride.approach.conditions")
        }
    }

    static func turnWords(_ turn: Double) -> String {
        let n = Int(abs(turn).rounded())
        if n <= 10 { return "Ahead" }
        if n >= 170 { return "Behind" }
        return "\(n) degrees to the \(turn < 0 ? "left" : "right")"
    }
}
#endif
