package nl.haltewekker.ride

import kotlin.math.floor

/**
 * (0.21.14, iOS 0.54.12 `RideTabs`, concept V2 "A tab per leg") The ride screen's legs as tabs: Bus 305 | IC | Bus 4, each
 * with its live state under it (live / on time / +2 / timetable, or what NS says: Cancelled, Ends early, Short train),
 * the selected one's panel with that leg's notices (`TrainNotice` words), the change after it (minutes, platform A → B,
 * orange when tight by the change rule, passed in as `tightAfter`) and the trip's final arrival. The current leg's tab is
 * selected unless you picked another on this leg; the selection moves on with the trip. Pure; both apps against
 * docs/ride-tabs-vectors.json.
 */
object RideTabs {
    /** What NS says about a leg's train, in words (`TrainNotice.line`), with its warning flag (`TrainNotice.warns`). */
    data class Notice(val kind: String, val text: String, val warn: Boolean)

    /** One leg as the tabs take it. Times in seconds since 1970. */
    data class LegIn(
        val train: Boolean, val line: String, val name: String, val from: String, val to: String,
        val dep: Double? = null, val schedDep: Double? = null, val arr: Double? = null, val schedArr: Double? = null,
        val live: Boolean = false, val tracked: Boolean = false, val cancelled: Boolean = false,
        val depPlatform: String? = null, val arrPlatform: String? = null, val walkBefore: Int = 0,
        val notices: List<Notice> = emptyList(), val sizeText: String? = null, val sizeWarn: Boolean = false,
        val stand: String? = null, val alternative: String? = null, val tightAfter: Boolean = false,
        /** (travel S1c, ride-8) The leg you're on: the frame's delay and label (`Project.tab`, as iOS); null: its own times. */
        val shown: Shown? = null,
        /** (Berlin, 0.24.0) The leg is in Germany (`Country.onlyGermany` of its from and to): no NS in its words. */
        val german: Boolean = false,
    )

    /**
     * (travel S1c) The current leg's delay and label as the frame has them: minutes late only from a live, last live or
     * late time (`Project.late`); the label of SPEC 4.2 ("on time" only for a live one); `stale`: a last live time;
     * `calling`: it calls at your stop (false: "Doesn't stop", no time and no lateness).
     */
    data class Shown(val delay: Int?, val label: String, val stale: Boolean = false, val calling: Boolean = true)

    enum class Tone(val key: String) { LIVE("live"), OK("ok"), LATE("late"), MUTED("muted"), WARN("warn"), DONE("done") }

    data class Tab(val chip: String, val train: Boolean, val at: String, val state: String, val tone: Tone, val struck: Boolean,
                   val selected: Boolean, val aria: String)

    data class Banner(val kind: String, val title: String, val detail: String?, val warn: Boolean)

    data class Change(val minutes: Int, val text: String, val warn: Boolean)

    // selection

    /** The tab to show: the one you picked while on this leg (`pickedOn` the leg index then), else the current leg's. */
    fun selected(current: Int, count: Int, picked: Int?, pickedOn: Int?): Int {
        if (count <= 0) return 0
        val cur = current.coerceIn(0, count - 1)
        if (picked == null || pickedOn == null || pickedOn != current || picked < 0 || picked >= count) return cur
        return picked
    }

    // the live state

    /** (0.21.28, iOS 0.54.26) The leg you're on: `tracked` (followed by its own live position) and `live` (its times are
     *  live). A train has no live position, so it goes by its times (`BY_TIMES`), but its time at your stop can still be
     *  NS's live one: 9 December iOS said "NS live times · on time" at 08:50 and "now · timetable" on board. */
    fun onBoard(tracked: Boolean, liveTimes: Boolean): Pair<Boolean, Boolean> = tracked to (tracked || liveTimes)

    /** Minutes late (negative: early; 0 when not live). The current leg by its arrival, one still to come by its departure. */
    fun late(l: LegIn, current: Boolean): Int {
        if (current) l.shown?.let { return if (it.calling) it.delay ?: 0 else 0 }
        if (!l.live) return 0
        val byArr = mins(l.arr, l.schedArr)
        val byDep = mins(l.dep, l.schedDep)
        return (if (current) byArr ?: byDep else byDep ?: byArr) ?: 0
    }

    private fun mins(a: Double?, b: Double?): Int? = if (a == null || b == null) null else Math.round((a - b) / 60).toInt()

    private fun has(l: LegIn, kind: String, warnOnly: Boolean = false): Notice? = l.notices.firstOrNull { it.kind == kind && (!warnOnly || it.warn) }

    fun isCancelled(l: LegIn) = l.cancelled || has(l, "cancelled") != null
    fun isShort(l: LegIn) = l.sizeWarn || has(l, "shorter") != null

