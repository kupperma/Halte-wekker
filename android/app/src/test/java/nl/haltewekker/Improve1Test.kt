package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import nl.haltewekker.data.LineLabel
import nl.haltewekker.data.TransitParse
import nl.haltewekker.data.VehicleKind
import nl.haltewekker.ride.ChangeGuide
import nl.haltewekker.ride.NextLegNudge
import nl.haltewekker.ride.QuietRing
import nl.haltewekker.ride.RingRule
import nl.haltewekker.ride.ShortLeg
import nl.haltewekker.ride.TripEnd
import nl.haltewekker.ride.WaitStart
import nl.haltewekker.ride.WakeRules
import nl.haltewekker.travel.BoardDedupe
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * (Improve wave 1, Android 0.24.1, iOS 0.57.1 Improve1Tests) Against docs/improve1-vectors.json, the vectors iOS checks
 * too: the backup kept once armed in its last 30 s (A2), the "Start next leg" notification at an underground German
 * change (A3), honest short-leg words (A4), the trip-end decision iOS mirrors (C2), German line labels (B13), the German
 * board's twins (B16), the S-Bahn's one kind (B17) and German stand names (B18).
 */
class Improve1Test {
    private fun file(vararg names: String) = names.map(::File).first { it.exists() }
    private val v: JsonObject by lazy {
        Json.parseToJsonElement(file("../../docs/improve1-vectors.json", "../docs/improve1-vectors.json", "docs/improve1-vectors.json").readText()).jsonObject
    }

    private fun JsonObject.p(k: String): JsonPrimitive? = (this[k] as? JsonPrimitive)?.takeIf { it !is JsonNull }
    private fun JsonObject.s(k: String): String? = p(k)?.takeIf { it.isString }?.content
    private fun JsonObject.d(k: String): Double? = p(k)?.takeIf { !it.isString }?.content?.toDoubleOrNull()
    private fun JsonObject.b(k: String): Boolean = p(k)!!.content.toBooleanStrict()
    private fun JsonObject.i(k: String): Int = p(k)!!.content.toInt()
    private fun cases(k: String) = v[k]!!.jsonArray.map { it.jsonObject }
    private fun JsonObject.name() = s("name") ?: "?"

    @Test fun everySectionIsThere() {
        assertEquals(1, v.i("version"))
        for (k in listOf("keepBefore", "nextLegNudge", "nextLegSince", "nextLegAct", "nextLegWords", "shortWords", "tripEndDecide",
            "germanShort", "label", "sameLine", "boardDedupe", "kind", "stand")) assertTrue(k, cases(k).isNotEmpty())
    }

    // MARK: A2

    @Test fun keepBefore() {
        for (c in cases("keepBefore")) {
            val got = RingRule.keepBefore(c.d("arrival"), c.b("isTrain"), c.d("wakeMetres")!!, c.d("now")!!, c.b("enabled"), c.b("armed"))
            assertEquals(c.name(), c.d("want"), got)
        }
    }

    @Test fun keepBeforeNotArmedIsTheOldRule() {
        for (c in cases("keepBefore").filter { !it.b("armed") }) {
            assertEquals(c.name(), WakeRules.backupAt(c.d("arrival"), c.b("isTrain"), c.d("wakeMetres")!!, c.d("now")!!, c.b("enabled")),
                RingRule.keepBefore(c.d("arrival"), c.b("isTrain"), c.d("wakeMetres")!!, c.d("now")!!, c.b("enabled"), false))
        }
    }

