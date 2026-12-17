import CoreLocation
import SwiftUI

/// (0.54.14, concept H3 "Trip line with you") The at-stop card's whole trip as one line (`HereLine`): the blue "you" dot
/// at the start, each ride a chip as wide as it is long (bus orange, NS trains blue: `DS.train`), the wait at a change
/// dotted (orange when tight, with its minutes over it, pulsing once), the walk at the end dotted white, the tick where
/// you arrive, the times under it (a late ride's new time in orange). A tap on a part shows it in the panel below the
/// line (a 250 ms fade and slide): the ride with what NS says (late, cancelled with the next way, short with its coaches
/// and where to stand, ends early) and how busy it is, the change, or the walk. Looks only: what it watches and when the
/// ride starts stay the card's and `GoStore`'s.
struct HereLineView: View {
    let legs: [HereLine.Leg]
    let end: Double
    let place: String
    let tight: Int?
    var next: String? = nil
    /// "Find another way" for a ride cancelled or cut short (nil: not offered here).
    var onAnother: ((HereLine.Leg) -> Void)? = nil

    @State private var width: CGFloat = 0
    @State private var picked: String?
    @State private var turn = 0
    @State private var bob = false
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    /// The "you" dot's blue: the map's own blue for where you are (Jakob's law: the dot people know from every map).
    static let you = Color(red: 10 / 255, green: 132 / 255, blue: 1)

    private static func fmt(_ t: Double) -> String { Fmt.hhmm(Date(timeIntervalSince1970: t)) }

    private func fill(_ l: HereLine.Leg) -> Color { l.isTrain ? DS.train : DS.mode(train: false, line: l.line) }
    private func ink(_ l: HereLine.Leg) -> Color { l.isTrain ? Color(hex: HWTokens.train.text) : DS.onMode(train: false, line: l.line) }

