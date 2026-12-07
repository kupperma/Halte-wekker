import Foundation
import UserNotifications

/// 0.42.18: one "Leave now" notification for the ride the school alarm planned (`SchoolAlarm`): at its live departure,
/// less your real walk (`WalkPlan.mine`), less a small buffer (Settings › School alarm, 1 min unless you pick another).
/// Looked at again before it's due, as far as iOS lets the app run (each plan, each background wake-up, which is asked
/// for a little before it): later when the bus or train runs late; cancelled, it says so and names the next one from
/// that stop. Not when you're already on your way (the school alarm's own rule, `OnTheWay`), on a day whose alarm you
/// turned off, or while a trip runs. A plain notification with the normal sound: never loud. The rules and words are
/// `LeaveCore`'s.
@MainActor
enum LeaveNow {
    static let onKey = "leave.on"
    static let bufferKey = "leave.buffer"
    static let pendingKey = "leave.pending"
    static let idPrefix = "leavenow-"
    /// Looked at again only this close to it (and not more than every 90 s).
    static let lookWithin: TimeInterval = 45 * 60

    static var on: Bool { UserDefaults.standard.object(forKey: onKey) as? Bool ?? true }
    static var buffer: Int { LeaveCore.buffer(UserDefaults.standard.object(forKey: bufferKey) as? Int ?? LeaveCore.defaultBuffer) }

    /// The one it's set for.
    struct Pending: Codable, Equatable {
        var day: String
        var option: LeaveCore.Option
        var fromId: String
        var fireAt: Date
        var checked: Date
        var toldCancelled = false
    }

    static func load() -> Pending? {
        guard let d = UserDefaults.standard.data(forKey: pendingKey) else { return nil }
        return try? JSONDecoder().decode(Pending.self, from: d)
    }

    private static func save(_ p: Pending?) {
        if let p, let d = try? JSONEncoder().encode(p) {
            UserDefaults.standard.set(d, forKey: pendingKey)
        } else {
            UserDefaults.standard.removeObject(forKey: pendingKey)
        }
    }

    static func id(_ day: String) -> String { idPrefix + day }

    /// When it's due (for asking iOS to wake the app a little before it).
    static var dueAt: Date? { load()?.fireAt }

