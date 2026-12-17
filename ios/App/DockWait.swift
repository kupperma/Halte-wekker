import SwiftUI
import UIKit

/// (0.54.0, D6) The trip dock while you wait for your trip: the countdown ring and two lines, the trip as one line, and
/// one primary button with ⋯ and ×. What it shows comes from `TripDockBar` (`DockLine`'s rules); it decides nothing.
/// Colours (each with its reason): the card is the dark surface with the divider's border (calm, it floats over the
/// map); the ring grey while there's time, green from 10 minutes (go soon), orange from 5 (hurry, the warning's colour);
/// the chips in their mode's colours (the app's own legend); green only fills the one primary button (the CTA).
struct DockWait: View {
    struct Chip {
        let ride: DockLine.Ride
        let fill: Color
        let ink: Color
        let time: String
    }
    struct MenuItem: Identifiable {
        let id = UUID()
        let title: String
        let icon: String
        var role: ButtonRole? = nil
        let action: () -> Void
    }

    let minutes: Int
    let ringLabel: String
    /// (0.54.18) The clock time the ring counts to, and whether that's the departure (at the stop): far off it says it.
    var ringTime: String = ""
    var ringAtStop = false
    let title: String
    let sub: String
    /// (0.54.24) The title is a warning ("Bus 5 due · may be late"): in the warning colour.
    var titleWarn = false
    let leave: Double
    let end: Double
    let endTime: String
    let now: Date
    let chips: [Chip]
    /// (0.54.1) Where the walker is (`DockLine.walk`: by the distance covered, else the clock; ready before you leave).
    var walk: DockLine.Walk? = nil
    let lineLabel: String
    /// "On the 305 now?" above the button, while it asks (`BoardAsk`).
    var question: String? = nil
    let primaryTitle: String?
    var primaryIcon: String? = nil
    /// (0.54.9) The primary is a state, not an action ("Waiting for the 305" at the stop): quiet, not a button.
    var primaryQuiet = false
    let primary: () -> Void
    let menu: [MenuItem]
    let open: () -> Void
    let clear: () -> Void
    /// Under the line: the standing question, the background look, NS's notices; and the short list in the buttons' place.
    var extra: AnyView? = nil
    var pick: AnyView? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title3) private var titleSize: CGFloat = 20
    @ScaledMetric(relativeTo: .subheadline) private var subSize: CGFloat = 15
    @ScaledMetric(relativeTo: .body) private var buttonSize: CGFloat = 17

    private var stacked: Bool { typeSize >= .xxLarge }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.s16) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: DS.s16) {
                    header
                    DockLineView(leave: leave, end: end, endTime: endTime, now: now, chips: chips, walk: walk)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(lineLabel)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the whole trip")
            if let extra { extra }
            if let pick { pick } else { buttons }
        }
        .padding(DS.s16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(DS.divider, lineWidth: 1))
        .dsElevation(HWTokens.elevation_e3)
    }

    // MARK: the ring and the words

    @ViewBuilder private var header: some View {
        if stacked {
            VStack(alignment: .leading, spacing: DS.s12) { ring; words }
        } else {
            HStack(alignment: .center, spacing: 14) { ring; words }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: titleSize, weight: .heavy)).monospacedDigit().foregroundStyle(titleWarn ? DS.warning : DS.text)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Text(sub).font(.system(size: subSize)).monospacedDigit().foregroundStyle(DS.secondary)
                .lineLimit(3).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var ringColor: Color {
        switch DockLine.tone(minutes) {
        case .quiet: return DS.secondary
        case .soon: return DS.accentText
        case .now: return DS.warning
        }
    }

    private var ring: some View {
        // (0.54.18, field: "5:41" over "h" ran into the stroke) the words always fit inside it: the minutes, "1 h 20", or
        // far off the time ("05:39", "leave at"), the ring empty
        let t = DockLine.face(minutes, atStop: ringAtStop, time: ringTime)
        return ZStack {
            Circle().stroke(DS.surface3, lineWidth: 6).padding(5)
            Circle().trim(from: 0, to: DockLine.faceProgress(minutes))
                .stroke(ringColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90)).padding(5)
                .animation(reduceMotion ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.6), value: minutes)
            VStack(spacing: 1) {
                Text(t.number).font(.system(size: 20, weight: .heavy)).monospacedDigit().foregroundStyle(DS.text)
                    .minimumScaleFactor(0.4).lineLimit(1).allowsTightening(true)
                if !t.unit.isEmpty {
                    Text(t.unit).font(.system(size: 10)).foregroundStyle(DS.secondary).minimumScaleFactor(0.7).lineLimit(1)
                }
            }
            // inside the stroke: the ring's 60 less its 5 padding and 6 stroke each side, a little more for the curve
            .frame(maxWidth: 34)
        }
        .frame(width: 60, height: 60)
        // the small pop each minute (not with Reduce Motion)
        .keyframeAnimator(initialValue: CGFloat(1), trigger: reduceMotion ? 0 : minutes) { v, s in v.scaleEffect(s) } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(CGFloat(1.1), duration: 0.14)
                CubicKeyframe(CGFloat(1), duration: 0.21)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ringLabel)
        .accessibilityAddTraits(.updatesFrequently)
    }

    // MARK: the buttons

    private var buttons: some View {
        VStack(alignment: .leading, spacing: DS.s8) {
            if let q = question {
                Text(q).font(.system(size: buttonSize, weight: .semibold)).foregroundStyle(DS.text)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            }
            HStack(spacing: 10) {
                if let p = primaryTitle, primaryQuiet {
                    // (0.54.9) waiting at the stop: what's going on, in the quiet surface (green is only for a tap)
                    HStack(spacing: 8) {
                        if let i = primaryIcon { Image(systemName: i).font(.system(size: buttonSize, weight: .semibold)).accessibilityHidden(true) }
                        Text(p).font(.system(size: buttonSize, weight: .semibold)).lineLimit(1).multilineTextAlignment(.center)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(DS.text)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(DS.surface2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(DS.divider, lineWidth: 1))
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.updatesFrequently)
                } else if let p = primaryTitle {
                    Button(action: primary) {
                        HStack(spacing: 8) {
                            if let i = primaryIcon { Image(systemName: i).font(.system(size: buttonSize, weight: .bold)).accessibilityHidden(true) }
                            Text(p).font(.system(size: buttonSize, weight: .bold)).lineLimit(1).multilineTextAlignment(.center)
                                .minimumScaleFactor(0.7)
                        }
                        .foregroundStyle(DS.onAccent)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(DS.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(DSPressStyle())
                } else {
                    Spacer(minLength: 0)
                }
                if !menu.isEmpty {
                    Menu {
                        ForEach(menu) { m in
                            Button(role: m.role, action: m.action) { Label(m.title, systemImage: m.icon) }
                        }
                    } label: {
                        square { HStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Circle().fill(DS.text).frame(width: 4, height: 4) } } }
                    }
                    .accessibilityLabel("More")
                    .accessibilityHint("Keep looking with the screen off, another bus, clear")
                }
                Button(action: clear) {
                    square { Image(systemName: "xmark").font(.system(size: 17, weight: .bold)).foregroundStyle(DS.text) }
                }
                .buttonStyle(DSPressStyle())
                .accessibilityLabel("Clear this trip. This stops the watching.")
            }
        }
    }

    private func square<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        c().frame(width: 52, height: 52)
            .background(DS.surface2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(DS.divider, lineWidth: 1))
            .contentShape(Rectangle())
    }
}

