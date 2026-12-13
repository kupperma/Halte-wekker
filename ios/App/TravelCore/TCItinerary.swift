import Foundation

/// (S7, SPEC 4.13) The itinerary: every rebuild of the route is one versioned edit. The host sends the edit it is about
/// to make (`edit` event: a take, a switch at a change, a faster ride, staying on, a better stop, the way on from the
/// vehicle's own calls, your home stop or your own stop, a vehicle switch, a wrong way, a replan onto another vehicle,
/// going back to your plan) and makes its existing route writes (U9) only when the step hands back the `edit` effect.
/// Each applied edit bumps the version (the S5 one) and writes one `ride edit ·` line; an automatic stay-on or better
/// stop first passes the RebuildGate (INV-32), else it is refused with one `ride edit · refused` line and the route stays
/// as it is. `meant` is the rides of the latest version you planned yourself (INV-30), never stored apart: the wrong-bus
/// check and the usual line read `meant(k)`. Leg numbers are absolute (1..n, done legs kept) and an engine edit never
/// moves the destination (INV-31). The change part and the trip end of the older version go with the edit, and a change
/// snapshot of an older version is dropped (INV-29); the host sends the new ride and change snapshots in the same pass
/// (change-21). Android's twin is travelcore/Itinerary.kt; the reference is tc-itinerary-vectors.json.
extension TC {
    /// One leg of the itinerary: its absolute number (1-based), the ride it is planned with (its trip id), the line,
    /// the stop it goes to (key) and who planned it (`user` or `engine`).
    struct ItinLeg: Equatable, Sendable {
        var no: Int
        var ride: String
        var line: String
        var to: String
        var by: String

        init(no: Int, ride: String, line: String = "", to: String, by: String) {
            self.no = no
            self.ride = ride
            self.line = line
            self.to = to
            self.by = by
        }
    }

    /// (S7) One leg an edit writes: the ride (trip id), its line and the stop it goes to (key).
    struct EditLeg: Equatable, Sendable {
        var ride: String
        var line: String
        var to: String

        init(ride: String, line: String = "", to: String) {
            self.ride = ride
            self.line = line
            self.to = to
        }
    }

    /// (S7, SPEC 4.13 RebuildGate) What the host knows of an automatic stay-on or better stop: how the vehicle you're on
    /// is known when there is no ride frame (`how`), for how long it has been confirmed (seconds; nil: not), how old the
    /// leg is, how far the stop you'd get off at is (metres and seconds; nil: not known), the new trip end, and the live
    /// end when there is no trip frame.
    struct GateIn: Equatable, Sendable {
        var how: String?
        var confirmedS: Double?
        var legAgeS: Double
        var toStopM: Double?
        var toStopS: Double?
        var newEnd: Double
        var liveEnd: Double?

        init(how: String? = nil, confirmedS: Double? = nil, legAgeS: Double, toStopM: Double? = nil,
             toStopS: Double? = nil, newEnd: Double, liveEnd: Double? = nil) {
            self.how = how
            self.confirmedS = confirmedS
            self.legAgeS = legAgeS
            self.toStopM = toStopM
            self.toStopS = toStopS
            self.newEnd = newEnd
            self.liveEnd = liveEnd
        }
    }

    /// (S7) A rebuild the host is about to make: its kind, by you or by the engine, the absolute number of the first leg
    /// it writes (a take: 1), the legs from there on, the destination (a take sets it; an engine edit never moves it),
    /// whether it is only an offer (an engine edit shown with one "Do this", nothing applied) and the gate's inputs.
    struct EditIn: Equatable, Sendable {
        var t: Double
        var kind: String
        var by: String
        var at: Int
        var legs: [EditLeg]
        var dest: String?
        var offer: Bool
        var gate: GateIn?

        init(t: Double, kind: String, by: String, at: Int = 1, legs: [EditLeg] = [], dest: String? = nil,
             offer: Bool = false, gate: GateIn? = nil) {
            self.t = t
            self.kind = kind
            self.by = by
            self.at = at
            self.legs = legs
            self.dest = dest
            self.offer = offer
            self.gate = gate
        }
    }

    /// (S7) An engine offer that passed the gate: its kind, the version it was made for, where it goes (stop key).
    struct ItinOffer: Equatable, Sendable {
        var kind: String
        var version: Int
        var to: String
    }

    enum Itinerary {
        static let user = "user"
        static let engine = "engine"

