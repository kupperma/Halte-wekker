import Foundation

/// (travel S2a fix) What the host's start places tell the start gate (`TC.Start`, SPEC 4.6) beyond the matcher's rows:
/// which row their own rule picks, the dock's held ride, a region row's way, and each row's own GPS age. Plain values,
/// Foundation only (tested: TravelGatePickTests); `StartLook`, `GoStore`, `HomeActions` and `TripManager` call it.
enum GatePick {
    /// The gate's GPS age for a match (`TC.LookIn.Candidate.gpsAgeS`, match-15, live-14): its own judgement's age when it
    /// was judged by its own GPS, none for a position without an age of its own (an NS train's, stamped when it was
    /// fetched), so that one is never E3. `WaitStart` keeps the judgement's age for it (its looks and the wrong-bus alert
    /// as before 0.55.3).
    static func gateAge(byGPS: Bool, gpsAge: Double?, noOwnAge: Bool) -> Double? {
        guard byGPS, !noOwnAge, let a = gpsAge, a.isFinite else { return nil }
        return max(0, a)
    }

    /// The dock's ride as a row of a look the matcher left it out of, while the dock holds it (`DockHold`): by its
    /// timetable (E1), on your road by that hold, docked (and planned when the way watched starts with it). Its calls
    /// are not known here.
    static func dockedRow(key: String, line: String, isTrain: Bool, planned: Bool) -> TC.LookIn.Candidate {
        TC.LookIn.Candidate(key: key, line: line, kind: isTrain ? .train : .bus, evidence: .timetable, onYourRoad: true,
                            planned: planned, docked: true, source: "transitous")
    }

    /// The field ride of the line 2 against the docked 370 (iOS 0.54.29): the dock held the 370 (you at its stop as it
    /// was due) and Go's confirm look started the 2, fitting by its live times alone; you were on the 370. While the dock
    /// holds its ride (`held`: waiting, or boarding at vehicle speed by its stop around its time) and the gate's best is
    /// another line without its own GPS moving with you (below E3), the docked row is the place's pick: the gate runs the
    /// two as a tie (`TC.Start.group`), "Which one?" asks, and an unanswered ask starts the docked one at the 3rd look
    /// (U4). Nil: not that case (nothing held, the docked ride not a fitting row or the best itself, the best on its own
    /// GPS, or the same line).
    static func held(_ l: TC.LookIn, docked: String?, held: Bool) -> String? {
        guard held, let d = docked, let row = l.candidates.first(where: { $0.key == d }), row.fail == nil,
              TC.Start.hardRefusal(row, l) == nil, let best = TC.Start.ranked(TC.Start.filter(l)).first, best.key != d,
              TC.Start.level(best) < 3, !WaitStart.sameLine(best.line, row.line) else { return nil }
        return d
    }

    /// The home's on-board look as the gate takes it: the one the home found (`found`) is its pick and the one its ways
    /// on are planned from, so it counts as planned (rule 4's first row, U4's default at the 3rd look) and its calls get
    /// you there. The home starts no other one ("not the one the home planned from"), so a tie that asked loudly forever
    /// before settles on it.
    static func home(_ cs: [TC.LookIn.Candidate], found: String) -> [TC.LookIn.Candidate] {
        cs.map { c in
            guard c.key == found else { return c }
            var x: TC.LookIn.Candidate = c
            x.planned = true
            x.callsAtTarget = .yes
            return x
        }
    }

    /// A region look with each tied row's way from here (`ways`: key → the stop its way gets you off at, "" for a row
    /// that is on no way of yours from here; a key not in it: not known). A row on no way of yours does not fit ("not
    /// your way", as the region's start would refuse it). When every row left in the tie gets you off at the same stop,
    /// each calls at the target, so rule 5.2 starts the first at the 3rd look instead of asking loudly; else their calls
    /// stay as they were (the loud ask, rule 5.3).
    static func region(_ l: TC.LookIn, ways: [String: String]) -> TC.LookIn {
        var out: TC.LookIn = l
        for i in out.candidates.indices {
            guard let w = ways[out.candidates[i].key], w.isEmpty else { continue }
            out.candidates[i].fail = "not your way"
            out.candidates[i].callsAtTarget = .no
        }
        let tied: [TC.LookIn.Candidate] = TC.Start.tied(out)
        guard tied.count >= 2 else { return out }
        let stops: [String] = tied.map { ways[$0.key] ?? "" }
        guard let first = stops.first, !first.isEmpty, stops.allSatisfy({ $0 == first }) else { return out }
        let keys: Set<String> = Set(tied.map(\.key))
        for i in out.candidates.indices where keys.contains(out.candidates[i].key) {
            out.candidates[i].callsAtTarget = .yes
        }
        out.target = first
        return out
    }
}
