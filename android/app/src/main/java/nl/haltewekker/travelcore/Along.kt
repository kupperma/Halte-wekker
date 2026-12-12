package nl.haltewekker.travelcore

import kotlin.math.abs

/** S4: the vehicle's own GPS fix along its road (same origin as the calls' `alongM`), owned by the trip it is of. */
data class AnchorIn(val owner: String, val alongM: Double?, val asOf: Double?)

/**
 * S4: one row of the vehicle's stops (SPEC 4.10): its call `index`, the public stop, `state` passed | next | ahead |
 * yours, `at` (whole seconds, absolute: a night bus's rows run on past midnight) and `m` its metres along the road.
 */
data class RowFrame(val index: Int, val name: String, val key: String, val lat: Double?, val lon: Double?, val state: String, val at: Long?, val m: Long?)

/** S4: where the vehicle is: its key (the rows belong to it), `by` you | vehicle | time, `m` its metres, the passed index, metres moved. */
data class AlongFrame(val key: String, val by: String, val m: Long?, val passed: Int?, val moved: Long?)

/**
 * S4: the passed index kept per vehicle key (INV-19: it never decreases within a key; a new key starts afresh, ride-10)
 * and whether a place (you or vehicle metres) was ever known for the key ([Along.keepPassed]).
 */
class AlongMemory {
    var key: String? = null
    var passed: Int? = null
    var placed = false
}

/** S4: a km-to-go reading: time, metres, `road` or `straight`. */
data class Reading(val t: Double, val x: Double, val by: String)

/**
 * TCAlong (SPEC 4.10, S4; iOS `TC.Along`): where the vehicle is, the rows of its stops, the next stop, one metres series
 * (INV-20) and the lateness observed against an early live (INV-21). Pure. Vectors: docs/travel/tc-along-vectors.json;
 * the reference that wrote them is navrebuild's ref_core_s4.py.
 */
object Along {
    const val PASS_M = 50.0
    const val PASS_S = 30.0
    const val BOARD_MOVED = 200.0
    const val ANCHOR_FRESH = 90.0
    const val ANCHOR_SKEW = 60.0
    const val FIX_ACC = 100.0
    const val FIX_AGE = 60.0
    const val BUS_MAX = 31.0
    const val TRAIN_MAX = 70.0
    const val JUMP_M = 500.0
    const val JUMP_S = 10.0
    /** S4 decision (F3): metres may not go back (remaining up) more than this within [BACK_S]. */
    const val BACK_M = 150.0
    const val BACK_S = 60.0
    const val LATE_OVER = 120.0
    const val LIVE_AGREE = 60.0
    /** Straight metres are not shown within this many seconds of road metres shown (ride-12). */
    const val HOLD_METRES = 60.0
    /** S4 fix: two readings under this many seconds apart are too close for a speed (the jump and back rules still hold). */
    const val MIN_DT = 1.0
    val YOU_HOW = setOf("gps", "live", "hand")

    const val PASSED = "passed"
    const val NEXT = "next"
    const val AHEAD = "ahead"
    const val YOURS = "yours"

    private fun fin(x: Double?): Double? = x?.takeIf { it.isFinite() }

    /**
     * The vehicle's metres along its road and their source: "you" (calls yes, how gps/live/hand, your road metres on
     * the vehicle's road, the target call's metres, a fix acc ≤ 100 and age ≤ 60, both known), else "vehicle" (its own
     * anchor ≤ 90 s old, at most 60 s ahead), else "time" (no metres).
     */
    fun vehicleAlong(i: RideIn, vKey: String, own: List<CallIn>, to: ToFrame, t: Double): Pair<Double?, String> {
        val v = i.vehicle
        val roadOk = i.roadOwner == null || i.roadOwner == vKey
        val along = if (roadOk) fin(i.alongM) else null
        val acc = fin(i.fixAcc)
        val age = fin(i.fixAge)
        val ti = to.index
        if (to.calls == Calls.YES && ti != null && v != null && v.how in YOU_HOW && along != null && acc != null && acc <= FIX_ACC &&
            age != null && age <= FIX_AGE) {
            val m = fin(own.getOrNull(ti)?.alongM)
            if (m != null) return (m - along) to "you"
        }
        val a = i.anchor
        val am = fin(a?.alongM)
        val asOf = fin(a?.asOf)
        if (a != null && a.owner == vKey && am != null && asOf != null && t - asOf >= -ANCHOR_SKEW && t - asOf <= ANCHOR_FRESH) return am to "vehicle"
        return null to "time"
    }

    /** States by the passed index: yours, passed (index ≤ p), the first other next, the rest ahead. */
    fun stateRows(rows: List<RowFrame>, p: Int?, yours: Int?): List<RowFrame> {
        var seen = false
        return rows.map { x ->
            val st = when {
                yours != null && x.index == yours -> YOURS
                p != null && x.index <= p -> PASSED
                !seen -> { seen = true; NEXT }
                else -> AHEAD
            }
            x.copy(state = st)
        }
    }

