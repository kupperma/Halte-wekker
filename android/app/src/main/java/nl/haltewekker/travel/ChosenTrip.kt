package nl.haltewekker.travel

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * (0.22.0, iOS 0.55.0, concept T2 "Leave-in hero") The chosen trip page: the dock, opened all the way. One ring that
 * says when to leave, the times under it, three times of the same lines to swap between, the steps folded away, and one
 * green button. Only what it shows: the watching, the dock and the ride stay `TripDock`'s, `DockLine`'s and `WaitStore`'s.
 * Plain values (tested; docs/chosen-trip-vectors.json, the same as iOS). Times in seconds since 1970.
 */
object ChosenTrip {
    /** The ring is full at an hour to go. */
    const val RING_FULL = 60
    const val SOON = 10
    const val NOW = 5
    const val RING_SIZE = 170.0
    /** At large text the ring gives the words its room. */
    const val RING_SIZE_LARGE = 120.0
    /** The hero's share of the page: 1 / (1 + 1.618), the golden ratio's smaller part. */
    const val HERO_SHARE = 0.382

    enum class Tone(val key: String) { QUIET("quiet"), SOON("soon"), NOW("now") }
    data class Ring(val tone: Tone, val progress: Double)

    /** Grey above 10 minutes, green at 10 or less, orange at 5 or less; how full: the minutes out of 60. */
    fun ring(minutes: Int): Ring {
        val tone = if (minutes <= NOW) Tone.NOW else if (minutes <= SOON) Tone.SOON else Tone.QUIET
        return Ring(tone, min(max(minutes, 0), RING_FULL).toDouble() / RING_FULL)
    }

    fun ringSize(largeText: Boolean): Double = if (largeText) RING_SIZE_LARGE else RING_SIZE

    data class Time(val id: String, val departure: Double, val lines: List<String>)

    /**
     * The three times under the hero: the one before, `anchor`, the one after, on the same lines (another bus is another
     * way, not another time). Gone ones are dropped (the anchor never is), one departure seen twice counts once; at
     * either end the window slides so it's still three. Never more than three; nothing when `anchor` isn't there.
     */
    fun times(anchor: String, all: List<Time>, now: Double): List<String> {
        val a = all.firstOrNull { it.id == anchor } ?: return emptyList()
        val same = all.filter { it.lines.isNotEmpty() && it.lines == a.lines && (it.id == anchor || it.departure >= now - 60) }
        val kept = mutableListOf(a)
        for (t in same.sortedBy { it.departure }) {
            if (t.id == anchor) continue
            if (kept.any { abs(it.departure - t.departure) < 60 }) continue
            kept.add(t)
        }
        kept.sortBy { it.departure }
        if (kept.size <= 3) return kept.map { it.id }
        val i = kept.indexOfFirst { it.id == anchor }
        val s = min(max(i - 1, 0), kept.size - 3)
        return kept.subList(s, s + 3).map { it.id }
    }

    data class Ride(val line: String, val isTrain: Boolean, val departure: Double, val arrival: Double, val fromStop: String,
                    val toStop: String, val platform: String? = null, val walkBefore: Int = 0)

    enum class Kind(val key: String) { WALK("walk"), RIDE("ride"), CHANGE("change"), WALK_END("walkEnd"), ARRIVE("arrive");
        companion object { fun of(k: String) = values().first { it.key == k } } }

    /** One step: when, and what to do. `ride`: which ride it belongs to; `board`: the first ride's (its departures
     *  board, "Buses from …", is this step's detail). */
    data class Step(val kind: Kind, val at: Double, val what: String, val ride: Int? = null, val board: Boolean = false)

    /** Walk to the stop, each ride, each change (where to stand, the walk), the walk at the end, arrive. */
    fun steps(leave: Double, end: Double, rides: List<Ride>, dest: String, home: Boolean, walkAfter: Int): List<Step> {
        if (rides.isEmpty()) return emptyList()
        val out = mutableListOf<Step>()
        val f = rides.first()
        if (f.walkBefore > 0) out.add(Step(Kind.WALK, leave, "Walk ${f.walkBefore} min to ${f.fromStop}"))
        rides.forEachIndexed { k, r ->
            if (k > 0) {
                var w = "Change at ${r.fromStop}"
                spot(r.isTrain, r.platform)?.let { w += " · $it" }
                if (r.walkBefore > 0) w += " · ${r.walkBefore} min walk"
                out.add(Step(Kind.CHANGE, rides[k - 1].arrival, w, k))
            }
            out.add(Step(Kind.RIDE, r.departure, "${DockLine.name(r.line, r.isTrain)} to ${r.toStop}", k, board = k == 0))
        }
        val place = if (home || dest.isEmpty()) "home" else dest
        if (walkAfter > 0) out.add(Step(Kind.WALK_END, rides.last().arrival, "Walk $walkAfter min to $place"))
        out.add(Step(Kind.ARRIVE, end, if (place == "home") "Arrive home" else "Arrive at $place"))
        return out
    }

