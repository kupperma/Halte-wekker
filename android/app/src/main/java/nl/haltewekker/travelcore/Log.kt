package nl.haltewekker.travelcore

/**
 * TCLog (SPEC Appendix B, iOS `TC.Log`): the core's field-log lines, `ride` kind, no coordinates; only lines, short
 * trip labels (`line·last4`) and local clock text from the event's own `tz`.
 */
object Log {
    /** S1a: the watched anchor moved 60 s or more from the one last logged: `ride dock · clock 16:10 (was 15:40) · 306·0002`. */
    fun clock(anchor: Double, was: Double, tz: Int, line: String): String =
        "ride dock · clock ${Num.hhmm(anchor, tz)} (was ${Num.hhmm(was, tz)}) · $line"

    /** S1a: the old rule (first anchor + 20 min) would have stopped here; the core keeps watching. Once per docked key. */
    fun keepsWatching(line: String): String = "ride dock · keeps watching · $line may be late"

    /**
     * S1a (Android): `RideService` asked about a watched way's own trip (SPEC 4.4, Appendix B): `ride dock · fresh
     * 305·0001 15:40 live` (its time at your stop; `timetable` when the answer has no live time, `cancelled` when it's
     * cancelled there). One line per ask, at most one a minute per way.
     */
    fun fresh(label: String, at: Double, tz: Int, cancelled: Boolean, live: Boolean): String =
        "ride dock · fresh $label ${Num.hhmm(at, tz)} ${if (cancelled) "cancelled" else if (live) "live" else "timetable"}"

    /** A repaired violation, once per (key, INV): `ride guard · INV-05 305·0001 · verdict toCome · keeps watching`. */
    fun guard(inv: String, label: String, detail: String, repair: String): String = "ride guard · $inv $label · $detail · $repair"

    /** S1b: a vehicle's log label, `line·last4` of its trip id (`?·…` without a line); never the whole id. */
    fun label(line: String, key: String): String = "${line.ifEmpty { "?" }}·${short(key)}"

    /** A trip id's last four characters, for the log. */
    fun short(id: String): String = id.takeLast(4)

    /**
     * S1b (SPEC 4.3 rule 5): a time or the calls of another owner, call or stop were dropped, once per (key, kind,
     * owner): `ride guard · INV-02 owner 0517 ≠ 2044` (kind `owner`, `call`, `stop` or `calls`; ids by their last four).
     */
    fun inv02(kind: String, owner: String, vehicleKey: String): String = "ride guard · INV-02 $kind owner ${short(owner)} ≠ ${short(vehicleKey)}"

    /** S1u (rule 13, Appendix B `ride edit ·`): `ride edit · wayOn → 's-Hertogenbosch · IC·0001 doesn’t call at Eindhoven · by engine`. */
    fun wayOn(short: String, label: String, stop: String): String = "ride edit · wayOn → $short · $label doesn’t call at $stop · by engine"

    /** S1b (SPEC 4.3 rule 12): `ride guard · INV-03 IC·0001 doesn’t call at Eindhoven · no countdown`, once per key. */
    fun inv03(label: String, stop: String): String = "ride guard · INV-03 $label doesn’t call at $stop · no countdown"

    /**
     * S1b (SPEC 4.3 rule 12, Appendix B): the frame's arrival against the legacy one, when they differ 60 s or more or
     * the source changes, at most once a minute per key: `ride truth · leg 2/3 IC·0002 → Breda 15:55 live 40 s · was 16:12`.
     */
    fun truth(f: RideFrame, label: String, was: Double?): String {
        val a = f.arrival
        val shown = if (a == null) "no time" else {
            val age = a.ageS?.takeIf { a.source == Source.LIVE || a.source == Source.LAST_LIVE }?.let { " $it s" } ?: ""
            "${Num.hhmm(a.at.toDouble(), f.tz)} ${a.source.key}$age"
        }
        val w = was?.let { " · was ${Num.hhmm(it, f.tz)}" } ?: ""
        return "ride truth · leg ${f.legNo}/${f.legCount} $label → ${f.to.short} $shown$w"
    }

    /** S2a: `ride gate · start 305·0001 · E3` (once per key and why). */
    fun gateStart(label: String, why: String): String = "ride gate · start $label · $why"

    /** S2a: `ride gate · refuse 3·0001 · a bus on rough fixes ±1103 m` (rule 1, once per key and why). */
    fun gateRefuse(label: String, why: String): String = "ride gate · refuse $label · $why"

    /** S2a: `ride gate · ask 305·0001 vs 157·0003 · equal fit 9 s` (once per tied set; no gap when a cost is unknown). */
    fun gateAsk(labels: List<String>, gapS: Long?): String =
        "ride gate · ask ${labels.joinToString(" vs ")} · equal fit" + (gapS?.let { " $it s" } ?: "")

    /** S2a: `ride gate · ask loud · 2 go different ways` (once per tied set). */
    fun gateLoud(why: String): String = "ride gate · ask loud · $why"

    /** S2a: `ride gate · refused 306·0004 · a long way round` (the host's start path said no; one line per refusal). */
    fun gateRefused(label: String, why: String): String = "ride gate · refused $label · $why"

    /** S2b rule 8: `ride gate · far start 305·0001 · its stop 2400 m` (the far-start ask, once per key). */
    fun gateFar(label: String, metres: Double): String = "ride gate · far start $label · its stop ${Num.round(metres)} m"
}
