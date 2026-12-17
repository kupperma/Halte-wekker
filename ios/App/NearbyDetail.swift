import SwiftUI

/// A stop tapped on "Fastest trip, zoomed out" (0.42): its name, your walk and its tag; how sure it gets you there
/// (only what the app can back: your own rides, else "by live times"); its next departures towards where you're going
/// (line, time, live / +delay / timetable, when you're there) or the whole trip of each on one time axis (walk, wait,
/// rides, changes: from concept N4); the vehicles on the line now with their GPS; and Go, which makes the chosen one
/// your trip (`GoStore.chooseDeparture`, as From <stop> does).
/// (0.49.0, overhaul 3.3) Not a sheet any more: the stop opens in the stops' own page, under their map (‹ All stops).
/// Each departure's row is its whole trip (every leg to the end, no Times / Whole trip switch): its line chips, the
/// bus's time with how it's running, when you're there, and the trip across the row.
struct NearbyDetailSheet: View {
    @EnvironmentObject var go: GoStore
    @ObservedObject var store: NearbyStore
    @ObservedObject var line: NearbyLineModel
    let stopId: String
    let destWord: String
    /// (0.43.1) "home", "at BUas": what "sooner" is about.
    var destPhrase: String = "there"
    /// ‹ All stops.
    let onBack: () -> Void
    /// The departure was made your trip (it docks, the sheet closes).
    let onChosen: () -> Void
    @State private var pick: String?            // the chosen departure's trip id (nil: the one there first)
    @State private var going = false
    @State private var failed = false
    /// (0.42.15) Where the on-time % comes from, shown under it.
    @State private var why = false

    private var deps: [DoorTrip] { Array(store.departures(stopId).prefix(8)) }

    /// (0.42.2) The ways overnight or much later (a six-hour wait at a change, there tomorrow morning) apart from the
    /// others: their own group and axis, with their day, never Fastest or Surest.
    private var soon: [DoorTrip] { deps.filter { !store.isLate($0, at: stopId) } }
    private var later: [DoorTrip] { deps.filter { store.isLate($0, at: stopId) } }

    private var chosen: DoorTrip? {
        let d: [DoorTrip] = deps
        if let p = pick, let t = d.first(where: { $0.first.tripId == p }) { return t }
        let s: [DoorTrip] = soon
        return (s.isEmpty ? d : s).min { $0.end < $1.end }
    }

    /// Of the departures that aren't late: the one there first, and the surest (`NearbyCards.surestBoth`: 70% at
    /// least; the one there first itself when it's as sure, so one can be both).
    private var marks: (fastest: String?, surest: String?) {
        let d: [DoorTrip] = soon
        // (0.42.8) by live arrival (the trips are freshened with the newest live times)
        let arrivals: [Date] = d.map(\.end)
        let changes: [Int] = d.map { $0.rides.count - 1 }
        let leaves: [Date] = d.map(\.first.departure)
        guard let fi = NearbyLive.fastest(arrivals: arrivals, changes: changes, departures: leaves) else { return (nil, nil) }
        let pcts: [Int] = d.map { store.sure($0).percent }
        let si: Int? = NearbyCards.surestBoth(pcts, fastest: fi)
        return (d[fi].first.tripId, si.map { d[$0].first.tripId })
    }

