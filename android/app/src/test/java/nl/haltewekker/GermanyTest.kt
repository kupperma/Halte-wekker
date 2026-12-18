package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.Country
import nl.haltewekker.core.CountryStop
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.core.StopRail
import nl.haltewekker.friends.NSCodes
import nl.haltewekker.live.LiveNeed
import nl.haltewekker.ride.LegAlarm
import nl.haltewekker.ride.Phase
import nl.haltewekker.ride.QuietRing
import nl.haltewekker.ride.RideTabs
import nl.haltewekker.ride.RingRule
import nl.haltewekker.ride.ShortLeg
import nl.haltewekker.ride.WakeBy
import nl.haltewekker.ride.WakeRule
import nl.haltewekker.ride.WakeRules
import nl.haltewekker.travel.ResultsChart
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * (Berlin, 0.24.0, iOS 0.57.0 GermanyTests) Haltewekker in Germany, against docs/germany-vectors.json (the vectors iOS
 * checks too): which stops are plainly German beside `Country.of` (unchanged), the Dutch rules that drop there, NS
 * positions and lookups kept off German legs, the OVapi/NS downloads skipped when all is German, German stations
 * grouped, the time ring before the stop (`WakeRules.backupAt`), the Plan chart's room and the live-times words.
 */
class GermanyTest {
    private fun file(vararg names: String) = names.map(::File).first { it.exists() }
    private val v: JsonObject by lazy {
        Json.parseToJsonElement(file("../../docs/germany-vectors.json", "../docs/germany-vectors.json", "docs/germany-vectors.json").readText()).jsonObject
    }
    private val codes: NSCodes by lazy {
        NSCodes(NSCodes.decode(file("../../ios/App/NSStations.json", "../ios/App/NSStations.json", "ios/App/NSStations.json").readText()))
    }

    private fun JsonObject.s(k: String): String? = (this[k] as? JsonPrimitive)?.takeIf { it !is JsonNull && it.isString }?.content
    private fun JsonObject.d(k: String): Double? = (this[k] as? JsonPrimitive)?.takeIf { it !is JsonNull && !it.isString }?.content?.toDoubleOrNull()
    private fun JsonObject.b(k: String): Boolean? = (this[k] as? JsonPrimitive)?.takeIf { it !is JsonNull && !it.isString }?.content?.toBooleanStrictOrNull()
    private fun cases(k: String) = v[k]!!.jsonArray.map { it.jsonObject }
    private fun stops(c: JsonObject, k: String = "stops") = c[k]!!.jsonArray.map { it.jsonObject }.map { CountryStop(it.s("id") ?: "", it.d("lat"), it.d("lon")) }
    private fun modes(c: JsonObject) = c["modes"]!!.jsonArray.map { it.jsonPrimitive.content }

    @Test fun outlineIsTheVectorsOne() {
        val want = v["outline"]!!.jsonArray.map { p -> (p as JsonArray).let { it[0].jsonPrimitive.content.toDouble() to it[1].jsonPrimitive.content.toDouble() } }
        assertEquals(want, Country.GERMANY_OUTLINE)
    }

    @Test fun plainlyGerman() {
        for (c in cases("inGermany")) assertEquals(c.toString(), c.b("want"), Country.inGermany(c.d("lat")!!, c.d("lon")!!))
        for (c in cases("german")) assertEquals(c.toString(), c.b("want"), Country.german(c.s("id")!!, c.d("lat"), c.d("lon")))
        for (c in cases("germanStation")) assertEquals(c.toString(), c.s("want"), StopRail.germanStation(c.s("id")!!))
        for (c in cases("onlyGermany")) assertEquals(c.toString(), c.b("want"), Country.onlyGermany(stops(c)))
        for (c in cases("abroad")) assertEquals(c.toString(), c.b("want"), Country.abroad(c.s("id")!!, c.d("lat"), c.d("lon")))
        for (c in cases("allAbroad")) assertEquals(c.toString(), c.b("want"), Country.allAbroad(stops(c)))
    }

