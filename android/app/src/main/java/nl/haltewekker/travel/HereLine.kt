package nl.haltewekker.travel

import nl.haltewekker.data.LineLabel
import nl.haltewekker.data.SafePick
import nl.haltewekker.ride.TrainNotice
import kotlin.math.max
import kotlin.math.min

/**
 * (0.21.13, iOS 0.54.11 `HereLine`, concept H3 "Trip line with you") The at-stop card's whole trip as one proportional
 * line: a short stub where you stand (the blue "you" dot), each ride a chip as wide as it is long (bus orange, NS trains
 * blue), the wait at each change dotted (orange when it is the tight one, by `WayWords`' rules), the walk at the end
 * dotted white, a tick where you arrive, the times under it. A tap on a part shows that part below the line: the ride
 * (late, cancelled, short, ends early, as NS says it, and how busy: NS's forecast for a train, your own answers for a
 * bus, "Not known" otherwise), the change or the walk. Plain values: the widths from `DockLine.share`, the words from
 * `TrainNotice`, `BusyBus` and `DSCrowd`, the next way from `SafePick`. Against docs/here-line-vectors.json (iOS the same).
 */
object HereLine {
    /** What NS says about a train, one line (`TrainNoticeStore.lines`). */
    data class Notice(val kind: TrainNotice.Kind, val text: String, val warn: Boolean, val cut: TrainNotice.Cut = TrainNotice.Cut.NO)

    /** A ride of the trip and what is known about it. */
    data class Leg(
        val departure: Double, val arrival: Double, val scheduledDeparture: Double, val scheduledArrival: Double,
        val line: String, val isTrain: Boolean, val live: Boolean = true, val cancelled: Boolean = false, val tripId: String = "", val num: String = "",
        val fromStop: String = "", val toStop: String = "", val headsign: String = "", val platform: String? = null, val walkBefore: Int = 0,
        val notices: List<Notice> = emptyList(),
        /** Its coaches (NS's drawing; null: not known) and where on the platform it stops ("Stand by A–C"). */
        val cars: Int? = null, val standAt: String? = null,
        /** Trains: NS's forecast (1 quiet, 2 busy, 3 very busy; 0 not known). Buses: your own answers (null: none). */
        val crowd: Int = 0, val bus: BusyBus.Level? = null,
    ) {
        /** The chip's words: "305", "IC", "SPR". */
        val label: String get() = if (isTrain) LineLabel.trainLabel(line) else line
    }

    enum class Kind(val key: String) { LEAD("lead"), RIDE("ride"), CHANGE("change"), WALK_END("walkEnd") }

    /** A part of the line from `x` for `w` dp. `leg`: the ride (a ride), the ride after it (a change). */
    data class Part(val kind: Kind, val x: Double, val w: Double, val leg: Int? = null) { val end: Double get() = x + w }

    const val LEAD = 8.0
    const val GAP = 2.0
    const val TICK = 3.0
    const val MIN_RIDE = 36.0
    const val MIN_CHANGE = 14.0
    const val MIN_WALK_END = 14.0
    const val HIT = 44.0

    private fun least(k: Kind) = when (k) { Kind.LEAD -> LEAD; Kind.RIDE -> MIN_RIDE; Kind.CHANGE -> MIN_CHANGE; Kind.WALK_END -> MIN_WALK_END }

    /** Swift's `.rounded()`: halves away from zero. */
    private fun rnd(x: Double): Int = if (x >= 0) Math.floor(x + 0.5).toInt() else -Math.floor(-x + 0.5).toInt()

    /** The parts across `width`: you, each ride with the wait before it from the second on, the walk at the end (a
     *  minute or more), a gap after each and the tick at the end. Each as wide as it is long, never under its shortest. */
    fun parts(width: Double, legs: List<Leg>, end: Double): List<Part> {
        if (legs.isEmpty() || width <= 0) return emptyList()
        val kinds = mutableListOf(Kind.LEAD); val secs = mutableListOf(0.0); val index = mutableListOf<Int?>(null)
        legs.forEachIndexed { k, r ->
            if (k > 0) { kinds.add(Kind.CHANGE); secs.add(max(0.0, r.departure - legs[k - 1].arrival)); index.add(k) }
            kinds.add(Kind.RIDE); secs.add(max(0.0, r.arrival - r.departure)); index.add(k)
        }
        val after = end - legs.last().arrival
        if (after >= DockLine.MIN_WALK_SECONDS) { kinds.add(Kind.WALK_END); secs.add(after); index.add(null) }
        val avail = max(0.0, width - TICK - GAP * kinds.size)
        val ws = DockLine.share(avail, secs, kinds.map { least(it) }, kinds.map { if (it == Kind.LEAD) LEAD else Double.POSITIVE_INFINITY })
        var x = 0.0
        return kinds.indices.map { i -> Part(kinds[i], x, ws[i], index[i]).also { x += ws[i] + GAP } }
    }