    @Test fun quietRingKeepsAnArmedBackupBeforeTheStop() {
        // a train, 2 km: 120 s before an arrival at 2000; 20 s before that time a live refresh re-schedules it
        val arrival = 2000.0; val now = 1860.0
        assertEquals(2180.0, QuietRing.backupAt(arrival, true, 2000.0, 0.0, now, on = true, quiet = false)!!, 0.0)       // as before: after it
        assertEquals(1880.0, QuietRing.backupAt(arrival, true, 2000.0, 0.0, now, on = true, quiet = false, armed = true)!!, 0.0)
        // a quiet German leg (no after-arrival backup) keeps its time ring too
        assertNull(QuietRing.backupAt(arrival, true, 2000.0, 0.0, now, on = true, quiet = true))
        assertEquals(1880.0, QuietRing.backupAt(arrival, true, 2000.0, 0.0, now, on = true, quiet = true, armed = true)!!, 0.0)
        // never later: the stop moved sooner while armed rings at once
        assertEquals(1861.0, QuietRing.backupAt(1900.0, true, 2000.0, 0.0, now, on = true, quiet = false, armed = true)!!, 0.0)
        // the backup off: none, armed or not
        assertNull(QuietRing.backupAt(arrival, true, 2000.0, 0.0, now, on = false, quiet = false, armed = true))
        // far off: the same time armed or not
        assertEquals(QuietRing.backupAt(arrival, true, 2000.0, 0.0, 1000.0, on = true, quiet = false),
            QuietRing.backupAt(arrival, true, 2000.0, 0.0, 1000.0, on = true, quiet = false, armed = true))
    }

    /** (A2 review) The re-schedules of one change, as `RideService.scheduleBackup` runs them, through `QuietRing.pick`. */
    @Test fun armedOnlyForTheRideItWasArmedFor() {
        val a = QuietRing.rideKey(1000.0, 1, "20300107_10:00_de-VBB_100001")
        val b = QuietRing.rideKey(1000.0, 1, "20300107_10:00_de-VBB_100009")
        // leg 2's planned ride A, arriving at 3000 (a train, 2 km wake: 120 s lead), armed far off
        val far = QuietRing.pick(null, a, 3000.0, true, 2000.0, 1500.0, 1600.0, on = true, quiet = false)
        assertEquals(2880.0, far.at!!, 0.0); assertEquals(a, far.armedFor)
        // the same ride in its last 30 s: kept before the arrival
        val kept = QuietRing.pick(far.armedFor, a, 3000.0, true, 2000.0, 1500.0, 2860.0, on = true, quiet = false)
        assertEquals(2880.0, kept.at!!, 0.0); assertEquals(a, kept.armedFor)
        // at the change "Take the faster one": ride B on the same leg arrives at 1700, 100 s from now. Never "now + 1" from
        // ride A's arming (a ring on the platform): B's own time, 3 minutes after its arrival, as before this wave
        val swapped = QuietRing.pick(far.armedFor, b, 1700.0, true, 2000.0, 1500.0, 1600.0, on = true, quiet = false)
        assertEquals(1880.0, swapped.at!!, 0.0); assertNull(swapped.armedFor)
        // ride B far enough off: armed for B from then on, and kept in B's last 30 s
        val bFar = QuietRing.pick(far.armedFor, b, 2000.0, true, 2000.0, 1500.0, 1600.0, on = true, quiet = false)
        assertEquals(1880.0, bFar.at!!, 0.0); assertEquals(b, bFar.armedFor)
        assertEquals(1880.0, QuietRing.pick(bFar.armedFor, b, 2000.0, true, 2000.0, 1500.0, 1860.0, on = true, quiet = false).at!!, 0.0)
        // another trip (another start) on the same leg number and ride: from nothing
        val other = QuietRing.rideKey(5000.0, 1, "20300107_10:00_de-VBB_100001")
        assertEquals(3180.0, QuietRing.pick(a, other, 3000.0, true, 2000.0, 1500.0, 2860.0, on = true, quiet = false).at!!, 0.0)
        // the next leg: from nothing too
        val next = QuietRing.rideKey(1000.0, 2, "20300107_10:00_de-VBB_100001")
        assertEquals(3180.0, QuietRing.pick(a, next, 3000.0, true, 2000.0, 1500.0, 2860.0, on = true, quiet = false).at!!, 0.0)
        // never armed: as before this wave (QuietRing.backupAt unarmed)
        for (now in listOf(1600.0, 2860.0, 2990.0))
            assertEquals(QuietRing.backupAt(3000.0, true, 2000.0, 1500.0, now, on = true, quiet = false),
                QuietRing.pick(null, a, 3000.0, true, 2000.0, 1500.0, now, on = true, quiet = false).at)
        // a quiet German leg: armed for this ride keeps its time ring, another ride has none (no after-arrival backup)
        assertEquals(2880.0, QuietRing.pick(a, a, 3000.0, true, 2000.0, 1500.0, 2860.0, on = true, quiet = true).at!!, 0.0)
        assertNull(QuietRing.pick(a, b, 3000.0, true, 2000.0, 1500.0, 2860.0, on = true, quiet = true).at)
    }

