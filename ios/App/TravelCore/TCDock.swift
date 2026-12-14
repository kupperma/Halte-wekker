import Foundation

/// (S6a, SPEC 4.12, 4.7) One dock machine: the docked trip's state, its departure and verdict, whether you are at its
/// stop, the ring, the one primary step and the board ask, read by the dock, the chosen page and the home card alike
/// (dock-14, dock-20; INV-26). "Gone" only when Reach says left or cancelled (INV-25); no location is "Allow
/// location", never ended (INV-28). Each change of (state, verdict, ask) is one `ride dock ·` line (dock-19). Built from
/// the last `look` of a `dock` event, at every event's time (the clock moves it: each fix is that much older). As
/// Android's travelcore Dock; both follow navrebuild's S6a reference (docs/travel/tc-dock-vectors.json,
/// tc-scenarios-s6a.json).
extension TC {
    /// (S6a) The dock's look at the docked trip, from the host (`DockIn.look`): your fixes against its first stop, how you
    /// move, the buses and trains around you, the first ride's departure times at its stop, your walk, the location
    /// permission, whether the host's watch runs, its leave time, whether a walk can be shown and Take next's trip. It
    /// replaces the last look; it is dropped when the docked key changes and on restore, and never kept in the Memo.
    struct DockLookIn: Equatable, Sendable {
        /// One position: metres to the docked trip's first stop, its accuracy (m) and its age (s) at the look's time.
        struct Fix: Equatable, Sendable {
            var metres: Double
            var acc: Double
            var age: Double
        }

        /// A bus or train on the map around you (the board ask's list).
        struct Near: Equatable, Sendable {
            var trip: String
            var line: String
            var train: Bool
            var headsign: String
            var metres: Double?

            init(trip: String, line: String = "", train: Bool = false, headsign: String = "", metres: Double? = nil) {
                self.trip = trip
                self.line = line
                self.train = train
                self.headsign = headsign
                self.metres = metres
            }
        }

        var fixes: [Fix]
        var movingToward: Bool
        /// Speed alone says a vehicle (INV-11).
        var fast: Bool
        /// "Looks like you're on the 305 · Yes / No" is up (that asks, not the dock).
        var standing: Bool
        /// The phone moves like a bus or train.
        var moving: Bool
        var near: [Near]
        /// The docked first ride's departure at its stop (as `RideIn` times).
        var times: [TimeIn]
        var cancelled: Bool
        /// Its own GPS against its stop.
        var seen: Reach.Seen?
        var walk: WalkIn?
        /// `always`, `inUse` or `denied`.
        var permission: String
        /// The host's watch runs.
        var watching: Bool
        /// The host's leave time; nil: the docked start.
        var leaveAt: Double?
        /// A walk to the first stop the dock can show.
        var canWalk: Bool
        /// The trip Take next offers.
        var next: DoorTripIn?
        /// (S6b) The planner's walk to the first ride's stop in whole minutes; with it the look is an S6b look (the one
        /// leave clock and the notices; without it the S6a rule stays). `stop`: that stop's public name and `what`: the
        /// host's words for the first ride ("bus 5"), for the notice words.
        var walkBefore: Int?
        var stop: String?
        var what: String?

        init(fixes: [Fix] = [], movingToward: Bool = false, fast: Bool = false, standing: Bool = false, moving: Bool = false,
             near: [Near] = [], times: [TimeIn] = [], cancelled: Bool = false, seen: Reach.Seen? = nil, walk: WalkIn? = nil,
             permission: String = "inUse", watching: Bool = true, leaveAt: Double? = nil, canWalk: Bool = false,
             next: DoorTripIn? = nil, walkBefore: Int? = nil, stop: String? = nil, what: String? = nil) {
            self.fixes = fixes
            self.movingToward = movingToward
            self.fast = fast
            self.standing = standing
            self.moving = moving
            self.near = near
            self.times = times
            self.cancelled = cancelled
            self.seen = seen
            self.walk = walk
            self.permission = permission
            self.watching = watching
            self.leaveAt = leaveAt
            self.canWalk = canWalk
            self.next = next
            self.walkBefore = walkBefore
            self.stop = stop
            self.what = what
        }
    }

