package nl.haltewekker.travelcore

import kotlin.math.floor

/**
 * TCItinerary (SPEC 4.13, S7; iOS `TC.Itinerary`): every route rebuild is a versioned edit through [apply]. `meant(k)` is
 * derived from the latest user version (INV-30), route-owned state goes with the version (INV-29), the destination is
 * fixed and the leg numbers absolute (INV-31), and automatic stay-on and better stop pass the RebuildGate (INV-32).
 * Vectors: docs/travel/tc-itinerary-vectors.json (its `about` holds the rules) and tc-inv-vectors.json. Pure: no clock,
 * no I/O. The memory lives on the dock's (S5 already keeps the version and plannedBy there).
 */
data class EditLeg(val ride: String, val line: String = "", val to: String)

/**
 * The RebuildGate's input (host): s since the vehicle you are on was confirmed (its own GPS or bound live data; null:
 * not confirmed), the leg's age, metres and s to the leg's stop, the new way's end and (no trip frame) the live end.
 */
data class GateIn(val legAgeS: Double, val newEnd: Double, val confirmedS: Double? = null, val toStopM: Double? = null,
                  val toStopS: Double? = null, val liveEnd: Double? = null, val how: String? = null)

/** One edit (event `edit`): `at` the absolute 1-based leg number of its first leg (take: 1). */
data class EditIn(val t: Double, val kind: String, val by: String, val at: Int = 1, val legs: List<EditLeg> = emptyList(),
                  val dest: String? = null, val offer: Boolean = false, val gate: GateIn? = null)

data class ItinLeg(val no: Int, val ride: String, val line: String, val to: String, val by: String)

data class ItinOffer(val kind: String, val version: Int, val to: String)

object Itinerary {
    val USER_ONLY = setOf("take", "switchChange", "takeFaster")
    val EITHER = setOf("stayOn", "betterStop", "ownCallsReroute", "homeStop", "yourStop", "myStop")
    val ENGINE_ONLY = setOf("vehicleSwitch", "wrongWay", "replanOnto", "revert")
    val GATED = setOf("stayOn", "betterStop")
    const val CONFIRMED_S = 60.0
    const val LEG_AGE_S = 120.0
    const val STOP_M = 1500.0
    const val STOP_S = 180.0
    const val GAIN_S = 180.0
    val REPAIR_WORDS = mapOf("INV-29" to "dropped", "INV-30" to "recomputed", "INV-31" to "restored", "INV-32" to "edit refused")

    /** The RebuildGate (INV-32): null when it passes, else the refusal. */
    fun gate(g: GateIn, how: String?, liveEnd: Double?, changesNew: Int, changesNow: Int): String? {
        val c = g.confirmedS
        if ((how != "gps" && how != "live") || c == null || c < CONFIRMED_S) return "not confirmed"
        if (g.legAgeS < LEG_AGE_S) return "leg under 2 min"
        val m = g.toStopM
        val s = g.toStopS
        if (m == null || s == null) return "stop unknown"
        if (m < STOP_M || s < STOP_S) return "too near the stop"
        if (liveEnd == null) return "no live end"
        val gain = liveEnd - g.newEnd
        return if (gain >= GAIN_S || (changesNew < changesNow && gain >= 0)) null else "no gain"
    }

    private fun gainMin(liveEnd: Double, newEnd: Double): Long = floor((liveEnd - newEnd) / 60.0).toLong()

    fun changesNow(m: DockMemory, at: Int): Int = m.legs.count { it.no >= at } - 1

    fun liveEnd(s: State, g: GateIn?): Double? = s.trip.frame?.end?.at?.toDouble() ?: g?.liveEnd

    fun how(s: State, g: GateIn?): String? = s.ride.frame?.vehicle?.how ?: g?.how

    /** The user version's rides by leg number - 1 (INV-30: meant(k) = meant[k - 1]). */
    fun meant(m: DockMemory): List<String> = m.userLegs.map { it.ride }

    /** meant(k) of a frame: the ride the user planned for leg k (1-based), null when none. */
    fun meant(f: ItinFrame?, k: Int): String? = f?.meant?.getOrNull(k - 1)

