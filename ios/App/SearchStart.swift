import CoreLocation
import SwiftUI

// (0.53.0) Search, concept 6 as the design council adjusted it: the map dims under a scrim and everything over it is
// solid, in three levels (L0 the map and the scrim, L1 content on surface with a hairline, L2 the From/To card raised
// on surface2 with a shadow). Only the action is green. The keyboard waits for a tap on To; typed results replace the
// chips and recents in place. A pick slides the chips out, the place moves into To, and the results take over.

// MARK: ETAs for the place chips

/// How long to each of your places from where you are now (minutes, arrival), for the chips on the home and in search.
/// Asked of the planner at most every 5 minutes per place, or sooner once you moved 300 m; one place at a time.
@MainActor
final class ChipETAs: ObservableObject {
    static let shared = ChipETAs()
    @Published private(set) var minutes: [String: Int] = [:]
    private var asked: [String: (at: Date, from: CLLocation)] = [:]
    private var arrivals: [String: Date] = [:]
    private var busy = false

    /// Minutes from now for a place (nil: not known yet).
    func eta(_ id: String, now: Date = Date()) -> Int? {
        guard let a = arrivals[id], a > now else { return nil }
        return Int((a.timeIntervalSince(now) / 60).rounded())
    }

    /// The live store's own answer for where you're going (its next trip), kept as that place's ETA.
    func note(_ id: String, arrival: Date?) {
        guard let arrival, arrival > Date() else { return }
        arrivals[id] = arrival
        minutes[id] = eta(id)
    }

    func refresh(_ list: [(id: String, place: Place)], from here: CLLocation?) async {
        guard let here, !busy else { return }
        busy = true
        defer { busy = false }
        for (id, place) in list.prefix(6) {
            if let a = asked[id], Date().timeIntervalSince(a.at) < 300, a.from.distance(from: here) < 300 { continue }
            asked[id] = (at: Date(), from: here)
            let trips: [DoorTrip] = await Transit.plan(from: Place.here(here.coordinate), to: place, modes: nil, at: Date(),
                                                       count: 3, maxTransfers: 4)
            guard !Task.isCancelled else { return }
            if let end = trips.map(\.end).filter({ $0 > Date() }).min() { arrivals[id] = end }
            minutes[id] = eta(id)
        }
    }
}

/// The chips' order this session (`HomeSearchCore.rank` keeps it once it's set).
@MainActor
enum ChipOrder {
    private static var previous: [String]?

    /// Your places in order: the next calendar event within 3 h, the time-of-day habit, how often you searched them;
    /// the place you're at is left out.
    static func ordered(_ list: [SavedPlace], here: CLLocation?, now: Date = Date()) -> [SavedPlace] {
        let at: String? = here.flatMap { h in
            list.first { CLLocation(latitude: $0.lat, longitude: $0.lon).distance(from: h) < 300 }?.id
        }
        var cal: [String: Int] = [:]
        if let s = PlacesStore.shared.school, let n = SchoolAlarm.shared.next {
            cal[s.id] = Int(n.classStart.timeIntervalSince(now) / 60)
        }
        let recents: [String] = PlanTripModel.recents().compactMap { d in
            list.first { abs($0.lat - d.lat) < 0.0015 && abs($0.lon - d.lon) < 0.0015 }?.id
        }
        let c = Calendar.current
        let minute: Int = c.component(.hour, from: now) * 60 + c.component(.minute, from: now)
        let places: [HomeSearchCore.ChipPlace] = list.map { HomeSearchCore.ChipPlace(id: $0.id, kind: $0.kind.rawValue) }
        // the whole order is kept for the session (the place you're at comes and goes); then the one you're at leaves
        let full: [String] = HomeSearchCore.rank(places, at: nil, calendar: cal, recents: recents, minuteOfDay: minute,
                                                 weekend: c.isDateInWeekend(now), previous: previous)
        previous = full
        let ids: [String] = full.filter { $0 != at }
        return ids.compactMap { id in list.first { $0.id == id } }
    }
}

// MARK: the search over the map

struct SearchStartView: View {
    @ObservedObject var model: PlanTripModel
    @Binding var hits: [Transit.StopHit]
    /// The predicted next trip (where the home's trips go), with its place's name; nil: none to offer.
    let next: DoorTrip?
    let nextPlace: Place
    let nextName: String
    /// Take this trip · wake me: docked as Take does.
    let take: () -> Void
    /// Options, Leave now, swap: the whole Plan.
    let morePlan: () -> Void
    /// A place picked (`model.to` set): the results take over (Plan's).
    let openResults: () -> Void
    let close: () -> Void

