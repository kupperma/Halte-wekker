import CoreLocation
import SwiftUI

/// (0.43.3) What the "What to wear" screen shows for one ride (design D1, Answer first): built by `WearStore` from
/// the ride's trip and the weather along it, and drawn by `WearScreen` as it is (so a probe can draw made-up ones).
struct WearShown: Equatable {
    struct Row: Equatable {
        let time: String
        let kind: WearTrip.Kind
        let title: String
        let detail: String
        var feels: String? = nil
        var tone: WearTrip.Tone = .mild
        var line: String = ""
        var train: Bool = false
    }
    struct Chart: Equatable {
        var start: Int
        var end: Int
        var points: [WearTrip.Hour]
        var bands: [ClosedRange<Int>]
        var rain: [ClosedRange<Int>]
        var labels: [WearTrip.Label]
    }
    enum Banner: Equatable {
        case loading
        case offline(sub: String)
        case noRide(sub: String)
    }

    var segment: String              // "Out", "Back"
    var segmentTime: String          // "07:12"
    var lead: String                 // "This morning · leave 07:12"
    var soon: String?                // "in 20 min"
    var banner: Banner?
    /// No weather yet: the ride and the trip, the rest as a skeleton.
    var waiting = false
    var items: [WearTrip.Item] = []
    var temp: String = ""
    var feels: String = ""
    var tone: WearTrip.Tone = .mild
    var sky: String = ""
    var skyIcon: String = "cloud"
    var asOf: String?
    var reason: WearTrip.Reason?
    var change: (title: String, detail: String)?
    var tripTitle: String
    var tripTime: String             // "1 h 40 min"
    var rows: [Row]
    var homeIcon: String = "house"
    var homeTitle: String = ""
    var homeLine: String = ""
    var chartTitle: String = ""
    var chart: Chart?

    static func == (a: WearShown, b: WearShown) -> Bool {
        a.segment == b.segment && a.segmentTime == b.segmentTime && a.lead == b.lead && a.soon == b.soon && a.banner == b.banner
            && a.waiting == b.waiting && a.items == b.items && a.temp == b.temp && a.feels == b.feels && a.sky == b.sky
            && a.asOf == b.asOf && a.reason == b.reason && a.change?.title == b.change?.title && a.rows == b.rows
            && a.homeLine == b.homeLine && a.chart == b.chart
    }
}

/// (0.43.3) The What to wear screen's rides and their weather: Out and Back for today (the Home card's trip, today's
/// school trip, the way home Your day found), moving to tomorrow after the last ride; with no ride, your usual school
/// day (the last trips seen, at their usual time). The weather is Open-Meteo's at each step of the trip (where you set
/// off, each change, where you're going) at the hour you're there, one small request per place, kept half an hour
/// (`WeatherMemo`) and the last answers kept on the phone for no internet.
@MainActor
final class WearStore: ObservableObject {
    static let shared = WearStore()

    @Published private(set) var shown: [WearShown] = []
    /// (0.52.x) Now, once its weather is in (the home's weather chip).
    var nowShown: WearShown? { shown.first { $0.segment == WearNow.Option.now.rawValue && !$0.waiting && !$0.temp.isEmpty } }
    @Published var selected = 0
    /// A widget asked for this screen (haltewekker://wear): the home opens it.
    @Published var ask = false
    @Published private(set) var loading = false
    /// The Home card's line: the outfit for its ride ("Winter coat, scarf, gloves" / "1°, feels −3° · cloudy, dry").
    @Published private(set) var entry: (items: [WearTrip.Item], line: String, tone: WearTrip.Tone, tripId: String)?

    private var card: (trip: DoorTrip, toHome: Bool, dest: String)?
    private var last: (key: String, at: Date)?
    /// (0.52.x) Where Now looks, read only: the ride, and the planner (its planned trip in the dock).
    private weak var tripManager: TripManager?
    private weak var planner: Planner?

    func attach(trip: TripManager, planner: Planner) {
        tripManager = trip
        self.planner = planner
    }

