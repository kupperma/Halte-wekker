package nl.haltewekker.travelcore

/**
 * TCLog (SPEC Appendix B, iOS `TC.Log`): the core's field-log lines, `ride` kind, no coordinates; only lines, short
 * trip labels (`line·last4`) and local clock text from the event's own `tz`.
 */
object Log {
    /** S1a: the watched anchor moved 60 s or more from the one last logged: `ride dock · clock 18:38 (was 18:08) · 306·0002`. */
    fun clock(anchor: Double, was: Double, tz: Int, line: String): String =
        "ride dock · clock ${Num.hhmm(anchor, tz)} (was ${Num.hhmm(was, tz)}) · $line"

    /** S1a: the old rule (first anchor + 20 min) would have stopped here; the core keeps watching. Once per docked key. */
    fun keepsWatching(line: String): String = "ride dock · keeps watching · $line may be late"

    /** A repaired violation, once per (key, INV): `ride guard · INV-05 305·0001 · verdict toCome · keeps watching`. */
    fun guard(inv: String, label: String, detail: String, repair: String): String = "ride guard · $inv $label · $detail · $repair"
}