    @Test fun keptBeforeIsNeverLaterThanTheOldBackup() {
        // for any one arrival the before time is at least 300 s before the after-arrival one
        for (now in listOf(1000.0, 1850.0, 1870.0, 1899.0, 1990.0, 2100.0)) {
            val kept = QuietRing.backupAt(2000.0, true, 2000.0, 0.0, now, on = true, quiet = false, armed = true)!!
            val old = QuietRing.backupAt(2000.0, true, 2000.0, 0.0, now, on = true, quiet = false)
            if (old != null) assertTrue("now $now", kept <= old)
        }
    }

    // MARK: A3

    @Test fun nextLegNudge() {
        for (c in cases("nextLegNudge")) {
            val got = NextLegNudge.due(c.b("german"), c.b("hasNext"), c.s("state")!!, c.d("since"), c.d("lastFix"), c.d("now")!!, c.b("told"), c.b("ringPending"))
            assertEquals(c.name(), c.b("want"), got)
        }
    }

    @Test fun nextLegSince() {
        for (c in cases("nextLegSince")) {
            assertEquals(c.name(), c.d("want"), NextLegNudge.since(c.s("state")!!, c.d("arrival"), c.d("ended"), c.d("nextDeparture")))
        }
    }

    @Test fun nextLegAct() {
        for (c in cases("nextLegAct")) {
            val got = NextLegNudge.acts(c.i("nudgeLeg"), c.d("nudgeTrip")!!, c.i("currentLeg"), c.d("currentTrip")!!, c.s("state")!!, c.b("hasNext"), c.b("ringPending"))
            assertEquals(c.name(), c.b("want"), got)
        }
    }

    @Test fun nextLegWords() {
        for (c in cases("nextLegWords")) {
            val w = NextLegNudge.words(c.s("line")!!)
            assertEquals(c.name(), c.s("title"), w.title)
            assertEquals(c.name(), c.s("body"), w.body)
            assertEquals(c.name(), c.s("action"), w.action)
        }
    }

    // MARK: A4

    @Test fun shortWords() {
        for (c in cases("shortWords")) {
            val (title, body) = ShortLeg.words(c.s("stop")!!, c.b("ringsByTime"))
            assertEquals(c.name(), c.s("title"), title)
            assertEquals(c.name(), c.s("body"), body)
        }
    }

    @Test fun shortWordsDefaultIsToday() {
        assertEquals(ShortLeg.words("Stop A", false), ShortLeg.words("Stop A"))
        assertTrue(ShortLeg.words("Stop A").second.endsWith("no alarm."))
    }

    // MARK: C2

    @Test fun tripEndDecide() {
        for (c in cases("tripEndDecide")) {
            val l = TripEnd.Look(
                c.i("leg"), c.i("firstLeg"), c.b("vehicleFound"), c.b("asleep"), c.b("awake"),
                c.d("legStart")!!, c.d("departure")!!, c.d("standingSince"), c["listed"]!!.jsonArray.map { it.jsonPrimitive.content.toDouble() },
                c.d("toStart"), c.d("toFirstStop"), c.d("accuracy")!!,
                c.d("metresToStop"), c.d("wakeMetres"), c.d("offRoad"), c.d("now")!!,
            )
            assertEquals(c.name(), c.s("want"), TripEnd.decide(l))
        }
    }

    // MARK: B13

    @Test fun germanShort() {
        for (c in cases("germanShort")) assertEquals(c.name(), c.s("want"), LineLabel.germanShort(c.s("short"), c.s("mode"), c.s("tripId")))
    }