    private static let usualOutKey = "wear.usualOut"
    private static let usualBackKey = "wear.usualBack"
    private static let keptKey = "wear.kept."

    /// The Home card's trip: remembered as your usual way there (or back), and its outfit worked out.
    func offer(_ t: DoorTrip, toHome: Bool, dest: String) {
        if card?.trip.id == t.id && entry?.tripId == t.id { return }
        card = (t, toHome, dest)
        if let d = try? JSONEncoder().encode(t) { UserDefaults.standard.set(d, forKey: toHome ? Self.usualBackKey : Self.usualOutKey) }
        Task { await refresh() }
    }

    private static func usual(_ key: String) -> DoorTrip? {
        guard let d = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(DoorTrip.self, from: d)
    }

    // MARK: which rides

    private struct RidePlan {
        let trip: DoorTrip
        let dest: String
        let toHome: Bool
        let usual: Bool
        let day: Int
        /// The trip it was found as (a Now trip is cut to the part still ahead, which has another id).
        var id: String = ""
        var now = false
        var key: String { id.isEmpty ? trip.id : id }
    }

    // MARK: now

    /// (0.52.x) The ride that's running as a trip with times: its planned rides (a ride on one of your two routes,
    /// without them, has none).
    private static func rideTrip(_ m: TripManager) -> (trip: DoorTrip, toHome: Bool, dest: String)? {
        guard m.phase != .idle, m.phase != .finished, let r = m.route, let legs = r.custom, let pl = r.planned,
              pl.count == legs.count, !legs.isEmpty else { return nil }
        var rides: [Ride] = []
        for i in legs.indices {
            let l: Leg = legs[i], p: PlannedRide = pl[i]
            let next: Date? = i + 1 < pl.count ? pl[i + 1].departure : r.plannedEnd
            let arr: Date = p.arrival ?? next ?? p.departure.addingTimeInterval(1800)
            let c0 = l.from.coordinate, c1 = l.to.coordinate
            rides.append(Ride(tripId: p.tripId, line: p.line, name: p.line, isTrain: p.isTrain, departure: p.departure,
                              scheduledDeparture: p.scheduled ?? p.departure, arrival: arr, scheduledArrival: arr,
                              fromStop: l.from.name, fromId: l.from.ids.first ?? "", toStop: l.to.name, platform: p.platform,
                              live: false, cancelled: false, walkBefore: 0, num: p.num, headsign: p.headsign, plannedPlatform: p.platform,
                              fromLat: c0.latitude, fromLon: c0.longitude, toLat: c1.latitude, toLon: c1.longitude, agency: p.agency))
        }
        guard let f = rides.first, let z = rides.last else { return nil }
        let home: Bool = m.direction == .home
        return (DoorTrip(rides: rides, start: f.departure, end: z.arrival), home, home ? "Home" : (legs.last?.to.short ?? ""))
    }

