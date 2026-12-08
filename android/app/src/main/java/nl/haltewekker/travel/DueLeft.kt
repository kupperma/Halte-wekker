package nl.haltewekker.travel

/**
 * (0.21.26, iOS 0.54.24 `DueLeft`) Has the first bus really left? Field, 8 Dec, Breda St. Ignatiusstraat: the dock said
 * "Your 18:08 has left · next 18:38" at 18:09 while the stop's board showed the 5 "2 min"; Transitous had no live time.
 * A live time (Transitous's, else OVapi's trip updates, `TripUpdates`) is the time: gone [PASS_GRACE] after it, however
 * late. Without one: still to come until [PASS_GRACE] after the timetable's time, then, only at or very near its stop
 * ([NEAR_METRES]) and not moving, "due · may be late" until [GRACE] after it; then it has left and the later trip (kept
 * all along as the fallback) is yours. docs/due-left-vectors.json.
 */
object DueLeft {
    enum class Verdict(val key: String) { TO_COME("toCome"), MAY_BE_LATE("mayBeLate"), LEFT("left") }

    const val PASS_GRACE = 60.0
    /** Five minutes: city buses at the evening peak are often 2 to 4 minutes late; the later trip stays meanwhile. */
    const val GRACE = 5 * 60.0
    const val NEAR_METRES = 200.0
    const val MAX_LATE = 60 * 60.0
    const val ASK_BEFORE = 10 * 60.0

    data class Input(val scheduled: Double, val live: Double? = null, val metres: Double? = null, val moving: Boolean = false, val now: Double)

    fun expected(i: Input): Double? {
        val l = i.live ?: return null
        if (!l.isFinite() || l - i.scheduled > MAX_LATE || i.scheduled - l > MAX_LATE) return null
        return l
    }

    fun departure(i: Input): Double = expected(i) ?: i.scheduled

    fun verdict(i: Input): Verdict {
        val e = expected(i)
        if (e != null) return if (i.now > e + PASS_GRACE) Verdict.LEFT else Verdict.TO_COME
        if (i.now <= i.scheduled + PASS_GRACE) return Verdict.TO_COME
        val m = i.metres ?: return Verdict.LEFT
        return if (m <= NEAR_METRES && !i.moving && i.now < i.scheduled + GRACE) Verdict.MAY_BE_LATE else Verdict.LEFT
    }

    /** Ask OVapi's trip updates: a bus without a live time, from 10 minutes before its time to the end of the grace. */
    fun asks(isTrain: Boolean, live: Boolean, cancelled: Boolean, scheduled: Double, now: Double): Boolean =
        !isTrain && !live && !cancelled && scheduled - now <= ASK_BEFORE && now - scheduled <= GRACE + PASS_GRACE

    /** "Bus 5 due · may be late" (`name`: `DockLine.name`). */
    fun title(name: String): String = "$name due · may be late"

    /** "At St. Ignatiusstraat · home 19:36 · else 18:38". */
    fun sub(stop: String, arrive: String, time: String, next: String?): String {
        val base = "At $stop · $arrive $time"
        return if (next.isNullOrEmpty()) base else "$base · else $next"
    }
}