    /** A part's key: "ride:0", "change:1", "walk" (the stub has none). */
    fun key(p: Part): String? = when (p.kind) {
        Kind.LEAD -> null
        Kind.RIDE -> "ride:${p.leg ?: 0}"
        Kind.CHANGE -> "change:${p.leg ?: 0}"
        Kind.WALK_END -> "walk"
    }

    fun keys(parts: List<Part>): List<String> = parts.mapNotNull { key(it) }

    data class Hit(val key: String, val x: Double, val w: Double)

    /** Where a tap picks a part: the width shared at the middle of each gap, a narrow one grown to `HIT` around its
     *  part's middle (its neighbours give way; two narrow ones side by side share what there is). */
    fun hits(parts: List<Part>, width: Double): List<Hit> {
        val sel = parts.filter { key(it) != null }
        if (sel.isEmpty()) return emptyList()
        val n = sel.size
        val lo = DoubleArray(n) { i -> if (i == 0) 0.0 else (sel[i - 1].end + sel[i].x) / 2 }
        val hi = DoubleArray(n) { i -> if (i == n - 1) width else (sel[i].end + sel[i + 1].x) / 2 }
        for (i in 0 until n) {
            if (hi[i] - lo[i] >= HIT) continue
            val c = (sel[i].x + sel[i].end) / 2
            val a = DockLine.clamp(c - HIT / 2, 0.0, max(0.0, width - HIT))
            val b = min(width, a + HIT)
            lo[i] = min(lo[i], a); hi[i] = max(hi[i], b)
            if (i > 0) hi[i - 1] = min(hi[i - 1], lo[i])
            if (i < n - 1) lo[i + 1] = max(lo[i + 1], hi[i])
        }
        return (0 until n).map { i -> Hit(key(sel[i]) ?: "", lo[i], max(0.0, hi[i] - lo[i])) }
    }

    /** The part shown first: a cancelled ride, a train that ends before your stop (or may), the tight change, a short
     *  train; else the first ride. `tight`: the ride after the tight change. */
    fun attention(legs: List<Leg>, tight: Int?): String {
        legs.indexOfFirst { it.cancelled }.takeIf { it >= 0 }?.let { return "ride:$it" }
        legs.indexOfFirst { endsEarly(it) != null }.takeIf { it >= 0 }?.let { return "ride:$it" }
        if (tight != null && tight > 0 && tight < legs.size) return "change:$tight"
        legs.indexOfFirst { short(it) }.takeIf { it >= 0 }?.let { return "ride:$it" }
        return "ride:0"
    }

    fun selected(previous: String?, keys: List<String>, attention: String): String {
        if (previous != null && previous in keys) return previous
        if (attention in keys) return attention
        return keys.firstOrNull() ?: attention
    }

    fun delay(l: Leg): Int = if (!l.live || l.cancelled) 0 else rnd((l.departure - l.scheduledDeparture) / 60)

    fun short(l: Leg): Boolean {
        if (!l.isTrain) return false
        if (l.notices.any { it.kind == TrainNotice.Kind.SHORTER }) return true
        val c = l.cars
        return c != null && c in 1..4
    }

    fun endsEarly(l: Leg): Notice? = l.notices.firstOrNull { it.kind == TrainNotice.Kind.ENDS_EARLY && it.cut != TrainNotice.Cut.NO }

    enum class ChipState(val key: String) { NORMAL("normal"), CANCELLED("cancelled"), ENDS_EARLY("endsEarly"), LATE("late"), SHORT("short") }

    data class Chip(val state: ChipState, val badge: String?)

    fun chip(l: Leg): Chip {
        if (l.cancelled) return Chip(ChipState.CANCELLED, "Cancelled")
        if (endsEarly(l) != null) return Chip(ChipState.ENDS_EARLY, "Ends early")
        val d = delay(l)
        if (d >= 1) return Chip(ChipState.LATE, "+$d")
        if (short(l)) return Chip(ChipState.SHORT, l.cars?.let { "$it coaches" } ?: "Short")
        return Chip(ChipState.NORMAL, null)
    }