    @Test fun label() {
        for (c in cases("label")) {
            val got = LineLabel.label(c.s("mode")!!, c.b("train"), c.s("short"), c.s("display"), c.s("long"), c.s("tripShort"), c.s("agency"), c.s("tripId"))
            assertEquals(c.name(), c.s("want"), got)
        }
    }

    @Test fun labelIsTodaysOffGermanFeeds() {
        // every Dutch and Belgian case: the label with the trip id cleared of its feed is the same
        for (c in cases("label").filter { !LineLabel.deFeed(it.s("tripId")) }) {
            val got = LineLabel.label(c.s("mode")!!, c.b("train"), c.s("short"), c.s("display"), c.s("long"), c.s("tripShort"), c.s("agency"), c.s("tripId"))
            val raw = LineLabel.clean(c.s("short"))?.let { if (c.b("train")) LineLabel.trainLabel(it) else it }
            if (raw != null) assertEquals(c.name(), raw, got)
        }
    }

    private fun obj(c: JsonObject, vararg keys: Pair<String, String>): JsonObject = buildJsonObject {
        for ((from, to) in keys) c[from]?.takeIf { it !is JsonNull }?.let { put(to, it) }
    }

    @Test fun sameLine() {
        for (c in cases("sameLine")) {
            val p = c["plan"]!!.jsonObject; val m = c["map"]!!.jsonObject
            val planJson = obj(p, "tripId" to "tripId", "short" to "routeShortName", "display" to "displayName", "tripShort" to "tripShortName", "agency" to "agencyName")
            val plan = TransitParse.lineOf(planJson, p.s("mode")!!, p.b("train"))
            val mapJson = obj(m, "tripId" to "tripId", "short" to "routeShortName")
            val map = TransitParse.mapLine(mapJson, m.s("mode")!!, m.b("train"))
            assertEquals("${c.name()} ($plan / $map)", c.b("want"), WaitStart.sameLine(plan, map))
        }
    }

    // MARK: B16

    private fun row(o: JsonObject) = BoardDedupe.Row(o.s("tripId")!!, o.s("stationId")!!, o.s("line")!!, o.d("scheduled")!!, o.s("tripShort"), o.b("realTime"))

    @Test fun boardDedupe() {
        for (c in cases("boardDedupe")) {
            val rows = c["rows"]!!.jsonArray.map { row(it.jsonObject) }
            val want = c["want"]!!.jsonArray.map { it.jsonPrimitive.content.toInt() }
            // (review) `prefer`: your own trips' ids, none when missing
            val prefer = (c["prefer"] as? JsonArray)?.map { it.jsonPrimitive.content }?.toSet() ?: emptySet()
            assertEquals(c.name(), want, BoardDedupe.keep(rows, prefer))
            // shown() keeps the same items, and never drops an item it has no row for
            assertEquals(c.name(), want.map { rows[it] }, BoardDedupe.shown(rows, prefer) { it })
            val withNone: List<BoardDedupe.Row?> = rows + listOf(null)
            assertEquals(c.name(), want.map { rows[it] } + listOf(null), BoardDedupe.shown(withNone, prefer) { it })
            // a preferred row is never the one dropped
            for ((i, r) in rows.withIndex()) if (r.tripId in prefer) assertTrue(c.name(), i in want)
        }
    }

    @Test fun boardDedupeWithoutPreferIsAsBefore() {
        for (c in cases("boardDedupe").filter { it["prefer"] == null }) {
            val rows = c["rows"]!!.jsonArray.map { row(it.jsonObject) }
            assertEquals(c.name(), BoardDedupe.keep(rows), BoardDedupe.keep(rows, emptySet()))
        }
        assertTrue(cases("boardDedupe").any { it["prefer"] != null })
    }

    // MARK: B17

    @Test fun kind() {
        for (c in cases("kind")) {
            val shown = VehicleKind.shownMode(c.s("mode")!!, c.s("tripId"))
            assertEquals(c.name(), c.s("shownMode"), shown)
            assertEquals(c.name(), c.s("kind"), VehicleKind.of(shown, c.s("line")!!, c.b("isTrain")).name.lowercase())
        }
    }