    /** No Dutch station turns German by where it is, and `of` still calls every one NL (BelgiumTest's check too). */
    @Test fun everyNSStationStaysDutch() {
        assertTrue(codes.stations.size > 350)
        for (st in codes.stations) {
            assertFalse("${st.code} ${st.name}", Country.inGermany(st.lat, st.lon))
            assertFalse("${st.code} ${st.name}", Country.german("", st.lat, st.lon))
            assertFalse("${st.code} ${st.name}", Country.abroad("", st.lat, st.lon))
            assertEquals(st.code, Country.NL, Country.of("", st.lat, st.lon))
            assertEquals(st.code, st.code, codes.railCode("", st.name, st.lat, st.lon))
        }
    }

    /** Whatever `of` calls Belgian is never German: every point of the Belgian outline, and Belgian ids. */
    @Test fun nothingBelgianIsGerman() {
        for ((lat, lon) in Country.OUTLINE) {
            assertFalse("$lat,$lon", Country.german("", lat, lon))
            // a little inside, towards Brussels
            val la = lat + (50.85 - lat) * 0.01
            val lo = lon + (4.35 - lon) * 0.01
            if (Country.of("", la, lo) == Country.BE) assertFalse("$la,$lo", Country.german("de-DELFI_de:05334:1", la, lo))
        }
        assertFalse(Country.german("be-sncb_S8821006", null, null))
        assertFalse(Country.german("de-DELFI_000008800007", 52.52, 13.41))   // UIC 88 wins over a Berlin position
    }

    /** `of` is untouched: Berlin is still NL there, Frankfurt still other (docs/belgium-vectors.json passes unchanged). */
    @Test fun countryOfUnchanged() {
        assertEquals(Country.NL, Country.of("de-VBB_de:11000:900100003:2:53", 52.5219, 13.4132))
        assertEquals(Country.OTHER, Country.of("de-DELFI_000008000105", 50.107, 8.663))
    }

    @Test fun nsLookups() {
        for (c in cases("notDutch")) assertEquals(c.toString(), c.b("want"), NSCodes.notDutch(c.s("id")!!))
        for (c in cases("railSource")) assertEquals(c.toString(), c.s("want"), codes.railCode(c.s("id")!!, c.s("name")!!, c.d("lat"), c.d("lon")))
        // a German id is never an NS station by its name, whatever the name
        assertNull(codes.code("de-VBB_de:11000:900100003::5", "Venlo"))
        assertEquals("VL", codes.code("", "Venlo"))
    }

    @Test fun liveFeeds() {
        for (c in cases("nsEligible")) assertEquals(c.toString(), c.b("want"), LiveNeed.nsEligible(c.s("tripId")!!, stops(c)))
        for (c in cases("germanTrip")) assertEquals(c.toString(), c.b("want"), LiveNeed.germanTrip(c.s("tripId")!!, stops(c)))
        for (c in cases("inFeed")) assertEquals(c.toString(), c.b("want"), LiveNeed.inFeed(c.s("tripId")!!, c.b("isTrain")!!, stops(c)))
        for (c in cases("skipFeeds")) {
            val p = (c["place"] as? JsonObject)?.let { GeoPoint(it.d("lat")!!, it.d("lon")!!) }
            val trips = c["trips"]!!.jsonArray.map { it.jsonObject }.map { LiveNeed.Asked(it.s("tripId")!!, stops(it)) }
            assertEquals(c.toString(), c.b("want"), LiveNeed.skipFeeds(p, trips))
        }
    }

    @Test fun stations() {
        for (c in cases("railStop")) assertEquals(c.toString(), c.b("want"), StopRail.isRail(modes(c), c.s("id")!!))
        for (c in cases("nearKey")) assertEquals(c.toString(), c.s("want"), StopRail.nearKey(c.s("id")!!, c.s("parentId"), modes(c)))
        for (c in cases("choiceKey")) assertEquals(c.toString(), c.s("want"), StopRail.choiceKey(c.s("parentId"), c.s("name")!!))
    }

