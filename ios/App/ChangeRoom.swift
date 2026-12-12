import Foundation

/// The room a change needs after a slow bus. A bus with a C speed rank (much slower than the fastest seen on that
/// stretch) has lost time already and tends to lose more: you missed your train twice after one. So a change after it
/// wants 6 minutes, after a B 4, after the rest the usual 2. Plain numbers, so it can be tested.
enum ChangeRoom {
    static let usual = 2.0

    /// Minutes of room a change needs after a bus of this speed rank.
    static func needed(afterGrade g: String?) -> Double {
        switch g {
        case "C": return 6
        case "B": return 4
        default: return usual
        }
    }

    // MARK: (0.43.4) from a bus to a train

    /// The least time from a bus to a train at a station, arriving to leaving: the bus station is often outside it
    /// (Eindhoven Centraal: the 305 in at 08:12, the IC out at 08:13 or 08:14, missed on 2 of 3 mornings).
    static let busToTrain = 5.0
    /// Your own changes say you make it with less: this many days of that change at least, made on 4 of 5 of them.
    static let ownDays = 3

    /// The least minutes a change needs, arriving to leaving, whatever the planner's walk says: 5 from a bus to a train;
    /// less only when your own days of that change show you make it (`made` of `days`); 0: no floor (the rest as before).
    static func floor(fromTrain: Bool, toTrain: Bool, made: Int, days: Int) -> Double {
        guard !fromTrain, toTrain else { return 0 }
        if days >= ownDays, made * 5 >= days * 4 { return 0 }
        return busToTrain
    }

    /// The change from arriving at `arrival` onto one leaving at `departure` is under its floor: a tight change.
    static func underFloor(arrival: Date, departure: Date, fromTrain: Bool, toTrain: Bool, made: Int, days: Int) -> Bool {
        let f: Double = floor(fromTrain: fromTrain, toTrain: toTrain, made: made, days: days)
        guard f > 0 else { return false }
        return departure.timeIntervalSince(arrival) / 60 < f - 0.01
    }

    /// The minutes more than usual.
    static func extra(afterGrade g: String?) -> Double { needed(afterGrade: g) - usual }

    /// The room a change needs after the ride before it, and the minutes more than usual (what `Risk.miss` takes off
    /// the slack): by a bus's speed rank; a train none (a Sprinter is slower than an Intercity by its timetable, not
    /// late).
    static func feederNeeded(isTrain: Bool, grade: String?) -> Double { isTrain ? usual : needed(afterGrade: grade) }
    static func feederExtra(isTrain: Bool, grade: String?) -> Double { feederNeeded(isTrain: isTrain, grade: grade) - usual }

    /// "N min to change" (`minutes` between arriving and leaving, `walk` of it walking): red under the room it needs;
    /// when that's only because of the bus before it (2 minutes would do otherwise), why: "slow bus, needs 6".
    static func changeNote(minutes: Int, walk: Int, isTrain: Bool, grade: String?) -> (red: Bool, why: String?) {
        let room = Double(minutes - walk), need = feederNeeded(isTrain: isTrain, grade: grade)
        guard room < need else { return (false, nil) }
        return (true, room >= usual ? "slow bus, needs \(Int(need))" : nil)
    }

    /// A bus's rank by its own timetable, when the stretch it runs isn't one the planner ranked (a ride that started by
    /// itself): its minutes on this leg with delays against the minutes its timetable gives. So it ranks how late it's
    /// getting against its own timetable, not its speed against the fastest seen on the stretch (the same S–C cut-offs).
    static func ownTimetableGrade(liveMinutes: Double, scheduledMinutes: Double) -> String? {
        speedGrade(minutes: liveMinutes, scheduled: scheduledMinutes, best: nil, cancelled: false)
    }

    /// A ride's speed rank, as `Ratings.grade` gives it but without remembering anything: `best` the fastest timetabled
    /// minutes seen on its stretch so far, `scheduled` its own timetabled minutes (a new fastest counts), `minutes` its
    /// own with delays. S as fast as it gets, A up to 3 min or 18% longer, B up to 30%, C more.
    static func speedGrade(minutes: Double, scheduled: Double, best: Double?, cancelled: Bool) -> String? {
        guard !cancelled, minutes > 0 else { return nil }
        var b = best
        if scheduled > 0, b == nil || scheduled < b! - 0.05 { b = (scheduled * 10).rounded() / 10 }
        let f = b ?? minutes, e = minutes - f, r = minutes / f
        if e <= 1 || r <= 1.06 { return "S" }
        if e <= 3 || r <= 1.18 { return "A" }
        if r <= 1.3 { return "B" }
        return "C"
    }

