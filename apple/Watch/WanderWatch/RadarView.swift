import SwiftUI

/// The dark values of the phone's `Brand` (apple/App/Wanderfill/Brand.swift): a watch face
/// is always dark, and few colours read in sunlight.
enum WatchPalette {
    static let ink = Color(red: 0xE6 / 255, green: 0xEC / 255, blue: 0xE7 / 255)
    static let parcel = Color(red: 0xE5 / 255, green: 0x7B / 255, blue: 0x4C / 255)
    static let river = Color(red: 0x6F / 255, green: 0xB3 / 255, blue: 0xB5 / 255)
    static let contour = Color(red: 0x34 / 255, green: 0x40 / 255, blue: 0x3A / 255)
    static let muted = Color(red: 0xA3 / 255, green: 0xAF / 255, blue: 0xA8 / 255)
    /// Warnings only: north-up, an old or rough fix, no position. (Near the phone map's
    /// visited fill; nothing on the watch means visited, but see the lane's report.)
    static let warn = Color(red: 0xF2 / 255, green: 0xC9 / 255, blue: 0x4C / 255)
}

/// The radar screen: the dial, the nearest stop in words, and a way to the list.
struct RadarScreen: View {
    @ObservedObject var model: RadarModel
    @State private var crown = Double(RadarGeometry.defaultRangeIndex)

