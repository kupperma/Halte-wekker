package nl.haltewekker.core

import kotlin.math.abs

/*
 * (0.19.5, iOS 0.52.3 `DockSheet.swift`) The trip dock opened in place over the same home (no map of its own): the
 * dock, medium (the stop and its wait), large (the whole trip); what the home map draws of the trip at each height.
 * Plain values, tested in `DockSheetTest` against docs/dock-sheet-vectors.json. On Android the sheet's own drag moves
 * it (half up first, then all the way); these are the same rules, kept in step.
 */
object DockSheet {
    enum class Detent(val raw: String) { DOCK("dock"), MEDIUM("medium"), LARGE("large");
        companion object { fun of(raw: String) = entries.first { it.raw == raw } } }

    data class State(val detent: Detent = Detent.DOCK, val restore: Detent = Detent.MEDIUM)

    const val THRESHOLD = 50.0
    const val FAR = 300.0

    fun open(s: State): State = if (s.detent != Detent.DOCK) s else State(s.restore, s.restore)

    fun tap(s: State): State = if (s.detent == Detent.DOCK) State(s.restore, s.restore) else State(Detent.DOCK, s.detent)

    /** Let go after a drag (down is positive; `predicted`: where it would end). */
    fun drag(s: State, translation: Double, predicted: Double): State {
        val t = if (abs(predicted) > abs(translation)) predicted else translation
        val steps = if (abs(t) > FAR) 2 else if (abs(t) > THRESHOLD) 1 else 0
        if (steps == 0) return s
        val all = Detent.entries
        val i = all.indexOf(s.detent)
        val j = (if (t < 0) i + steps else i - steps).coerceIn(0, all.size - 1)
        val d = all[j]
        return State(d, if (d == Detent.DOCK) (if (s.detent == Detent.DOCK) s.restore else s.detent) else d)
    }

    fun reset(): State = State()

    fun fraction(d: Detent): Double? = when (d) { Detent.DOCK -> null; Detent.MEDIUM -> 0.382; Detent.LARGE -> 0.88 }

    data class Shows(val stop: Boolean, val walk: Boolean, val vehicle: Boolean, val frame: Boolean)

    fun map(d: Detent): Shows = when (d) {
        Detent.DOCK -> Shows(stop = true, walk = false, vehicle = true, frame = false)
        Detent.MEDIUM -> Shows(stop = true, walk = true, vehicle = true, frame = true)
        Detent.LARGE -> Shows(stop = true, walk = true, vehicle = true, frame = false)
    }

    fun noPosition(vehicleDrawn: Boolean, tripKnown: Boolean): Boolean = tripKnown && !vehicleDrawn
}
