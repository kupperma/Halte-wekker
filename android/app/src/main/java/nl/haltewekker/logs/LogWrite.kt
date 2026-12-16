package nl.haltewekker.logs

/**
 * (0.23.1, power P2 measure-L11 / ios-net-L16) When the battery and data log and the field log are written to the phone:
 * only when something changed. A change by an event (a request, a wake, a ride, a watch, a GPS switch, a line in the
 * field log) is written [FRONT] s after it with the app on screen, [BEHIND] s with the app away; when only running time
 * went on (GPS on, on screen or behind, CPU), at most every [RUNNING] s. Urgent writes (a ride's or a watch's end, a
 * worker's end, an alarm's wake, going behind the screen) at once when anything changed. A crash loses at most those
 * seconds of counts; no trip, alarm or wake state is in these logs. docs/power-save-vectors.json `logWrite`.
 */
object LogWrite {
    const val FRONT = 30.0
    const val BEHIND = 120.0
    const val RUNNING = 300.0

    /** How long after a change its write is planned. */
    fun wait(front: Boolean): Double = if (front) FRONT else BEHIND

    /**
     * `event`: an event changed counts since the last write; `running`: running time or CPU went on since; `sinceWrite`:
     * seconds since the last write in this run (null: none yet).
     */
    fun due(event: Boolean, running: Boolean, sinceWrite: Double?, front: Boolean, urgent: Boolean): Boolean {
        if (!event && !running) return false
        if (urgent) return true
        val s = sinceWrite ?: return true
        return if (event) s >= wait(front) else s >= RUNNING
    }
}
