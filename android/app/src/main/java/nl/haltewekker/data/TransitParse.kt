package nl.haltewekker.data

import nl.haltewekker.core.PlaceSearchCore

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.core.Polyline
import nl.haltewekker.core.a
import nl.haltewekker.core.b
import nl.haltewekker.core.d
import nl.haltewekker.core.o
import nl.haltewekker.core.obj
import nl.haltewekker.core.s
import nl.haltewekker.core.t
import nl.haltewekker.core.text
import java.util.UUID

/**
 * Transitous's (MOTIS) answers read into the app's models: a port of the parsing in iOS `Transit.swift`. Pure: no
 * network, so every rule is unit-tested on saved answers.
 */
object TransitParse {
    fun json(body: String): JsonElement? = try { Json.parseToJsonElement(body) } catch (_: Exception) { null }

    fun isTrainMode(mode: String) = !(mode.contains("BUS") || mode.contains("COACH"))

    fun isRailStop(modes: List<String>) = nl.haltewekker.core.StopRail.railToday(modes)

    /** "IC", "ICD", "SPR", else the first four letters (iOS `Transit.trainLabel`); (0.19.3) `LineLabel.trainLabel`. */
    fun trainLabel(n: String): String = LineLabel.trainLabel(n)

    /** (0.19.3) A leg's or a departure's chip label, never "?" (`LineLabel.label`; improve wave 1 B13: a German feed's
     *  short name through `LineLabel.germanShort`). */
    internal fun lineOf(o: JsonObject, mode: String, train: Boolean): String =
        LineLabel.label(mode, train, o.s("routeShortName"), o.s("displayName"), o.s("routeLongName"), o["tripShortName"].text,
            o.s("agencyName"), o.s("tripId"))

    // MARK: plan (/v5/plan)

    /** (A8.1) a piece of a planned trip's route: a walk or a ride, its shape. */
    data class Shape(val points: List<GeoPoint>, val walk: Boolean, val line: String, val mode: String)

    /** The planned trips' routes by `DoorTrip.id` (bounded; filled by `parseItinerary`). */
    val routes = java.util.concurrent.ConcurrentHashMap<String, List<Shape>>()

    fun parseItinerary(it: JsonObject): DoorTrip? {
        val legs = it.a("legs").mapNotNull { it.obj }
        val rides = ArrayList<Ride>()
        for ((i, l) in legs.withIndex()) {
            val mode = l.s("mode") ?: ""
            if (mode == "WALK") continue
            val train = isTrainMode(mode)
            val from = l.o("from") ?: JsonObject(emptyMap())
            val to = l.o("to") ?: JsonObject(emptyMap())
            val dep = l.t("startTime") ?: continue
            val arr = l.t("endTime") ?: continue
            // (0.19.3) a walk, a transfer or a leg from a stop to itself is no ride: not a chip
            if (!LineLabel.isRide(mode, dep, arr, from.s("stopId"), to.s("stopId"))) continue
            val label = lineOf(l, mode, train)
            val short = LineLabel.clean(LineLabel.germanShort(l.s("routeShortName"), mode, l.s("tripId"))) ?: LineLabel.clean(l.s("displayName")) ?: label
            nl.haltewekker.live.TripRoutes.note(l.s("tripId"), l.s("routeId"))     // (power P4) its line, learnt with it
            var walk = 0
            var walkM: Double? = null
            if (i > 0 && legs[i - 1].s("mode") == "WALK") {
                val a = legs[i - 1].t("startTime")
                val b = legs[i - 1].t("endTime")
                if (a != null && b != null) walk = mins(b - a)
                walkM = legs[i - 1].d("distance")
            }
            rides.add(
                Ride(
                    tripId = l.s("tripId") ?: UUID.randomUUID().toString(),
                    line = label, name = short, isTrain = train,
                    departure = dep, scheduledDeparture = l.t("scheduledStartTime") ?: dep,
                    arrival = arr, scheduledArrival = l.t("scheduledEndTime") ?: arr,
                    fromStop = from.s("name") ?: "", fromId = from.s("stopId") ?: (from.s("name") ?: ""),
                    toStop = to.s("name") ?: "",
                    platform = from.s("track") ?: from.s("scheduledTrack"),
                    live = l.b("realTime") ?: false, cancelled = l.b("cancelled") ?: false, walkBefore = walk,
                    num = LineLabel.clean(l["tripShortName"].text) ?: "", headsign = l.s("headsign") ?: "",
                    plannedPlatform = from.s("scheduledTrack") ?: from.s("track"),
                    fromLat = from.d("lat"), fromLon = from.d("lon"), toLat = to.d("lat"), toLon = to.d("lon"),
                    mode = mode, agency = l.s("agencyName"), walkMetres = walkM,
                ),
            )
        }
        if (rides.isEmpty()) return null
        val s = it.t("startTime") ?: return null
        val e = it.t("endTime") ?: return null
        val trip = DoorTrip(rides, s, e)
        // (A8.1) the route as drawn on the home map (walks and rides), kept beside the trip
        val shapes = legs.mapNotNull { l ->
            val pts = l.o("legGeometry")?.let { g -> g.s("points")?.let { Polyline.decode(it, g.d("precision")?.toInt() ?: 5) } } ?: return@mapNotNull null
            if (pts.size < 2) null else Shape(pts, l.s("mode") == "WALK", LineLabel.germanShort(l.s("routeShortName"), l.s("mode"), l.s("tripId")) ?: "", l.s("mode") ?: "")
        }
        if (shapes.isNotEmpty()) { if (routes.size > 300) routes.clear(); routes[trip.id] = shapes }
        return trip
    }

