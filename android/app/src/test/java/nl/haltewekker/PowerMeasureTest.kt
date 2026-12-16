package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.logs.BatteryDay
import nl.haltewekker.logs.BatteryLog
import nl.haltewekker.logs.BatteryReport
import nl.haltewekker.logs.BehindRule
import nl.haltewekker.logs.CostKind
import nl.haltewekker.logs.GPSMode
import nl.haltewekker.logs.GPSReason
import nl.haltewekker.logs.GpsLabel
import nl.haltewekker.logs.LogScrub
import nl.haltewekker.logs.LogScrubKnown
import nl.haltewekker.logs.NetCount
import nl.haltewekker.logs.PowerReport
import nl.haltewekker.logs.RideCost
import nl.haltewekker.logs.WakeCount
import nl.haltewekker.logs.WatchCost
import nl.haltewekker.ride.RideAccuracy
import nl.haltewekker.ride.RideGPS
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.ZoneId
import java.time.ZonedDateTime

/**
 * (0.23.0, power wave P1, iOS `PowerMeasureTests`) The battery and data log's new rows and shared lines against
 * docs/power-vectors.json (iOS checks the same file), and the Android-only rules: the GPS labels, behind the screen.
 */
class PowerMeasureTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/power-vectors.json", "../docs/power-vectors.json", "docs/power-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun JsonObject.s(k: String) = (this[k] as? JsonPrimitive)?.takeIf { it.isString }?.content
    private fun JsonObject.d(k: String) = (this[k] as? JsonPrimitive)?.takeIf { !it.isString }?.content?.toDoubleOrNull()
    private fun JsonObject.i(k: String) = d(k)?.toInt()
    private fun JsonObject.b(k: String) = (this[k] as? JsonPrimitive)?.takeIf { !it.isString }?.content?.toBooleanStrictOrNull()
    private fun JsonObject.o(k: String) = (this[k] as? JsonObject) ?: JsonObject(emptyMap())
    private fun list(k: String) = (v[k] as JsonArray).map { it.jsonObject }
    private fun nums(o: JsonObject) = o.mapValues { (it.value as JsonPrimitive).content.toDouble() }
    private fun ints(o: JsonObject) = o.mapValues { (it.value as JsonPrimitive).content.toDouble().toInt() }
    private fun net(o: JsonObject): MutableMap<String, NetCount> = o.mapValues { (_, e) ->
        val n = e.jsonObject
        NetCount(n.i("requests") ?: 0, n.i("body") ?: 0, n.i("wire") ?: 0, n.i("mobile") ?: 0, n.i("measured") ?: 0)
    }.toMutableMap()

    private val zone = ZoneId.of("Europe/Amsterdam")
    /** A synthetic day start (01:00 there), so the vectors' few hours stay on one day. */
    private val base = ZonedDateTime.of(2001, 3, 4, 1, 0, 0, 0, zone).toEpochSecond().toDouble()
    private class Box { var data: String? = null }

    @Test fun costKindsAndLabels() {
        val kinds = list("costKinds")
        assertEquals(kinds.map { it.s("key") }.toSet(), CostKind.entries.map { it.key }.toSet())
        for (k in kinds) assertEquals(k.s("key"), k.s("label"), CostKind.byKey(k.s("key")!!)!!.label)
        for (c in list("costKindOf")) assertEquals(c.toString(), c.s("kind"), CostKind.of(c.s("path")!!, c.s("host")).key)
        assertEquals(CostKind.TRIP_UPDATES, CostKind.ofUrl("https://gtfs.ovapi.nl/nl/tripUpdates.pb"))
    }

    @Test fun askedRows() {
        for (c in list("asked")) {
            val week = c["week"]!!.jsonArray.map { it.jsonObject }.map { it.i("ago")!! to net(it.o("net")) }
            val today = week.firstOrNull { it.first == 0 }?.second ?: emptyMap()
            val rows = PowerReport.asked(today, week, c.d("hoursToday")!!)
            val want = c["rows"]!!.jsonArray.map { it.jsonObject }
            assertEquals(c.s("name"), want.map { it.s("kind") }, rows.map { it.kind.key })
            for ((w, r) in want.zip(rows)) {
                assertEquals(w.s("label"), r.kind.label)
                assertEquals(c.s("name"), w.s("value"), r.value)
                assertEquals(c.s("name"), w.s("detail"), r.detail)
            }
        }
    }

    @Test fun wakesByReason() {
        val reasons = list("wakeReasons").map { it.s("key") to it.s("label") }
        assertEquals(reasons, PowerReport.wakeReasons.map { it.key to it.label })
        for (c in list("wakes")) {
            val box = Box()
            val l = BatteryLog({ box.data }, { box.data = it }, zone)
            var t = base
            for (e in c["events"]!!.jsonArray.map { it.jsonObject }) { l.wake(e.s("reason")!!, e.b("front") ?: false, t); t += 60 }
            val d = l.snapshot(t).days.lastOrNull() ?: BatteryDay("x")
            assertEquals(c.s("name"), ints(c.o("wakes")), d.wakes.toMap())
            assertEquals(c.i("total"), PowerReport.wakeTotal(d.wakes))
            assertEquals(c.s("page"), PowerReport.wakesPage(d.wakes))
            assertEquals(c.s("day"), PowerReport.wakesDay(d.wakes))
        }
    }

    /**
     * (0.23.1, power P2) A wake counts only when it woke the app: a home circle or an alarm while a ride, a watch or the
     * look after leaving a place keeps RideService running woke nothing (as iOS counts none while a ride or watch keeps
     * the app awake). And Android counts every reason the vectors give it.
     */
    @Test fun wakeOnlyWhenItWokeTheApp() {
        assertTrue(WakeCount.counts(front = false, running = false))
        assertFalse(WakeCount.counts(front = true, running = false))
        assertFalse(WakeCount.counts(front = false, running = true))
        assertFalse(WakeCount.counts(front = true, running = true))
        val box = Box()
        val l = BatteryLog({ box.data }, { box.data = it }, zone)
        l.wake("regionExit", false, base)                       // woke the app: the look starts after it
        l.wake("regionEnter", false, base + 60, running = true) // during the ride: the service runs already
        l.wake("alarm", false, base + 120, running = true)
        l.wake("alarm", false, base + 180)                      // after the ride: it woke the app
        l.wake("widget", true, base + 240, running = false)     // on screen
        assertEquals(mapOf("regionExit" to 1, "alarm" to 1), l.snapshot(base + 300).days.last().wakes.toMap())
        val android = list("wakeReasons").filter { r -> r["platforms"]!!.jsonArray.any { it.jsonPrimitive.content == "android" } }.map { it.s("key")!! }
        assertEquals(android.toSet(), PowerReport.wakeReasons.map { it.key }.filter { it != "backstop" && it != "launch" }.toSet())
    }

    private fun watch(o: JsonObject, app: String?) = WatchCost(o.s("kind")!!, o.d("start")!!, o.d("end"), o.d("batteryStart"), o.d("batteryEnd"),
        o.b("unplugged") ?: true, nums(o.o("gps")).toMutableMap(), net(o.o("net")), o.i("bursts") ?: 0, o.d("cpu") ?: 0.0, app)

    @Test fun watchRowsAndLines() {
        assertEquals(list("watchKinds").map { it.s("key") to it.s("label") }, PowerReport.watchKinds.map { it.key to it.label })
        val cls = v.o("gpsClass")
        assertEquals("full", cls.s(GPSMode.BEST.key)); assertEquals("full", cls.s(GPSMode.TEN.key)); assertEquals("cheap", cls.s(GPSMode.HUNDRED.key))
        for (c in list("watches")) {
            val w = watch(c.o("watch"), c.s("app"))
            assertEquals(c.d("fullGPS")!!, w.fullGPS, 1e-9)
            assertEquals(c.d("cheap")!!, w.cheap, 1e-9)
            assertEquals(c.i("requests"), w.requests)
            assertEquals(c.i("bytes"), w.bytes)
            assertEquals(c.s("name"), c.s("row"), PowerReport.watchRow(w))
            assertEquals(c.s("name"), c.s("detail"), PowerReport.watchDetail(w))
            assertEquals(c.s("name"), c.s("line"), PowerReport.watchLine(w))
        }
    }

    private fun mode(k: String?) = GPSMode.entries.firstOrNull { it.key == k }
    private fun reason(k: String?) = GPSReason.entries.firstOrNull { it.key == k }
    private fun kind(k: String?) = CostKind.byKey(k!!)!!

    @Test fun watchThroughTheLog() {
        for (c in list("watchLog")) {
            val box = Box()
            val l = BatteryLog({ box.data }, { box.data = it }, zone, app = c.s("app")!!)
            var last: WatchCost? = null
            for (e in c["calls"]!!.jsonArray.map { it.jsonObject }) {
                val t = base + e.d("t")!!
                when (e.s("call")) {
                    "watchStart" -> l.watchStart(e.s("kind")!!, t, e.d("battery"), e.b("unplugged") ?: true)
                    "gps" -> l.gps(e.s("channel")!!, mode(e.s("mode")), reason(e.s("reason")), t)
                    "request" -> l.request(kind(e.s("kind")), e.i("body")!!, t)
                    "wire" -> l.wire(kind(e.s("kind")), e.i("bytes")!!, e.b("mobile") ?: false, t)
                    "watchEnd" -> last = l.watchEnd(t, e.d("battery"), e.b("unplugged") ?: true)
                    "rideStart" -> last = l.rideStart(t, e.d("battery"), e.b("unplugged") ?: true)
                }
            }
            val w = last!!
            assertEquals(c.s("name"), nums(c.o("gps")), w.gps.toMap())
            assertEquals(c.i("requests"), w.requests)
            assertEquals(c.i("bytes"), w.bytes)
            assertEquals(c.i("bursts"), w.bursts)
            assertEquals(c.s("name"), c.s("line"), PowerReport.watchLine(w))
            val s = l.snapshot(base + 3000)
            assertNull(s.watch)
            assertEquals(listOf(w), s.watches)
        }
    }

    @Test fun honestBattery() {
        for (c in list("battery")) {
            val box = Box()
            val l = BatteryLog({ box.data }, { box.data = it }, zone)
            for (e in c["calls"]!!.jsonArray.map { it.jsonObject }) {
                val t = base + e.d("t")!!
                when (e.s("call")) {
                    "rideStart" -> l.rideStart(t)
                    "rideEnd" -> l.rideEnd(t)
                    else -> l.battery(e.d("level")!!, e.b("unplugged")!!, t)
                }
            }
            val d = l.snapshot(base + 30_000).days.last()
            val n = c.s("name")
            assertEquals(n, c.d("drop")!!, d.drop, 1e-6)
            assertEquals(n, c.d("unplugged")!!, d.unplugged, 1e-6)
            assertEquals(n, c.d("offDrop")!!, d.offDrop, 1e-6)
            assertEquals(n, c.d("offUnplugged")!!, d.offUnplugged, 1e-6)
            assertEquals(n, c.i("skipped"), d.skipped)
            assertEquals(n, c.s("perHour"), BatteryReport.perHour(d))
            assertEquals(n, c.s("offPerHour"), PowerReport.offPerHour(d))
        }
    }

    @Test fun updatesByCause() {
        assertEquals(list("updateCauses").map { it.s("key") to it.s("label") }, PowerReport.updateCauses.map { it.key to it.label })
        for (c in list("updates")) {
            val causes = ints(c.o("causes"))
            val start = c.d("start")!!; val end = c.d("end")!!; val total = c.i("total")!!
            assertEquals(c.s("name"), c.s("page"), PowerReport.updatesPage(start, end, total, causes))
            assertEquals(c.s("name"), c.s("line"), PowerReport.updatesLine(start, end, total, causes))
        }
    }

    @Test fun updatesCountedWithTheRide() {
        val l = BatteryLog({ null }, { }, zone)
        l.rideStart(base)
        l.activityUpdate(base + 1, "say"); l.activityUpdate(base + 2, "meaningful"); l.activityUpdate(base + 3, "meaningful"); l.activityUpdate(base + 4)
        val r = l.rideEnd(base + 600)!!
        assertEquals(4, r.activityUpdates)
        assertEquals(mapOf("say" to 1, "meaningful" to 2), r.updates.toMap())
        assertEquals("4 lock-screen updates · 0.4/min · status 1, times and stops 2", PowerReport.updatesPage(r))
    }

    @Test fun phoneMeters() {
        assertEquals(list("osKeys").map { Triple(it.s("key"), it.s("label"), it.s("unit")) },
            PowerReport.osKeys.map { Triple(it.key, it.label, it.unit.name.lowercase()) })
        for (c in list("os")) assertEquals(c.s("name"), c.s("line"), PowerReport.osLine(nums(c.o("os"))))
    }

    /**
     * Readings are cumulative since Android last reset them: the first is a base, what's new counts, a key new since the
     * reading before counts whole, and a reading with any key lower than before (a reset, unplugged after a charge)
     * counts each key whole: the use since the reset isn't lost.
     */
    @Test fun phoneMeterDeltas() {
        assertEquals(emptyMap<String, Double>(), PowerReport.osDelta(null, mapOf("gps" to 100.0)))
        assertEquals(mapOf("gps" to 50.0, "jobs" to 2.0), PowerReport.osDelta(mapOf("gps" to 100.0, "cpu" to 10.0), mapOf("gps" to 150.0, "cpu" to 10.0, "jobs" to 2.0)))
        // a reset: gps reads lower, so cpu (higher than before by chance) counts whole too
        assertEquals(mapOf("gps" to 20.0, "cpu" to 41.0), PowerReport.osDelta(mapOf("gps" to 400.0, "cpu" to 40.0), mapOf("gps" to 20.0, "cpu" to 41.0)))
        assertEquals(emptyMap<String, Double>(), PowerReport.osDelta(mapOf("gps" to 10.0), mapOf("gps" to Double.NaN)))
        val l = BatteryLog({ null }, { }, zone)
        l.os(mapOf("gps" to 100.0, "cpu" to 10.0), base)
        l.rideStart(base + 10)
        l.os(mapOf("gps" to 400.0, "cpu" to 40.0), base + 600)
        val r = l.rideEnd(base + 600)!!
        l.os(mapOf("gps" to 20.0, "cpu" to 5.0), base + 1200)        // reset (the morning unplug): 20 and 5 since it
        l.os(mapOf("gps" to 80.0, "cpu" to 7.0), base + 1800)
        val d = l.snapshot(base + 1900).days.last()
        assertEquals(mapOf("gps" to 300.0, "cpu" to 30.0), r.os.toMap())
        assertEquals(300.0 + 20 + 60, d.os["gps"]!!, 1e-9)
        assertEquals(30.0 + 5 + 2, d.os["cpu"]!!, 1e-9)
    }

    /**
     * The first reading of a day goes to the day before when the reading before was then and that day has counts, also
     * in a new run of the app (the time of the last reading is kept with the log); else to the day of the reading.
     */
    @Test fun phoneMetersAtANewDay() {
        val box = Box()
        val evening = base + 20 * 3600                                    // 21:00 on the first day
        val morning = base + 30 * 3600                                    // 07:00 on the next
        val l = BatteryLog({ box.data }, { box.data = it }, zone)
        l.os(mapOf("gps" to 100.0), evening - 600)
        l.os(mapOf("gps" to 160.0), evening)
        l.flush(evening + 1)
        val next = BatteryLog({ box.data }, { box.data = it }, zone)      // a new run of the app
        next.os(mapOf("gps" to 400.0), morning)
        next.os(mapOf("gps" to 450.0), morning + 600)
        val days = next.snapshot(morning + 700).days
        assertEquals(listOf(60.0 + 240.0, 50.0), days.map { it.os["gps"] ?: 0.0 })
        // the reading before two days back: today's
        val far = BatteryLog({ null }, { }, zone)
        far.os(mapOf("gps" to 100.0), base)
        far.os(mapOf("gps" to 300.0), base + 2 * 86_400)
        val fd = far.snapshot(base + 2 * 86_400 + 1).days
        assertEquals(listOf(200.0), fd.map { it.os["gps"] ?: 0.0 })
        // the day before with nothing counted (no day kept): today's
        val box2 = Box()
        val a = BatteryLog({ box2.data }, { box2.data = it }, zone)
        a.os(mapOf("gps" to 100.0), evening)                              // the first reading: a base, no day kept
        a.flush(evening + 1)
        val b = BatteryLog({ box2.data }, { box2.data = it }, zone)
        b.os(mapOf("gps" to 130.0), morning)
        val bd = b.snapshot(morning + 1).days
        assertEquals(1, bd.size)
        assertEquals(30.0, bd[0].os["gps"]!!, 1e-9)
        assertEquals(b.dayKey(morning), bd[0].day)
    }

    @Test fun dayLinesDue() {
        for (c in list("dayDue")) {
            val days = c["days"]!!.jsonArray.map { (it as JsonPrimitive).content }
            val through = (c["through"] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content
            val due = PowerReport.dayDue(days, through, c.s("today")!!)
            assertEquals(c.toString(), c["due"]!!.jsonArray.map { (it as JsonPrimitive).content }, due)
            val t = java.time.LocalDate.parse(c.s("today"))
            assertEquals(c["ago"]!!.jsonArray.map { (it as JsonPrimitive).content.toInt() },
                due.map { java.time.temporal.ChronoUnit.DAYS.between(java.time.LocalDate.parse(it), t).toInt() })
        }
    }

    private fun day(o: JsonObject): BatteryDay {
        val d = BatteryDay("2001-01-01", gps = nums(o.o("gps")).toMutableMap(), net = net(o.o("net")))
        d.bursts = o.i("bursts") ?: 0; d.cpu = o.d("cpu") ?: 0.0; d.foreground = o.d("foreground") ?: 0.0; d.background = o.d("background") ?: 0.0
        d.activityUpdates = o.i("activityUpdates") ?: 0; d.checks = o.i("checks") ?: 0
        d.drop = o.d("drop") ?: 0.0; d.unplugged = o.d("unplugged") ?: 0.0; d.offDrop = o.d("offDrop") ?: 0.0; d.offUnplugged = o.d("offUnplugged") ?: 0.0
        d.skipped = o.i("skipped") ?: 0; d.starts = o.i("starts") ?: 0; d.circleSets = o.i("circleSets") ?: 0
        d.circles = o.i("circles") ?: 0; d.circleFires = o.i("circleFires") ?: 0
        d.wakes.putAll(ints(o.o("wakes"))); d.os.putAll(nums(o.o("os")))
        (o["apps"] as? JsonArray)?.forEach { d.apps.add((it as JsonPrimitive).content) }
        return d
    }

    @Test fun dayLines() {
        assertEquals(list("gpsReasons").map { it.s("key") to it.s("label") }, GPSReason.entries.map { it.key to it.label })
        for (c in list("day")) assertEquals(c.s("name"), c.s("line"), PowerReport.dayLine(day(c.o("day")), c.i("ago")!!, c.b("longRides")!!))
        assertEquals("today", PowerReport.agoWords(0))
    }

    @Test fun askedDayPart() {
        for (c in list("askedDay")) assertEquals(c.s("name"), c.s("part"), PowerReport.askedDay(net(c.o("net"))))
    }

    /** The log writes each finished day's line once, at the first flush of a new day (none written yet: only the latest). */
    @Test fun dayLinesFromTheLog() {
        val box = Box()
        val l = BatteryLog({ box.data }, { box.data = it }, zone, app = "0.23.0 (111)")
        val d1 = base; val d2 = base + 86_400; val d3 = base + 2 * 86_400
        l.request(CostKind.PLAN, 1000, d1)
        assertTrue(l.dayLinesDue(d1 + 60, true).isEmpty())
        l.request(CostKind.PLAN, 1000, d2)
        val first = l.dayLinesDue(d2 + 60, true)
        assertEquals(1, first.size)
        assertTrue(first[0], first[0].startsWith("day · yesterday · GPS full 0 min"))
        assertTrue(first[0].endsWith(" · long rides saver on · version 0.23.0 (111)"))
        assertTrue(l.dayLinesDue(d2 + 120, true).isEmpty())
        l.flush(d2 + 130)
        val again = BatteryLog({ box.data }, { box.data = it }, zone, app = "0.23.0 (111)")
        assertTrue(again.dayLinesDue(d2 + 200, true).isEmpty())
        val next = again.dayLinesDue(d3 + 10, false)
        assertEquals(1, next.size)
        assertTrue(next[0].contains("1 requests"))
    }

    /** Due day lines aren't marked written until they're kept (in the field log, on the phone): a run that ends first writes them next time. */
    @Test fun dayLinesMarkedOnlyOnceKept() {
        val box = Box()
        val l = BatteryLog({ box.data }, { box.data = it }, zone, app = "0.23.0 (111)")
        l.request(CostKind.PLAN, 1000, base)
        val next = base + 86_400
        val due = l.dayLinesPending(next, true)
        assertEquals(1, due.lines.size)
        assertEquals(l.dayKey(base), due.through)
        l.flush(next + 1)
        // the run ended before the lines were kept: the next run still has them due
        val again = BatteryLog({ box.data }, { box.data = it }, zone, app = "0.23.0 (111)")
        val due2 = again.dayLinesPending(next + 60, true)
        assertEquals(due.lines, due2.lines)
        again.dayLinesKept(due2.through!!)
        assertTrue(again.dayLinesPending(next + 120, true).lines.isEmpty())
        again.dayLinesKept("2000-01-01")                                    // never back
        assertTrue(again.dayLinesPending(next + 180, true).lines.isEmpty())
    }

    @Test fun rideTail() {
        for (c in list("rideTail")) {
            val r = RideCost(c.d("start")!!, c.d("end"), app = c.s("app"))
            r.activityUpdates = c.i("total")!!
            r.updates.putAll(ints(c.o("causes")))
            r.os.putAll(nums(c.o("os")))
            c.i("mAh")?.let { r.chargeStart = 2_000_000 + it * 1000; r.chargeEnd = 2_000_000 }
            assertEquals(c.s("name"), c.s("tail"), PowerReport.rideTail(r))
        }
        val r = RideCost(0.0, chargeStart = 1_000_000, chargeEnd = 900_000)
        assertEquals(100, r.mAh)
        r.unplugged = false
        assertNull(r.mAh)
        assertNull(RideCost(0.0, chargeStart = 1_000, chargeEnd = 2_000).mAh)
        assertNull(RideCost(0.0, chargeStart = Int.MIN_VALUE, chargeEnd = 2_000).mAh)
    }

    @Test fun rideCarriesItsVersionAndCharge() {
        val l = BatteryLog({ null }, { }, zone, app = "0.23.0 (111)")
        l.rideStart(base, 0.8, charge = 3_000_000)
        l.request(CostKind.TRIP, 1000, base + 60)
        val r = l.rideEnd(base + 1200, 0.78, charge = 2_900_000)!!
        assertEquals("0.23.0 (111)", r.app)
        assertEquals(100, r.mAh)
        assertTrue(BatteryReport.fieldLine(r, zone).endsWith(" · 100 mAh · version 0.23.0 (111)"))
        assertEquals(listOf("0.23.0 (111)"), l.snapshot(base + 1300).days.last().apps)
    }

    @Test fun sharedLinesSurviveTheScrub() {
        val lines = (v["scrub"] as JsonArray).map { (it as JsonPrimitive).content } +
            list("watches").map { it.s("line")!! } + list("watchLog").map { it.s("line")!! } + list("day").map { it.s("line")!! } +
            list("askedDay").mapNotNull { it.s("part")?.takeIf { p -> p.isNotEmpty() } }
        assertTrue(lines.size >= 10)
        for (l in lines) assertEquals(l, l, LogScrub.line(l, LogScrubKnown()))
        // and the log's own lines are scrubbed as any: a place the phone knows goes
        val d = day(list("day")[0].o("day"))
        val line = PowerReport.dayLine(d, 1, true)
        assertEquals(line, LogScrub.line(line, LogScrubKnown(homes = listOf("Kerkstraat 12"))))
        for (w in listOf("lat ", "lon ", "lat:", "lon:", "[coord]", "[id]", "[link]")) assertFalse(w, line.contains(w))
    }

    /** Starts; the home circles set again (a set with none, as with no background location, isn't counted); their fires. */
    @Test fun startsAndCircles() {
        val l = BatteryLog({ null }, { }, zone)
        l.start(base); l.start(base + 60)
        l.circles(6, base + 61); l.circles(5, base + 120); l.circles(0, base + 130)
        l.circleFired(base + 140); l.circleFired(base + 150)
        val d = l.snapshot(base + 200).days.last()
        assertEquals(2, d.starts)
        assertEquals(2, d.circleSets)
        assertEquals(11, d.circles)
        assertEquals(2, d.circleFires)
        assertTrue(PowerReport.dayLine(d, 0, true).contains(" · home circles set 2× (11 circles) · home circles fired 2× · "))
        val none = BatteryLog({ null }, { }, zone)
        none.circles(0, base)
        assertFalse(PowerReport.dayLine(none.snapshot(base + 1).days.lastOrNull() ?: BatteryDay("x"), 0, true).contains("home circles"))
    }

    /**
     * The battery's last reading is kept with the log: a span between two runs of the app counts (outside rides too);
     * one across a ride that was on when the app ended doesn't.
     */
    @Test fun batteryAcrossRuns() {
        val box = Box()
        val a = BatteryLog({ box.data }, { box.data = it }, zone)
        a.battery(0.90, true, base)
        a.flush(base + 1)
        val b = BatteryLog({ box.data }, { box.data = it }, zone)
        b.battery(0.87, true, base + 3 * 3600)
        val d = b.snapshot(base + 3 * 3600 + 1).days.last()
        assertEquals(3.0, d.drop, 1e-6); assertEquals(3.0 * 3600, d.unplugged, 1e-6)
        assertEquals(3.0, d.offDrop, 1e-6); assertEquals(3.0 * 3600, d.offUnplugged, 1e-6)
        // a ride ended, then the app: the span after its end is outside rides
        b.rideStart(base + 4 * 3600); b.battery(0.86, true, base + 4 * 3600)
        b.battery(0.84, true, base + 5 * 3600); b.rideEnd(base + 5 * 3600)
        b.flush(base + 5 * 3600 + 1)
        val c = BatteryLog({ box.data }, { box.data = it }, zone)
        c.battery(0.83, true, base + 6 * 3600)
        val cd = c.snapshot(base + 6 * 3600 + 1).days.last()
        assertEquals(3.0 + 1 + 2 + 1, cd.drop, 1e-6)
        assertEquals(3.0 + 1, cd.offDrop, 1e-6)                        // (the spans read with the ride on are the day's only)
        // a ride on when the app ended: the span after isn't counted
        c.rideStart(base + 7 * 3600); c.battery(0.80, true, base + 7 * 3600)
        c.flush(base + 7 * 3600 + 1)
        val e = BatteryLog({ box.data }, { box.data = it }, zone)
        e.battery(0.70, true, base + 9 * 3600)
        val ed = e.snapshot(base + 9 * 3600 + 1).days.last()
        assertEquals(cd.drop + 3, ed.drop, 1e-6)                         // 0.83 → 0.80 counted before; 0.80 → 0.70 not
        assertEquals(cd.offDrop, ed.offDrop, 1e-6)
    }

    /** Flushes from two threads at once: each stores whole, and the last one stored is the newest copy. */
    @Test fun flushesOneAtATime() {
        val stored = java.util.Collections.synchronizedList(ArrayList<String>())
        val inStore = java.util.concurrent.atomic.AtomicInteger(0)
        var overlap = false
        val l = BatteryLog({ null }, { t -> if (inStore.incrementAndGet() > 1) overlap = true; Thread.sleep(2); stored.add(t); inStore.decrementAndGet() }, zone)
        val threads = (0 until 4).map { k -> Thread { repeat(25) { i -> l.check(base + k * 100 + i); l.flush(base + k * 100 + i) } } }
        threads.forEach { it.start() }; threads.forEach { it.join() }
        assertFalse(overlap)
        val last = kotlinx.serialization.json.Json.parseToJsonElement(stored.last()).jsonObject
        val checks = last["days"]!!.jsonArray.sumOf { (it.jsonObject["checks"] as? JsonPrimitive)?.content?.toInt() ?: 0 }
        assertEquals(100, checks)
    }

    // MARK: Android only

    /** M3: what really ran: the rough tier without the GPS chip, the far tier, GPS off, and why. */
    @Test fun gpsLabels() {
        assertEquals(GPSMode.HUNDRED, GpsLabel.mode(RideAccuracy.REDUCED_MS, gps = true, network = true))
        assertEquals(GPSMode.TEN, GpsLabel.mode(RideAccuracy.REDUCED_MS, gps = true, network = false))
        assertNull(GpsLabel.mode(RideAccuracy.REDUCED_MS, gps = false, network = false))
        assertEquals(GPSMode.TEN, GpsLabel.mode(RideGPS.intervalMs(true), gps = true, network = true))
        assertEquals(GPSMode.BEST, GpsLabel.mode(RideGPS.intervalMs(false), gps = true, network = true))
        assertEquals(GPSMode.BEST, GpsLabel.mode(3_000, gps = true, network = false))
        assertEquals(GPSMode.BEST, GpsLabel.mode(1_000, gps = true, network = true))
        assertEquals(GPSMode.HUNDRED, GpsLabel.mode(3_000, gps = false, network = true))
        assertNull(GpsLabel.mode(3_000, gps = false, network = false))
        assertEquals(GPSReason.RIDE, GpsLabel.reason(ride = true, changeLow = false, watching = false))
        assertEquals(GPSReason.CHANGE, GpsLabel.reason(ride = true, changeLow = true, watching = true))
        assertEquals(GPSReason.FASTEST, GpsLabel.reason(ride = false, changeLow = false, watching = true))
        assertEquals(GPSReason.REGION, GpsLabel.reason(ride = false, changeLow = false, watching = false))
    }

    /** M5: behind the screen only while something really runs (a ride, a watch, a look). */
    @Test fun behindOnlyWhileRunning() {
        assertEquals(true, BehindRule.scene(front = true, running = false))
        assertEquals(true, BehindRule.scene(front = true, running = true))
        assertEquals(false, BehindRule.scene(front = false, running = true))
        assertNull(BehindRule.scene(front = false, running = false))
        val l = BatteryLog({ null }, { }, zone)
        l.scene(BehindRule.scene(false, true), base)
        l.scene(BehindRule.scene(false, false), base + 600)
        l.scene(BehindRule.scene(true, false), base + 1200)
        val d = l.snapshot(base + 1500).days.last()
        assertEquals(600.0, d.background, 1e-9)
        assertEquals(300.0, d.foreground, 1e-9)
    }

    /** A saved log from before (no new fields) reads as it was; the new fields come back after a write. */
    @Test fun oldFilesStillRead() {
        val box = Box()
        box.data = """{"days":[{"day":"2001-01-01","bursts":2,"drop":3.0,"unplugged":3600.0}],"rides":[{"start":1.0,"end":61.0,"checks":2}]}"""
        val l = BatteryLog({ box.data }, { box.data = it }, zone, app = "0.23.0 (111)")
        val s = l.snapshot(base)
        assertEquals(2, s.days[0].bursts)
        assertEquals(0, s.days[0].skipped)
        assertTrue(s.watches.isEmpty())
        assertNull(s.rides[0].app)
        l.watchStart(PowerReport.BEFORE_TRIP, base)
        l.watchEnd(base + 60)
        l.wake("widget", false, base + 61)
        l.flush(base + 62)
        val again = BatteryLog({ box.data }, { box.data = it }, zone).snapshot(base + 63)
        assertEquals(1, again.watches.size)
        assertEquals(mapOf("widget" to 1), again.days.last().wakes.toMap())
    }

    /** Android's own keys to the raw readings: the mobile radio's time comes in microseconds, every other time in milliseconds. */
    @Test fun osMetersRawUnits() {
        val given = mapOf(android.os.health.UidHealthStats.TIMER_MOBILE_RADIO_ACTIVE to 1_800_000_000.0,      // 30 min in µs
            android.os.health.UidHealthStats.TIMER_GPS_SENSOR to 900_000.0,                                  // 15 min in ms
            android.os.health.UidHealthStats.MEASUREMENT_USER_CPU_TIME_MS to 1_000.0,
            android.os.health.UidHealthStats.MEASUREMENT_SYSTEM_CPU_TIME_MS to 500.0,
            android.os.health.UidHealthStats.MEASUREMENT_MOBILE_RX_BYTES to 3_000.0,
            android.os.health.UidHealthStats.MEASUREMENT_MOBILE_TX_BYTES to 1_000.0)
        val r = nl.haltewekker.logs.OsMeters.reading(nl.haltewekker.logs.OsMeters.rawOf { given[it] })
        assertEquals(mapOf("radio" to 1800.0, "gps" to 900.0, "cpu" to 1.5, "cellular" to 4000.0), r.toMap())
        assertEquals("phone: GPS 15 min, mobile radio 30 min, CPU 2 s, mobile data 0.0 MB", PowerReport.osLine(r))
    }

    /** The phone's raw meters (milliseconds for a time) as the log keeps them: seconds, counts, bytes; nothing else. */
    @Test fun osMetersReading() {
        val r = nl.haltewekker.logs.OsMeters.reading(mapOf("gps" to 90_000.0, "cpu" to 1_500.0, "alarms" to 7.0, "cellular" to 2048.0,
            "radio" to -1.0, "audio" to Double.NaN, "somethingElse" to 5.0))
        assertEquals(mapOf("gps" to 90.0, "cpu" to 1.5, "alarms" to 7.0, "cellular" to 2048.0), r.toMap())
        assertTrue(nl.haltewekker.logs.OsMeters.reading(emptyMap()).isEmpty())
    }

    /** The meters read just before a ride starts count to the day only; those read at its end to the ride too. */
    @Test fun metersBeforeARideAreTheDays() {
        val l = BatteryLog({ null }, {}, zone, app = "0.23.0 (111)")
        l.os(mapOf("gps" to 100.0), base)
        l.os(mapOf("gps" to 160.0), base + 60)                   // before the ride: 60 s, the day's
        l.rideStart(base + 60, 0.9, true)
        l.os(mapOf("gps" to 400.0), base + 900)                  // at its end: 240 s, the ride's and the day's
        val r = l.rideEnd(base + 900, 0.88, true, 1)!!
        assertEquals(240.0, r.os["gps"]!!, 1e-9)
        assertEquals(300.0, l.snapshot(base + 901).days.last().os["gps"]!!, 1e-9)
    }

    /** A watch's end for another kind (the look's, after a watch before a trip began) leaves the watch on. */
    @Test fun watchEndOfAnotherKind() {
        val l = BatteryLog({ null }, {}, zone, app = "0.23.0 (111)")
        l.watchStart(PowerReport.AUTO_LOOK, base)
        val ended = l.watchStart(PowerReport.BEFORE_TRIP, base + 30)
        assertEquals(PowerReport.AUTO_LOOK, ended?.kind)
        assertNull(l.watchEnd(base + 31, kind = PowerReport.AUTO_LOOK))
        assertTrue(l.watching)
        assertEquals(PowerReport.BEFORE_TRIP, l.watchEnd(base + 90, kind = PowerReport.BEFORE_TRIP)?.kind)
        assertFalse(l.watching)
    }
}
