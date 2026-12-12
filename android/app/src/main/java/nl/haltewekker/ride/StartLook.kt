package nl.haltewekker.ride

import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.travelcore.Calls
import nl.haltewekker.travelcore.LookIn
import nl.haltewekker.travelcore.Num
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
     * (S2b review, live-14) `noOwnAge`: its GPS came from NS's train positions, stamped when fetched (`OnBoardLook.
     * lastNoOwnAge`, `RideChoice.noOwnAge`): no age of its own, so never E3 (INV-09), as `WaitLook`'s `noOwnAge` in [candidate].
     */
    fun judged(j: nl.haltewekker.match.Judgement, noOwnAge: Boolean = false): LookIn.Candidate {
        val gps = j.evidence?.gps == true
        return LookIn.Candidate(
            key = j.id, line = j.line, kind = if (j.isTrain) "train" else "bus",
            evidence = if (gps) LookIn.Evidence.GPS else if (j.realTime) LookIn.Evidence.LIVE else LookIn.Evidence.TIMETABLE,
            costS = j.cost?.takeIf { it.isFinite() },
            gpsAgeS = if (gps && !noOwnAge) j.evidence?.gpsAge?.takeIf { it.isFinite() }?.let { maxOf(0.0, it) } else null,
            movesWithYou = gps, onYourRoad = j.cost != null, source = if (gps) (if (noOwnAge) "ns" else "ovapi") else "transitous")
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

    /**
     * m: you this close to the ride's first stop: a vehicle that fits you is at your stop (rule 7's `nearStop`). (S2b
     * review) One definition on both platforms: iOS took this one in its S2b fix pass (`BoardAsk.gateNearStop`,
     * `GatePick.nearStop`), per candidate.
     */
    const val NEAR_STOP = 300.0

    /**
     * (travel S2b rule 7, dock-11) Whether `c` is at your stop, for the boarding vehicle: next to you by its own GPS (it
     * moves with you), or fitting you while you are within [NEAR_STOP] of the ride's first stop (`toStop`, null: not
     * known). Never by your speed alone: a candidate is needed.
     */
    fun nearStop(c: LookIn.Candidate, toStop: Double?): Boolean =
        (c.evidence == LookIn.Evidence.GPS && c.movesWithYou) || (toStop != null && toStop.isFinite() && toStop >= 0 && toStop <= NEAR_STOP)

    /** The candidates with rule 7's `nearStop` set. */
    fun withNearStop(cs: List<LookIn.Candidate>, toStop: Double?): List<LookIn.Candidate> = cs.map { it.copy(nearStop = nearStop(it, toStop)) }

    // ------------------------------------------------------------------ (S2b review) in-ride looks

    /** m and s: iOS `goesAhead`'s limits: the trip's call nearest the target within this, not passed more than this ago. */
    const val CALL_NEAR = 1500.0
    const val CALL_PASSED = 120.0
    const val NOT_YOUR_WAY = "not your way"
    const val NOT_PLANNED_NEXT = "not the next leg's planned ride"

    /**
     * (travel S2b review, SPEC 4.6 callsAtTarget; iOS `TripManager.goesAhead`) Whether a trip's own calls (in order, with
     * their times) take you to `target`, the leg's stop: its timed call nearest the target is within 1500 m, not passed
     * more than 2 minutes ago, and not behind the call nearest you (`here`). No calls known (fewer than two) or no
     * target: not known. Calls with no times at all: yes (the match is trusted, as iOS).
     */
    fun callsAt(calls: List<nl.haltewekker.match.TrainRules.Call>, target: GeoPoint?, here: GeoPoint?, now: Double): Calls {
        if (target == null || calls.size < 2) return Calls.UNKNOWN
        val timed = calls.filter { it.arrival != null }
        if (timed.isEmpty()) return Calls.YES
        val ti = timed.indices.minByOrNull { Geo.metres(timed[it].p, target) } ?: return Calls.UNKNOWN
        if (Geo.metres(timed[ti].p, target) >= CALL_NEAR) return Calls.NO
        if (timed[ti].arrival!! < now - CALL_PASSED) return Calls.NO
        if (here != null) {
            val hi = timed.indices.minByOrNull { Geo.metres(timed[it].p, here) }
            if (hi != null && hi > ti) return Calls.NO
        }
        return Calls.YES
    }

    /**
     * (travel S2b review) An in-ride look's rows with whether each one's own calls take you to the leg's stop (`callsOf`,
     * from the trip answers already kept: no new ask), so rule 5.2 can start the first of rows that all call there. A row
     * that does not is "not your way" (iOS `rideLook`), except the host's own pick (`pick`): the vehicle you are on that
     * skips your stop is the K15 case the ride handles once it is set (its own calls, the way on).
     */
    fun withCalls(cs: List<LookIn.Candidate>, pick: String?, callsOf: (String) -> Calls): List<LookIn.Candidate> = cs.map { c ->
        val k = callsOf(c.key)
        if (k == Calls.NO && c.key != pick) c.copy(callsAtTarget = k, fail = c.fail ?: NOT_YOUR_WAY) else c.copy(callsAtTarget = k)
    }

    /**
     * (travel S2b review) A `nextLeg` look starts only on the next leg's planned ride (`runRide` refuses any other key),
     * and is sent only when the host's own rule found you on it (on its road, by its own GPS, or settled on it): its row
     * comes first, the others on your road do not fit ("not the next leg's planned ride"), so a better-ranked other row
     * is not a tie that holds the next leg back for two more looks (U4 would start the planned one at the 3rd anyway).
     * Without its row in the look, the rows as they are.
     */
    fun nextLegRows(cs: List<LookIn.Candidate>, planned: String): List<LookIn.Candidate> {
        if (cs.none { it.key == planned }) return cs
        return cs.map { if (it.key == planned) it else it.copy(fail = it.fail ?: NOT_PLANNED_NEXT) }
    }

    /** Why `c` does not fit you, as `WaitStart` judges it; null: it may. */
    fun fail(c: WaitStart.Candidate): String? = when {
        c.reaches == false && c.toward != true -> "not your way"
        !c.mayStart -> OTHER_KIND
        else -> null
    }

    const val OTHER_KIND = "another kind than planned, no sure GPS of its own"

    /** m: two stops this close (or of one name) are one stop to get off at. */
    const val SAME_STOP = 150.0

    /** Where a row's way to the other place gets you off (its first ride on that vehicle). */
    data class Alight(val name: String, val lat: Double? = null, val lon: Double? = null)

    /** Whether two ways get you off at one stop: the same name, or within 150 m. */
    fun sameStop(a: Alight, b: Alight): Boolean {
        if (a.name.isNotBlank() && a.name.trim().equals(b.name.trim(), ignoreCase = true)) return true
        if (a.lat == null || a.lon == null || b.lat == null || b.lon == null) return false
        return Geo.metres(GeoPoint(a.lat, a.lon), GeoPoint(b.lat, b.lon)) <= SAME_STOP
    }

    /**
     * (travel S2a fix, SPEC 4.6 callsAtTarget) The region look's rows with whether each gets you off where the place's own
     * pick does: `ways` maps a trip id to where its way to `dest` gets you off (null: the plan has no way on it, so it does
     * not fit: "no way to School on it"). The pick's stop is the target: a row off at it calls there (yes), one off
     * elsewhere not (no). Rows not in `ways` (not asked, or the plan failed) stay unknown, as does every row while the
     * pick has no way of its own: the gate then asks loudly rather than start one that may go elsewhere.
     */
    fun regionRows(cs: List<LookIn.Candidate>, pick: String?, ways: Map<String, Alight?>, dest: String): List<LookIn.Candidate> {
        val target = pick?.let { ways[it] }
        return cs.map { c ->
            when {
                c.key !in ways -> c
                ways[c.key] == null -> c.copy(fail = c.fail ?: "no way to $dest on it")
                target == null -> c
                else -> c.copy(callsAtTarget = if (sameStop(target, ways[c.key]!!)) Calls.YES else Calls.NO)
            }
        }
    }

    /**
     * (travel S2b, carried over from S2a; iOS `GatePick.dockedRow`) The dock's ride as a row of a watching look the
     * matcher left it out of, while the dock holds it (`DockHold`): by its timetable (E1), on your road by that hold,
     * docked (and planned when the way watched starts with it). Its calls are not known here.
     */
    fun dockedRow(key: String, line: String, isTrain: Boolean, planned: Boolean): LookIn.Candidate =
        LookIn.Candidate(key = key, line = line, kind = if (isTrain) "train" else "bus", evidence = LookIn.Evidence.TIMETABLE,
            onYourRoad = true, planned = planned, docked = true, source = "transitous")

    /**
     * (travel S2b, carried over from S2a; iOS `GatePick.held`, the field ride of the line 2 against the docked 370, iOS
     * 0.54.29) The dock held the 370 (you at its stop as it was due) and the look started the 2, fitting by its live times
     * alone; you were on the 370. While the dock holds its ride (`held`: `DockHold` waiting, or boarding at vehicle speed
     * by its stop around its time) and the gate's best is another line without its own GPS moving with you (below E3),
     * the docked row is the place's pick: the gate runs the two as a tie (`Start.group`), "Which one?" asks, and an
     * unanswered ask starts the docked one at the 3rd look (U4). Null: not that case (nothing held, the docked ride not a
     * fitting row or the best itself, the best on its own GPS, or the same line).
     */
    fun held(l: LookIn, docked: String?, held: Boolean): String? {
        if (!held || docked == null) return null
        val row = l.candidates.firstOrNull { it.key == docked } ?: return null
        if (row.fail != null || nl.haltewekker.travelcore.Start.hardRefusal(row, l) != null) return null
        val best = nl.haltewekker.travelcore.Start.ranked(nl.haltewekker.travelcore.Start.filter(l)).firstOrNull() ?: return null
        if (best.key == docked || nl.haltewekker.travelcore.Start.level(best) >= 3 || WaitStart.sameLine(best.line, row.line)) return null
        return docked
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
     * The loud "Which one?" (rule 5.3), iOS's words: "The bus 157 and the bus 305 both fit where you are. Pick yours so
     * your trip starts on the right one." `names`: "bus 157", "Intercity" or a line. Each row is a button that picks it
     * (`button`).
     */
    fun askWords(names: List<String>): String {
        val the = names.map { "the $it" }
        val list = when (the.size) {
            0 -> "two"
            1 -> the[0]
            else -> the.dropLast(1).joinToString(", ") + " and " + the.last()
        }
        return list.replaceFirstChar { it.uppercase() } + (if (the.size > 2) " all" else " both") +
            " fit where you are. Pick yours so your trip starts on the right one."
    }

    /** A row's name in the loud ask: "bus 157", or a train's line ("Intercity"). */
    fun name(line: String, isTrain: Boolean): String = if (isTrain) line.ifBlank { "train" } else "bus ${line.ifBlank { "?" }}"

    /** A row's button on the loud ask: "Bus 157", "Intercity". */
    fun button(line: String, isTrain: Boolean): String = name(line, isTrain).replaceFirstChar { it.uppercase() }

    /** A notification holds at most this many buttons: the loud ask's first rows (rule 4's order). */
    const val MAX_BUTTONS = 3
}