    /**
     * (review fix) The widget's stops around you and its stop search mark a Berlin S-/U-Bahn station as rail, as iOS's
     * widget and the app's Nearby do; Dutch stops as before.
     */
    @Test fun widgetKnowsBerlinStations() {
        val body = String(Fx.resource("map-stops-alexanderplatz.json"))
        val near = nl.haltewekker.widget.WidgetSourceCore.nearest(body, 52.5219, 13.4132, count = 20)
        val alex = near.filter { it.stop.id == "de-VBB_de:11000:900100003" }
        assertTrue(near.toString(), alex.isNotEmpty())
        assertTrue(alex.all { it.stop.rail })
        assertTrue(near.filter { it.stop.id == "de-VBB_de:11000:900100026::1" }.none { it.stop.rail })
        val geo = """[{"id":"de-VBB_de:11000:900100003::5","name":"S+U Alexanderplatz Bhf (Berlin)","lat":52.52095,"lon":13.412565,"type":"STOP","modes":["SUBWAY"]},
            {"id":"nl-OpenOV_stoparea:999001","name":"Metro stop (made up)","lat":52.37,"lon":4.9,"type":"STOP","modes":["SUBWAY"]},
            {"id":"nl-OpenOV_stoparea:999003","name":"Station Utrecht Centraal","lat":52.08889,"lon":5.11028,"type":"STOP","modes":["REGIONAL_RAIL"]}]"""
        val stops = nl.haltewekker.widget.StopBoardCore.parseGeocode(geo)
        assertEquals(listOf(true, false, true), stops.map { it.rail })
    }

    /**
     * (B8) Alexanderplatz's platforms (a trimmed public /v1/map/stops answer: U-Bahn, S-Bahn and RE in two feeds, trams,
     * buses): one "Station", asked by a real id, in the stops around you and in the setup's choices.
     */
    @Test fun berlinStationIsOneStation() {
        val body = String(Fx.resource("map-stops-alexanderplatz.json"))
        val here = GeoPoint(52.5219, 13.4132)
        val near = nl.haltewekker.data.TransitParse.parseNearStops(body, here)!!
        val rail = near.filter { it.rail }
        assertEquals(rail.toString(), 1, rail.size)
        assertEquals("de-VBB_de:11000:900100003", rail[0].id)
        assertEquals("S+U Alexanderplatz Bhf (Berlin)", rail[0].name)
        // no platform of it on its own (the VBB U-/S-Bahn platforms, the DELFI copies of its RE platforms)
        assertEquals(1, near.count { it.name == "S+U Alexanderplatz Bhf (Berlin)" })
        assertTrue(near.none { it.id.startsWith("de-DELFI_de:11000:900100003") })
        // trams and buses: each stop as before
        assertTrue(near.any { it.id == "de-VBB_de:11000:900100026::1" && !it.rail })
        val groups = nl.haltewekker.travel.Nearby.groups(near.map { nl.haltewekker.travel.Nearby.Stop(it.id, it.name, it.lat, it.lon, it.rail, it.meters) }, 1000.0)
        assertEquals(1, groups.count { it.rail })
        val choices = nl.haltewekker.data.TransitParse.stopChoices(body, here, limit = 20)!!
        assertEquals(1, choices.count { it.name == "S+U Alexanderplatz Bhf (Berlin)" })
        assertTrue(choices.first { it.name == "S+U Alexanderplatz Bhf (Berlin)" }.rail)
    }

    /** (B11) A German RE or ICE on the map: drawn by its times (no NS position); a Dutch one: NS's own dots, as before. */
    @Test fun germanRailByItsTimes() {
        assertTrue(LiveNeed.germanRail(true, GeoPoint(52.5251, 13.3694)))
        assertFalse(LiveNeed.germanRail(true, GeoPoint(52.08889, 5.11028)))
        assertFalse(LiveNeed.germanRail(true, GeoPoint(53.1844, 7.19937)))
        assertFalse(LiveNeed.germanRail(false, GeoPoint(52.5251, 13.3694)))
        assertFalse(LiveNeed.germanRail(true, null))
    }

    /** The backup before the stop (iOS's new time ring is the same rule): `WakeRules.backupAt` on the vectors. */
    @Test fun beforeArrival() {
        for (c in cases("beforeArrival")) {
            val got = WakeRules.backupAt(c.d("arrival"), c.b("isTrain")!!, c.d("wakeMetres")!!, c.d("now")!!, c.b("enabled")!!)
            assertEquals(c.toString(), c.d("want"), got)
        }
    }