    /// Off: the one set goes.
    static func cancel(why: String? = nil) {
        guard let p = load() else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id(p.day)])
        save(nil)
        if let why { FieldLog.shared.add(.ride, "leave now · \(p.day): not told, \(why)") }
    }

    /// The day's ride as the school plan picked it: set (or moved) for it.
    static func arm(day: String, trip: DoorTrip, skip: (String, Date) -> Bool) {
        guard on else { cancel(); return }
        let f: Ride = trip.first
        let w: WalkPlan.Shown = WalkPlan.mine(f)
        let leave: Date = WalkPlan.leave(trip.start, w)
        let walk: Int = max(0, Int((f.departure.timeIntervalSince(leave) / 60).rounded()))
        let o = LeaveCore.Option(line: f.isTrain ? Transit.trainLabel(f.line) : f.line, train: f.isTrain, from: Fmt.place(f.fromStop),
                                 departure: f.departure, scheduled: f.scheduledDeparture, arrival: trip.end, live: f.live,
                                 cancelled: f.cancelled, walk: walk, tripId: f.tripId)
        let at: Date = LeaveCore.pushAt(departure: o.departure, walk: o.walk, buffer: buffer)
        MorningCheckStore.arm(day: day, trip: trip, leave: at)         // (0.54.11) the whole trip, looked at once before
        let now = Date()
        guard at > now.addingTimeInterval(30), !f.cancelled else { return }
        if skip(day, at) { cancel(why: "already on the way or the day is off"); return }
        let old: Pending? = load()
        if let old, old.day == day, old.option.tripId == o.tripId, !LeaveCore.moved(old.fireAt, at) { return }
        if let old, old.day != day { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id(old.day)]) }
        let p = Pending(day: day, option: o, fromId: f.fromId, fireAt: at, checked: now)
        save(p)
        schedule(p)
    }

    private static func schedule(_ p: Pending) {
        let w = LeaveCore.pushWords(p.option, hhmm: Fmt.hhmm)
        let c = UNMutableNotificationContent()
        c.title = w.title
        c.body = w.body
        c.sound = .default                  // the normal sound, as any notification: never loud
        c.interruptionLevel = .active
        c.userInfo = ["kind": "go"]
        let secs: TimeInterval = max(1, p.fireAt.timeIntervalSinceNow)
        let t = UNTimeIntervalNotificationTrigger(timeInterval: secs, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id(p.day), content: c, trigger: t)) { _ in }
    }

    /// Before it's due: the skip rule first (no network), then the live times of its bus or train.
    static func recheck(skip: (String, Date) -> Bool) async {
        guard var p = load() else { return }
        let now = Date()
        if p.fireAt < now.addingTimeInterval(-120) { save(nil); return }        // gone by: done
        guard on else { cancel(); return }
        if skip(p.day, p.fireAt) { cancel(why: "already on the way or the day is off"); return }
        guard p.fireAt.timeIntervalSince(now) < lookWithin, now.timeIntervalSince(p.checked) >= 90 else { return }
        let o: LeaveCore.Option = p.option
        let board: [BoardDeparture] = await Transit.board(stopIds: [p.fromId], from: o.scheduled.addingTimeInterval(-5 * 60), n: 20)
        guard let cur = load(), cur == p else { return }                       // changed meanwhile
        p.checked = Date()
        guard let d = board.first(where: { $0.tripId == o.tripId }) else { save(p); return }
        if d.cancelled {
            await cancelled(p, d, board)
            return
        }
        let n = LeaveCore.Option(line: o.line, train: o.train, from: o.from, departure: d.time, scheduled: o.scheduled,
                             arrival: o.arrival.addingTimeInterval(d.time.timeIntervalSince(o.departure)), live: d.live,
                             cancelled: false, walk: o.walk, tripId: o.tripId)
        let at: Date = LeaveCore.pushAt(departure: n.departure, walk: n.walk, buffer: buffer)
        let moved: Bool = LeaveCore.moved(p.fireAt, at)
        p.option = n
        if moved && at > Date().addingTimeInterval(5) {
            FieldLog.shared.add(.ride, "leave now · \(p.day): moved \(Fmt.hhmm(p.fireAt)) → \(Fmt.hhmm(at)) (\(LeaveCore.what(n)) \(LeaveCore.delayText(n)))")
            p.fireAt = at
            save(p)
            schedule(p)
        } else {
            save(p)
        }
    }

    /// Its bus or train is cancelled: said now, with the next one from that stop (the same line, or the same way), and
    /// "Leave now" set again for that one.
    private static func cancelled(_ p0: Pending, _ d: BoardDeparture, _ board: [BoardDeparture]) async {
        var p = p0
        let o: LeaveCore.Option = p.option
        let now = Date()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id(p.day)])
        let walkBy: Date = now.addingTimeInterval(Double(o.walk + buffer) * 60)
        let next: BoardDeparture? = board
            .filter { !$0.cancelled && $0.tripId != o.tripId && $0.time >= walkBy && ($0.line == d.line || (!d.headsign.isEmpty && $0.headsign == d.headsign)) }
            .min { $0.time < $1.time }
        let nOpt: LeaveCore.Option? = next.map { x in
            LeaveCore.Option(line: x.train ? Transit.trainLabel(x.line) : x.line, train: x.train, from: o.from, departure: x.time,
                             scheduled: x.scheduled, arrival: x.time.addingTimeInterval(o.arrival.timeIntervalSince(o.departure)),
                             live: x.live, cancelled: false, walk: o.walk, tripId: x.tripId)
        }
        if !p.toldCancelled {
            let gone = LeaveCore.Option(line: o.line, train: o.train, from: o.from, departure: o.departure, scheduled: o.scheduled,
                                        arrival: o.arrival, live: true, cancelled: true, walk: o.walk, tripId: o.tripId)
            let w = LeaveCore.cancelledWords(gone, next: nOpt, buffer: buffer, hhmm: Fmt.hhmm)
            let c = UNMutableNotificationContent()
            c.title = w.title
            c.body = w.body
            c.sound = .default
            c.interruptionLevel = .active
            c.userInfo = ["kind": "cancelled"]
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id(p.day) + "-x", content: c, trigger: nil)) { _ in }
            FieldLog.shared.add(.ride, "leave now · \(p.day): \(w.title)")
        }
        guard let n = nOpt else { save(nil); return }
        p.option = n
        p.toldCancelled = true
        p.fireAt = LeaveCore.pushAt(departure: n.departure, walk: n.walk, buffer: buffer)
        p.checked = now
        save(p)
        if p.fireAt > now.addingTimeInterval(30) { schedule(p) }
    }
}