    /// The stop's other departures of the same lines and directions (`/v6/stoptimes`), after the ones listed.
    private var boardRows: [BoardDeparture] {
        let all: [BoardDeparture] = store.boards[stopId] ?? []
        let last: Date = deps.map(\.first.departure).max() ?? .distantPast
        return Array(all.filter { $0.time > last }.prefix(5))
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: DS.s12) {
                backRow
                header
                sureLine
                if deps.isEmpty {
                    emptyLine
                } else {
                    timelines
                }
                onTheLine
            }
            .padding(.horizontal, DS.s16).padding(.top, DS.s12).padding(.bottom, DS.s16)
        }
        .safeAreaInset(edge: .bottom) { goButton }
        .background(DS.surface.ignoresSafeArea())
        .task(id: stopId) { await store.more(stopId) }
        .onAppear { follow() }
        .onChange(of: deps.map(\.first.tripId)) { _, _ in follow() }
        .realPositions(!feedsSkip, trains: line.anyTrain && !feedsSkip)
    }

    /// (0.57.0) A German stop with German rides only (`LiveNeed.skipFeeds`): OVapi's and NS's feeds have nothing of them.
    private var feedsSkip: Bool {
        LiveNeed.skipFeeds(place: store.way(stopId)?.group.point,
                           trips: deps.map { LiveNeed.Trip(tripId: $0.first.tripId, stops: $0.first.liveStops) })
    }

    private func follow() {
        guard let w = store.way(stopId) else { return }
        line.follow(stopId: stopId, at: w.group.point, rides: deps.map(\.first))
    }

    // MARK: the top

    /// ‹ All stops: back to the list (the map shows them all again).
    private var backRow: some View {
        Button(action: onBack) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left").font(DS.icon(DS.iconS).weight(.bold))
                Text("All stops").font(DS.subStrong)
            }
            .foregroundStyle(DS.accentText)
            .frame(minHeight: DS.hit).contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle())
        .accessibilityLabel("All stops")
        .accessibilityHint("Back to every stop around you")
    }

    private var header: some View {
        let w: NearbyStore.Way? = store.way(stopId)
        let walk: Int = w.map { store.walk($0.group).shown.walk } ?? 0
        let tags: [Nearby.Tag] = store.badges[stopId]?.tags ?? []
        return HStack(alignment: .firstTextBaseline, spacing: DS.s8) {
            Text(w.map { Fmt.stop($0.group.name) } ?? "").font(DS.title).foregroundStyle(DS.text)
                .lineLimit(2).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            Text(NearbyCards.walkWords(walk)).font(DS.footnoteStrong).foregroundStyle(DS.secondary)
                .lineLimit(1).fixedSize()
                .accessibilityLabel("\(walk) minutes walk")
            ForEach(tags, id: \.self) { NearbyTagChip(tag: $0) }
        }
    }

    @ViewBuilder private var sureLine: some View {
        if let t = chosen {
            let s: Nearby.Sure = store.sure(t)
            VStack(alignment: .leading, spacing: 4) {
                // (0.42.15) tap the % (or the i) for where it comes from: your own rides around this time, or the estimate
                Button { withAnimation(.easeInOut(duration: 0.2)) { why.toggle() } } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("Arrive \(destWord): \(Nearby.sureWords(s))")
                            .font(DS.footnote).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Image(systemName: "info.circle").font(.footnote.weight(.semibold)).foregroundStyle(DS.accentText)
                    }
                    .frame(minHeight: DS.hit)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Arrive \(destWord): \(Nearby.sureWords(s))")
                .accessibilityHint(why ? "Hides where this comes from" : "Shows where this comes from")
                if why {
                    Text([whyFastest, store.explain(t)].compactMap { $0 }.joined(separator: "\n\n"))
                        .font(DS.footnote).foregroundStyle(DS.text).fixedSize(horizontal: false, vertical: true)
                        .padding(DS.s12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DS.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .transition(.opacity)
                }
            }
        }
    }

    /// (0.43.1) Why the fastest is the fastest, for "where this comes from": this stop's lead over the next way, or
    /// the fastest stop's over this one.
    private var whyFastest: String? {
        let opts: [Nearby.Option] = store.options
        guard let l = NearbyCards.lead(opts, badges: store.badges), let f = opts.first(where: { $0.id == l.id }) else { return nil }
        let name: (String) -> String = { id in store.way(id).map { Fmt.stop($0.group.name) } ?? "" }
        if l.id == stopId {
            guard let next = opts.filter({ $0.id != l.id }).min(by: { $0.arrival < $1.arrival }) else { return nil }
            return NearbyCards.whyFastest(here: true, fastestStop: name(f.id), arrive: Fmt.hhmm(f.arrival), minutes: l.minutes,
                                          otherStop: name(next.id), otherArrive: Fmt.hhmm(next.arrival), dest: destPhrase)
        }
        guard let mine = opts.first(where: { $0.id == stopId }) else { return nil }
        return NearbyCards.whyFastest(here: false, fastestStop: name(f.id), arrive: Fmt.hhmm(f.arrival),
                                      minutes: NearbyCards.behind(mine.arrival, fastest: f.arrival), otherStop: name(mine.id),
                                      otherArrive: Fmt.hhmm(mine.arrival), dest: destPhrase)
    }

    /// No departure from here (yet): it's being checked, it couldn't be (try again), or there's none in this time.
    /// (0.49.0) The DS loading, error and empty states.
    @ViewBuilder private var emptyLine: some View {
        let check: NearbyStore.Check = store.way(stopId)?.check ?? .unasked
        switch check {
        case .asking, .unasked:
            DS.LoadingState(rows: 3, title: "Checking this stop…")
        case .failed:
            DS.ErrorState(text: "Couldn’t check this stop just now. The planner is busy or didn’t answer.", icon: "exclamationmark.triangle") {
                Task { await store.more(stopId) }
            }
        case .done:
            DS.EmptyState(icon: "clock", title: "Nothing from here in this time", text: "Try Leave in 10 or 20 min, or another stop.")
        }
    }

    // MARK: its times

    /// The stop's other departures of the same lines (after the ones listed): their time and how they run.
    @ViewBuilder private var alsoFromHere: some View {
        let more: [BoardDeparture] = boardRows
        if !more.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("ALSO FROM HERE").font(DS.caption).tracking(0.8).foregroundStyle(DS.secondary)
                    .padding(.top, DS.s12).padding(.bottom, 4).padding(.horizontal, 8)
                    .accessibilityAddTraits(.isHeader)
                ForEach(more) { b in boardRow(b) }
            }
        }
    }

    /// "Tomorrow morning", "Later · Sat": over the ways shown apart.
    private func groupTitle(_ first: DoorTrip) -> some View {
        let t: String = Nearby.laterTitle(firstArrival: first.end, now: Date(), calendar: Calendar.current)
        return Text(t.uppercased()).font(DS.caption).tracking(0.8).foregroundStyle(DS.secondary)
            .padding(.top, DS.s12).padding(.bottom, 4).padding(.horizontal, 8)
            .accessibilityAddTraits(.isHeader)
    }

    /// One of the stop's other departures of the same line: its time and how it's running (when it gets you there is
    /// the planner's to say: tap the stop again later).
    private func boardRow(_ b: BoardDeparture) -> some View {
        let sh: NearbyLive.Shown = NearbyLive.shown(departure: b.time, scheduled: b.scheduled, live: b.live, cancelled: b.cancelled)
        let live: String = sh.word
        return HStack(spacing: DS.s8) {
            DSLinePill(line: b.train ? Transit.trainLabel(b.line) : b.line, train: b.train)
            timeText(sh)
            Text(live).font(DS.footnoteStrong).foregroundStyle(sh.late ? DS.warning : DS.secondary).lineLimit(1).fixedSize()
            Text(b.headsign).font(DS.footnote).foregroundStyle(DS.secondary).lineLimit(1)
            Spacer(minLength: 4)
        }
        .padding(.vertical, 7).padding(.horizontal, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(b.train ? "Train" : "Bus") \(b.line) at \(Fmt.hhmm(b.time)) to \(b.headsign), \(live)")
    }

    /// (0.42.8) "live" only with live times; "+3" (and the timetable's time struck through beside it) when late.
    private func status(_ r: Ride) -> (text: String, color: Color, shown: NearbyLive.Shown) {
        let sh: NearbyLive.Shown = NearbyLive.shown(departure: r.departure, scheduled: r.scheduledDeparture, live: r.live, cancelled: r.cancelled)
        let color: Color = sh.late ? DS.warning : sh.word == "live" ? DS.accentText : DS.secondary
        return (sh.word, color, sh)
    }

    /// The live time, the timetable's struck through and grey before it when they differ.
    private func timeText(_ sh: NearbyLive.Shown) -> some View {
        HStack(spacing: 4) {
            if let p = sh.planned {
                Text(Fmt.hhmm(p)).font(DS.footnote).monospacedDigit().strikethrough().foregroundStyle(DS.secondary)
                    .lineLimit(1).fixedSize()
            }
            Text(Fmt.hhmm(sh.time)).font(DS.bodyStrong).monospacedDigit().foregroundStyle(sh.late ? DS.warning : DS.text)
                .lineLimit(1).fixedSize()
        }
    }

    // MARK: the whole trip (concept N4's timelines)

    private struct Line: Identifiable {
        let trip: DoorTrip
        let leave: Date
        let legs: [TripTimeline.Leg]
        let parts: [TripTimeline.Part]
        var id: String { trip.id }
    }

    /// Every ride of each trip (all its legs to the end, its changes between), with the stop's one walk before the
    /// first (`TripTimeline.fromStop`: the walk its card and header say, and Go's time to leave).
    private func lines(_ ts: [DoorTrip]) -> [Line] {
        let walk: NearbyStore.Walk? = store.way(stopId).map { store.walk($0.group) }
        return ts.map { t in
            let legs0: [TripTimeline.Leg] = t.rides.map { r in
                TripTimeline.Leg(line: r.isTrain ? Transit.trainLabel(r.line) : r.line, train: r.isTrain, live: r.live,
                                 departure: r.departure, arrival: r.arrival, from: Fmt.stop(r.fromStop), walkBefore: r.walkBefore)
            }
            let fixed = walk.flatMap { w in TripTimeline.fromStop(legs0, walk: w.shown.walk, spare: w.counted - w.shown.walk) }
            let leave: Date = fixed?.leave ?? t.start
            let legs: [TripTimeline.Leg] = fixed?.legs ?? legs0
            let parts: [TripTimeline.Part] = TripTimeline.parts(leave: leave, legs: legs, end: t.end)
            return Line(trip: t, leave: leave, legs: legs, parts: parts)
        }
    }

    /// The ways on a shared axis, the late ones (overnight) on their own so they don't stretch it.
    @ViewBuilder private var timelines: some View {
        let m = marks
        let late: [DoorTrip] = later
        VStack(alignment: .leading, spacing: DS.s8) {
            timelineGroup(lines(soon), marks: m)
            if let first = late.first {
                groupTitle(first)
                timelineGroup(lines(late), marks: (nil, nil))
            }
            alsoFromHere
            Text("Each row is the whole trip: leave → arrive \(destWord), every ride and change with its minutes. ● get on · ≈ a long walk or wait, drawn short. Bright = live, faint = timetable. Gold = fastest, green = surest.")
                .font(DS.footnote).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func timelineGroup(_ ls: [Line], marks m: (fastest: String?, surest: String?)) -> some View {
        if !ls.isEmpty {
            let need: Double? = Habits.changeMinutes(HabitStore.shared.book)
            VStack(alignment: .leading, spacing: DS.s8) {
                ForEach(ls) { l in
                    let id: String = l.trip.first.tripId
                    Button { pick = id } label: {
                        NearbyTimelineRow(legs: l.legs, parts: l.parts,
                                          leave: l.leave, arrive: l.trip.end, changeNeeds: need,
                                          fastest: m.fastest == id, surest: m.surest == id, selected: chosen?.id == l.trip.id,
                                          departs: status(l.trip.first).shown,
                                          arriveLate: l.trip.last.live && l.trip.last.delay > 0,
                                          day: Nearby.dayWord(l.trip.end, now: Date(), calendar: Calendar.current))
                    }
                    .buttonStyle(DSPressStyle())
                }
            }
        }
    }

    // MARK: on the line now

    @ViewBuilder private var onTheLine: some View {
        VStack(alignment: .leading, spacing: DS.s8) {
            Text("ON THE LINE NOW").font(DS.caption).tracking(0.8).foregroundStyle(DS.secondary)
                .accessibilityAddTraits(.isHeader)
            if line.coming.isEmpty {
                Text(deps.isEmpty ? "—" : "Looking for them…").font(DS.footnote).foregroundStyle(DS.secondary)
            } else {
                TimelineView(.periodic(from: .now, by: 15)) { tl in
                    HStack(alignment: .top, spacing: DS.s8) {
                        ForEach(line.coming) { c in comingCard(c, now: tl.date) }
                    }
                }
            }
        }
        .padding(.top, DS.s4)
    }

    private func comingCard(_ c: NearbyLineModel.Coming, now: Date) -> some View {
        let mins: Int = Int((c.due.timeIntervalSince(now) / 60).rounded(.down))
        let gps: String = c.gpsAge.map { Nearby.gpsAge($0) } ?? (c.live ? "live times" : "timetable")
        let words: String = Nearby.comingWords(minutes: mins, stops: c.stops)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                DSLinePill(line: c.train ? Transit.trainLabel(c.line) : c.line, train: c.train)
                Text(gps).font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary).lineLimit(1).minimumScaleFactor(0.7)
            }
            Text(words).font(DS.footnoteStrong).monospacedDigit().foregroundStyle(DS.text).fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(c.train ? "Train" : "Bus") \(c.line), \(words), \(gps)")
    }

    // MARK: go

    @ViewBuilder private var goButton: some View {
        if let t = chosen, let w = store.way(stopId) {
            let walk: NearbyStore.Walk = store.walk(w.group)
            let leaveAt: Date = store.leaveAt(t, at: stopId)        // (0.43.1) the stop's one walk, as the card says
            VStack(spacing: 6) {
                if failed {
                    Text("Couldn’t make that one your trip just now. Try again in a moment.")
                        .font(DS.footnote).foregroundStyle(DS.warning).fixedSize(horizontal: false, vertical: true)
                }
                let takeWords: String = PlanPick.goTitle(time: Fmt.hhmm(t.first.departure), stop: "")
                TimelineView(.periodic(from: .now, by: 15)) { tl in
                    let m: Int = Int((leaveAt.timeIntervalSince(tl.date) / 60).rounded(.down))
                    let title: String = going ? "Making it your trip…" : (m <= 0 ? takeWords + " · leave now" : takeWords + " · leave in \(m) min")
                    // (0.51.0) up to three lines: at accessibility text sizes "Take the 05:32 · leave in 4 min" was cut off
                    DSPrimaryButton(title: title, icon: t.first.isTrain ? "tram.fill" : "bus.fill", lines: 3) { take(t, walk: walk.planned) }
                        .disabled(going)
                        .accessibilityHint("Makes the \(GoStore.what(t.first)) at \(Fmt.hhmm(t.first.departure)) your trip; it watches that one")
                }
            }
            .padding(.horizontal, DS.s16).padding(.top, 8).padding(.bottom, 6)
            .background(DS.surface)
        }
    }

    private func take(_ t: DoorTrip, walk: Int) {
        going = true
        failed = false
        if !go.watching { go.again() }
        let f: Ride = t.first
        Task { @MainActor in
            let ok: Bool = await go.chooseDeparture(tripId: f.tripId, departure: f.departure, stopId: f.fromId, walk: walk)
            going = false
            if ok {
                onChosen()
            } else {
                failed = true
            }
        }
    }
}

