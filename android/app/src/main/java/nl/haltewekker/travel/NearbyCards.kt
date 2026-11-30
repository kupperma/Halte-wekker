package nl.haltewekker.travel

import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/**
 * (0.10.11, iOS 0.42.15 `NearbyCards`) The stops on "Fastest trip, zoomed out" as mini cards (design M4b): a small dot
 * at the stop and a card by it with its line, "leave 10:41 · 9 min walk", "arrive 12:07", how sure, and FASTEST (gold)
 * and SUREST (green), both on one card when one way is both. Plain rules, tested in `NearbyCardsTest` against
 * docs/nearby-cards-vectors.json (iOS checks the same).
 */
object NearbyCards {
    // MARK: the tags

    data class Badge(val fastest: Boolean = false, val surest: Boolean = false) {
        val tagged get() = fastest || surest
        val tags: List<Nearby.Tag> get() = listOfNotNull(if (fastest) Nearby.Tag.FASTEST else null, if (surest) Nearby.Tag.SUREST else null)
    }

    /** The tags of the ranked ways (`Nearby.tags`); "Slower" isn't shown any more. */
    fun badges(options: List<Nearby.Option>): Map<String, Badge> {
        val out = linkedMapOf<String, Badge>()
        for ((id, tags) in Nearby.tags(options)) {
            val b = Badge(Nearby.Tag.FASTEST in tags, Nearby.Tag.SUREST in tags)
            if (b.tagged) out[id] = b
        }
        return out
    }

    enum class Edge { SUREST, FASTEST, PLAIN }

    fun edge(b: Badge?): Edge = when {
        b == null -> Edge.PLAIN
        b.surest -> Edge.SUREST
        b.fastest -> Edge.FASTEST
        else -> Edge.PLAIN
    }

    fun color(e: Edge): Int = when (e) { Edge.SUREST -> 0x3DD598; Edge.FASTEST -> 0xE8A33D; Edge.PLAIN -> 0x8A9099 }
    fun edgeWidth(e: Edge): Double = if (e == Edge.PLAIN) 1.5 else 2.5
    fun walkDashed(e: Edge): Boolean = e == Edge.PLAIN

    /** In a stop's sheet, the departure tagged Surest; the one there first itself when it's as sure (so both). */
    fun surestBoth(percents: List<Int>, fastest: Int): Int? {
        if (fastest !in percents.indices) return null
        val top = percents.indices.maxWithOrNull(compareBy<Int> { percents[it] }.thenByDescending { it }) ?: return null
        val p = percents[top]
        if (p < Nearby.SUREST_AT) return null
        return if (percents[fastest] >= p) fastest else top
    }

    // MARK: the words (never the walking emoji)

    fun leaveWords(time: String, walk: Int) = "leave $time · " + walkWords(walk)
    fun walkWords(walk: Int) = "${max(0, walk)} min walk"
    fun onTimeWords(s: Nearby.Sure) = "${s.percent}% on time"
    fun estimateWord(s: Nearby.Sure): String? = if (s.source is Nearby.Source.Yours) null else "estimate"

    // MARK: the cards on the map, never on top of anything

    data class Point(val x: Double, val y: Double)

    data class Rect(val x: Double, val y: Double, val w: Double, val h: Double) {
        val maxX get() = x + w
        val maxY get() = y + h
        fun touches(o: Rect, pad: Double) = x < o.maxX + pad && o.x < maxX + pad && y < o.maxY + pad && o.y < maxY + pad
        fun contains(p: Point) = p.x >= x && p.x <= maxX && p.y >= y && p.y <= maxY
        fun nearest(p: Point) = Point(min(max(p.x, x), maxX), min(max(p.y, y), maxY))

        /** Whether the line from `a` to `b` goes through the box (Liang–Barsky). */
        fun crossed(a: Point, b: Point): Boolean {
            val dx = b.x - a.x; val dy = b.y - a.y
            var t0 = 0.0; var t1 = 1.0
            val ps = doubleArrayOf(-dx, dx, -dy, dy)
            val qs = doubleArrayOf(a.x - x, maxX - a.x, a.y - y, maxY - a.y)
            for (k in 0 until 4) {
                if (ps[k] == 0.0) { if (qs[k] < 0) return false; continue }
                val t = qs[k] / ps[k]
                if (ps[k] < 0) t0 = max(t0, t) else t1 = min(t1, t)
                if (t0 > t1) return false
            }
            return true
        }
    }

    data class Item(val id: String, val at: Point, val tagged: Boolean)

    enum class Kind(val raw: String) { CARD("card"), PILL("pill"), HIDDEN("hidden") }

    data class Placed(val id: String, val kind: Kind, val rect: Rect, val leader: Point?)

