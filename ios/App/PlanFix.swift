import Foundation

// 0.42.8: two field reports on the planner's ways. Plain rules (Foundation only), tested in `PlanFixTests`; Android has
// the same (`data/PlanFix.kt`, `PlanFixTest`).
// - "The app missed this one" (Breda 14:48: the 14:38 Intercity to Eindhoven, 10 min late, still at platform 3, never
//   offered): a way is kept by its live departure, never its timetable time; at a station the planner is asked from 15
//   minutes back, so a late train still to leave is in the answer.
// - "In the mornings ... it says it's a 10-minute walk. It's more like 3–4 minutes. ... it sometimes recommends taking
//   the bus near my home to then take the other bus": a walk is timed by its distance (the planner's foot route, or the
//   straight line when that route is odd), and a short hop is swapped for walking straight to the next ride's stop.

/// Ways kept and ordered by their live times.
enum LiveKeep {
    /// The planner is asked this much before now: at (or near) a station 15 minutes, so a late train whose timetable
    /// time has passed is in the answer; elsewhere 2 minutes (as before).
    static func askAt(now: Date, atStation: Bool) -> Date {
        now.addingTimeInterval(atStation ? -15 * 60 : -120)
    }

    /// How many ways to ask for: a few more when asking from further back (the ones gone take places in the answer).
    static func count(_ n: Int, atStation: Bool) -> Int { atStation ? n + 3 : n }

    /// One way as these rules see it.
    struct Way: Equatable {
        var departure: Date             // its first ride's live departure (the timetable's when there are no live times)
        var scheduled: Date             // …the timetable's
        var start: Date                 // when you'd leave your door (or where you are)
        var cancelled = false
    }

    /// Still to catch: its live departure no more than 30 s ago, not cancelled, and you'd have had to set off at most
    /// a minute and a half ago. The timetable time doesn't count.
    static func keep(_ w: Way, now: Date) -> Bool {
        !w.cancelled && w.departure >= now.addingTimeInterval(-30) && w.start >= now.addingTimeInterval(-90)
    }

    /// The order the next ones are shown in: by live departure.
    static func order(_ ws: [Way]) -> [Int] {
        ws.indices.sorted { ws[$0].departure < ws[$1].departure }
    }

    /// Every change still made (by the minutes from one ride's arrival to the next one's departure, at least the walk
    /// between them and one minute), after live times moved a ride.
    static func connects(arrivals: [Date], departures: [Date], walks: [Int]) -> Bool {
        guard arrivals.count == departures.count, departures.count == walks.count else { return false }
        for k in departures.indices.dropFirst() {
            let room: TimeInterval = departures[k].timeIntervalSince(arrivals[k - 1])
            if room < Double(max(1, walks[k])) * 60 { return false }
        }
        return true
    }

    /// "The 14:38 to Eindhoven Centraal is 10 min late — leaves 14:48 from platform 3"
    static func lateWords(line: String, to: String, scheduled: Date, departure: Date, platform: String?, clock: (Date) -> String) -> String {
        let m: Int = Int((departure.timeIntervalSince(scheduled) / 60).rounded())
        let at: String = platform.map { " from platform \($0)" } ?? ""
        return "The \(clock(scheduled)) \(line) to \(to) is \(m) min late — leaves \(clock(departure))\(at)"
    }
}

/// Walks timed by their distance, and a short hop swapped for the walk.
enum WalkFirst {
    static let plannerSpeed: Double = 1.2           // m/s: Transitous' own
    static let walksNeeded = 5
    /// The straight line times this is about the walk.
    static let streets: Double = 1.3
    /// A foot route more than this times the straight line is odd (a detour round a missing path): the straight line.
    static let odd: Double = 2.0

    /// Your speed: learned from at least 5 walks, else the planner's.
    static func speed(learned: Double?, walks: Int) -> Double {
        guard let v = learned, v > 0, walks >= walksNeeded else { return plannerSpeed }
        return v
    }

    /// The metres it walks: the planner's foot route, unless that's over twice the straight line (then the straight
    /// line × 1.3); without the planner's, the straight line × 1.3.
    static func metres(planner: Double?, straight: Double?) -> Double? {
        if let p = planner, p > 0 {
            if let s = straight, s > 0, p > s * odd { return s * streets }
            return p
        }
        return straight.map { $0 * streets }
    }

    /// Minutes for `metres` at `speed` (whole minutes up, at least one).
    static func minutes(metres: Double, speed: Double) -> Int {
        max(1, Int((metres / max(0.3, speed) / 60).rounded(.up)))
    }

