import CoreLocation
import MapKit
import SwiftUI

// MARK: the trip you're planning

/// Plan a trip (artboard C2): from your location (or anywhere) to anywhere, leaving now, at a time, or to be there by
/// one. The results come from one plain `Transit.plan` (urgent lane: you're waiting for it on screen); Go hands over
/// to the hands-free Fastest trip: on the option you moved to (0.20.2), else it makes its own pick.
@MainActor
final class PlanTripModel: ObservableObject {
    enum End: Equatable {
        case here
        case place(Place, name: String? = nil)          // `name`: as your places call it ("Home")
        var label: String {
            switch self {
            case .here: return "My location"
            case .place(let p, let n): return n ?? p.short
            }
        }
    }

    @Published var from: End = .here
    @Published var to: End?
    @Published var when: PlanCompare.When = .now
    @Published var modes: String?                // nil every mode, "RAIL", "BUS"
    /// (0.47.0) When › By train: the day's trains instead of the ways (0 today, 1 tomorrow); nil: the ways.
    @Published var trainDay: Int?
    @Published private(set) var options: [DoorTrip] = []
    @Published private(set) var labels: [String: PlanCompare.Label] = [:]
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    /// (0.54.2, `TripLoad`) What the results show: the answer, the last good one (marked with its age: `staleAt`), or
    /// the empty card (couldn't load, or no trips).
    @Published private(set) var show: TripLoad.Show = .fresh
    @Published private(set) var staleAt: Date?
    /// (0.54.2) Try again: a new question (`PlanTripOverlay.runKey` has it).
    @Published private(set) var again = 0
    /// The card in view (the dots under the cards follow it). (0.43.5) Swiping no longer picks: a tap does (`picked`).
    @Published var focused: String?
    /// (0.43.5) The way you picked by a tap (a card, or one of its Other times): at the bottom above Go, on the map, and
    /// what Go starts. Starts on the fastest; a new answer keeps the same departure (`PlanPick.afterReplan`).
    @Published private(set) var picked: String?
    /// Why the pick went back to the fastest ("Your 07:34 isn’t in the new answer…").
    @Published private(set) var pickNote: String?
    /// Later departures of the picked way (the same lines), for Other times.
    @Published private(set) var later: [DoorTrip] = []
    @Published private(set) var laterLoading = false
    /// (0.53.0) Later trips for the results chart, asked as its window nears the last one loaded (`ResultsChart.needsMore`).
    @Published private(set) var more: [DoorTrip] = []
    @Published private(set) var moreLoading = false
    private var moreAsked: Double?
    /// (0.54.20, `ResultsPaging`) The last departure a page brought (the next is asked after it), whether the planner has
    /// nothing more today, and whether the last page didn't come (Later then asks again).
    @Published private(set) var pageCursor: Double?
    @Published private(set) var moreEnd = false
    @Published private(set) var moreFailed = false
    /// (0.54.20) The ride shapes of the picked way (its vehicles' roads between your stops), by ride id.
    @Published private(set) var shapes: [String: [CLLocationCoordinate2D]] = [:]
    private var shapeAsked = Set<String>()
    /// (0.53.2) The other ways (`TripVariety`): the planner's best by way of the last stop of each other line at your
    /// first stop that heads your way (the 306 via Den Bosch next to its 305s via Eindhoven), at the first answer's
    /// time and again with each later batch.
    @Published private(set) var alt: [DoorTrip] = []
    private var vias: [String] = []
    /// Where Plan's panels cover the map (global points): the top panel's bottom edge and the bottom panel's top edge,
    /// for fitting the picked way into the window between them (`PlanMapFit`).
    @Published var chromeTop: CGFloat = 0
    @Published var chromeBottom: CGFloat = 0
    /// The option it put first by itself (the fastest): on that one, Go lets Fastest trip pick as before.
    @Published private(set) var suggested: String?
    /// (travel S8a review) Which answers still count (`PlanRounds`): a new question or Clear drops every older one; a
    /// quiet refresh drops only an older main answer, never a later page or another way of the same question.
    private var rounds = PlanRounds()
    private var laterRound = 0
    /// (travel S8a, plan-5) When the planner was last asked for this question, and where you were (`PlanRefresh`): the
    /// metres moved since are the plan event's `moved`; the time is the host's floor between two asks.
    private var lastAsk: Date?
    private var lastAskPlace: CLLocation?

    var fromHere: Bool { from == .here }

    func place(_ e: End, here: CLLocation?) -> Place? {
        switch e {
        case .here: return here.map { Place.here($0.coordinate) }
        case .place(let p, _): return p
        }
    }

    func swap() {
        guard let t = to else { return }
        let f = from
        from = t; to = f
    }

    /// (0.54.2) Try again (the empty card's button, the stale mark's).
    func tryAgain() { again += 1 }

    func clear() {
        rounds.drop(); options = []; labels = [:]; error = nil; loading = false; focused = nil; suggested = nil; show = .fresh; staleAt = nil
        picked = nil; pickNote = nil; later = []; laterRound += 1; laterLoading = false
        more = []; moreAsked = nil; moreLoading = false; alt = []; vias = []
        pageCursor = nil; moreEnd = false; moreFailed = false
        closePlan()
    }

    // MARK: the pick (0.43.5)

    nonisolated static func way(_ t: DoorTrip) -> PlanPick.Way {
        PlanPick.Way(id: t.id, firstTrip: t.first.tripId, lines: t.rides.map(\.line), depart: t.first.departure.timeIntervalSince1970,
                     time: Fmt.hhmm(t.first.departure))
    }

    /// A way on the cards or in Other times.
    func trip(_ id: String?) -> DoorTrip? {
        guard let id else { return nil }
        return options.first { $0.id == id } ?? later.first { $0.id == id } ?? more.first { $0.id == id } ?? alt.first { $0.id == id }
    }

    /// (0.53.0) Every trip the results chart shows: the answer, then the later ones, then the other ways (none twice).
    var chartTrips: [DoorTrip] {
        var ways: [PlanPick.Way] = options.map(Self.way)
        var out: [DoorTrip] = options
        for m in more + alt {
            let w: PlanPick.Way = Self.way(m)
            if ways.contains(where: { PlanPick.sameDeparture($0, w) }) { continue }
            ways.append(w)
            out.append(m)
        }
        return out
    }

    /// (0.53.2) The last departure of the planner's own answers (the other ways don't count: the next batch is asked
    /// after this one, so no 305 in between is skipped).
    var loadedUntil: Double? { (options + more).map { $0.first.departure.timeIntervalSince1970 }.max() }

    /// (0.54.20) Where the next page starts (`ResultsPaging.askFrom`): a page whose trips were all dropped moves it too.
    var pageFrom: Double? { ResultsPaging.askFrom(loadedUntil: loadedUntil, cursor: pageCursor) }

    /// (0.53.2) The other ways at `at` (`TripVariety`): where the lines at the best trip's first stop end, the stops
    /// that head your way and that the answer's first rides don't already go to; then the planner by way of each.
    private func findVias(a: Place, b: Place, at: Date, m: String?, arriveBy: Bool) async {
        guard let first = options.min(by: { $0.end < $1.end })?.first, !first.fromId.isEmpty,
              let fLat = first.fromLat, let fLon = first.fromLon else { return }
        let mine: Int = rounds.question
        let when: Date = first.departure.addingTimeInterval(-10 * 60)      // (its lines from a little before it leaves)
        // (0.54.2) the extra lane: after the answer, one at a time, never the last free place, silent when it fails
        let deps: [TripVariety.Departure] = await Transit.$extra.withValue(true) { () async -> [TripVariety.Departure] in
            await Transit.lineEnds(stopId: first.fromId, at: when)
        }
        guard rounds.current(question: mine) else { return }
        let covered: [(lat: Double, lon: Double)] = options.compactMap { t in t.first.toLat.flatMap { la in t.first.toLon.map { (la, $0) } } }
        vias = TripVariety.vias(deps, fromLat: fLat, fromLon: fLon, toLat: b.coordinate.latitude, toLon: b.coordinate.longitude, covered: covered)
        await askVias(a: a, b: b, at: at, m: m, arriveBy: arriveBy)
    }