    /// How likely you'd miss a change (`Risk.miss`): `slack` the minutes between arriving and the next one leaving,
    /// less the walk; `typical` how late that line typically gets (minutes); `already` how late its live times have it
    /// now; `soon` it arrives within 10 minutes with live times; `learned` its delays on your own rides to that stop.
    /// `extra`: the room a slow bus before it needs on top (`extra(afterGrade:)`), taken off the slack.
    static func missChance(slack: Double, typical: Double, already: Double, soon: Bool, learned: [Double], extra: Double = 0) -> Double {
        if slack < 0 { return 0.95 }
        let room = slack - max(0, extra)
        var p = min(0.95, exp(-(room + 1) / typical))
        if learned.count >= 4 && !soon {
            let late = learned.filter { $0 > already + room + 0.5 }.count
            let seen = min(0.95, (Double(late) + 0.5) / (Double(learned.count) + 1))
            let w = Double(learned.count) / Double(learned.count + 4)
            p = w * seen + (1 - w) * p
        }
        return p
    }

    /// The buses that still make a train leaving at `dep`, the latest first: each one at the station (`end`, its walk
    /// included) the room it needs before the train leaves, by its own speed rank.
    static func inTime<T>(_ buses: [T], trainLeaves dep: Date, end: (T) -> Date, departure: (T) -> Date, grade: (T) -> String?) -> [T] {
        buses.filter { end($0) <= dep.addingTimeInterval(-needed(afterGrade: grade($0)) * 60) }
            .sorted { departure($0) > departure($1) }
    }

    /// On a C bus with a change ahead: tell you (once) when the room left drops under the 6 minutes it needs.
    static func warnOnRide(grade: String?, roomMinutes: Double) -> Bool {
        grade == "C" && roomMinutes.isFinite && roomMinutes < needed(afterGrade: "C")
    }
}

/// The slow-bus push about the change ahead (`TripManager.checkTightChange`). Plain values, so it can be tested.
/// - The next ride to come (`missed` false): more than `MissCall.margin` short with fresh data of the bus you're on,
///   "You'll likely miss" it, with its time; else "Tight change", with its time.
/// - (travel S3a review) The next ride the travel core calls missed (it leaves more than a minute before you're
///   there, SPEC 4.8): still "You'll likely miss" it, so you can think again before you're there, but without its time
///   (a missed ride's time is never shown) and naming the first ride offered instead (`later`). Never "Tight change"
///   (change-4). Nothing without fresh data of the bus you're on, or when you're not short of it after all.
enum SlowBusPush {
    struct Words: Equatable {
        let title: String
        let body: String
    }

    /// `room`: minutes from when you're there (less the walk) to its departure; `then`: its name ("bus 1",
    /// "Intercity"); `at`: the change; `depText`: its departure "HH:MM"; `vehicle`: the bus you're on ("Bus 5");
    /// `later`: " The next … leaves HH:MM." or "".
    static func words(missed: Bool, room: Double, fresh: Bool, then: String, at: String, depText: String, vehicle: String,
                      grade: String, later: String) -> Words? {
        let short: Bool = room < -MissCall.margin && fresh
        let title: String = "You’ll likely miss the \(then) at \(at)"
        if missed {
            guard short else { return nil }
            return Words(title: title, body: "This \(vehicle) is slow (\(grade)-rank) and gets there after the \(then) leaves.\(later)")
        }
        if short {
            return Words(title: title, body: "This \(vehicle) is slow (\(grade)-rank) and gets there after the \(then) at \(depText) leaves.\(later)")
        }
        let mins: Int = max(0, Int(room.rounded()))
        return Words(title: "Tight change at \(at)",
                     body: "This \(vehicle) is slow (\(grade)-rank): \(mins) min to the \(then) at \(depText). Be at the doors and go straight across.")
    }
}