    @EnvironmentObject var near: NearMe
    @ObservedObject private var places = PlacesStore.shared
    @ObservedObject private var etas = ChipETAs.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query = ""
    @State private var searching = false
    @State private var picking: String?            // the place moving into To
    @State private var pickedName: String?
    @FocusState private var typing: Bool
    @Namespace private var ns

    private var results: Bool { model.to != nil }
    private var strong: Bool { contrast == .increased }
    private var border: Color { strong ? DS.secondary : DS.divider }

    var body: some View {
        ZStack(alignment: .top) {
            // L0: the map, dimmed (not once the results are up: the way is drawn on it)
            Color(red: 17 / 255, green: 20 / 255, blue: 23 / 255).opacity(results ? 0 : 0.55)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .allowsHitTesting(!results)
                .onTapGesture { typing = false }
                .accessibilityHidden(true)
            VStack(spacing: DS.s16) {
                topCard
                if !results {
                    ScrollView {
                        VStack(alignment: .leading, spacing: DS.s16) { below }
                            .padding(.bottom, DS.s24)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .scrollIndicators(.hidden)
                }
            }
            .padding(.horizontal, DS.edge)
            .padding(.top, 6)
        }
        .task(id: query) { await find() }
        .onChange(of: model.to) { _, t in if t == nil { picking = nil; pickedName = nil } }
        .onChange(of: model.options.count) { old, n in
            guard old == 0, n > 0 else { return }
            UIAccessibility.post(notification: .announcement, argument: n == 1 ? "1 trip found" : "\(n) trips found")
        }
    }

    // MARK: L2, From and To

    private var toLabel: String? { pickedName ?? (results ? model.to?.label : nil) }

    private var topCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Button { back() } label: {
                    Image(systemName: "chevron.left").font(.body.weight(.bold)).foregroundStyle(DS.text)
                        .frame(width: DS.hit, height: DS.hit).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(results ? "Back to the search" : "Close the search")
                .accessibilitySortPriority(9)
                VStack(spacing: 0) {
                    fromRow
                    Rectangle().fill(DS.divider).frame(height: 1).accessibilityHidden(true)
                    toRow
                }
                swapButton
            }
            HStack(spacing: DS.s8) {
                pill("Leave now", hint: "Pick another time in Plan")
                pill("Options", hint: "From elsewhere, trains or buses only, more ways")
            }
            .padding(.leading, 48)
            .accessibilitySortPriority(5)
        }
        .padding(.leading, 4).padding(.trailing, 10).padding(.vertical, 10)
        .background(DS.surface2, in: RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous).stroke(border, lineWidth: strong ? 1.5 : 1))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
    }

    private var fromRow: some View {
        HStack(spacing: 12) {
            Circle().fill(Color(red: 59 / 255, green: 130 / 255, blue: 246 / 255)).frame(width: 10, height: 10).accessibilityHidden(true)
            Text("My location").font(DS.body).foregroundStyle(DS.text)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 46)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("From: My location")
        .accessibilitySortPriority(8)
    }

    private var toRow: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(DS.text).frame(width: 10, height: 10).accessibilityHidden(true)
            ZStack(alignment: .leading) {
                if let name = toLabel {
                    Text(name).font(DS.bodyStrong).foregroundStyle(DS.text).lineLimit(1)
                        .matchedGeometryEffect(id: picking.map { "place-\($0)" } ?? "to", in: ns)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { if results { back() } }
                        .accessibilityLabel("To: \(name)")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("Search another place")
                } else {
                    TextField("Where to?", text: $query)
                        .font(DS.body).foregroundStyle(DS.text)
                        .tint(DS.accentText)
                        .textInputAutocapitalization(.words).autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($typing)
                        .onSubmit { pickTop() }
                        .accessibilityLabel("To")
                }
            }
            if toLabel == nil && !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(DS.secondary)
                        .frame(width: DS.hit, height: DS.hit).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .frame(minHeight: 46)
        .accessibilitySortPriority(7)
    }

    private var swapButton: some View {
        Button {
            guard results else { return }
            model.swap()
            morePlan()
        } label: {
            Image(systemName: "arrow.up.arrow.down").font(.body.weight(.semibold)).foregroundStyle(results ? DS.text : DS.secondary)
                .frame(width: 44, height: 44)
                .background(DS.surface3, in: Circle())
        }
        .buttonStyle(DSPressStyle())
        .accessibilityLabel("Swap start and end")
        .accessibilityHint(results ? "Plans the way back, in Plan" : "Pick where to first")
        .accessibilitySortPriority(6)
    }

    private func pill(_ t: String, hint: String) -> some View {
        Button { morePlan() } label: {
            Text(t).font(DS.subStrong).foregroundStyle(DS.text)
                .padding(.horizontal, 16).frame(minHeight: 40)
                .background(DS.surface3, in: Capsule())
                .frame(minHeight: DS.hit)
                .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle())
        .accessibilityHint(hint)
    }

    // MARK: L1, under the card

    @ViewBuilder private var below: some View {
        let q: String = query.trimmingCharacters(in: .whitespaces)
        if q.count >= HomeSearchCore.minQuery {
            typedResults(q)
        } else {
            if let t = next { nextCard(t).modifier(Leaving(index: 0, out: picking != nil, reduce: reduceMotion)) }
            otherPlaces
            recentRows
        }
    }

    // MARK: the predicted next trip

    private var nextSymbol: String {
        if nextPlace.key == Place.school.key { return "graduationcap.fill" }
        return nextPlace.key == Place.home.key ? "house.fill" : "mappin"
    }

    private func nextCard(_ t: DoorTrip) -> some View {
        let now = Date()
        let leave: Int = max(0, Int((t.start.timeIntervalSince(now) / 60).rounded()))
        let dur: String = HomeSearchCore.eta(Int((t.end.timeIntervalSince(t.start) / 60).rounded())) ?? ""
        let leaveText: String = leave == 0 ? "Leave now" : "Leave in \(HomeSearchCore.eta(leave) ?? "")"
        let soon: Bool = HomeSearchCore.minutesTone(leave) == .live
        let change: String? = changeLine(t)
        let spoken: String = "Next to \(nextName). \(Fmt.hhmm(t.start)) to \(Fmt.hhmm(t.end)), \(dur). \(leaveText)."
        return VStack(alignment: .leading, spacing: DS.s12) {
            Button { pickNext() } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Label("Next to \(nextName)", systemImage: nextSymbol)
                            .font(DS.subStrong).foregroundStyle(DS.text)
                            .labelStyle(NextLabel())
                        Spacer(minLength: 8)
                        Text(leaveText).font(DS.subStrong).monospacedDigit().foregroundStyle(soon ? DS.accentText : DS.text)
                    }
                    Text("\(Fmt.hhmm(t.start)) → \(Fmt.hhmm(t.end))")
                        .font(.system(.largeTitle, design: .rounded).weight(.bold)).monospacedDigit()
                        .foregroundStyle(DS.text).minimumScaleFactor(0.7).lineLimit(1)
                    legs(t, dur: dur)
                    if let change { Text(change).font(DS.sub).foregroundStyle(DS.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityHint("Shows the ways to \(nextName)")
            .accessibilityAddTraits(.isButton)
            Button(action: take) {
                Label("Take this trip · wake me", systemImage: "bell.fill")
                    .font(DS.headline).foregroundStyle(DS.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(DS.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(DSPressStyle())
            .accessibilityHint("Puts it in the dock and wakes you before your stop")
        }
        .padding(DS.s16)
        .background(DS.surface2, in: RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous).stroke(border, lineWidth: strong ? 1.5 : 1))
        .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilitySortPriority(4)
    }

    private func legs(_ t: DoorTrip, dur: String) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(t.rides.prefix(4).enumerated()), id: \.offset) { _, r in
                DSLinePill(line: r.isTrain ? Transit.trainLabel(r.line) : r.line, train: r.isTrain)
            }
            if !dur.isEmpty { Text("· \(dur)").font(DS.sub).monospacedDigit().foregroundStyle(DS.secondary) }
        }
    }

    private func changeLine(_ t: DoorTrip) -> String? {
        guard t.rides.count > 1 else { return nil }
        let r: Ride = t.rides[1]
        let at: String = "Change at \(Fmt.place(r.fromStop))"
        guard let p = r.platform, !p.isEmpty else { return at }
        return "\(at) · platform \(p)"
    }

    // MARK: other places

    private var others: [SavedPlace] {
        ChipOrder.ordered(places.list, here: near.position).filter { p in
            places.place(p).key != nextPlace.key || next == nil
        }
    }

    @ViewBuilder private var otherPlaces: some View {
        let list: [SavedPlace] = others
        if !list.isEmpty {
            // on the scrim (dark in both modes): light text, so it reads in light mode too
            Text("Other places").font(DS.footnoteStrong).foregroundStyle(Color(red: 236 / 255, green: 238 / 255, blue: 240 / 255).opacity(0.9))
                .textCase(.uppercase)
                .accessibilityAddTraits(.isHeader)
                .modifier(Leaving(index: 1, out: picking != nil, reduce: reduceMotion))
            if typeSize.isAccessibilitySize {
                VStack(spacing: DS.s8) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, p in chip(p, index: i, full: true) }
                }
            } else {
                DSFlow(spacing: DS.s8, lineSpacing: DS.s8) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, p in chip(p, index: i, full: false) }
                }
            }
        }
    }

    private func chip(_ p: SavedPlace, index: Int, full: Bool) -> some View {
        let mins: Int? = etas.eta(p.id)
        return Button { pick(id: p.id, name: p.name, end: .place(places.place(p), name: p.name)) } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: p.symbol).font(.subheadline.weight(.semibold)).foregroundStyle(DS.accentText)
                    if picking == p.id {
                        // it moved into To (`matchedGeometryEffect`): the chip keeps its size
                        Text(p.name).font(DS.bodyStrong).lineLimit(full ? 3 : 1).hidden()
                    } else {
                        Text(p.name).font(DS.bodyStrong).foregroundStyle(DS.text).lineLimit(full ? 3 : 1)
                            .matchedGeometryEffect(id: reduceMotion ? "still-\(p.id)" : "place-\(p.id)", in: ns)
                    }
                }
                Text(HomeSearchCore.eta(mins) ?? " ").font(DS.footnote).monospacedDigit().foregroundStyle(DS.accentText)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(minWidth: 88, maxWidth: full ? .infinity : nil, minHeight: 60, alignment: .leading)
            .background(DS.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(border, lineWidth: strong ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HomeSearchCore.chipSpoken(p.name, minutes: mins, selected: false))
        .accessibilityHint("Shows the ways there")
        .accessibilityAddTraits(.isButton)
        .modifier(Leaving(index: index + 2, out: picking != nil, reduce: reduceMotion))
    }

    // MARK: recents

    private var recents: [Destination] {
        let here: CLLocation? = near.position
        let mine: [SavedPlace] = places.list
        let all: [Destination] = PlanTripModel.recents().filter { d in
            let c = CLLocation(latitude: d.lat, longitude: d.lon)
            if let h = here, c.distance(from: h) < 300 { return false }              // where you are
            return !mine.contains { abs($0.lat - d.lat) < 0.0015 && abs($0.lon - d.lon) < 0.0015 }   // a chip already
        }
        return Array(all.prefix(2))
    }

    @ViewBuilder private var recentRows: some View {
        let list: [Destination] = recents
        if !list.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, d in
                    if i > 0 { Rectangle().fill(DS.divider).frame(height: 1).padding(.leading, 48).accessibilityHidden(true) }
                    row(icon: "clock.arrow.circlepath", title: d.short, sub: "Recent") {
                        pick(id: "r-\(d.id)", name: d.short, end: .place(d.place))
                    }
                }
            }
            .padding(.horizontal, DS.s16).padding(.vertical, 2)
            .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.groupRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DS.groupRadius, style: .continuous).stroke(border, lineWidth: strong ? 1.5 : 1))
            .modifier(Leaving(index: 6, out: picking != nil, reduce: reduceMotion))
        }
    }

    private func row(icon: String, title: String, sub: String?, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.body.weight(.semibold)).foregroundStyle(DS.accentText).frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(DS.body).foregroundStyle(DS.text).lineLimit(2)
                    if let sub { Text(sub).font(DS.footnote).foregroundStyle(DS.secondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 54).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    // MARK: typed

    private struct Found: Identifiable {
        let id: String
        let icon: String
        let title: String
        let sub: String?
        let end: PlanTripModel.End
        let hit: Transit.StopHit?
    }

    private func found(_ q: String) -> [Found] {
        let saved: [HomeSearchCore.Saved] = places.list.map { HomeSearchCore.Saved(id: $0.id, name: $0.name) }
        let h: [HomeSearchCore.Hit] = hits.map { HomeSearchCore.Hit(id: $0.id, name: $0.name, kind: $0.kind.rawValue) }
        return HomeSearchCore.order(query: q, saved: saved, hits: h).compactMap { key -> Found? in
            if key.hasPrefix("saved:"), let p = places.list.first(where: { "saved:" + $0.id == key }) {
                return Found(id: key, icon: p.symbol, title: p.name, sub: "Your place", end: .place(places.place(p), name: p.name), hit: nil)
            }
            if let x = hits.first(where: { "hit:" + $0.id == key }) {
                let d = Destination(id: x.id, name: x.name, lat: x.lat, lon: x.lon)
                return Found(id: key, icon: x.icon, title: x.name, sub: x.sub, end: .place(d.place), hit: x)
            }
            return nil
        }
    }

    @ViewBuilder private func typedResults(_ q: String) -> some View {
        let list: [Found] = found(q)
        VStack(spacing: 0) {
            if list.isEmpty {
                HStack(spacing: DS.s8) {
                    if searching { ProgressView() }
                    Text(searching ? "Searching…" : "Nothing found for “\(q)”").font(DS.sub).foregroundStyle(DS.secondary)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 54)
            }
            ForEach(Array(list.enumerated()), id: \.element.id) { i, f in
                if i > 0 { Rectangle().fill(DS.divider).frame(height: 1).padding(.leading, 48).accessibilityHidden(true) }
                row(icon: f.icon, title: f.title, sub: f.sub) { choose(f) }
            }
        }
        .padding(.horizontal, DS.s16).padding(.vertical, 2)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.groupRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.groupRadius, style: .continuous).stroke(border, lineWidth: strong ? 1.5 : 1))
    }

    /// The stops and places for what's typed (a moment after the typing stops).
    private func find() async {
        let q: String = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= HomeSearchCore.minQuery else { hits = []; searching = false; return }
        try? await Task.sleep(nanoseconds: 300_000_000)
        guard !Task.isCancelled else { return }
        searching = true
        let got: [Transit.StopHit] = await Transit.findStopsAndPlaces(q, near: near.position?.coordinate)
        guard !Task.isCancelled else { return }
        searching = false
        hits = got
        let streets: [Transit.StopHit] = await Transit.withStreets(got)      // (0.54.3) then the places' streets
        guard !Task.isCancelled else { return }
        hits = streets
    }

    // MARK: picking

    private func choose(_ f: Found) {
        if let h = f.hit { PlanTripModel.remember(Destination(id: h.id, name: h.name, lat: h.lat, lon: h.lon)) }
        pick(id: f.id, name: f.title, end: f.end)
    }

    /// Return: the first of what's found.
    private func pickTop() {
        let q: String = query.trimmingCharacters(in: .whitespaces)
        guard let f = found(q).first else { return }
        choose(f)
    }

    private func pickNext() {
        pick(id: "next", name: nextName, end: .place(nextPlace, name: nextName))
    }

    /// The chips go left, the place moves into To, then the results (Plan's).
    private func pick(id: String, name: String, end: PlanTripModel.End) {
        guard picking == nil else { return }
        typing = false
        let anim: Animation = reduceMotion ? .easeInOut(duration: 0.2) : .easeOut(duration: 0.25)
        withAnimation(anim) {
            picking = id
            pickedName = name
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            model.from = .here
            model.when = .now
            model.to = end
            query = ""
            openResults()
        }
    }

    private func back() {
        if results {
            withAnimation(DS.quick) {
                model.clear()
                model.to = nil
                picking = nil
                pickedName = nil
            }
        } else {
            typing = false
            close()
        }
    }
}