    fun parsePlan(body: String): List<DoorTrip> =
        json(body).obj?.a("itineraries")?.mapNotNull { it.obj?.let(::parseItinerary) } ?: emptyList()

    /**
     * The trips worth showing, soonest first: nothing that has left, none a later trip beats (leaves no earlier and
     * arrives sooner), at most `keep` (iOS `keepUseful` / `nextTrips`).
     */
    fun keepUseful(all: List<DoorTrip>, now: Double, keep: Int, here: nl.haltewekker.core.GeoPoint? = null, speed: Double = WalkFirst.PLANNER_SPEED,
                   log: ((String) -> Unit)? = null,
                   tight: (DoorTrip) -> Boolean = { nl.haltewekker.travel.ChangeFloor.tightAt(it) != null }): List<DoorTrip> {
        val seen = HashSet<String>()
        // (iOS 0.42.8) walks by their distance, a short first hop swapped for the walk; kept by the live departure
        var note: String? = null
        val fixed = if (here == null) all else all.map { t -> WalkFirst.fixed(t, here, now, speed).also { if (note == null) note = it.second }.first }
        note?.let { n -> log?.invoke(n) }
        val sorted = fixed.filter { LiveKeep.keep(LiveKeep.Way(it.first.departure, it.first.scheduledDeparture, it.start, it.first.cancelled), now) && seen.add(it.id) }
            .sortedBy { it.first.departure }
        // (0.10.25, iOS 0.43.4) a bus-to-train change under 5 min goes when one without it is there within half an hour
        val floored = nl.haltewekker.travel.ChangeFloor.keep(sorted, tight)
        val kept = floored.filter { t -> floored.none { it.id != t.id && it.first.departure >= t.first.departure && it.end < t.end } }
        return kept.take(keep)
    }

    /**
     * (travel S8a, SPEC 4.14) Every way of a Plan answer for the travel core to judge (`plan`): once each, by departure,
     * with no keep rule of its own (the core keeps by Reach, the door start and the deadline: `Plan.keep`).
     */
    fun candidates(all: List<DoorTrip>): List<DoorTrip> {
        val seen = HashSet<String>()
        return all.filter { seen.add(it.id) }.sortedBy { it.first.departure }
    }