    /** A running maximum (unknown skipped), then yours takes `yat` and every row before it is capped at `yat`. */
    fun evenTimes(rows: List<RowFrame>, yours: Int?, yat: Long?): List<RowFrame> {
        var hi: Long? = null
        val up = rows.map { x ->
            val a = x.at ?: return@map x
            val b = if (hi != null && a < hi!!) hi!! else a
            hi = b
            x.copy(at = b)
        }
        return up.map { y ->
            when {
                yours != null && y.index == yours -> y.copy(at = yat)
                yat != null && y.at != null && y.at > yat -> y.copy(at = yat)
                else -> y
            }
        }
    }

    fun nextOf(rows: List<RowFrame>): NextStopFrame? = rows.firstOrNull { it.state == NEXT }?.let { NextStopFrame(it.name, it.at) }

    /**
     * The rows and where the vehicle is, or null without the vehicle's own calls. From the board call to your stop (calls
     * yes) or the last call of the (cut) list; the passed index kept per vehicle key in `mem`.
     */
    fun rows(mem: AlongMemory, i: RideIn, vKey: String, own: List<CallIn>?, board: Int, to: ToFrame, arrival: TimeView?, t: Double): Pair<List<RowFrame>, AlongFrame>? {
        if (own == null) return null
        val calling = to.calls == Calls.YES
        val n = (if (calling) to.index else own.size - 1) ?: return null
        if (n < board || board < 0 || board >= own.size) return null
        val d = arrival?.delayMin ?: 0
        val live = i.calls?.live == true
        val idx = (board..n).toList()
        val base = HashMap<Int, Double?>()
        val ms = HashMap<Int, Double?>()
        for (k in idx) {
            val c = own[k]
            val s = fin(c.sched) ?: fin(c.arr)
            base[k] = when {
                live && fin(c.arr) != null -> c.arr
                s != null -> s + 60.0 * d
                else -> null
            }
            ms[k] = fin(c.alongM)
        }
        val (va, by) = vehicleAlong(i, vKey, own, to, t)
        var p: Int? = if (va != null) idx.filter { k -> ms[k]?.let { it < va - PASS_M } == true }.maxOrNull()
        else idx.filter { k -> base[k]?.let { it < t - PASS_S } == true }.maxOrNull()
        val mb = ms[board]
        val s0 = fin(i.startStraightM)
        val s1 = fin(i.straightM)
        val moved = if (va != null && mb != null) va - mb else if (s0 != null && s1 != null) s0 - s1 else null
        val boardP = if (moved != null && moved > BOARD_MOVED) board else null
        if (boardP != null) p = maxOf(p ?: boardP, boardP)
        if (mem.key != vKey) {
            mem.key = vKey
            mem.passed = null
            mem.placed = false
        }
        mem.passed?.let { kept -> p = maxOf(p ?: kept, kept) }
        if (va != null) mem.placed = true
        keepPassed(mem, p, by, boardP)
        val yours = if (calling) to.index else null
        var rows = idx.map { k ->
            val c = own[k]
            RowFrame(k, c.name, c.key, c.lat, c.lon, AHEAD, if (k == yours) null else base[k]?.let(Num::round), ms[k]?.let(Num::round))
        }
        val yat = if (calling) arrival?.at else null
        rows = stateRows(evenTimes(rows, yours, yat), p, yours)
        return rows to AlongFrame(vKey, by, va?.let(Num::round), p, moved?.let(Num::round))
    }

    /**
     * S4 fix: the kept passed index after a step whose rows show `p` (`by` you | vehicle | time; `boardP` the board index
     * when moved > 200 m, else null). A place pass, the board rule and a time pass while no place was ever known for the
     * key are kept; once a place was known, a time pass is shown but not kept, so the place undoes it when it comes back
     * (a late bus standing with no fix is not moved past its next stop for good). INV-19 compares with this index.
     */
    fun keepPassed(mem: AlongMemory, p: Int?, by: String, boardP: Int?) {
        if (by != "time" || !mem.placed) mem.passed = p
        else if (boardP != null) mem.passed = maxOf(mem.passed ?: boardP, boardP)
    }

    /** S4 fix: when the reading's fix was taken: `t - fixAge` (fixAge known and > 0), else `t`. */
    fun fixTime(fixAge: Double?, t: Double): Double {
        val a = fin(fixAge)
        return if (a != null && a > 0) t - a else t
    }

    // ------------------------------------------------------------------ metres (INV-20)