        /// The kinds (SPEC 4.13): only yours, either (yours when tapped, the engine's when automatic), only the engine's.
        static let userOnly: [String] = ["take", "switchChange", "takeFaster"]
        static let either: [String] = ["stayOn", "betterStop", "ownCallsReroute", "homeStop", "yourStop", "myStop"]
        static let engineOnly: [String] = ["vehicleSwitch", "wrongWay", "replanOnto", "revert"]
        /// The engine edits that pass the RebuildGate first (INV-32).
        static let gated: [String] = ["stayOn", "betterStop"]

        // MARK: the RebuildGate (INV-32; change-10, change-11, change-23)

        /// The vehicle confirmed (by its own GPS or its own live data) at least this long.
        static let confirmedS: Double = 60
        /// The leg at least this old.
        static let legAgeS: Double = 120
        /// The stop you'd get off at at least this far, in metres and in seconds.
        static let stopM: Double = 1500
        static let stopS: Double = 180
        /// The gain against the trip's live end, at least (or a change fewer and no later).
        static let gainS: Double = 180

        /// Why the RebuildGate refuses; nil: it passes. `how` the vehicle's (the ride frame's, else the gate's),
        /// `liveEnd` the trip's live end (the trip frame's before the step, else the gate's), `changesNew` the edit's
        /// legs - 1 (its first leg is the vehicle you're on: the change off it counts, change-10), `changesNow` the
        /// itinerary's legs from `at` on - 1. In order: not confirmed, the leg under 2 min, the stop unknown, too near
        /// the stop, no live end, then the gain: 3 min or more, or a change fewer and no later.
        static func gate(_ g: GateIn, how: String?, liveEnd: Double?, changesNew: Int, changesNow: Int) -> String? {
            guard how == "gps" || how == "live", let c = g.confirmedS, c >= Itinerary.confirmedS else {
                return "not confirmed"
            }
            if g.legAgeS < Itinerary.legAgeS { return "leg under 2 min" }
            guard let m = g.toStopM, let s = g.toStopS else { return "stop unknown" }
            if m < stopM || s < stopS { return "too near the stop" }
            guard let end = liveEnd else { return "no live end" }
            let gain: Double = end - g.newEnd
            if gain >= gainS || (changesNew < changesNow && gain >= 0) { return nil }
            return "no gain"
        }

        /// Whole minutes gained (floor).
        static func gainMin(_ liveEnd: Double, _ newEnd: Double) -> Int {
            Num.int(((liveEnd - newEnd) / 60.0).rounded(.down))
        }

        /// The itinerary's legs numbered `at` or later, - 1.
        static func changesNow(_ m: DockMemory, at: Int) -> Int {
            m.legs.filter { $0.no >= at }.count - 1
        }

        /// The trip's live end the gate compares with: the trip frame's end, else the gate's.
        static func liveEndOf(_ s: State, _ g: GateIn?) -> Double? {
            if let e = s.trip.frame?.end { return Double(e.at) }
            return g?.liveEnd
        }

        /// How the vehicle you're on is known: the ride frame's, else the gate's.
        static func howOf(_ s: State, _ g: GateIn?) -> String? {
            if let r = s.ride.frame { return r.vehicle.how }
            return g?.how
        }

        // MARK: meant (INV-30)

        /// The rides of the latest version you planned yourself, by leg number - 1.
        static func meant(_ m: DockMemory) -> [String] { m.userLegs.map(\.ride) }

        /// `meant(k)`: the ride (trip id) you meant for absolute leg `no` (1-based); nil: no such leg, or no version of
        /// yours yet.
        static func meant(_ f: ItinFrame?, no: Int) -> String? {
            guard let m = f?.meant, no >= 1, no <= m.count else { return nil }
            return m[no - 1]
        }

        /// (INV-29, host) An answer asked for one route version is written back only while the route is still that
        /// version (`refreshEta`: `next`, `nextOptions`, `arrival`; never the leg's own times, A0).
        static func sameVersion(asked: Int, now: Int) -> Bool { asked == now }

        // MARK: the edit

        private static func onceLine(_ s: inout State, _ key: String, _ line: String) -> [Effect] {
            guard s.once.insert(key).inserted else { return [] }
            return [.log(kind: .ride, line: line)]
        }

        private static func refused(_ s: inout State, kind: String, to: String, by: String, why: String) -> [Effect] {
            onceLine(&s, "edit|refused|" + kind + "|" + to + "|" + why,
                     "ride edit · refused " + kind + " → " + to + " · " + why + " · by " + by)
        }

