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
     * When the backup rings (`RideService.scheduleBackup`, unchanged): before the arrival (`WakeRules.backupAt`); that time
     * gone, 3 minutes after the arrival, but only with the wake-up armed, so never on a quiet leg (`RingRule.backupAt`).
     * Null: none.
     */
    fun backupAt(arrival: Double?, isTrain: Boolean, wakeMetres: Double, legStart: Double, now: Double, on: Boolean, quiet: Boolean): Double? =
        WakeRules.backupAt(arrival, isTrain, wakeMetres, now, on)
            ?: RingRule.backupAt(if (on) RingRule.Backup.AtArrival else RingRule.Backup.Off, arrival, legStart, now, wakeUp = !quiet)
}
