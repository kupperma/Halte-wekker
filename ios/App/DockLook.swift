import Foundation

/// (travel S6a fix, SPEC 4.12, 4.7) What Fastest trip and the screens do with the dock machine (`frame.dock`), in plain
/// values (Foundation only, tested: TravelS6aHostTests):
/// - `stays`, `makes`: whether a trip missing from a plan answer stays the trip (K10: the machine's Reach verdict on the
///   trip it docks decides, never the old 200 m and 2.5 m/s; only before the machine has looked at it the old rule);
/// - `held`: your last fix, still where you are while the GPS runs with a distance filter and has sent nothing newer
///   (standing at the stop gives no new fix, and the machine's best fix must not age out under you);
/// - `shown`, `beforeLook`: the machine's state as the dock and the chosen page draw it (may be late is at the stop only
///   with the at-stop bit, INV-26), and nothing gone before the machine has looked (INV-25);
/// - `lateSub`, `lateNote`: the may-be-late words, "At <stop>" only at the stop;
/// - (S8b) `end`: the docked trip's door end as the core says it (`frame.fed`).
enum DockLook {
    // MARK: K10: the trip stays while the machine says it may still come

    /// The machine's verdict on a trip it docks (`frame.dock.verdict`), else nil.
    static func verdict(dockKey: String?, verdict: String?, trip: String) -> String? {
        guard let k = dockKey, k == trip else { return nil }
        return verdict
    }

    /// A trip past its time (or the ride you chose) stays while the machine's verdict is not left or cancelled (may be
    /// late counts at any distance you can still reach the stop from, SPEC 4.7, K10); `otherwise`: the host's old rule,
    /// only while the machine has no verdict on it.
    static func stays(_ machine: String?, otherwise: Bool) -> Bool {
        guard let v = machine else { return otherwise }
        return v != "left" && v != "cancelled"
    }

    /// A trip still to come that the answer left out (at the planner's walking pace you would not make it) stays while
    /// the machine says you still make it (to come, or only at a brisk walk: `canRun`); `otherwise`: the old brisk-walk
    /// rule, only while the machine has no verdict on it.
    static func makes(_ machine: String?, otherwise: Bool) -> Bool {
        guard let v = machine else { return otherwise }
        return v == "toCome" || v == "canRun" || v == "mayBeLate"
    }

    // MARK: the fix while you stand still

    /// s: a fix older than this is not held as where you are now (it degrades: the machine's tiers age it out).
    static let heldFor: Double = 900

    /// Your newest fix as the machine should see it. The GPS has run with a distance filter of `filter` metres since that
    /// fix was taken (nil: off, or its plan changed since; `TripManager.gpsFilter(since:)`), so no newer fix means you
    /// moved less than that since it: the same place, now (age 0), its accuracy wider by the filter. Without that, for a
    /// fix older than `heldFor`, or for one that is not finite, nothing.
    static func held(metres: Double, acc: Double, age: Double, filter: Double?) -> TC.DockLookIn.Fix? {
        guard let f = filter, f.isFinite, f >= 0, metres.isFinite, acc.isFinite, acc >= 0, age.isFinite, age > 0,
              age <= heldFor else { return nil }
        return TC.DockLookIn.Fix(metres: metres, acc: acc + f, age: 0)
    }

    // MARK: the machine's state on the screens

    /// The screens' dock state for the machine's, as the core draws its primary and ring (`TC.DockRules.shown`): planned
    /// (more than 15 min before you leave) is Picked; moving keeps Watching (the ask says the rest); may be late is At the
    /// stop only with the at-stop bit (INV-26), else Watching (its title still says may be late; the button walks you
    /// there); no location keeps Watching (the button asks for location).
    static func shown(state: String, atStop: Bool) -> TripDock.State {
        TC.DockRules.shown(state, atStop: atStop) ?? .watching
    }

    /// The dock's own state before the machine has looked at the trip (just after a relaunch, a new trip, or for a
    /// moment after a switch): never gone by the clock alone (INV-25: gone is the machine's Reach saying left), watching.
    static func beforeLook(_ s: TripDock.State) -> TripDock.State {
        s == .gone ? .watching : s
    }

    // MARK: may be late, in words

    /// Its second line while it may be late: at the stop "At Stop A · home <time> · else <time>" (`DueLeft.sub`); not there
    /// yet "Go to Stop A · home <time> · else <time>" (never "At" away from it, INV-26).
    static func lateSub(stop: String, arrive: String, time: String, next: String?, atStop: Bool) -> String {
        if atStop { return DueLeft.sub(stop: stop, arrive: arrive, time: time, next: next) }
        let base: String = "Go to \(stop) · \(arrive) \(time)"
        guard let n = next, !n.isEmpty else { return base }
        return "\(base) · else \(n)"
    }

    /// The Go card's note while it may be late: "Due at <time> and not seen leaving: it may be running late. Wait for
    /// this bus" at the stop, "… Go to the stop for this bus" not there yet; `alt`: ", or take bus 5 at <time> (…)".
    static func lateNote(due: String, what: String, atStop: Bool, alt: String?) -> String {
        let head: String = "Due at \(due) and not seen leaving: it may be running late. "
        let ask: String = atStop ? "Wait for this \(what)" : "Go to the stop for this \(what)"
        return head + ask + (alt.map { ", or take \($0)." } ?? ".")
    }

    /// The Go card's note when you make it only at a brisk walk: "Hurry: 400 m to the stop and it leaves in 4 min. A
    /// brisk walk makes it." (`minutes` rounded down, at least 0).
    static func hurryNote(metres: Int, leavesIn seconds: Double) -> String {
        let m: Int = seconds.isFinite ? max(0, Int(seconds / 60)) : 0
        return "Hurry: \(metres) m to the stop and it leaves in \(m) min. A brisk walk makes it."
    }

    // MARK: (travel S8b, live-4, INV-34) the docked trip's door end

    /// The door end the screens show for the trip with key `trip` and its own end `end` (s since 1970): the core's
    /// `frame.fed.destAt` (moved by its first ride's fed lateness) while the core's dock is this trip, else its own end
    /// (Android's `DockLooks.end`).
    static func end(trip: String, end: Double, dockKey: String?, fed: TC.Feed.FedFrame?) -> Double {
        guard let f = fed, let k = dockKey, k == trip else { return end }
        return Double(f.destAt)
    }
}
