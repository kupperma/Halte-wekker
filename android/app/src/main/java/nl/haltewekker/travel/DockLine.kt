package nl.haltewekker.travel

import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min

/**
 * (0.21.0, iOS 0.54.0 `DockLine`, D6 "Line with countdown ring") The trip dock while you wait: a countdown ring, two
 * lines of words, the trip as one proportional line (the walk dotted, each ride a chip as wide as it is long, a small
 * gap at a change, a tick where you arrive), the walker on the walk, and one primary button that says the next step.
 * Only the dock's looks: what it watches and when the ride starts stay `TripDock`'s, `BoardAsk`'s and `WaitStore`'s.
 * Plain values (tested; docs/dock-line-vectors.json, the same as iOS). Times in seconds since 1970, sizes in dp.
 */
object DockLine {
    data class Ride(val departure: Double, val arrival: Double, val label: String, val isTrain: Boolean)

    enum class Kind(val key: String) { WALK("walk"), RIDE("ride"), WALK_END("walkEnd");
        companion object { fun of(k: String) = values().first { it.key == k } } }

    data class Part(val kind: Kind, val x: Double, val w: Double, val start: Double, val ride: Int? = null) {
        val end: Double get() = x + w
    }

    const val GAP = 4.0
    const val TICK = 3.0
    const val MIN_WALK = 44.0
    const val MIN_CHIP = 8.0
    const val MIN_WALK_SECONDS = 60.0

    /** The parts across `width`: the walk to the first stop (when there is one), each ride, the walk at the end (when
     *  there is one), a gap between each and before the tick; each as wide as it is long, never under its shortest. */
    fun parts(width: Double, leave: Double, rides: List<Ride>, end: Double): List<Part> {
        if (rides.isEmpty() || width <= 0) return emptyList()
        data class K(val kind: Kind, val secs: Double, val start: Double, val ride: Int?)
        val ks = mutableListOf<K>()
        val walk = rides.first().departure - leave
        if (walk >= MIN_WALK_SECONDS) ks.add(K(Kind.WALK, walk, leave, null))
        rides.forEachIndexed { k, r -> ks.add(K(Kind.RIDE, max(0.0, r.arrival - r.departure), r.departure, k)) }
        val after = end - rides.last().arrival
        if (after >= MIN_WALK_SECONDS) ks.add(K(Kind.WALK_END, after, rides.last().arrival, null))
        val avail = max(0.0, width - TICK - GAP * ks.size)
        val ws = share(avail, ks.map { it.secs }, ks.map { if (it.kind == Kind.WALK) MIN_WALK else MIN_CHIP })
        var x = 0.0
        return ks.mapIndexed { i, k -> Part(k.kind, x, ws[i], k.start, k.ride).also { x += ws[i] + GAP } }
    }

    /** `total` shared by `seconds`, none under its `least` (those get their least; the others share the rest). */
    fun share(total: Double, seconds: List<Double>, least: List<Double>): List<Double> {
        val fixed = mutableSetOf<Int>()
        while (true) {
            val left = total - fixed.sumOf { least[it] }
            val open = seconds.indices.filter { it !in fixed }
            val sum = open.sumOf { seconds[it] }
            val w = least.toMutableList()
            for (i in open) w[i] = if (sum > 0) max(0.0, left) * seconds[i] / sum else max(0.0, left) / open.size
            val under = open.filter { w[it] < least[it] }
            if (under.isEmpty() || open.size == under.size) {
                for (i in under) w[i] = least[i]
                return w
            }
            fixed.addAll(under)
        }
    }

    const val CHIP_PAD = 4.0
    fun chipLabelShows(chipWidth: Double, labelWidth: Double): Boolean = labelWidth + 2 * CHIP_PAD <= chipWidth
    fun chipLabelX(p: Part, labelWidth: Double): Double = p.x + (p.w - labelWidth) / 2

    const val LABEL_GAP = 4.0
    data class Label(val text: String, val x: Double, val w: Double) { val end: Double get() = x + w }
    data class Times(val labels: List<Label>, val fits: Boolean)

    /** The times under the line: each ride's departure centred under its chip's start (moved left, still under it, to
     *  keep clear of the next), the arrival at the right edge. `fits`: none touch (else the dock lists them). */
    fun times(parts: List<Part>, width: Double, texts: List<String>, widths: List<Double>, arrive: String, arriveWidth: Double): Times {
        val rides = parts.filter { it.kind == Kind.RIDE }
        val out = mutableListOf<Label>()
        for ((k, p) in rides.withIndex()) {
            if (k >= texts.size || k >= widths.size) break
            val w = widths[k]
            out.add(Label(texts[k], min(max(0.0, p.x - w / 2), max(0.0, width - w)), w))
        }
        out.add(Label(arrive, max(0.0, width - arriveWidth), arriveWidth))
        for (k in out.size - 2 downTo 0) {
            val p = rides[k]
            val w = out[k].w
            val x = min(out[k].x, out[k + 1].x - LABEL_GAP - w)
            out[k] = out[k].copy(x = maxOf(x, p.x - w, 0.0))
        }
        var fits = true
        for (k in 1 until out.size) if (out[k].x < out[k - 1].end + LABEL_GAP) fits = false
        return Times(out, fits)
    }