    // MARK: geocode (/v1/geocode)

    fun parseGeocode(body: String, stopsOnly: Boolean = false): List<PlaceHit> {
        val list = json(body) as? kotlinx.serialization.json.JsonArray ?: return emptyList()
        return list.mapNotNull { e ->
            val m = e.obj ?: return@mapNotNull null
            val name = m.s("name") ?: return@mapNotNull null
            val la = m.d("lat") ?: return@mapNotNull null
            val lo = m.d("lon") ?: return@mapNotNull null
            val country = m.s("country")
            if (country != null && country !in setOf("NL", "BE", "DE", "LU", "FR")) return@mapNotNull null      // (0.10.13: LU, FR)
            val type = m.s("type")
            if (stopsOnly && type != "STOP") return@mapNotNull null
            val kind = when (type) { "STOP" -> "stop"; "ADDRESS" -> "address"; else -> "place" }
            PlaceHit(m.s("id") ?: "$la,$lo", name, townOf(m), la, lo, kind, m.s("street") ?: "")
        }
    }

    /** (0.21.4) A result's town: its place ("Veghel", "Rosmalen"), else its default area (`PlaceSearchCore.town`). */
    private fun townOf(m: kotlinx.serialization.json.JsonObject): String = PlaceSearchCore.town(areasOf(m)).first

    private fun areasOf(m: kotlinx.serialization.json.JsonObject) = m.a("areas").mapNotNull { it.obj }.map {
        PlaceSearchCore.Area(it.s("name") ?: "", it.d("adminLevel") ?: 0.0, it.b("default") == true)
    }

    /** (0.21.4) A geocode answer as `PlaceSearchCore` candidates (the Netherlands, Belgium and neighbours), with the municipality. */
    fun parseCandidates(body: String): List<PlaceSearchCore.Candidate> {
        val list = json(body) as? kotlinx.serialization.json.JsonArray ?: return emptyList()
        return list.mapNotNull { e ->
            val m = e.obj ?: return@mapNotNull null
            val name = m.s("name") ?: return@mapNotNull null
            val la = m.d("lat") ?: return@mapNotNull null
            val lo = m.d("lon") ?: return@mapNotNull null
            val country = m.s("country")
            if (country != null && country !in setOf("NL", "BE", "DE", "LU", "FR")) return@mapNotNull null
            val kind = when (m.s("type")) { "STOP" -> "stop"; "ADDRESS" -> "address"; else -> "place" }
            val t = PlaceSearchCore.town(areasOf(m))
            PlaceSearchCore.Candidate(m.s("id") ?: "$la,$lo", name, t.first, t.second, m.s("street") ?: "", la, lo, kind, country ?: "")
        }
    }

    // MARK: stops near a spot (/v1/map/stops)

    /** One entry per station (by its parent) or stop, nearest first (iOS `nearStopsAnswer`). */
    fun parseNearStops(body: String, here: GeoPoint): List<NearStop>? {
        val list = json(body) as? kotlinx.serialization.json.JsonArray ?: return null
        val seen = HashSet<String>()
        return list.mapNotNull { e ->
            val m = e.obj ?: return@mapNotNull null
            val id = m.s("stopId") ?: return@mapNotNull null
            val name = m.s("name") ?: return@mapNotNull null
            val la = m.d("lat") ?: return@mapNotNull null
            val lo = m.d("lon") ?: return@mapNotNull null
            val modes = m.a("modes").mapNotNull { it.text.takeIf { s -> s.isNotEmpty() } }
            // (Berlin, 0.24.0) a German station's S-Bahn and U-Bahn platforms are rail too, and its platforms in every
            // feed one entry (`StopRail.nearKey`: by its DHID); its board asked with a real id. Dutch stops as before
            val rail = nl.haltewekker.core.StopRail.isRail(modes, id)
            val parent = m.s("parentId")
            if (!seen.add(nl.haltewekker.core.StopRail.nearKey(id, parent, modes))) return@mapNotNull null
            NearStop(if (rail) (parent ?: id) else id, name, la, lo, rail, Geo.metres(here, GeoPoint(la, lo)))
        }.sortedBy { it.meters }
    }

