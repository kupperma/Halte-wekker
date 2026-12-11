package nl.haltewekker.ride

import nl.haltewekker.travelcore.Calls
import nl.haltewekker.travelcore.LookIn
import nl.haltewekker.travelcore.Num
import nl.haltewekker.travelcore.Start
import nl.haltewekker.travelcore.WatchFrame

/**
 * (travel S2a, SPEC 4.6) The host's side of the start gate (iOS `StartLook.swift`): a look's vehicles as the gate's
 * candidates, each on its own evidence (its own GPS and that fix's own age from this look's judgement, its live times,
 * or its timetable: match-15), the rides just ended and the ride watched for you. The gate (`TC.Start`, `Start.kt`)
 * decides; the places that used to start a ride by themselves (Fastest trip's watching, the region look) send it a look
 * and start only on its `startRide` effect. Plain values, tested in `StartLookTest`.
 */
object StartLook {
    /** m: your fixes are rough when worse than the matcher's 150 m (`WaitStart`'s usable fixes). */
    const val ROUGH_FROM = 150.0

    /**
     * How `c` fits you: by its own GPS in this look (`gpsAge` set: a fix of its own, also an NS one with no age of its
     * own), else its live times, else its timetable. The planned bus by its route alone (`byRoute`) is by its timetable.
     */
    fun evidence(c: WaitStart.Candidate, live: Boolean): LookIn.Evidence = when {
        c.byRoute -> LookIn.Evidence.TIMETABLE
        c.gpsAge != null -> LookIn.Evidence.GPS
        live -> LookIn.Evidence.LIVE
        else -> LookIn.Evidence.TIMETABLE
    }

    /** Whether its own calls get you to the leg's stop: yes, no, or not known (its stops not had). */
    fun calls(reaches: Boolean?): Calls = when (reaches) { true -> Calls.YES; false -> Calls.NO; null -> Calls.UNKNOWN }

    /** Where its evidence came from: NS's train positions, OVapi's positions, or the planner's times (Transitous). */
    fun source(c: WaitStart.Candidate, ns: Boolean): String = if (c.byRoute || c.gpsAge == null) "transitous" else if (ns) "ns" else "ovapi"

    /**
     * One of `WaitStart`'s candidates as the gate's (SPEC 4.6). Every one passed its judgement against your fixes (on its
     * path, going its way), so it is on your road; it moves with you only by its own GPS. `gpsAgeS` is that judgement's
     * own age, null for a position with no age of its own (NS's trains, stamped when fetched: live-14). One that neither
     * takes you on nor heads your way does not fit ("not your way"), as `WaitStart` has it; nor does one of another kind
     * than the planned ride without a sure fix of its own (`WaitStart.Candidate.mayStart`, the night fix of 9 December:
     * on an Intercity, a bus by fixes 70-120 s old).
     */
    fun candidate(c: WaitStart.Candidate, seen: WaitLook.Seen, docked: String?): LookIn.Candidate {
        val ns = c.id in seen.noOwnAge
        val train = seen.trains[c.id] ?: false
        return LookIn.Candidate(
            key = c.id, line = c.line, kind = if (train) "train" else "bus", evidence = evidence(c, c.id in seen.live),
            costS = c.cost.takeIf { it.isFinite() }, fail = fail(c),
            gpsAgeS = if (c.byRoute || ns) null else c.gpsAge?.let { maxOf(0.0, it) }, movesWithYou = !c.byRoute && c.gpsAge != null,
            onYourRoad = true, planned = c.planned || c.byRoute, docked = docked != null && docked == c.id, nearStop = false,
            callsAtTarget = calls(c.reaches), source = source(c, ns))
    }

    /**
     * A vehicle the region look judged (`OnBoardLook.lastJudged`) as the gate's candidate: by its own GPS with that
     * judgement's own age, else its live times, else its timetable; its cost the judgement's. Whether it gets you to the
     * other place is not known at the look (the ways are planned from it when it starts).
     */
    fun judged(j: nl.haltewekker.match.Judgement): LookIn.Candidate {
        val gps = j.evidence?.gps == true
        return LookIn.Candidate(
            key = j.id, line = j.line, kind = if (j.isTrain) "train" else "bus",
            evidence = if (gps) LookIn.Evidence.GPS else if (j.realTime) LookIn.Evidence.LIVE else LookIn.Evidence.TIMETABLE,
            costS = j.cost?.takeIf { it.isFinite() }, gpsAgeS = if (gps) j.evidence?.gpsAge?.takeIf { it.isFinite() }?.let { maxOf(0.0, it) } else null,
            movesWithYou = gps, onYourRoad = j.cost != null, source = if (gps) "ovapi" else "transitous")
    }