    var body: some View {
        let snap = model.snapshot
        VStack(spacing: 0) {
            ZStack {
                RadarDial(snap: snap)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(dialLabel(snap))
                    .accessibilityIdentifier("radar.dial")
                centreMessage(snap)
            }
            .focusable()
            .digitalCrownRotation($crown, from: 0, through: Double(RadarGeometry.ranges.count - 1), by: 1,
                                  sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: crown) { _, value in model.crown(value) }
            nearestLine(snap)
                .padding(.bottom, 6)
        }
        .ignoresSafeArea(edges: .bottom)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { model.path.append(.list) } label: { Image(systemName: "list.bullet") }
                    .accessibilityLabel("Stops")
                    .accessibilityIdentifier("radar.list")
            }
        }
        .onAppear { crown = Double(model.rangeIndex) }
    }

    @ViewBuilder private func centreMessage(_ snap: RadarSnapshot) -> some View {
        switch snap.status {
        case .noTrip:
            message("No trip on the watch", "Start a trip on the phone to send today's stops.")
        case .allDone(let count):
            message("No stops to go", "\(count) set Done or Later on the phone.")
        case .noPosition:
            message(snap.quality.note ?? "No position", "Stops are not placed without a current fix.")
        case .radar:
            EmptyView()
        }
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.headline).foregroundStyle(WatchPalette.warn)
            Text(detail).font(.footnote).foregroundStyle(WatchPalette.muted)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 22)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.85)))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("radar.message")
    }

    @ViewBuilder private func nearestLine(_ snap: RadarSnapshot) -> some View {
        if let near = snap.nearest {
            Button { model.path.append(.stop(near.id)) } label: {
                VStack(spacing: 0) {
                    Text(near.name)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(WatchPalette.parcel.opacity(snap.dimmed ? 0.6 : 1))
                        .lineLimit(1).minimumScaleFactor(0.75)
                    Text(detailLine(near, snap))
                        .font(.system(size: 15, weight: .medium).monospacedDigit())
                        .foregroundStyle(snap.dimmed ? WatchPalette.warn : WatchPalette.ink)
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Shows the stop's direction and access notes")
            .accessibilityIdentifier("radar.nearest")
        }
    }

    /// "230 m · ahead left"; with a poor fix the warning takes the direction's place,
    /// since a direction from it is the thing least to be trusted.
    private func detailLine(_ near: RadarDot, _ snap: RadarSnapshot) -> String {
        if let warning = snap.quality.shortNote { return "~\(near.distanceText) · \(warning)" }
        switch snap.heading {
        case .headingUp: return "\(near.distanceText) · \(RadarGeometry.relativeWord(near.relative))"
        case .northUp(.noCompass): return "\(near.distanceText) · \(RadarGeometry.compassWord(near.bearing))"
        case .northUp(.uncalibrated):
            return "\(near.distanceText) · \(RadarGeometry.compassWord(near.bearing)) · calibrate"
        }
    }

    private func dialLabel(_ snap: RadarSnapshot) -> String {
        var parts = ["Radar, range \(RadarGeometry.distanceText(snap.range, exact: true))"]
        if snap.status == .radar {
            parts.append("\(snap.dots.count) stops within range, \(snap.marks.count) beyond")
        }
        parts += snap.notes
        return parts.joined(separator: ". ")
    }
}

/// The dial itself, painted from the snapshot.
struct RadarDial: View {
    let snap: RadarSnapshot

    var body: some View {
        Canvas { context, size in
            let r = min(size.width, size.height) / 2 - 8
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            func at(_ x: Double, _ y: Double, _ scale: Double = 1) -> CGPoint {
                CGPoint(x: c.x + x * r * scale, y: c.y + y * r * scale)
            }
            func circle(_ p: CGPoint, _ radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2))
            }
            let placing = snap.status == .radar
            let fade = snap.dimmed ? 0.45 : 1.0

            // Rings, and their distances on the axis behind the wearer, where a label
            // hides the least that matters.
            for ring in snap.rings {
                context.stroke(circle(c, r * ring.fraction), with: .color(WatchPalette.contour),
                               lineWidth: ring.fraction == 1 ? 2 : 1.2)
            }
            if placing {
                for ring in snap.rings {
                    let p = at(0, ring.fraction)
                    let label = context.resolve(Text(ring.label).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(WatchPalette.muted))
                    let size = label.measure(in: CGSize(width: 200, height: 40))
                    let pill = CGRect(x: p.x - size.width / 2 - 3, y: p.y - size.height / 2,
                                      width: size.width + 6, height: size.height)
                    context.fill(Path(roundedRect: pill, cornerRadius: size.height / 2), with: .color(.black))
                    context.draw(label, at: p)
                }
            }

            // North on the rim, turning with the wrist. When the dial cannot turn, a
            // capsule on the top of the rim says so instead; dots are drawn over it.
            let lines = snap.heading.dialLines
            if snap.heading.degrees != nil {
                let na = snap.north * .pi / 180
                let np = at(sin(na), -cos(na), 1)
                context.fill(circle(np, 8), with: .color(.black))
                context.draw(Text("N").font(.system(size: 14, weight: .bold))
                    .foregroundStyle(WatchPalette.river), at: np)
            }
            if !lines.isEmpty {
                let words = snap.heading.degrees == nil ? ["N  " + lines[0]] + lines.dropFirst() : lines
                let texts = words.map {
                    context.resolve(Text($0).font(.system(size: 13, weight: .bold)).foregroundStyle(.black))
                }
                let boxes = texts.map { $0.measure(in: CGSize(width: 400, height: 40)) }
                let width = boxes.map(\.width).max() ?? 0, height = boxes.map(\.height).reduce(0, +)
                let top = at(0, -1).y - (boxes.first?.height ?? 0) / 2
                let pill = CGRect(x: c.x - width / 2 - 6, y: top - 1, width: width + 12, height: height + 2)
                context.fill(Path(roundedRect: pill, cornerRadius: min(pill.height / 2, 9)), with: .color(WatchPalette.warn))
                var y = top
                for (text, box) in zip(texts, boxes) {
                    context.draw(text, at: CGPoint(x: c.x, y: y + box.height / 2)); y += box.height
                }
            }
            let northUp = snap.heading.degrees == nil

            // How far the fix may be off, as a disc around the wearer.
            if placing, snap.accuracyFraction > 0.04 {
                context.fill(circle(c, r * snap.accuracyFraction), with: .color(WatchPalette.river.opacity(0.18)))
            }

            guard placing else { return }
            // The wearer: an arrow pointing the way they face, or a plain dot when north-up.
            if northUp {
                context.fill(circle(c, 4), with: .color(WatchPalette.ink))
            } else {
                var arrow = Path()
                arrow.move(to: CGPoint(x: c.x, y: c.y - 8))
                arrow.addLine(to: CGPoint(x: c.x + 5.5, y: c.y + 6))
                arrow.addLine(to: CGPoint(x: c.x, y: c.y + 3))
                arrow.addLine(to: CGPoint(x: c.x - 5.5, y: c.y + 6))
                arrow.closeSubpath()
                context.fill(arrow, with: .color(WatchPalette.ink))
            }

            // Beyond the range: a tick on the rim in their direction.
            for mark in snap.marks {
                let a = mark.relative * .pi / 180
                var tick = Path()
                tick.move(to: at(sin(a), -cos(a), 0.9))
                tick.addLine(to: at(sin(a), -cos(a), 1.08))
                context.stroke(tick, with: .color((mark.nearest ? WatchPalette.parcel : WatchPalette.ink).opacity(fade)),
                               style: StrokeStyle(lineWidth: mark.nearest ? 5 : 3, lineCap: .round))
            }
            // Within the range: dots, the nearest larger, ringed and in colour.
            for dot in snap.dots.reversed() {
                let p = at(dot.position.x, dot.position.y)
                if dot.nearest {
                    context.fill(circle(p, 7), with: .color(WatchPalette.parcel.opacity(fade)))
                    context.stroke(circle(p, 10), with: .color(WatchPalette.parcel.opacity(fade)), lineWidth: 2)
                } else {
                    context.fill(circle(p, 5), with: .color(WatchPalette.ink.opacity(fade)))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