    /// (S6a) What the ring counts to (`DockLine.minutes`).
    struct DockRing: Equatable, Sendable {
        var target: Int
        var minutes: Int
    }

    /// (S6a) The dock frame's S6a part, before it is set on `DockFrame`.
    struct DockPart: Equatable, Sendable {
        var state: String
        var departure: TimeView
        var verdict: String
        var atStop: Bool
        var permission: String
        var ask: String
        var primary: String
        var ring: DockRing
        var metres: Int?
        var fixAge: Int?
        var rough: Bool
        var toward: Bool
        var boardingVehicle: Boarding?
        var next: String?
        /// (S6b, INV-27) The one leave time (`Reach.leaveAt`) and its words (`Reach.leaveWords`), with an S6b look.
        var leaveAt: Int?
        var leaveWords: String?
    }

    /// (S6a) The (state, verdict, ask) last logged.
    struct DockLogged: Equatable, Sendable {
        var state: String
        var verdict: String
        var ask: String
    }

    // MARK: Reach: the best fix and the at-stop bit (SPEC 4.7, S6a)

    enum DockReach {
        /// m, s: the first tier of `best`.
        static let goodAcc: Double = 100
        static let goodAge: Double = 60
        /// m, s: the second tier (rough).
        static let roughAcc: Double = 300
        static let roughAge: Double = 120
        /// m: at the stop from this close (`TripDock.atStop`)…
        static let enter: Int = 120
        /// …and still up to this far (`DueLeft.nearMetres`).
        static let leave: Int = 200

        /// The index of the newest fix (smallest age; ties: the first given) with `acc ≤ 100` and `age ≤ 60`; else of
        /// the newest with `acc ≤ 300` and `age ≤ 120`, rough; else none.
        static func best(_ fixes: [DockLookIn.Fix]) -> (index: Int, rough: Bool)? {
            if let i = newest(fixes, acc: goodAcc, age: goodAge) { return (i, false) }
            if let i = newest(fixes, acc: roughAcc, age: roughAge) { return (i, true) }
            return nil
        }

        private static func newest(_ fixes: [DockLookIn.Fix], acc: Double, age: Double) -> Int? {
            var out: Int?
            // (S6a review) a fix with a non-finite metres, accuracy or age is no fix (as Android's Dock.kt)
            for (i, f) in fixes.enumerated() where f.metres.isFinite && f.acc.isFinite && f.age.isFinite
                && f.acc <= acc && f.age <= age {
                if let o = out, fixes[o].age <= f.age { continue }
                out = i
            }
            return out
        }

        /// The at-stop bit: on at `metres ≤ 120`, kept while `≤ 200`, off above 200 or with no best fix.
        static func atStop(_ bit: Bool, metres: Int?) -> Bool {
            guard let m = metres else { return false }
            return m <= enter || (bit && m <= leave)
        }
    }

    // MARK: the dock machine

    enum DockRules {
        /// s: no green step until this close to leaving (`TripDock.watchWindow`).
        static let watchWindow: Double = 900
        /// s: "Leave now" from this close to leaving (`TripDock.leaveSoonWindow`).
        static let leaveSoon: Double = 120
        /// s: no live time, it may be late this long after its time (`Reach.grace`).
        static let grace: Double = 300
        /// The states that ask (`BoardAsk.prompt`).
        static let asking: Set<String> = ["watching", "leaveSoon", "atStop", "mayBeLate", "boarding", "moving"]

        /// Taken as planned (more than 3 h ahead) and more than 20 min before you leave (S5's `planned`).
        static func planned(_ m: DockMemory, t: Double) -> Bool {
            guard m.key != nil, let sn = m.snap else { return false }
            return m.planned && t <= Double(sn.start) - Dock.watchLead
        }

