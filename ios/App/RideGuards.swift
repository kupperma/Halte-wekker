import Foundation

/// When a ride may start by itself, when a new leg wakes you, and when the one you picked gives way to another: plain
/// numbers, so they can be tested without CoreLocation. Every rule here refuses to start or to switch by itself; none
/// of them keeps the alarm of a ride you're really on from ringing (a ride refused here still starts by hand).
enum RideGuards {
    static let arriveM = 450.0                      // TripManager's arrival radius
    static let startMargin = 150.0                  // …and this much more (or the fix's accuracy, when more)
    static let movingWindow: TimeInterval = 30      // going: your fixes of the last 30 s…
    static let movingSpan: TimeInterval = 20        // …spanning at least 20 s…
    static let movingMetres = 100.0                 // …the first and the newest this far apart (walking about a stop: ~40 m)
    static let awayFromChange = arriveM + startMargin   // and this far from the stop you got off at (past its arrival radius)
    static let pickOffRoadBus = 300.0, pickOffRoadTrain = 700.0
    static let pickLooksApart: TimeInterval = 20
    static let planUnknownFor: TimeInterval = 60    // a hold from the plan: its road not to be had this long, it gives way

    /// A ride started without you whose (first) stop is where you are already: it would ring and say "You're at …" at
    /// once. `d`: metres from your fix to that stop; nil or not a number: nothing to go by (not refused).
    static func startsAtItsStop(targetMetres d: Double?, accuracy: Double) -> Bool {
        guard let d, d.isFinite, d >= 0 else { return false }
        let acc = accuracy.isFinite && accuracy > 0 ? accuracy : 0
        return d <= arriveM + max(startMargin, acc)
    }

    enum Wake: Equatable { case sleep, awakeSilently }

    /// A leg that starts inside its wake distance: no alarm on its first fix, whenever that fix comes; the announcement
    /// comes at the stop. Further: asleep, and it rings at the wake distance.
    static func wakeAtStart(targetMetres d: Double?, wakeMetres: Double) -> Wake {
        guard let d, d.isFinite, d >= 0 else { return .sleep }
        return d <= wakeMetres ? .awakeSilently : .sleep
    }

    /// How far you went in the last 30 s: from the first to the newest of your fixes then (a known accuracy under
    /// 150 m), once they span 20 s. Nil: too few fixes to tell.
    static func movedMetres(_ fixes: [Fix], now: Date) -> Double? {
        let w = fixes.filter { now.timeIntervalSince($0.t) <= movingWindow && $0.t <= now.addingTimeInterval(1)
                                 && $0.accuracy.isFinite && $0.accuracy >= 0 && $0.accuracy < 150 }
                     .sorted { $0.t < $1.t }
        guard let a = w.first, let b = w.last, b.t.timeIntervalSince(a.t) >= movingSpan else { return nil }
        return Geo.metres(a.p, b.p)
    }

    /// Going now: 100 m or more in the last 30 s. (A bus ride in that ended a minute ago doesn't count, nor does
    /// walking about among the buses at a bus station.)
    static func movingNow(_ fixes: [Fix], now: Date) -> Bool {
        (movedMetres(fixes, now: now) ?? 0) >= movingMetres
    }

    /// At a change: a vehicle may start the next leg once you're going and away from the stop you got off at (nil:
    /// not known, no hold).
    static func mayTakeAtChange(moving: Bool, fromChangeStop d: Double?) -> Bool {
        moving && (d ?? .infinity) > awayFromChange
    }

    /// The one you picked gives way to another that doesn't go where the leg goes only once you're clearly off its
    /// road: the newest two looks at least 20 s apart each further than 300 m (a train: 700 m) from it, and no look
    /// between them on it. (On a track two trains share, the Intercity to Breda and the one to Den Bosch out of
    /// Eindhoven, it holds until their roads part.) A look whose road couldn't be had (nil) says nothing: the pick
    /// holds only on a leg, where the alarm for its stop is armed (`onOtherVehicle`). `fromPlan`: a hold the change made
    /// from the planned one's road (`atChange`), not a pick of yours: it also gives way once the newest looks over a
    /// minute couldn't have its road.
    static func pickRuledOut(_ looks: [(at: Date, metres: Double?)], isTrain: Bool, fromPlan: Bool = false) -> Bool {
        let limit = isTrain ? pickOffRoadTrain : pickOffRoadBus
        let sorted = looks.sorted { $0.at < $1.at }
        if fromPlan {
            let failed = Array(sorted.reversed().prefix { l in l.metres.map { !$0.isFinite } ?? true }.reversed())
            if let a = failed.first, let b = failed.last, b.at.timeIntervalSince(a.at) >= planUnknownFor { return true }
        }
        let known = sorted.compactMap { l in l.metres.flatMap { $0.isFinite ? (at: l.at, m: $0) : nil } }
        guard let last = known.last, last.m > limit,
              let prev = known.last(where: { last.at.timeIntervalSince($0.at) >= pickLooksApart }) else { return false }
        return prev.m > limit && !known.contains { $0.at >= prev.at && $0.m <= limit }
    }