    const val BADGE_CHAR = 6.6
    const val BADGE_PAD = 12.0
    const val TIME_CHAR = 7.0
    const val LABEL_GAP = 4.0
    const val YOU = "you"

    fun badgeWidth(s: String) = s.length * BADGE_CHAR + BADGE_PAD
    fun timeWidth(s: String) = s.length * TIME_CHAR

    data class Badge(val key: String, val text: String, val x: Double, val w: Double, val warn: Boolean)

    /** The badges that fit: the most important first (cancelled, ends early, the tight change, late, short), each over
     *  its part's middle, inside the line, clear of "you" and of each other (else left out). Left to right. */
    fun badges(parts: List<Part>, legs: List<Leg>, tight: Int?, width: Double): List<Badge> {
        val want = mutableListOf<Pair<Int, Badge>>()
        for (p in parts) {
            val i = p.leg ?: continue
            val k = key(p) ?: continue
            if (i >= legs.size) continue
            var text: String? = null
            var rank = 0
            if (p.kind == Kind.CHANGE && tight == i) {
                text = "${max(0, rnd((legs[i].departure - legs[i - 1].arrival) / 60))} min"; rank = 3
            } else if (p.kind == Kind.RIDE) {
                val c = chip(legs[i])
                text = c.badge
                rank = when (c.state) { ChipState.CANCELLED -> 5; ChipState.ENDS_EARLY -> 4; ChipState.LATE -> 2; ChipState.SHORT -> 1; ChipState.NORMAL -> 0 }
            }
            val t = text ?: continue
            val w = badgeWidth(t)
            want.add(rank to Badge(k, t, DockLine.clamp((p.x + p.end) / 2 - w / 2, 0.0, max(0.0, width - w)), w, true))
        }
        val placed = mutableListOf<Badge>()
        val youEnd = timeWidth(YOU)
        for ((_, b) in want.sortedByDescending { it.first }) {
            if (b.x < youEnd + LABEL_GAP) continue
            if (placed.none { o -> b.x < o.x + o.w + LABEL_GAP && o.x < b.x + b.w + LABEL_GAP }) placed.add(b)
        }
        return placed.sortedBy { it.x }
    }

    data class Time(val text: String, val x: Double, val w: Double, val late: Boolean = false, val cancelled: Boolean = false, val arrive: Boolean = false)

    /** The times under the line: each ride's departure from its chip's start (its new time when late), where the walk at
     *  the end starts (centred), the arrival at the right edge; the arrival and the first departure always, another one
     *  only where it keeps clear of those already there. */
    fun times(parts: List<Part>, legs: List<Leg>, end: Double, width: Double, fmt: (Double) -> String): List<Time> {
        val want = mutableListOf<Time>()
        val a = fmt(end); val aw = timeWidth(a)
        want.add(Time(a, max(0.0, width - aw), aw, arrive = true))
        for (p in parts) {
            if (p.kind != Kind.RIDE) continue
            val i = p.leg ?: continue
            if (i >= legs.size) continue
            val l = legs[i]
            val t = fmt(if (l.cancelled) l.scheduledDeparture else l.departure); val w = timeWidth(t)
            want.add(Time(t, DockLine.clamp(p.x, 0.0, max(0.0, width - w)), w, late = delay(l) >= 1, cancelled = l.cancelled))
        }
        parts.firstOrNull { it.kind == Kind.WALK_END }?.let { walk ->
            val t = fmt(legs.last().arrival); val w = timeWidth(t)
            want.add(Time(t, DockLine.clamp(walk.x - w / 2, 0.0, max(0.0, width - w)), w))
        }
        val placed = mutableListOf<Time>()
        for (t in want) if (placed.none { o -> t.x < o.x + o.w + LABEL_GAP && o.x < t.x + t.w + LABEL_GAP }) placed.add(t)
        return placed.sortedBy { it.x }
    }

    data class Load(val level: Int, val word: String, val source: String)

    /** `DSCrowd`'s words, by NS's level. */
    val crowdWords = listOf("Not known", "Quiet", "Busy", "Very busy")

