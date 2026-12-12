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

    // MARK: (travel S2b fix) the start an in-ride look holds

    /// The ride the gate starts on an in-ride look (`detect`, `nextLeg`): its `startRide` among `fx` (one without a
    /// vehicle key is the planned ride by its timetable, rule 10: the frame's start key), else the start it holds for
    /// this look (`heldStart`). One start per decision: once the gate has started a key (a start by hand, rule 10's start
    /// without a vehicle, any start the host ran with no vehicle of its own yet), its next look on that key decides
    /// "start" again with no second `startRide`; that held start counts for a ride that has no vehicle yet, or the leg
    /// begun by hand or with no vehicle never takes the vehicle the detect look finds. Android's `RideService.runRide`
    /// (`held`). `st`: the frame's start part right after this look was sent. Nil: no start.
    static func rideStart(_ fx: [TC.Effect], frame st: TC.StartFrame?, look: TC.LookIn) -> String? {
        for e in fx {
            if case .startRide(let k, _, _) = e { return k.isEmpty ? st?.key : k }
        }
        return heldStart(st, look: look)
    }

    /// The start the frame holds for `look`: the gate's decision at this look's place is a start, on one of the look's
    /// rows. Nil: none (another place's frame, an ask, a wait, a refusal, or a key the look does not have).
    static func heldStart(_ st: TC.StartFrame?, look: TC.LookIn) -> String? {
        guard let st, st.place == look.place, st.decision == .start, let k = st.key, !k.isEmpty,
              look.candidates.contains(where: { $0.key == k }) else { return nil }
        return k
    }

    // MARK: (travel S2b fix) rule 7's `nearStop`, as Android's `StartLook.nearStop`

    /// (SPEC 4.6 rule 7, dock-11) Whether `c` is at your stop, for the vehicle "boarding" names: next to you by its own GPS
    /// (it moves with you), or fitting you while you are within `BoardAsk.gateNearStop` (300 m) of the ride's first stop
    /// (`toStop`, nil: not known). Never by your speed alone: a candidate is needed. Android: `StartLook.nearStop`.
    static func nearStop(_ c: TC.LookIn.Candidate, toStop: Double?) -> Bool {
        if c.evidence == .gps && c.movesWithYou { return true }
        guard let m = toStop, m.isFinite, m >= 0 else { return false }
        return m <= BoardAsk.gateNearStop
    }

    /// The candidates with rule 7's `nearStop` set (`nearStop`). Android: `StartLook.withNearStop`.
    static func withNearStop(_ cs: [TC.LookIn.Candidate], toStop: Double?) -> [TC.LookIn.Candidate] {
        cs.map { c in
            var x: TC.LookIn.Candidate = c
            x.nearStop = nearStop(c, toStop: toStop)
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
