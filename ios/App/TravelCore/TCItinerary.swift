import Foundation

/// (S7, SPEC 4.13) The itinerary: every rebuild of the route is one versioned edit. The host sends the edit it is about
/// to make (`edit` event: a take, a switch at a change, a faster ride, staying on, a better stop, the way on from the
/// vehicle's own calls, your home stop or your own stop, a vehicle switch, a wrong way, a replan onto another vehicle,
/// going back to your plan) and makes its existing route writes (U9) only when the step hands back the `edit` effect.
/// Each edit bumps the version and writes one `ride edit ·` line; an automatic stay-on or better stop first passes the
/// rebuild gate (INV-32), else it is refused with one `ride edit · refused` line and the route stays as it is. `meant`
/// is the legs of the latest version you planned yourself (INV-30), never stored apart: the wrong-bus check and the
/// usual line compare with it. Leg numbers are absolute and the destination is fixed (INV-31). The change part of an
/// older version goes with the edit (INV-29); the host's next change snapshot, sent in the same pass, makes it again.
/// Android's twin is travelcore/Itinerary.kt.
extension TC {
    /// One leg of the itinerary: its absolute number (1-based; it never goes back over a rebuild), the stops it goes
    /// from and to (keys), the ride it was planned with (its RideKey, else its trip id; empty: none) and who planned it
    /// (`user` or `engine`).
    struct ItinLeg: Equatable, Sendable {
        var no: Int
        var from: String
        var to: String
        var rideKey: String
        var plannedBy: String

        init(no: Int = 0, from: String = "", to: String = "", rideKey: String = "", plannedBy: String = Itin.user) {
            self.no = no
            self.from = from
            self.to = to
            self.rideKey = rideKey
            self.plannedBy = plannedBy
        }
    }

    /// (S7, SPEC 4.13 RebuildGate) What the host knows of an automatic stay-on or better stop: how sure it is of the
    /// vehicle you're on (E0..E3) and for how long at E2 or better, how old the leg is, how far (metres and seconds)
    /// the stop you'd get off at is, what it gains against the trip's live end, and the changes now and after (the
    /// option's counted with the change off the vehicle you're on, +1).
    struct GateIn: Equatable, Sendable {
        var level: Int
        var confirmedS: Double?
        var legAgeS: Double
        var metresToStop: Double?
        var secondsToStop: Double?
        var gainS: Double?
        var changesNow: Int
        var changesAfter: Int

        init(level: Int, confirmedS: Double? = nil, legAgeS: Double, metresToStop: Double? = nil,
             secondsToStop: Double? = nil, gainS: Double? = nil, changesNow: Int = 0, changesAfter: Int = 0) {
            self.level = level
            self.confirmedS = confirmedS
            self.legAgeS = legAgeS
            self.metresToStop = metresToStop
            self.secondsToStop = secondsToStop
            self.gainS = gainS
            self.changesNow = changesNow
            self.changesAfter = changesAfter
        }
    }

    /// (S7) A rebuild the host is about to make: its kind, by you or by the engine, the absolute number of the leg it
    /// starts at (the legs before it are kept), the legs from there on after it, the destination (a take sets it; any
    /// other edit keeps the fixed one), the name of where the leg now goes (for the line), what it gains, and for an
    /// automatic stay-on or better stop the gate's inputs. `revert`: back to the legs of your latest version from `at`
    /// on (after a vehicle switch, SPEC 4.13); its `legs` are not read.
    struct EditIn: Equatable, Sendable {
        var t: Double
        var tz: Int?
        var kind: String
        var by: String
        var at: Int
        var legs: [ItinLeg]
        var dest: String?
        var to: String
        var gainS: Double?
        var gate: GateIn?

        init(t: Double, tz: Int? = nil, kind: String, by: String, at: Int, legs: [ItinLeg] = [], dest: String? = nil,
             to: String = "", gainS: Double? = nil, gate: GateIn? = nil) {
            self.t = t
            self.tz = tz
            self.kind = kind
            self.by = by
            self.at = at
            self.legs = legs
            self.dest = dest
            self.to = to
            self.gainS = gainS
            self.gate = gate
        }
    }