    fun load(l: Leg): Load {
        if (l.isTrain) {
            val c = min(3, max(0, l.crowd))
            return if (c > 0) Load(c, crowdWords[c], "NS forecast") else Load(0, crowdWords[0], "No forecast for this train yet")
        }
        val b = l.bus ?: return Load(0, crowdWords[0], "There’s no busyness forecast for buses")
        return Load(b.ordinal + 1, b.word, "By your answers")
    }

    enum class Tone(val key: String) { BUS("bus"), TRAIN("train"), CHANGE("change"), TIGHT("tight"), WALK("walk") }

    data class Line(val text: String, val warn: Boolean)

    data class Detail(val tone: Tone, val title: String, val titleWarn: Boolean, val sub: String, val banner: String? = null,
                      val lines: List<Line> = emptyList(), val load: Load? = null, val next: String? = null)

    fun name(l: Leg): String = DockLine.name(if (l.isTrain) l.label else l.line, l.isTrain)

    fun detail(key: String, legs: List<Leg>, end: Double, place: String, tight: Int?, next: String?, fmt: (Double) -> String): Detail? {
        if (key == "walk") {
            val last = legs.lastOrNull() ?: return null
            val m = max(1, rnd((end - last.arrival) / 60))
            return Detail(Tone.WALK, "Walk $m min to $place", false, "From ${last.toStop} · arrive ${fmt(end)}")
        }
        val bits = key.split(":")
        if (bits.size != 2) return null
        val i = bits[1].toIntOrNull() ?: return null
        if (i < 0 || i >= legs.size) return null
        if (bits[0] == "change") return change(i, legs, tight)
        return ride(legs[i], next, fmt)
    }

    fun ride(l: Leg, next: String?, fmt: (Double) -> String): Detail {
        val toward = l.headsign.ifEmpty { l.toStop }
        var title = "${name(l)} → $toward"
        if (l.isTrain && !l.platform.isNullOrEmpty()) title += " · platform ${l.platform}"
        val d = delay(l)
        val sub = when {
            l.cancelled -> "Was ${fmt(l.scheduledDeparture)} → ${fmt(l.scheduledArrival)}"
            !l.live -> "${fmt(l.departure)} → ${fmt(l.arrival)} · timetable"
            d >= 1 -> "${fmt(l.departure)} · $d min late · gets in about ${fmt(l.arrival)}"
            d <= -1 -> "${fmt(l.departure)} · ${-d} min early · gets in about ${fmt(l.arrival)}"
            else -> "${fmt(l.departure)} → ${fmt(l.arrival)} · on time"
        }
        val lines = mutableListOf<Line>()
        if (d >= 1) lines.add(Line("+$d min: leaves ${fmt(l.departure)}, not ${fmt(l.scheduledDeparture)}", true))
        val c = l.cars
        val coaches = if (l.isTrain && c != null && c > 0 && short(l)) "$c coach${if (c == 1) "" else "es"}" + (l.standAt?.let { " · $it" } ?: "") else null
        var said = false
        for (n in l.notices) {
            if (n.kind == TrainNotice.Kind.CANCELLED) continue
            lines.add(Line(n.text, n.warn))
            if (n.kind == TrainNotice.Kind.SHORTER && coaches != null) { lines.add(Line(coaches, true)); said = true }
        }
        if (!said && coaches != null) lines.add(Line("Short train · $coaches", true))
        return Detail(if (l.isTrain) Tone.TRAIN else Tone.BUS, title, false, sub, if (l.cancelled) "Cancelled" else null, lines,
            if (l.cancelled) null else load(l), if (l.cancelled) next else null)
    }

    fun change(i: Int, legs: List<Leg>, tight: Int?): Detail? {
        if (i <= 0 || i >= legs.size) return null
        val a = legs[i - 1]; val b = legs[i]
        val m = max(0, rnd((b.departure - a.arrival) / 60))
        val planned = max(0, rnd((b.scheduledDeparture - a.scheduledArrival) / 60))
        val isTight = tight == i
        val stop = b.fromStop.ifEmpty { a.toStop }
        val title = (if (isTight) "Tight change at " else "Change at ") + "$stop · $m min"
        val parts = mutableListOf<String>()
        val late = if (a.live) rnd((a.arrival - a.scheduledArrival) / 60) else 0
        if (planned > m && late >= 1) parts.add("Was $planned min, the ${if (name(a).lowercase().startsWith("bus")) "bus" else "train"} is $late min late")
        if (b.walkBefore > 0) parts.add("${b.walkBefore} min walk")
        if (b.isTrain && !b.platform.isNullOrEmpty()) parts.add("platform ${b.platform}")
        var sub = parts.joinToString(" · ")
        if (sub.isEmpty()) sub = "From the ${name(a)} to the ${name(b)}"
        if (sub.startsWith("platform")) sub = "P" + sub.drop(1)
        return Detail(if (isTight) Tone.TIGHT else Tone.CHANGE, title, isTight, sub)
    }