    /// (0.53.2) The planner by way of each of `vias` at `at`; new ones into `alt`.
    private func askVias(a: Place, b: Place, at: Date, m: String?, arriveBy: Bool) async {
        guard !vias.isEmpty, let f = a.ids.first, let t = b.ids.first else { return }
        let mine: Int = rounds.question
        let asks: [String] = vias
        let found: [DoorTrip] = await Transit.$extra.withValue(true) { () async -> [DoorTrip] in
            await withTaskGroup(of: [DoorTrip].self) { g in
                for v in asks {
                    g.addTask { await Transit.planVia(from: f, to: t, via: v, modes: m, at: at, count: 4, maxTransfers: 4, arriveBy: arriveBy) }
                }
                var all: [DoorTrip] = []
                for await r in g { all += r }
                return all
            }
        }
        guard rounds.current(question: mine) else { return }
        let now = Date()
        let have = Set((options + more + alt).map(\.id))
        // (travel S8a, plan-6) each kept by its state (`TC.Plan.keep`: open, may be late or after the deadline), never
        // by its first departure; another way is never dropped for another
        let kept: [DoorTrip] = found.filter { t in !have.contains(t.id) && !keptIds([t], here: lastAskPlace, now: now).isEmpty }
        var seen = Set<String>()
        alt += kept.filter { seen.insert($0.id).inserted }
        // (travel S8a) the rows with them to the core (an answer of the planner); (travel S8b, LOW lastMainAsk) as a page:
        // they never move the main ask's time
        sendPlan(here: lastAskPlace, answer: true, page: true)
    }

    /// (0.53.0) The next trips after `after` (`pageFrom`), once per page; a newer question drops them.
    /// (0.54.20, `ResultsPaging`) A page that doesn't come is asked again only when you tap Later (`retry`), never by
    /// itself; one with nothing left today ends it ("No more trips today"); trips are kept up to 04:00 only.
    func loadMore(after: Double, here: CLLocation?, retry: Bool = false) async {
        guard !moreEnd, retry || moreAsked != after, !moreLoading, let t = to, trainDay == nil,
              let a = place(from, here: here), let b = place(t, here: here) else { return }
        moreAsked = after
        let ticket: PlanRounds.Page = rounds.askPage()
        moreLoading = true
        moreFailed = false
        let m = modes
        let at = Date(timeIntervalSince1970: ResultsPaging.nextAt(after))
        // (you're waiting for them on screen: the urgent lane, as the first answer; shared to the minute, rate limited)
        let got = await Transit.$urgent.withValue(true) { () async -> (trips: [DoorTrip], failed: Bool) in
            await Transit.planChecked(from: a, to: b, modes: m, at: at, count: 6, maxTransfers: 4, arriveBy: false)
        }
        // (travel S8a review) a page for an older question goes unused; its loading mark goes with it unless a newer page
        // is on its way (a quiet refresh never gets here: it keeps the question)
        guard rounds.current(question: ticket.question) else {
            if rounds.ownsLoading(ticket) { moreAsked = nil; moreLoading = false }
            return
        }
        let now = Date()
        let off: Int = ResultsChart.offset(now.timeIntervalSince1970)
        let page = ResultsPaging.outcome(after: after, departs: got.trips.map { $0.first.departure.timeIntervalSince1970 }, failed: got.failed, off: off)
        // (travel S8a, plan-6) kept by door start and Reach (`TC.Plan.keep`: none an open one beats by door start)
        let inPage: [DoorTrip] = got.trips.filter { $0.first.departure.timeIntervalSince1970 < page.keepBefore }
        let ids: Set<String> = keptIds(inPage, here: here, now: now)
        let have = Set((options + more).map(\.id))
        more += inPage.filter { ids.contains($0.id) && !have.contains($0.id) }
        pageCursor = max(pageCursor ?? page.cursor, page.cursor)
        moreEnd = page.end
        moreFailed = page.failed
        moreLoading = false
        // (travel S8a) the rows with the page to the core (an answer of the planner; a page that didn't come changes
        // nothing). (travel S8b, LOW lastMainAsk) as a page: the main ask's time and place stay (a re-ask is due by them),
        // only the minute between asks counts from this one
        if !got.failed {
            lastAsk = now
            sendPlan(here: here, answer: true, page: true)
        }
        FieldLog.shared.add(.net, "plan later page · from \(Fmt.hhmm(Date(timeIntervalSince1970: after))) · \(got.trips.count) trips, \(more.count) later in all" + (page.failed ? " · failed" : "") + (page.end ? " · no more today" : ""))
        // (0.53.2) the other ways at the same time (the extra lane, silent when it fails)
        if !page.failed && !page.end { await askVias(a: a, b: b, at: at, m: m, arriveBy: false) }
    }

