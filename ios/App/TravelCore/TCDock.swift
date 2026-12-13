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

        init(fixes: [Fix] = [], movingToward: Bool = false, fast: Bool = false, standing: Bool = false, moving: Bool = false,
             near: [Near] = [], times: [TimeIn] = [], cancelled: Bool = false, seen: Reach.Seen? = nil, walk: WalkIn? = nil,
             permission: String = "inUse", watching: Bool = true, leaveAt: Double? = nil, canWalk: Bool = false,
             next: DoorTripIn? = nil) {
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
            let leave: Double = lk.leaveAt ?? Double(sn.start)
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
                            toward: toward, boardingVehicle: bv, next: next)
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
