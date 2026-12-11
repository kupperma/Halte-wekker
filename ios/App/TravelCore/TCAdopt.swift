import Foundation

extension TC {
    /// (S1u, user decision U3) The way on, taken by itself. On a confirmed vehicle (its own GPS or its own live data,
    /// not a guess and not a pick between candidates) whose own calls never reach the leg's stop (`frame.ride.to.calls
    /// == no`, the planned ride too), the way on the host planned from its calls (the `OwnCalls` offer, "Get off at
    /// 's-Hertogenbosch · bus 306 · home") is adopted without "Do this": one `adoptWayOn` effect, which
    /// the host runs through its own "Do this" path (the wake-up moves to that stop), one notice "Your stop changed to
    /// 's-Hertogenbosch; the alarm moved" and one `ride edit ·` line, once per leg, vehicle and stop. The frame keeps
    /// following the host's snapshot: once the host has moved the leg, its stop is the way-on stop and calls `yes`.
    /// Android's twin is travelcore/Adopt.kt.
    enum Adopt {
        /// The `how` words of a vehicle known by its own data: its live position (`gps`) or its live times (`live`).
        /// A pick by hand, by its timetable alone, by your location or nothing is not enough to move the alarm.
        static let confirmedHow: Set<String> = ["gps", "live"]
        /// The notice's kind (the host files it with its trip notices).
        static let noticeKind = "wayOn"

        /// The vehicle is confirmed: known by its own data, and not one of several still being chosen between.
        static func confirmed(_ r: RideIn) -> Bool {
            guard let v = r.vehicle else { return false }
            return confirmedHow.contains(v.how) && r.choosing <= 1
        }

        /// The way on to adopt now, or nil. `f` is this step's ride frame, `own` the vehicle's own calls (rule 2).
        static func pick(_ r: RideIn, frame f: RideFrame, own: [RideIn.Call]?) -> RideIn.WayOn? {
            guard r.phase == .riding, f.known, confirmed(r) else { return nil }
            guard f.to.calls == .no, !f.to.offPlan, let w = r.wayOn, let list = own else { return nil }
            let board: Int = f.boardIndex ?? 0
            guard w.callIndex > board, w.callIndex < list.count else { return nil }
            // (a call already passed is no way on: the wake-up would aim behind you)
            if let a = Ride.finite(list[w.callIndex].arr), !(a > r.t) { return nil }
            return w
        }

        /// One ride snapshot's adoption: the `ride edit ·` line, the `adoptWayOn` effect and the notice, once per frame
        /// key (leg | vehicle | the leg's stop); none when nothing is to be adopted.
        static func step(_ r: RideIn, frame f: RideFrame?, own: [RideIn.Call]?, once: inout Set<String>) -> [Effect] {
            guard let fr = f, let w = pick(r, frame: fr, own: own) else { return [] }
            guard once.insert("adopt|" + fr.key).inserted else { return [] }
            let label: String = Log.label(line: fr.vehicle.line, key: fr.vehicle.key)
            let title: String = noticeTitle(stop: w.short)
            let body: String = w.text ?? OwnCalls.words(isTrain: fr.vehicle.kind == .train, stop: fr.to.planned)
            return [
                .log(kind: .ride, line: Log.adopt(stop: w.short, label: label, planned: fr.to.planned, routeVersion: r.routeVersion)),
                .adoptWayOn(vehicleKey: fr.vehicle.key, stopKey: w.key, callIndex: w.callIndex),
                .notice(id: noticeId(key: fr.key), kind: noticeKind, title: title, body: body),
            ]
        }

        /// "Your stop changed to 's-Hertogenbosch; the alarm moved".
        static func noticeTitle(stop: String) -> String {
            "Your stop changed to " + stop + "; the alarm moved"
        }

        /// The notice's id: one per leg, vehicle and stop given up.
        static func noticeId(key: String) -> String {
            "ride.wayOn|" + key
        }
    }
}