    fun clear(m: DockMemory) {
        m.legs = emptyList(); m.userLegs = emptyList(); m.userVersion = 0; m.dest = null; m.offer = null
    }

    private fun line(text: String) = Effect.Log(LogKind.RIDE, text)

    private fun onceLine(s: State, key: String, text: String): List<Effect> = if (s.once.add(key)) listOf(line(text)) else emptyList()

    /** The edit on the memory: its effects and the violations it found itself (INV-31). */
    fun apply(s: State, e: EditIn): Pair<List<Effect>, List<Violation>> {
        val m = s.dock
        val kind = e.kind
        val by = e.by
        var legsIn = e.legs
        val to = legsIn.lastOrNull()?.to ?: (if (kind == "revert") m.userLegs.lastOrNull()?.to else null) ?: "none"
        val found = mutableListOf<Violation>()
        fun refuse(why: String) = onceLine(s, "edit|refused|$kind|$to|$why", "ride edit · refused $kind → $to · $why · by $by") to found.toList()
        if (kind !in USER_ONLY && kind !in EITHER && kind !in ENGINE_ONLY) return refuse("unknown kind")
        if ((kind in USER_ONLY && by != "user") || (kind in ENGINE_ONLY && by != "engine") || (by != "user" && by != "engine")) return refuse("not by $by")
        var at = if (kind == "take") 1 else e.at
        if (kind != "take" && kind != "revert") {
            val cur = s.ride.frame?.legNo ?: 1
            if (at < cur) {
                found += Violation("INV-31", kind, "leg $at is done")
                legsIn = legsIn.drop(cur - at)
                at = cur
                if (legsIn.isEmpty()) return refuse("done legs")
            }
            if (at > m.legs.size + 1) return refuse("leg $at out of range")
            if (legsIn.isEmpty()) return refuse("no legs")
        } else if (kind == "take" && legsIn.isEmpty()) return refuse("no legs")
        val g = e.gate
        var gain: Long? = null
        if (by == "engine" && kind in GATED) {
            if (g == null) return refuse("no gate")
            val le = liveEnd(s, g)
            val why = gate(g, how(s, g), le, legsIn.size - 1, changesNow(m, at))
            if (why != null) return refuse(why)
            gain = gainMin(le!!, g.newEnd)
        }
        val gainText = gain?.let { " · gain $it min" } ?: ""
        if (e.offer) {
            if (by != "engine") return refuse("offer by user")
            m.offer = ItinOffer(kind, m.version, to)
            return (listOf<Effect>(Effect.Offer(kind, m.version)) +
                onceLine(s, "edit|offer|$kind|$to|${m.version}", "ride edit · v${m.version} offer $kind → $to$gainText · by engine")) to found.toList()
        }
        val new: List<ItinLeg>
        val bump: Boolean
        when (kind) {
            "revert" -> {
                if (m.userLegs.isEmpty() || m.legs.none { it.by == "engine" }) return emptyList<Effect>() to found.toList()
                new = m.userLegs
                bump = true
            }
            "take" -> {
                new = legsIn.mapIndexed { i, l -> ItinLeg(i + 1, l.ride, l.line, l.to, "user") }
                val snapRides = if (m.key != null) m.snap?.rides?.map { it.trip } ?: emptyList() else emptyList()
                bump = !(m.legs.isEmpty() && snapRides.isNotEmpty() && snapRides == legsIn.map { it.ride })
            }
            else -> {
                new = m.legs.filter { it.no < at } + legsIn.mapIndexed { i, l -> ItinLeg(at + i, l.ride, l.line, l.to, by) }
                bump = true
            }
        }
        if (kind == "take") m.dest = e.dest ?: m.dest
        else if (e.dest != null && e.dest != m.dest) {
            if (by == "engine") found += Violation("INV-31", kind, "dest moved to ${e.dest}") else m.dest = e.dest
        }
        if (bump) m.version += 1
        m.legs = new
        m.plannedBy = new.map { it.by }
        if (by == "user") { m.userVersion = m.version; m.userLegs = new }
        m.offer = null
        // INV-29: the version-owned change memory and the trip end go; the host sends the new snapshots in the same pass
        s.change.last = null
        s.change.hold = null
        s.change.frame = null
        s.trip.frame = null
        val to2 = new.lastOrNull()?.to ?: to
        return listOf(Effect.Edit(kind, m.version, by), line("ride edit · v${m.version} $kind → $to2$gainText · by $by")) to found.toList()
    }

