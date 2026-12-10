import Foundation

/// (night fix, dock-1 / logs-3 / K10) The trip in the dock is the one you are waiting for or getting on: a plan look
/// never swaps it for another bus or line, it only brings its times up to date.
/// Field, 8 Dec: at Breda St. Ignatiusstraat the dock swapped bus 5 for an Intercity two minutes before the bus came
/// (18:06:09, "Your 18:08 has left · next 18:38" at 18:09), and at Den Bosch it swapped the 306 you had just stepped onto
/// for the next run (18:59:05); the look at what you got on then planned on the wrong one (4 Dec: it started the 157).
/// The rules:
/// - waiting: within `waitWindow` of its departure, you're at its stop or can still get there before it goes (a brisk
///   walk, `reach`), and it hasn't left (`verdict`);
/// - boarding: going at vehicle speed (`vehicleSpeed`) within `boardMetres` of its stop, from `boardBefore` before its
///   departure until `DueLeft.grace` after it: you may be on it (the look at what you got on decides that, not this);
/// - "has it left" without a live time: "may be late" for `DueLeft.grace` for anyone at its stop or on the way there
///   (it was only within 200 m and standing still), never at vehicle speed. With a live time, `DueLeft` as it is.
/// - after a switch, the dock's "has it left" clock follows the new trip, unless the old one has really left (`follows`).
/// Plain values, Foundation only (tested; docs/dock-hold-vectors.json).
enum DockHold {
    enum Why: String, Equatable, Sendable {
        case none           // nothing holds it: the usual rules pick
        case waiting        // at its stop, or on your way there, and it's still to come (or may be late)
        case boarding       // at vehicle speed by its stop around its time: you may be on it
    }

    struct Input: Equatable, Sendable {
        var scheduled: Double           // its first ride's timetable departure, seconds since 1970
        var live: Double? = nil         // a live departure (Transitous's, else OVapi's trip updates)
        var cancelled: Bool = false
        var metres: Double? = nil       // from you to its first stop; nil: not known
        var speed: Double = 0           // m/s now (unknown: 0)
        var now: Double
    }

    /// From this close to its departure the one you're on your way to stays (as `TripDock.watchWindow`).
    static let waitWindow: Double = 15 * 60
    /// Faster than this you're in or on something (as Fastest trip's keep rule: 2.5 m/s).
    static let vehicleSpeed: Double = 2.5
    /// Getting on: at vehicle speed this close to its stop (half a minute at 25 km/h, a fix 100 m off).
    static let boardMetres: Double = 800
    /// Getting on: from this long before its departure (it can come early; you can run for it).
    static let boardBefore: Double = 3 * 60
    /// A brisk walk (as Fastest trip's "hurry"): 1.7 m/s over streets 1.3 times the straight line.
    static let brisk: Double = 1.7
    static let streets: Double = 1.3

    /// At its stop (`DueLeft.nearMetres`), or you can still be there by `by` at a brisk walk.
    static func reach(metres: Double, by: Double, now: Double) -> Bool {
        metres <= DueLeft.nearMetres || metres * streets / brisk <= by - now
    }

    /// `DueLeft`'s verdict for you: on your way to its stop counts as at it (no live time: "may be late" until
    /// `DueLeft.grace` after its time while you can still be there by then); at vehicle speed it doesn't.
    static func verdict(_ i: Input) -> DueLeft.Verdict {
        var d = DueLeft.Input(scheduled: i.scheduled, now: i.now)
        d.live = i.live
        d.moving = i.speed >= vehicleSpeed
        if let m = i.metres {
            let onWay: Bool = reach(metres: m, by: i.scheduled + DueLeft.grace, now: i.now)
            d.metres = onWay ? min(m, DueLeft.nearMetres) : m
        }
        return DueLeft.verdict(d)
    }

    /// Does the dock hold on to it (and why)?
    static func hold(_ i: Input) -> Why {
        guard !i.cancelled, let m = i.metres, m.isFinite else { return .none }
        let dep: Double = DueLeft.departure(DueLeft.Input(scheduled: i.scheduled, live: i.live, now: i.now))
        if i.speed >= vehicleSpeed {
            let until: Double = max(dep, i.scheduled) + DueLeft.grace
            guard m <= boardMetres, i.now >= dep - boardBefore, i.now <= until else { return .none }
            return .boarding
        }
        guard dep - i.now <= waitWindow else { return .none }
        let v: Verdict = verdict(i)
        guard v != .left else { return .none }
        let by: Double = v == .mayBeLate ? i.scheduled + DueLeft.grace : max(dep, i.now) + DueLeft.passGrace
        return reach(metres: m, by: by, now: i.now) ? .waiting : .none
    }
    typealias Verdict = DueLeft.Verdict

    /// After a switch away from the docked one: does the dock's departure (its "has it left" clock) move to the new
    /// one? Yes, unless the old one has left by `verdict`: then the dock says so and offers the new one ("Take 18:38").
    static func follows(old: Input) -> Bool { verdict(old) != .left }
}
