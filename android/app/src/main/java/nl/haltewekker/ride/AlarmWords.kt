package nl.haltewekker.ride

import nl.haltewekker.ui.Fmt

/**
 * (travel S1c review, SPEC 3.6) The ride screen's alarm card while it rings: the alarm's own values (rule A0), the same
 * ones the alarm screen shows (`AlarmActivity`), never the frame's. Words as they were before S1c: the time it shows for
 * your stop and the distance left, else the wake distance.
 */
object AlarmWords {
    /** The calm card's line: "There at <time> · <metres> to go". */
    fun alertLine(s: RideState): String =
        listOfNotNull(s.shownArrival?.let { "There at ${Fmt.time(it)}" }, "${Fmt.metres(s.distance ?: s.wakeMetres)} to go").joinToString(" · ")

    /** The ringing card's line: "Breda in about 850 m." */
    fun wakeLine(s: RideState): String = "${s.leg?.toStop ?: "Your stop"} in about ${Fmt.metres(s.distance ?: s.wakeMetres)}."
}