    /// (S7) The edit the host may now write (`edit` effect): its id (`edit|v<version>`), kind, who, the new version.
    struct EditOut: Equatable, Sendable {
        var id: String
        var kind: String
        var by: String
        var version: Int
    }

    enum Itin {
        static let user = "user"
        static let engine = "engine"

        /// The kinds (SPEC 4.13): yours, either (yours when tapped, the engine's when automatic), the engine's.
        static let userKinds: Set<String> = ["take", "switchChange", "takeFaster"]
        static let eitherKinds: Set<String> = ["stayOn", "betterStop", "ownCallsReroute", "homeStop", "yourStop", "myStop"]
        static let engineKinds: Set<String> = ["vehicleSwitch", "wrongWay", "replanOnto", "revert"]
        static var kinds: Set<String> { userKinds.union(eitherKinds).union(engineKinds) }
        /// The automatic edits that pass the rebuild gate first (INV-32).
        static let gated: Set<String> = ["stayOn", "betterStop"]

        // MARK: the rebuild gate (INV-32; change-10, change-11)

        /// The vehicle confirmed at E2 or better for at least this long.
        static let confirmS: Double = 60
        /// The leg at least this old.
        static let legAgeS: Double = 120
        /// The stop you'd get off at at least this far, in metres and in seconds.
        static let farM: Double = 1500
        static let farS: Double = 180
        /// The gain against the trip's live end, at least.
        static let gainS: Double = 180

        /// A stay-on that saves a change may arrive this much later than the live end (or the end unknown).
        static let stayLater: Double = 60

        /// Why the rebuild gate refuses an automatic stay-on or better stop (`kind`); nil: it passes. In order: the
        /// vehicle not confirmed (below E2, or E2+ for under a minute), the leg under 2 min old, the stop under 1500 m
        /// or 3 min away (unknown: refused), then what it gains: a stay-on that saves a change (counted +1, the change off
        /// the vehicle you're on) and arrives no more than a minute later passes (staying on skips a change, it rarely
        /// gains time: the same bus after it); else at least 3 min against the live end (unknown: refused) with no more
        /// changes than now.
        static func refusal(_ g: GateIn, kind: String = "betterStop") -> String? {
            let confirmed: Double = g.level >= 2 ? (g.confirmedS ?? 0) : 0
            if g.level < 2 || !(confirmed >= confirmS) { return "not sure of the vehicle yet" }
            if !(g.legAgeS >= legAgeS) { return "the leg just started" }
            guard let m = g.metresToStop, m.isFinite, m >= farM else { return "too near the stop" }
            guard let s = g.secondsToStop, s.isFinite, s >= farS else { return "too near the stop" }
            if kind == "stayOn", g.changesAfter < g.changesNow {
                guard let gain = g.gainS else { return nil }
                if gain.isFinite && gain >= -stayLater { return nil }
            }
            guard let gain = g.gainS, gain.isFinite, gain >= gainS else { return "gains too little" }
            if g.changesAfter > g.changesNow { return "more changes" }
            return nil
        }

        static func passes(_ g: GateIn?, kind: String = "betterStop") -> Bool {
            guard let g else { return false }
            return refusal(g, kind: kind) == nil
        }

        /// (INV-29) An answer asked for one route version is written back only while the route is still that version
        /// (the host's `refreshEta`: `next`, `nextOptions`, `arrival`; never the leg's own times, A0).
        static func sameVersion(asked: Int, now: Int) -> Bool { asked == now }

        // MARK: meant (INV-30)

        /// Leg `no` (absolute) of the latest version you planned yourself; nil: no such leg (or no version of yours).
        static func meant(_ m: DockMemory, no: Int) -> ItinLeg? {
            m.userLegs.first { $0.no == no }
        }

        /// The same from a frame (what a host reads).
        static func meant(_ f: ItinFrame?, no: Int) -> ItinLeg? {
            f?.meant?.first { $0.no == no }
        }