    /// (0.54.20) The picked way's rides on their roads: each ride's vehicle trip (`/v5/trip`, shared and remembered,
    /// on the extra lane after everything on screen), cut between where you get on and off (`RideShape.slice`).
    func loadShapes(_ id: String?) async {
        guard let t = trip(id) else { return }
        for r in t.rides where !shapeAsked.contains(r.id) && !r.tripId.isEmpty {
            guard let fa = r.fromLat, let fo = r.fromLon, let ta = r.toLat, let tl = r.toLon else { continue }
            shapeAsked.insert(r.id)
            let live: LiveTrip? = await Transit.$extra.withValue(true) { () async -> LiveTrip? in await Transit.liveTrip(r.tripId) }
            guard let path = live?.path, path.count >= 2 else { shapeAsked.remove(r.id); continue }
            let cut: [RideShape.P] = RideShape.slice(path.map { RideShape.P(lat: $0.latitude, lon: $0.longitude) },
                                                     from: RideShape.P(lat: fa, lon: fo), to: RideShape.P(lat: ta, lon: tl))
            if cut.count > 2 { shapes[r.id] = cut.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) } }
        }
    }

    /// What Go starts: the pick, else the fastest.
    /// (0.53.2) A later trip or another way on the chart is a pick too (it was the fastest's before: Take took that).
    var pickedId: String? { PlanPick.goId(pick: picked, ways: (options + later + more + alt).map(Self.way), fastest: suggested) }
    var pickedTrip: DoorTrip? { trip(pickedId) }

    /// A tap on a card or a time: that one is your pick.
    func pick(_ id: String) {
        guard trip(id) != nil else { return }
        picked = id; pickNote = nil
    }

    /// The departures of the picked way: the cards' ones with its lines and the later ones, soonest first (Other times).
    var pickedWayTimes: [DoorTrip] {
        guard let p = pickedTrip else { return [] }
        let w = Self.way(p)
        let all: [DoorTrip] = (options + later).filter { PlanPick.sameWay(Self.way($0), w) }
        var out: [DoorTrip] = []
        for t in all.sorted(by: { $0.first.departure < $1.first.departure }) where !out.contains(where: { abs($0.first.departure.timeIntervalSince(t.first.departure)) < 60 }) {
            out.append(t)
        }
        return Array(out.prefix(5))
    }

    /// Ask for the next few departures of the picked way (`PlanPick.otherTimes`); kept while you pick among them.
    func loadLater(here: CLLocation?) async {
        guard let p = pickedTrip, let t = to else { return }
        let w = Self.way(p)
        if let first = later.first, PlanPick.sameWay(Self.way(first), w) { return }       // the same way: already in
        laterRound += 1
        let mine = laterRound
        later = []
        guard let a = place(from, here: here), let b = place(t, here: here) else { return }
        laterLoading = true
        let m = modes
        let at: Date = p.first.departure.addingTimeInterval(60)
        let found = await Transit.plan(from: a, to: b, modes: m, at: at, count: 8, maxTransfers: 4, arriveBy: false)
        guard mine == laterRound else { return }
        laterLoading = false
        let ways: [PlanPick.Way] = found.map(Self.way)
        let keep: [PlanPick.Way] = PlanPick.otherTimes(picked: w, candidates: ways, shown: options.map(Self.way), max: 3)
        let byId = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        later = keep.compactMap { byId[$0.id] }
    }

    /// Ask for the ways there (a newer question makes an older answer go unused).
    /// (travel S8a, plan-5) `quiet`: the same question again while Plan is open (`PlanRefresh.due`): the answer on screen
    /// stays until the new one is in, a failed ask keeps it, and the other ways and later pages are not asked again.
    func run(here: CLLocation?, quiet: Bool = false) async {
        guard let t = to, trainDay == nil else { if !quiet { clear() }; return }
        if quiet && loading { return }
        let mine: PlanRounds.Main = rounds.ask(quiet: quiet)
        // a new question: the old answer goes at once (its cards and the Go title belonged to it); the pick is kept
        // to find again in the new answer
        let before: PlanPick.Way? = picked.flatMap { trip($0) }.map(Self.way)
        let wasFastest: Bool = picked == nil || picked == suggested
        if !quiet {
            options = []; labels = [:]; focused = nil; suggested = nil; picked = nil; later = []; laterRound += 1; laterLoading = false
            more = []; moreAsked = nil; moreLoading = false; alt = []; vias = []; show = .fresh; staleAt = nil
            pageCursor = nil; moreEnd = false; moreFailed = false
            // (travel S8a) a new question: the old one's plan goes from the core
            closePlan()
        }
        guard let a = place(from, here: here), let b = place(t, here: here) else {
            if quiet { return }
            options = []; labels = [:]; loading = false
            error = "Haltewekker doesn’t know where you are yet. Turn on location, or pick where you start."
            return
        }
        if a.coordinate.latitude == b.coordinate.latitude && a.coordinate.longitude == b.coordinate.longitude {
            if quiet { return }
            options = []; labels = [:]; error = "From and to are the same place."; return
        }
        if !quiet { loading = true; error = nil }
        let now = Date()
        // (travel S8a) when and where this question was asked (`PlanRefresh`), before the answer comes
        lastAsk = now
        lastAskPlace = here
        if !quiet { Self.logAsk(when, now: now) }           // (travel S5, plan-18) the question, in the field log
        let (at, arriveBy): (Date, Bool) = {
            switch when {
            // (0.42.8) from 15 minutes back: a late train or bus whose timetable time has passed is in the answer
            case .now: return (LiveKeep.askAt(now: now, atStation: true), false)
            case .leave(let d): return (d.addingTimeInterval(-60), false)
            case .arrive(let d): return (d, true)
            }
        }()
        let m = modes
        let n: Int = LiveKeep.count(6, atStation: when == .now)
        func ask() async -> (trips: [DoorTrip], failed: Bool) {
            await Transit.$urgent.withValue(true) { () async -> (trips: [DoorTrip], failed: Bool) in
                await Transit.planChecked(from: a, to: b, modes: m, at: at, count: n, maxTransfers: 4, arriveBy: arriveBy)
            }
        }
        // (0.54.2) a failed question is asked once more after a short pause, before anything is said (`TripLoad`)
        var answer = await ask()
        guard rounds.current(mine) else { return }
        if let d = TripLoad.retryDelay(attempt: 0, failed: answer.failed, coolingLeft: Net.Polite.transitous.coolingLeft) {
            FieldLog.shared.add(.net, "plan · no answer · again in \(String(format: "%.1f", d)) s")
            try? await Task.sleep(nanoseconds: UInt64(d * 1_000_000_000))
            guard rounds.current(mine), !Task.isCancelled else { return }
            answer = await ask()
            guard rounds.current(mine) else { return }
        }
        // (travel S8a) a refresh that got no answer keeps the answer on screen (its rows age by Reach; the frame says
        // failed)
        if quiet && answer.failed {
            FieldLog.shared.add(.net, "plan refresh · no answer · the answer kept")
            sendPlan(here: here, answer: true, ok: false)
            return
        }
        let staleKey: String = Self.staleKey(from: from, a: a, b: b, modes: m, when: when)
        var all: [DoorTrip] = answer.trips
        let fromSpot: CLLocationCoordinate2D? = from == .here ? a.coordinate : nil
        let saved: PlanStale.Saved? = all.isEmpty && !quiet ? PlanStale.get(staleKey) : nil
        let staleOK: Bool = TripLoad.staleUsable(saved.map(\.stale), now: now.timeIntervalSince1970,
                                                 fromLat: fromSpot?.latitude, fromLon: fromSpot?.longitude)
        let shown: TripLoad.Show = TripLoad.decide(freshCount: all.count, failed: answer.failed, staleOK: staleOK)
        if shown == .stale, let saved { all = saved.trips; staleAt = Date(timeIntervalSince1970: saved.at) }
        if answer.failed { FieldLog.shared.add(.net, "plan · no answer twice · " + (shown == .stale ? "the last good answer shown" : "the empty card")) }
        // (travel S8a, plan-6) kept by door start and Reach (`TC.Plan.keep`: a no-live late bus you can still reach
        // stays, plan-4; one after an Arrive-by deadline stays marked, plan-3), never by the first departure, less
        // those an open one beats by door start; leaving at a time, none before it
        let asked: [DoorTrip] = all.filter { t in
            if case .leave(let d) = when { return t.first.departure >= d.addingTimeInterval(-60) }
            return true
        }
        let keptSet: Set<String> = keptIds(asked, here: here, now: now)
        let kept: [DoorTrip] = asked.filter { keptSet.contains($0.id) }
        let useful = kept.sorted { $0.first.departure < $1.first.departure }.prefix(6).map(\.id)
        let byId = Dictionary(kept.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // (0.40) one whose first ride may not run (no live data close to leaving, on a line that has it) after the others
        let found: [DoorTrip] = useful.compactMap { byId[$0] }
        options = when == .now ? LiveStore.ghostOrdered(found, now: Date()) : found
        var deadline: Date?
        if case .arrive(let d) = when { deadline = d }
        // (0.52.3) a fastest with a tight change isn't the pick when a safe one is there at most 10 min later (`SafePick`)
        let opts2: [PlanCompare.Option] = options.map { t in
            var o: PlanCompare.Option = Self.option(t)
            o.tight = OptionCard.changeWarning(t) != nil
            return o
        }
        let safe = PlanCompare.safePick(opts2, labels: PlanCompare.labels(opts2, deadline: deadline), deadline: deadline)
        labels = safe.labels
        let fastest: String? = safe.pick ?? options.first?.id
        suggested = fastest
        let pickKept: PlanPick.Kept = PlanPick.afterReplan(previous: wasFastest ? nil : before, ways: options.map(Self.way), fastest: fastest)
        picked = pickKept.id
        pickNote = pickKept.note
        focused = pickKept.id
        loading = false
        // (0.54.2) the stale trips may all have left by now: then it's the empty card after all
        show = options.isEmpty ? (shown == .stale || shown == .failed ? .failed : .none) : shown
        if show != .stale { staleAt = nil }
        error = TripLoad.note(show) ?? (show == .none ? "No trips found. Try another time, or check the places." : nil)
        if show == .fresh { PlanStale.put(staleKey, trips: options, from: fromSpot) }
        if quiet && options.isEmpty {
            // (travel S8a, plan-13) the same question answered with no trips: the later pages and other ways of the old
            // answer go too, and Plan says No trips; (S8a review) so do the ones still on their way
            rounds.drop()
            more = []; moreAsked = nil; moreLoading = false; alt = []; vias = []
            pageCursor = nil; moreEnd = false; moreFailed = false
        }
        if quiet { FieldLog.shared.add(.net, "plan refresh · \(options.count) trips") }
        // (travel S5, plan-18) the answer and its suggestion, to the core (one `ride plan · answer` line when it changed)
        let now2 = Date()
        TravelHost.shared.send(.dock(TC.DockIn(t: now2.timeIntervalSince1970, tz: TravelHost.tz(now2), trips: options.map(\.tripIn),
                                               best: options.firstIndex { $0.id == suggested }, source: "plan")))
        // (travel S8a) the rows to the core: their states by Reach and the deadline, "No trips", the chart window (an
        // ask that got nothing at all: failed, no rows; the last good answer shown: its rows, judged as any)
        sendPlan(here: here, answer: true, ok: show != .failed)
        // (0.53.2) then the other ways, by way of the other lines' corridors (the chart shows one per first line first);
        // (0.54.2) on the extra lane, only after a fresh answer is on screen, and silent when they fail
        guard show == .fresh, !quiet else { return }
        await findVias(a: a, b: b, at: at, m: m, arriveBy: arriveBy)
    }

    // MARK: (travel S8a) the rows by Reach, the door start and the deadline

    /// (travel S8a) The question's mode and time, as the core takes them.
    private var planAsk: (mode: String, at: Double?) {
        switch when {
        case .now: return ("now", nil)
        case .leave(let d): return ("leave", d.timeIntervalSince1970)
        case .arrive(let d): return ("arrive", d.timeIntervalSince1970)
        }
    }

    /// (travel S8a, SPEC 4.14) A trip as a Plan row for the core: its door start, its first ride's departure now (live
    /// or timetable) and whether that is live, cancelled, its door end, and, planning from where you are, the metres from
    /// you to its first stop (Reach's walk; nil otherwise).
    func planRow(_ t: DoorTrip, here: CLLocation?) -> TC.PlanIn.Row {
        var metres: Double?
        if from == .here, let h = here, let la = t.first.fromLat, let lo = t.first.fromLon {
            metres = h.distance(from: CLLocation(latitude: la, longitude: lo))
        }
        return TC.PlanIn.Row(id: t.id, start: t.start.timeIntervalSince1970, arrive: t.end.timeIntervalSince1970,
                             dep: t.first.departure.timeIntervalSince1970, live: t.first.live, cancelled: t.first.cancelled,
                             metres: metres)
    }

    /// (travel S8a, plan-6) The ids of `trips` worth a row (`TC.Plan.keep`): open, may be late or after the deadline,
    /// less those an open one beats by door start.
    func keptIds(_ trips: [DoorTrip], here: CLLocation?, now: Date) -> Set<String> {
        let q = planAsk
        return Set(TC.Plan.keep(t: now.timeIntervalSince1970, rows: trips.map { planRow($0, here: here) }, mode: q.mode,
                                at: q.at, walk: TripManager.walkIn()))
    }

    /// (travel S8a, SPEC 3.4) Plan to the core: with `answer` the planner's answer (every trip of the chart, or `ok`
    /// false: it failed and the last good rows stay), else a re-read of the stores on the screen's 15 s clock; each
    /// with the question's mode and time and the metres you moved since the place of the last ask.
    /// (S8a review) Each trip once by its id, the first kept (as Android's `PlanRows.event`): the chart drops a second
    /// copy by its departure only, and two rows with one id would be judged as one.
    /// (travel S8b, LOW lastMainAsk) `page`: rows of a later page or the other ways, never the main ask's time or failure.
    func sendPlan(here: CLLocation?, answer: Bool, ok: Bool = true, page: Bool = false, now: Date = Date()) {
        let q = planAsk
        let moved: Double? = from == .here ? lastAskPlace.flatMap { p in here.map { $0.distance(from: p) } } : nil
        var once = Set<String>()
        let trips: [DoorTrip] = chartTrips.filter { once.insert($0.id).inserted }
        let rows: [TC.PlanIn.Row]? = answer && ok ? trips.map { planRow($0, here: here) } : nil
        TravelHost.shared.send(.plan(TC.PlanIn(t: now.timeIntervalSince1970, mode: q.mode, at: q.at, ok: !answer || ok,
                                               rows: rows, moved: moved, walk: TripManager.walkIn(), tz: TravelHost.tz(now),
                                               page: page)))
    }

    /// (travel S8a) Plan closed, or a new question: the core drops the plan (`closed`).
    func closePlan(now: Date = Date()) {
        TravelHost.shared.send(.plan(TC.PlanIn(t: now.timeIntervalSince1970, closed: true)))
    }

    /// (travel S8a, plan-5) The screen's 15 s clock: the stores re-read (the rows judged again at this time, the metres
    /// moved), then the same question asked again when the frame says a re-ask is due (`PlanRefresh.due`: 2 min since
    /// the last answer, or a 150 m move), never sooner than a minute after the last ask (`PlanRefresh.ask`).
    /// (S8a review) `ask` false (a ride runs, `PlanRefresh.asks`): the re-read only.
    func refresh(here: CLLocation?, ask: Bool = true) async {
        guard to != nil, trainDay == nil, !loading else { return }
        let now = Date()
        sendPlan(here: here, answer: false, now: now)
        guard ask else { return }
        let due: Bool = TravelHost.shared.frame.plan?.askDue ?? false
        guard PlanRefresh.ask(due: due, lastAsk: lastAsk?.timeIntervalSince1970, now: now.timeIntervalSince1970) else { return }
        await run(here: here, quiet: true)
    }

    /// (travel S5, plan-18) A question to the planner, to the core: `ride plan · ask now` / `ask leave HH:MM` /
    /// `ask arrive by HH:MM`.
    static func logAsk(_ w: PlanCompare.When, now: Date) {
        let a: TC.UserIn.Ask
        switch w {
        case .now: a = TC.UserIn.Ask(mode: "now", at: nil)
        case .leave(let d): a = TC.UserIn.Ask(mode: "leave", at: d.timeIntervalSince1970)
        case .arrive(let d): a = TC.UserIn.Ask(mode: "arrive", at: d.timeIntervalSince1970)
        }
        TravelHost.shared.send(.user(TC.UserIn(t: now.timeIntervalSince1970, ask: a, tz: TravelHost.tz(now))))
    }

    /// (0.54.2) The last good answer's key: the same from and to (where you are counts as one), modes and when.
    nonisolated static func staleKey(from: End, a: Place, b: Place, modes: String?, when: PlanCompare.When) -> String {
        let f: String = from == .here ? "here" : a.key + "|" + a.ids.joined(separator: ",")
        let w: String
        switch when {
        case .now: w = "now"
        case .leave(let d): w = "leave \(Int(d.timeIntervalSince1970))"
        case .arrive(let d): w = "arrive \(Int(d.timeIntervalSince1970))"
        }
        return f + ">" + b.key + "|" + b.ids.joined(separator: ",") + "|" + (modes ?? "*") + "|" + w
    }

    nonisolated static func option(_ t: DoorTrip) -> PlanCompare.Option {
        var room: Int?
        for k in t.rides.indices.dropFirst() {
            let r = Fmt.mins(t.rides[k].departure.timeIntervalSince(t.rides[k - 1].arrival)) - t.rides[k].walkBefore
            room = min(room ?? r, r)
        }
        return PlanCompare.Option(id: t.id, depart: t.first.departure, arrive: t.end, changes: t.rides.count - 1, minRoom: room)
    }

    /// The stops it draws on the map for the option you look at: where each ride gets on and off.
    func route(_ id: String?) -> [CLLocationCoordinate2D] {
        guard let t = trip(id) ?? options.first else { return [] }
        var c: [CLLocationCoordinate2D] = []
        for r in t.rides {
            if let a = r.fromLat, let o = r.fromLon { c.append(.init(latitude: a, longitude: o)) }
            if let a = r.toLat, let o = r.toLon { c.append(.init(latitude: a, longitude: o)) }
        }
        return c
    }

    /// (0.53.0) One part of the picked way on the map: a ride in its colour, or a walk (dotted).
    struct RouteLeg: Identifiable {
        enum Kind { case bus, train, walk }
        let id: Int
        let coords: [CLLocationCoordinate2D]
        let kind: Kind
    }

    /// (0.53.0) The way on the map in its legs: from you (walking) to its first stop, each ride, the walks between, and
    /// on to the place.
    func routeLegs(_ id: String?, here: CLLocation?) -> [RouteLeg] {
        guard let t = trip(id) ?? options.first else { return [] }
        var out: [RouteLeg] = []
        var prev: CLLocationCoordinate2D? = from == .here ? here?.coordinate : place(from, here: here)?.coordinate
        for r in t.rides {
            let a: CLLocationCoordinate2D? = r.fromLat.flatMap { la in r.fromLon.map { CLLocationCoordinate2D(latitude: la, longitude: $0) } }
            let b: CLLocationCoordinate2D? = r.toLat.flatMap { la in r.toLon.map { CLLocationCoordinate2D(latitude: la, longitude: $0) } }
            if let p = prev, let a { out.append(RouteLeg(id: out.count, coords: [p, a], kind: .walk)) }
            // (0.54.20) on its road when its shape is in (`loadShapes`), else stop to stop
            if let a, let b { out.append(RouteLeg(id: out.count, coords: shapes[r.id] ?? [a, b], kind: r.isTrain ? .train : .bus)) }
            prev = b ?? prev
        }
        if let p = prev, let end = to.flatMap({ place($0, here: here) })?.coordinate {
            out.append(RouteLeg(id: out.count, coords: [p, end], kind: .walk))
        }
        return out
    }

    // recent destinations of Plan (on the phone)
    static let recentsKey = "plan.recents"
    static func recents() -> [Destination] {
        UserDefaults.standard.data(forKey: recentsKey).flatMap { try? JSONDecoder().decode([Destination].self, from: $0) } ?? []
    }
    static func remember(_ d: Destination) {
        let l = Array(([d] + recents().filter { $0.id != d.id }).prefix(8))
        UserDefaults.standard.set(try? JSONEncoder().encode(l), forKey: recentsKey)
    }
}