        /// The edit (tc-itinerary-vectors.json about): refused (unknown kind, the wrong side, no legs, a leg out of
        /// range, the gate) with one line once per (kind, to, why); an offer kept with its version; else the legs before
        /// `at` kept and the edit's numbered on from `at` (a take: 1..n), the version + 1 (a take of the docked trip's
        /// own rides keeps the dock's), who planned each leg, your version (an edit of yours), the destination (an engine
        /// edit never moves it: INV-31), the offer, the change memory and the trip end gone (INV-29). Returns the effects
        /// and what the edit itself found (INV-31: a leg before the current one, a moved destination).
        static func apply(_ s: inout State, _ e: EditIn) -> (effects: [Effect], found: [Violation]) {
            let kind: String = e.kind, by: String = e.by
            var legsIn: [EditLeg] = e.legs
            let to: String = legsIn.last?.to ?? (kind == "revert" ? (s.dock.userLegs.last?.to ?? "none") : "none")
            var found: [Violation] = []
            if !(userOnly + either + engineOnly).contains(kind) {
                return (refused(&s, kind: kind, to: to, by: by, why: "unknown kind"), found)
            }
            if (userOnly.contains(kind) && by != user) || (engineOnly.contains(kind) && by != engine)
                || (by != user && by != engine) {
                return (refused(&s, kind: kind, to: to, by: by, why: "not by " + by), found)
            }
            var at: Int = kind == "take" ? 1 : e.at
            if kind != "take" && kind != "revert" {
                let cur: Int = s.ride.frame?.legNo ?? 1
                if at < cur {
                    found.append(Violation(inv: "INV-31", key: kind, detail: "leg " + String(at) + " is done"))
                    legsIn = Array(legsIn.dropFirst(cur - at))
                    at = cur
                    if legsIn.isEmpty { return (refused(&s, kind: kind, to: to, by: by, why: "done legs"), found) }
                }
                if at > s.dock.legs.count + 1 {
                    return (refused(&s, kind: kind, to: to, by: by, why: "leg " + String(at) + " out of range"), found)
                }
                if legsIn.isEmpty { return (refused(&s, kind: kind, to: to, by: by, why: "no legs"), found) }
            } else if kind == "take" && legsIn.isEmpty {
                return (refused(&s, kind: kind, to: to, by: by, why: "no legs"), found)
            }
            var gainText = ""
            if by == engine && gated.contains(kind) {
                guard let g = e.gate else { return (refused(&s, kind: kind, to: to, by: by, why: "no gate"), found) }
                let le: Double? = liveEndOf(s, g)
                if let why = gate(g, how: howOf(s, g), liveEnd: le, changesNew: legsIn.count - 1,
                                  changesNow: changesNow(s.dock, at: at)) {
                    return (refused(&s, kind: kind, to: to, by: by, why: why), found)
                }
                if let le { gainText = " · gain " + String(gainMin(le, g.newEnd)) + " min" }
            }
            if e.offer {
                if by != engine { return (refused(&s, kind: kind, to: to, by: by, why: "offer by user"), found) }
                let v: Int = s.dock.version
                s.dock.offer = ItinOffer(kind: kind, version: v, to: to)
                var eff: [Effect] = [.offer(what: kind, version: v)]
                eff += onceLine(&s, "edit|offer|" + kind + "|" + to + "|" + String(v),
                                "ride edit · v" + String(v) + " offer " + kind + " → " + to + gainText + " · by engine")
                return (eff, found)
            }
            var fresh: [ItinLeg]
            var bump = true
            if kind == "revert" {
                if s.dock.userLegs.isEmpty || !s.dock.legs.contains(where: { $0.by == engine }) { return ([], found) }
                fresh = s.dock.userLegs
            } else if kind == "take" {
                fresh = []
                for (i, l) in legsIn.enumerated() {
                    fresh.append(ItinLeg(no: i + 1, ride: l.ride, line: l.line, to: l.to, by: user))
                }
                let snapRides: [String] = s.dock.key != nil ? (s.dock.snap?.rides.map(\.trip) ?? []) : []
                bump = !(s.dock.legs.isEmpty && !snapRides.isEmpty && snapRides == legsIn.map(\.ride))
            } else {
                fresh = s.dock.legs.filter { $0.no < at }
                for (i, l) in legsIn.enumerated() {
                    fresh.append(ItinLeg(no: at + i, ride: l.ride, line: l.line, to: l.to, by: by))
                }
            }
            if kind == "take" {
                if let d = e.dest { s.dock.dest = d }
            } else if let d = e.dest, d != s.dock.dest {
                if by == engine {
                    found.append(Violation(inv: "INV-31", key: kind, detail: "dest moved to " + d))
                } else {
                    s.dock.dest = d
                }
            }
            if bump { s.dock.version += 1 }
            s.dock.legs = fresh
            s.dock.plannedBy = fresh.map(\.by)
            if by == user {
                s.dock.userVersion = s.dock.version
                s.dock.userLegs = fresh
            }
            s.dock.offer = nil
            s.change.last = nil
            s.change.hold = nil
            s.change.frame = nil
            s.trip.frame = nil
            let v: Int = s.dock.version
            let to2: String = fresh.last?.to ?? to
            return ([.edit(what: kind, version: v, by: by),
                     .log(kind: .ride, line: "ride edit · v" + String(v) + " " + kind + " → " + to2 + gainText + " · by " + by)],
                    found)
        }