    const val CARD_WIDTH = 196.0
    const val CARD_HEIGHT = 58.0
    const val TAGGED_HEIGHT = 76.0
    const val PILL_WIDTH = 56.0
    const val PILL_HEIGHT = 26.0
    const val GAP = 12.0
    const val PAD = 4.0
    const val DOT_RADIUS = 7.0
    const val YOU_RADIUS = 20.0
    const val MAX_CARDS = 4
    const val MAX_LEADER = 120.0

    /** The spots tried, as the box's top-left corner from the dot: above, below, the diagonals, the sides, then further. */
    fun offsets(w: Double, h: Double): List<Point> {
        val g = GAP
        val out = mutableListOf(Point(-w / 2, -g - h), Point(-w / 2, g), Point(g, -g - h), Point(-w - g, -g - h),
            Point(g, g), Point(-w - g, g), Point(g, -h / 2), Point(-w - g, -h / 2))
        for (k in 1..3) {
            val s = k * (h + g)
            out += listOf(Point(-w / 2, -g - h - s), Point(-w / 2, g + s), Point(g, -g - h - s), Point(-w - g, -g - h - s),
                Point(g, g + s), Point(-w - g, g + s))
        }
        return out
    }

    fun clamp(r: Rect, b: Rect): Rect {
        val x = if (r.w >= b.w) b.x else min(max(r.x, b.x), b.maxX - r.w)
        val y = if (r.h >= b.h) b.y else min(max(r.y, b.y), b.maxY - r.h)
        return Rect(x, y, r.w, r.h)
    }

    private fun box(p: Point, r: Double) = Rect(p.x - r, p.y - r, 2 * r, 2 * r)

    /** iOS `NearbyCards.layout`: each in order at the first spot clear of everything, else a pill, else none. Only the
     *  cards actually placed count toward `MAX_CARDS`, and none goes on `avoid` (the map's © credit) (0.10.12). */
    fun layout(items: List<Item>, bounds: Rect, you: Point?, dots: List<Point> = emptyList(), avoid: List<Rect> = emptyList(),
               walks: Boolean = false): List<Placed> {
        // (0.10.21, iOS 0.42.26) `walks`: clear of every walk line (you to each stop), the side away from you first,
        // a pill with line and arrival when no card fits, and a leader to every dot
        val walkLines = if (walks && you != null) items.map { you to it.at } else emptyList()
        val blocks = avoid.toMutableList()
        if (you != null) blocks += box(you, YOU_RADIUS)
        for (p in dots) blocks += box(p, DOT_RADIUS)
        for (i in items) blocks += box(i.at, DOT_RADIUS)
        val placed = mutableListOf<Rect>()
        val leaders = mutableListOf<Pair<Point, Point>>()
        val out = mutableListOf<Placed>()
        var cards = 0  // only cards actually placed use a slot (not a stop off the map, a pill or none)
        for (item in items) {
            if (!bounds.contains(item.at)) { out += Placed(item.id, Kind.HIDDEN, Rect(item.at.x, item.at.y, 0.0, 0.0), null); continue }
            // (with `walks`: clear of every walk line first, else of its own at least; never on its own)
            data class Try(val kind: Kind, val w: Double, val h: Double, val every: Boolean)
            val tries = mutableListOf<Try>()
            val card = if (item.tagged) TAGGED_HEIGHT else CARD_HEIGHT
            if (cards < MAX_CARDS) tries += Try(Kind.CARD, CARD_WIDTH, card, true)
            if (walks && cards < MAX_CARDS) tries += Try(Kind.CARD, CARD_WIDTH, card, false)
            tries += Try(Kind.PILL, if (walks) COMPACT_PILL_WIDTH else PILL_WIDTH, PILL_HEIGHT, true)
            if (walks) tries += Try(Kind.PILL, COMPACT_PILL_WIDTH, PILL_HEIGHT, false)
            var done = false
            loop@ for ((kind, w, h, every) in tries) {
                val spots = if (walks) away(offsets(w, h), w, h, item.at, you) else offsets(w, h)
                for (o in spots) {
                    val r = clamp(Rect(item.at.x + o.x, item.at.y + o.y, w, h), bounds)
                    if (blocks.any { r.touches(it, PAD) }) continue
                    if (placed.any { r.touches(it, PAD) }) continue
                    if (leaders.any { r.crossed(it.first, it.second) }) continue
                    if (walks) {
                        val wide = Rect(r.x - PAD, r.y - PAD, r.w + 2 * PAD, r.h + 2 * PAD)
                        if (if (every) walkLines.any { wide.crossed(it.first, it.second) } else (you != null && wide.crossed(you, item.at))) continue
                    }
                    val near = r.nearest(item.at)
                    val dx = near.x - item.at.x; val dy = near.y - item.at.y
                    val length = sqrt(dx * dx + dy * dy)
                    val far = length > GAP + 0.5
                    if (far && length > MAX_LEADER) continue
                    if (far && placed.any { it.crossed(near, item.at) }) continue
                    if (far || walks) leaders += near to item.at
                    placed += r
                    out += Placed(item.id, kind, r, if (far || walks) near else null)
                    if (kind == Kind.CARD) cards++
                    done = true
                    break@loop
                }
            }
            if (!done) out += Placed(item.id, Kind.HIDDEN, Rect(item.at.x, item.at.y, 0.0, 0.0), null)
        }
        return out
    }