/// A time or a name on the axis: hanging right of its point near the start, left of it near the end, else centred.
struct NearbyAxisText: View {
    let text: String
    let x: Double
    let anchor: TripTimeline.Anchor
    let width: CGFloat
    var font: Font = DS.footnote
    var color: Color = DS.secondary

    var body: some View {
        let px: CGFloat = CGFloat(x) * width
        let align: Alignment = anchor == .leading ? .leading : anchor == .trailing ? .trailing : .center
        let shift: CGFloat = anchor == .leading ? px : anchor == .trailing ? px - width : px - width / 2
        Text(text).font(font).monospacedDigit().foregroundStyle(color).lineLimit(1).fixedSize()
            .frame(width: width, alignment: align)
            .offset(x: shift)
    }
}

/// One departure's whole trip (0.43.1): when you leave and when you're there at its ends; every part in order across
/// the row (`TripTimeline.compact`: a long walk or wait drawn short with "≈", every ride wide enough for its get-on dot
/// and minutes), the walk one dashed line, a wait a thin one, each ride in its line's colour (bright when live) with a
/// get-on dot; the minutes of each walk and wait on a chip on the gap (never on the dashes), or under the bar when
/// it's narrow (a tight change yellow, a risky one red: `TripTimeline.gapLabels`); the change stations under it. Only
/// as tall as what it shows.
struct NearbyTimelineRow: View {
    let legs: [TripTimeline.Leg]
    let parts: [TripTimeline.Part]
    let leave: Date
    let arrive: Date
    var changeNeeds: Double? = nil
    let fastest: Bool
    let surest: Bool
    let selected: Bool
    /// (0.49.0) The first ride's time from the stop, as it runs ("07:12 +3", the timetable's struck through), for a row
    /// that is a departure's whole trip; nil: only leave and arrive.
    var departs: NearbyLive.Shown? = nil
    var arriveLate = false
    /// "Tomorrow", "Sat": a way overnight or much later.
    var day: String? = nil
    @State private var barWidth: CGFloat = 300