// MARK: the directions sheet over the map

/// What can be opened from Plan.
enum PlanSheetKind: Identifiable, Equatable {
    case pickFrom, pickTo, when, wakeAtStop, route(String), planned, newPlan(byArrival: Bool)
    var id: String {
        switch self {
        case .pickFrom: return "from"
        case .pickTo: return "to"
        case .when: return "when"
        case .wakeAtStop: return "stop"
        case .route(let r): return "route-\(r)"
        case .planned: return "planned"
        case .newPlan(let b): return "new-\(b)"
        }
    }
}

struct PlanTripOverlay: View {
    @ObservedObject var model: PlanTripModel
    var pickOnOpen = false                              // opened from Search: straight to Where to?
    let close: () -> Void
    @EnvironmentObject var trip: TripManager
    @EnvironmentObject var near: NearMe
    @EnvironmentObject var goStore: GoStore
    @EnvironmentObject var planner: Planner
    @EnvironmentObject var live: LiveStore
    @EnvironmentObject var ns: NSStore
    @ObservedObject private var busy = BusyStore.shared
    @State private var sheet: PlanSheetKind?
    @State private var after: PlanSheetKind?           // to open once the picker has gone
    @State private var note: String?

    var body: some View {
        Group {
            if showsChart { results } else { planPanels }
        }
        .sheet(item: $sheet, onDismiss: {
            if let a = after { after = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { sheet = a } }
        }) { s in sheetView(s) }
        .task(id: runKey) { await model.run(here: near.position) }
        .onAppear { if pickOnOpen && model.to == nil { sheet = .pickTo } }
        // (travel S8a) Plan closed: the core drops its rows (they come again with the next question)
        .onDisappear { model.closePlan() }
        // (0.47.0) By train is for home and school: somewhere else, the ways again
        .onChange(of: trainOut) { _, o in if o == nil { model.trainDay = nil } }
    }