    /// (0.52.x) The trip you're on or about to take, found the way the dock finds it (`WearNow.current`): the ride that's
    /// running, the trip in the dock (watched; one planned for later counts as planned), else a planned trip today (the
    /// Home card's, today's school trip, the way home) leaving within about 2 h. Cut to the part still ahead.
    private func current(now: Date, today: (out: RidePlan?, back: RidePlan?, day: Int)) -> RidePlan? {
        let cal = Calendar.current
        let today0: Date = cal.startOfDay(for: now)
        func m(_ d: Date) -> Int { minutes(d, from: today0) }
        var found: [String: (trip: DoorTrip, toHome: Bool, dest: String)] = [:]
        var cands: [WearNow.Candidate] = []
        func add(_ src: WearNow.Source, _ t: DoorTrip, _ toHome: Bool, _ dest: String) {
            guard !t.rides.isEmpty else { return }
            let k: String = src.rawValue + ":" + t.id
            found[k] = (t, toHome, toHome ? "Home" : dest)
            cands.append(WearNow.Candidate(id: k, source: src, leave: m(t.start), end: m(t.end), toHome: toHome))
        }
        if let tm = tripManager, let r = Self.rideTrip(tm) { add(.ride, r.trip, r.toHome, r.dest) }
        let go = GoStore.shared
        if go.isOpen, go.docked, let b = go.best { add(.dock, b, go.dest.key == Place.home.key, go.dest.short) }
        if let pl = planner, let it = PlannedDockStore.shared.item(pl, now: now), let d = it.door {
            add(.planned, d, !it.out, PlacesStore.shared.school?.name ?? Place.school.short)
        }
        if today.day == 0 {
            for p in [today.out, today.back].compactMap({ $0 }) where !p.usual { add(.planned, p.trip, p.toHome, p.dest) }
        }
        guard let pick = WearNow.current(cands, now: m(now)), let f = found[pick.id] else { return nil }
        let t = f.trip
        let cut = WearNow.trim(legs: t.rides.map { (dep: m($0.departure), arr: m($0.arrival)) }, start: m(t.start), now: m(now))
        guard cut.from < t.rides.count else { return nil }
        var rs: [Ride] = Array(t.rides[cut.from...])
        if !cut.walk, let f0 = rs.first { rs[0] = f0.walking(0) }
        let start: Date = cut.walk ? t.start : rs[0].departure
        return RidePlan(trip: DoorTrip(rides: rs, start: start, end: t.end), dest: f.dest, toHome: f.toHome, usual: false, day: 0,
                        id: t.id, now: true)
    }

    private func minutes(_ d: Date, from midnight: Date) -> Int { Int((d.timeIntervalSince(midnight) / 60).rounded(.down)) }

    /// Today's or tomorrow's rides, Out first.
    private func rides(now: Date) -> (out: RidePlan?, back: RidePlan?, day: Int, back0: Bool) {
        let cal = Calendar.current
        let today0: Date = cal.startOfDay(for: now)
        let schoolName: String = PlacesStore.shared.school?.name ?? Place.school.short
        var out: RidePlan?
        var back: RidePlan?
        if let c = card, cal.isDate(c.trip.start, inSameDayAs: now) {
            let p = RidePlan(trip: c.trip, dest: c.dest, toHome: c.toHome, usual: false, day: 0)
            if c.toHome { back = p } else { out = p }
        }
        if out == nil, let n = SchoolAlarm.shared.next, let t = n.trip, cal.isDate(t.start, inSameDayAs: now) {
            out = RidePlan(trip: t, dest: schoolName, toHome: false, usual: false, day: 0)
        }
        if back == nil, let t = DayModel.shared.wayHome[Fmt.ymd.string(from: now)] {
            back = RidePlan(trip: t, dest: "Home", toHome: true, usual: false, day: 0)
        }
        let nowMin: Int = minutes(now, from: today0)
        let pick = WearTrip.pick(now: nowMin, out: out.map { minutes($0.trip.start, from: today0) },
                                 back: back.map { minutes($0.trip.start, from: today0) })
        if pick.day == 0 {
            if out == nil && back == nil, let u = Self.usual(Self.usualOutKey) {
                let at: Date = SchoolAlarm.shared.next.flatMap { $0.leave }.flatMap { cal.isDate($0, inSameDayAs: now) ? $0 : nil }
                    ?? cal.date(byAdding: .minute, value: WearDay.defaultLeave, to: today0) ?? now
                out = RidePlan(trip: u.shifted(to: at), dest: schoolName, toHome: false, usual: true, day: 0)
            }
            return (out, back, 0, pick.back)
        }
        // tomorrow: its school trip, else the usual one at its leave time (08:00 when not known)
        let tomorrow0: Date = cal.date(byAdding: .day, value: 1, to: today0) ?? today0
        var o: RidePlan?
        if let n = SchoolAlarm.shared.next, let t = n.trip, cal.isDate(t.start, inSameDayAs: tomorrow0) {
            o = RidePlan(trip: t, dest: schoolName, toHome: false, usual: false, day: 1)
        } else if let u = Self.usual(Self.usualOutKey) {
            let planned: Date? = SchoolAlarm.shared.week.first { p in p.leave.map { cal.isDate($0, inSameDayAs: tomorrow0) } ?? false }?.leave
            let at: Date = planned ?? cal.date(byAdding: .minute, value: WearDay.defaultLeave, to: tomorrow0) ?? now
            o = RidePlan(trip: u.shifted(to: at), dest: schoolName, toHome: false, usual: planned == nil, day: 1)
        }
        return (o, nil, 1, false)
    }