    /**
     * The `edit` event (TC.step): the edit, INV-32 on its effects (the memory as before on a refusal) and INV-31 on the
     * itinerary it left, each found one with a guard line once per (inv, key) after the edit's own lines.
     */
    fun step(s: State, e: EditIn): Pair<List<Effect>, List<Violation>> {
        val m = s.dock
        val prev = if (m.legs.isNotEmpty()) frame(m) else null
        val before = Saved(m.legs, m.userLegs, m.userVersion, m.dest, m.offer, m.version, m.plannedBy)
        val how = how(s, e.gate)
        val le = liveEnd(s, e.gate)
        val cn = changesNow(m, if (e.kind == "take") 1 else e.at)
        var (eff, found) = apply(s, e)
        val f32 = check32(e, eff, how, le, cn)
        if (f32.isNotEmpty()) {
            before.restore(m)
            eff = eff.filter { it !is Effect.Edit && it !is Effect.Offer }
            found = found + f32
        } else if (m.legs.isNotEmpty()) {
            val f31 = check31(prev, frame(m), e).filter { it !in found }
            if (f31.isNotEmpty()) {
                repair(prev, frame(m), f31).legs?.let { l -> m.legs = l; m.plannedBy = l.map { it.by } }
                found = found + f31
            }
        }
        val out = eff.toMutableList()
        for (v in found) out += guard(s, v)
        return out to found
    }

    private class Saved(val legs: List<ItinLeg>, val userLegs: List<ItinLeg>, val userVersion: Int, val dest: String?, val offer: ItinOffer?,
                        val version: Int, val plannedBy: List<String>) {
        fun restore(m: DockMemory) {
            m.legs = legs; m.userLegs = userLegs; m.userVersion = userVersion; m.dest = dest; m.offer = offer; m.version = version
            m.plannedBy = plannedBy
        }
    }

    /** INV-29 on a change snapshot: one of an older version than the itinerary's is dropped (null: it may be taken). */
    fun stale(m: DockMemory, c: ChangeIn): Violation? {
        val v = c.version ?: return null
        return if (v < m.version) Violation("INV-29", c.planned.key, "change of v$v at v${m.version}") else null
    }

    /** `frame.itinerary`: S5's version and plannedBy; the S7 members once legs are held. */
    fun frame(m: DockMemory): ItinFrame =
        if (m.legs.isEmpty()) ItinFrame(m.version, m.plannedBy)
        else ItinFrame(m.version, m.plannedBy, m.userVersion, m.dest, m.legs, meant(m), m.offer)

    // ---------------------------------------------------------------- invariants (pure)

    fun check29(f: ItinFrame?): List<Violation> {
        val o = f?.offer ?: return emptyList()
        return if (o.version != f.version) listOf(Violation("INV-29", o.kind, "offer of v${o.version} at v${f.version}")) else emptyList()
    }

    fun check30(f: ItinFrame?): List<Violation> {
        val legs = f?.legs ?: return emptyList()
        val meant = f.meant ?: emptyList()
        for (l in legs) if (l.by == "user") {
            val k = l.no - 1
            val mk = meant.getOrNull(k)
            if (mk != l.ride) return listOf(Violation("INV-30", "${l.no}", "meant ${mk ?: "none"}, leg ${l.no} by user is ${l.ride}"))
        }
        return emptyList()
    }

    fun check31(prev: ItinFrame?, f: ItinFrame?, e: EditIn): List<Violation> {
        if (f == null) return emptyList()
        val found = mutableListOf<Violation>()
        if (e.by == "engine" && f.dest != prev?.dest && prev != null && !prev.legs.isNullOrEmpty()) found += Violation("INV-31", e.kind, "dest moved to ${f.dest}")
        val legs = f.legs ?: emptyList()
        if (legs.map { it.no } != (1..legs.size).toList()) found += Violation("INV-31", e.kind, "legs numbered ${legs.joinToString(",") { "${it.no}" }}")
        else if (e.kind != "take" && e.kind != "revert" && prev != null && !prev.legs.isNullOrEmpty()) {
            if (legs.filter { it.no < e.at } != prev.legs.filter { it.no < e.at }) found += Violation("INV-31", e.kind, "a leg before ${e.at} changed")
        }
        return found
    }