    /**
     * (B2) A German U-Bahn leg underground, still asleep (no good fix yet): no fixes, no vehicle, the arrival known (the
     * trip's own live times). The backup is armed as `RideService.scheduleBackup` arms it (`QuietRing.backupAt`): 200 s
     * before the arrival with the default 5 km, the after-arrival backup only once that time has gone, so it never rings
     * later than on a Dutch train. A short leg that went quiet: `shortGermanLegKeepsItsTimeRing`.
     */
    @Test fun uBahnLegRingsBeforeTheStop() {
        val arrival = 1_800_000_000.0 + 1500
        val start = 1_800_000_000.0
        fun armed(now: Double, on: Boolean = true) = QuietRing.backupAt(arrival, true, 5000.0, start, now, on, quiet = false)
        assertEquals(arrival - 200, armed(start + 60)!!, 0.0)
        assertEquals(arrival - 200, armed(start + 300)!!, 0.0)
        // too late for the early one: 3 minutes after the arrival, as before
        assertEquals(arrival + RingRule.BACKUP_AFTER_ARRIVAL, armed(arrival - 100)!!, 0.0)
        // backup off: none
        assertNull(armed(start + 60, on = false))
        // a bus leg in Berlin, 2 km: 200 s before too
        assertEquals(arrival - 200, WakeRules.backupAt(arrival, false, 2000.0, start, true)!!, 0.0)
    }

    /**
     * (B12, review fix) The home card's automatic plan home or to school is skipped only far away in Germany (more than
     * 400 km: Berlin); a day in Köln or Düsseldorf, Münster, Frankfurt, the Netherlands or unknown: as before. The last
     * way home is never skipped (it is the same as before everywhere).
     */
    @Test fun farInGermany() {
        fun p(o: JsonObject, k: String) = (o[k] as? JsonObject)?.let { GeoPoint(it.d("lat")!!, it.d("lon")!!) }
        for (c in cases("farInGermany")) assertEquals(c.toString(), c.b("want"), Country.farInGermany(p(c, "here"), p(c, "target")))
        assertTrue(Country.awayInGermany(GeoPoint(52.5219, 13.4132)))
        assertTrue(Country.awayInGermany(GeoPoint(50.9430, 6.9589)))
        assertFalse(Country.awayInGermany(GeoPoint(52.08889, 5.11028)))
        assertFalse(Country.awayInGermany(null))
    }

    /**
     * (review fix) A ride whose stops are known by their ids only (no position) is still judged by those ids, so a Berlin
     * ride known that way makes no NS lookups or downloads; one with neither id nor position adds nothing.
     */
    @Test fun idOnlyStopsCount() {
        val s = LiveNeed.stops(null, null, "de-VBB_de:11000:900100003:2:53", "de-VBB_de:11000:900023201:2:53")
        assertEquals(2, s.size)
        assertTrue(Country.onlyGermany(s))
        assertTrue(LiveNeed.germanTrip("20300107_10:10_de-VBB_100004", s))
        assertFalse(LiveNeed.nsEligible("20300107_10:10_de-VBB_100004", s))
        // a Berlin start and a Dutch id with no position: not every stop is German, as before
        assertFalse(Country.onlyGermany(LiveNeed.stops(GeoPoint(52.5219, 13.4132), null, "", "nl-OpenOV_stoparea:17911")))
        assertEquals(1, LiveNeed.stops(GeoPoint(52.5219, 13.4132), null).size)
        assertTrue(LiveNeed.stops(null, null).isEmpty())
        val ride = nl.haltewekker.data.Ride("20300107_10:10_de-VBB_100004", "S7", "S7", true, 0.0, 0.0, 600.0, 600.0, "A", "de-VBB_de:11000:900100003:2:53", "B", num = "7142")
        assertTrue(Country.onlyGermany(LiveNeed.stops(ride)))
    }