    /// (0.53.0, concept S3) With a place to go and the ways (not By train): the results chart over the map.
    private var showsChart: Bool { model.to != nil && model.trainDay == nil }

    private var results: some View {
        let dest: Place? = { if case .place(let p, _)? = model.to { return p }; return nil }()
        let menu: [(String, () -> Void)] = [
            ("Change where to", { sheet = .pickTo }),
            ("Change from: \(model.from.label)", { sheet = .pickFrom }),
            ("Swap from and to", { withAnimation(DS.quick) { model.swap() } }),
        ]
        return PlanResultsView(model: model, title: "To \(model.to?.label ?? "")", destName: model.to?.label ?? "",
                               home: dest?.key == Place.home.key, whenText: whenText,
                               takeTitle: { t in takeTitle(t) }, take: { t in takeAction(t) }, menu: menu,
                               onBack: close, onWhen: { sheet = .when }, note: note,
                               onBoard: model.place(model.from, here: near.position) == nil ? nil : { openBoard() },
                               riding: trip.phase != .idle)
    }

    /// (0.53.0) The chart's button: Take (it docks the trip, as Go did), or Remind me for a planned home–school time.
    private func takeTitle(_ t: DoorTrip) -> String? {
        guard case .place = model.to, trip.phase == .idle else { return nil }
        if PlanCompare.offersGo(fromHere: model.fromHere, when: model.when, now: Date()) {
            return PlanPick.goTitle(time: Fmt.hhmm(t.first.departure), stop: Fmt.place(t.last.toStop))
        }
        if homeSchoolOut != nil, PlanCompare.offersRemind(homeSchool: true, fromHere: false, when: model.when, day: dayOffset) { return "Remind me" }
        return nil
    }

    private func takeAction(_ t: DoorTrip) {
        guard case .place(let dest, _)? = model.to else { return }
        if PlanCompare.offersGo(fromHere: model.fromHere, when: model.when, now: Date()) {
            model.pick(t.id)
            go(dest, take: t)
        } else if let out = homeSchoolOut {
            remind(out: out, take: t)
        }
    }

    private var planPanels: some View {
        VStack(spacing: 0) {
            fields.padding(.horizontal, DS.edge).padding(.top, 6)
                .background(GeometryReader { g in
                    let y: CGFloat = g.frame(in: .global).maxY
                    Color.clear.onAppear { model.chromeTop = y }.onChange(of: y) { _, n in model.chromeTop = n }
                })
            Spacer(minLength: 0)
            bottom
                .background(GeometryReader { g in
                    let y: CGFloat = g.frame(in: .global).minY
                    Color.clear.onAppear { model.chromeBottom = y }.onChange(of: y) { _, n in model.chromeBottom = n }
                })
        }
    }

    /// (0.47.0) When › By train is offered: to School (true) or Home (false), with trains between them (`TrainTime`).
    private var trainOut: Bool? {
        guard TrainTime.available, case .place(let b, _)? = model.to else { return nil }
        if b.key == Place.school.key { return true }
        if b.key == Place.home.key { return false }
        return nil
    }

    /// (0.43.5) Other times are asked for once per picked way (its lines), and again for a new answer.
    private var laterKey: String {
        guard let t = model.pickedTrip else { return "" }
        return t.rides.map(\.line).joined(separator: ">") + "|" + runKey + "|\(model.options.count)"
    }

    /// A new question when what's asked changes (0.54.2: or Try again is tapped).
    private var runKey: String {
        "\(near.position == nil)|\(placeKey(model.from))>\(model.to.map(placeKey) ?? "")|\(whenKey)|\(model.modes ?? "")|\(model.trainDay ?? -1)|\(model.again)"
    }

    /// (0.54.2) The empty card's "Use departures board": the stop nearest where the trip starts, its sheet over the
    /// Trips map (as the widget's tap opens it).
    private func openBoard() {
        guard let c = model.place(model.from, here: near.position)?.coordinate else { return }
        Task { @MainActor in
            let stops: [Transit.NearStop]? = await Transit.$urgent.withValue(true) { () async -> [Transit.NearStop]? in
                await Transit.nearStopsAnswer(c)
            }
            guard let s = stops?.first else { note = "No stop found near you. Try again in a moment."; return }
            close()
            AppActions.shared.post(.showStop(StopBoardCore.Stop(id: s.id, name: s.name, lat: s.lat, lon: s.lon, rail: s.rail)))
        }
    }
    private func placeKey(_ e: PlanTripModel.End) -> String {
        if case .place(let p, _) = e { return p.key + p.ids.joined(separator: ",") }
        return "here"
    }
    private var whenKey: String {
        switch model.when {
        case .now: return "now"
        case .leave(let d): return "l\(Int(d.timeIntervalSince1970 / 60))"
        case .arrive(let d): return "a\(Int(d.timeIntervalSince1970 / 60))"
        }
    }