        /// The snapshot's departure as the plan's time (no times in the look).
        static func planView(_ r: TripSnap.Ride) -> TimeView {
            TimeView(at: r.at, scheduled: r.dep, source: .plan, feed: .plan, asOf: nil, ageS: nil, live: false, stale: false,
                     delayMin: 0, label: "planned")
        }

        /// The S6a part at `t` (nil without a docked key or a look). Reads `m.atStop` as the bit before the step.
        static func part(_ m: DockMemory, t: Double, start: StartFrame?) -> DockPart? {
            guard m.key != nil, let sn = m.snap, let lk = m.look, let r0 = sn.rides.first else { return nil }
            let train: Bool = r0.kind == "train"
            let grow: Double = t - (m.lookT ?? t)
            let fixes: [DockLookIn.Fix] = lk.fixes.map { DockLookIn.Fix(metres: $0.metres, acc: $0.acc, age: $0.age + grow) }
            var metres: Int?
            var fixAge: Int?
            var rough = false
            if let b = DockReach.best(fixes) {
                metres = Num.whole(fixes[b.index].metres)
                fixAge = Num.whole(fixes[b.index].age)
                rough = b.rough
            }
            let bit: Bool = DockReach.atStop(m.atStop, metres: metres)
            let dep: TimeView = Time.view(lk.times, t: t, isTrain: train) ?? planView(r0)
            let toward: Bool = lk.movingToward
            let v: Reach.Verdict = Reach.verdict(t: t, dep: dep, cancelled: lk.cancelled, metres: metres.map(Double.init),
                                                 movingToward: toward, walk: lk.walk, seen: lk.seen)
            let bv: Boarding? = start?.boardingVehicle
            // (S6b, INV-27) with walkBefore the one leave clock (Reach.leaveAt over the departure, the best fix and the
            // look's walk); else the S6a rule (the host's leaveAt, the door start). The states and the ring read it.
            let leaveAt: Int? = lk.walkBefore.map { Reach.leaveAt(depAt: dep.at, walkBefore: $0, metres: metres, walk: lk.walk) }
            let leave: Double = leaveAt.map(Double.init) ?? lk.leaveAt ?? Double(sn.start)
            let st: String
            if lk.permission == "denied" {
                st = "needsLocation"
            } else if !lk.watching {
                st = "ended"
            } else if planned(m, t: t) {
                st = "planned"
            } else if bv != nil {
                st = "boarding"
            } else if v == .left || v == .cancelled {
                st = "gone"
            } else if lk.fast {
                st = "moving"
            } else if v == .mayBeLate {
                st = "mayBeLate"
            } else if bit {
                st = "atStop"
            } else if leave - t > watchWindow {
                st = "planned"
            } else if leave - t <= leaveSoon && Double(dep.at) > t {
                st = "leaveSoon"
            } else {
                st = "watching"
            }
            let next: String? = st == "gone" ? lk.next.map { Keys.tripKey($0) } : nil
            var ask: BoardAsk.Prompt = .nothing
            if asking.contains(st) {
                let own = BoardAsk.Vehicle(tripId: r0.trip, line: r0.line, isTrain: train)
                var i = BoardAsk.Input(own: own, departure: Double(dep.at), now: t)
                i.docked = true
                i.standing = lk.standing
                i.stopMetres = metres.map(Double.init)
                i.atStop = bit
                i.seen = bv != nil
                i.moving = lk.moving
                i.vehicles = lk.near.map {
                    BoardAsk.Vehicle(tripId: $0.trip, line: $0.line, isTrain: $0.train, headsign: $0.headsign, metres: $0.metres)
                }
                i.sameKind = true
                i.boarding = bv.map { BoardAsk.Vehicle(tripId: $0.key, line: $0.line, isTrain: $0.kind == .train) }
                ask = prompt(i, fast: lk.fast, asked: start?.ask?.rows ?? [])
            }
            // (S6a fix, INV-26) the shown state: "may be late" is at the stop only with the at-stop bit; on the way it is
            // watching ("Walk to", never "I'm on the <line>", "At <stop>" or the departure ring)
            let shown: TripDock.State? = Self.shown(st, atStop: bit)
            let primary: String
            if let sh = shown {
                primary = DockLine.primary(state: sh, ask: ask, canWalk: lk.canWalk, hasNext: next != nil,
                                           planned: st == "planned", atStop: bit).rawValue
            } else {
                primary = "allowLocation"
            }
            let onDep: Bool = shown == .atStop || shown == .boarding
            let target: Int = onDep ? dep.at : Num.whole(leave)
            let ring = DockRing(target: target, minutes: DockLine.minutes(target: Double(target), now: t))
            return DockPart(state: st, departure: dep, verdict: v.rawValue, atStop: bit, permission: lk.permission,
                            ask: ask.rawValue, primary: primary, ring: ring, metres: metres, fixAge: fixAge, rough: rough,
                            toward: toward, boardingVehicle: bv, next: next, leaveAt: leaveAt,
                            leaveWords: leaveAt.map { Reach.leaveWords($0, t: t, tz: m.tz) })
        }