    /** (review fix) No NS crowd forecast by number and no NS wording for a train in Germany; Dutch and Belgian as before. */
    @Test fun germanTrainHasNoNSForecastOrWords() {
        fun ride(fromLat: Double, fromLon: Double, toLat: Double, toLon: Double, tripId: String = "20300107_10:00_de-VBB_100001") =
            nl.haltewekker.data.Ride(tripId, "S7", "S7", true, 0.0, 0.0, 600.0, 600.0, "A", "", "B", num = "7142",
                fromLat = fromLat, fromLon = fromLon, toLat = toLat, toLon = toLon)
        assertFalse(nl.haltewekker.travel.TrainCrowd.asks(ride(52.5219, 13.4132, 52.5068, 13.3323)))
        assertEquals(0, nl.haltewekker.travel.TrainCrowd.of(ride(52.5219, 13.4132, 52.5068, 13.3323)))
        assertTrue(nl.haltewekker.travel.TrainCrowd.asks(ride(52.08889, 5.11028, 52.37889, 4.90028)))
        assertTrue(nl.haltewekker.travel.TrainCrowd.asks(ride(51.2172, 4.4211, 50.8357, 4.3365)))
        assertTrue(nl.haltewekker.travel.TrainCrowd.asks(ride(52.37889, 4.90028, 52.5251, 13.3694)))   // Amsterdam to Berlin
        val berlin = LiveNeed.stops(GeoPoint(52.5219, 13.4132), GeoPoint(52.5068, 13.3323))
        val fix = mapOf(7142 to nl.haltewekker.live.GPSFix(52.0, 5.0, null, 1_800_000_000.0))
        assertEquals("a train in Germany: no live positions",
            nl.haltewekker.live.RealPositions.noGPSReason(true, "20300107_10:00_de-VBB_100001", 7142, emptyMap(), fix, 1_800_000_010.0, berlin))
        // a Dutch or Belgian train with the same number: as before
        val dutch = LiveNeed.stops(GeoPoint(52.08889, 5.11028), GeoPoint(52.37889, 4.90028))
        assertNull(nl.haltewekker.live.RealPositions.noGPSReason(true, "20300107_08:00_nl-OpenOV_300002", 7142, emptyMap(), fix, 1_800_000_010.0, dutch))
        assertEquals("ns positions not in", nl.haltewekker.live.RealPositions.noGPSReason(true, "20300107_10:00_de-VBB_100001", 7142, emptyMap(), emptyMap(), 1_800_000_010.0))
        assertEquals("real positions off", nl.haltewekker.live.RealPositions.noGPSReason(false, "20300107_10:00_de-VBB_100001", 7142, emptyMap(), fix, 1_800_000_010.0, berlin))
    }

    @Test fun quietRingVectors() {
        fun phase(s: String) = when (s) { "sleeping" -> Phase.SLEEPING; "awake" -> Phase.AWAKE; "alarm" -> Phase.ALARM; else -> Phase.FINISHED }
        for (c in cases("quietRing")) assertEquals(c.toString(), c.b("want"), QuietRing.armed(phase(c.s("phase")!!), c.b("quiet")!!, c.b("german")!!))
    }