    // MARK: from, to, when

    private var fields: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(action: close) {
                    Image(systemName: "chevron.left").font(.body.weight(.bold)).foregroundStyle(DS.text).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain).accessibilityLabel("Back to the map")
                VStack(spacing: 0) {
                    field(dot: AnyView(Circle().fill(Color.blue).frame(width: 9, height: 9)), text: model.from.label, placeholder: "From", a11y: "From") { sheet = .pickFrom }
                    Divider()
                    field(dot: AnyView(RoundedRectangle(cornerRadius: 2).fill(DS.text).frame(width: 9, height: 9)), text: model.to?.label, placeholder: "Where to?", a11y: "To") { sheet = .pickTo }
                }
                Button { withAnimation(DS.quick) { model.swap() } } label: {
                    Image(systemName: "arrow.up.arrow.down").font(.body.weight(.semibold)).foregroundStyle(DS.text)
                        .frame(width: 44, height: 44).background(DS.surface3, in: Circle())
                }
                .buttonStyle(DSPressStyle()).disabled(model.to == nil)
                .accessibilityLabel("Swap from and to")
            }
            HStack(spacing: 8) {
                Button { sheet = .when } label: {
                    HStack(spacing: 4) {
                        Text(whenText).font(DS.subStrong).monospacedDigit()
                        Image(systemName: "chevron.down").font(.caption.weight(.bold))
                    }
                    .foregroundStyle(DS.accentSoftText).padding(.horizontal, 12).frame(minHeight: 36)
                    .background(DS.accentSoft, in: Capsule())
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(DSPressStyle())
                .accessibilityHint("Pick when, and the options")
                if model.trainDay == nil {
                    Button { sheet = .when } label: {
                        Text(model.modes == nil ? "Options" : model.modes == "RAIL" ? "Trains only" : "Buses only").font(DS.sub).foregroundStyle(DS.text)
                            .padding(.horizontal, 12).frame(minHeight: 36).background(DS.surface3, in: Capsule())
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(DSPressStyle())
                }
            }
            .padding(.leading, 52)
            .frame(minHeight: 44)
        }
        .padding(.leading, 4).padding(.trailing, 6).padding(.vertical, 6)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .dsFloat()
    }

    private func field(dot: AnyView, text: String?, placeholder: String, a11y: String, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 10) {
                dot
                Text(text ?? placeholder).font(DS.body).foregroundStyle(text == nil ? DS.secondary : DS.text).lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(a11y): \(text ?? "not set")")
    }

    private var whenText: String {
        if let d = model.trainDay { return d == 0 ? "By train · today" : "By train · tomorrow" }
        switch model.when {
        case .now: return "Leave now"
        case .leave(let d): return "Leave \(dayWord(d))\(Fmt.hhmm(d))"
        case .arrive(let d): return "There by \(dayWord(d))\(Fmt.hhmm(d))"
        }
    }
    private func dayWord(_ d: Date) -> String {
        let c = Calendar.current
        if c.isDateInToday(d) { return "" }
        if c.isDateInTomorrow(d) { return "tomorrow " }
        return DayTimeline.label(d, cal: c) + " "
    }

    // MARK: the results and the action

    @ViewBuilder private var bottom: some View {
        // (0.53.0) the results are the chart (`PlanResultsView`); here: where to, and By train
        VStack(spacing: 10) {
            if model.to == nil {
                MoreWaysList { sheet = $0 }.padding(.horizontal, DS.edge)
            } else if let d = model.trainDay, let out = trainOut {
                // (0.47.0) the day's trains: a tap on one is your trip, docked
                ByTrainCard(out: out, day: d) { t in takeTrain(t, out: out, day: d) }.padding(.horizontal, DS.edge)
            }
            if let note { Text(note).font(DS.footnote).foregroundStyle(DS.secondary).padding(.horizontal, DS.edge) }
        }
        .padding(.bottom, 8)
    }

    private var dayOffset: Int {
        let c = Calendar.current
        let d: Date
        switch model.when {
        case .now: return 0
        case .leave(let x), .arrive(let x): d = x
        }
        return c.dateComponents([.day], from: c.startOfDay(for: Date()), to: c.startOfDay(for: d)).day ?? 9
    }

    /// Home and School, today's places (`.home` and `.school` keys), one each way. Your location counts as one of
    /// them within about 800 m of it.
    private var homeSchoolOut: Bool? {
        guard case .place(let b, _)? = model.to else { return nil }
        let a: Place
        switch model.from {
        case .place(let p, _): a = p
        case .here:
            guard let h = near.position, let p = nearHomeOrSchool(h) else { return nil }
            a = p
        }
        if a.key == Place.home.key && b.key == Place.school.key { return true }
        if a.key == Place.school.key && b.key == Place.home.key { return false }
        return nil
    }

    private func nearHomeOrSchool(_ l: CLLocation) -> Place? {
        let places = PlacesStore.shared
        for sp in [places.home, places.school].compactMap({ $0 }) {
            let p = places.place(sp)
            guard p.key == Place.home.key || p.key == Place.school.key else { continue }
            if l.distance(from: CLLocation(latitude: sp.lat, longitude: sp.lon)) < 800 { return p }
        }
        return nil
    }

    /// (travel S5, INV-22) `take`: the trip whose Take was tapped, handed over as it is (its TripKey is what docks).
    private func go(_ dest: Place, take tapped: DoorTrip) {
        guard trip.phase == .idle else { return }
        if dest.key == Place.school.key, trip.direction != .toSchool { trip.pick(.toSchool) }
        if dest.key == Place.home.key, trip.direction != .home { trip.pick(.home) }
        // The option you took is your trip there (Plan's options on screen at once). (night fix, plan-1) The one Plan
        // suggested too: it docked Fastest trip's own pick, another bus or line.
        // (0.43.5) Your pick (a tapped card or time) is the trip; it docks at the bottom of the home, watched till you're on
        // board, and the ride takes over from there
        let chosen: DoorTrip? = tapped
        let seed = model.options + model.later + model.more + model.alt
        withAnimation(.easeInOut(duration: 0.35)) {
            if case .arrive(let t) = model.when {
                goStore.open(to: dest, from: near.position, deadline: t, label: "\(dest.short) by \(Fmt.hhmm(t))", seed: seed, chosen: chosen, docked: true)
            } else {
                goStore.open(to: dest, from: near.position, seed: seed, chosen: chosen, docked: true)
            }
        }
        close()
    }

    /// A place you searched in Where to? (or a recent one, or one of your own places) becomes the home's destination
    /// (0.20.2): the home shows the next rides there until you change it, or your school schedule takes over again
    /// (`HomeDest`). Home or School: back to your schedule when that's where it goes now; else nothing changes (Plan
    /// doesn't turn your direction). Nothing else uses it: school alarms and planned trips keep going to school.
    private func makeHome(_ e: PlanTripModel.End) {
        guard trip.phase == .idle, case .place(let p, let name) = e else { return }
        if p.key == Place.home.key || p.key == Place.school.key {
            guard live.custom != nil, p.key == (trip.direction == .toSchool ? Place.school.key : Place.home.key) else { return }
            live.go(to: nil)
        } else {
            let d = Destination(id: p.ids.first ?? "\(p.coordinate.latitude),\(p.coordinate.longitude)", name: name ?? p.name,
                                lat: p.coordinate.latitude, lon: p.coordinate.longitude)
            guard live.custom != d else { return }
            live.go(to: d)
        }
        // (a new question for the home: asked once now, then on its usual half minute)
        Task { await live.refresh(trip.direction, at: near.position) }
    }

    /// (0.47.0) A train from the list: the plan is made on it (`Planner.set`, as before) and it goes to the dock; Plan
    /// closes, back where you were.
    private func takeTrain(_ t: DoorTrip, out: Bool, day: Int) {
        if let e = PlannedDockStore.shared.take(t, out: out, day: day, planner: planner) { note = e; return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        close()
    }

    /// (travel S5, plan-8, INV-22) Remind me on the tapped trip: the plan keeps that trip by its TripKey (not the
    /// planner's own pick for the time), and what happened is shown and logged: the reminder's time, or why none comes.
    private func remind(out: Bool, take tapped: DoorTrip) {
        let t: Date, leave: Bool
        switch model.when {
        case .now: return
        case .leave(let d): t = d; leave = true
        case .arrive(let d): t = d; leave = false
        }
        if let e = planner.setArrive(out: out, time: t, tomorrow: dayOffset == 1, leave: leave, take: tapped) {
            note = e
            return
        }
        let now = Date()
        TravelHost.shared.send(.user(TC.UserIn(t: now.timeIntervalSince1970, remind: tapped.tripIn, tz: TravelHost.tz(now))))
        let r: Planner.Reminder = planner.reminder
        note = Planner.reminderNote(r, trip: tapped)
        FieldLog.shared.add(.ride, "plan · remind result · " + Planner.reminderWords(r))
    }

    /// (0.42.18) "Often full" on a way, and a less busy one still in time (by the time you want to be there, when
    /// you planned by arrival).
    private func busyNote(_ t: DoorTrip) -> BusyNote {
        let by: Date? = { if case .arrive(let d) = model.when { return d }; return nil }()
        let n = busy.note(for: t, among: model.options, beThere: by) { r in ns.rail(r)?.crowd ?? 0 }
        return BusyNote(full: n.full, less: n.less)
    }

    // MARK: sheets

    @ViewBuilder private func sheetView(_ s: PlanSheetKind) -> some View {
        switch s {
        case .pickFrom:
            EndPickerSheet(title: "From", allowHere: true, more: nil) { model.from = $0 }
        case .pickTo:
            EndPickerSheet(title: "Where to?", allowHere: model.from != .here, more: { after = $0 }) { model.to = $0; makeHome($0) }
        case .when:
            PlanWhenSheet(when: model.when, modes: model.modes, trainDay: model.trainDay, trains: trainOut != nil) { w, m, d in
                model.when = w; model.modes = m; model.trainDay = d
            }
            .presentationDetents([.medium, .large])
        case .wakeAtStop:
            WakeAtStopNew()
        case .route(let id):
            if let r = RoutePlan.all.first(where: { $0.id == id }) { StartSheet(req: StartRequest(route: r)).presentationDetents([.medium, .large]) }
        case .planned:
            PlannedTripsSheetNew()
        case .newPlan(let byArrival):
            // (0.43.5) planned: straight on to the planned trip, whose Go docks it (no extra tap through More ways)
            PlanSheet(byArrival: byArrival, done: { after = .planned })
        }
    }
}

