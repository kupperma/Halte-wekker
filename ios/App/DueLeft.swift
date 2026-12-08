import Foundation

/// (0.54.24) Has the first bus really left? Field, 8 Dec, Breda St. Ignatiusstraat: the dock said "Your 18:08 has
/// left · next 18:38" at 18:09 while the stop's own board showed the 5 "2 min" and the bus came three minutes late.
/// Transitous had no live time for it (`realTime: false`), so the timetable's 18:08 was taken as the truth.
/// The rules, in order:
/// - a live time (Transitous's, else OVapi's trip updates, `TripUpdates`) is the time: gone `passGrace` after it, and
///   not before, however late it is (a live time that has passed is "it has really left");
/// - no live time: still to come until `passGrace` after the timetable's time; then, only when you're at or very near
///   its stop (`nearMetres`) and not moving at vehicle speed, "due · may be late" until `grace` after it;
/// - after that it has left, and the later trip (kept all along as the fallback) is yours.
/// Plain values, Foundation only (tested; the same rules on Android, docs/due-left-vectors.json).
enum DueLeft {
    enum Verdict: String, Equatable, Sendable {
        case toCome         // still to come (at `departure`)
        case mayBeLate      // no live time, past its time, you're at its stop: it may be late
        case left           // it has left
    }

    /// Past a live time this long, it has left (as `TripDock.goneAfter`: a late look at a bus just leaving isn't a miss).
    static let passGrace: Double = 60
    /// Without a live time, at its stop: "may be late" this long after its timetable time. Five minutes: Dutch city buses
    /// at the evening peak are often 2 to 4 minutes late (the Breda 5 was 3), while waiting five minutes for a bus that
    /// really left costs nothing, because the later trip stays on screen as the fallback the whole time.
    static let grace: Double = 5 * 60
    /// "At or very near its stop": the same 200 m that kept the bus you're waiting for before (a phone's fix in a street
    /// is often 30 to 100 m off).
    static let nearMetres: Double = 200
    /// A live time this much later than the timetable is not believed (a feed's mistake).
    static let maxLate: Double = 60 * 60

    struct Input: Equatable, Sendable {
        var scheduled: Double           // the timetable's departure, seconds since 1970
        var live: Double? = nil         // a live departure at your stop (Transitous's, else OVapi's)
        var metres: Double? = nil       // from you to its stop; nil: not known
        var moving: Bool = false        // going at vehicle speed
        var now: Double
    }

    /// The live time, when it's believable.
    static func expected(_ i: Input) -> Double? {
        guard let l = i.live, l.isFinite, l - i.scheduled <= maxLate, i.scheduled - l <= maxLate else { return nil }
        return l
    }

    /// The departure to go by: the live one, else the timetable's.
    static func departure(_ i: Input) -> Double { expected(i) ?? i.scheduled }

    static func verdict(_ i: Input) -> Verdict {
        if let e = expected(i) { return i.now > e + passGrace ? .left : .toCome }
        if i.now <= i.scheduled + passGrace { return .toCome }
        guard let m = i.metres, m <= nearMetres, !i.moving, i.now < i.scheduled + grace else { return .left }
        return .mayBeLate
    }

    /// Ask OVapi's trip updates about it: a bus (or tram, metro) with no live time of its own, from an OpenOV stop,
    /// between 10 minutes before its time and the end of the grace after it.
    static let askBefore: Double = 10 * 60
    static func asks(isTrain: Bool, live: Bool, cancelled: Bool, scheduled: Double, now: Double) -> Bool {
        !isTrain && !live && !cancelled && scheduled - now <= askBefore && now - scheduled <= grace + passGrace
    }

    /// The dock's title meanwhile: "Bus 5 due · may be late" (`name`: `DockLine.name`).
    static func title(name: String) -> String { "\(name) due · may be late" }

    /// Its second line: "At St. Ignatiusstraat · home 19:36 · else 18:38" (`next`: the later trip's first departure).
    static func sub(stop: String, arrive: String, time: String, next: String?) -> String {
        let base: String = "At \(stop) · \(arrive) \(time)"
        guard let n = next, !n.isEmpty else { return base }
        return "\(base) · else \(n)"
    }
}