    var body: some View {
        let w: Double = Double(width)
        let parts: [HereLine.Part] = HereLine.parts(width: w, legs: legs, end: end)
        let keys: [String] = HereLine.keys(parts)
        let shown: String = HereLine.selected(previous: picked, keys: keys, attention: HereLine.attention(legs, tight: tight))
        let detail: HereLine.Detail? = HereLine.detail(shown, legs: legs, end: end, place: place, tight: tight, next: next, fmt: Self.fmt)
        VStack(alignment: .leading, spacing: DS.s8) {
            line(parts, shown: shown)
                .frame(height: 72)
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }, action: { width = $0 })
                .padding(.horizontal, 4)
            if let d = detail {
                panel(d, another: another(shown))
                    .id("\(shown)|\(turn)")
                    .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: 6)))
            }
        }
        .animation(.easeOut(duration: 0.25), value: "\(shown)|\(turn)")
        .onAppear {
            guard !reduce else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { pulse = true }
        }
        // (power P3, 2.8, D3) the "you" dot bobs for a few seconds when it appears, then rests where it is (`CalmMotion`)
        .task {
            guard CalmMotion.moves(reduceMotion: reduce) else { return }
            bob = true
            try? await Task.sleep(nanoseconds: CalmMotion.nanos(CalmMotion.bobFor))
            guard !Task.isCancelled else { return }
            bob = false
        }
    }

    // MARK: the line

    @ViewBuilder private func line(_ parts: [HereLine.Part], shown: String) -> some View {
        let w: Double = Double(width)
        let badges: [HereLine.Badge] = HereLine.badges(parts, legs: legs, tight: tight, width: w)
        let times: [HereLine.Time] = HereLine.times(parts, legs: legs, end: end, width: w, fmt: Self.fmt)
        let hits: [HereLine.Hit] = HereLine.hits(parts, width: w)
        ZStack(alignment: .topLeading) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                segment(p, on: HereLine.key(p) == shown)
            }
            // the tick where you arrive
            RoundedRectangle(cornerRadius: 2).fill(DS.text).frame(width: CGFloat(HereLine.tick), height: 26)
                .offset(x: max(0, width - CGFloat(HereLine.tick)), y: 22)
            ForEach(badges, id: \.key) { b in badge(b) }
            // you: the blue dot at the start, "you" over it
            Text(HereLine.you).font(.system(size: 11, weight: .bold)).foregroundStyle(DS.secondary).fixedSize()
                .offset(x: -4, y: 4)
            Circle().fill(Self.you).overlay(Circle().strokeBorder(.white, lineWidth: 2))
                .frame(width: 14, height: 14)
                .offset(x: -6, y: bob ? 25 : 28)
                .animation(bob ? .easeInOut(duration: 0.6).repeatForever(autoreverses: true) : .default, value: bob)
            ForEach(Array(times.enumerated()), id: \.offset) { _, t in
                Text(t.text).font(.system(size: 12, weight: t.arrive ? .heavy : .regular)).monospacedDigit()
                    .foregroundStyle(t.late ? DS.warning : t.arrive ? DS.text : DS.secondary)
                    .strikethrough(t.cancelled)
                    .fixedSize()
                    .offset(x: CGFloat(t.x), y: 54)
            }
            // the parts you can tap: each at least 44 wide
            ForEach(hits, id: \.key) { h in hitButton(h, on: h.key == shown) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func segment(_ p: HereLine.Part, on: Bool) -> some View {
        let o: Double = on ? 1 : 0.7
        switch p.kind {
        case .lead:
            dotted(DS.legQuiet, w: p.w).offset(x: CGFloat(p.x), y: 33.5)
        case .change:
            dotted(p.leg == tight ? DS.warning : DS.legQuiet, w: p.w).opacity(o).offset(x: CGFloat(p.x), y: 33.5)
        case .walkEnd:
            dotted(DS.text, w: p.w).opacity(o).offset(x: CGFloat(p.x), y: 33.5)
        case .ride:
            if let i = p.leg, legs.indices.contains(i) {
                let l: HereLine.Leg = legs[i]
                let label: String = l.label
                let fits: Bool = Double(label.count) * 7.5 + 2 * DockLine.chipPad <= p.w
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(fill(l))
                    .frame(width: CGFloat(p.w), height: 22)
                    .overlay {
                        if fits {
                            Text(label).font(.system(size: 12, weight: .heavy)).monospacedDigit().foregroundStyle(ink(l))
                                .strikethrough(l.cancelled, color: ink(l)).lineLimit(1).fixedSize()
                        }
                    }
                    .overlay {
                        // (cancelled) struck through, end to end
                        if l.cancelled { Rectangle().fill(ink(l)).frame(height: 2).padding(.horizontal, 4) }
                    }
                    .opacity(l.cancelled ? (on ? 0.55 : 0.35) : o)
                    .offset(x: CGFloat(p.x), y: 24)
                    .animation(.easeOut(duration: 0.2), value: on)
            }
        }
    }

    private func dotted(_ c: Color, w: Double) -> some View {
        Path { q in q.move(to: CGPoint(x: 1.5, y: 1.5)); q.addLine(to: CGPoint(x: max(1.5, w - 1.5), y: 1.5)) }
            .stroke(c, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [0.1, 5]))
            .frame(width: CGFloat(max(0, w)), height: 3)
    }

    private func badge(_ b: HereLine.Badge) -> some View {
        let tightOne: Bool = b.key.hasPrefix("change:")
        return Text(b.text).font(.system(size: 11, weight: .heavy)).monospacedDigit().foregroundStyle(DS.warning)
            .lineLimit(1).fixedSize()
            .frame(width: CGFloat(b.w), height: 20)
            .background(DS.warningSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(DS.warning, lineWidth: 1))
            .background {
                // (the tight change) one soft ring, once: it's what to look at
                if tightOne {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(DS.warning, lineWidth: 2)
                        .scaleEffect(pulse ? 1.35 : 1).opacity(pulse ? 0 : (reduce ? 0 : 0.6))
                        .animation(.easeOut(duration: 1.3), value: pulse)
                }
            }
            .offset(x: CGFloat(b.x), y: 0)
            .accessibilityHidden(true)
    }

    private func hitButton(_ h: HereLine.Hit, on: Bool) -> some View {
        let d: HereLine.Detail? = HereLine.detail(h.key, legs: legs, end: end, place: place, tight: tight, next: next, fmt: Self.fmt)
        return Button {
            picked = h.key
            turn += 1
        } label: {
            Color.clear.frame(width: CGFloat(h.w), height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: CGFloat(h.x), y: 13)
        .accessibilityLabel(d.map { "\($0.title), \($0.sub)" } ?? h.key)
        .accessibilityAddTraits(on ? [.isSelected] : [])
        .accessibilityHint("Shows this part of your trip below the line")
    }

    // MARK: the part, below the line

    private func tone(_ d: HereLine.Detail) -> Color {
        switch d.tone {
        case .bus: return DS.bus
        case .train: return DS.train
        case .tight: return DS.warning
        case .change: return DS.legQuiet
        case .walk: return DS.text
        }
    }

    /// "Find another way" under a ride that's cancelled or ends before your stop.
    private func another(_ key: String) -> HereLine.Leg? {
        guard onAnother != nil, key.hasPrefix("ride:"), let i = Int(key.dropFirst(5)), legs.indices.contains(i) else { return nil }
        let l: HereLine.Leg = legs[i]
        return l.cancelled || HereLine.endsEarly(l) != nil ? l : nil
    }

    private func panel(_ d: HereLine.Detail, another: HereLine.Leg?) -> some View {
        HStack(spacing: 0) {
            tone(d).frame(width: 4)
            VStack(alignment: .leading, spacing: 4) {
                if let b = d.banner {
                    Label(b, systemImage: "xmark.octagon.fill").font(DS.subStrong).foregroundStyle(DS.warning)
                }
                Text(d.title).font(.system(size: 15, weight: .bold)).foregroundStyle(d.titleWarn ? DS.warning : DS.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(d.sub).font(.system(size: 13)).monospacedDigit().foregroundStyle(DS.secondary)
                    .strikethrough(d.banner != nil)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(d.lines.enumerated()), id: \.offset) { _, l in
                    Label {
                        Text(l.text).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: l.warn ? "exclamationmark.triangle.fill" : "info.circle")
                    }
                    .font(l.warn ? DS.footnoteStrong : DS.footnote).monospacedDigit()
                    .foregroundStyle(l.warn ? DS.warning : DS.secondary)
                }
                if let n = d.next {
                    Label(n, systemImage: "arrow.triangle.branch").font(DS.footnoteStrong).monospacedDigit().foregroundStyle(DS.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let a = another, let onAnother {
                    Button { onAnother(a) } label: {
                        Label(TrainNotice.dutch(Locale.preferredLanguages) ? "Zoek een andere weg" : "Find another way",
                              systemImage: "arrow.triangle.branch")
                            .font(DS.subStrong).foregroundStyle(DS.text)
                            .frame(minHeight: DS.hit, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Plans again from here, now, without this train")
                }
                if let l = d.load {
                    HStack(spacing: 6) {
                        // the app's busy icons (`DSCrowd`'s three people), in text and warning ink: green is for the button
                        HStack(spacing: 1) {
                            ForEach(1...3, id: \.self) { i in
                                Image(systemName: "person.fill").font(.caption2.weight(.bold))
                                    .foregroundStyle(i <= l.level ? (l.level >= 2 ? DS.warning : DS.text) : DS.divider)
                            }
                        }
                        Text("\(l.word) \u{00B7} \(l.source)").font(DS.footnote).foregroundStyle(DS.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 2)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("How busy: \(l.word), \(l.source)")
                }
            }
            .padding(.vertical, 10).padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
        }
        .background(DS.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(DS.divider, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}

/// (0.54.14) The H3 line's legs from a trip: its rides as they are now (live times, cancelled), what NS says about each
/// train (`NSStore.noticeLines`), its coaches and where it stops (`NSStore.trainSize`), NS's crowd forecast per train
/// (`NSStore.crowdLevel`) and a bus by your own answers (`BusyStore`). No new sources: the same relay calls, on the
/// background lane.
@MainActor
enum HereLegs {
    static func make(_ t: DoorTrip, ns: NSStore, sizes: [String: TrainSize]) -> [HereLine.Leg] {
        t.rides.map { leg($0, ns: ns, size: sizes[$0.id]) }
    }

    static func leg(_ r: Ride, ns: NSStore, size: TrainSize?) -> HereLine.Leg {
        let info: RailInfo? = r.isTrain ? ns.rail(r) : nil
        var l = HereLine.Leg(departure: r.departure.timeIntervalSince1970, arrival: r.arrival.timeIntervalSince1970,
                             scheduledDeparture: r.scheduledDeparture.timeIntervalSince1970,
                             scheduledArrival: r.scheduledArrival.timeIntervalSince1970, line: r.line, isTrain: r.isTrain)
        l.live = r.live
        l.cancelled = r.cancelled || info?.cancelled == true
        l.tripId = r.tripId
        l.num = r.num
        l.fromStop = Fmt.place(r.fromStop)
        l.toStop = Fmt.place(r.toStop)
        l.headsign = r.headsign.isEmpty ? "" : Fmt.place(r.headsign)
        l.platform = StopLabel.clean(info?.track) ?? r.platform
        l.walkBefore = r.walkBefore
        if r.isTrain {
            var ns2: [HereLine.Notice] = ns.noticeLines(r, exit: Fmt.place(r.toStop)).map {
                HereLine.Notice(kind: $0.kind, text: $0.text, warn: $0.warn, cut: $0.cut)
            }
            let s: TrainSize? = size ?? info?.size
            if s?.cut == true, !ns2.contains(where: { $0.kind == .shorter }) {
                ns2.append(HereLine.Notice(kind: .shorter, text: "Shortened train", warn: true))
            }
            l.notices = ns2
            l.cars = s?.cars
            if let lay = s?.layout { l.standAt = standAt(lay) }
            l.crowd = ns.crowdLevel(r)
        } else {
            l.bus = BusyStore.shared.level(r, crowd: 0)
        }
        return l
    }

    /// Where a short train stops along the platform, from NS's drawing: the letters its units cover.
    static func standAt(_ lay: TrainLayout) -> String? {
        guard let a = lay.units.map(\.x).min(), let b = lay.units.map({ $0.x + $0.w }).max() else { return nil }
        return HereLine.standAt(start: a, end: b, letters: lay.letters.map { (letter: $0.letter, x: $0.x) })
    }

    /// The trains' sizes (one ask each, kept 15 min by `NSStore`), for the coaches and where to stand.
    static func sizes(_ t: DoorTrip, ns: NSStore) async -> [String: TrainSize] {
        var out: [String: TrainSize] = [:]
        for r in t.rides where r.isTrain && !r.num.isEmpty {
            guard let code = NSStore.railCode(stopId: r.fromId, name: r.fromStop, lat: r.fromLat, lon: r.fromLon) else { continue }
            if let s = await ns.trainSize(num: r.num, code: code) { out[r.id] = s }
        }
        return out
    }

    /// A placeholder place: `NSStore.railEnds` then asks about the trains' own stations.
    static let anywhere = Place(key: "here", name: "", short: "", ids: [], coordinate: CLLocationCoordinate2D(latitude: 0, longitude: 0), spoken: "")
}