/// (0.54.0, D6) The trip as one line (`DockLine.parts`): the walk dotted with the walker on it, each ride a chip as
/// wide as it is long, a small gap at a change, a tick where you arrive; the times under it (a list when they'd touch).
struct DockLineView: View {
    let leave: Double
    let end: Double
    let endTime: String
    let now: Date
    let chips: [DockWait.Chip]
    var walk: DockLine.Walk? = nil

    @State private var width: CGFloat = 0
    @State private var bob = false
    @State private var breathe = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption2) private var labelSize: CGFloat = 11
    @ScaledMetric(relativeTo: .caption2) private var chipSize: CGFloat = 12

    private static func textWidth(_ s: String, size: CGFloat, weight: UIFont.Weight) -> Double {
        let f = UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        return Double(ceil((s as NSString).size(withAttributes: [.font: f]).width))
    }

    var body: some View {
        let w: Double = Double(width)
        let rides: [DockLine.Ride] = chips.map(\.ride)
        let parts: [DockLine.Part] = DockLine.parts(width: w, leave: leave, rides: rides, end: end)
        let texts: [String] = chips.map(\.time)
        let widths: [Double] = texts.map { Self.textWidth($0, size: labelSize, weight: .regular) }
        let times = DockLine.times(parts, width: w, texts: texts, widths: widths, arrive: endTime,
                                   arriveWidth: Self.textWidth(endTime, size: labelSize, weight: .regular))
        let chipFont: CGFloat = min(chipSize, 16)
        let chipH: CGFloat = chipFont + 8
        let top: CGFloat = 12
        let labelTop: CGFloat = top + chipH + 6
        let labelH: CGFloat = ceil(labelSize * 1.25)
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                    part(p, top: top, chipH: chipH, chipFont: chipFont)
                }
                // the tick where you arrive
                RoundedRectangle(cornerRadius: 2).fill(DS.text).frame(width: CGFloat(DockLine.tick), height: chipH + 8)
                    .offset(x: max(0, width - CGFloat(DockLine.tick)), y: top - 4)
                if times.fits {
                    ForEach(Array(times.labels.enumerated()), id: \.offset) { _, l in
                        Text(l.text).font(.system(size: labelSize)).monospacedDigit().foregroundStyle(DS.secondary).fixedSize()
                            .offset(x: CGFloat(l.x), y: labelTop)
                    }
                }
                walker(parts, first: times.labels.first, showYou: times.fits, labelTop: labelTop, top: top, chipH: chipH)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: times.fits ? labelTop + labelH : top + chipH + 6)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }, action: { width = $0 })
            if !times.fits {
                // (big text) the times as a list, never on top of each other
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(chips.enumerated()), id: \.offset) { _, c in
                        Text("\(c.time)  \(DockLine.name(line: c.ride.label, isTrain: c.ride.isTrain))")
                    }
                    Text("\(endTime)  Arrive")
                }
                .font(.system(size: labelSize)).monospacedDigit().foregroundStyle(DS.secondary)
            }
        }
        .padding(.horizontal, 6)
        // (power P3, 2.8, D3) the ring and the bob move for a few seconds each time the walker's state starts or
        // changes (ready, walking, waiting at the stop), then stay still: a still ring says ready or waiting, the
        // walking figure says walking, as with Reduce Motion (`CalmMotion`)
        .task(id: calmKey) {
            let moves: Bool = CalmMotion.moves(reduceMotion: reduceMotion)
            bob = moves; breathe = moves
            guard moves else { return }
            try? await Task.sleep(nanoseconds: CalmMotion.nanos(CalmMotion.loopFor))
            guard !Task.isCancelled else { return }
            bob = false; breathe = false
        }
    }

    /// (power P3, 2.8) What the walker shows: ready, walking or waiting (and Reduce Motion): its animation starts again
    /// only when this changes.
    private var calmKey: String {
        let w: DockLine.Walk = walk ?? DockLine.Walk(walked: 0, ready: now.timeIntervalSince1970 < leave, byPlace: false)
        return "\(w.ready)|\(w.waiting)|\(reduceMotion)"
    }

    @ViewBuilder private func part(_ p: DockLine.Part, top: CGFloat, chipH: CGFloat, chipFont: CGFloat) -> some View {
        switch p.kind {
        case .walk, .walkEnd:
            Path { q in q.move(to: CGPoint(x: 1.5, y: 1.5)); q.addLine(to: CGPoint(x: max(1.5, p.w - 1.5), y: 1.5)) }
                .stroke(DS.secondary, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [0.1, 6]))
                .frame(width: CGFloat(p.w), height: 3)
                .offset(x: CGFloat(p.x), y: top + chipH / 2 - 1.5)
        case .ride:
            let c: DockWait.Chip? = p.ride.flatMap { chips.indices.contains($0) ? chips[$0] : nil }
            let label: String = c.map { $0.ride.label } ?? ""
            let lw: Double = Self.textWidth(label, size: chipFont, weight: .heavy)
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(c?.fill ?? DS.surface3)
                .frame(width: CGFloat(p.w), height: chipH)
                .overlay {
                    if DockLine.chipLabelShows(chipWidth: p.w, labelWidth: lw) {
                        Text(label).font(.system(size: chipFont, weight: .heavy)).monospacedDigit().foregroundStyle(c?.ink ?? DS.text)
                            .lineLimit(1).fixedSize()
                    }
                }
                .offset(x: CGFloat(p.x), y: top)
        }
    }

    private func walking(_ w: DockLine.Walk) -> Bool { !w.ready && !w.waiting && !reduceMotion }

    @ViewBuilder private func walker(_ parts: [DockLine.Part], first: DockLine.Label?, showYou: Bool, labelTop: CGFloat, top: CGFloat, chipH: CGFloat) -> some View {
        let dep: Double = chips.first?.ride.departure ?? leave
        let w: DockLine.Walk = self.walk ?? DockLine.Walk(walked: DockLine.walked(now: now.timeIntervalSince1970, leave: leave, departure: dep),
                                                           ready: now.timeIntervalSince1970 < leave, byPlace: false)
        if let walk = parts.first(where: { $0.kind == .walk }),
           let x = DockLine.walkerX(parts, walked: w.walked) {
            let r: CGFloat = CGFloat(DockLine.walker)
            ZStack {
                // (0.54.1) ready, before you leave: a soft ring breathes out from the walker (a still ring with Reduce Motion);
                // (0.54.9) the same while it waits at the stop
                if w.ready || w.waiting {
                    Circle().stroke(DS.text.opacity(0.35), lineWidth: 2)
                        .scaleEffect(breathe ? 1.45 : 1)
                        .opacity(breathe ? 0 : 1)
                        .animation(breathe ? .easeOut(duration: 1.6).repeatForever(autoreverses: false) : .default, value: breathe)
                }
                Circle().fill(DS.text).shadow(color: .black.opacity(0.5), radius: 4, y: 2)
                Image(systemName: w.ready || w.waiting ? "figure.stand" : "figure.walk").font(.system(size: 14, weight: .bold)).foregroundStyle(DS.surface)
            }
            .frame(width: 2 * r, height: 2 * r)
            // the step bob only while walking (not ready at the start, not waiting at the stop, not with Reduce Motion)
            .offset(y: bob && walking(w) ? -3 : 0)
            .animation(bob && walking(w) ? .easeInOut(duration: 0.3).repeatForever(autoreverses: true) : .default, value: bob && walking(w))
            .offset(x: CGFloat(x) - r, y: 0)
            .animation(reduceMotion ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.8), value: x)
            .accessibilityHidden(true)
            // "you" under the walker, kept on the walk; gone near the first ride's time
            if showYou {
                let yw: Double = Self.textWidth("you", size: labelSize, weight: .regular)
                let y = DockLine.you(walkerX: x, width: yw, walk: walk, first: first)
                if y.shows {
                    Text("you").font(.system(size: labelSize)).foregroundStyle(DS.secondary).fixedSize()
                        .offset(x: CGFloat(y.x), y: labelTop)
                        .animation(reduceMotion ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.8), value: x)
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
            }
        }
    }
}