    /// The walk the way counts on: by its distance at the speed it was planned with, never longer than the planner's
    /// own minutes (no slack added twice). Unknown distance: the planner's.
    static func walk(plannerMinutes: Int, metres m: Double?, speed: Double) -> Int {
        guard plannerMinutes > 0, let m else { return plannerMinutes }
        return min(plannerMinutes, minutes(metres: m, speed: speed))
    }

    /// A way that starts with a short ride (6 minutes or less) to the next ride's stop: the minutes to walk straight
    /// there instead, when you make that same next ride (a minute to spare) and the walk takes no more than 1.3 × what
    /// the hop takes (from leaving to the next ride). Nil: keep the hop.
    static func walkInstead(rideMinutes: Double, now: Date, start: Date, nextDeparture: Date, walkMetres: Double, speed: Double) -> Int? {
        guard rideMinutes <= 6, walkMetres > 0 else { return nil }
        let w: Int = minutes(metres: walkMetres, speed: speed)
        let leave: Date = max(now, start)
        guard now.addingTimeInterval(Double(w + 1) * 60) <= nextDeparture else { return nil }
        let hop: Double = nextDeparture.timeIntervalSince(leave) / 60
        guard Double(w) <= 1.3 * hop else { return nil }
        return w
    }

    /// "walk · planner 10 min (780 m) · yours 4 min (1.35 m/s) · used yours"
    static func logLine(plannerMinutes: Int, plannerMetres: Double?, yours: Int, speed: Double, usedYours: Bool) -> String {
        let m: String = plannerMetres.map { " (\(Int($0.rounded())) m)" } ?? ""
        let v: String = String(format: "%.2f", speed)
        return "walk · planner \(plannerMinutes) min\(m) · yours \(yours) min (\(v) m/s) · used \(usedYours ? "yours" : "the planner's")"
    }
}

/// (0.42.8) NS's live board merged into a station's ways (`Transit.nsLive`): a way's first train found on the board by
/// its number (with a planned and an actual time) moves to its live time, every leg of that trip with it
/// (`NearbyLive`); a way whose changes it no longer makes (`LiveKeep.connects`) goes. Shared vectors
/// `docs/ns-live-vectors.json` (`NSLiveMergeTests`; Android `NSLiveMerge`, `NSLiveMergeTest`).
enum NSLiveMerge {
    struct Dep: Equatable {
        var num: String
        var planned: Date?
        var actual: Date?
    }

    struct Leg: Equatable {
        var tripId: String
        var num: String
        var train: Bool
        var departure: Date
        var scheduledDeparture: Date
        var arrival: Date
        var scheduledArrival: Date
        var live: Bool
        var toStop: String
        var walkBefore: Int
    }

    struct Way: Equatable {
        var start: Date
        var end: Date
        var legs: [Leg]
    }

    /// Each way as it is now (the same order), or nil where it goes. (travel S8b, live-13, INV-35) `asOf`: when NS gave
    /// the board (`NSStore.boardAt`), never the merge's own now: a board older than NS's limit (one kept through a
    /// failed fetch used to count as new) is not laid over the ways, nor over a first ride that is live from a newer
    /// answer (`answered`: when the ways' answer came; `TC.Feed.nsLays`). NS's actual time is taken as it is: NS's delay
    /// is no longer laid on the leg's own timetable time (the two timetables can differ by minutes).
    static func apply(_ ways: [Way], board: [Dep], asOf: Date?, answered: Date?, now: Date) -> [Way?] {
        var ups: [NearbyLive.Update] = []
        let t: Double = now.timeIntervalSince1970
        for w in ways {
            guard let f = w.legs.first, f.train, !f.num.isEmpty, let at = asOf,
                  let d = board.first(where: { $0.num == f.num }), d.planned != nil, let a = d.actual else { continue }
            let lays: Bool = TC.Feed.nsLays(boardAsOf: at.timeIntervalSince1970, wayLive: f.live,
                                            answered: answered?.timeIntervalSince1970, t: t)
            guard lays else { continue }
            ups.append(NearbyLive.Update(tripId: f.tripId, departureDelay: a.timeIntervalSince(f.scheduledDeparture), live: true, asOf: at))
        }
        guard !ups.isEmpty else { return ways }
        let byTrip: [String: NearbyLive.Update] = NearbyLive.merge([:], ups)
        return ways.map { w -> Way? in
            guard let f = w.legs.first, byTrip[f.tripId] != nil else { return w }
            let legs: [NearbyLive.Leg] = w.legs.map { l in
                NearbyLive.Leg(tripId: l.tripId, departure: l.departure, scheduledDeparture: l.scheduledDeparture, arrival: l.arrival,
                               scheduledArrival: l.scheduledArrival, live: l.live, toStop: l.toStop)
            }
            let r = NearbyLive.trip(start: w.start, end: w.end, legs: legs, updates: byTrip, answered: nil)
            var out: [Leg] = []
            for (o, n) in zip(w.legs, r.legs) {
                var l = o
                l.departure = n.departure
                l.arrival = n.arrival
                l.live = n.live
                out.append(l)
            }
            let ok: Bool = LiveKeep.connects(arrivals: out.map(\.arrival), departures: out.map(\.departure), walks: out.map(\.walkBefore))
            return ok ? Way(start: r.start, end: r.end, legs: out) : nil
        }
    }
}