    fun check32(e: EditIn, effects: List<Effect>, how: String?, liveEnd: Double?, changesNow: Int): List<Violation> {
        if (e.by != "engine" || e.kind !in GATED) return emptyList()
        if (effects.none { it is Effect.Edit || it is Effect.Offer }) return emptyList()
        val g = e.gate
        val why = if (g == null) "no gate" else gate(g, how ?: g.how, liveEnd ?: g.liveEnd, e.legs.size - 1, changesNow) ?: return emptyList()
        return listOf(Violation("INV-32", e.kind, why))
    }

    /** The release repairs of INV-29, 30 (meant from `userLegs`) and 31 on a frame (INV-32 drops the edit's effects). */
    fun repair(prev: ItinFrame?, f: ItinFrame, found: List<Violation>, userLegs: List<ItinLeg>? = null): ItinFrame {
        var x = f
        for (v in found) when (v.inv) {
            "INV-29" -> x = x.copy(offer = null)
            "INV-30" -> if (userLegs != null) x = x.copy(meant = userLegs.map { it.ride })
            "INV-31" -> x = when {
                v.detail.startsWith("dest moved") -> x.copy(dest = prev?.dest)
                v.detail.startsWith("legs numbered") -> x.copy(legs = x.legs?.mapIndexed { i, l -> l.copy(no = i + 1) })
                v.detail.startsWith("a leg before") -> {
                    val at = v.detail.split(" ")[3].toInt()
                    x.copy(legs = prev?.legs.orEmpty().filter { it.no < at } + x.legs.orEmpty().filter { it.no >= at })
                }
                else -> x
            }
        }
        return x
    }

    /** One guard line per (inv, key), as `ride guard · INV-xx <key> · <detail> · <words>`. */
    fun guard(s: State, v: Violation): List<Effect> =
        if (s.once.add("guard|${v.inv}|${v.key}")) listOf(line(Log.guard(v.inv, v.key.ifEmpty { "none" }, v.detail, REPAIR_WORDS[v.inv]!!)))
        else emptyList()

    /**
     * The tail of every step (after the S5 and S6 parts): `pre` (the edit's effects and violations, or a stale change's
     * guard) go first; INV-29 (an offer of another version) and INV-30 (a user leg whose meant differs) on the final
     * itinerary, the memory following the repair; then the memo again (last) when the repair moved it.
     */
    fun tail(s: State, e: Event, base: Step, pre: List<Effect>, preViol: List<Violation>): Step {
        val m = s.dock
        var frame = base.frame
        var eff = pre + base.effects
        val vs = preViol + base.violations
        val it = frame.itinerary
        val found = check29(it) + check30(it)
        if (found.isEmpty()) return Step(frame, eff, vs)
        if (found.any { v -> v.inv == "INV-29" }) m.offer = null
        for (v in found) eff = eff + guard(s, v)
        frame = frame.copy(itinerary = frame(m))
        if (frame.dock != null && e !is Event.Restore) {
            val mo = Keys.memo(m, s.once, s.ride.frame?.key)
            if (mo != m.memo) { m.memo = mo; eff = eff.filter { x -> x !is Effect.Memo } + Effect.Memo(mo) }
        }
        return Step(frame, eff, vs + found)
    }

    // ---------------------------------------------------------------- host rules (pure)

    /** A way the planner gave from where you are: its rides (trip id, the stop it is left at). */
    data class Way(val rides: List<Pair<String, String>>)

    /**
     * change-23: the first way whose first ride is the vehicle you are on and whose first ride's stop is among that
     * vehicle's calls ahead; null: no fix (never another ride's plan).
     */
    fun wrongBusFix(vehicle: String?, ways: List<Way>, callsAhead: Collection<String>): Int? {
        if (vehicle == null) return null
        return ways.indexOfFirst { w -> w.rides.firstOrNull()?.let { it.first == vehicle && it.second in callsAhead } == true }.takeIf { it >= 0 }
    }
}