    data class Way(val id: String, val arrive: Double, val tight: Boolean, val rides: List<String>)

    /** The way to take instead of one with the cancelled ride `avoid` (a trip id): `SafePick`'s pick among the others. */
    fun next(ways: List<Way>, avoid: String): String? =
        SafePick.suggested(ways.filter { avoid !in it.rides }.map { SafePick.Way(it.id, it.arrive, it.tight) }, null)

    fun nextWords(name: String, leaves: String, arrive: String) = "Next: $name at $leaves, there $arrive"

    /** "Stand by A–C": the platform letters along the train, when it covers only part of them. Null: none, or all. */
    fun standAt(start: Double, end: Double, letters: List<Pair<String, Double>>): String? {
        if (letters.isEmpty() || end <= start) return null
        val sorted = letters.sortedBy { it.second }
        val on = sorted.filter { it.second >= start - 0.03 && it.second <= end + 0.03 }
        if (on.isEmpty() || on.size >= sorted.size) return null
        return if (on.size == 1) "Stand by ${on[0].first}" else "Stand by ${on.first().first}–${on.last().first}"
    }

    enum class Demo(val key: String) { DESIGN("design"), LATE("late"), SHORT("short"), CANCELLED("cancelled"), ENDS_EARLY("endsEarly"), UNKNOWN_BUSY("unknownBusy") }

    data class DemoTrip(val legs: List<Leg>, val end: Double, val place: String, val tight: Int?, val next: String?)

    /** The states the gallery and the tests show (iOS `HereLine.demo`). */
    fun demo(s: Demo, now: Double, fmt: (Double) -> String = { "" }): DemoTrip {
        val m = 60.0
        var bus = Leg(now + 2 * m, now + 35 * m, now - 4 * m, now + 29 * m, "305", false, tripId = "demo-305", fromStop = "Veghel, Busstation",
            toStop = "Eindhoven Centraal", headsign = "Eindhoven Centraal", bus = BusyBus.Level.BUSY)
        var ic = Leg(now + 42 * m, now + 70 * m, now + 42 * m, now + 70 * m, "IC", true, tripId = "demo-ic", fromStop = "Eindhoven Centraal",
            toStop = "Breda", headsign = "Breda", platform = "4", walkBefore = 3, crowd = 2, cars = 8)
        var tight: Int? = 1
        var nextWay: String? = null
        when (s) {
            Demo.DESIGN -> {}
            Demo.LATE -> { ic = ic.copy(departure = ic.departure + 5 * m, arrival = ic.arrival + 5 * m); tight = null }
            Demo.SHORT -> ic = ic.copy(cars = 3, standAt = "Stand by A–C",
                notices = listOf(Notice(TrainNotice.Kind.SHORTER, "Shorter train, extra busy and may be full", true)))
            Demo.CANCELLED -> {
                ic = ic.copy(cancelled = true); tight = null
                val ways = listOf(Way("a", now + 86 * m, false, listOf("demo-305", "demo-ic")), Way("b", now + 101 * m, false, listOf("demo-306", "demo-ic2")))
                if (next(ways, ic.tripId) == "b") nextWay = nextWords("Bus 306", fmt(now + 14 * m), fmt(now + 101 * m))
            }
            Demo.ENDS_EARLY -> ic = ic.copy(notices = listOf(Notice(TrainNotice.Kind.ENDS_EARLY,
                "Ends at Tilburg (broken-down train) — you need another train to Breda", true, TrainNotice.Cut.YES)))
            Demo.UNKNOWN_BUSY -> { bus = bus.copy(bus = null); ic = ic.copy(crowd = 0, live = false) }
        }
        return DemoTrip(listOf(bus, ic), now + 86 * m, "BUas", tight, nextWay)
    }

    /** The wait's minutes in green from 10 minutes (live only). */
    fun waitGreen(minutes: Int, live: Boolean): Boolean = live && minutes <= 10
}