    /** The words under a tab and their tone (as iOS). */
    /** (0.21.30, iOS 0.54.28) `now`: a leg before the current one whose ride still leaves later is "skipped", never
     *  "done" (field, 9 December 17:40: "141 17:53 done", `OwnCalls.legDone`). */
    fun state(l: LegIn, index: Int, current: Int, now: Double? = null): Pair<String, Tone> {
        if (index < current) return if (nl.haltewekker.match.OwnCalls.legDone(index, current, l.dep, now)) "done" to Tone.DONE else "skipped" to Tone.MUTED
        if (isCancelled(l)) return "Cancelled" to Tone.WARN
        if (has(l, "endsEarly", warnOnly = true) != null) return "Ends early" to Tone.WARN
        // (travel S3a fix) the next ride's words come from the frame too (`TravelScreens.nextDep`)
        val shown = l.shown?.takeIf { index >= current }
        if (shown != null && !shown.calling) return "Doesn’t stop" to Tone.WARN
        val m = late(l, index == current)
        if (m >= 1) return "+$m" to Tone.LATE
        if (isShort(l)) return "Short train" to Tone.WARN
        if (index == current && l.tracked) return "live" to Tone.LIVE
        if (shown != null) return shownState(shown)
        if (l.live) return "on time" to Tone.OK
        return "timetable" to Tone.MUTED
    }

    /**
     * (travel S1c) The current leg's words from the frame's label: "on time" (a live time), "2 early", "timetable",
     * "planned"; with no label (a delay already said as +N, or a last live time with no lateness) "last known" for a
     * stale one, else "estimate". Never "on time" from a time that isn't live (as iOS).
     */
    fun shownState(s: Shown): Pair<String, Tone> = when {
        s.label == "on time" -> "on time" to Tone.OK
        s.label.endsWith(" early") -> s.label to Tone.OK
        s.label.isNotEmpty() && !s.label.startsWith("+") -> s.label to Tone.MUTED
        else -> (if (s.stale) "last known" else "estimate") to Tone.MUTED
    }

    fun chip(l: LegIn) = l.line.ifEmpty { if (l.train) "Train" else "Bus" }

    fun tabs(legs: List<LegIn>, current: Int, selected: Int, clock: (Double) -> String, now: Double? = null): List<Tab> = legs.mapIndexed { k, l ->
        val (st, tone) = state(l, k, current, now)
        val at = if (k == current) "now" else l.dep?.let(clock) ?: "–"
        val whenWords = if (k == current) "riding now" else l.dep?.let { "at ${clock(it)}" } ?: "time not known"
        Tab(chip(l), l.train, at, st, tone, isCancelled(l), k == selected, "${l.name}, $whenWords, $st")
    }

    // the panel

    fun title(l: LegIn) = "${l.name} to ${l.to}"

    fun sub(l: LegIn, index: Int, current: Int, now: Double, gps: Int?): String {
        val way = "${l.from} → ${l.to}"
        if (index == current) return gps?.let { "$way · GPS ±$it m" } ?: way
        if (index < current || isCancelled(l)) return way
        val d = l.dep ?: return way
        val m = floor((d - now) / 60).toInt()
        val src = if (l.shown?.stale == true) "last known times" else if (l.live) liveWords(l.train, l.german) else "times from the timetable"
        return if (m >= 1) "leaves in $m min · $src" else "$way · $src"
    }

    /**
     * (Berlin, 0.24.0, iOS 0.57.0) A live leg's source in words: "NS live times" for a train (Dutch or Belgian, as
     * before), "live times" for a bus and for a German leg (NS knows nothing of it). docs/germany-vectors.json `liveWords`.
     */
    fun liveWords(train: Boolean, german: Boolean): String = if (train && !german) "NS live times" else "live times"

    fun banners(l: LegIn, current: Boolean, clock: (Double) -> String): List<Banner> {
        val out = ArrayList<Banner>()
        if (isCancelled(l)) {
            out += Banner("cancelled", "Cancelled", l.alternative ?: "This ${if (l.train) "train" else "bus"} doesn’t run. Find another way on the trip page.", true)
            return out
        }
        has(l, "endsEarly")?.let { out += Banner("endsEarly", it.text, null, it.warn) }
        val m = late(l, current)
        if (m >= 1) out += Banner("late", "+$m min", lateDetail(l, current, clock), true)
        if (isShort(l)) {
            val n = has(l, "shorter")
            val title = if (l.sizeWarn) l.sizeText ?: "Short train" else n?.text ?: "Short train"
            var detail = l.stand
            if (l.sizeWarn && n != null) detail = listOfNotNull(n.text, l.stand).joinToString(" · ")
            out += Banner("short", title, detail, true)
        }
        for (n in l.notices) if (n.kind in listOf("busy", "warning", "info")) out += Banner(n.kind, n.text, null, n.warn)
        return out
    }