/// The house before "Next to …", in the accent text colour (an icon, not a fill).
private struct NextLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.foregroundStyle(DS.accentText).accessibilityHidden(true)
            configuration.title
        }
    }
}

/// What makes way for the results: it fades and slides left (24 pt, 250 ms, 30 ms apart, no overshoot); with Reduce
/// Motion it only fades.
private struct Leaving: ViewModifier {
    let index: Int
    let out: Bool
    let reduce: Bool

    func body(content: Content) -> some View {
        let delay: Double = reduce ? 0 : Double(min(index, 6)) * 0.03
        let anim: Animation = reduce ? .easeInOut(duration: 0.2) : .easeOut(duration: 0.22).delay(delay)
        return content
            .opacity(out ? 0 : 1)
            .offset(x: out && !reduce ? -24 : 0)
            .animation(anim, value: out)
    }
}

/// (0.53.0) A neutral chip's back on the map: surface at 85 % over a blur and a hairline; solid with Increase Contrast.
struct NeutralChipBack<S: InsettableShape>: View {
    let shape: S
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let strong: Bool = contrast == .increased
        ZStack {
            if strong {
                shape.fill(DS.surface)
            } else {
                shape.fill(.ultraThinMaterial)
                shape.fill(DS.surface.opacity(0.85))
            }
            shape.strokeBorder(strong ? DS.secondary : DS.divider, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }
}
