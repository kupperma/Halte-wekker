import Foundation

/// (0.42.26) The "What to wear" sheet: which day it's about, which ride's leave time it shows, which hours it covers,
/// and when to drop or add a layer. On 30 Nov at 19:50 it said "Tomorrow · leaving Veghel at 20:11": tomorrow's
/// weather (after 19:00 it always planned for tomorrow) with tonight's ride, and it suggested dropping a layer at 13:00
/// and adding one at 18:00, both at feels 2°. Here a choice is one ride on one day, its words and its hours go
/// together, and a layer change needs the band to change and the feels to move 3° or more.
/// Pure: times are minutes after the phone's midnight, a day is 0 (today) or 1 (tomorrow). Tested with
/// docs/wear-vectors.json, as Android's `WearDay`.
enum WearDay {
    /// A ride: the day, when you leave and get there, and when you'd come back (if known). `known`: a real ride.
    struct Ride: Equatable {
        var day: Int
        var leave: Int
        var arrive: Int
        var back: Int? = nil
        var known: Bool = true
    }

    /// One tab of the sheet: the ride, its words ("Tonight", "Tomorrow morning") and the hours it covers.
    struct Choice: Equatable {
        let day: Int
        let leave: Int
        let arrive: Int
        let known: Bool
        let tab: String
        let title: String
        let firstHour: Int
        let lastHour: Int
    }

    /// A layer change at hour `index` (of the feels given): from grade `from` to `to`, feels `feels` there, `was` at
    /// the hour `wasIndex` the grade was set.
    struct Change: Equatable {
        let index: Int
        let from: Int
        let to: Int
        let feels: Double
        let was: Double
        let wasIndex: Int
    }

    /// The feels has to move this far (°C) from where the grade was set before a change is suggested.
    static let hysteresis: Double = 3
    /// No ride known for tomorrow: the morning from 08:00.
    static let defaultLeave: Int = 8 * 60
    /// From this time the evening counts, and the sheet offers tomorrow too.
    static let evening: Int = 19 * 60

    /// The grade by how cold it feels: 1 very cold winter (under 2°) … 5 peak summer (24° and up), as `Layer.of`.
    static func grade(feels: Double) -> Int {
        if feels < 2 { return 1 }
        if feels < 10 { return 2 }
        if feels < 17 { return 3 }
        if feels < 24 { return 4 }
        return 5
    }

    /// The tab: "Tonight" / "Today" / "Tomorrow".
    static func tab(day: Int, leave: Int) -> String {
        if day >= 1 { return "Tomorrow" }
        return leave >= 18 * 60 ? "Tonight" : "Today"
    }

    /// The title, the day said plainly: "Tonight", "This afternoon", "Tomorrow morning".
    static func title(day: Int, leave: Int) -> String {
        let part: String = leave < 12 * 60 ? "morning" : (leave < 18 * 60 ? "afternoon" : "evening")
        if day >= 1 { return "Tomorrow \(part)" }
        return leave >= 18 * 60 ? "Tonight" : "This \(part)"
    }

    /// The hours to show (first and last hour of the day, each hour hh:00 to hh:59): from the hour you leave to the
    /// hour you're back. Back not known: a morning ride covers the day until 19:00 (out and back), a later one until
    /// you get there. At least three hours, never past 23.
    static func hours(leave: Int, arrive: Int, back: Int?) -> (first: Int, last: Int) {
        let first: Int = min(23, max(0, leave / 60))
        let morningEnd: Int = leave < 12 * 60 ? 19 * 60 : arrive
        let end: Int = max(back ?? morningEnd, arrive, leave + 1)
        let last: Int = min(23, max(first + 2, (end - 1) / 60))
        return (first, last)
    }

    /// The tabs, the next ride first (the one the sheet opens on). Today's ride counts while it's ahead (or left in
    /// the last 5 minutes). Tomorrow is offered when its ride is known, or in the evening, or when today has none.
    /// With no ride today before the evening: the rest of today, from now.
    static func choices(now: Int, today: Ride?, tomorrow: Ride?) -> [Choice] {
        var rides: [Ride] = []
        if let t = today, t.day == 0, t.leave >= now - 5 {
            rides.append(t)
        } else if now < evening {
            rides.append(Ride(day: 0, leave: now, arrive: now, back: 22 * 60 + 1, known: false))
        }
        if let m = tomorrow, m.day == 1 {
            rides.append(m)
        } else if now >= evening || rides.isEmpty {
            rides.append(Ride(day: 1, leave: defaultLeave, arrive: defaultLeave + 60, back: nil, known: false))
        }
        return rides.map { r in
            let h = hours(leave: r.leave, arrive: r.arrive, back: r.back)
            let words: String = r.known ? title(day: r.day, leave: r.leave) : (r.day >= 1 ? "Tomorrow" : "Today")
            return Choice(day: r.day, leave: r.leave, arrive: r.arrive, known: r.known, tab: tab(day: r.day, leave: r.leave),
                          title: words, firstHour: h.first, lastHour: h.last)
        }
    }

    /// Under the title: "Leaving Veghel at 07:12" (`place` empty: "Leaving at 07:12"); no ride known: "No trip
    /// planned · from 08:00".
    static func lead(_ c: Choice, place: String) -> String {
        guard c.known else { return "No trip planned · from \(clock(c.leave))" }
        return "Leaving \(place.isEmpty ? "" : place + " ")at \(clock(c.leave))"
    }

    /// When to drop or add a layer, from the hour you set off (`start`): the grade changes, the feels has moved
    /// `hysteresis` or more from where the grade was set, and it holds for the next hour too (or it's the last).
    static func changes(feels: [Double], start: Int) -> [Change] {
        guard start >= 0, start < feels.count else { return [] }
        var out: [Change] = []
        var cur: Int = grade(feels: feels[start])
        var ref: Double = feels[start]
        var refIndex: Int = start
        var i: Int = start + 1
        while i < feels.count {
            let g: Int = grade(feels: feels[i])
            let moved: Double = abs(feels[i] - ref)
            let holds: Bool = i + 1 >= feels.count || grade(feels: feels[i + 1]) == g
            if g != cur, moved >= hysteresis, holds {
                out.append(Change(index: i, from: cur, to: g, feels: feels[i], was: ref, wasIndex: refIndex))
                cur = g; ref = feels[i]; refIndex = i
            }
            i += 1
        }
        return out
    }

    /// "07:05" from minutes after midnight (past midnight: the next day's clock).
    static func clock(_ minutes: Int) -> String {
        let m: Int = ((minutes % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", m / 60, m % 60)
    }
}
