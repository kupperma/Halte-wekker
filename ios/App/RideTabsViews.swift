import CoreLocation
import SwiftUI

// (0.54.12, concept V2 "A tab per leg") Under the live part of the ride: a tab per leg (Bus 305 | IC | Bus 4) with its
// live state, the selected leg's panel (its stops with times and platforms, what NS says about it, the change after it)
// and the trip's arrival. The words and states come from `RideTabs` (pure, tested); this only draws them.
// Colours: the bus orange and NS blue for trains (brand: NS's own blue, the train token); green only on the selected tab's
// marker and on live minutes of 10 or fewer; orange (the warning) for late, short, cancelled and a tight change.

enum RideTabsLook {
    static let cardRadius: CGFloat = 18
    static let buttonRadius: CGFloat = 14
    /// The tab track's padding: the selected tab's radius is 14 − 4 (inner radius = outer − padding).
    static let trackPad: CGFloat = 4
    static let bus = Color(hex: HWTokens.bus.fill)
    static let train = Color(hex: HWTokens.train.fill)          // NS blue #0A93B5
    static let onChip = Color(hex: HWTokens.bus.text)            // dark text on both (5.1:1, 5.0:1)
    static func fill(train t: Bool) -> Color { t ? train : bus }

    static func tone(_ t: RideTabs.Tone, selected: Bool) -> Color {
        switch t {
        case .late, .warn: return DS.warning
        case .live, .ok: return selected ? DS.text : DS.secondary
        case .muted, .done: return DS.secondary
        }
    }
}

/// The leg's chip: its line on the mode's colour, 22 pt high, radius 6.
struct RideLegChip: View {
    let text: String
    let train: Bool
    var struck = false
    var body: some View {
        Text(text).font(.system(size: 13, weight: .heavy)).monospacedDigit()
            .foregroundStyle(RideTabsLook.onChip)
            .strikethrough(struck, color: RideTabsLook.onChip)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(minWidth: 30, minHeight: 22)
            .background(RideTabsLook.fill(train: train).opacity(struck ? 0.55 : 1), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// The tabs: one per leg, equal widths, the selected one on a raised plate that slides to it with a green marker.
struct RideLegTabBar: View {
    let tabs: [RideTabs.Tab]
    let pick: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let sel: Int = tabs.firstIndex(where: \.selected) ?? 0
        let n: CGFloat = CGFloat(max(1, tabs.count))
        HStack(spacing: 0) {
            ForEach(Array(tabs.enumerated()), id: \.offset) { k, t in
                Button { pick(k) } label: { cell(t) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t.aria)
                    .accessibilityAddTraits(t.selected ? [.isSelected, .isButton] : .isButton)
            }
        }
        .background(alignment: .leading) {
            GeometryReader { g in
                let w: CGFloat = g.size.width / n
                RoundedRectangle(cornerRadius: RideTabsLook.buttonRadius - RideTabsLook.trackPad, style: .continuous)
                    .fill(DS.surface3)
                    .overlay(alignment: .bottom) {
                        Capsule().fill(DS.accentText).frame(height: 3).padding(.horizontal, 16)
                    }
                    .frame(width: w, height: g.size.height)
                    .offset(x: w * CGFloat(sel))
                    .animation(reduce ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.3), value: sel)
            }
        }
        .padding(RideTabsLook.trackPad)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: RideTabsLook.buttonRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: RideTabsLook.buttonRadius, style: .continuous).stroke(DS.divider, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Legs of this trip")
    }

    private func cell(_ t: RideTabs.Tab) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                RideLegChip(text: t.chip, train: t.train, struck: t.struck)
                Text(t.at).font(.system(.subheadline, design: .default, weight: .bold)).monospacedDigit()
                    .foregroundStyle(t.selected ? DS.text : DS.secondary)
                    .strikethrough(t.struck)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Text(t.state).font(.system(.caption, design: .default, weight: .semibold)).monospacedDigit()
                .foregroundStyle(RideTabsLook.tone(t.tone, selected: t.selected))
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 56)
        .contentShape(Rectangle())
    }
}