        /// The edit a step handed back, if any.
        static func applied(_ effects: [Effect]) -> (what: String, version: Int, by: String)? {
            for x in effects { if case .edit(let w, let v, let b) = x { return (w, v, b) } }
            return nil
        }

        /// (INV-29) A change snapshot of an older version than the itinerary's: dropped.
        static func stale(_ c: ChangeIn, _ m: DockMemory) -> Bool {
            guard let v = c.version else { return false }
            return v < m.version
        }

        /// A new itinerary (a dock take of another trip): no legs, no version of yours, no destination, no offer.
        static func clear(_ m: inout DockMemory) {
            m.legs = []
            m.userLegs = []
            m.userVersion = 0
            m.dest = nil
            m.offer = nil
        }

        /// `frame.itinerary`: the version and who planned each leg (S5); once legs are held your version, the
        /// destination, the legs, `meant` and the offer.
        static func frame(_ m: DockMemory) -> ItinFrame {
            var f = ItinFrame(version: m.version, plannedBy: m.plannedBy)
            if !m.legs.isEmpty {
                f.userVersion = m.userVersion
                f.dest = m.dest
                f.legs = m.legs
                f.meant = meant(m)
                f.offer = m.offer
            }
            return f
        }

        // MARK: invariants (INV-29..32, pure; tc-inv-vectors.json aboutS7)

        /// INV-29: an offer of another version than the itinerary's.
        static func check29(_ it: ItinFrame?) -> [Violation] {
            guard let it, let o = it.offer, o.version != it.version else { return [] }
            return [Violation(inv: "INV-29", key: o.kind,
                              detail: "offer of v" + String(o.version) + " at v" + String(it.version))]
        }

        /// INV-30: a leg by you whose `meant` is not its ride (the first such leg).
        static func check30(_ it: ItinFrame?) -> [Violation] {
            guard let it, let legs = it.legs, !legs.isEmpty else { return [] }
            let m: [String] = it.meant ?? []
            for l in legs where l.by == user {
                let k: Int = l.no - 1
                let have: String? = k >= 0 && k < m.count ? m[k] : nil
                if have != l.ride {
                    return [Violation(inv: "INV-30", key: String(l.no),
                                      detail: "meant " + (have ?? "none") + ", leg " + String(l.no) + " by user is " + l.ride)]
                }
            }
            return []
        }

        /// INV-31 on an edit step (`prev`, `it` the itinerary before and after): an engine edit with another destination
        /// than before, legs not numbered 1..n, the legs before the edit's `at` changed (not on a take or a revert).
        static func check31(prev: ItinFrame?, it: ItinFrame?, edit e: EditIn) -> [Violation] {
            guard let it else { return [] }
            var found: [Violation] = []
            let prevHeld: Bool = !(prev?.legs ?? []).isEmpty
            if e.by == engine, prevHeld, it.dest != prev?.dest {
                found.append(Violation(inv: "INV-31", key: e.kind, detail: "dest moved to " + (it.dest ?? "None")))
            }
            let legs: [ItinLeg] = it.legs ?? []
            if legs.map(\.no) != Array(stride(from: 1, through: legs.count, by: 1)) {
                found.append(Violation(inv: "INV-31", key: e.kind,
                                       detail: "legs numbered " + legs.map { String($0.no) }.joined(separator: ",")))
            } else if e.kind != "take" && e.kind != "revert" && prevHeld {
                let before: [ItinLeg] = (prev?.legs ?? []).filter { $0.no < e.at }
                if legs.filter({ $0.no < e.at }) != before {
                    found.append(Violation(inv: "INV-31", key: e.kind, detail: "a leg before " + String(e.at) + " changed"))
                }
            }
            return found
        }

