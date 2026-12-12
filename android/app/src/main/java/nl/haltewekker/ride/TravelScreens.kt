package nl.haltewekker.ride

import nl.haltewekker.data.VehicleKind
import nl.haltewekker.travelcore.Change
import nl.haltewekker.travelcore.Frame
import nl.haltewekker.travelcore.Project
import nl.haltewekker.travelcore.RideFrame
import nl.haltewekker.travelcore.RowFrame
import nl.haltewekker.travelcore.Along
import nl.haltewekker.travelcore.Source

/**
 * (travel S1c, SPEC 4.5) What the ride screen, the ride tabs and stops and friends' Wait for me and trip card read for
 * the leg you're on: the frame and its projections (`Project.tab`, `friends`), never the legacy times, words or kind
 * (`LegacyReaderTest.s1c`). Only a frame of this leg counts (`legNo == index + 1`); with none (yet) the surfaces show
 * no time, never another leg's. Pure; the iOS twin is `TravelScreens.swift`.
 */
object TravelScreens {
    /** The frame's ride when it is the leg you're on (`index`, 0-based); else null. */
    fun ride(f: Frame, index: Int): RideFrame? = f.ride?.takeIf { it.legNo == index + 1 }

    /** The vehicle you're on doesn't call at this leg's stop (its own calls, the planned ride too) and no other stop was picked. */
    fun notCalling(r: RideFrame?): Boolean = r?.notCalling == true

    /** The leg's arrival is a live time now (the minutes may be green; "on time" only then). */
    fun live(r: RideFrame?): Boolean = r?.arrival?.source == Source.LIVE

    /** (ride-8) The current tab's delay and label: the same as the lock screen's and the notification's. */
    fun shown(r: RideFrame, now: Double): RideTabs.Shown =
        RideTabs.Shown(Project.late(r.arrival), Project.tab(r, now).label.orEmpty(), r.arrival?.stale == true, !r.notCalling)

    /**
     * (match-12, match-14) How the ride screen says the vehicle is known: by the frame's own kind, line and `how` (its
     * own GPS, by hand, else its times: live ones when the leg's arrival is live), never by the legacy source or the
     * leg's kind. Null before one is known (the screen then says it is looking).
     */
    fun howWords(r: RideFrame?): String? {
        if (r == null || !r.known) return null
        val v = r.vehicle
        val what = if (v.kind == "train") v.line.ifEmpty { "the train" } else if (v.line.isEmpty()) "the bus" else "bus ${v.line}"
        return when (v.how) {
            "hand" -> "On $what (you said so)."
            "gps" -> "Found you on $what."
            else -> if (live(r)) "On $what, by its live times." else "On $what, by its times."
        }
    }

    /** "train" or "bus": the word for the one you're on, or are looking for (every kind but a train is a bus here). */
    fun kindWord(r: RideFrame?, legIsTrain: Boolean): String = if ((r?.vehicle?.kind ?: if (legIsTrain) "train" else "bus") == "train") "train" else "bus"

    /**
     * The line pill's kind by the frame's own kind (a replacement bus is a bus); null kind: the leg's. (S1c review) The
     * frame knows trains and buses only, so its "bus" with the leg's own line on a tram or metro leg is that tram or metro
     * (the planned one, or one of its line): the leg's kind, as before S1c.
     */
    fun pillKind(kind: String?, line: String, legKind: VehicleKind, legLine: String = ""): VehicleKind = when (kind) {
        null -> legKind
        "train" -> VehicleKind.of("", line, true)
        "tram" -> VehicleKind.TRAM
        "metro" -> VehicleKind.METRO
        "bus" -> if ((legKind == VehicleKind.TRAM || legKind == VehicleKind.METRO) && line.trim().equals(legLine.trim(), ignoreCase = true)) legKind
            else VehicleKind.BUS
        else -> VehicleKind.BUS
    }

