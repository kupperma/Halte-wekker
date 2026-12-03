package nl.haltewekker.weather

import kotlin.math.abs

/**
 * (0.19.x, iOS `WearNow`) What to wear's "Now": the trip you're on or about to take, before Out and Back. The current
 * trip is, in this order, the ride that's running, the trip in the dock (watched or Picked), else a planned trip that
 * leaves within about two hours (`SOON`). The options are Now | Out | Back, only the ones there are (Out or Back drops
 * out when it is the Now trip), with the picker only for two or more. Pure: the app, the widget and the tests
 * (docs/wear-now-vectors.json). Times are minutes after midnight.
 */
object WearNow {
    /** A planned trip counts as now when it leaves within this many minutes (or left at most `LATE` ago). */
    const val SOON = 120
    const val LATE = 5

    enum class Source { RIDE, DOCK, PLANNED }

    data class Candidate(val id: String, val source: Source, val leave: Int, val end: Int, val toHome: Boolean)

    /** A ride shown under one option (enough to tell two the same). */
    data class Ref(val id: String, val toHome: Boolean, val leave: Int)

    enum class Option(val word: String) { NOW("Now"), OUT("Out"), BACK("Back") }

    data class Trim(val from: Int, val start: Int, val walk: Boolean)

    /** The current trip: a running ride, then the dock (the sooner), then the soonest planned trip leaving within `SOON`.
     *  One that has ended is not current. */
    fun current(trips: List<Candidate>, now: Int): Candidate? {
        val open = trips.filter { it.end > now }
        open.firstOrNull { it.source == Source.RIDE }?.let { return it }
        open.filter { it.source == Source.DOCK }.minByOrNull { it.leave }?.let { return it }
        return open.filter { it.source == Source.PLANNED && it.leave >= now - LATE && it.leave <= now + SOON }.minByOrNull { it.leave }
    }

    /** The same ride twice: the same trip, or the same way within two minutes (planned again). */
    fun same(a: Ref, b: Ref): Boolean = a.id == b.id || (a.toHome == b.toHome && abs(a.leave - b.leave) <= 2)

    /** The options there are, in the order Now | Out | Back; Out or Back drops out when it is the Now trip. */
    fun options(now: Ref?, out: Ref?, back: Ref?): List<Option> = buildList {
        if (now != null) add(Option.NOW)
        if (out != null && !(now != null && same(now, out))) add(Option.OUT)
        if (back != null && !(now != null && same(now, back))) add(Option.BACK)
    }

    /** The Now | Out | Back picker: only with two options or more (one is just the header line). */
    fun picker(count: Int): Boolean = count > 1

    /** "Now · on your way home · leave 20:49"; once you've left, "… · arrive 21:40". */
    fun lead(toHome: Boolean, dest: String, leave: Int, arrive: Int, now: Int): String {
        val way = if (toHome) "on your way home" else if (dest.isEmpty()) "on your way" else "on your way to $dest"
        val time = if (leave >= now) "leave ${WearDay.clock(leave)}" else "arrive ${WearDay.clock(arrive)}"
        return "Now · $way · $time"
    }

    /** The part of a trip still ahead: from which ride (`legs` as departure to arrival), and where it starts. Not left
     *  yet: all of it, the walk too. On a ride: from that ride. Waiting at a change: from the ride before (so the wait
     *  shows). `walk` false: no walk to the first stop. `from == legs.size`: only the walk at the end is left. */
    fun trim(legs: List<Pair<Int, Int>>, start: Int, now: Int): Trim {
        val f = legs.firstOrNull()
        if (f == null || f.first > now) return Trim(0, start, true)
        var i = legs.indexOfFirst { it.second > now }
        if (i < 0) return Trim(legs.size, now, false)
        if (i > 0 && legs[i].first > now) i -= 1
        return Trim(i, legs[i].first, false)
    }
}