    private fun lateDetail(l: LegIn, current: Boolean, clock: (Double) -> String): String? {
        if (current && l.arr != null) return "There at ${clock(l.arr)}" + (l.schedArr?.let { " (was ${clock(it)})" } ?: "")
        val d = l.dep ?: return null
        return "Leaves at ${clock(d)}" + (l.schedDep?.let { " (was ${clock(it)})" } ?: "")
    }

    // the change, the end

    fun change(a: LegIn, b: LegIn): Change? {
        val arr = a.arr ?: return null
        val dep = b.dep ?: return null
        val m = floor((dep - arr) / 60).toInt()
        val parts = mutableListOf(if (m < 0) "It leaves before you’re there" else "Change $m min")
        platforms(a.arrPlatform, b.depPlatform)?.let { parts += it }
        if (b.walkBefore > 0) parts += "${b.walkBefore} min walk"
        return Change(m, parts.joinToString(" · "), a.tightAfter || m < 0 || isCancelled(b))
    }

    /** (Improve wave 1, B18) A stand's name as the tabs show it: a German bay's "Pos. 16" reads "16" (`ChangeGuide.stand`). */
    fun stand(track: String?, german: Boolean): String? = ChangeGuide.stand(track, german)

    fun platforms(a: String?, b: String?): String? {
        val x = a?.trim()?.ifEmpty { null }
        val y = b?.trim()?.ifEmpty { null }
        return when {
            x != null && y != null -> if (x == y) "same platform $x" else "$x → $y"
            y != null -> "to $y"
            x != null -> "from $x"
            else -> null
        }
    }

    fun end(walk: Int, place: String, at: Double?, clock: (Double) -> String): String {
        val there = at?.let { "there at ${clock(it)}" } ?: ""
        if (walk > 0) return if (there.isEmpty()) "Walk $walk min to $place" else "Walk $walk min to $place · $there"
        return if (there.isEmpty()) place else "T" + there.drop(1)
    }

    fun nextTag(minutes: Int, live: Boolean): Pair<String, Boolean> =
        if (minutes <= 0) "now" to live else "next · in $minutes min" to (live && minutes <= 10)

    fun greenMinutes(minutes: Int?, live: Boolean) = minutes != null && live && minutes <= 10

    /** Where to stand along the platform: the platform letters the train covers ("Stand at B–C"); null: no letters there. */
    fun stand(start: Double, end: Double, letters: List<Pair<String, Double>>): String? {
        val inside = letters.filter { it.second >= start - 0.03 && it.second <= end + 0.03 }.sortedBy { it.second }
        val a = inside.firstOrNull() ?: return null
        val b = inside.last()
        return if (a.first == b.first) "Stand at ${a.first}" else "Stand at ${a.first}–${b.first}"
    }

    // a demo, to see each state

    enum class Demo(val key: String) { NORMAL("normal"), LATE("late"), SHORT("short"), CANCELLED("cancelled"), ENDS_EARLY("endsEarly") }

    fun demoLegs(first: LegIn, state: Demo, now: Double, clock: (Double) -> String): List<LegIn> {
        val arr = first.arr ?: (now + 150)
        var ic = LegIn(true, "IC", "Intercity", first.to, "Breda", dep = arr + 16 * 60, schedDep = arr + 16 * 60, arr = arr + 47 * 60,
            schedArr = arr + 47 * 60, live = true, depPlatform = "5", arrPlatform = "7", walkBefore = 4)
        val bus = LegIn(false, "4", "Bus 4", "Breda Station", "Nassausingel", dep = arr + 55 * 60, schedDep = arr + 55 * 60, arr = arr + 63 * 60,
            depPlatform = "D", walkBefore = 3)
        ic = when (state) {
            Demo.NORMAL -> ic
            Demo.LATE -> ic.copy(dep = ic.schedDep!! + 180, arr = ic.schedArr!! + 180, tightAfter = true)
            Demo.SHORT -> ic.copy(sizeText = "Short train · 4 carriages · 302 seats", sizeWarn = true, stand = "Stand at B–C",
                notices = listOf(Notice("shorter", "Shorter train, extra busy and may be full", true)))
            Demo.CANCELLED -> ic.copy(cancelled = true, alternative = "Next: Intercity at ${clock(ic.dep!! + 30 * 60)} from platform 5")
            Demo.ENDS_EARLY -> ic.copy(notices = listOf(Notice("endsEarly", "Ends at Tilburg (broken-down train) — you need another train to Breda", true)))
        }
        return listOf(first.copy(tightAfter = false), ic, bus)
    }
}
