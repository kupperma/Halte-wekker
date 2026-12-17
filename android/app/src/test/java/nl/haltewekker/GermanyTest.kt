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
import nl.haltewekker.ride.RideTabs
import nl.haltewekker.ride.RingRule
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
     * (B2) A German U-Bahn leg underground: no fixes, no vehicle, the arrival known (the trip's own live times). The
     * backup is armed as `RideService.scheduleBackup` arms it: 200 s before the arrival with the default 5 km, the
     * after-arrival backup only once that time has gone, so it never rings later than on a Dutch train.
     */
    @Test fun uBahnLegRingsBeforeTheStop() {
        val arrival = 1_800_000_000.0 + 1500
        val start = 1_800_000_000.0
        fun armed(now: Double, on: Boolean = true) = WakeRules.backupAt(arrival, true, 5000.0, now, on)
            ?: RingRule.backupAt(if (on) RingRule.Backup.AtArrival else RingRule.Backup.Off, arrival, start, now, wakeUp = true)
        assertEquals(arrival - 200, armed(start + 60)!!, 0.0)
        // a short leg (span 2.5 km, under the wake distance): the same time; nothing here asks how long the leg is
        assertEquals(arrival - 200, armed(start + 300)!!, 0.0)
        // too late for the early one: 3 minutes after the arrival, as before
        assertEquals(arrival + RingRule.BACKUP_AFTER_ARRIVAL, armed(arrival - 100)!!, 0.0)
        // backup off: none
        assertNull(armed(start + 60, on = false))
        // a bus leg in Berlin, 2 km: 200 s before too
        assertEquals(arrival - 200, WakeRules.backupAt(arrival, false, 2000.0, start, true)!!, 0.0)
    }

    /** (B12) In Germany: no automatic plans home or to school, no last way home; in the Netherlands or unknown: as before. */
    @Test fun awayInGermany() {
        assertTrue(Country.awayInGermany(GeoPoint(52.5219, 13.4132)))
        assertFalse(Country.awayInGermany(GeoPoint(52.08889, 5.11028)))
        assertFalse(Country.awayInGermany(GeoPoint(53.1844, 7.19937)))
        assertFalse(Country.awayInGermany(GeoPoint(51.2172, 4.4211)))
        assertFalse(Country.awayInGermany(null))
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