    /**
     * The setup's home stops: one per stop area (parent) or name, nearest first, at most `limit` (iOS
     * `SetupLogic.stopChoices`). Uses the parent's id for a station, so the board covers every platform.
     */
    fun stopChoices(body: String, here: GeoPoint, limit: Int = 8): List<NearStop>? {
        val list = json(body) as? kotlinx.serialization.json.JsonArray ?: return null
        data class Raw(val id: String, val name: String, val parent: String?, val m: Double, val rail: Boolean, val lat: Double, val lon: Double)
        val raw = list.mapNotNull { e ->
            val m = e.obj ?: return@mapNotNull null
            val id = m.s("stopId") ?: return@mapNotNull null
            val name = m.s("name") ?: return@mapNotNull null
            val la = m.d("lat") ?: return@mapNotNull null
            val lo = m.d("lon") ?: return@mapNotNull null
            Raw(id, name, m.s("parentId"), Geo.metres(here, GeoPoint(la, lo)),
                nl.haltewekker.core.StopRail.isRail(m.a("modes").map { it.text }, id), la, lo)
        }
        val out = ArrayList<NearStop>()
        val seen = HashSet<String>()
        for (r in raw.sortedBy { it.m }) {
            // (Berlin, 0.24.0) a German station's VBB and DELFI copies: one choice, by its DHID
            val key = nl.haltewekker.core.StopRail.choiceKey(r.parent, r.name)
            if (!seen.add(key)) continue
            out.add(NearStop(r.parent ?: r.id, r.name, r.lat, r.lon, r.rail, r.m))
            if (out.size == limit) break
        }
        return out
    }

    // MARK: departures (/v6/stoptimes)

    fun parseStopTimes(body: String, stopId: String): List<BoardDeparture>? {
        val list = json(body).obj?.a("stopTimes") ?: return null
        return list.mapNotNull { e ->
            val st = e.obj ?: return@mapNotNull null
            val p = st.o("place") ?: JsonObject(emptyMap())
            val t = p.t("departure") ?: p.t("arrival") ?: return@mapNotNull null
            val mode = st.s("mode") ?: "BUS"
            nl.haltewekker.live.TripRoutes.note(st.s("tripId"), st.s("routeId"))   // (power P4) its line, learnt with it
            BoardDeparture(
                tripId = st.s("tripId") ?: "", stopId = stopId, stopName = p.s("name") ?: "",
                line = LineLabel.clean(LineLabel.germanShort(st.s("routeShortName"), mode, st.s("tripId"))) ?: lineOf(st, mode, isTrainMode(mode)), headsign = st.s("headsign") ?: "",
                time = t, scheduled = p.t("scheduledDeparture") ?: t, live = st.b("realTime") ?: false,
                cancelled = (st.b("cancelled") ?: false) || (st.b("tripCancelled") ?: false) || (p.b("cancelled") ?: false),
                platform = p.s("track") ?: p.s("scheduledTrack"), train = isTrainMode(mode), mode = mode,
                num = LineLabel.clean(st["tripShortName"].text) ?: "",
            )
        }
    }

    /** (0.20.2, iOS 0.53.2) A stop's departures as their line and last stop (`tripTo`), for `TripVariety.vias`. */
    fun parseLineEnds(body: String): List<nl.haltewekker.travel.TripVariety.Departure> {
        val list = json(body).obj?.a("stopTimes") ?: return emptyList()
        return list.mapNotNull { e ->
            val st = e.obj ?: return@mapNotNull null
            val to = st.o("tripTo") ?: return@mapNotNull null
            val id = to.s("stopId") ?: return@mapNotNull null
            val lat = to.d("lat") ?: return@mapNotNull null
            val lon = to.d("lon") ?: return@mapNotNull null
            nl.haltewekker.travel.TripVariety.Departure(LineLabel.clean(LineLabel.germanShort(st.s("routeShortName"), st.s("mode"), st.s("tripId"))) ?: "", id, lat, lon)
        }
    }