/// One stop on the leg's line: the line in the mode's colour through a dot, the name (bold where you get on, off or
/// next), a note under it, the time and a tag on the right.
struct RideRailRow: View {
    let name: String
    var sub: String? = nil
    let time: String?
    var tag: String? = nil
    var tagColor: Color = DS.secondary
    var strong = false
    var end = false             // where you get off: a bigger dot
    var first = false
    var last = false
    var struck = false
    let color: Color

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Color.clear.frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(strong ? DS.bodyStrong : DS.body).foregroundStyle(DS.text).lineLimit(2)
                    .strikethrough(struck)
                if let sub { Text(sub).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary).lineLimit(2) }
            }
            .padding(.vertical, 6)
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 1) {
                if let time { Text(time).font(DS.bodyStrong).monospacedDigit().foregroundStyle(DS.text).strikethrough(struck) }
                if let tag { Text(tag).font(.system(.caption, design: .default, weight: .bold)).monospacedDigit().foregroundStyle(tagColor) }
            }
        }
        .frame(minHeight: 48)
        // the line and the dot behind the row, at its full height
        .background(alignment: .leading) { rail.frame(width: 14) }
        .accessibilityElement(children: .combine)
    }

    private var rail: some View {
        let d: CGFloat = end ? 14 : 12
        return GeometryReader { g in
            let h: CGFloat = g.size.height
            let top: CGFloat = first ? h / 2 : 0
            let bottom: CGFloat = last ? h / 2 : h
            ZStack(alignment: .topLeading) {
                Rectangle().fill(color).frame(width: 4, height: max(0, bottom - top)).offset(x: 5, y: top)
                Circle().fill(DS.text).frame(width: d, height: d)
                    .overlay(Circle().stroke(DS.surface, lineWidth: 2))
                    .offset(x: 7 - d / 2, y: h / 2 - d / 2)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A notice in the panel: cancelled in a clear banner, the others as a line in their colour.
struct RideTabBanner: View {
    let b: RideTabs.Banner
    var body: some View {
        let tint: Color = b.warn ? DS.warning : DS.secondary
        let icon: String = Self.icon(b)
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.subheadline.weight(.semibold)).foregroundStyle(tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(b.title).font(b.kind == "cancelled" ? DS.headline : DS.subStrong).monospacedDigit()
                    .foregroundStyle(b.kind == "late" || b.kind == "cancelled" ? DS.warning : DS.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let d = b.detail {
                    Text(d).font(DS.sub).monospacedDigit().foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(DS.s12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(b.warn ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: RideTabsLook.buttonRadius - 4, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    static func icon(_ b: RideTabs.Banner) -> String {
        switch b.kind {
        case "cancelled": return "xmark.octagon.fill"
        case "late": return "clock.badge.exclamationmark"
        case "short": return "tram.fill"
        default: return b.warn ? "exclamationmark.triangle.fill" : "info.circle"
        }
    }
}

/// The tabs, the selected leg's panel and the arrival. `current`: the stops of the leg you're on (the live list, with
/// tap-to-make-it-your-stop), drawn by the ride screen.
struct RideTabsSection<Current: View>: View {
    @EnvironmentObject var trip: TripManager
    @EnvironmentObject var ns: NSStore
    @ObservedObject private var watch = WatchStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduce
    let current: () -> Current
    @State private var picked: Int?
    @State private var pickedOn: Int?
    @State private var from = 0
    @State private var openLeg: Int?
    @State private var sizes: [String: TrainSize?] = [:]
    @State private var demoState: RideTabs.Demo = .normal

    init(@ViewBuilder current: @escaping () -> Current) { self.current = current }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { tl in
            let now: Date = tl.date
            let legs: [RideTabs.LegIn] = legsIn(now: now)
            let sel: Int = RideTabs.selected(current: trip.index, count: legs.count, picked: picked, pickedOn: pickedOn)
            let tabs: [RideTabs.Tab] = RideTabs.tabs(legs, current: trip.index, selected: sel, clock: clock, now: now.timeIntervalSince1970)
            VStack(alignment: .leading, spacing: DS.s16) {
                if trip.demo { demoPicker }
                if legs.count > 1 {
                    RideLegTabBar(tabs: tabs) { k in
                        guard k != sel else { return }
                        from = sel
                        picked = k
                        pickedOn = trip.index
                    }
                }
                if let l = legs[safe: sel] {
                    panel(l, k: sel, legs: legs, now: now)
                        .id(sel)
                        .transition(panelIn(from: from, to: sel))
                }
                arrivalCard(legs)
            }
            .animation(reduce ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.28), value: sel)
        }
        .task(id: trainKeys) { await loadSizes() }
    }

    static func border(_ t: RideTabs.Tone) -> Color {
        switch t {
        case .muted, .done: return DS.divider
        case .live, .ok: return DS.legQuiet
        case .late, .warn: return DS.warning
        }
    }

    private var clock: (Double) -> String { { Fmt.hhmm(Date(timeIntervalSince1970: $0)) } }

    /// Slides in from the side it comes from; with Reduce Motion it only fades.
    private func panelIn(from a: Int, to b: Int) -> AnyTransition {
        if reduce { return .opacity }
        let dx: CGFloat = b >= a ? 16 : -16
        return .asymmetric(insertion: .opacity.combined(with: .offset(x: dx)), removal: .opacity)
    }

    // MARK: the demo's states

    private var demoPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Demo: what NS can say about the Intercity").font(DS.footnoteStrong).foregroundStyle(DS.secondary)
            Picker("Demo state", selection: $demoState) {
                Text("Normal").tag(RideTabs.Demo.normal)
                Text("Late").tag(RideTabs.Demo.late)
                Text("Short").tag(RideTabs.Demo.short)
                Text("Cancelled").tag(RideTabs.Demo.cancelled)
                Text("Ends early").tag(RideTabs.Demo.endsEarly)
            }
            .pickerStyle(.segmented)
            .onChange(of: demoState) { _, _ in picked = 1; pickedOn = trip.index; from = 0 }
        }
    }

    // MARK: the panel

    @ViewBuilder private func panel(_ l: RideTabs.LegIn, k: Int, legs: [RideTabs.LegIn], now: Date) -> some View {
        let cur: Bool = k == trip.index
        let st = RideTabs.state(l, index: k, current: trip.index, now: now.timeIntervalSince1970)
        let gps: Int? = trip.accuracy.map { Int($0) }
        let sub: String = RideTabs.sub(l, index: k, current: trip.index, now: now.timeIntervalSince1970, gps: gps)
        let banners: [RideTabs.Banner] = RideTabs.banners(l, current: cur, clock: clock)
        let after: RideTabs.LegIn? = legs[safe: k + 1]
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(RideTabs.title(l)).font(DS.title).foregroundStyle(DS.text).strikethrough(RideTabs.isCancelled(l))
                        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Text(sub).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Text(st.text).font(DS.footnoteStrong).monospacedDigit()
                    .foregroundStyle(RideTabsLook.tone(st.tone, selected: true))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Self.border(st.tone), lineWidth: 1))
            }
            if !banners.isEmpty {
                VStack(alignment: .leading, spacing: DS.s8) { ForEach(Array(banners.enumerated()), id: \.offset) { _, b in RideTabBanner(b: b) } }
                    .padding(.top, DS.s12)
            }
            // what NS says that `RideTabs` doesn't turn into a banner of its own (e.g. "Find another way" when cut short)
            if cur || k == trip.index + 1, l.train, let r = rideFor(k) {
                TrainNoticeLines(rides: [r], onlyAction: true).padding(.top, DS.s8)
            }
            VStack(alignment: .leading, spacing: 0) {
                if cur { current() } else { stops(l, k: k) }
            }
            .padding(.top, DS.s12)
            footer(l, k: k, after: after, cur: cur)
        }
        .padding(.horizontal, DS.s16).padding(.top, 18).padding(.bottom, DS.s8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: RideTabsLook.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: RideTabsLook.cardRadius, style: .continuous).stroke(DS.divider, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    /// (travel S3a, INV-13) The change footer goes by the frame's next ride (the guide made from it, `frameGuide`); the
    /// trip's end by the frame's door end (INV-36).
    @ViewBuilder private func footer(_ l: RideTabs.LegIn, k: Int, after: RideTabs.LegIn?, cur: Bool) -> some View {
        let guide: ChangeGuide.Guide? = cur && after != nil ? trip.frameGuide : nil
        VStack(alignment: .leading, spacing: DS.s8) {
            if cur, trip.frameNotCalling, let stop = trip.leg?.to.short {      // (travel S1c: the frame's, the planned ride too)
                // (0.54.28) it doesn't stop there: no change to guide, say why (the way on is the card at the top)
                // (travel S1c review) NS's early end says why: "This train ends at Tilburg today"
                let cut: String? = trip.legRide?.to.cutAt == nil ? nil : trip.frameWords
                footerLine(RideTabs.offFooter(isTrain: l.train, stop: stop, cutWords: cut), icon: "exclamationmark.triangle.fill", warn: true)
            } else if let g = guide {
                ChangeGuideRows(guide: g, at: trip.legs[safe: k + 1]?.from.short ?? l.to)
            } else if let n = after, let c = RideTabs.change(l, n) {
                footerLine(c.text, icon: c.warn ? "exclamationmark.triangle.fill" : "arrow.up.arrow.down", warn: c.warn)
            } else if after == nil {
                footerLine(RideTabs.end(walk: walkAfter, place: trip.demo ? trip.finalName : destPlace, at: doorEnd(l), clock: clock),
                           icon: "figure.walk", warn: false)
            }
        }
        .padding(.horizontal, DS.s16).padding(.vertical, DS.s12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(DS.divider).frame(height: 1) }
        .padding(.horizontal, -DS.s16)
        .padding(.top, 6)
    }

    private func footerLine(_ text: String, icon: String, warn: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.subheadline.weight(.semibold)).foregroundStyle(warn ? DS.warning : DS.secondary).accessibilityHidden(true)
            Text(text).font(warn ? DS.subStrong : DS.sub).monospacedDigit().foregroundStyle(warn ? DS.warning : DS.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(minHeight: DS.hit)
        .accessibilityElement(children: .combine)
    }

    /// A leg you're not on: its stops from the copy of its ride saved as the trip started (`RideCache`, no new request),
    /// else where you get on and off. The first and last with their platforms; the rest fold away past 3.
    @ViewBuilder private func stops(_ l: RideTabs.LegIn, k: Int) -> some View {
        let color: Color = RideTabsLook.fill(train: l.train)
        let st = RideTabs.state(l, index: k, current: trip.index, now: Date().timeIntervalSince1970)
        let tagColor: Color = st.tone == .late || st.tone == .warn ? DS.warning : DS.secondary
        let struck: Bool = RideTabs.isCancelled(l)
        let mids: [(name: String, at: Date?)] = middleStops(k)
        let open: Bool = openLeg == k
        let fold = RideStops.list(count: mids.count, open: open)
        // (improve B18) a German bay's "Pos. 16" reads "stop 16" (`ChangeGuide.stand`)
        let firstSub: String? = ChangeGuide.stand(track: l.depPlatform, german: l.german).map { l.train ? "platform \($0)" : "stop \($0)" }
        let lastSub: String = ["get off", ChangeGuide.stand(track: l.arrPlatform, german: l.german).map { l.train ? "platform \($0)" : "stop \($0)" }]
            .compactMap { $0 }.joined(separator: " · ")
        RideRailRow(name: l.from, sub: firstSub, time: l.dep.map(clock), tag: k < trip.index ? nil : st.text, tagColor: tagColor,
                    strong: true, first: true, struck: struck, color: color)
        ForEach(Array(mids.prefix(fold.rows).enumerated()), id: \.offset) { _, m in
            RideRailRow(name: m.name, time: m.at.map { Fmt.hhmm($0) }, struck: struck, color: color)
        }
        if fold.more > 0 {
            Button { withAnimation(reduce ? nil : DS.quick) { openLeg = k } } label: {
                HStack(spacing: 12) {
                    Rectangle().fill(color).frame(width: 4).padding(.leading, 5).padding(.trailing, 5)
                    Text(RideStops.moreWords(fold.more)).font(DS.subStrong).foregroundStyle(DS.text)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: DS.hit).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(fold.more) more stops")
            .accessibilityHint("Shows every stop of this leg")
        }
        RideRailRow(name: l.to, sub: lastSub, time: l.arr.map(clock), tag: k == trip.legs.count - 1 || k < trip.index ? nil : "you get off",
                    strong: true, end: true, last: true, struck: struck, color: color)
    }

    /// The stops between where you get on and off, from the saved copy of the leg's ride.
    private func middleStops(_ k: Int) -> [(name: String, at: Date?)] {
        guard !trip.demo, let leg = trip.legs[safe: k], let id = rideFor(k)?.tripId, let r = RideCacheStore.shared.saved(id), r.stops.count > 2 else { return [] }
        let a: Int = RideCache.stop(near: GeoPoint(leg.from.coordinate), in: r) ?? 0
        let b: Int = RideCache.stop(near: GeoPoint(leg.to.coordinate), in: r, after: a) ?? (r.stops.count - 1)
        guard b > a + 1 else { return [] }
        let times: [Date?] = RideCache.times(r)
        return (a + 1..<b).map { i in (name: Fmt.stop(r.stops[i].name), at: times[i]) }
    }

    // MARK: the arrival

    private var walkAfter: Int { door?.walkAfter ?? 0 }

    /// (travel S3a, INV-36) The trip's end at the door: the frame's (`frame.trip.doorEnd`); the demo its own last leg.
    private func doorEnd(_ last: RideTabs.LegIn) -> Double? {
        if trip.demo { return last.arr.map { $0 + Double(walkAfter) * 60 } }
        return trip.frameDoorEnd?.timeIntervalSince1970
    }

    /// (0.54.27) Where the trip goes: the place Go planned to when it's this trip, else School or Home when the last
    /// stop is near one (`MyStop.placeAt`), else the trip's own name for its end.
    private var destPlace: String {
        if door != nil {
            let d: Place = GoStore.shared.dest
            if d.key == RoleLogic.homeKey { return "Home" }
            return d.key == RoleLogic.schoolKey ? RoleWords.current.school : d.short
        }
        if let to = trip.legs.last?.to {
            let mine: [(name: String, point: GeoPoint)] = [(name: RoleWords.current.school, point: Place.school.point), (name: "Home", point: Place.home.point)]
            if let p = MyStop.placeAt(GeoPoint(to.coordinate), places: mine) { return p.name }
        }
        return trip.finalName
    }

    @ViewBuilder private func arrivalCard(_ legs: [RideTabs.LegIn]) -> some View {
        if legs.count > 1, let last = legs.last {
            // (travel S3a, INV-36) the frame's door end: on one that doesn't stop at your stop none (the way on, once taken,
            // is the frame's own target), never the plan's nor `refreshEta`'s
            let at: Double? = doorEnd(last)
            // (0.54.27) the place and the stop together: "BUas" over "get off at St.Ignatiusstraat · 3 min walk"
            let words = MyStop.card(place: trip.demo ? nil : destPlace, stop: last.to, walk: walkAfter)
            let name: String = words.line
            HStack(spacing: 12) {
                Circle().strokeBorder(DS.text, lineWidth: 4).frame(width: 18, height: 18).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(words.title).font(DS.bodyStrong).foregroundStyle(DS.text)
                    Text(words.sub).font(DS.footnote).foregroundStyle(DS.secondary)
                }
                Spacer(minLength: 4)
                if let at { Text(clock(at)).font(DS.title).monospacedDigit().foregroundStyle(DS.text) }
            }
            .padding(.horizontal, DS.s16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.surface, in: RoundedRectangle(cornerRadius: RideTabsLook.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: RideTabsLook.cardRadius, style: .continuous).stroke(DS.divider, lineWidth: 1))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Arrive at \(name)\(at.map { " at \(clock($0))" } ?? "")")
        }
    }

    // MARK: the trip's legs as the tabs take them

    /// The trip chosen in Go, when it's this trip (for the walk at the end and each ride's stop ids and numbers).
    private var door: DoorTrip? {
        guard let c = GoStore.shared.chosen, let p = trip.route?.planned, c.rides.count == p.count else { return nil }
        return zip(c.rides, p).allSatisfy { $0.tripId == $1.tripId } ? c : nil
    }

    /// Leg `k` as a ride (for NS: its station, number and planned time): the next one's live ride, the chosen trip's,
    /// else the plan's.
    private func rideFor(_ k: Int) -> Ride? {
        guard let l = trip.legs[safe: k] else { return nil }
        // (travel S3a, INV-13) the frame's next ride; (S3a review) a missed one stays the plan's ride throughout (its line,
        // platform and stops; no time of its own), never mixed with the ride offered instead
        if k == trip.index + 1, trip.frameChange.map(TripManager.changeGone) != true, let n = trip.frameNextRide { return n }
        if let r = door?.rides[safe: k], trip.plannedRide(k).map({ $0.tripId == r.tripId }) ?? true { return r }
        guard let p = trip.plannedRide(k) else { return nil }
        let dep: Date = p.departure
        let sched: Date = p.scheduled ?? dep
        let arr: Date = p.arrival ?? dep
        let late: TimeInterval = dep.timeIntervalSince(sched)
        return Ride(tripId: p.tripId, line: p.line, name: p.isTrain ? Self.trainName(p.line) : p.line, isTrain: p.isTrain, departure: dep,
                    scheduledDeparture: sched, arrival: arr, scheduledArrival: arr.addingTimeInterval(-late), fromStop: l.from.name,
                    fromId: l.from.ids.first ?? "", toStop: l.to.name, platform: p.platform, live: false, cancelled: false, walkBefore: 0,
                    num: p.num, headsign: p.headsign, plannedPlatform: p.platform,
                    fromLat: l.from.coordinate.latitude, fromLon: l.from.coordinate.longitude,
                    toLat: l.to.coordinate.latitude, toLon: l.to.coordinate.longitude)
    }

    static func trainName(_ line: String) -> String {
        let t: String = Transit.trainLabel(line)
        if t == "IC" { return "Intercity" }
        if t == "SPR" { return "Sprinter" }
        return t.isEmpty ? "Train" : t
    }

    private func legsIn(now: Date) -> [RideTabs.LegIn] {
        var out: [RideTabs.LegIn] = []
        for k in trip.legs.indices { out.append(legIn(k)) }
        for k in out.indices where k + 1 < out.count { out[k].tightAfter = tight(out[k], out[k + 1], k: k) }
        if trip.demo, let f = out.first {
            return RideTabs.demoLegs(first: f, state: demoState, now: now.timeIntervalSince1970, clock: clock)
        }
        return out
    }

    private func legIn(_ k: Int) -> RideTabs.LegIn {
        let leg: Leg = trip.legs[k]
        let p: PlannedRide? = trip.plannedRide(k)
        let train: Bool = leg.mode == .train
        let cur: Bool = k == trip.index
        var line: String = p.map { $0.isTrain ? Transit.trainLabel($0.line) : $0.line } ?? ""
        if cur, let v = trip.vehicle { line = v.isTrain ? Transit.trainLabel(v.line) : v.line }
        let name: String = train ? Self.trainName(line) : (line.isEmpty ? "Bus" : "Bus \(line)")
        // (0.54.28) the one you're on doesn't stop at this leg's stop: the leg card by where it goes ("Intercity to Zwolle");
        // (travel S1c) by the frame, the planned ride too, and to where it ends today when NS says it ends early
        let ownEnd: (name: String, at: Date?)? = cur ? trip.ownEnd : nil
        let ownTo: String? = ownEnd?.name
        var l = RideTabs.LegIn(train: train, line: line, name: name, from: leg.from.short, to: ownTo ?? leg.to.short)
        l.german = Country.onlyGermany([leg.from.liveStop, leg.to.liveStop])     // (0.57.0) "live times", not NS's
        l.walkBefore = k == 0 ? 0 : (rideFor(k)?.walkBefore ?? 0)
        l.depPlatform = p?.platform
        let r: Ride? = rideFor(k)
        if cur {
            // the one you're on: its live times; late against the plan only when it is the planned one
            let same: Bool = trip.vehicle.map { v in p.map { $0.tripId == v.tripId } ?? false } ?? false
            l.dep = (trip.legFrom ?? p?.departure)?.timeIntervalSince1970
            // (travel S1c, INV-01) the frame's arrival, scheduled time, delay and label (`TC.Project.tab`)
            let tab: TC.Project.Tab? = trip.rideTab
            l.arr = tab?.arrival.map { Double($0) }
            if let e = ownEnd { l.arr = e.at?.timeIntervalSince1970 }   // (0.54.28) its own
            // (0.54.26) live also by its live times alone (a train by its timetable's way, NS's time at your stop)
            l.tracked = trip.legTracked
            l.live = trip.legLive
            if same, let p {
                let sched: Date = p.scheduled ?? p.departure
                l.schedDep = sched.timeIntervalSince1970
                l.schedArr = p.arrival.map { $0.addingTimeInterval(-p.departure.timeIntervalSince(sched)).timeIntervalSince1970 }
            }
            // (0.54.25) "+N" only from live data or the stops it passed late, never from the distance left or the
            // timetable; (travel S1c, ride-8) the frame's delay and label, the same as the lock screen's
            if let x = tab {
                l.schedArr = x.scheduled.map { Double($0) }
                l.shown = RideTabs.Shown(delay: x.delay, label: x.label ?? "", stale: x.stale, calling: x.calling)
            }
            l.arrPlatform = ownTo == nil ? trip.arrivePlatform : nil
        } else if let r {
            l.dep = r.departure.timeIntervalSince1970
            l.schedDep = r.scheduledDeparture.timeIntervalSince1970
            l.arr = r.arrival.timeIntervalSince1970
            l.schedArr = r.scheduledArrival.timeIntervalSince1970
            l.live = k == trip.index + 1 && r.live
            l.cancelled = k > trip.index && r.cancelled
            l.depPlatform = r.platform ?? p?.platform
        }
        // (travel S3a, INV-13) tab k+1: the frame's next ride, its line and its own times (a missed one shows none)
        if k == trip.index + 1, let x = trip.frameNext { nextTab(&l, x, dep: trip.frameChange?.ride.dep) }
        if let r, let s = RideCacheStore.shared.saved(r.tripId), let i = RideCache.stop(near: GeoPoint(leg.to.coordinate), in: s), l.arrPlatform == nil {
            l.arrPlatform = s.stops[i].platform
        }
        if train, k >= trip.index, let r { addRail(&l, r, leg: leg, cur: cur, framed: k == trip.index + 1 && trip.frameNext != nil) }
        if k > trip.index, RideTabs.isCancelled(l) { l.alternative = alternative(k) }
        return l
    }

    /// (travel S3a, INV-13) Tab k+1 from the frame (`TC.Project.next`): the next ride's line, its departure (`d`, its
    /// own source) and arrival while it is to come; a missed ride shows no time of its own.
    private func nextTab(_ l: inout RideTabs.LegIn, _ x: TC.Project.Next, dep d: TC.TimeView?) {
        let train: Bool = x.kind == .train
        let pending: Bool = TC.Change.counted(x.call)
        l.line = train ? Transit.trainLabel(x.line) : x.line
        l.name = train ? Self.trainName(l.line) : (l.line.isEmpty ? "Bus" : "Bus \(l.line)")
        l.dep = x.dep.map(Double.init)
        l.schedDep = pending ? d?.scheduled.map(Double.init) : nil
        l.arr = x.arr.map(Double.init)
        l.schedArr = nil
        l.live = pending && d?.source == .live
        // (travel S3b, parity with Android) its words from the frame: missed, may have left, look out, on it (cancelled:
        // struck); while counted down "on time" only for a live time, "last known" for a lent one
        if x.call == TC.Change.cancelled {
            l.cancelled = true
        } else if !pending {
            l.shown = RideTabs.Shown(delay: nil, label: Self.nextWord(x.call))
        } else if let d {
            l.shown = RideTabs.Shown(delay: d.delayMin, label: d.label, stale: d.source == .lastLive)
        }
    }

    /// (travel S3b) Tab k+1's word for a call that isn't counted down (`TC.Change`).
    static func nextWord(_ call: String) -> String {
        switch call {
        case TC.Change.maybe: return RideTabs.maybeWord
        case TC.Change.lookOut: return RideTabs.lookOutWord
        case TC.Change.made: return RideTabs.madeWord
        default: return RideTabs.missedWord
        }
    }

    /// NS for a train leg: cancelled, its live time and platform from the board (not for the one you're on: you've
    /// left that board), what NS says (`noticeLines`: ends early, shorter, busy…), and its length (`trainSize`).
    private func addRail(_ l: inout RideTabs.LegIn, _ r: Ride, leg: Leg, cur: Bool, framed: Bool = false) {
        let code: String? = NSStore.railCode(leg.from)
        // (travel S3a, INV-13) tab k+1's time is the frame's (NS's live time is one of its inputs): `framed`
        if !cur, let c = code, let m = ns.match(c, num: r.num, planned: r.scheduledDeparture) {
            if m.cancelled { l.cancelled = true }
            if !framed, let a = m.actual { l.dep = a.timeIntervalSince1970; l.live = true; l.schedDep = (m.planned ?? r.scheduledDeparture).timeIntervalSince1970 }
            if !m.actualTrack.isEmpty { l.depPlatform = m.actualTrack }
        }
        if !cur, let t = watch.liveTrack(num: r.num, planned: r.scheduledDeparture) { l.depPlatform = t }
        if !cur, ns.rail(r)?.cancelled == true { l.cancelled = true }
        let lines: [NSStore.NoticeLine] = ns.noticeLines(r, exit: Fmt.place(leg.to.name))
        l.notices = lines.map { RideTabs.Notice(kind: $0.kind.rawValue, text: $0.text, warn: $0.warn) }
        if let c = code, let s = sizes["\(r.num)@\(c)"] ?? nil {
            l.sizeText = s.text
            l.sizeWarn = s.warn
            if s.warn, let lay = s.layout, !lay.units.isEmpty {
                let a: Double = lay.units.map(\.x).min() ?? 0
                let b: Double = lay.units.map { $0.x + $0.w }.max() ?? 1
                l.stand = RideTabs.stand(start: a, end: b, letters: lay.letters.map { (letter: $0.letter, x: $0.x) })
            }
        }
    }

    /// The change from leg `k` onto the next is tight, by the rules the change card goes by (`ChangeRoom`); the guided
    /// change's own verdict for the one coming up.
    private func tight(_ a: RideTabs.LegIn, _ b: RideTabs.LegIn, k: Int) -> Bool {
        if k == trip.index, let g = trip.frameGuide { return g.tight }      // (travel S3a: by the frame's next ride)
        guard let arr = a.arr, let dep = b.dep else { return false }
        let m = Int(((dep - arr) / 60).rounded(.down))
        let note = ChangeRoom.changeNote(minutes: m, walk: b.walkBefore, isTrain: a.train, grade: k == trip.index ? trip.rideGradeNow : nil)
        let floor: Bool = ChangeRoom.underFloor(arrival: Date(timeIntervalSince1970: arr), departure: Date(timeIntervalSince1970: dep),
                                                fromTrain: a.train, toTrain: b.train, made: 0, days: 0)
        return note.red || floor
    }

    /// The next way for a cancelled leg, when the app already has one: the guided change's ride instead, or the best of
    /// the next departures listed for it (`SafePick`, the plan's own pick rule).
    private func alternative(_ k: Int) -> String? {
        let planned: String? = trip.plannedRide(k)?.tripId
        if k == trip.index + 1, let g = trip.frameGuide, g.target.tripId != planned {
            let plat: String = g.target.platform.map { " from platform \($0)" } ?? ""
            return "Next: the \(g.target.isTrain ? Self.trainName(g.target.line) : "bus \(g.target.line)") at \(Fmt.hhmm(g.target.departure))\(plat)"
        }
        guard k == trip.index, trip.phase == .transfer || trip.waitingToBoard else { return nil }
        let opts: [PanelTrip] = trip.upcoming.filter { !$0.trip.first.cancelled && $0.trip.first.tripId != planned && $0.trip.first.departure > Date() }
        let ways: [SafePick.Way] = opts.map { SafePick.Way(id: $0.trip.first.tripId, arrive: $0.trip.last.arrival.timeIntervalSince1970, tight: false) }
        guard let id = SafePick.suggested(ways, fastest: nil), let o = opts.first(where: { $0.trip.first.tripId == id }) else { return nil }
        let r: Ride = o.trip.first
        return "Next: the \(r.isTrain ? Self.trainName(r.line) : "bus \(r.line)") at \(Fmt.hhmm(r.departure)), there at \(Fmt.hhmm(o.trip.last.arrival))"
    }

    // MARK: train lengths (NS, on the background lane, cached 15 min there)

    private var trainKeys: String {
        trip.legs.indices.filter { $0 >= trip.index && trip.legs[$0].mode == .train }
            .compactMap { k in trip.plannedRide(k).map { "\($0.num)" } }.joined(separator: ",") + "|\(trip.index)"
    }

    private func loadSizes() async {
        guard !trip.demo else { return }
        for k in trip.legs.indices where k >= trip.index && trip.legs[k].mode == .train {
            guard let r = rideFor(k), !r.num.isEmpty, let c = NSStore.railCode(trip.legs[k].from) else { continue }
            let key: String = "\(r.num)@\(c)"
            if sizes[key] != nil { continue }
            let s: TrainSize? = await ns.trainSize(num: r.num, code: c)
            sizes[key] = .some(s)
        }
    }
}

/// (0.54.12) The train tab in each state NS can put it in (late, short, cancelled, ends early), for a look by hand; the
/// demo ride (Settings) has the same states on the real ride screen.
struct RideTabsGallery: View {
    var body: some View {
        let now: Double = Date().timeIntervalSince1970
        let clock: (Double) -> String = { Fmt.hhmm(Date(timeIntervalSince1970: $0)) }
        var first = RideTabs.LegIn(train: false, line: "305", name: "Bus 305", from: "Uden", to: "Eindhoven Centraal")
        first.dep = now - 600; first.arr = now + 1260; first.live = true; first.tracked = true; first.arrPlatform = "K"
        let f: RideTabs.LegIn = first
        return ScrollView {
            VStack(alignment: .leading, spacing: DS.s24) {
                ForEach(RideTabs.Demo.allCases, id: \.self) { st in
                    let legs: [RideTabs.LegIn] = RideTabs.demoLegs(first: f, state: st, now: now, clock: clock)
                    VStack(alignment: .leading, spacing: DS.s8) {
                        Text("Ride tabs · \(st.rawValue)").font(DS.headline).foregroundStyle(DS.text)
                        RideLegTabBar(tabs: RideTabs.tabs(legs, current: 0, selected: 1, clock: clock)) { _ in }
                        ForEach(Array(RideTabs.banners(legs[1], current: false, clock: clock).enumerated()), id: \.offset) { _, b in RideTabBanner(b: b) }
                    }
                }
            }
            .padding(DS.s16)
        }
        .background(DS.page)
    }
}

#Preview("Ride tabs") { RideTabsGallery() }