        /// The dock bar's state (`DockLine.primary`, the ring, the host's words) for the machine's state `st` at the
        /// at-stop bit, as Android's `Dock.shown`. (S6a fix) "may be late" is at the stop only with the bit; on the way it
        /// is watching (walk there, or "I'm on it" without a walk). needsLocation: none (its own primary, the ring on the
        /// leave time).
        static func shown(_ st: String, atStop: Bool) -> TripDock.State? {
            switch st {
            case "planned": return .picked
            case "watching", "moving": return .watching
            case "leaveSoon": return .leaveSoon
            case "atStop": return .atStop
            case "mayBeLate": return atStop ? .atStop : .watching
            case "boarding": return .boarding
            case "gone": return .gone
            case "ended": return .ended
            case "needsLocation": return nil
            default: return .empty
            }
        }

        /// `DockLine.primary` for the dock frame `d` at its own at-stop bit (INV-26), with the look's `canWalk`; nil for
        /// needsLocation (as Android's `Dock.wantPrimary`).
        static func wantPrimary(_ d: DockFrame, canWalk: Bool) -> String? {
            let at: Bool = d.atStop ?? false
            guard let s = shown(d.state, atStop: at) else { return nil }
            let ask: BoardAsk.Prompt = d.ask.flatMap { BoardAsk.Prompt(rawValue: $0) } ?? .nothing
            return DockLine.primary(state: s, ask: ask, canWalk: canWalk, hasNext: d.next != nil,
                                    planned: d.state == "planned", atStop: at).rawValue
        }

        /// `BoardAsk.prompt` with the start gate's open ask (`asked`: two rows or more, the list) and speed alone
        /// (`fast`: the list unless the gate sees you board), as Android's BoardAsk.
        static func prompt(_ i: BoardAsk.Input, fast: Bool, asked: [String]) -> BoardAsk.Prompt {
            guard !i.riding, i.docked, !i.standing, !i.own.tripId.isEmpty else { return .nothing }
            if Set(asked.filter { !$0.isEmpty }).count >= 2 { return .pick }
            let near: Bool = BoardAsk.ownNear(i)
            if i.seen || i.moving || fast {
                if BoardAsk.otherBoarding(i) { return .pick }
                if near { return .confirm }
                if BoardAsk.rows(i).contains(where: { !$0.yours }) { return .pick }
                if fast && !i.seen { return .pick }
                let far: Bool = i.stopMetres.map { $0 > BoardAsk.stopNear } ?? false
                return far ? .nothing : .confirm
            }
            if near { return .confirm }
            let due: Bool = i.now >= i.departure - BoardAsk.dueBefore && i.now <= i.departure + BoardAsk.dueAfter
            return i.atStop && due ? .confirm : .nothing
        }