    /**
     * (0.13.1, iOS 0.46.1 `Transit.reachBoard`) A station's board with each departure's next stops: the ones that get to
     * the next leg's stop (`ChangeChoices.reach`), with when; the walk to each is the caller's.
     */
    fun parseReach(body: String, stopId: String, toIds: List<String>, to: nl.haltewekker.core.GeoPoint): List<nl.haltewekker.ride.ChangeChoices.Option> {
        val list = json(body).obj?.a("stopTimes") ?: return emptyList()
        return list.mapNotNull { e ->
            val st = e.obj ?: return@mapNotNull null
            val p = st.o("place") ?: JsonObject(emptyMap())
            val t = p.t("departure") ?: return@mapNotNull null
            val calls = st.a("nextStops").mapNotNull { it.obj }.mapNotNull { c ->
                val la = c.d("lat") ?: return@mapNotNull null
                val lo = c.d("lon") ?: return@mapNotNull null
                nl.haltewekker.ride.ChangeChoices.Call(c.s("stopId") ?: "", la, lo, c.t("arrival") ?: c.t("departure"))
            }
            val there = nl.haltewekker.ride.ChangeChoices.reach(calls, toIds, to) ?: return@mapNotNull null
            val mode = st.s("mode") ?: "BUS"
            nl.haltewekker.live.TripRoutes.note(st.s("tripId"), st.s("routeId"))   // (power P4) its line, learnt with it
            nl.haltewekker.ride.ChangeChoices.Option(
                tripId = st.s("tripId") ?: "", line = LineLabel.clean(LineLabel.germanShort(st.s("routeShortName"), mode, st.s("tripId"))) ?: lineOf(st, mode, isTrainMode(mode)), letter = p.s("track") ?: p.s("scheduledTrack") ?: "",
                stop = p.s("name") ?: "", departure = t, scheduled = p.t("scheduledDeparture") ?: t, live = st.b("realTime") ?: false,
                cancelled = (st.b("cancelled") ?: false) || (st.b("tripCancelled") ?: false) || (p.b("cancelled") ?: false),
                arrival = there, walk = 0.0, isTrain = isTrainMode(mode), stopId = p.s("stopId") ?: stopId,
                lat = p.d("lat"), lon = p.d("lon"), headsign = st.s("headsign") ?: "",
                origin = p.s("stopId")?.let { it.isNotEmpty() && it == st.o("tripFrom")?.s("stopId") } ?: false,
            )
        }
    }

    // MARK: vehicles running (/v1/map/trips)

    /** A live map trip's line, as boarding compares it with the planned ride's (`WaitStart.sameLine`): its short name
     *  (improve wave 1 B13: a German feed's through `LineLabel.germanShort`), else its chip label; a train's `trainLabel`. */
    internal fun mapLine(t: JsonObject, mode: String, train: Boolean): String {
        val line = LineLabel.clean(LineLabel.germanShort(t.s("routeShortName"), mode, t.s("tripId"))) ?: lineOf(t, mode, train)
        return if (train) trainLabel(line) else line
    }

