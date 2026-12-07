package nl.haltewekker.travel

import nl.haltewekker.data.mins
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.LineLabel
import nl.haltewekker.data.SafePick
import nl.haltewekker.ride.ChangeRoom

/**
 * (0.19.3, iOS 0.52.3) Plan's words on a way: where you change ("IC to Eindhoven Centraal, then bus 305"), whether a
 * change is tight (the bus-to-train floor, or less room than a change needs: the IC in at Eindhoven at 20:45, the 305
 * out at 20:47 with a 2-minute walk), and the pick that follows from it (`SafePick`).
 */
object WayWords {
    fun via(t: DoorTrip): String? =
        LineLabel.via(t.rides.map { LineLabel.Leg(it.line, LineLabel.kind(it.mode, it.isTrain), it.toStop) })

    /** The first change with less room than it needs (the index of the ride after it), or null. */
    private fun roomAt(t: DoorTrip): Int? {
        for (i in 1 until t.rides.size) {
            val a = t.rides[i - 1]; val b = t.rides[i]
            if (ChangeRoom.changeNote(mins(b.departure - a.arrival), b.walkBefore, a.isTrain, null).red) return i
        }
        return null
    }

    fun tight(t: DoorTrip): Boolean = HabitStore.tight(t) || roomAt(t) != null

    /** (0.21.13, H3) The tight change of `t` by the same rules as `tight` (the index of the ride after it), or null. */
    fun tightAt(t: DoorTrip): Int? = ChangeFloor.tightAt(t) { i -> HabitStore.changeTally(t, i) } ?: roomAt(t)

    /** "Tight change at …: 2 min from the bus to the train", else "2 min to change at Eindhoven Centraal"; null: none. */
    fun tightWords(t: DoorTrip): String? {
        HabitStore.tightWords(t)?.let { return it }
        val i = roomAt(t) ?: return null
        return "${kotlin.math.max(0, mins(t.rides[i].departure - t.rides[i - 1].arrival))} min to change at ${t.rides[i - 1].toStop}"
    }

    private fun ways(trips: List<DoorTrip>) = trips.map { SafePick.Way(it.id, it.end, tight(it)) }

    /** The way to pick first: the soonest there, unless its change is tight and a safe one is there at most 10 min later. */
    fun suggested(trips: List<DoorTrip>): String? = SafePick.suggested(ways(trips), null)

    /** "Fastest · tight change" on the fastest, "Surest" on the pick when it isn't the fastest; nothing else. */
    fun tags(trips: List<DoorTrip>): Map<String, String> {
        val w = ways(trips)
        val fastest = w.minByOrNull { it.arrive } ?: return emptyMap()
        val pick = SafePick.suggested(w, fastest.id)
        if (pick == null || pick == fastest.id) return emptyMap()
        return mapOf(fastest.id to SafePick.fastestWord(fastest.tight), pick to SafePick.SUREST)
    }
}
