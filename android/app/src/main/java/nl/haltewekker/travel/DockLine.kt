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
    /** (0.21.1, iOS 0.54.1) The first walk is never under this share of the line (the walker visibly moves on it); the
     *  walk at the end never over this share (the rides keep the room, the tick stays clearly the end). */
    const val WALK_SHARE = 0.2
    const val WALK_END_SHARE = 0.12

    /** The parts across `width`: the walk to the first stop (when there is one), each ride, the walk at the end (when
     *  there is one), a gap between each and before the tick; each as wide as it is long, never under its shortest.
     *  (0.21.1) The first walk at least `WALK_SHARE` of the line, the walk at the end at most `WALK_END_SHARE`. */
    fun parts(width: Double, leave: Double, rides: List<Ride>, end: Double): List<Part> {
        if (rides.isEmpty() || width <= 0) return emptyList()
        data class K(val kind: Kind, val secs: Double, val start: Double, val ride: Int?)
        val ks = mutableListOf<K>()
        val walk = rides.first().departure - leave
        // (0.21.11, iOS 0.54.9) the first walk always drawn, even 0 minutes: the walker has somewhere to wait
        ks.add(K(Kind.WALK, max(0.0, walk), leave, null))
        rides.forEachIndexed { k, r -> ks.add(K(Kind.RIDE, max(0.0, r.arrival - r.departure), r.departure, k)) }
        val after = end - rides.last().arrival
        if (after >= MIN_WALK_SECONDS) ks.add(K(Kind.WALK_END, after, rides.last().arrival, null))
        val avail = max(0.0, width - TICK - GAP * ks.size)
        val walkLeast = max(MIN_WALK, WALK_SHARE * width)
        val ws = share(avail, ks.map { it.secs }, ks.map { if (it.kind == Kind.WALK) walkLeast else MIN_CHIP },
            ks.map { if (it.kind == Kind.WALK_END) max(MIN_CHIP, WALK_END_SHARE * width) else Double.POSITIVE_INFINITY })
        var x = 0.0
        return ks.mapIndexed { i, k -> Part(k.kind, x, ws[i], k.start, k.ride).also { x += ws[i] + GAP } }
    }

    /** `total` shared by `seconds`, none under its `least` nor over its `most` (those get their bound; the others share
     *  the rest). Over first, then under; what's left once every part is bound goes to the unbounded ones. */
    fun share(total: Double, seconds: List<Double>, least: List<Double>, most: List<Double>? = null): List<Double> {
        val top = most ?: least.map { Double.POSITIVE_INFINITY }
        val bound = mutableMapOf<Int, Double>()
        while (true) {
            val left = max(0.0, total - bound.values.sum())
            val open = seconds.indices.filter { it !in bound }
            val sum = open.sumOf { seconds[it] }
            val w = seconds.indices.map { bound[it] ?: 0.0 }.toMutableList()
            for (i in open) w[i] = if (sum > 0) left * seconds[i] / sum else left / open.size
            val over = open.filter { w[it] > top[it] }
            val under = open.filter { w[it] < least[it] }
            if (open.isEmpty()) return spread(w, total, seconds, top)
            if (over.isNotEmpty()) { for (i in over) bound[i] = top[i]; continue }
            if (under.isEmpty()) return w
            if (open.size == under.size) { for (i in under) w[i] = least[i]; return w }
            for (i in under) bound[i] = least[i]
        }
    }

    private fun spread(w: MutableList<Double>, total: Double, seconds: List<Double>, top: List<Double>): List<Double> {
        val extra = total - w.sum()
        val free = w.indices.filter { top[it] == Double.POSITIVE_INFINITY }
        if (extra <= 0 || free.isEmpty()) return w
        val sum = free.sumOf { seconds[it] }
        for (i in free) w[i] += if (sum > 0) extra * seconds[i] / sum else extra / free.size
        return w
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
    /** (0.21.1) A position older than this isn't used (the clock places the walker instead). */
    const val FRESH_FIX = 120.0
    /** A start closer to the stop than this says nothing about the walk (the clock places the walker). */
    const val MIN_START_METRES = 30.0
    /** Before the leave time you count as walking once you are this much (and this far) closer to the stop. */
    const val EARLY_SHARE = 0.1
    const val EARLY_METRES = 40.0

    /** How much of the walk has gone by the clock (0…1). */
    fun walked(now: Double, leave: Double, departure: Double): Double =
        if (departure <= leave) 1.0 else min(1.0, max(0.0, (now - leave) / (departure - leave)))

    /** (0.21.1) Where the walker is: `walked` (0…1), `ready` (before the leave time, still at the start: the gentle idle),
     *  `byPlace` (from your position, not the clock). */
    data class Walk(val walked: Double, val ready: Boolean, val byPlace: Boolean, val waiting: Boolean = false)

    /** (0.21.11, iOS 0.54.9) Within this of the stop you board at, you are there (the walk is done, whatever the clock says). */
    const val AT_STOP_METRES = 60.0
    /** A walk of 0 minutes counts as there, unless a fresh position says you are farther than this from the stop. */
    const val AWAY_METRES = 120.0

    /** (0.21.11, iOS 0.54.9) Field, 7 Dec (Veghel, Busstation, a minute before the 305): the walker sat at the start and
     *  the button said "Walk to …". At the stop you board at: a fresh position within `AT_STOP_METRES`, or no walk to it
     *  (`walkSeconds` under `MIN_WALK_SECONDS`) and no fresh position over `AWAY_METRES` away. */
    fun atBoardingStop(walkSeconds: Double, metres: Double?, fixAge: Double?): Boolean {
        val fresh = if ((fixAge ?: 0.0) <= FRESH_FIX) metres else null
        if (fresh != null && fresh <= AT_STOP_METRES) return true
        if (walkSeconds >= MIN_WALK_SECONDS) return false
        return fresh?.let { it <= AWAY_METRES } ?: true
    }

    /** (0.21.1, iOS 0.54.1) The walk so far: with a fresh position and a start (`walkStart`), the share of the distance to
     *  the stop already covered; without one, the clock. Before the leave time it sits at the start (`ready`), unless
     *  you have clearly set off already. */
    fun walk(now: Double, leave: Double, departure: Double, start: Double?, metres: Double?, fixAge: Double?): Walk {
        // (0.21.11) at the stop you board at: the end of the walk, waiting
        if (atBoardingStop(departure - leave, metres, fixAge)) return Walk(1.0, false, metres != null && (fixAge ?: 0.0) <= FRESH_FIX, true)
        if (departure <= leave) return Walk(1.0, false, false)
        var place: Double? = null
        var covered = 0.0
        if (start != null && metres != null && start >= MIN_START_METRES && (fixAge ?: 0.0) <= FRESH_FIX) {
            covered = start - metres
            place = min(1.0, max(0.0, covered / start))
        }
        if (now < leave) {
            if (place != null && place >= EARLY_SHARE && covered >= EARLY_METRES) return Walk(place, false, true)
            return Walk(0.0, true, place != null)
        }
        if (place != null) return Walk(place, false, true)
        return Walk(walked(now, leave, departure), false, false)
    }

    /** (0.21.1) How far from the stop the walk started: the farthest seen. Seen first only once the walk is under way
     *  (`timeWalked`, the clock's share), it's worked back from there, as if the clock was right. */
    fun walkStart(previous: Double?, metres: Double?, timeWalked: Double): Double? {
        if (metres == null) return previous
        if (previous == null) return metres / max(0.1, 1 - min(1.0, max(0.0, timeWalked)))
        return max(previous, metres)
    }

    /** The walker's centre on the walk, `walked` along it, kept inside it (never on a chip). Null: no walk. */
    fun walkerX(parts: List<Part>, walked: Double): Double? {
        val w = parts.firstOrNull { it.kind == Kind.WALK } ?: return null
        return clamp(w.x + walked * w.w, w.x + WALKER, w.end - WALKER)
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
        // (0.21.20, iOS 0.54.18, field: "5:41" over "h" ran into the ring's stroke) an hour or more: "1 h 05", no word
        val v = max(0, m)
        return if (v < 60) "$v" to "min" else "${v / 60} h ${"%02d".format(v % 60)}" to ""
    }

    /** (0.21.20) Over this many minutes to go the ring doesn't count down: it says when ("05:39", "leave at"), grey, empty. */
    const val RING_FAR = 180

    /** What the ring says: the word over the number (null: none), the number, the word under it; `far`: the time itself. */
    data class Face(val top: String?, val number: String, val unit: String, val far: Boolean)

    fun face(m: Int, atStop: Boolean, time: String): Face {
        if (m > RING_FAR) return Face(null, time, if (atStop) "leaves at" else "leave at", true)
        val (n, u) = ringText(m)
        return Face(if (atStop) "leaves in" else "leave in", n, u, false)
    }

    /** How full the ring is: by the minutes, empty when it says the time (`RING_FAR`). */
    fun faceProgress(m: Int): Double = if (m > RING_FAR) 0.0 else progress(m)

    /** (0.21.11) `WAIT`: at the stop you board at, "Waiting for the 305" (a quiet state, not a button), never "Walk to …". */
    enum class Primary(val key: String) { WALK("walk"), BOARD("board"), PICK("pick"), ON_IT("onIt"), WAIT("wait"), TAKE_NEXT("takeNext"), WATCH_AGAIN("watchAgain"), NONE("none") }

    fun primary(state: TripDock.State, ask: BoardAsk.Prompt, canWalk: Boolean, hasNext: Boolean, planned: Boolean, atStop: Boolean = false): Primary {
        if (planned) return Primary.NONE
        if (ask == BoardAsk.Prompt.CONFIRM) return Primary.BOARD
        if (ask == BoardAsk.Prompt.PICK) return Primary.PICK
        if (atStop && state in listOf(TripDock.State.PICKED, TripDock.State.WATCHING, TripDock.State.LEAVE_SOON, TripDock.State.AT_STOP)) return Primary.WAIT
        return when (state) {
            // (0.21.20, field: "Walk to …" hours before) no green step until it's about time to leave (`TripDock.WATCH_WINDOW`)
            TripDock.State.PICKED -> Primary.NONE
            TripDock.State.WATCHING, TripDock.State.LEAVE_SOON -> if (canWalk) Primary.WALK else Primary.ON_IT
            TripDock.State.AT_STOP, TripDock.State.BOARDING -> Primary.ON_IT
            TripDock.State.GONE -> if (hasNext) Primary.TAKE_NEXT else Primary.NONE
            TripDock.State.ENDED -> Primary.WATCH_AGAIN
            else -> Primary.NONE
        }
    }

    /** (0.21.1, iOS 0.54.1) The stop you board at by its own name ("Veghel, Busstation", not just the town), with where
     *  to stand when it's known: "Veghel, Busstation · Stop C". */
    fun stopName(stop: String, spot: String? = null, fallback: String = "the stop"): String {
        val n = stop.trim()
        val name = n.ifEmpty { fallback }
        val sp = spot?.trim().orEmpty()
        if (sp.isEmpty() || name.lowercase().endsWith(sp.lowercase())) return name
        return "$name · $sp"
    }

    /** "Walk to Veghel, Busstation · Stop C". */
    /** (0.21.20) The longest the one button says, so it never wraps (the stop's full name is in the words above it). */
    const val CTA_MAX = 28

    /**
     * The walk on the one button, one line: "Walk to Stop C" where to stand is known, else the stop ("Walk to Veghel
     * Busstation"), its own part when the town makes it too long ("Walk to Centraal Station"), else "Walk to the stop".
     */
    fun walkTitle(stop: String, spot: String? = null): String {
        val sp = spot?.trim().orEmpty()
        if (sp.isNotEmpty()) return fitWalk(sp)
        val n = stop.trim()
        if (n.isEmpty()) return "Walk to the stop"
        val whole = "Walk to " + n.replace(", ", " ").replace(",", " ")
        if (whole.length <= CTA_MAX) return whole
        val last = n.split(",").last().trim()
        return if (last.isNotEmpty()) fitWalk(last) else "Walk to the stop"
    }

    private fun fitWalk(place: String): String = "Walk to $place".let { if (it.length <= CTA_MAX) it else "Walk to the stop" }

    /** (0.21.11) At the stop: "Waiting for the 305", "Waiting for the Intercity". */
    fun waitTitle(line: String, isTrain: Boolean): String = "Waiting for the ${BoardAsk.name(line, isTrain)}"

    /** (0.21.1) Where to stand, from the planner's platform or stop letter: "Platform 4", "Stop C" (a short code only). */
    fun spot(isTrain: Boolean, platform: String?): String? {
        var p = platform?.trim().orEmpty()
        for (w in listOf("perron", "platform", "spoor", "track", "bay", "stand")) if (p.lowercase().startsWith("$w ")) { p = p.drop(w.length + 1).trim(); break }
        if (p.isEmpty() || p.length > 6) return null
        return "${if (isTrain) "Platform" else "Stop"} $p"
    }

    fun name(line: String, isTrain: Boolean): String = if (isTrain) when (line) {
        "IC" -> "Intercity"; "SPR" -> "Sprinter"; "" -> "Train"; else -> "Train $line"
    } else if (line.isEmpty()) "Bus" else "Bus $line"

    fun title(line: String, isTrain: Boolean, time: String): String = "${name(line, isTrain)} at $time"

    fun arriveWord(home: Boolean, place: String): String = if (home || place.isEmpty()) "home" else place

    /** `from`: (0.21.20) the stop's full name while the button says only "Walk to Stop C". */
    fun sub(state: TripDock.State, leave: String, stop: String, arrive: String, time: String, from: String? = null): String {
        val end = "$arrive $time"
        return when (state) {
            TripDock.State.AT_STOP -> "At $stop · $end"
            TripDock.State.BOARDING -> "Checking you’re on it · $end"
            else -> if (from.isNullOrEmpty()) "$leave · $end" else "$leave · $end · from $from"
        }
    }

    fun ringSpoken(m: Int, atStop: Boolean, time: String? = null): String {
        // (0.21.20) far off the ring says the time: so does TalkBack
        if (m > RING_FAR && time != null) return if (atStop) "Leaves at $time" else "Leave at $time"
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