    /**
     * (review fix) The common Berlin leg, a short U-Bahn hop (Alexanderplatz to Kottbusser Tor, about 2.5 km, under the
     * 5 km train wake distance): the first good fix at the stop you get on fires the wake rule, so the leg wakes quietly
     * (`LegAlarm.fix` → WAKE_SHORT, as `RideService.onLocation` runs it), and its quiet word waits for a fix that never
     * comes underground. To a German stop the backup before the arrival stays armed (`QuietRing`): 200 s before it.
     * The same leg to a Dutch stop: none, as before.
     */
    @Test fun shortGermanLegKeepsItsTimeRing() {
        val start = 1_800_000_000.0
        val arrival = start + 420
        val from = GeoPoint(52.5219, 13.4132)
        val to = GeoPoint(52.4991, 13.4180)
        val span = LegAlarm.span(from, to)!!
        val short = ShortLeg.isShort(span, 5000.0)
        assertTrue(short)
        // the first good fix, 30 s into the leg, at the stop you get on
        val now = start + 30
        val fired = WakeRule.decide(WakeRule.Input(WakeBy.DISTANCE, 0, true, span, wakeMetres = 5000.0, now = now)) != null
        assertTrue(fired)
        val step = LegAlarm.fix(LegAlarm.Leg(), now - start, span, 10.0, fired, short)
        assertEquals(LegAlarm.Do.WAKE_SHORT, step.act)
        assertEquals(Phase.AWAKE, step.leg.phase)
        assertTrue(step.leg.quiet)
        // to a German stop: still armed, 200 s before the arrival
        assertTrue(QuietRing.armed(step.leg.phase, step.leg.quiet, Country.german("", to.lat, to.lon)))
        assertEquals(arrival - 200, QuietRing.backupAt(arrival, true, 5000.0, start, now, true, step.leg.quiet)!!, 0.0)
        // underground nothing else would speak: the quiet word needs a fix (`LegAlarm.notice` runs on one)
        // the same leg to a Dutch or Belgian stop: none, as before
        assertFalse(QuietRing.armed(step.leg.phase, step.leg.quiet, Country.german("", 52.08889, 5.11028)))
        assertFalse(QuietRing.armed(step.leg.phase, step.leg.quiet, Country.german("", 51.2172, 4.4211)))
        // the backup off: none; too late for the time before the arrival: none on a quiet leg (never the after-arrival one)
        assertNull(QuietRing.backupAt(arrival, true, 5000.0, start, now, false, true))
        assertNull(QuietRing.backupAt(arrival, true, 5000.0, start, arrival - 100, true, true))
        // once it rang the leg is no longer quiet: nothing armed again, even if the arrival moves
        assertFalse(QuietRing.armed(Phase.ALARM, false, true))
        assertFalse(QuietRing.armed(Phase.AWAKE, false, true))
        // a sleeping leg as before: the after-arrival backup once the early time has gone
        assertEquals(arrival + RingRule.BACKUP_AFTER_ARRIVAL, QuietRing.backupAt(arrival, true, 5000.0, start, arrival - 100, true, false)!!, 0.0)
        // a tram hop (also a train mode): the same; a bus leg goes by 10 m/s
        assertEquals(arrival - 200, QuietRing.backupAt(arrival, false, 2000.0, start, now, true, true)!!, 0.0)
    }

    @Test fun chartCap() {
        for (c in cases("chartCap")) assertEquals(c.toString(), c.d("want")!!, ResultsChart.cap(c.d("shortest"), c.b("german")!!), 0.0)
    }

    /** (B9) Two 7 h trips to Berlin get their rows; a Dutch plan keeps five hours. */
    @Test fun chartRowsForLongTrips() {
        val start = 1_800_000_000.0
        fun trip(id: String, dep: Double) = ResultsChart.Trip(id, dep, dep + 300, dep + 25200, emptyList())
        val trips = listOf(trip("a", start + 600), trip("b", start + 4200))
        val cap = ResultsChart.cap(trips.minOf { it.arrive - it.start }, german = true)
        assertEquals(32400.0, cap, 0.0)
        assertEquals(2, ResultsChart.rows(trips, start, { true }, cap = cap).size)
        assertEquals(0, ResultsChart.rows(trips, start, { true }).size)
        assertEquals(0, ResultsChart.rows(trips, start, { true }, cap = ResultsChart.cap(25200.0, german = false)).size)
        assertTrue(ResultsChart.span(ResultsChart.rows(trips, start, { true }, cap = cap), start, cap) > ResultsChart.MAX_SPAN)
    }

    /** (B15) Place search folds ß as "ss" (and the capital ẞ); everything else as before. */
    @Test fun fold() {
        for (c in cases("fold")) assertEquals(c.toString(), c.s("want"), nl.haltewekker.core.PlaceSearchCore.fold(c.s("text")!!))
        assertEquals(listOf("warschauer", "strasse"), nl.haltewekker.core.PlaceSearchCore.words("Warschauer Straße"))
    }

    @Test fun liveWords() {
        for (c in cases("liveWords")) {
            assertEquals(c.toString(), c.b("german"), Country.onlyGermany(stops(c)))
            assertEquals(c.toString(), c.s("want"), RideTabs.liveWords(c.b("train")!!, c.b("german")!!))
        }
        val leg = RideTabs.LegIn(true, "S7", "S7", "A", "B", dep = 1_800_000_600.0, live = true)
        assertEquals("leaves in 10 min · NS live times", RideTabs.sub(leg, 1, 0, 1_800_000_000.0, null))
        assertEquals("leaves in 10 min · live times", RideTabs.sub(leg.copy(german = true), 1, 0, 1_800_000_000.0, null))
    }
}