        /// The S6a part onto the dock frame.
        static func apply(_ p: DockPart, to f: inout DockFrame) {
            f.state = p.state
            f.departure = p.departure
            f.verdict = p.verdict
            f.atStop = p.atStop
            f.permission = p.permission
            f.ask = p.ask
            f.primary = p.primary
            f.ring = p.ring
            f.metres = p.metres
            f.fixAge = p.metres != nil ? p.fixAge : nil
            f.rough = p.rough ? true : nil
            f.toward = p.toward ? true : nil
            f.boardingVehicle = p.boardingVehicle
            f.next = p.next
            f.leaveAt = p.leaveAt
            f.leaveWords = p.leaveWords
        }

        // MARK: invariants (INV-25, 26, 28)

        /// At most one INV-25 (gone without left; may be late with a live time; left while on the way), INV-26 (the bit
        /// against the rule from the bit before the step; else (S6a fix) the primary against `DockLine.primary` on the
        /// shown state at the frame's own bit, with the look's `canWalk`), INV-28 (no location not shown as such).
        static func check(_ d: DockFrame?, t: Int, bitBefore: Bool, canWalk: Bool = false) -> [Violation] {
            guard let d = d, let v = d.verdict, let dep = d.departure, let at = d.atStop else { return [] }
            let key: String = d.tripKey ?? ""
            var out: [Violation] = []
            let st: String = d.state
            if st == "gone" && v != Reach.Verdict.left.rawValue && v != Reach.Verdict.cancelled.rawValue {
                out.append(Violation(inv: "INV-25", key: key, detail: "gone, verdict " + v))
            } else if st == "mayBeLate" && dep.live {
                out.append(Violation(inv: "INV-25", key: key, detail: "may be late with a live time"))
            } else if v == Reach.Verdict.left.rawValue, !dep.live, d.toward == true, let m = d.metres,
                      Double(t) <= Double(dep.at) + grace,
                      Reach.reachable(Double(m), until: Double(dep.at) + grace, t: Double(t)) {
                out.append(Violation(inv: "INV-25", key: key, detail: "left while on the way"))
            }
            let want: Bool = DockReach.atStop(bitBefore, metres: d.metres)
            if at != want || (st == "atStop" && !at) {
                out.append(Violation(inv: "INV-26", key: key, detail: "atStop " + String(at) + ", want " + String(want)))
            } else if let p = wantPrimary(d, canWalk: canWalk), d.primary != p {
                out.append(Violation(inv: "INV-26", key: key, detail: "primary " + (d.primary ?? "null") + ", want " + p))
            }
            if d.permission == "denied" && (st != "needsLocation" || d.primary != "allowLocation") {
                out.append(Violation(inv: "INV-28", key: key, detail: "permission denied, state " + st))
            }
            return out
        }

        /// The repairs (SPEC 2.5, downgrades only).
        static func repair(_ d: inout DockFrame, found: [Violation], bitBefore: Bool, canWalk: Bool = false) {
            for v in found {
                switch v.inv {
                case "INV-25":
                    if v.detail.hasPrefix("gone") {
                        d.state = d.atStop == true ? "atStop"
                            : (d.verdict == Reach.Verdict.mayBeLate.rawValue ? "mayBeLate" : "watching")
                        d.next = nil
                    } else if v.detail.hasPrefix("may be late") {
                        d.state = d.atStop == true ? "atStop" : "watching"
                    } else {
                        d.verdict = Reach.Verdict.mayBeLate.rawValue
                        if d.state == "gone" {
                            d.state = "mayBeLate"
                            d.next = nil
                        }
                    }
                case "INV-26":
                    d.atStop = DockReach.atStop(bitBefore, metres: d.metres)
                    if d.state == "atStop" && d.atStop != true { d.state = "watching" }
                    if let p = wantPrimary(d, canWalk: canWalk) { d.primary = p }
                case "INV-28":
                    d.state = "needsLocation"
                    d.primary = "allowLocation"
                default:
                    break
                }
            }
        }