    // MARK: B18

    @Test fun stand() {
        for (c in cases("stand")) assertEquals(c.name(), c.s("want"), ChangeGuide.stand(c.s("track"), c.b("german")))
    }

    @Test fun deFeedParsesLikeBelgianTrip() {
        assertTrue(LineLabel.deFeed("20300107_10:00_de-VBB_100001"))
        assertTrue(LineLabel.deFeed("20300107_10:00_de-DELFI_100002"))
        assertFalse(LineLabel.deFeed("20300107_10:00_nl-OpenOV_100005"))
        assertFalse(LineLabel.deFeed("20300107_10:00_be-sncb_100007"))
        assertFalse(LineLabel.deFeed("2030010_10:00_de-VBB_1"))
        assertFalse(LineLabel.deFeed("de-VBB_1"))
        assertFalse(LineLabel.deFeed(null))
        assertEquals("de-VBB", LineLabel.feed("20300107_10:00_de-VBB_1_2"))
    }

    // MARK: B13, B16, B17 through the parsers (made-up answers)

    @Test fun germanBoardThroughTheParser() {
        val vbb = "20300107_10:00_de-VBB_100001"; val delfi = "20300107_10:00_de-DELFI_100002"
        fun row(trip: String, stop: String, num: String, live: Boolean) =
            """{"place":{"name":"Stop A","stopId":"$stop","departure":"2030-01-07T10:00:00Z","scheduledDeparture":"2030-01-07T10:00:00Z"},
                "mode":"REGIONAL_RAIL","realTime":$live,"routeShortName":"RE1 ($num)","tripShortName":"$num","headsign":"Stop B","tripId":"$trip"}"""
        val a = TransitParse.parseStopTimes("""{"stopTimes":[${row(vbb, "de-VBB_de:11000:900100001::1", "3739", true)}]}""", "de-VBB_de:11000:900100001::1")!!
        val b = TransitParse.parseStopTimes("""{"stopTimes":[${row(delfi, "de-DELFI_de:11000:900100001:1:50", "003739", false)}]}""", "de-DELFI_de:11000:900100001:1:50")!!
        assertEquals("RE1", a[0].line)                  // " (3739)" gone (B13)
        assertEquals("3739", a[0].num); assertEquals("003739", b[0].num)
        val shown = BoardDedupe.departures(a + b)       // the live VBB row stays (B16)
        assertEquals(listOf(vbb), shown.map { it.tripId })
        // a Dutch board keeps its label and every row
        val nl = TransitParse.parseStopTimes("""{"stopTimes":[${row("20300107_10:00_nl-OpenOV_100005", "nl-OpenOV_1", "3739", true)}]}""", "nl-OpenOV_1")!!
        assertEquals("RE1 (3739)", nl[0].line)
        assertEquals(nl, BoardDedupe.departures(nl))
    }

    @Test fun sBahnOnTheMapIsATrain() {
        val body = """[{"mode":"METRO","departure":"2030-01-07T10:00:00Z","arrival":"2030-01-07T10:02:00Z","polyline":"_p~iF~ps|U_ulLnnqC",
            "trips":[{"tripId":"20300107_10:00_de-VBB_100003","routeShortName":"S7"}]},
            {"mode":"METRO","departure":"2030-01-07T10:00:00Z","arrival":"2030-01-07T10:02:00Z","polyline":"_p~iF~ps|U_ulLnnqC",
            "trips":[{"tripId":"20300107_10:00_nl-OpenOV_100009","routeShortName":"E"}]}]"""
        val segs = TransitParse.parseMapTrips(body)
        assertEquals(2, segs.size)
        assertEquals("METRO", segs[0].mode)             // parsed modes stay as they are (Berlin D7)
        assertEquals(VehicleKind.TRAIN, segs[0].kind)   // shown as the S-Bahn it is (B17)
        assertEquals(VehicleKind.METRO, segs[1].kind)   // a Dutch metro: as before
    }
}