    /**
     * (rule 2) The vehicle's own stops up to the one NS says it ends at today (`cutAt`, by its station name; the first
     * such stop); all of them with no cut, or a cut stop not among them (as iOS `TravelSnap.ownCalls`).
     */
    fun ownCalls(stops: List<nl.haltewekker.data.TripStop>, cutAt: String?): List<nl.haltewekker.data.TripStop> {
        val c = cutAt ?: return stops
        val k = nl.haltewekker.match.TrainRules.stationKey(c)
        if (k.isEmpty()) return stops
        val i = stops.indexOfFirst { nl.haltewekker.match.TrainRules.stationKey(it.name) == k }
        return if (i < 0) stops else stops.subList(0, i + 1)
    }

    /**
     * Where the vehicle you're on ends while it doesn't call at your stop: the stop NS says it ends at today, else where it
     * goes (`headsign`), else its last stop; with its time there (from its own stops). Null while it calls there.
     */
    fun ownEnd(r: RideFrame?, headsign: String?, stops: List<nl.haltewekker.data.TripStop>): Pair<String, Double?>? {
        if (!notCalling(r)) return null
        val cut = r?.to?.cutAt
        val own = ownCalls(stops, cut)
        val last = own.lastOrNull()
        val at = last?.let { it.arrival ?: it.departure }
        if (cut != null) return cut to at
        val name = headsign?.takeIf { it.isNotBlank() } ?: last?.name ?: return null
        return name to at
    }

    /** (K12, INV-01) The current leg's arrival for friends (`Project.friends`); none when it doesn't call there, or no frame of this leg. */
    fun friendsAt(f: Frame, index: Int): Double? = ride(f, index)?.let { Project.friends(it).eta?.toDouble() }

    /**
     * (travel S1c, K12, INV-01, SPEC 4.5) The leg you're on as friends and the live link send it: the frame's arrival
     * (`Project.friends`/`liveLink`), the page's minutes late (`pageLate`: 0 "on time" only from a live time), and, while
     * the one you're on doesn't call at your stop, where it ends instead (`ownEnd`: NS's cut, else where it goes, else its
     * last stop) with that stop's place when its stops are known. `eta` null: no time (it doesn't call there).
     */
    data class Share(val eta: Double?, val pageLate: Int?, val endsAt: String?, val endPoint: nl.haltewekker.core.GeoPoint?)

    /** [Share] for the leg at `index` (0-based); null without a frame of that leg (no time then, never another leg's). */
    fun share(f: Frame, index: Int, headsign: String?, stops: List<nl.haltewekker.data.TripStop>): Share? {
        val r = ride(f, index) ?: return null
        val p = Project.liveLink(r)
        val end = if (p.to == null) ownEnd(r, headsign, stops) else null
        // the place of its last own call (the cut stop with a cut; none when the cut stop isn't among its stops)
        val cut = r.to.cutAt
        val last = ownCalls(stops, cut).lastOrNull()
        val point = if (end == null || last == null) null
            else if (cut == null || nl.haltewekker.match.TrainRules.stationKey(last.name) == nl.haltewekker.match.TrainRules.stationKey(cut)) last.point
            else null
        return Share(p.eta?.toDouble(), p.pageLate, end?.first, point)
    }

    /**
     * (0.21.30, iOS 0.54.28 `OwnNext`; S1c review) While the one you're on doesn't call at your stop, the hero counts to
     * its own next call: that call (its index among its own calls, its time) and the call before it (its time), up to
     * the stop NS says it ends at today (`cutAt`): never a stop past the cut. (travel S4) By where it is: [ownNextRow].
     */
    data class Next(val index: Int, val name: String, val at: Double, val before: Double?)

    // ------------------------------------------------------------------ travel S4: the frame's stop rows (SPEC 4.10)

    /** A stop still to come as the screens list it: from the frame's rows (lat/lon known), else the frame's next stop. */
    data class Ahead(val name: String, val at: Double?, val lat: Double?, val lon: Double?)