/// (travel S8a, plan-5, SPEC 4.14) Plan stays fresh while it is open: the screen's existing 15 s clock re-reads the
/// stores (a plan event with the metres moved: the rows judged again at that time) and asks the planner again when
/// the frame says a re-ask is due (never asked yet, 2 min since the last answer, or a move of 150 m or more from where
/// it last asked), and never sooner than a minute after the host's last ask, so a ride in a bus never asks on every
/// tick. The ask goes through the Transitous limiter and `PlanMemo` like the first one. Plain values, tested
/// (`PlanRefreshTests`).
enum PlanRefresh {
    /// s: the stores are re-read this often (the screen's existing clock).
    static let reread: Double = 15
    /// s: the planner is asked again at most this often by time (`TC.Plan.askEvery`).
    static let every: Double = TC.Plan.askEvery
    /// m: or after a move this far from where it was last asked (`TC.Plan.askMoved`).
    static let moved: Double = TC.Plan.askMoved
    /// s: the host never asks again sooner than this after its last ask, whatever the move (SPEC 9 risk 12: Plan's
    /// re-ask at most once a minute).
    static let floor: Double = 60

    /// A re-ask is due (the frame's `askDue`, tc-plan-vectors.json refreshDue): no ask yet, 2 min since the last, or a
    /// 150 m move since its place (`moved`: nil, no move known).
    static func due(lastAsk: Double?, now: Double, moved: Double?) -> Bool {
        TC.Plan.refreshDue(lastAsk: lastAsk, now: now, moved: moved)
    }

    /// The host asks when it is due and a minute has passed since its own last ask (or there was none).
    static func ask(due: Bool, lastAsk: Double?, now: Double) -> Bool {
        guard due else { return false }
        guard let l = lastAsk, l.isFinite, now.isFinite else { return true }
        return now - l >= floor
    }

    /// (travel S8a review) The screen's clock re-reads and asks only while Plan is in front (the app active). A ride or a
    /// dock watch keeps the app running in the background, and SwiftUI does not stop a view's task there, so Plan left
    /// open under a locked phone would ask the planner every minute or two for the whole ride.
    static func ticks(active: Bool) -> Bool { active }

    /// (travel S8a review) While a ride runs the planner is not asked again (the ride's own live asks share the
    /// Transitous limiter; on a bus every tick is a 150 m move); the rows are still re-read on the clock.
    static func asks(riding: Bool) -> Bool { !riding }
}

/// (travel S8a review, plan-5) Which of Plan's answers still count. A new question or Clear moves `question`: every
/// answer still on its way for an older one goes unused. Every ask of the main answer moves `main` (a quiet refresh
/// too), so an older main answer goes unused. A quiet refresh never moves `question`, so a later page or another way
/// asked for the same question is still taken when it comes. `page` moves with each later-page ask: a page that comes
/// for an older question puts its loading mark back only while no newer page was asked since. Plain values, tested
/// (`PlanRefreshTests.test_rounds`).
struct PlanRounds: Equatable {
    struct Main: Equatable {
        let question: Int
        let main: Int
    }

    struct Page: Equatable {
        let question: Int
        let page: Int
    }

    private(set) var question = 0
    private(set) var main = 0
    private(set) var page = 0

    /// A new question (`quiet` false) or a quiet refresh of the same one: the main answer's ticket.
    mutating func ask(quiet: Bool) -> Main {
        if !quiet { question += 1 }
        main += 1
        return Main(question: question, main: main)
    }

    /// Clear, or a refresh that found no trips: every answer still on its way goes unused.
    mutating func drop() {
        question += 1
        main += 1
    }

    /// A later page's ticket.
    mutating func askPage() -> Page {
        page += 1
        return Page(question: question, page: page)
    }

    /// The main answer of this ticket is still the one to show.
    func current(_ m: Main) -> Bool { m.question == question && m.main == main }

    /// An answer asked for question `q` (a later page, another way) still counts.
    func current(question q: Int) -> Bool { q == question }

    /// A page that came for an older question: its loading mark is still its own to put back (no newer page asked).
    func ownsLoading(_ p: Page) -> Bool { p.page == page }
}