    /** The region look's find with no judgement of its own left (a softened pick): by its GPS (age unknown), live times or timetable. */
    fun found(f: OnBoardLook.Found): LookIn.Candidate = LookIn.Candidate(
        key = f.tripId, line = f.line, kind = if (f.isTrain) "train" else "bus",
        evidence = if (f.byGPS) LookIn.Evidence.GPS else if (f.live) LookIn.Evidence.LIVE else LookIn.Evidence.TIMETABLE,
        movesWithYou = f.byGPS, onYourRoad = true, source = if (f.byGPS) "ovapi" else "transitous")

    /** The region look's find for the gate's `startRide` key: the find itself, or one it couldn't tell from it. Null: not in the look. */
    fun foundFor(f: OnBoardLook.Found, key: String, judged: List<nl.haltewekker.match.Judgement>): OnBoardLook.Found? {
        if (key == f.tripId) return f
        val o = f.others.firstOrNull { it.tripId == key } ?: return null
        val j = judged.firstOrNull { it.id == key }
        val gps = j?.evidence?.gps == true
        return OnBoardLook.Found(o.tripId, o.line, o.isTrain, gps, emptyList(), gps || j?.realTime == true)
    }

    /** Why `c` does not fit you, as `WaitStart` judges it; null: it may. */
    fun fail(c: WaitStart.Candidate): String? = when {
        c.reaches == false && c.toward != true -> "not your way"
        !c.mayStart -> OTHER_KIND
        else -> null
    }

    const val OTHER_KIND = "another kind than planned, no sure GPS of its own"

    /**
     * The look's `ready` (SPEC 4.6 LookIn): the place's own rule said yes (`pick`, the one `WaitStart` or the region's
     * count would start) for the gate's best, or for one tied with it, as the gate ranks them (`Start.filter`, `ranked`,
     * `tie`). A start the place's rule gave another one is not ready: the gate never starts a vehicle that rule did not
     * choose (the field log's bunched buses: `WaitStart` on the planned 375, live 30 s off, while the 370 fitted its live
     * times 1 s off; it was the 375).
     */
    fun ready(pick: String?, l: LookIn): Boolean {
        if (pick == null) return false
        val left = Start.ranked(Start.filter(l))
        val best = left.firstOrNull() ?: return false
        return pick == best.key || Start.tie(left).any { it.key == pick }
    }

    /** The trip id of the ride docked in the core's watch frame (`tripId|scheduledDeparture`), else null. */
    fun dockedTrip(w: WatchFrame?): String? = w?.dockedKey?.substringBefore('|')?.takeIf { it.isNotEmpty() }

    /** The watched ride for the long-way flag (rule 6): the one docked in the core's watch frame, with its verdict. */
    fun watched(w: WatchFrame?, line: String): LookIn.Watched? {
        val key = w?.dockedKey?.takeIf { it.isNotEmpty() } ?: return null
        return LookIn.Watched(key, line, w.verdict.key)
    }

    /** m: your fixes' accuracy when only rough ones come (worse than 150 m), else null. */
    fun roughAcc(accuracy: Double?): Double? = accuracy?.takeIf { it.isFinite() && it > ROUGH_FROM }

    /** The keys of the rides just ended (`WaitStart.ended`), in byte order. */
    fun ended(s: Set<String>): List<String> = s.sortedWith { a, b -> Num.compareKeys(a, b) }

    /** The loud ask's title (rule 5.3). */
    const val ASK_TITLE = "Which one are you on?"

    /**
     * The loud "Which one?" (rule 5.3): "The 157 and the 305 both fit where you are. Open Haltewekker and pick yours so
     * your trip starts on the right one." `names`: "bus 157", "Intercity 3000" or a line.
     */
    fun askWords(names: List<String>): String {
        val the = names.map { "the $it" }
        val list = when (the.size) {
            0 -> "two"
            1 -> the[0]
            else -> the.dropLast(1).joinToString(", ") + " and " + the.last()
        }
        return list.replaceFirstChar { it.uppercase() } + (if (the.size > 2) " all" else " both") +
            " fit where you are. Open Haltewekker and pick yours so your trip starts on the right one."
    }

    /** A row's name in the loud ask: "bus 157", or a train's line ("Intercity"). */
    fun name(line: String, isTrain: Boolean): String = if (isTrain) line.ifBlank { "train" } else "bus ${line.ifBlank { "?" }}"
}