        // MARK: the log (dock-19, plan-16)

        /// The line for the frame's S6a part when its (state, verdict, ask) differs from the one last logged (none at
        /// first, after a key change and after restore); updates `m.logged`. Without a part it forgets the last one.
        static func line(_ m: inout DockMemory, _ d: DockFrame?) -> String? {
            guard let d = d, let v = d.verdict, let ask = d.ask, let dep = d.departure, let r0 = m.snap?.rides.first else {
                m.logged = nil
                return nil
            }
            let now = DockLogged(state: d.state, verdict: v, ask: ask)
            let was: DockLogged? = m.logged
            if now == was { return nil }
            m.logged = now
            let you: String
            if let metres = d.metres {
                you = "you " + (d.rough == true ? "~" : "") + String(metres) + " m (fix " + String(d.fixAge ?? 0) + " s)"
            } else {
                you = "you ? m"
            }
            let tail: String = Log.label(line: r0.line, key: r0.trip) + " " + Num.hhmm(Double(dep.at), m.tz) + " "
                + dep.source.rawValue + " · " + you
            guard let p = was else { return "ride dock · none → " + now.state + " · " + tail }
            if p.state != now.state { return "ride dock · " + p.state + " → " + now.state + " · " + tail }
            if p.verdict != now.verdict { return "ride dock · verdict " + p.verdict + " → " + now.verdict + " · " + tail }
            return "ride dock · ask " + p.ask + " → " + now.ask + " · " + tail
        }
    }
}

// MARK: - S6b: Time to go and the dock notices (SPEC 4.12 S6b rules, INV-27)

extension TC.DockRules {
    /// s: Time to go from this long before the leave time, and up to this long after it.
    static let goBefore: Int = 60
    static let goAfter: Int = 180
    /// The states Time to go is for: you have still to go (no location: the time alone tells it).
    static let goStates: Set<String> = ["watching", "leaveSoon", "needsLocation"]
    /// The states with no cancelled / left / too late / delay notice (nothing to tell yet, or already on board).
    static let quietStates: Set<String> = ["ended", "planned", "boarding"]
    /// The notice kinds the host posts without a sound (good news).
    static let quietKinds: Set<String> = ["onTimeAgain"]
    /// s: the delay change that is told again ("3 min late" after "1 min late" is not; after "5 min late" it is).
    static let lateStep: Int = 2