    /** "platform 6b", "stop C": where to stand at a change, a short code only. */
    fun spot(isTrain: Boolean, platform: String?): String? {
        var p = platform?.trim().orEmpty()
        for (w in listOf("perron", "platform", "spoor", "track", "bay", "stand", "stop", "halte")) if (p.lowercase().startsWith("$w ")) { p = p.drop(w.length + 1).trim(); break }
        if (p.isEmpty() || p.length > 6) return null
        return "${if (isTrain) "platform" else "stop"} $p"
    }

    fun stepsTitle(n: Int): String = if (n == 1) "1 step" else "$n steps"

    /** The stops a ride passes between where you get on and off (from its stops and their times, when the app has them). */
    fun between(names: List<String>, times: List<Double?>, departure: Double, arrival: Double, from: String, to: String): List<String> {
        val out = mutableListOf<String>()
        for (k in names.indices) {
            val t = times.getOrNull(k) ?: continue
            val n = names[k]
            if (t <= departure + 30 || t >= arrival - 30) continue
            if (n.isBlank() || n == from || n == to) continue
            if (out.lastOrNull() == n) continue
            out.add(n)
        }
        return out
    }

    /** After the chips: "· 1 h 32 · change at Den Bosch", "· 20 min", "· 1 h 30 · 2 changes". */
    fun summary(duration: String, changes: List<String>): String = when (changes.size) {
        0 -> "· $duration"
        1 -> "· $duration · change at ${changes[0]}"
        else -> "· $duration · ${changes.size} changes"
    }

    enum class Button(val key: String) { TAKE("take"), WALK("walk"), BOARD("board"), ON_IT("onIt"), WAIT("wait"), TAKE_NEXT("takeNext"), WATCH_AGAIN("watchAgain"), NONE("none") }

    /**
     * The one green button. A time you haven't taken: "Take the 21:33" (what Take does). The one you took: the dock's
     * own next step (`DockLine.primary`): the walk to the stop, "Yes, I'm on it", "I'm on the 158", the next one, Watch
     * again. Null title: no button.
     */
    fun button(docked: Boolean, primary: DockLine.Primary, time: String, walkTitle: String, lineName: String, nextTime: String?): Pair<Button, String?> {
        if (!docked) return Button.TAKE to "Take the $time"
        return when (primary) {
            DockLine.Primary.WALK -> Button.WALK to walkTitle
            DockLine.Primary.BOARD -> Button.BOARD to BoardAsk.YES
            DockLine.Primary.ON_IT, DockLine.Primary.PICK -> Button.ON_IT to "I’m on the $lineName"
            // (0.21.11) at the stop: what's going on (not green), with "I'm on the 305" under it
            DockLine.Primary.WAIT -> Button.WAIT to "Waiting for the $lineName"
            DockLine.Primary.TAKE_NEXT -> if (nextTime != null) Button.TAKE_NEXT to "Take the $nextTime" else Button.NONE to null
            DockLine.Primary.WATCH_AGAIN -> Button.WATCH_AGAIN to "Watch again"
            DockLine.Primary.NONE -> Button.NONE to null
        }
    }

    /** (0.21.25, iOS 0.54.23) Where an in-app notice shows while the page is up: the top, in the page, or not drawn (the
     *  page says it already). Android's notices are the system's own; kept the same as iOS for the shared vectors. */
    enum class NoticeSpot(val raw: String) { TOP("top"), INLINE("inline"), HIDDEN("hidden") }

    fun noticeSpot(kind: String, pageUp: Boolean): NoticeSpot =
        if (!pageUp) NoticeSpot.TOP else if (kind == "go" || kind == "ok") NoticeSpot.HIDDEN else NoticeSpot.INLINE
}