    private fun comes(x: RowFrame) = x.state == Along.NEXT || x.state == Along.AHEAD

    /**
     * (travel S4, ride-2, live-20) The stops between where you got on and your stop still to come, by where the vehicle
     * is (`frame.ride.stops`: next and ahead), never by the clock: a late bus with no live times keeps the stops it hasn't
     * reached. The row you got on at is one while it is next (S4 review fix: the list starts where "Next:" says, the
     * frame's next stop). Without rows (its calls unknown) the frame's next stop alone (not yours); none without a frame.
     */
    fun ahead(r: RideFrame?): List<Ahead> {
        val rows = r?.stops
        if (!rows.isNullOrEmpty()) return rows.filter(::comes).map { Ahead(it.name, it.at?.toDouble(), it.lat, it.lon) }
        return listOfNotNull(r?.nextStop?.takeIf { it.name != r.to.name }?.let { Ahead(it.name, it.at?.toDouble(), null, null) })
    }

    /** The rows still to come after the one you got on at (the bar's dots and its long run start there). */
    private fun afterBoard(rows: List<RowFrame>): List<RowFrame> = rows.drop(1).filter(::comes)

    /** (travel S4) The time of the row you got on at, the start of the leg's bar; null without rows. */
    fun boardAt(r: RideFrame?): Double? = r?.stops?.firstOrNull()?.at?.toDouble()

    /**
     * (travel S4, ride-12) The ride bar's dots: each stop still to come between where you got on and yours, at its share
     * of the road when it, the first row and yours have road metres, else of the time from `start` to `end`; 0..1.
     */
    fun dots(r: RideFrame?, start: Double, end: Double): List<Double> {
        val rows = r?.stops ?: return emptyList()
        if (rows.size < 2) return emptyList()
        val m0 = rows.first().m
        val my = rows.firstOrNull { it.state == Along.YOURS }?.m
        return afterBoard(rows).mapNotNull { x ->
            val f = if (m0 != null && my != null && x.m != null && my > m0) (x.m - m0).toDouble() / (my - m0)
                else x.at?.takeIf { end > start }?.let { (it - start) / (end - start) }
            f?.coerceIn(0.0, 1.0)
        }
    }

    /**
     * (travel S4, as `RideStops.run` over the rows) The first run of [RideStops.GAP_LABEL] or more with no stop, among the
     * stops still to come by where the vehicle is and then yours (`endName` at `end`), from now (or the leg's `start`,
     * before it left): "Tilburg → Breda · no stops · 14 min". Null: none.
     */
    fun longRun(r: RideFrame?, endName: String, start: Double, end: Double, now: Double): RideStops.Run? {
        if (end <= start) return null
        val rows = r?.stops
        val toCome = if (!rows.isNullOrEmpty()) afterBoard(rows).map { Ahead(it.name, it.at?.toDouble(), it.lat, it.lon) } else ahead(r)
        val ahead = toCome.filter { it.at != null && it.at < end }.map { it.name to it.at!! } + (endName to end)
        var prevName: String? = null
        var prevAt = maxOf(start, minOf(now, end))
        for ((n, t) in ahead) {
            if (t - prevAt >= RideStops.GAP_LABEL) return RideStops.Run(prevName, n, Math.floor((t - prevAt) / 60 + 0.5).toInt())
            prevName = n; prevAt = t
        }
        return null
    }

    /** (travel S4, rule 2) The rows up to the stop NS says the vehicle ends at today (by station name); all without a cut. */
    fun ownRows(r: RideFrame?): List<RowFrame> {
        val rows = r?.stops.orEmpty()
        val c = r?.to?.cutAt ?: return rows
        val k = nl.haltewekker.match.TrainRules.stationKey(c)
        if (k.isEmpty()) return rows
        val i = rows.indexOfFirst { nl.haltewekker.match.TrainRules.stationKey(it.name) == k }
        return if (i < 0) rows else rows.subList(0, i + 1)
    }

