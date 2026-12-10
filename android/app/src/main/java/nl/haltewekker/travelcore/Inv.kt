package nl.haltewekker.travelcore

import nl.haltewekker.travel.DockHold
import nl.haltewekker.travel.DueLeft

/**
 * TCInv (SPEC 5, iOS `TC.Inv`): the invariants, checked at the end of every step. A violation is repaired by removal
 * or downgrade only (SPEC 2.5) and reported; tests fail on it unless a scenario lists it under `repaired`, debug
 * builds stop on it (the host), release logs `ride guard ·` once per (key, INV). Vectors: docs/travel/tc-inv-vectors.json.
 * S1a: INV-05.
 */
object Inv {
    data class Checked(val frame: Frame, val effects: List<Effect>, val violations: List<Violation>)

    /** Every invariant built so far on (frame, effects); the repaired frame and effects. */
    fun check(frame: Frame, effects: List<Effect>): Checked {
        val violations = mutableListOf<Violation>()
        var out = effects
        val stop = out.filterIsInstance<Effect.StopWatching>()
        if (stop.isNotEmpty()) inv05(frame)?.let { v ->
            violations += v
            out = out.filter { it !is Effect.StopWatching }
        }
        return Checked(frame, out, violations)
    }

    /**
     * INV-05 (watch life): a `stopWatching` needs the CURRENT docked ride left (verdict `left`), nothing holding it,
     * `t − anchor ≥ 1200`, moved < 300 m and no deadline ahead. Null: the stop is allowed. Repair: the effect is dropped
     * (keep watching).
     */
    fun inv05(frame: Frame): Violation? {
        val w = frame.watch ?: return Violation("INV-05", "", "no watch")
        val why = when {
            w.verdict != DueLeft.Verdict.LEFT -> "verdict ${w.verdict.key}"
            w.hold != DockHold.Why.NONE -> "hold ${w.hold.key}"
            w.anchor == null -> "no anchor"
            frame.t - w.anchor < Watch.MISSED_AFTER.toLong() -> "anchor +${frame.t - w.anchor} s"
            w.moved -> "moved ${Watch.MOVED_ENOUGH.toInt()} m"
            w.deadline != null && frame.t < w.deadline -> "deadline ahead"
            else -> return null
        }
        return Violation("INV-05", w.dockedKey ?: "", why)
    }

    /** What the release repair did, for the `ride guard ·` line. */
    fun repairWords(inv: String): String = when (inv) {
        "INV-05" -> "keeps watching"
        else -> "repaired"
    }
}