    // MARK: the weather

    private struct Series {
        var hours: [WeatherHour]
        var kept: Date?             // an older answer, from the phone (no internet)
    }

    private static func key(_ c: CLLocationCoordinate2D) -> String {
        String(format: "%.2f,%.2f", (c.latitude * 100).rounded() / 100, (c.longitude * 100).rounded() / 100)
    }

    /// One place's hours: Open-Meteo's (kept half an hour by `WeatherMemo`), else the last answer kept on the phone.
    private func series(_ c: CLLocationCoordinate2D) async -> Series {
        let k = Self.key(c)
        let fresh: [WeatherHour] = await Weather.hourly(c)
        if !fresh.isEmpty {
            if let d = try? JSONEncoder().encode(fresh) {
                UserDefaults.standard.set(d, forKey: Self.keptKey + k)
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.keptKey + k + ".at")
            }
            return Series(hours: fresh, kept: nil)
        }
        guard let d = UserDefaults.standard.data(forKey: Self.keptKey + k),
              let h = try? JSONDecoder().decode([WeatherHour].self, from: d) else { return Series(hours: [], kept: nil) }
        let at = UserDefaults.standard.double(forKey: Self.keptKey + k + ".at")
        return Series(hours: h, kept: at > 0 ? Date(timeIntervalSince1970: at) : nil)
    }

    private static func hour(_ s: Series, at d: Date) -> WeatherHour? {
        s.hours.last { $0.time <= d } ?? s.hours.first
    }

    private static func wx(_ h: WeatherHour, at d: Date, series s: Series, midnight: Date) -> WearTrip.Wx {
        let hr: Int = Calendar.current.component(.hour, from: h.time)
        var w = WearTrip.Wx(temp: h.temp, feels: h.feels)
        w.wet = h.wet; w.rain = h.rain; w.wind = h.wind; w.code = h.code; w.uv = h.uv ?? 0; w.day = hr >= 7 && hr < 19
        let wets: [(minute: Int, wet: Bool)] = s.hours.map { (minute: Int($0.time.timeIntervalSince(midnight) / 60), wet: $0.wet) }
        w.rainUntil = WearTrip.wetUntil(hours: wets, at: Int(d.timeIntervalSince(midnight) / 60))
        return w
    }

    /// Where a trip's step is: 0 where you set off, k the k-th ride's stop, the end where you're going.
    private static func coordinate(_ t: DoorTrip, place: Int, toHome: Bool) -> CLLocationCoordinate2D {
        let fallbackFrom: CLLocationCoordinate2D = toHome ? Place.school.coordinate : Place.home.coordinate
        let fallbackTo: CLLocationCoordinate2D = toHome ? Place.home.coordinate : Place.school.coordinate
        if place >= t.rides.count {
            let l = t.last
            if let a = l.toLat, let o = l.toLon { return CLLocationCoordinate2D(latitude: a, longitude: o) }
            return fallbackTo
        }
        let r = t.rides[place]
        if let a = r.fromLat, let o = r.fromLon { return CLLocationCoordinate2D(latitude: a, longitude: o) }
        return place == 0 ? fallbackFrom : fallbackTo
    }

    // MARK: building the screen

    func refresh(force: Bool = false) async {
        let now = Date()
        var r = rides(now: now)
        // the way home today, as Your day finds it (after the day's last class), when it isn't known yet
        if let o = r.out, o.day == 0, !o.usual, r.back == nil {
            await DayModel.shared.load()
            if let end = SchoolAlarm.classesEnd(DayModel.shared.events, on: now) {
                await DayModel.shared.askWayHome(day: Fmt.ymd.string(from: now), after: end)
                r = rides(now: now)
            }
        }
        // (0.52.x) Now first, then Out and Back: only the ones there are (one that is the Now trip drops out)
        let cur: RidePlan? = current(now: now, today: (r.out, r.back, r.day))
        let today0: Date = Calendar.current.startOfDay(for: now)
        func ref(_ p: RidePlan?) -> WearNow.Ref? {
            p.map { WearNow.Ref(id: $0.key, toHome: $0.toHome, leave: minutes($0.trip.start, from: today0)) }
        }
        let options: [WearNow.Option] = WearNow.options(now: ref(cur), out: ref(r.out), back: ref(r.back))
        let plans: [RidePlan] = options.compactMap { o -> RidePlan? in
            switch o {
            case .now: return cur
            case .out: return r.out
            case .back: return r.back
            }
        }
        let backAt: Int? = options.firstIndex(of: .back)
        let opening: Int = cur != nil ? 0 : (r.back0 ? (backAt ?? 0) : 0)
        let key: String = ([cur?.trip.id ?? "-"] + plans.map(\.key) + ["\(r.day)"]).joined(separator: "|")
        if !force, let l = last, l.key == key, now.timeIntervalSince(l.at) < 20 * 60, !shown.isEmpty { return }
        guard !loading else { return }
        loading = true
        defer { loading = false }
        // the rides at once (the weather fills in)
        if shown.isEmpty || last?.key != key {
            shown = plans.map { build($0, other: nil, weather: [:], now: now, waiting: true, offline: nil) }
            selected = opening
        }
        // the places along both rides, each asked once
        var coords: [String: CLLocationCoordinate2D] = [:]
        for p in plans {
            for i in 0...p.trip.rides.count {
                let c = Self.coordinate(p.trip, place: i, toHome: p.toHome)
                coords[Self.key(c)] = c
            }
        }
        coords[Self.key(Place.home.coordinate)] = Place.home.coordinate
        var weather: [String: Series] = [:]
        await withTaskGroup(of: (String, Series).self) { g in
            for (k, c) in coords { g.addTask { @MainActor in (k, await self.series(c)) } }
            for await (k, s) in g { weather[k] = s }
        }
        let kept: Date? = weather.values.compactMap(\.kept).min()
        let none: Bool = weather.values.allSatisfy { $0.hours.isEmpty }
        var offline: Date?? = nil
        if none { offline = .some(nil) } else if let k = kept { offline = .some(k) }
        var out: [WearShown] = []
        for p in plans {
            // Out and Back are each other's (the way back, the hours until home); Now stands alone
            let other: RidePlan? = p.now ? nil : plans.first { !$0.now && $0.key != p.key }
            out.append(build(p, other: other, weather: weather, now: now, waiting: none, offline: offline))
        }
        shown = out
        if last?.key != key { selected = opening }
        last = (key, now)
        if let c = card, let i = plans.firstIndex(where: { $0.key == c.trip.id }), !out[i].waiting {
            let s: WearShown = out[i]
            entry = (s.items, s.temp.isEmpty ? "" : entryWords(s), s.tone, c.trip.id)
        }
    }

    /// The screen for given trips and hours, without asking anyone (the simulator probe's made-up morning).
    func madeUp(out: DoorTrip, back: DoorTrip?, dest: String, now: Date, hours: (CLLocationCoordinate2D) -> [WeatherHour]) -> [WearShown] {
        let o = RidePlan(trip: out, dest: dest, toHome: false, usual: false, day: 0)
        let b: RidePlan? = back.map { RidePlan(trip: $0, dest: "Home", toHome: true, usual: false, day: 0) }
        var weather: [String: Series] = [:]
        for p in [o] + (b.map { [$0] } ?? []) {
            for i in 0...p.trip.rides.count {
                let c = Self.coordinate(p.trip, place: i, toHome: p.toHome)
                weather[Self.key(c)] = Series(hours: hours(c), kept: nil)
            }
        }
        weather[Self.key(Place.home.coordinate)] = Series(hours: hours(Place.home.coordinate), kept: nil)
        var out: [WearShown] = [build(o, other: b, weather: weather, now: now, waiting: false, offline: nil)]
        if let b { out.append(build(b, other: o, weather: weather, now: now, waiting: false, offline: nil)) }
        return out
    }

    private func entryWords(_ s: WearShown) -> String {
        let sky: String = s.sky.prefix(1).lowercased() + s.sky.dropFirst()
        return "\(s.temp), feels \(s.feels) · \(sky)"
    }

    private func build(_ p: RidePlan, other: RidePlan?, weather: [String: Series], now: Date, waiting: Bool, offline: Date??) -> WearShown {
        let cal = Calendar.current
        let midnight: Date = cal.startOfDay(for: p.trip.start)
        func m(_ d: Date) -> Int { minutes(d, from: midnight) }
        let t = p.trip
        let legs: [WearTrip.Leg] = t.rides.map {
            WearTrip.Leg(line: $0.isTrain ? Transit.trainLabel($0.line) : $0.line, train: $0.isTrain, from: Fmt.place($0.fromStop),
                         to: Fmt.place($0.toStop), dep: m($0.departure), arr: m($0.arrival), walkBefore: $0.walkBefore)
        }
        let steps: [WearTrip.Step] = WearTrip.steps(start: m(t.start), end: m(t.end), legs: legs, dest: p.dest)
        let leave: Int = m(t.start)
        let nowMin: Int = minutes(now, from: midnight)
        let placeName: String = p.toHome ? (other?.dest ?? PlacesStore.shared.school?.name ?? "") : ""
        let lead: String = p.now
            ? WearNow.lead(toHome: p.toHome, dest: p.dest, leave: leave, arrive: m(t.end), now: nowMin)
            : WearTrip.lead(day: p.day, leave: leave, back: p.toHome, place: placeName, usual: p.usual)
        let segment: WearNow.Option = p.now ? .now : (p.toHome ? .back : .out)
        let tripTitle: String = p.usual ? "Usual trip to \(p.dest)" : (p.toHome ? "Your trip home" : "Your trip to \(p.dest)")
        let spanMin: Int = max(0, m(t.end) - leave)
        let tripTime: String = spanMin >= 60 ? "\(spanMin / 60) h \(String(format: "%02d", spanMin % 60)) min" : "\(spanMin) min"
        var s = WearShown(segment: segment.rawValue, segmentTime: WearTrip.clock(leave), lead: lead,
                          soon: WearTrip.soon(day: p.day, leave: leave, now: nowMin), banner: nil, tripTitle: tripTitle, tripTime: tripTime,
                          rows: steps.map { WearShown.Row(time: WearTrip.clock($0.at), kind: $0.kind, title: $0.title, detail: $0.detail,
                                                           line: $0.line, train: $0.train) })
        if p.usual { s.banner = .noRide(sub: "Showing your usual school day.") }
        if waiting {
            s.waiting = true
            if case .some(.none) = offline { s.banner = .offline(sub: "No forecast yet. Try again when you're online.") }
            else if s.banner == nil { s.banner = .loading }
            return s
        }
        // the weather at each step: where it is, the hour you're there
        var wx: [WearTrip.Wx?] = []
        for st in steps {
            guard st.outdoor else { wx.append(nil); continue }
            let mid: Date = midnight.addingTimeInterval(Double(st.at * 60 + st.minutes * 30))
            let c = Self.coordinate(t, place: st.place, toHome: p.toHome)
            guard let ser = weather[Self.key(c)], let h = Self.hour(ser, at: mid) else { wx.append(nil); continue }
            wx.append(Self.wx(h, at: midnight.addingTimeInterval(Double(st.at * 60)), series: ser, midnight: midnight))
        }
        let originSeries: Series? = weather[Self.key(Self.coordinate(t, place: 0, toHome: p.toHome))]
        let destSeries: Series? = weather[Self.key(Self.coordinate(t, place: t.rides.count, toHome: p.toHome))]
        guard let os = originSeries, let h0 = Self.hour(os, at: t.start) else {
            s.waiting = true
            if s.banner == nil { s.banner = .loading }
            return s
        }
        let start: WearTrip.Wx = Self.wx(h0, at: t.start, series: os, midnight: midnight)
        // the hours from leaving until home
        let home: Int? = p.toHome ? m(t.end) : other.map { minutes($0.trip.end, from: midnight) }
        let span = WearTrip.span(leave: leave, home: home)
        let outEnd: Int = m(t.end)
        let backStart: Int? = p.toHome ? nil : other.map { minutes($0.trip.start, from: midnight) }
        func seriesAt(_ minute: Int) -> Series? {
            if p.toHome { return minute < outEnd ? os : (destSeries ?? os) }
            if minute < outEnd { return os }
            if let b = backStart, minute >= b + 30 { return os }
            return destSeries ?? os
        }
        var points: [WearTrip.Hour] = []
        var rainBands: [ClosedRange<Int>] = []
        var mm: Int = span.start
        while mm <= span.end {
            if let ser = seriesAt(mm), let h = Self.hour(ser, at: midnight.addingTimeInterval(Double(mm * 60))) {
                points.append(WearTrip.Hour(minute: mm, feels: h.feels))
                if h.wet {
                    let a: Int = max(span.start, mm), b: Int = min(span.end, (mm / 60 + 1) * 60)
                    if let l = rainBands.last, l.upperBound >= a { rainBands[rainBands.count - 1] = l.lowerBound...max(l.upperBound, b) }
                    else if b > a { rainBands.append(a...b) }
                }
            }
            if mm == span.end { break }
            mm = min(span.end, (mm / 60 + 1) * 60)
        }
        let outdoor: [WearTrip.Wx] = wx.compactMap { $0 }
        // a wet way back: the umbrella too
        var backWet = false
        if !p.toHome, let o = other, let ds = destSeries, let hb = Self.hour(ds, at: o.trip.start) { backWet = hb.wet }
        let outfit = WearTrip.outfit(outdoor: outdoor, start: start, hours: points, backWet: backWet)
        s.items = outfit.items
        s.temp = WearTrip.deg(start.temp)
        s.feels = WearTrip.deg(start.feels)
        s.tone = WearTrip.tone(start).rawValue == "rain" ? .mild : WearTrip.tone(start)
        let wetLater: Bool = !start.wet && outdoor.contains { $0.wet }
        s.sky = WearTrip.sky(start, wetLater: wetLater)
        s.skyIcon = Self.skyIcon(start)
        s.reason = WearTrip.reason(steps, wx)
        s.change = outfit.change.map { (WearTrip.changeTitle($0), WearTrip.changeDetail($0)) }
        s.rows = steps.enumerated().map { i, st in
            let w: WearTrip.Wx? = i < wx.count ? wx[i] : nil
            return WearShown.Row(time: WearTrip.clock(st.at), kind: st.kind, title: st.title, detail: WearTrip.detail(st, w),
                                 feels: w.map { WearTrip.deg($0.feels) }, tone: w.map { WearTrip.tone($0) } ?? .mild,
                                 line: st.line, train: st.train)
        }
        // the way back (or, on the way back, tomorrow), in one line
        let coldest: Double = outdoor.map(\.feels).min() ?? start.feels
        let outWet: Bool = outdoor.contains { $0.wet }
        if p.toHome {
            s.homeIcon = "calendar"
            let tomorrow0: Date = cal.date(byAdding: .day, value: 1, to: midnight) ?? midnight
            let planned: Date? = SchoolAlarm.shared.week.first { q in q.leave.map { cal.isDate($0, inSameDayAs: tomorrow0) } ?? false }?.leave
            let at: Date = planned ?? cal.date(byAdding: .minute, value: WearDay.defaultLeave, to: tomorrow0) ?? tomorrow0
            if let hs = weather[Self.key(Place.home.coordinate)], let h = Self.hour(hs, at: at), cal.isDate(h.time, inSameDayAs: at) {
                let w = Self.wx(h, at: at, series: hs, midnight: tomorrow0)
                let next = WearTrip.outfit(outdoor: [w], start: w, hours: [], backWet: false)
                s.homeTitle = "Tomorrow · leave \(Self.hm(at))"
                s.homeLine = WearTrip.nextLine(w, items: next.items, before: outfit.items)
            } else {
                s.homeTitle = "Tomorrow · leave \(Self.hm(at))"
                s.homeLine = "The forecast for tomorrow comes later today."
            }
        } else if let o = other, let ds = destSeries, let hb = Self.hour(ds, at: o.trip.start) {
            s.homeTitle = "Coming home · \(Self.hm(o.trip.start))"
            s.homeLine = WearTrip.backLine(Self.wx(hb, at: o.trip.start, series: ds, midnight: midnight), items: outfit.items,
                                           outFeels: coldest, outWet: outWet)
        } else if let ds = destSeries, let hb = Self.hour(ds, at: midnight.addingTimeInterval(Double(span.end * 60))) {
            s.homeTitle = "Later at \(p.dest) · \(WearTrip.clock(span.end))"
            s.homeLine = WearTrip.backLine(Self.wx(hb, at: hb.time, series: ds, midnight: midnight), items: outfit.items,
                                           outFeels: coldest, outWet: outWet)
        }
        var bands: [ClosedRange<Int>] = [leave...max(leave, outEnd)]
        if let o = other, !p.toHome {
            let a: Int = minutes(o.trip.start, from: midnight), b: Int = minutes(o.trip.end, from: midnight)
            if a < span.end { bands.append(a...min(span.end, max(a, b))) }
        }
        s.chartTitle = "Feels-like, until home \(WearTrip.clock(span.end))"
        if !p.toHome && home == nil { s.chartTitle = "Feels-like, until \(WearTrip.clock(span.end))" }
        s.chart = WearShown.Chart(start: span.start, end: span.end, points: points, bands: bands, rain: rainBands,
                                  labels: WearTrip.labels(start: span.start, end: span.end))
        if case .some(.some(let k)) = offline {
            let age: Int = max(0, Int(now.timeIntervalSince(k) / 60))
            let ageText: String = age >= 60 ? "\(age / 60) h \(String(format: "%02d", age % 60)) min old" : "\(age) min old"
            s.banner = .offline(sub: "Forecast from \(Self.hm(k)), \(ageText)")
            s.asOf = "as of \(Self.hm(k))"
        }
        return s
    }

    /// "17:40" on the phone's own clock (as the minutes `WearTrip` counts from its midnight).
    private static let hmF: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "HH:mm"; return f }()
    static func hm(_ d: Date) -> String { hmF.string(from: d) }

    /// The sky as an SF Symbol, outlined (one weight with the rest).
    static func skyIcon(_ w: WearTrip.Wx) -> String {
        switch w.code {
        case 0: return w.day ? "sun.max" : "moon.stars"
        case 1, 2: return w.day ? "cloud.sun" : "cloud.moon"
        case 45, 48: return "cloud.fog"
        case 51...57: return "cloud.drizzle"
        case 61...67, 80...82: return "cloud.rain"
        case 71...77, 85, 86: return "cloud.snow"
        case 95...99: return "cloud.bolt.rain"
        default: return "cloud"
        }
    }
}

extension DoorTrip {
    /// The same trip, moved so it starts at `at` (your usual trip on another day).
    func shifted(to at: Date) -> DoorTrip {
        let d: TimeInterval = at.timeIntervalSince(start)
        let rs: [Ride] = rides.map { r in
            var n = Ride(tripId: r.tripId, line: r.line, name: r.name, isTrain: r.isTrain, departure: r.departure + d,
                         scheduledDeparture: r.scheduledDeparture + d, arrival: r.arrival + d, scheduledArrival: r.scheduledArrival + d,
                         fromStop: r.fromStop, fromId: r.fromId, toStop: r.toStop, platform: r.platform, live: false, cancelled: false,
                         walkBefore: r.walkBefore, num: r.num, headsign: r.headsign, plannedPlatform: r.plannedPlatform,
                         fromLat: r.fromLat, fromLon: r.fromLon, toLat: r.toLat, toLon: r.toLon, agency: r.agency)
            n.walkMetres = r.walkMetres
            return n
        }
        return DoorTrip(rides: rs, start: start + d, end: end + d)
    }
}