    /**
     * (travel S4, as [ownNext] over the rows) While the one you're on doesn't call at your stop: its next call by where it
     * is (the first row not passed, up to NS's cut) with its time, and the time of the row before. Null: none to come.
     */
    fun ownNextRow(r: RideFrame?): Next? {
        if (!notCalling(r)) return null
        val own = ownRows(r)
        val i = own.indexOfFirst(::comes)
        if (i < 0) return null
        val at = own[i].at ?: return null
        return Next(i, own[i].name, at.toDouble(), own.getOrNull(i - 1)?.at?.toDouble())
    }

    /**
     * (travel S4) Its own calls still to come while it doesn't call at your stop (up to NS's cut, by where it is), its
     * last one last (alone once it passed the others). Null while it calls there or with fewer than 2 own rows.
     */
    fun ownAhead(r: RideFrame?): List<Ahead>? {
        if (!notCalling(r)) return null
        val own = ownRows(r)
        if (own.size < 2) return null
        return own.dropLast(1).filter(::comes).map { Ahead(it.name, it.at?.toDouble(), it.lat, it.lon) } +
            own.last().let { Ahead(it.name, it.at?.toDouble(), it.lat, it.lon) }
    }

    /** (travel S4, as [ownEnd] over the rows) Where it ends while it doesn't call at your stop, with its time there. */
    fun ownEndRow(r: RideFrame?, headsign: String?): Pair<String, Double?>? {
        if (!notCalling(r)) return null
        val cut = r?.to?.cutAt
        val last = ownRows(r).lastOrNull()
        val at = last?.at?.toDouble()
        if (cut != null) return cut to at
        val name = headsign?.takeIf { it.isNotBlank() } ?: last?.name ?: return null
        return name to at
    }

    /** What the off-plan panel shows under its title (S1c review). */
    enum class OffBody { OFFER, NONE_FOUND, LOOKING, TITLE_ONLY }

    /**
     * (S1c review) The off-plan panel's body: the offer, "none found yet", the spinner only while a look runs
     * (`RideState.offLooking`), else the title alone: the core's "doesn't stop" shows the panel before (or without) a look.
     */
    fun offBody(offer: Boolean, looking: Boolean, none: Boolean): OffBody = when {
        offer -> OffBody.OFFER
        none -> OffBody.NONE_FOUND
        looking -> OffBody.LOOKING
        else -> OffBody.TITLE_ONLY
    }

    /**
     * (S1c review) The current tab's footer while the one you're on doesn't call at your stop: NS's cut in the frame's own
     * words ("This train ends at Tilburg today"), else why there is no change there ("No change at Eindhoven: this train
     * doesn't stop there", `OwnCalls.footer`). Null while it calls there.
     */
    fun footer(r: RideFrame?, legIsTrain: Boolean, stop: String): String? {
        if (!notCalling(r)) return null
        if (r?.to?.cutAt != null) r.words?.let { return it }
        return nl.haltewekker.match.OwnCalls.footer(kindWord(r, legIsTrain) == "train", stop)
    }

    /** The title and the line under it ("Intercity to Zwolle" / "Get off at Tilburg"), by the frame's vehicle. */
    fun headline(r: RideFrame, legTo: String, stayOnTo: String?): Pair<String, String?> =
        nl.haltewekker.match.TrainRules.headline(r.vehicle.title, r.vehicle.headsign, legTo, stayOnTo)

    // ------------------------------------------------------------------ S3a: the next ride and the one trip end