    static let tight = Color(hex: 0xE8A33D)
    static let risky = Color(hex: 0xE5484D)
    private static let bar: CGFloat = 20
    private static let underRow: CGFloat = 14

    var body: some View {
        let w: Double = Double(barWidth)
        let placed: [TripTimeline.Placed] = TripTimeline.compact(parts, width: w)
        let gaps: [TripTimeline.GapLabel] = TripTimeline.gapLabels(placed, width: w, changeNeeds: changeNeeds)
        let rides: [TripTimeline.RideLabel] = TripTimeline.rideLabels(placed, width: w)
        let changes: [TripTimeline.Label] = TripTimeline.changeLabels(legs, parts: placed, ends: nil)
        let lanes: Int = TripTimeline.lanes(gaps)
        let edge: Color = surest ? NearbyTagChip.green : fastest ? NearbyTagChip.gold : selected ? DS.legQuiet : Color.clear
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 4) {
                // (wraps at large text: every leg's chip, then the bus's time)
                DSFlow(spacing: 4, lineSpacing: 4) {
                    ForEach(Array(legs.enumerated()), id: \.offset) { _, l in DSLinePill(line: l.line, train: l.train) }
                    if let d = departs { departText(d) }
                }
                Spacer(minLength: 4)
                if fastest { NearbyTagChip(tag: .fastest) }
                if surest { NearbyTagChip(tag: .surest) }
            }
            HStack {
                Text("leave \(Fmt.hhmm(leave))").font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary)
                    .lineLimit(1).fixedSize()
                Spacer(minLength: 4)
                Text("there " + (day.map { $0 + " " } ?? "") + Fmt.hhmm(arrive)).font(DS.footnoteStrong).monospacedDigit()
                    .foregroundStyle(arriveLate ? DS.warning : DS.text).lineLimit(1).fixedSize()
            }
            ZStack(alignment: .topLeading) {
                ForEach(Array(placed.enumerated()), id: \.offset) { _, p in piece(p, width: barWidth) }
                ForEach(Array(rides.enumerated()), id: \.offset) { _, r in rideText(r, placed: placed, width: barWidth) }
                ForEach(Array(gaps.enumerated()), id: \.offset) { _, l in
                    gapText(l, broken: brokenRun(at: l.x, placed), width: barWidth)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: Self.bar + CGFloat(lanes) * Self.underRow, alignment: .topLeading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = max(1, $0) }
            if !changes.isEmpty {
                ZStack(alignment: .topLeading) {
                    ForEach(Array(changes.enumerated()), id: \.offset) { _, l in
                        NearbyAxisText(text: l.text, x: l.x, anchor: l.anchor, width: barWidth, font: DS.caption)
                    }
                }
                .frame(height: 14)
            }
        }
        .padding(8)
        .background(selected ? AnyShapeStyle(DS.surface2) : AnyShapeStyle(Color.clear), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(edge, lineWidth: 2))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var spoken: String {
        let rides: String = legs.map { "\($0.train ? "train" : "bus") \($0.line) at \(Fmt.hhmm($0.departure))" }.joined(separator: ", then ")
        let tag: String = (fastest ? ", fastest" : "") + (surest ? ", surest" : "")
        let walk: String = legs.first.map { ", \($0.walkBefore) minutes walk first" } ?? ""
        let run: String = departs.map { d in ", " + d.word + (d.planned.map { ", planned \(Fmt.hhmm($0))" } ?? "") } ?? ""
        return "Leave \(Fmt.hhmm(leave))\(walk), \(rides)\(run), there \(day.map { $0 + " " } ?? "")\(Fmt.hhmm(arrive))\(tag)"
    }

    /// The first ride's time from the stop: live (the timetable's struck through before it when they differ) and its word.
    private func departText(_ d: NearbyLive.Shown) -> some View {
        HStack(spacing: 4) {
            if let p = d.planned {
                Text(Fmt.hhmm(p)).font(DS.footnote).monospacedDigit().strikethrough().foregroundStyle(DS.secondary)
                    .lineLimit(1).fixedSize()
            }
            Text(Fmt.hhmm(d.time)).font(DS.bodyStrong).monospacedDigit().foregroundStyle(d.late ? DS.warning : DS.text)
                .lineLimit(1).fixedSize()
            Text(d.word).font(DS.footnoteStrong).foregroundStyle(d.late ? DS.warning : d.word == "live" ? DS.accentText : DS.secondary)
                .lineLimit(1).fixedSize()
        }
        .padding(.leading, 2)
    }

    private func tone(_ t: TripTimeline.Tone) -> Color {
        switch t {
        case .plain: return DS.secondary
        case .tight: return Self.tight
        case .risky: return Self.risky
        }
    }

    /// Whether the gap labelled at `x` is drawn short ("≈").
    private func brokenRun(at x: Double, _ placed: [TripTimeline.Placed]) -> Bool {
        placed.contains { $0.broken && $0.part.kind != .ride && x >= $0.x - 0.001 && x <= $0.x + $0.width + 0.001 }
    }

    /// A gap's minutes: on a chip on the gap (it covers the dashes under it; never struck through), or under the bar.
    @ViewBuilder private func gapText(_ l: TripTimeline.GapLabel, broken: Bool, width w: CGFloat) -> some View {
        let c: Color = tone(l.tone)
        let font: Font = .system(size: 10, weight: l.tone == .plain ? .semibold : .bold, design: .rounded)
        let text: String = broken && !l.below ? "≈ " + l.text : l.text
        if l.below {
            NearbyAxisText(text: text, x: l.x, anchor: .center, width: w, font: font, color: c)
                .offset(y: Self.bar + 1 + CGFloat(l.lane) * Self.underRow)
        } else {
            Text(text).font(font).monospacedDigit().foregroundStyle(c).lineLimit(1).fixedSize()
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(DS.surface, in: Capsule())
                .overlay(Capsule().stroke(DS.legQuiet.opacity(0.5), lineWidth: 1))
                .frame(width: w, height: Self.bar, alignment: .center)
                .offset(x: CGFloat(l.x) * w - w / 2)
        }
    }

    /// A ride's minutes inside its bar (after its get-on dot).
    private func rideText(_ r: TripTimeline.RideLabel, placed: [TripTimeline.Placed], width w: CGFloat) -> some View {
        let p: TripTimeline.Placed = placed[r.index]
        let centre: Double = p.x + p.width / 2 + 5 / Double(max(1, w))
        return NearbyAxisText(text: r.text, x: centre, anchor: .center, width: w,
                              font: .system(size: 10, weight: .bold, design: .rounded), color: Color.white.opacity(p.part.live ? 0.95 : 0.85))
            .offset(y: 3)
            .accessibilityHidden(true)
    }

    @ViewBuilder private func piece(_ p: TripTimeline.Placed, width w: CGFloat) -> some View {
        let x: CGFloat = CGFloat(p.x) * w
        let pw: CGFloat = max(2, CGFloat(p.width) * w)
        let mid: CGFloat = Self.bar / 2
        switch p.part.kind {
        case .ride:
            let c: Color = DS.mode(train: p.part.train, line: p.part.line)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(c.opacity(p.part.live ? 1 : 0.45))
                    .frame(width: pw, height: 14)
                // get on here: a dot in the line's colour, ringed
                Circle().fill(c).frame(width: 12, height: 12)
                    .overlay(Circle().stroke(Color.white, lineWidth: 2))
                    .offset(x: -2)
            }
            .frame(width: pw, height: Self.bar, alignment: .leading)
            .offset(x: x)
        case .walk:
            // one dashed line (0.42.24 stroked a 2-point capsule: its two edges, a doubled stripe)
            Path { path in
                path.move(to: CGPoint(x: x + 2, y: mid))
                path.addLine(to: CGPoint(x: x + max(2, pw - 2), y: mid))
            }
            .stroke(DS.legQuiet, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 4]))
        case .wait:
            Path { path in
                path.move(to: CGPoint(x: x + 1, y: mid))
                path.addLine(to: CGPoint(x: x + max(1, pw - 1), y: mid))
            }
            .stroke(DS.legQuiet.opacity(0.6), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }
}
