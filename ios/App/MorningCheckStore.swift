import Foundation
import UserNotifications

/// (0.54.11) The morning trip check (`MorningCheck`'s rules), built on the school alarm's trip and its "Leave now": armed
/// with that trip when "Leave now" is (`LeaveNow.arm`), looked at once in the moments iOS lets the app run 30 to 5
/// minutes before you leave (each plan, the background wake-up `SchoolAlarm.scheduleBackground` asks for 25 minutes
/// before, the app in front). It asks each ride's live departure from its stop (as "Leave now" does), and for a train
/// NS's board (late, cancelled, shorter, ends early: `TrainNotice`); a change is too tight by the change rules' own room
/// (`HabitStore.changeNeed`, `ChangeRoom.floor`, as `Risk`). One plain notification when something is wrong, the
/// normal sound (never loud), under "Leave now"'s own switch and skip rule (a day off, already on your way, a trip
/// running); nothing when all is fine.
@MainActor
enum MorningCheckStore {
    static let key = "morning.check"
    static let idPrefix = "morningcheck-"

    struct Armed: Codable, Equatable {
        var day: String
        var leave: Date
        var trip: DoorTrip
        var done = false
    }

    static func load() -> Armed? {
        guard let d = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Armed.self, from: d)
    }

    private static func save(_ a: Armed?) {
        if let a, let d = try? JSONEncoder().encode(a) { UserDefaults.standard.set(d, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
    }

    /// When iOS should wake the app for it (for `SchoolAlarm.scheduleBackground`).
    static var wakeAt: Date? {
        guard let a = load(), !a.done else { return nil }
        return a.leave.addingTimeInterval(-25 * 60)
    }

    /// The school alarm's trip for `day`, leaving at `leave` ("Leave now"'s time). A day already checked stays checked.
    static func arm(day: String, trip: DoorTrip, leave: Date) {
        let old: Armed? = load()
        let done: Bool = old?.day == day && old?.done == true
        save(Armed(day: day, leave: leave, trip: trip, done: done))
    }

    /// Look, if it's time (once a day).
    static func tick(skip: (String, Date) -> Bool) async {
        guard var a = load() else { return }
        let now = Date()
        guard MorningCheck.due(now: now.timeIntervalSince1970, leave: a.leave.timeIntervalSince1970, done: a.done) else { return }
        guard LeaveNow.on, !skip(a.day, a.leave) else { return }
        a.done = true
        save(a)                                             // once, whatever the answer
        let rides: [MorningCheck.Ride] = await live(a.trip)
        guard rides.contains(where: { $0.dep != nil || $0.cancelled }) else {
            FieldLog.shared.add(.ride, "morning check · \(a.day): no live times")
            return
        }
        let bad: Set<String> = Set(zip(a.trip.rides, rides).filter { $0.1.cancelled || $0.1.cut == "yes" }.map { $0.0.tripId })
        let instead: MorningCheck.Instead? = bad.isEmpty ? nil : await another(avoiding: bad)
        let hhmm: (TimeInterval) -> String = { Fmt.hhmm(Date(timeIntervalSince1970: $0)) }
        guard let w = MorningCheck.decide(rides, instead: instead, hhmm: hhmm) else {
            FieldLog.shared.add(.ride, "morning check · \(a.day): all fine")
            return
        }
        guard let cur = load(), cur.day == a.day, !skip(a.day, a.leave) else { return }
        let c = UNMutableNotificationContent()
        c.title = w.title
        c.body = MorningCheck.body(w)
        c.sound = .default                  // the normal sound, as "Leave now": never loud
        c.interruptionLevel = .active
        c.userInfo = ["kind": w.kind == .cancelled ? "cancelled" : "late"]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: idPrefix + a.day, content: c, trigger: nil)) { _ in }
        FieldLog.shared.add(.ride, "morning check · \(a.day): \(w.title)")
    }

    /// The trip's rides with their live state now.
    private static func live(_ t: DoorTrip) async -> [MorningCheck.Ride] {
        var out: [MorningCheck.Ride] = []
        let told: Bool = LeaveNow.load()?.toldCancelled ?? false
        for (i, r) in t.rides.enumerated() {
            var m = MorningCheck.Ride(label: r.isTrain ? Transit.trainLabel(r.line) : r.line, train: r.isTrain, from: r.fromStop, to: r.toStop,
                                      plannedDep: r.scheduledDeparture.timeIntervalSince1970, dep: nil,
                                      plannedArr: r.scheduledArrival.timeIntervalSince1970)
            if i > 0 { m.need = need(after: t.rides[i - 1], onto: r) }
            let board: [BoardDeparture] = await Transit.board(stopIds: [r.fromId], from: r.scheduledDeparture.addingTimeInterval(-5 * 60), n: 20)
            if let d = board.first(where: { $0.tripId == r.tripId }) {
                if d.live { m.dep = d.time.timeIntervalSince1970 }
                m.cancelled = d.cancelled
            }
            if r.isTrain, let code = NSStore.railCode(stopId: r.fromId, name: r.fromStop, lat: r.fromLat, lon: r.fromLon) {
                await NSStore.shared.board(code)
                if let n = NSStore.shared.match(code, num: r.num, planned: r.scheduledDeparture) {
                    if n.cancelled { m.cancelled = true } else if let a = n.actual { m.dep = a.timeIntervalSince1970 }
                }
                let notes: [TrainNotice.Notice] = NSStore.shared.notices(code: code, num: r.num, planned: r.scheduledDeparture)
                if notes.contains(where: { $0.kind == .cancelled }) { m.cancelled = true }
                m.shorter = notes.contains { $0.kind == .shorter }
                if let e = TrainNotice.early(notes), let st = e.station {
                    let stops: [String]? = await NSStore.shared.stopsNow(r.tripId)
                    let cut: TrainNotice.Cut = TrainNotice.cut(endsAt: st, exit: r.toStop, stops: stops, from: r.fromStop)
                    if cut != .no { m.endsAt = st; m.cut = cut.rawValue }
                }
            }
            // the first ride's cancellation "Leave now" has already told, with the next one
            if i == 0 && told { m.cancelled = false }
            out.append(m)
        }
        return out
    }

    /// The room a change needs, by the change rules (`Risk.miss`): the walk or your own change time, and from a bus to a
    /// train 5 minutes unless your own days of it say less.
    private static func need(after a: Ride, onto n: Ride) -> Double {
        let mine = HabitStore.shared.tally(from: a.line, to: n.line, at: n.fromStop, time: n.departure)
        let floor: Double = ChangeRoom.floor(fromTrain: a.isTrain, toTrain: n.isTrain, made: mine.made, days: mine.days)
        return max(HabitStore.shared.changeNeed(walk: n.walkBefore), floor)
    }

    /// Another way to school now, without the cancelled or cut-short rides: its first ride.
    private static func another(avoiding bad: Set<String>) async -> MorningCheck.Instead? {
        let now = Date()
        let trips: [DoorTrip] = await Transit.plan(from: StopsStore.shared.homePlace, to: .school, modes: nil, at: now, count: 6, maxTransfers: 4)
        let ok: [DoorTrip] = trips.filter { t in
            t.first.departure >= now.addingTimeInterval(Double(t.first.walkBefore) * 60) && !t.rides.contains { bad.contains($0.tripId) || $0.cancelled }
        }
        guard let best = ok.min(by: { $0.end < $1.end }) else { return nil }
        let f: Ride = best.first
        return MorningCheck.Instead(label: f.isTrain ? Transit.trainLabel(f.line) : f.line, train: f.isTrain, dep: f.departure.timeIntervalSince1970)
    }
}
