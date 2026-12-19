package nl.haltewekker.ride

import kotlin.math.abs
import kotlin.math.max

/**
 * (0.10.25, iOS 0.43.4 `RingRule`) How the trip's alarm rings, in one pure place, against docs/ring-vectors.json (iOS
 * checks the same vectors):
 *
 * - In use (iOS only: the phone unlocked as it rings, "Just a notification when I'm on my phone" on): one chime first,
 *   and as usual after 30 s when it isn't stopped. Android has no in-use rule: it always rings as usual.
 * - No headphones with "Sound only with headphones" on: a strong buzz on repeat, never out of the speaker by itself; out
 *   loud after a minute only with "Out loud if I don't stop it"; out loud at once only after "Out loud this ride" (one
 *   ride, never stored).
 * - The ride screen and the notification say it: "No headphones: the alarm will only buzz", while a leg's wake-up is armed.
 * - The backup alarm: Android's rings before the arrival (`WakeRules.backupAt`); when that time has gone already, 3
 *   minutes after the arrival (`backupAt`), so a leg with a wake-up always has one.
 *
 * Never louder than you asked: nothing here turns sound on by itself.
 */
object RingRule {
    enum class Kind { ALARM, HEADPHONES_QUIET, PHONE_IN_USE }
    enum class Sound { LOOP, VIBRATE, VIBRATE_LOUD_AFTER, CHIME_ONCE }

    data class Input(
        val inUse: Boolean,
        val quietWhenInUse: Boolean,
        val headphonesOnly: Boolean,
        val headphonesIn: Boolean,
        val loudThisRide: Boolean,
        val outLoudLater: Boolean,
        val demo: Boolean = false,
    )

    /** `fullAfter`: in use, not stopped within this many seconds, it rings as usual (`full`); null: it does already. */
    data class Decision(val kind: Kind, val sound: Sound, val fullAfter: Double?)

    const val IN_USE_FULL_AFTER = 30.0
    const val BUZZ_ONLY_TEXT = "No headphones: the alarm will only buzz"
    const val LOUD_THIS_RIDE_TITLE = "Out loud this ride"
    /** How long after the leg's arrival the backup rings (when the one before it has gone already). */
    const val BACKUP_AFTER_ARRIVAL = 180.0
    /** A new time moves it only when it changed this much. */
    const val BACKUP_MOVE_BY = 20.0

    /** It would only vibrate: headphones only, none in, and not "Out loud this ride". */
    fun quiet(headphonesOnly: Boolean, headphonesIn: Boolean, loudThisRide: Boolean): Boolean = headphonesOnly && !headphonesIn && !loudThisRide

    fun decide(i: Input): Decision {
        val q = quiet(i.headphonesOnly, i.headphonesIn, i.loudThisRide)
        val inUse = i.quietWhenInUse && i.inUse && !i.demo
        val kind = when { inUse -> Kind.PHONE_IN_USE; q -> Kind.HEADPHONES_QUIET; else -> Kind.ALARM }
        val sound = when {
            kind == Kind.PHONE_IN_USE -> Sound.CHIME_ONCE
            q -> if (i.outLoudLater) Sound.VIBRATE_LOUD_AFTER else Sound.VIBRATE
            else -> Sound.LOOP
        }
        return Decision(kind, sound, if (inUse) IN_USE_FULL_AFTER else null)
    }

    /** The in-use chime not stopped in time: the ring as usual, as if the phone weren't in use. */
    fun full(i: Input): Decision = decide(i.copy(inUse = false))

    fun fullDue(d: Decision, rangFor: Double, stillRinging: Boolean): Boolean {
        val after = d.fullAfter ?: return false
        return stillRinging && rangFor >= after
    }

    /** "No headphones: the alarm will only buzz": a wake-up armed, and it would only vibrate (not out loud later either). */
    fun buzzOnly(wakeUpArmed: Boolean, headphonesOnly: Boolean, headphonesIn: Boolean, loudThisRide: Boolean, outLoudLater: Boolean): Boolean =
        wakeUpArmed && !outLoudLater && quiet(headphonesOnly, headphonesIn, loudThisRide)

    /** The backup's notification makes a sound: unless it would only vibrate, or "Out loud if I don't stop it" is on. */
    fun backupSound(headphonesOnly: Boolean, headphonesIn: Boolean, loudThisRide: Boolean, outLoudLater: Boolean): Boolean =
        outLoudLater || !quiet(headphonesOnly, headphonesIn, loudThisRide)

    /** How the backup is set (iOS stores minutes: never set is the default, 3 min after the arrival; 0 off). */
    sealed class Backup {
        data object Off : Backup()
        data object AtArrival : Backup()
        data class After(val minutes: Int) : Backup()
    }

    fun backup(stored: Int?): Backup = when {
        stored == null -> Backup.AtArrival
        stored == 0 -> Backup.Off
        stored < 0 -> Backup.AtArrival
        else -> Backup.After(stored)
    }

    /** When the backup rings (seconds): only with a wake-up armed, never in the past; null: none. */
    fun backupAt(b: Backup, arrival: Double?, legStart: Double, now: Double, wakeUp: Boolean): Double? {
        if (!wakeUp) return null
        val at = when (b) {
            Backup.Off -> return null
            Backup.AtArrival -> (arrival ?: return null) + BACKUP_AFTER_ARRIVAL
            is Backup.After -> legStart + b.minutes * 60.0
        }
        return if (at > now) at else null
    }

    /** The least the backup rings before the arrival, and the speeds its lead is worked out with (`WakeRules.backupAt`). */
    const val BEFORE_LEAD_MIN = 120.0
    const val BEFORE_TRAIN_SPEED = 25.0
    const val BEFORE_BUS_SPEED = 10.0

    /**
     * (improve wave 1, A2; iOS `RingRule.keepBefore`) The backup before the arrival, kept once armed. `WakeRules.backupAt`
     * gives none within 30 s of its time (it would ring at once on a time that is as good as here), so a re-schedule in
     * those last 30 s (a live-time refresh) used to move an armed backup from before the stop to 3 minutes after it.
     * Now, once a before-arrival time is armed on this leg (`armed`), it stays: worked out from the current arrival, so
     * a stop that comes sooner rings sooner (at the latest `now` + 1 s), never later. Not armed: as before (null).
     * docs/improve1-vectors.json `keepBefore`, the same on both apps.
     */
    fun keepBefore(arrival: Double?, isTrain: Boolean, wakeMetres: Double, now: Double, enabled: Boolean, armed: Boolean): Double? {
        WakeRules.backupAt(arrival, isTrain, wakeMetres, now, enabled)?.let { return it }
        if (!enabled || !armed || arrival == null || !arrival.isFinite()) return null
        val lead = max(BEFORE_LEAD_MIN, wakeMetres / (if (isTrain) BEFORE_TRAIN_SPEED else BEFORE_BUS_SPEED))
        return max(arrival - lead, now + 1)
    }

    fun backupMoves(was: Double?, to: Double?): Boolean = when {
        was == null && to == null -> false
        was != null && to != null -> abs(was - to) >= BACKUP_MOVE_BY
        else -> true
    }
}