    /**
     * (travel S3a, INV-36, SPEC 4.9) The trip end, door kind: `frame.trip.doorEnd` while the frame is of the leg you're on
     * (`index`, 0-based). Null otherwise, and when the core has none (a missed next ride, a last leg that doesn't call
     * at your stop): no end then, never the plan's or `refreshEta`'s.
     */
    fun doorEnd(f: Frame, index: Int): Double? = f.trip?.takeIf { ride(f, index) != null }?.doorEnd?.toDouble()

    /** (travel S3a) The walk after the last leg in whole minutes, as the frame has it (0 without a trip frame). */
    fun walkAfterMin(f: Frame): Int = f.trip?.let { Math.round(it.walkAfterS / 60.0).toInt() } ?: 0

    /**
     * (travel S3a, INV-13, change-14, ride-5/6) The next ride every surface shows while its change is shown: its leg
     * (0-based) and its departure as the frame has it (`Project.legsS3a`), with its scheduled time. `at` is null when
     * the ride is missed or its time unknown: the surfaces then show no departure for that leg, never the plan's (S3a
     * fix; logs-12, F16). `live`: the time carries a delay of its own to tell (live, or a lent last-live one); `late`
     * the minutes late as a page says them (`Project.pageLate`: 1 or more as they are, 0 only from a live time);
     * `shown` its words (SPEC 4.2: "on time" only from a live time, "last known" for a lent one). Null: no change shown.
     * (travel S3b) Only a counted call (pending, tight) has a departure; a cancelled one is `cancelled`.
     */
    data class NextDep(val leg: Int, val at: Double?, val scheduled: Double?, val live: Boolean, val key: String,
                       val late: Int? = null, val shown: RideTabs.Shown? = null, val cancelled: Boolean = false)

    /**
     * (travel S3a, SPEC 3.6, 4.8) The change section's words, by the frame's change (`Project.changeText`): the guide's own
     * (`miss`, `line`) while the next ride is pending, the core's words once it is missed, none while the change isn't
     * shown (the ride you're on doesn't call at the change stop). Without a ride frame (a ride just restored, or ended)
     * the guide's. The "Your change" panel and the ride notification read the same words.
     *
     * (travel S3b, SPEC 4.8) By the call: a counted one (pending, tight) has the guide's line and never a miss; one that
     * offers a ride instead (missed, cancelled, maybe) is the miss, in the core's words; look out and made are the line,
     * in the core's words (`Change.words`, through `Project.changeText`).
     */
    data class ChangeWords(val miss: String?, val line: String?)

    fun changeWords(f: Frame, miss: String?, line: String?): ChangeWords {
        if (f.ride == null) return ChangeWords(miss, line)
        val w = TravelHost.guard("change words") { Project.changeText(f, miss ?: line) } ?: return ChangeWords(null, null)
        val c = f.change ?: return ChangeWords(miss, line)
        return when (c.call) {
            in Change.COUNTED -> ChangeWords(null, line)
            in Change.OFFERS -> ChangeWords(w, null)
            else -> ChangeWords(null, w)
        }
    }

    fun nextDep(f: Frame): NextDep? {
        val c = f.change ?: return null
        if (!c.showChange) return null
        val at = Project.legsS3a(f).tabs.dep
        val d = c.ride.dep?.takeIf { at != null }
        val told = d != null && (d.source == Source.LIVE || d.source == Source.LAST_LIVE || d.source == Source.LATE)
        return NextDep(c.toLeg - 1, at?.toDouble(), d?.scheduled?.toDouble(), told, c.ride.key,
            late = if (told) Project.pageLate(d!!.delayMin, d.source == Source.LIVE) else null,
            shown = if (c.missed) RideTabs.Shown(null, "missed")
                else if (c.call == Change.CANCELLED) RideTabs.Shown(null, "cancelled")
                else d?.let { RideTabs.Shown(it.delayMin, it.label, stale = it.source == Source.LAST_LIVE) },
            // (travel S3b, change-6, INV-15) cancelled by the core (its board row too): struck, never to come
            cancelled = c.call == Change.CANCELLED)
    }
}
