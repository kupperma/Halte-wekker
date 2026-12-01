package nl.haltewekker.travel

/**
 * (0.14.0, iOS 0.47.0 `ByTrain`, overhaul 3.1) Plan by train time in one level: Plan › When › By train lists the day's
 * trains; a tap on one docks that trip at the bottom like every trip. One for later waits there as Picked until it is
 * time to watch for it. Plain values (tested; the same rules on iOS, docs/bytrain-vectors.json).
 */
object ByTrain {
    /** One train: its trip id, its line ("IC"), when it leaves and when it gets there (seconds since 1970). */
    data class Train(val id: String, val line: String, val dep: Double, val arr: Double)

    /** The time a plan by train is made on: to school the arrival at the far station, home the departure from it. */
    fun ref(t: Train, out: Boolean): Double = if (out) t.arr else t.dep

    /**
     * The day's trains as rows: the ones still to leave (one leaving within the minute stays), whose time falls in the
     * day [from, to), each train once, soonest first, at most `max`.
     */
    fun rows(trains: List<Train>, out: Boolean, now: Double, from: Double, to: Double, max: Int): List<Train> {
        val sorted = trains.sortedWith(compareBy<Train>({ it.dep }, { it.arr }, { it.id }))
        val seen = HashSet<String>()
        val keep = mutableListOf<Train>()
        for (t in sorted) {
            if (t.dep <= now - 60) continue
            val r = ref(t, out)
            if (r < from || r >= to) continue
            if (!seen.add(t.id)) continue
            keep.add(t)
            if (keep.size >= max) break
        }
        return keep
    }

    /** Where to ask from: today from ten minutes ago (not before the day), another day from five in the morning. */
    fun askAt(day: Int, now: Double, dayStart: Double): Double = if (day == 0) maxOf(now - 600, dayStart) else dayStart + 5 * 3600

    /** A planned trip in the dock: today as the dock says it; another day with the day ("Leave at 06:31 · tomorrow"). */
    fun status(leave: Double, now: Double, time: String, day: String?): String =
        if (day.isNullOrEmpty()) TripDock.leaveWords(leave, now, time) else "Leave at $time · $day"

    /** The planned trip shows in the dock: not taken off it, and its first ride hasn't gone. */
    fun shows(departure: Double, now: Double, hidden: Boolean): Boolean = !hidden && departure > now - TripDock.GONE_AFTER

    /** Watched from 20 minutes before you leave until 5 minutes after its first ride left (iOS `GoPace.autoOpen`). */
    const val WATCH_LEAD = 20 * 60.0
    fun watchesNow(leave: Double, departure: Double, now: Double): Boolean = now > leave - WATCH_LEAD && now < departure + 5 * 60

    /** "Trains to Breda · tomorrow", "Trains from Breda · today". */
    fun title(out: Boolean, far: String, day: String): String = "${if (out) "Trains to" else "Trains from"} $far · $day"

    /** A row read out: "IC 07:43 from Eindhoven, at Breda 08:28, Sam’s train". */
    fun a11y(line: String, dep: String, from: String, arr: String, to: String, friend: String?): String =
        "$line $dep from $from, at $to $arr" + (if (!friend.isNullOrEmpty()) ", $friend’s train" else "")
}