/// One way there: its comparison label, the times, the rides as pills, and the change (red when it's tight).
struct OptionCard: View {
    let trip: DoorTrip
    let label: PlanCompare.Label?
    let selected: Bool
    var legBar = false
    /// (0.40) Its first ride has no live data close to leaving, on a line that has it (`GhostDepartures`).
    var mayNotRun = false
    /// (0.42.18) Often full, and a less busy one in time.
    var busy = BusyNote()
    var body: some View {
        let changes = Array(trip.rides.indices.dropFirst())
        let tight = changes.first { k in
            let ch = Fmt.mins(trip.rides[k].departure.timeIntervalSince(trip.rides[k - 1].arrival))
            return Risk.changeNote(after: trip.rides[k - 1], minutes: ch, walk: trip.rides[k].walkBefore, onto: trip.rides[k]).red
        }
        VStack(alignment: .leading, spacing: 8) {
            Text(label?.rawValue ?? "Option").font(DS.footnoteStrong).foregroundStyle(Self.labelInk(label))
            Text("\(Fmt.hhmm(trip.first.departure)) → \(Fmt.hhmm(trip.end))").font(DS.bigNumber).monospacedDigit().foregroundStyle(DS.text)
                .lineLimit(1).minimumScaleFactor(0.8)
            PickLines(trip: trip)
            // (0.52.3) where you change, so "IC › 305" doesn't read as a 305 from here: "IC to Eindhoven, then bus 305"
            if let v = Self.via(trip) {
                Text(v).font(DS.sub).foregroundStyle(DS.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            if legBar { DSLegBar(legs: NextTrip.legs(of: trip)) }
            if mayNotRun {
                Label(GhostDepartures.unsureText, systemImage: "antenna.radiowaves.left.and.right.slash")
                    .font(DS.footnoteStrong).foregroundStyle(DS.warning).lineLimit(2)
            }
            Group {
                if let k = tight {
                    let ch = Fmt.mins(trip.rides[k].departure.timeIntervalSince(trip.rides[k - 1].arrival))
                    Label("\(ch) min to change at \(Fmt.place(trip.rides[k - 1].toStop))", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(DS.warning)
                } else {
                    Text(note(changes.first)).foregroundStyle(DS.secondary)
                }
            }
            .font(DS.sub).monospacedDigit().lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)          // (0.43.5) wraps, never "2 min to cha…"
            if busy.full { BusyTagLine(note: busy) }
            StudentFareLine(rides: trip.rides)           // (0.36) with a student travel product
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.cardRadiusSmall, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.cardRadiusSmall, style: .continuous).stroke(selected ? DS.accent : .clear, lineWidth: 2))
        .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
        .accessibilityElement(children: .combine)
    }

    /// (0.52.3) "IC to Eindhoven, then bus 305" (nil: direct).
    static func via(_ trip: DoorTrip) -> String? {
        LineLabel.via(trip.rides.map { r in
            LineLabel.Leg(label: r.isTrain ? Transit.trainLabel(r.line) : r.line, kind: r.isTrain ? "train" : "bus",
                          to: Fmt.place(r.toStop))
        })
    }

    static func labelInk(_ l: PlanCompare.Label?) -> Color {
        switch l {
        case .fastest?, .surest?: return DS.accentText
        case .fastestTight?: return DS.warning
        default: return DS.secondary
        }
    }

    /// (0.43.5) "4 min to change at Den Bosch" when the change is tight (red), else nil.
    static func changeWarning(_ trip: DoorTrip) -> String? {
        for k in trip.rides.indices.dropFirst() {
            let ch = Fmt.mins(trip.rides[k].departure.timeIntervalSince(trip.rides[k - 1].arrival))
            if Risk.changeNote(after: trip.rides[k - 1], minutes: ch, walk: trip.rides[k].walkBefore, onto: trip.rides[k]).red {
                return "\(ch) min to change at \(Fmt.place(trip.rides[k - 1].toStop))"
            }
        }
        return nil
    }

    /// "Platform 4 · 7 min to change", "Direct · 3 min walk first".
    private func note(_ change: Int?) -> String {
        var parts: [String] = []
        if trip.first.isTrain, let p = trip.first.platform { parts.append("Platform \(p)") }
        if let k = change {
            parts.append("\(Fmt.mins(trip.rides[k].departure.timeIntervalSince(trip.rides[k - 1].arrival))) min to change")
        } else {
            parts.append("Direct")
            if trip.first.walkBefore > 0 { parts.append("\(trip.first.walkBefore) min walk first") }
        }
        return parts.joined(separator: " · ")
    }
}

/// (0.43.5) A way's lines as pills and how long it takes: on one line when it fits, else the time under the pills
/// (never cut).
struct PickLines: View {
    let trip: DoorTrip
    /// (0.45.0) The minutes' and chevrons' ink (on the filled dock: `DS.onAccent`).
    var ink: Color = DS.secondary
    var body: some View {
        let mins: String = Fmt.rideText(trip.end.timeIntervalSince(trip.start) / 60)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) {
                pills
                Text("· \(mins)").font(DS.footnote).monospacedDigit().foregroundStyle(ink).fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                pills
                Text(mins).font(DS.footnote).monospacedDigit().foregroundStyle(ink)
            }
        }
    }
    private var pills: some View {
        HStack(spacing: 5) {
            ForEach(Array(trip.rides.enumerated()), id: \.offset) { k, r in
                if k > 0 { Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(ink) }
                DSLinePill(line: r.isTrain ? Transit.trainLabel(r.line) : r.line, train: r.isTrain)
            }
        }
        .fixedSize()
    }
}