    /** Each piece's first trip (`allTrips`: every trip on it), as iOS `vehicleSegments` / `liveVehicles`. */
    fun parseMapTrips(body: String, allTrips: Boolean = false): List<VehicleSegment> {
        val list = json(body) as? kotlinx.serialization.json.JsonArray ?: return emptyList()
        return list.flatMap { e ->
            val s = e.obj ?: return@flatMap emptyList()
            val mode = s.s("mode") ?: ""
            if (mode == "AIRPLANE") return@flatMap emptyList()
            val trips = s.a("trips").mapNotNull { it.obj }
            val dep = s.t("departure") ?: return@flatMap emptyList()
            val arr = s.t("arrival") ?: return@flatMap emptyList()
            val poly = s.s("polyline") ?: return@flatMap emptyList()
            val path = Polyline.decode(poly)
            val train = isTrainMode(mode)
            (if (allTrips) trips else trips.take(1)).mapNotNull { t ->
                val id = t.s("tripId") ?: return@mapNotNull null
                nl.haltewekker.live.TripRoutes.note(id, t.s("routeId"))               // (power P4) when it names one
                VehicleSegment(
                    tripId = id, line = mapLine(t, mode, train), isTrain = train,
                    fromName = s.o("from")?.s("name") ?: "", toName = s.o("to")?.s("name") ?: "",
                    departure = dep, arrival = arr, path = path, realTime = s.b("realTime") ?: false,
                    scheduledDeparture = s.t("scheduledDeparture"), scheduledArrival = s.t("scheduledArrival"), mode = mode,
                )
            }
        }
    }

    // MARK: one trip (/v5/trip)

    data class LiveTrip(val line: String, val headsign: String, val mode: String, val num: String, val live: Boolean,
                        val stops: List<TripStop>, val path: List<GeoPoint>)

    fun parseTrip(body: String): LiveTrip? {
        val legs = json(body).obj?.a("legs")?.mapNotNull { it.obj } ?: return null
        if (legs.isEmpty()) return null
        val stops = ArrayList<TripStop>()
        val path = ArrayList<GeoPoint>()
        var line = ""; var head = ""; var mode = ""; var num = ""; var live = false
        fun stop(o: JsonObject?): TripStop? {
            o ?: return null
            val la = o.d("lat") ?: return null
            val lo = o.d("lon") ?: return null
            return TripStop(o.s("name") ?: "", GeoPoint(la, lo), o.t("arrival"), o.t("departure"), o.t("scheduledDeparture"), o.b("cancelled") ?: false,
                o.t("scheduledArrival"), o.s("track") ?: o.s("scheduledTrack"), o.s("stopId") ?: "")
        }
        var tripCancelled = false
        for (l in legs) {
            nl.haltewekker.live.TripRoutes.note(l.s("tripId"), l.s("routeId"))     // (power P4) its line, learnt with it
            line = LineLabel.clean(LineLabel.germanShort(l.s("routeShortName"), l.s("mode"), l.s("tripId"))) ?: line.ifEmpty { lineOf(l, l.s("mode") ?: "", isTrainMode(l.s("mode") ?: "")) }
            head = l.s("headsign") ?: head
            mode = l.s("mode") ?: mode
            if (num.isEmpty()) num = LineLabel.clean(l["tripShortName"].text) ?: ""
            live = live || (l.b("realTime") ?: false)
            if ((l.b("cancelled") ?: false) || (l.b("tripCancelled") ?: false)) tripCancelled = true
            if (stops.isEmpty()) stop(l.o("from"))?.let(stops::add)
            for (o in l.a("intermediateStops")) stop(o.obj)?.let(stops::add)
            stop(l.o("to"))?.let(stops::add)
            l.o("legGeometry")?.let { g -> g.s("points")?.let { path += Polyline.decode(it, g.d("precision")?.toInt() ?: 5) } }
        }
        if (stops.size < 2) return null
        // (A4) a trip cancelled as a whole: every stop is (only the delay alarm reads it)
        val all = if (tripCancelled) stops.map { it.copy(cancelled = true) } else stops
        return LiveTrip(line, head, mode, num, live, all, path)
    }

    /** The trip's stop nearest `p` (within `maxMetres`), for the live arrival at your stop. */
    fun stopNear(stops: List<TripStop>, p: GeoPoint, maxMetres: Double = 400.0): TripStop? =
        stops.minByOrNull { Geo.metres(it.point, p) }?.takeIf { Geo.metres(it.point, p) <= maxMetres }
}