    /**
     * Null when the reading may follow `prev`, else the detail ("+356 m in 2 s"; + is remaining up). Times are fix times
     * ([fixTime]); a reading of the same fix (dt ≤ 0) is never judged; the speed cap needs dt ≥ [MIN_DT].
     */
    fun implausible(prevT: Double, prevM: Double, t: Double, m: Double, isTrain: Boolean): String? {
        val dt = t - prevT
        if (dt <= 0) return null
        val dm = m - prevM
        val cap = if (isTrain) TRAIN_MAX else BUS_MAX
        val back = dm > BACK_M && dt < BACK_S
        val fast = dt >= MIN_DT && abs(dm) / dt > cap
        if (fast || (-dm > JUMP_M && dt < JUMP_S) || back) {
            return "${if (dm >= 0) "+" else "-"}${Num.round(abs(dm))} m in ${Num.round(dt)} s"
        }
        return null
    }

    /**
     * A km-to-go reading is shown unless straight while road metres were shown in the last 60 s, or a spike: implausible
     * against both the previous reading and the last shown of its kind.
     */
    fun metresOk(reading: Reading?, shown: Reading?, cur: Reading, isTrain: Boolean): Boolean {
        if (cur.by == "straight" && shown != null && shown.by == "road" && cur.t - shown.t <= HOLD_METRES) return false
        val prev = listOfNotNull(reading, shown).filter { it.by == cur.by }
        if (prev.isEmpty()) return true
        return prev.any { implausible(it.t, it.x, cur.t, cur.x, isTrain) == null }
    }

    /** INV-21's words: "live says <the live time, HH:MM in the ride's zone>, running later". */
    fun beatenWords(at: Long, tz: Int): String = "live says ${Num.hhmm(at.toDouble(), tz)}, running later"

    // ------------------------------------------------------------------ TCInv (S4): INV-19, INV-20, INV-21

    data class Sample(val t: Double, val m: Double, val by: String = "road")

    /** INV-19's repair: the rows rebuilt from themselves; a foreign key's rows, along and next stop removed. */
    fun rebuild(r: RideFrame, prevKey: String?, prevPassed: Int?): RideFrame {
        val al = r.along ?: return r
        val rows = r.stops ?: return r
        if (al.key != r.vehicle.key) return r.copy(stops = null, along = null, nextStop = null)
        var p = al.passed
        if (prevKey == al.key && prevPassed != null) p = maxOf(p ?: prevPassed, prevPassed)
        val am = al.m
        if (am != null) rows.filter { it.m != null && it.m < am - PASS_M }.maxOfOrNull { it.index }?.let { b -> p = maxOf(p ?: b, b) }
        val b = r.boardIndex
        val mv = al.moved
        if (b != null && mv != null && mv > BOARD_MOVED) p = maxOf(p ?: b, b)
        val yours = if (r.to.calls == Calls.YES) r.to.index else null
        val yat = yours?.let { y -> rows.firstOrNull { it.index == y }?.at }
        val out = stateRows(evenTimes(rows, yours, yat), p, yours)
        return r.copy(stops = out, along = al.copy(passed = p), nextStop = nextOf(out))
    }

    /** The first INV-19 detail, or null. */
    fun inv19(r: RideFrame, prevKey: String?, prevPassed: Int?): String? {
        val al = r.along ?: return null
        val rows = r.stops ?: return null
        val vk = r.vehicle.key
        if (al.key != vk) return "rows of ${Log.short(al.key)}"
        val p = al.passed
        if (prevKey == vk && prevPassed != null && (p == null || p < prevPassed)) return "passed ${p?.toString() ?: "none"} < $prevPassed"
        val am = al.m
        if (am != null) rows.firstOrNull { (it.state == NEXT || it.state == AHEAD) && it.m != null && it.m < am - PASS_M }?.let { return "${it.name} behind the vehicle" }
        val mv = al.moved
        if (mv != null && mv > BOARD_MOVED) rows.firstOrNull { it.index == r.boardIndex && it.state == NEXT }?.let { return "${it.name} next after $mv m" }
        var hi: Long? = null
        for (x in rows) {
            val a = x.at ?: continue
            val h = hi
            if (h != null && a < h) return "${x.name} at $a before $h"
            hi = a
        }
        val want = nextOf(rows)
        val have = r.nextStop
        if (want != have) return "next ${want?.name ?: "none"}, not ${have?.name ?: "none"}"
        return null
    }

    /** INV-20's repair over a series: the samples kept and the details of the dropped ones. */
    fun keptSamples(samples: List<Sample>, isTrain: Boolean): Pair<List<Sample>, List<String>> {
        val kept = mutableListOf<Sample>()
        val det = mutableListOf<String>()
        for (s in samples) {
            if (s.by != "road") { det += "${Num.round(s.t)} ${s.by}"; continue }
            val k = kept.lastOrNull()
            val bad = k?.let { implausible(it.t, it.m, s.t, s.m, isTrain) }
            if (bad != null) { det += "${Num.round(s.t)} $bad"; continue }
            kept += s
        }
        return kept to det
    }