    // MARK: (0.10.21, iOS 0.42.26) the cards off their walk lines, off the edges, and why the fastest is

    const val EDGE_MARGIN = 12.0
    const val COMPACT_PILL_WIDTH = 92.0

    /** iOS `NearbyCards.away`: the spots whose box's centre points away from `from` first (in quarter steps). */
    fun away(spots: List<Point>, w: Double, h: Double, dot: Point, from: Point?): List<Point> {
        val y = from ?: return spots
        val dx = dot.x - y.x; val dy = dot.y - y.y
        val d = sqrt(dx * dx + dy * dy)
        if (d <= 0.5) return spots
        fun score(o: Point): Double {
            val cx = o.x + w / 2; val cy = o.y + h / 2
            val c = sqrt(cx * cx + cy * cy)
            if (c <= 0) return 0.0
            val q = (cx * dx + cy * dy) / (c * d) * 4
            return (if (q >= 0) kotlin.math.floor(q + 0.5) else -kotlin.math.floor(-q + 0.5)) / 4
        }
        return spots.withIndex().sortedWith(compareByDescending<IndexedValue<Point>> { score(it.value) }.thenBy { it.index }).map { it.value }
    }

    /** The cards' room: `EDGE_MARGIN` in from the sides, under `top`, above `bottom`. */
    fun room(width: Double, height: Double, top: Double, bottom: Double): Rect {
        val y = top + EDGE_MARGIN
        val maxY = min(height, bottom) - EDGE_MARGIN
        return Rect(EDGE_MARGIN, y, max(0.0, width - 2 * EDGE_MARGIN), max(0.0, maxY - y))
    }

    /** iOS's map credits (Apple's logo, Legal), for the shared vectors. */
    fun credits(width: Double, bottom: Double): List<Rect> =
        listOf(Rect(0.0, bottom - 44, 112.0, 44.0), Rect(max(0.0, width - 88), bottom - 44, 88.0, 44.0))

    /** The lines a card shows: the way's own and "+N" for its row's others. */
    fun cardLines(first: String?, all: List<String>, room: Int = 1): Pair<List<String>, Int> {
        val order = (listOfNotNull(first) + all).filter { it.isNotEmpty() }.distinct()
        val shown = order.take(max(1, room))
        return shown to (order.size - shown.size)
    }

    /** Minutes `arrival` is after the fastest's (seconds). */
    fun behind(arrival: Double, fastest: Double): Int = max(0, kotlin.math.floor((arrival - fastest) / 60 + 0.5).toInt())
    fun behindWords(minutes: Int): String? = if (minutes > 0) "+$minutes min" else null
    fun spanWords(minutes: Int): String {
        val m = max(0, minutes)
        if (m < 60) return "$m min"
        return if (m % 60 == 0) "${m / 60} h" else "${m / 60} h ${m % 60} min"
    }
    fun soonerWords(minutes: Int, dest: String): String? = if (minutes > 0) "$dest ${spanWords(minutes)} sooner" else null

    /** The fastest way's id and how many minutes sooner it is there than the next (later ones too). */
    fun lead(options: List<Nearby.Option>, badges: Map<String, Badge>): Pair<String, Int>? {
        val f = options.firstOrNull { badges[it.id]?.fastest == true } ?: return null
        val next = options.filter { it.id != f.id }.minOfOrNull { it.arrival } ?: return null
        return f.id to behind(next, f.arrival)
    }

    fun whyFastest(here: Boolean, fastestStop: String, arrive: String, minutes: Int, otherStop: String, otherArrive: String, dest: String): String? {
        if (minutes <= 0) return null
        return if (here) "Fastest: $dest at $arrive, ${spanWords(minutes)} sooner than the next way ($otherStop, $otherArrive)."
        else "From $fastestStop you’re $dest at $arrive, ${spanWords(minutes)} sooner than from here ($otherArrive)."
    }

    /** One walk per stop: the planner's shortest from your spot among its ways (`walks`, minutes), else `planned` (the
     *  map's estimate). The card, the row, the sheet, the whole trip and Go all use it. */
    fun stopWalk(walks: List<Int>, planned: Int): Int = walks.filter { it > 0 }.minOrNull() ?: planned
}