    /// The first letter upper case ("bus 5" -> "Bus 5").
    static func cap(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    /// Take next's words: "Next: <line> at HH:MM" from the look's next trip, else "Pick another way in Plan".
    static func nextWords(_ lk: TC.DockLookIn, tz: Int) -> String {
        guard let r = lk.next?.rides.first else { return "Pick another way in Plan" }
        let at: Int = TC.Num.whole(r.at ?? r.dep)
        return "Next: " + (r.line.isEmpty ? "?" : r.line) + " at " + TC.Num.hhmm(Double(at), tz)
    }

    /// (S6b review, K10) "Has left" waits while you are at the stop (the at-stop bit), the departure is not live and its
    /// own GPS has not seen it leave, until `departure.at + DockHold.waitWindow` (900 s): with no live time the bus may
    /// only be late. The state is gone all the same (S6a); only the notice waits. As Android's `Dock.leftHeld`.
    static func leftHeld(_ d: TC.DockFrame, _ lk: TC.DockLookIn, t: Int) -> Bool {
        guard let dep = d.departure else { return false }
        return d.atStop == true && !dep.live && lk.seen != .left && t < dep.at + Int(DockHold.waitWindow)
    }

    /// The S6b notices for the repaired dock frame `d` at `t` (the frame's whole time), before `told` is updated; each
    /// id at most once ever (not when told). Only with an S6b look (walkBefore) and a docked key; never on a restore
    /// step (the engine does not ask then). The rules are tc-scenarios-s6b.json's about:
    /// - timeToGo `dock.timeToGo|<rk>`: walkBefore >= 2, state watching|leaveSoon|needsLocation, verdict not
    ///   tooLate|left|cancelled, leaveAt - 60 <= t <= leaveAt + 180 and t < departure.
    /// - then, not when ended, planned or boarding: cancelled (verdict cancelled), left (gone and left; not while
    ///   `leftHeld`), tooLate (verdict tooLate, watching|leaveSoon, t >= leaveAt), each with Take next's words;
    /// - with a live departure before it goes and not cancelled or left: late `|<delay>` (2 min or more, 2 min from each
    ///   told), early (leaves early), onTimeAgain (on time after a told late). The history is the told set alone.
    static func notices(_ m: TC.DockMemory, _ d: TC.DockFrame?, t: Int) -> [TC.Effect] {
        guard let d = d, let la = d.leaveAt, m.key != nil, let lk = m.look, let wb = lk.walkBefore,
              let r0 = m.snap?.rides.first, let dep = d.departure else { return [] }
        let rk: String = TC.Keys.rideKey(r0)
        let st: String = d.state
        let v: String = d.verdict ?? ""
        let what: String = (lk.what?.isEmpty ?? true) ? "your ride" : (lk.what ?? "")
        let stop: String? = (lk.stop?.isEmpty ?? true) ? nil : lk.stop
        let hh: String = TC.Num.hhmm(Double(dep.at), m.tz)
        let hs: String = TC.Num.hhmm(Double(dep.scheduled ?? r0.dep), m.tz)
        var out: [TC.Effect] = []
        func add(_ id: String, _ kind: String, _ title: String, _ body: String) {
            if m.told.contains(id) { return }
            for e in out { if case .notice(let x, _, _, _) = e, x == id { return } }
            out.append(.notice(id: id, kind: kind, title: title, body: body))
        }
        if wb >= 2 && goStates.contains(st) && v != "tooLate" && v != "left" && v != "cancelled"
            && t >= la - goBefore && t <= la + goAfter && t < dep.at {
            let sh: WalkPlan.Shown = TC.Reach.shown(walkBefore: wb, metres: d.metres, walk: lk.walk)
            let to: String = stop.map { " to " + $0 } ?? ""
            let spare: String = sh.learned && sh.spare > 0 ? " (" + String(sh.spare) + " min spare)" : ""
            add("dock.timeToGo|" + rk, "timeToGo", "Time to go",
                String(sh.walk) + " min walk" + to + spare + " · " + what + " leaves " + hh)
        }
        if quietStates.contains(st) { return out }
        let nw: String = nextWords(lk, tz: m.tz)
        if v == "cancelled" {
            add("dock.cancelled|" + rk, "cancelled", cap(what) + " at " + hs + " is cancelled", nw)
        } else if v == "left" && st == "gone" {
            if !leftHeld(d, lk, t: t) { add("dock.left|" + rk, "left", cap(what) + " has left", nw) }
        } else if v == "tooLate" && (st == "watching" || st == "leaveSoon") && t >= la {
            add("dock.tooLate|" + rk, "tooLate", "Too late for " + what, nw)
        }
        if dep.live && t < dep.at && v != "cancelled" && v != "left" {
            let dl: Int = dep.delayMin ?? 0
            let pre: String = "dock.late|" + rk + "|"
            let lates: [Int] = m.told.filter { $0.hasPrefix(pre) }.compactMap { Int($0.dropFirst(pre.count)) }
            if dl >= lateStep && lates.allSatisfy({ abs(dl - $0) >= lateStep }) {
                add(pre + String(dl), "late", cap(what) + " is " + String(dl) + " min late", "Leaves " + hh + " instead of " + hs)
            } else if dl <= -1 {
                add("dock.early|" + rk, "early", cap(what) + " leaves " + String(-dl) + " min early",
                    "Leaves " + hh + " instead of " + hs + (stop.map { " · be at " + $0 + " in time" } ?? ""))
            } else if dl == 0 && !lates.isEmpty {
                add("dock.onTimeAgain|" + rk, "onTimeAgain", cap(what) + " is on time again", "Leaves " + hh)
            }
        }
        return out
    }

    /// The log line after a notice: "ride dock · notice <kind> · <ride> <HH:MM>" (the departure on the frame).
    static func noticeLine(_ m: TC.DockMemory, _ d: TC.DockFrame, kind: String) -> String {
        sayLine("notice", m, d, kind: kind)
    }

    /// (S8a, LOW 7) A notice seen on the screen of the tap: told, not posted.
    static func seenLine(_ m: TC.DockMemory, _ d: TC.DockFrame, kind: String) -> String {
        sayLine("seen", m, d, kind: kind)
    }

    private static func sayLine(_ what: String, _ m: TC.DockMemory, _ d: TC.DockFrame, kind: String) -> String {
        let r0: TC.TripSnap.Ride? = m.snap?.rides.first
        let at: Int = d.departure?.at ?? r0?.at ?? 0
        return "ride dock · " + what + " " + kind + " · " + TC.Log.label(line: r0?.line ?? "", key: r0?.trip ?? "") + " "
            + TC.Num.hhmm(Double(at), m.tz)
    }

    // MARK: INV-27 (one leave clock)

    /// INV-27 on the dock frame after the step (`t` its whole time) and the step's S6b notices `ns`, with `told` before
    /// the step: the words are `TripDock.leaveWords` of leaveAt ('words', key the trip key); a Time to go only for the
    /// first ride ('time to go for another ride') and from leaveAt - 60 ('time to go before leaveAt - 60'), key the id;
    /// no notice told before ('told before').
    static func check27(_ d: TC.DockFrame?, t: Int, tz: Int, notices ns: [TC.Effect], toldBefore: Set<String>) -> [TC.Violation] {
        guard let d = d, let la = d.leaveAt else { return [] }
        var found: [TC.Violation] = []
        let want: String = TC.Reach.leaveWords(la, t: Double(t), tz: tz)
        if d.leaveWords != want {
            found.append(TC.Violation(inv: "INV-27", key: d.tripKey ?? "",
                                      detail: "words " + (d.leaveWords ?? "null") + ", want " + want))
        }
        let rk: String? = d.rides?.first?.key
        for n in ns {
            guard case .notice(let id, _, _, _) = n, id.hasPrefix("dock.timeToGo|") else { continue }
            if id != "dock.timeToGo|" + (rk ?? "") {
                found.append(TC.Violation(inv: "INV-27", key: id, detail: "time to go for another ride"))
            } else if t < la - goBefore {
                found.append(TC.Violation(inv: "INV-27", key: id, detail: "time to go before leaveAt - 60"))
            }
        }
        for n in ns {
            if case .notice(let id, _, _, _) = n, toldBefore.contains(id) {
                found.append(TC.Violation(inv: "INV-27", key: id, detail: "told before"))
            }
        }
        return found
    }

    /// INV-27's repair (only ever a downgrade): the words recomputed, the broken notices dropped.
    static func repair27(_ d: inout TC.DockFrame, notices ns: inout [TC.Effect], found: [TC.Violation], t: Int, tz: Int) {
        var drop: Set<String> = []
        for x in found {
            if x.detail.hasPrefix("words") {
                d.leaveWords = d.leaveAt.map { TC.Reach.leaveWords($0, t: Double(t), tz: tz) }
            } else {
                drop.insert(x.key)
            }
        }
        ns = ns.filter { n in
            if case .notice(let id, _, _, _) = n { return !drop.contains(id) }
            return true
        }
    }
}