    const val WALKER = 14.0

    fun walked(now: Double, leave: Double, departure: Double): Double =
        if (departure <= leave) 1.0 else min(1.0, max(0.0, (now - leave) / (departure - leave)))

    /** The walker's centre on the walk, as far along as the walk has gone, kept inside it (never on a chip). Null: no walk. */
    fun walkerX(parts: List<Part>, now: Double, leave: Double, departure: Double): Double? {
        val w = parts.firstOrNull { it.kind == Kind.WALK } ?: return null
        return clamp(w.x + walked(now, leave, departure) * w.w, w.x + WALKER, w.end - WALKER)
    }

    data class You(val x: Double, val shows: Boolean)

    /** "you" under the walker, kept inside the walk as the walker is; hidden once too close to the first ride's time. */
    fun you(walkerX: Double, width: Double, walk: Part, first: Label?): You {
        val c = clamp(walkerX, walk.x + width / 2, walk.end - width / 2)
        val x = c - width / 2
        return You(x, first?.let { x + width + LABEL_GAP <= it.x } ?: true)
    }

    fun clamp(v: Double, lo: Double, hi: Double): Double = if (hi < lo) (lo + hi) / 2 else min(max(v, lo), hi)

    const val RING_FULL = 30

    fun minutes(target: Double, now: Double): Int {
        val s = target - now
        return if (s <= 30) 0 else ceil(s / 60).toInt()
    }

    fun ringTarget(state: TripDock.State, leave: Double, departure: Double): Double =
        if (state == TripDock.State.AT_STOP || state == TripDock.State.BOARDING) departure else leave

    fun progress(m: Int): Double = min(max(0, m), RING_FULL).toDouble() / RING_FULL

    enum class Tone(val key: String) { QUIET("quiet"), SOON("soon"), NOW("now") }
    fun tone(m: Int): Tone = if (m <= 5) Tone.NOW else if (m <= 10) Tone.SOON else Tone.QUIET

    fun ringText(m: Int): Pair<String, String> {
        val v = max(0, m)
        return if (v < 60) "$v" to "min" else "${v / 60}:${"%02d".format(v % 60)}" to "h"
    }

    enum class Primary(val key: String) { WALK("walk"), BOARD("board"), PICK("pick"), ON_IT("onIt"), TAKE_NEXT("takeNext"), WATCH_AGAIN("watchAgain"), NONE("none") }

    fun primary(state: TripDock.State, ask: BoardAsk.Prompt, canWalk: Boolean, hasNext: Boolean, planned: Boolean): Primary {
        if (planned) return Primary.NONE
        if (ask == BoardAsk.Prompt.CONFIRM) return Primary.BOARD
        if (ask == BoardAsk.Prompt.PICK) return Primary.PICK
        return when (state) {
            TripDock.State.PICKED, TripDock.State.WATCHING, TripDock.State.LEAVE_SOON -> if (canWalk) Primary.WALK else Primary.ON_IT
            TripDock.State.AT_STOP, TripDock.State.BOARDING -> Primary.ON_IT
            TripDock.State.GONE -> if (hasNext) Primary.TAKE_NEXT else Primary.NONE
            TripDock.State.ENDED -> Primary.WATCH_AGAIN
            else -> Primary.NONE
        }
    }

    fun name(line: String, isTrain: Boolean): String = if (isTrain) when (line) {
        "IC" -> "Intercity"; "SPR" -> "Sprinter"; "" -> "Train"; else -> "Train $line"
    } else if (line.isEmpty()) "Bus" else "Bus $line"

    fun title(line: String, isTrain: Boolean, time: String): String = "${name(line, isTrain)} at $time"

    fun arriveWord(home: Boolean, place: String): String = if (home || place.isEmpty()) "home" else place

    fun sub(state: TripDock.State, leave: String, stop: String, arrive: String, time: String): String {
        val end = "$arrive $time"
        return when (state) {
            TripDock.State.AT_STOP -> "At $stop · $end"
            TripDock.State.BOARDING -> "Checking you’re on it · $end"
            else -> "$leave · $end"
        }
    }

    fun ringSpoken(m: Int, atStop: Boolean): String {
        val unit = if (m == 1) "minute" else "minutes"
        return if (atStop) { if (m <= 0) "Leaves now" else "Leaves in $m $unit" } else { if (m <= 0) "Leave now" else "Leave in $m $unit" }
    }

    fun spoken(walk: Int, stop: String, rides: List<Pair<String, Boolean>>, firstTime: String, arrive: String, arriveTime: String): String {
        val parts = mutableListOf<String>()
        if (walk > 0) parts.add("Walk $walk ${if (walk == 1) "minute" else "minutes"} to $stop")
        rides.forEachIndexed { k, (line, train) -> val n = spokenName(line, train); parts.add(if (k == 0) "$n at $firstTime" else n) }
        parts.add("$arrive $arriveTime")
        val s = parts.joinToString(", ")
        return s.take(1).uppercase() + s.drop(1)
    }

    fun spokenName(line: String, isTrain: Boolean): String = if (isTrain) when (line) {
        "IC" -> "intercity"; "SPR" -> "sprinter"; "" -> "train"; else -> "train $line"
    } else if (line.isEmpty()) "bus" else "bus $line"
}