        // MARK: edits

        /// Who an edit is by: the kinds that are only yours or only the engine's say so whatever the host sent.
        static func who(_ e: EditIn) -> String {
            if userKinds.contains(e.kind) { return user }
            if engineKinds.contains(e.kind) { return engine }
            return e.by == user ? user : engine
        }

        static func byWord(_ by: String) -> String { by == user ? "by you" : "by engine" }

        /// "ride edit · v3 stayOn → Breda · gain 4 min · by engine" (no gain part without one; whole minutes).
        static func line(_ version: Int, _ e: EditIn, by: String) -> String {
            var s: String = "ride edit · v" + String(version) + " " + e.kind
            if !e.to.isEmpty { s += " → " + e.to }
            if let g = e.gainS, g.isFinite { s += " · gain " + String(Num.whole(Num.round(g / 60))) + " min" }
            return s + " · " + byWord(by)
        }

        /// "ride edit · refused stayOn → Breda · not sure of the vehicle yet · by engine".
        static func refusedLine(_ e: EditIn, why: String, by: String) -> String {
            var s: String = "ride edit · refused " + e.kind
            if !e.to.isEmpty { s += " → " + e.to }
            return s + " · " + why + " · " + byWord(by)
        }

        /// The edit a step handed back, if any.
        static func applied(_ effects: [Effect]) -> EditOut? {
            for x in effects { if case .edit(let o) = x { return o } }
            return nil
        }

        /// One edit. An automatic stay-on or better stop that the gate refuses: one refused line, nothing else changes.
        /// An unknown kind, or going back without a plan of yours: refused too. Else the version +1, the legs before
        /// `at` kept with their numbers, the new ones numbered on from `at` (never below the first leg's number), the
        /// destination fixed (only a take sets it), who planned each leg; an edit of yours is your new version
        /// (`meant`). A `revert` takes your latest version's legs from `at` on. Returns the `edit` effect and its line,
        /// or the refused line.
        static func apply(_ m: inout DockMemory, _ e: EditIn) -> [Effect] {
            let by: String = who(e)
            if !kinds.contains(e.kind) {
                return [.log(kind: .ride, line: refusedLine(e, why: "unknown kind", by: by))]
            }
            if by == engine, gated.contains(e.kind) {
                if let why = refusal(e.gate ?? GateIn(level: 0, legAgeS: 0), kind: e.kind) {
                    return [.log(kind: .ride, line: refusedLine(e, why: why, by: by))]
                }
            }
            if e.kind == "revert" && m.userLegs.isEmpty {
                return [.log(kind: .ride, line: refusedLine(e, why: "no plan of yours", by: by))]
            }
            if let tz = e.tz { m.tz = tz }
            let floor: Int = m.legs.first?.no ?? 1
            let at: Int = max(floor, e.at, 1)
            let kept: [ItinLeg] = m.legs.filter { $0.no < at }
            var fresh: [ItinLeg] = []
            if e.kind == "revert" {
                fresh = m.userLegs.filter { $0.no >= at }
            } else {
                for (i, l) in e.legs.enumerated() {
                    var n: ItinLeg = l
                    n.no = at + i
                    n.plannedBy = by
                    fresh.append(n)
                }
            }
            m.version += 1
            m.legs = kept + fresh
            if e.kind == "take", let d = e.dest, !d.isEmpty { m.dest = d }
            m.plannedBy = m.legs.map(\.plannedBy)
            if by == user {
                m.userVersion = m.version
                m.userLegs = m.legs
            }
            let out = EditOut(id: "edit|v" + String(m.version), kind: e.kind, by: by, version: m.version)
            return [.edit(out), .log(kind: .ride, line: line(m.version, e, by: by))]
        }