    // MARK: (0.43.4) another one fits, the held one is off its road: switch at once

    static let fitOffRoadTrain = 700.0, fitOffRoadBus = 400.0
    /// Two looks "in a row": at most this far apart (a GPS stall between them breaks the row).
    static let fitRowGap: TimeInterval = 60

    /// One look of the detection while a ride is held on its road: the best match (`best`: its trip; nil, none), whether
    /// it fits your GPS (`fits`: its cost under the expected limit) and is the same kind as the held one (`sameKind`),
    /// and how far you were from the held one's road on this look (`heldMetres`; nil: not looked at, or its road not
    /// to be had).
    struct FitLook: Equatable, Sendable {
        let at: Date
        let best: String?
        let fits: Bool
        let sameKind: Bool
        let heldMetres: Double?
    }

    /// 27 November: the IC you stayed on fitted your GPS on every look while the planned one was 2.3 to 2.7 km off its
    /// road, and the hold went on for 10 minutes (the alarm rang 1.3 min before the stop). Now: the same other one of
    /// the same kind fitting on the newest two looks in a row, and the held one off its road on the newest look (700 m
    /// for a train, 400 m for a bus) and not on it on the look before: switch at once (plan again from that one, its
    /// wake-up with it). The trip of the one to switch to, or nil: hold.
    static func switchToFitting(_ looks: [FitLook], heldIsTrain: Bool) -> String? {
        let limit: Double = heldIsTrain ? fitOffRoadTrain : fitOffRoadBus
        let sorted: [FitLook] = looks.sorted { $0.at < $1.at }
        guard sorted.count >= 2 else { return nil }
        let b: FitLook = sorted[sorted.count - 1], a: FitLook = sorted[sorted.count - 2]
        guard let id = b.best, a.best == id, a.fits, b.fits, a.sameKind, b.sameKind,
              b.at.timeIntervalSince(a.at) <= fitRowGap else { return nil }
        guard let m = b.heldMetres, m.isFinite, m > limit else { return nil }
        if let p = a.heldMetres, p.isFinite, p <= limit { return nil }
        return id
    }

    enum OtherVehicle: Equatable { case replan, keepPick, startNextLeg }

    /// Another vehicle, seen twice, that doesn't go where the leg goes: plan the rest again from it, or keep the one
    /// you picked. Only a pick of yours holds ("I'm on it" for the leg, or one picked in the list), not a ride the trip
    /// was only planned with; and it holds on a leg, where the alarm for its stop is armed, while you're on its road.
    /// At a change nothing is armed yet: a pick held there starts the next leg (on the picked one's road) instead, so
    /// the trip never waits at the change without an alarm.
    static func onOtherVehicle(atChange: Bool, picked: Bool, ruledOut: Bool) -> OtherVehicle {
        guard picked, !ruledOut else { return .replan }
        return atChange ? .startNextLeg : .keepPick
    }

    enum AtChange: Equatable { case startNextLeg, replan }

    /// At a change, going and away from the stop, with another vehicle that doesn't go where the next leg goes, or with
    /// none at all: on the road of the ride the next leg was planned with (`plannedRoadMetres` from it, 700 m for a
    /// train, 300 m for a bus), that's its line whatever the matcher sees (the next Intercity to Breda on the track the
    /// Den Bosch one shares, the planned one late or missed): start the next leg, its alarm armed, holding on that road.
    /// Its road not known, or off it: plan again from what it sees, as before.
    static func atChange(plannedRoadMetres d: Double?, isTrain: Bool) -> AtChange {
        guard let d, d.isFinite, d >= 0 else { return .replan }
        return d <= (isTrain ? pickOffRoadTrain : pickOffRoadBus) ? .startNextLeg : .replan
    }

    /// At a change on one of your own routes (Veghel–Eindhoven–Breda by the big button: nothing planned for the next
    /// leg), the ride whose road `atChange` goes by: of the next leg's departures (`departures`, as listed for it), the
    /// newest one that has left by now (a minute's grace) and not before you got there (2 minutes' grace: a late one
    /// listed by its live time); none has yet: the first after you got there. Nil: none listed.
    static func roadReference(_ departures: [Date], arrived: Date, now: Date) -> Int? {
        let after = departures.indices.filter { departures[$0] >= arrived.addingTimeInterval(-120) }
        let left = after.filter { departures[$0] <= now.addingTimeInterval(60) }
        if let i = left.max(by: { departures[$0] < departures[$1] }) { return i }
        return after.min(by: { departures[$0] < departures[$1] })
    }

