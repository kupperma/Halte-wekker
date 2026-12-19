package nl.haltewekker.ride

/**
 * (Berlin, 0.24.0, iOS 0.57.0 `RingRule.beforeStop`) The backup by time on a short leg to a stop in Germany.
 *
 * A short leg (`ShortLeg.isShort`: no longer than its wake distance, 5 km for a train by default, and a U-Bahn or a tram
 * counts as a train) wakes quietly as soon as the wake rule fires, often on the first good fix at the stop you get on,
 * and its quiet "Get off at the next stop" waits for a GPS fix (`LegAlarm.notice` runs on a fix). Most Berlin U-Bahn and
 * tram legs are that short, and underground there is no fix, so nothing would tell you. For a plainly German stop
 * (`Country.german`) the backup before the arrival (`WakeRules.backupAt`) therefore stays armed on a quiet leg, and when
 * it is due it rings the alarm, as the backup does on a sleeping leg. It only adds a ring, never a later one.
 *
 * Dutch and Belgian stops: as before (a quiet leg has no backup). Pure; both apps check docs/germany-vectors.json
 * `quietRing`.
 */
object QuietRing {
    /** The backup by time may be armed, and may ring, on this leg: asleep (as before), or quiet with a German stop. */
    fun armed(phase: Phase, quiet: Boolean, german: Boolean): Boolean =
        phase == Phase.SLEEPING || (phase == Phase.AWAKE && quiet && german)

    /**
     * When the backup rings (`RideService.scheduleBackup`): before the arrival (`WakeRules.backupAt`; improve wave 1 A2:
     * once armed on this leg (`armed`), kept in its last 30 s, `RingRule.keepBefore`); that time gone, 3 minutes after the
     * arrival, but only with the wake-up armed, so never on a quiet leg (`RingRule.backupAt`). Null: none.
     */
    fun backupAt(arrival: Double?, isTrain: Boolean, wakeMetres: Double, legStart: Double, now: Double, on: Boolean, quiet: Boolean,
                 armed: Boolean = false): Double? =
        before(arrival, isTrain, wakeMetres, now, on, armed) ?: after(arrival, legStart, now, on, quiet)

    /** The backup's time before the arrival (`RingRule.keepBefore`), null: none. */
    fun before(arrival: Double?, isTrain: Boolean, wakeMetres: Double, now: Double, on: Boolean, armed: Boolean): Double? =
        RingRule.keepBefore(arrival, isTrain, wakeMetres, now, on, armed)

    /** The backup's time 3 minutes after the arrival, with the wake-up armed only (`RingRule.backupAt`), null: none. */
    fun after(arrival: Double?, legStart: Double, now: Double, on: Boolean, quiet: Boolean): Double? =
        RingRule.backupAt(if (on) RingRule.Backup.AtArrival else RingRule.Backup.Off, arrival, legStart, now, wakeUp = !quiet)

    /**
     * (Improve wave 1, A2 review) The ride a before-arrival backup is armed for: the trip's start, the leg and the leg's
     * planned ride. A ride put on the same leg at a change ("Take the faster one", a switch) or a new trip is another
     * ride: its backup starts from nothing, never from the last ride's "armed".
     */
    fun rideKey(startedAt: Double, leg: Int, tripId: String): String = "$startedAt|$leg|$tripId"

    /** One re-schedule of the backup: when it rings (null: none), and the ride it is now armed before the arrival for. */
    data class Pick(val at: Double?, val armedFor: String?)

    /**
     * (Improve wave 1, A2 review) The backup's time for `ride` (`rideKey`): before the arrival, kept in its last 30 s only
     * when that time was armed for this same ride (`armedFor`); else 3 minutes after it ([after]). With the time, the ride
     * it is armed before the arrival for (null: the after-arrival time, or none).
     */
    fun pick(armedFor: String?, ride: String, arrival: Double?, isTrain: Boolean, wakeMetres: Double, legStart: Double, now: Double,
             on: Boolean, quiet: Boolean): Pick {
        val b = before(arrival, isTrain, wakeMetres, now, on, armed = armedFor != null && armedFor == ride)
        return Pick(b ?: after(arrival, legStart, now, on, quiet), if (b != null) ride else null)
    }
}