        /// The itinerary on the frame: the version and who planned each leg (S5); the version you planned last once there
        /// is one; once an edit made legs the fixed destination, the legs and `meant` (your latest version's legs).
        static func frame(_ m: DockMemory) -> ItinFrame {
            var f = ItinFrame(version: m.version, plannedBy: m.plannedBy)
            if m.userVersion > 0 { f.userVersion = m.userVersion }
            if !m.legs.isEmpty {
                f.dest = m.dest
                f.legs = m.legs
                f.meant = m.userLegs
            }
            return f
        }

        // MARK: invariants (INV-29, 30, 31, 32)

        /// INV-29..32 on an edit step: `prev` the itinerary before it. INV-29: an applied edit leaves no change part of
        /// the older version on the frame. INV-30: `meant` is your latest version's legs (an edit of yours: its legs; an
        /// engine edit: as before). INV-31: an engine edit keeps the destination; the first leg's number never goes
        /// back. INV-32: an automatic stay-on or better stop applied only through the gate.
        static func check(prev: ItinFrame?, frame: Frame, event e: Event, effects: [Effect]) -> [Violation] {
            guard case .edit(let ed) = e, let a = applied(effects) else { return [] }
            var found: [Violation] = []
            let it: ItinFrame? = frame.itinerary
            let key: String = "v" + String(a.version)
            if frame.change != nil {
                found.append(Violation(inv: "INV-29", key: key, detail: "a change of an older version kept"))
            }
            if a.by == user {
                if (it?.meant ?? []) != (it?.legs ?? []) || it?.userVersion != a.version {
                    found.append(Violation(inv: "INV-30", key: key, detail: "meant is not your version"))
                }
            } else if let pm = prev?.meant, (it?.meant ?? []) != pm {
                found.append(Violation(inv: "INV-30", key: key, detail: "an engine edit changed meant"))
            }
            if a.by == engine, let p = prev, p.dest != nil, it?.dest != p.dest {
                found.append(Violation(inv: "INV-31", key: key, detail: "the destination changed"))
            }
            if let x = prev?.legs?.first?.no, let y = it?.legs?.first?.no, y < x {
                found.append(Violation(inv: "INV-31", key: key, detail: "leg numbers went back"))
            }
            if a.by == engine, gated.contains(ed.kind), !passes(ed.gate, kind: ed.kind) {
                found.append(Violation(inv: "INV-32", key: ed.kind, detail: "not through the rebuild gate"))
            }
            return found
        }

        /// The release repairs (SPEC 2.5) of the memory `m` (the caller makes the frame again from it and drops the change
        /// part for INV-29): INV-30 makes `meant` again (an edit of yours: its legs; else the one before), INV-31 puts
        /// the destination and the leg numbers back, INV-32 refuses the edit (the itinerary as before, the `edit` effect
        /// and its line out, the refused line in).
        static func repair(_ m: inout DockMemory, before: DockMemory, event e: Event, effects: [Effect],
                           found: [Violation]) -> [Effect] {
            guard case .edit(let ed) = e, let a = applied(effects) else { return effects }
            var out: [Effect] = effects
            for v in found {
                switch v.inv {
                case "INV-30":
                    if a.by == user {
                        m.userVersion = m.version
                        m.userLegs = m.legs
                    } else {
                        m.userVersion = before.userVersion
                        m.userLegs = before.userLegs
                    }
                case "INV-31":
                    if a.by == engine { m.dest = before.dest }
                    if let x = before.legs.first?.no, let y = m.legs.first?.no, y < x {
                        m.legs = m.legs.filter { $0.no >= x }
                        m.plannedBy = m.legs.map(\.plannedBy)
                    }
                case "INV-32":
                    m.version = before.version
                    m.plannedBy = before.plannedBy
                    m.userVersion = before.userVersion
                    m.dest = before.dest
                    m.legs = before.legs
                    m.userLegs = before.userLegs
                    out = out.filter { x in
                        if case .edit = x { return false }
                        if case .log(_, let l) = x, l.hasPrefix("ride edit · v") { return false }
                        return true
                    }
                    out.append(.log(kind: .ride, line: refusedLine(ed, why: "not through the rebuild gate", by: a.by)))
                default:
                    break
                }
            }
            return out
        }
    }
}