    /// 0.42.3: going away from this leg's stop on the ride the next leg was planned with (`plannedNext`, among the
    /// vehicles on your road, `found`): you got off and onto it without this leg ending (a short hop to the station,
    /// its stop never reached by GPS). That's the next leg, started as at a change, its alarm armed and nothing to
    /// pick: not "wrong way" and a new plan from it. The id found, or nil.
    static func plannedNextAmong(_ found: [String], plannedNext: String?) -> String? {
        guard let p = plannedNext, !p.isEmpty else { return nil }
        return found.first { $0 == p }
    }
}

/// (0.44.1) Off the route of the one it follows, with nothing else fitting: a quiet word, with the way on. From the field
/// report of 1 December (Breda): on bus 5 the ride followed the 374 to Zundert, and the bus went into the centre while
/// the 374 went on its own road; no other bus fitted (the 5 wasn't among the ones it looked at), so every same-bus look
/// said "a detour, or no better one: look again in a while", and the screen kept the 374's plan to the end. Now, when
/// your GPS has been off its road (a bus 400 m, a train 700 m, as `RideGuards.switchToFitting`) for `offFor` without a
/// look back on it, still off on the newest look, and no other one fits: say so once a leg, quietly (no sound), with the
/// way to where you're going from where you are. Not for one you picked yourself (that one asks "Still on…?"), and not
/// while you're still on the trip's own way (`tripMetres`, when known: within that distance of the planned route).
enum OffRoute {
    static let offFor: TimeInterval = 60

    /// One same-bus look: how far your newest fix was from the road of the one it follows (nil: not known), and from the
    /// trip's own planned way (nil: not known).
    struct Look: Equatable, Sendable {
        let at: Date
        let heldMetres: Double?
        var tripMetres: Double? = nil
    }

    static func limit(isTrain: Bool) -> Double { isTrain ? RideGuards.fitOffRoadTrain : RideGuards.fitOffRoadBus }

    /// Tell now: off its road for `offFor` (looks with its road known; a look on it starts the run again), still off on
    /// the newest look, no other one fits, not picked by hand, not told on this leg, not on the trip's own way.
    static func due(_ looks: [Look], isTrain: Bool, otherFits: Bool, byHand: Bool, told: Bool) -> Bool {
        guard !otherFits, !byHand, !told else { return false }
        let lim: Double = limit(isTrain: isTrain)
        let known: [Look] = looks.filter { $0.heldMetres.map(\.isFinite) ?? false }.sorted { $0.at < $1.at }
        guard let last = known.last, let m = last.heldMetres, m > lim else { return false }
        if let t = last.tripMetres, t.isFinite, t <= lim { return false }
        var first: Look = last
        for l in known.reversed() {
            guard let h = l.heldMetres, h > lim else { break }
            first = l
        }
        return last.at.timeIntervalSince(first.at) >= offFor
    }

    /// "You’ve left bus 374’s route", "You’ve left the Intercity’s route".
    static func title(line: String, isTrain: Bool) -> String {
        let l: String = line.trimmingCharacters(in: .whitespaces)
        if isTrain { return "You’ve left the \(l.isEmpty ? "train" : l == "IC" ? "Intercity" : l == "SPR" ? "Sprinter" : l)’s route" }
        return "You’ve left bus \(l.isEmpty ? "?" : l)’s route"
    }

    /// The way on from here: "To BUas: bus 5 from Breda, Vlaszak at 15:52." With no way found: "Get off at the next stop:
    /// it plans the way to BUas from there."
    static func body(to dest: String, line: String?, isTrain: Bool, from: String?, at: String?) -> String {
        guard let line, !line.isEmpty, let at, !at.isEmpty else {
            return "Get off at the next stop: it plans the way to \(dest) from there."
        }
        let what: String = isTrain ? (line == "IC" ? "the Intercity" : line == "SPR" ? "the Sprinter" : "train \(line)") : "bus \(line)"
        let place: String = (from ?? "").trimmingCharacters(in: .whitespaces)
        return "To \(dest): \(what)\(place.isEmpty ? "" : " from \(place)") at \(at)."
    }

    /// "off route · 374·5512 off its road 1240 m for 95 s · told: To BUas: bus 5 from Breda, Vlaszak at 15:52."
    static func logLine(label: String, metres: Double, seconds: TimeInterval, body: String) -> String {
        "off route · \(label) off its road \(Int((metres / 10).rounded()) * 10) m for \(Int(seconds.rounded())) s · told: \(body)"
    }

    /// How long the newest run off its road has lasted (0: on it, or not known).
    static func offSeconds(_ looks: [Look], isTrain: Bool) -> TimeInterval {
        let lim: Double = limit(isTrain: isTrain)
        let known: [Look] = looks.filter { $0.heldMetres.map(\.isFinite) ?? false }.sorted { $0.at < $1.at }
        guard let last = known.last, (last.heldMetres ?? 0) > lim else { return 0 }
        var first: Look = last
        for l in known.reversed() {
            guard let h = l.heldMetres, h > lim else { break }
            first = l
        }
        return last.at.timeIntervalSince(first.at)
    }
}