    fun inv21Holds(a: TimeView?, cross: List<Double>): Boolean {
        val s = a?.scheduled ?: return false
        if (a.source != Source.LIVE || cross.size < 2) return false
        return minOf(cross[cross.size - 2], cross[cross.size - 1]) >= a.at - s + LATE_OVER
    }

    /** INV-21's repair: source late at scheduled + lateness, the words, your row's time. */
    fun inv21Fix(r: RideFrame, lateness: Double): RideFrame {
        val a = r.arrival ?: return r
        val s = a.scheduled ?: return r
        val at = Num.round(s + lateness)
        val d = Time.delayMin(at.toDouble(), s.toDouble())
        val x = r.copy(words = beatenWords(a.at, r.tz),
            arrival = TimeView(at, s, Source.LATE, null, null, null, false, false, d, Time.label(Source.LATE, d)))
        return if (x.stops.isNullOrEmpty()) x else refreshYours(x)
    }

    private fun refreshYours(x: RideFrame): RideFrame {
        val yours = if (x.to.calls == Calls.YES) x.to.index else null
        val a = x.arrival
        if (yours == null || a == null) return x
        val rows = evenTimes(x.stops!!, yours, a.at)
        return x.copy(stops = rows, nextStop = nextOf(rows))
    }

    /** What the S4 repairs left: the frame, the samples, the violations (INV-19, INV-20, INV-21 in that order). */
    data class Checked(val ride: RideFrame, val samples: List<Sample>, val violations: List<Violation>)

    /**
     * INV-19, 20, 21 on the step's ride frame (after the S1c ones). `prevKey`/`prevPassed` the kept passed index before
     * the step; `samples` the Trust's series; `cross` the lateness (s) at the last two stops passed; `lateness` INV-21's
     * repair value (null: the last of `cross`).
     */
    fun check(r: RideFrame, prevKey: String?, prevPassed: Int?, samples: List<Sample>, isTrain: Boolean, cross: List<Double>, lateness: Double? = null): Checked {
        val found = mutableListOf<Violation>()
        inv19(r, prevKey, prevPassed)?.let { found += Violation("INV-19", r.key, it) }
        val (kept, det) = keptSamples(samples, isTrain)
        if (det.isNotEmpty()) found += Violation("INV-20", r.key, det.first())
        if (inv21Holds(r.arrival, cross)) {
            val a = r.arrival!!
            val d = a.delayMin ?: 0
            found += Violation("INV-21", r.key, "live ${if (d >= 0) "+" else "-"}${abs(d)} min, passed ${Num.round(minOf(cross[cross.size - 2], cross.last()))} s late")
        }
        var x = r
        for (v in found) x = when (v.inv) {
            "INV-19" -> rebuild(x, prevKey, prevPassed)
            "INV-21" -> inv21Fix(x, lateness ?: cross.last())
            else -> x
        }
        return Checked(x, if (det.isEmpty()) samples else kept, found)
    }

    // ------------------------------------------------------------------ TCProject (S4): the Live Activity's stop marks

    /**
     * iOS `TripManager.stopMarks` over the rows: with your stop known and 3 or more rows, the rows between the first and
     * yours; a train up to 6 (evenly), a bus where the town changes or a station is (at most 4); each at its fraction of
     * the leg by time, by road metres when all three have them; 3 decimals.
     */
    fun activity(f: RideFrame): List<Double> {
        val rows = f.stops ?: return emptyList()
        if (f.to.calls != Calls.YES || rows.size < 3) return emptyList()
        val mid = rows.subList(1, rows.size - 1)
        val pick: List<RowFrame> = if (f.vehicle.kind == "train") {
            if (mid.size <= 6) mid else (0 until 6).map { k -> mid[k * (mid.size - 1) / 5] }
        } else {
            fun town(n: String) = n.split(",")[0].trim()
            var last = town(rows[0].name)
            val out = mutableListOf<RowFrame>()
            for (s in mid) {
                val tn = town(s.name)
                if (tn != last || "station" in s.name.lowercase()) { out += s; last = tn }
            }
            out.take(4)
        }
        val a = rows.first()
        val b = rows.last()
        return pick.mapIndexed { k, s ->
            var fr = (k + 1) / (pick.size + 1).toDouble()
            if (a.at != null && b.at != null && s.at != null && b.at > a.at) fr = ((s.at - a.at).toDouble() / (b.at - a.at)).coerceIn(0.0, 1.0)
            if (a.m != null && b.m != null && s.m != null && b.m > a.m) fr = ((s.m - a.m).toDouble() / (b.m - a.m)).coerceIn(0.0, 1.0)
            Num.round(fr * 1000) / 1000.0
        }
    }
}