        /// INV-32: an edit or offer effect of an engine stay-on or better stop whose gate does not pass.
        static func check32(edit e: EditIn, effects: [Effect], how: String?, liveEnd: Double?, changesNow: Int) -> [Violation] {
            guard e.by == engine, gated.contains(e.kind) else { return [] }
            let made: Bool = effects.contains { x in
                switch x {
                case .edit, .offer: return true
                default: return false
                }
            }
            guard made else { return [] }
            var why: String? = "no gate"
            if let g = e.gate {
                why = gate(g, how: how ?? g.how, liveEnd: liveEnd ?? g.liveEnd, changesNew: e.legs.count - 1,
                           changesNow: changesNow)
            }
            guard let w = why else { return [] }
            return [Violation(inv: "INV-32", key: e.kind, detail: w)]
        }

        /// The release repairs (SPEC 2.5): INV-29 drops the offer, INV-30 makes `meant` again from your legs, INV-31
        /// restores the destination, renumbers the legs or restores the legs before `at`, INV-32 drops the edit and offer
        /// effects and keeps the itinerary as before.
        static func repair(prev: ItinFrame?, it: ItinFrame?, effects: [Effect], found: [Violation], edit e: EditIn? = nil,
                           userLegs: [ItinLeg]? = nil) -> (it: ItinFrame?, effects: [Effect]) {
            var x: ItinFrame? = it
            var eff: [Effect] = effects
            for v in found {
                switch v.inv {
                case "INV-29":
                    x?.offer = nil
                case "INV-30":
                    if let u = userLegs { x?.meant = u.map(\.ride) }
                case "INV-31":
                    if v.detail.hasPrefix("dest moved") {
                        x?.dest = prev?.dest
                    } else if v.detail.hasPrefix("legs numbered") {
                        var renumbered: [ItinLeg] = []
                        for (i, l) in (x?.legs ?? []).enumerated() {
                            var n: ItinLeg = l
                            n.no = i + 1
                            renumbered.append(n)
                        }
                        x?.legs = renumbered
                    } else if v.detail.hasPrefix("a leg before") {
                        // "a leg before <at> changed": the edit's own `at`, else the one the detail names (Android's repair)
                        let words: [Substring] = v.detail.split(separator: " ")
                        let named: Int? = words.count > 3 ? Int(words[3]) : nil
                        if let at = e?.at ?? named {
                            let kept: [ItinLeg] = (prev?.legs ?? []).filter { $0.no < at }
                            let rest: [ItinLeg] = (x?.legs ?? []).filter { $0.no >= at }
                            x?.legs = kept + rest
                        }
                    }
                case "INV-32":
                    eff = eff.filter { f in
                        switch f {
                        case .edit, .offer: return false
                        default: return true
                        }
                    }
                    x = prev
                default:
                    break
                }
            }
            return (x, eff)
        }

        // MARK: the engine's part

        private static func guardLine(_ s: inout State, _ v: Violation, _ effects: inout [Effect]) {
            if s.once.insert("guard|" + v.inv + "|" + v.key).inserted {
                effects.append(.log(kind: .ride, line: Log.guardLine(v, label: v.key.isEmpty ? "none" : v.key)))
            }
        }