/// (0.42.18) What the busy-bus warning says about one way.
struct BusyNote: Equatable {
    var full = false
    var less: String? = nil
}

/// "Often full" as a small tag, and "Less busy: 07:41" beside it: one line, the tag never cut.
struct BusyTagLine: View {
    let note: BusyNote
    var body: some View {
        HStack(spacing: 6) {
            Label(BusyBus.tag, systemImage: "person.3.fill")
                .font(DS.caption).foregroundStyle(DS.warning)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(DS.warning.opacity(0.12), in: Capsule())
            if let l = note.less {
                Text(BusyBus.lessBusyWords(l)).font(DS.footnoteStrong).monospacedDigit().foregroundStyle(DS.accentText)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: picking where from and where to

/// A place to plan from or to: your location, your places, recent ones, or a stop or station by name. Picking a
/// destination with nothing typed also offers today's other ways to set an alarm (More ways).
struct EndPickerSheet: View {
    let title: String
    let allowHere: Bool
    let more: ((PlanSheetKind) -> Void)?
    let pick: (PlanTripModel.End) -> Void
    @ObservedObject private var places = PlacesStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hits: [Transit.StopHit] = []
    @State private var searching = false
    @State private var recents = PlanTripModel.recents()

    var body: some View {
        NavigationStack {
            List {
                if query.trimmingCharacters(in: .whitespaces).count < 2 {
                    if allowHere {
                        row(icon: "location.fill", title: "My location", sub: nil) { choose(.here) }
                    }
                    Section("Your places") {
                        ForEach(places.list) { p in row(icon: p.symbol, title: p.name, sub: nil) { choose(.place(places.place(p), name: p.name)) } }
                    }
                    if !recents.isEmpty {
                        Section("Recent") {
                            ForEach(recents) { d in row(icon: "clock.arrow.circlepath", title: d.short, sub: d.name == d.short ? nil : d.name) { choose(.place(d.place)) } }
                        }
                    }
                    if let more {
                        Section("More ways") { MoreWaysRows { k in more(k); dismiss() } }
                    }
                } else {
                    if searching && hits.isEmpty { HStack { ProgressView(); Text("Searching…").foregroundStyle(DS.secondary) } }
                    else if hits.isEmpty { Text("Nothing found for “\(query)”").foregroundStyle(DS.secondary) }
                    ForEach(hits) { h in
                        row(icon: h.icon, title: h.name, sub: h.sub) {
                            let d = Destination(id: h.id, name: h.name, lat: h.lat, lon: h.lon)
                            PlanTripModel.remember(d)
                            choose(.place(d.place))
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search anywhere")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task(id: query) {
                let q = query.trimmingCharacters(in: .whitespaces)
                guard q.count >= 2 else { hits = []; return }
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled else { return }
                searching = true
                let found = await Transit.findStopsAndPlaces(q)       // (0.42.19) addresses and places too
                searching = false
                guard !Task.isCancelled else { return }
                hits = found
                let streets = await Transit.withStreets(found)        // (0.54.4) then the places' streets
                guard !Task.isCancelled else { return }
                hits = streets
            }
        }
        .tint(DS.accentText)
    }

    private func choose(_ e: PlanTripModel.End) { pick(e); dismiss() }

    private func row(icon: String, title: String, sub: String?, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(DS.accentText).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(DS.bodyStrong).foregroundStyle(DS.text)
                    if let sub { Text(sub).font(DS.footnote).foregroundStyle(DS.secondary) }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Today's other ways to set off, kept within reach: an alarm at a single stop, one of your routes, and (0.47.0) your
/// planned trips once there is one. A train's time and Be there by are in When now (By train, Be there by), one level.
struct MoreWaysRows: View {
    @EnvironmentObject var planner: Planner
    let open: (PlanSheetKind) -> Void
    var body: some View {
        Group {
            item("mappin.and.ellipse", "Wake me at a stop", "A single stop, or one you saved") { open(.wakeAtStop) }
            ForEach(RoutePlan.all) { r in
                item("bell.and.waves.left.and.right", "My route \(r.name.lowercased())", "Watch for it, or start the alarm on board") { open(.route(r.id)) }
            }
            if let sub = plannedSub {
                item("calendar", "Planned trips", sub) { open(.planned) }
            }
        }
    }
    /// "Tomorrow · train at Breda 07:58", "Today · BUas by 09:00"; nil with nothing planned.
    private var plannedSub: String? {
        if let t = planner.trip { return "\(t.dayLabel) · \(TrainTime.words.arriveLeave(out: t.out)) \(t.time)" }
        if let a = planner.arrive { return "\(a.dayLabel) · \(a.out ? "school" : "home") \(a.leaving ? "leave" : "by") \(a.time)" }
        return nil
    }
    private func item(_ icon: String, _ title: String, _ sub: String, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(DS.accentText).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(DS.bodyStrong).foregroundStyle(DS.text)
                    Text(sub).font(DS.footnote).foregroundStyle(DS.secondary).monospacedDigit()
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(DS.secondary)
            }
            .frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// More ways, as a card over the map (Plan with nowhere picked yet).
struct MoreWaysList: View {
    let open: (PlanSheetKind) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("More ways").font(DS.headline).foregroundStyle(DS.text).padding(.bottom, 4)
            MoreWaysRows(open: open)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard(radius: DS.cardRadiusSmall, padding: 14)
    }
}

// MARK: when, and the options

/// "Leave now ▾": leave now, at a time, or be there by a time; (0.47.0) or by train (the day's trains, to School or
/// Home); and the options the planner has (trains or buses only).
struct PlanWhenSheet: View {
    let trains: Bool
    let done: (PlanCompare.When, String?, Int?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var kind: Int
    @State private var time: Date
    @State private var modes: String
    @State private var day: Int

    init(when: PlanCompare.When, modes: String?, trainDay: Int? = nil, trains: Bool = false,
         done: @escaping (PlanCompare.When, String?, Int?) -> Void) {
        self.done = done
        self.trains = trains
        switch when {
        case .now: _kind = State(initialValue: 0); _time = State(initialValue: Date().addingTimeInterval(30 * 60))
        case .leave(let d): _kind = State(initialValue: 1); _time = State(initialValue: d)
        case .arrive(let d): _kind = State(initialValue: 2); _time = State(initialValue: d)
        }
        if trains, trainDay != nil { _kind = State(initialValue: 3) }
        _day = State(initialValue: trainDay ?? (Calendar.current.component(.hour, from: Date()) >= 19 ? 1 : 0))
        _modes = State(initialValue: modes ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("When", selection: $kind) {
                        Text(trains ? "Now" : "Leave now").tag(0); Text("Leave at").tag(1); Text("Arrive by").tag(2)
                        if trains { Text("By train").tag(3) }
                    }
                    .pickerStyle(.segmented)
                    if kind == 1 || kind == 2 {
                        DatePicker(kind == 1 ? "Leave at" : "Be there by", selection: $time, in: Date().addingTimeInterval(-10 * 60)...Date().addingTimeInterval(30 * 86400))
                    } else if kind == 3 {
                        Picker("Day", selection: $day) { Text("Today").tag(0); Text("Tomorrow").tag(1) }
                            .pickerStyle(.segmented)
                    }
                } footer: {
                    if kind == 3 {
                        Text("The day’s trains. Tap one and it’s your trip, with the buses planned around it.")
                    }
                }
                if kind != 3 {
                    Section("Options") {
                        Picker("Travel by", selection: $modes) { Text("Bus and train").tag(""); Text("Train only").tag("RAIL"); Text("Bus only").tag("BUS") }
                    }
                }
            }
            .navigationTitle("When")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if kind == 3 {
                            done(.now, nil, day)
                        } else {
                            done(kind == 0 ? .now : kind == 1 ? .leave(time) : .arrive(time), modes.isEmpty ? nil : modes, nil)
                        }
                        dismiss()
                    }
                }
            }
        }
        .tint(DS.accentText)
    }
}
