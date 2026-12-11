import Foundation

extension TC.Ride {
    /// (S1u, U3) A vehicle confirmed by its own GPS or bound live data (SPEC 6 S1u); never its times, a hand pick or
    /// your location.
    static let confirmed: Set<String> = ["gps", "live"]

    /// The notice's kind (the host files it with its trip notices).
    static let wayOnKind = "wayOn"

    /// s: the host takes an adopted way on only while the vehicle reaches that stop more than this from now, never a
    /// stop it already passed (S1u review; Android `TravelSnapshot.adoptable`: `reachesAt > now + 60`).
    static let wayOnAhead: Double = 60

    /// Rule 13 (S1u, U3), conditions 1-4 on one snapshot: the way-on stop's call index when the core adopts it, else
    /// nil. While riding, on a known vehicle confirmed (`how` gps or live) with no other candidate weighed, whose own
    /// target (rule 4) says it doesn't call at the leg's stop (no off-plan pick), a way on of its own calls after the
    /// board call. (S2a carry-over) Both run on the calls an NS "ends early" notice leaves (`cut`, as the frame's
    /// target): a leg's stop past the cut is not called at, and a way on past the cut is not one. Vectors:
    /// tc-ride-vectors.json `wayOn`.
    static func wayOn(_ r: TC.RideIn) -> Int? {
        guard let w = r.wayOn, r.phase == .riding, let v = r.vehicle else { return nil }
        guard confirmed.contains(v.how), r.choosing <= 1 else { return nil }
        let vKey: String = vehicleKey(r)
        guard let full = calls(r) else { return nil }
        let board: Int = boardIndex(calls: full, from: r.leg.from, given: r.boardIndex)
        let (cutCalls, cutName) = cut(full, r, vehicleKey: vKey, board: board)
        guard let own = cutCalls else { return nil }
        let to: TC.RideFrame.To = target(calls: own, to: r.leg.to, board: board, offPlan: r.offPlan, cutAt: cutName)
        guard to.calls == .no, !to.offPlan, w.owner == vKey, let p = w.point else { return nil }
        let i: Int = targetIndex(p, name: w.name, in: stayCalls(own), from: board + 1)
        return i >= 0 ? i : nil
    }

    /// The id of an adopted way on (its adoption and its notice): `ride.wayOn|<legNo+1>|<vehicleKey>|<stopKey>`.
    static func wayOnId(legNo: Int, vehicleKey: String, stopKey: String) -> String {
        "ride.wayOn|" + String(legNo + 1) + "|" + vehicleKey + "|" + stopKey
    }

    /// The notice once the wake target moved: "Your stop changed to 's-Hertogenbosch; the alarm moved".
    static func wayOnTitle(_ short: String) -> String {
        "Your stop changed to " + short + "; the alarm moved"
    }

    /// Rule 13 (S1u, U3) on a ride snapshot, after rules 1-12. First the notice: the first snapshot of the same leg and
    /// vehicle whose leg ends at the adopted stop (the host moved the wake target there) says so, once; another leg or
    /// vehicle drops it unsaid. Then the adoption (once per leg, vehicle and leg stop): `adoptWayOn` for the host's
    /// existing way-on edit ("Do this"), and one `ride edit ·` line. The frame stays rule 1-12's: the target moves with
    /// the host's snapshot, never before. Android's twin is `Ride.adopt` in travelcore/Ride.kt.
    static func adopt(_ m: inout TC.RideMemory, once: inout Set<String>, _ r: TC.RideIn) -> [TC.Effect] {
        var out: [TC.Effect] = []
        let vKey: String = vehicleKey(r)
        if let a = m.adopted {
            if r.legNo != a.legNo || vKey != a.vehicleKey {
                m.adopted = nil
            } else if r.leg.to.key == a.stopKey {
                m.adopted = nil
                let id: String = wayOnId(legNo: a.legNo, vehicleKey: a.vehicleKey, stopKey: a.stopKey)
                if once.insert("notice|" + id).inserted {
                    out.append(.notice(id: id, kind: wayOnKind, title: wayOnTitle(a.short),
                                       body: OwnCalls.words(isTrain: a.isTrain, stop: a.from)))
                }
            }
        }
        guard let j = wayOn(r), let w = r.wayOn, let v = r.vehicle else { return out }
        guard once.insert("wayOn|" + String(r.legNo) + "|" + vKey + "|" + r.leg.to.key).inserted else { return out }
        out.append(.adoptWayOn(id: wayOnId(legNo: r.legNo, vehicleKey: vKey, stopKey: w.key), legNo: r.legNo,
                               vehicleKey: vKey, stopKey: w.key, name: w.name, callIndex: j))
        out.append(.log(kind: .ride, line: TC.Log.wayOn(short: w.short, label: TC.Log.label(line: v.line, key: vKey),
                                                        stop: r.leg.to.short)))
        m.adopted = TC.Adopted(legNo: r.legNo, vehicleKey: vKey, stopKey: w.key, short: w.short, from: r.leg.to.short,
                               isTrain: v.kind == .train)
        return out
    }
}