        /// An edit event's own part (`TC.step` then runs the dock's rules as on an empty step): the edit, INV-32 on its
        /// effects (the itinerary as before, the edit and offer effects out), INV-31 on the legs (restored or
        /// renumbered), one guard line per (INV, key) after the edit's own lines.
        static func step(_ s: inout State, _ e: EditIn, effects: inout [Effect], violations: inout [Violation]) {
            let prevIt: ItinFrame? = s.dock.legs.isEmpty ? nil : frame(s.dock)
            let before: DockMemory = s.dock
            let how: String? = howOf(s, e.gate)
            let le: Double? = liveEndOf(s, e.gate)
            let cn: Int = changesNow(s.dock, at: e.kind == "take" ? 1 : e.at)
            let made = apply(&s, e)
            var eff: [Effect] = made.effects
            var found: [Violation] = made.found
            found += check32(edit: e, effects: eff, how: how, liveEnd: le, changesNow: cn)
            if found.contains(where: { $0.inv == "INV-32" }) {
                s.dock.legs = before.legs
                s.dock.userLegs = before.userLegs
                s.dock.userVersion = before.userVersion
                s.dock.dest = before.dest
                s.dock.offer = before.offer
                s.dock.version = before.version
                s.dock.plannedBy = before.plannedBy
                eff = eff.filter { f in
                    switch f {
                    case .edit, .offer: return false
                    default: return true
                    }
                }
            } else if !s.dock.legs.isEmpty {
                let f31: [Violation] = check31(prev: prevIt, it: frame(s.dock), edit: e).filter { !found.contains($0) }
                if !f31.isEmpty {
                    let fixed = repair(prev: prevIt, it: frame(s.dock), effects: [], found: f31, edit: e)
                    s.dock.legs = fixed.it?.legs ?? []
                    s.dock.plannedBy = s.dock.legs.map(\.by)
                }
                found += f31
            }
            for v in found {
                violations.append(v)
                guardLine(&s, v, &eff)
            }
            effects += eff
        }

        /// After every step: INV-29 (an offer of another version: dropped) and INV-30 (`meant` recomputed) on the final
        /// itinerary, a guard line once per (INV, key); then (not on a restore) the Memo again when it moved.
        static func tail(_ s: inout State, _ f: inout Frame, _ effects: inout [Effect], _ violations: inout [Violation],
                         restore: Bool) {
            let found: [Violation] = check29(f.itinerary) + check30(f.itinerary)
            if !found.isEmpty {
                for v in found {
                    if v.inv == "INV-29" { s.dock.offer = nil }
                    violations.append(v)
                    guardLine(&s, v, &effects)
                }
                if f.itinerary != nil { f.itinerary = frame(s.dock) }
            }
            if f.dock != nil && !restore {
                let mo: Memo = Dock.memo(s.dock, once: s.once, rideKey: s.ride.frame?.key)
                if mo != s.dock.memo {
                    s.dock.memo = mo
                    effects = effects.filter { x in
                        if case .memo = x { return false }
                        return true
                    } + [.memo(mo)]
                }
            }
        }

        // MARK: host rules (pure; tc-itinerary-vectors.json wrongBusFix, onwardPlan)

        /// A place (degrees).
        struct Point: Equatable, Sendable {
            var lat: Double
            var lon: Double
        }

        /// One way of the planner: its rides (trip id, the stop it gets you off at) and its last stop.
        struct Way: Equatable, Sendable {
            struct Ride: Equatable, Sendable {
                var trip: String
                var to: String
            }

            var rides: [Ride]
            var last: Point?

            init(rides: [Ride] = [], last: Point? = nil) {
                self.rides = rides
                self.last = last
            }
        }

        /// (change-23) The wrong-bus fix: the first way whose first ride is the vehicle you're on and whose first ride's
        /// stop is among that vehicle's calls ahead; nil: no fix (never another ride's plan).
        static func wrongBusFix(vehicle: String, ways: [Way], callsAhead: [String]) -> Int? {
            for (i, w) in ways.enumerated() {
                if let r = w.rides.first, r.trip == vehicle, callsAhead.contains(r.to) { return i }
            }
            return nil
        }

        /// How near a way's last stop must be to where you are going.
        static let reachNear: Double = 2000

        /// Metres between two points (haversine, R = 6371000 m, as Android's Geo.metres).
        static func metres(_ a: Point, _ b: Point) -> Double {
            let r: Double = Double.pi / 180
            let la1: Double = a.lat * r, la2: Double = b.lat * r
            let dla: Double = (b.lat - a.lat) * r, dlo: Double = (b.lon - a.lon) * r
            let h: Double = sin(dla / 2) * sin(dla / 2) + cos(la1) * cos(la2) * sin(dlo / 2) * sin(dlo / 2)
            return 2 * 6371000.0 * asin(min(1, h.squareRoot()))
        }

        /// (K16) The onward plan: the first (soonest) way whose last stop is within 2000 m of where you are going (a way
        /// with no last stop, or no destination, counts as reaching); none reaches: the first way; no ways: nil.
        static func onward(ways: [Way], dest: Point?) -> Int? {
            if ways.isEmpty { return nil }
            for (i, w) in ways.enumerated() {
                guard let l = w.last, let d = dest else { return i }
                if metres(l, d) <= reachNear { return i }
            }
            return 0
        }
    }
}
