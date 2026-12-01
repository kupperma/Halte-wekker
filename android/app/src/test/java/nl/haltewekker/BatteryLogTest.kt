package nl.haltewekker

import nl.haltewekker.logs.BatteryDay
import nl.haltewekker.logs.BatteryLog
import nl.haltewekker.logs.BatteryReport
import nl.haltewekker.logs.CostKind
import nl.haltewekker.logs.GPSMode
import nl.haltewekker.logs.GPSReason
import nl.haltewekker.logs.NetCount
import nl.haltewekker.logs.RideCost
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.ZoneId
import java.time.ZonedDateTime

/** (iOS `BatteryLogTests`, the same cases) the battery and data log: counters per day and per ride, the page's lines. */
class BatteryLogTest {
    private val zone = ZoneId.of("Europe/Amsterdam")
    private fun at(d: Int, h: Int, m: Int = 0) = ZonedDateTime.of(2026, 11, d, h, m, 0, 0, zone).toEpochSecond().toDouble()
    private val t0 = at(17, 18)
    private class Box { var data: String? = null }
    private fun log(box: Box = Box()) = BatteryLog({ box.data }, { box.data = it }, zone)

    @Test fun gpsMinutesPerModeAndReason() {
        val l = log()
        l.gps("trip", GPSMode.BEST, GPSReason.FASTEST, t0)
        l.gps("trip", GPSMode.HUNDRED, GPSReason.FASTEST, t0 + 600)
        l.gps("trip", GPSMode.BEST, GPSReason.RIDE, t0 + 900)
        l.gps("trip", null, null, t0 + 2700)
        l.gps("home", GPSMode.TEN, GPSReason.HOME, t0 + 3000)
        val d = l.snapshot(t0 + 3060).days.last()
        assertEquals("2026-11-17", d.day)
        assertEquals(600.0, d.gps["best|fastest"]!!, 0.001)
        assertEquals(300.0, d.gps["hundredMetres|fastest"]!!, 0.001)
        assertEquals(1800.0, d.gps["best|ride"]!!, 0.001)
        assertEquals(60.0, d.gps["tenMetres|home"]!!, 0.001)
        assertEquals(2400.0, d.gpsSeconds(GPSMode.BEST), 0.001)
        assertEquals(900.0, d.gpsSeconds(GPSReason.FASTEST), 0.001)
        assertEquals(2760.0, d.gpsTotal, 0.001)
    }

    @Test fun intervalSplitsAtMidnight() {
        val l = log()
        val late = at(17, 23, 50)
        l.gps("trip", GPSMode.BEST, GPSReason.RIDE, late)
        l.scene(false, late)
        val s = l.snapshot(late + 1200)
        assertEquals(listOf("2026-11-17", "2026-11-18"), s.days.map { it.day })
        assertEquals(600.0, s.days[0].gps["best|ride"]!!, 0.001)
        assertEquals(600.0, s.days[1].gps["best|ride"]!!, 0.001)
        assertEquals(600.0, s.days[0].background, 0.001)
        assertEquals(600.0, s.days[1].background, 0.001)
    }

    @Test fun requestsBytesAndRadioWakes() {
        val l = log()
        l.request(CostKind.PLAN, 120_000, t0)
        l.request(CostKind.PLAN, 100_000, t0 + 2)
        l.request(CostKind.OVAPI, 0, t0 + 11)
        l.request(CostKind.TRIP, 11_000, t0 + 40)
        l.wire(CostKind.PLAN, 30_000, true, t0 + 1)
        l.wire(CostKind.OVAPI, 190_000, false, t0 + 11)
        val d = l.snapshot(t0 + 60).days.last()
        assertEquals(2, d.net["plan"]?.requests)
        assertEquals(220_000, d.net["plan"]?.body)
        assertEquals(30_000, d.net["plan"]?.shown)
        assertEquals(11_000, d.net["trip"]?.shown)
        assertEquals(30_000, d.mobile)
        assertEquals(2, d.bursts)
        assertEquals(10.0 + 2 + 9 + 10, d.burstSeconds, 0.001)
        assertEquals(4, d.requests)
        assertTrue(d.measured)
        assertEquals(listOf(CostKind.OVAPI, CostKind.PLAN, CostKind.TRIP), BatteryReport.kinds(d).map { it.kind })
    }

    @Test fun mobileBodiesWhenNotMeasured() {
        val l = log()
        l.request(CostKind.PLAN, 5_000, t0, mobile = true)
        l.request(CostKind.PLAN, 7_000, t0 + 1, mobile = false)
        val d = l.snapshot(t0 + 2).days.last()
        assertFalse(d.measured)
        assertEquals(5_000, d.mobile)
    }

    @Test fun cpuBatteryAndCounters() {
        val l = log()
        l.cpu(100.0, t0); l.cpu(112.5, t0 + 60); l.cpu(3.0, t0 + 120); l.cpu(5.0, t0 + 180)
        l.battery(0.80, true, t0)
        l.battery(0.78, true, t0 + 1800)
        l.battery(0.78, false, t0 + 2000)
        l.battery(0.90, false, t0 + 3000)
        l.battery(0.89, true, t0 + 3600)
        l.battery(0.88, true, t0 + 5400)
        l.battery(-1.0, true, t0 + 5500)
        l.activityUpdate(t0); l.activityUpdate(t0 + 1)
        l.check(t0)
        val d = l.snapshot(t0 + 6000).days.last()
        assertEquals(14.5, d.cpu, 0.001)
        assertEquals(3.0, d.drop, 0.001)
        assertEquals(3600.0, d.unplugged, 0.001)
        assertEquals("3.0 %/h", BatteryReport.perHour(d))
        assertEquals(2, d.activityUpdates)
        assertEquals(1, d.checks)
    }

    @Test fun rideCost() {
        val l = log()
        l.gps("trip", GPSMode.BEST, GPSReason.FASTEST, t0 - 600)
        l.request(CostKind.PLAN, 50_000, t0 - 300)
        l.rideStart(t0, 0.70)
        l.gps("trip", GPSMode.BEST, GPSReason.RIDE, t0)
        l.gps("trip", GPSMode.TEN, GPSReason.RIDE, t0 + 360)
        l.request(CostKind.TRIP, 11_000, t0 + 400)
        l.wire(CostKind.TRIP, 4_000, true, t0 + 400)
        l.check(t0 + 401)
        l.activityUpdate(t0 + 402)
        l.gps("trip", GPSMode.BEST, GPSReason.RIDE, t0 + 1440)
        val r = l.rideEnd(t0 + 1440, 0.66, legs = 2)!!
        assertEquals(360.0, r.gps["best"]!!, 0.001)
        assertEquals(1080.0, r.gps["tenMetres"]!!, 0.001)
        assertEquals(11_000, r.body)
        assertEquals(4_000, r.bytes)
        assertEquals(4_000, r.mobile)
        assertEquals(1, r.checks)
        assertEquals(1, r.activityUpdates)
        assertEquals(4.0, r.drop!!, 0.001)
        assertEquals(2, r.legs)
        assertEquals("Ride 18:00–18:24 · 24 min (2 legs) · −4% · GPS best 6 min / 10 m 18 min · 0.0 MB", BatteryReport.rideLine(r, zone))
        assertTrue(BatteryReport.fieldLine(r, zone).startsWith("cost · 18:00–18:24 · 24 min (2 legs) · −4%"))
        assertTrue(BatteryReport.fieldLine(r, zone).contains("1 checks · 1 notification updates"))
        assertNull(l.rideEnd(t0 + 2000))
        val s = l.snapshot(t0 + 2000)
        assertEquals(1, s.rides.size)
        assertNull(s.ride)
    }

    @Test fun rideDropWords() {
        val r = RideCost(t0, batteryStart = 0.5)
        r.end = t0 + 600
        assertEquals("battery ?", BatteryReport.drop(r))
        r.batteryEnd = 0.5
        assertEquals("−<1%", BatteryReport.drop(r))
        r.batteryEnd = 0.44
        assertEquals("−6%", BatteryReport.drop(r))
        r.unplugged = false
        assertEquals("charging", BatteryReport.drop(r))
        assertEquals("Ride 18:00–18:10 · 10 min · charging · GPS off · 0.0 MB (body size)", BatteryReport.rideLine(r, zone))
    }

    @Test fun chargingDuringARide() {
        val l = log()
        l.rideStart(t0, 0.5)
        l.battery(0.55, false, t0 + 300)
        val r = l.rideEnd(t0 + 600, 0.6)!!
        assertNull(r.drop)
        assertEquals("charging", BatteryReport.drop(r))
    }

    @Test fun ridesAndDaysAreCapped() {
        val l = log()
        for (i in 0 until 40) {
            l.request(CostKind.PLAN, 1, t0 + i * 86_400.0 / 2)
            l.rideStart(t0 + i * 86_400.0 / 2)
            l.rideEnd(t0 + i * 86_400.0 / 2 + 60)
        }
        val s = l.snapshot(t0 + 30 * 86_400.0)
        assertEquals(BatteryLog.KEEP_RIDES, s.rides.size)
        assertTrue(s.days.size <= BatteryLog.KEEP_DAYS)
        assertEquals(s.days.map { it.day }.sorted(), s.days.map { it.day })
    }

    @Test fun savedAndLoaded() {
        val box = Box()
        val a = log(box)
        a.request(CostKind.PLAN, 1000, t0)
        a.rideStart(t0); a.rideEnd(t0 + 60)
        a.rideStart(t0 + 100)
        a.flush(t0 + 150)
        assertNotNull(box.data)
        val b = log(box)
        val s = b.snapshot(t0 + 200)
        assertEquals(1, s.days.first().net["plan"]?.requests)
        assertEquals(1, s.rides.size)
        assertNull(s.ride)
        b.clear()
        assertTrue(b.snapshot(t0 + 300).rides.isEmpty())
    }

    @Test fun bars() {
        val d = BatteryDay("2026-11-17")
        d.gps["best|ride"] = 60.0 * 60
        d.gps["hundredMetres|fastest"] = 20.0 * 60
        d.bursts = 100
        d.cpu = 6.0 * 60
        d.background = 120.0 * 60
        d.foreground = 47.0 * 60
        d.net["ovapi"] = NetCount(10, 2_000_000, 1_900_000, 1_900_000, 10)
        val bars = BatteryReport.bars(d)
        assertEquals(listOf("GPS", "Network", "CPU", "Background"), bars.map { it.title })
        assertEquals(1.0, bars[0].fraction, 0.0)
        assertEquals(15.0 / 64, bars[1].fraction, 0.001)
        assertEquals(6.0 / 64, bars[2].fraction, 0.001)
        assertEquals(6.0 / 64, bars[3].fraction, 0.001)
        assertEquals("1 h 20", bars[0].value)
        assertTrue(bars[0].detail.contains("best 1 h 00 · 100 m 20 min"))
        assertTrue(bars[0].detail.contains("why: rides 1 h 00 · Fastest trip 20 min"))
        assertEquals("1.8 MB", bars[1].value)
        assertEquals("on screen 47 min", bars[3].detail)
        assertTrue(BatteryReport.bars(BatteryDay("x")).all { it.fraction == 0.0 })
    }

    @Test fun mobileTodayAndWeek() {
        val l = log()
        val days = (0 until 9).map { i ->
            BatteryDay(l.dayKey(t0 - i * 86_400.0)).also { it.net["plan"] = NetCount(1, 0, 1_000_000, 1_000_000, 1) }
        }
        val m = BatteryReport.mobile(days.reversed(), t0) { l.dayKey(it) }
        assertEquals(1_000_000, m.today)
        assertEquals(7_000_000, m.week)
        assertTrue(m.measured)
        assertFalse(BatteryReport.mobile(emptyList(), t0) { l.dayKey(it) }.measured)
    }

    @Test fun kindsByAddress() {
        assertEquals(CostKind.PLAN, CostKind.of("/v5/plan"))
        assertEquals(CostKind.PLAN, CostKind.of("/api/v5/plan"))
        assertEquals(CostKind.TRIP, CostKind.of("/v5/trip"))
        assertEquals(CostKind.TRIP, CostKind.of("/api/v5/trip"))
        assertEquals(CostKind.MAP_TRIPS, CostKind.of("/v1/map/trips"))
        assertEquals(CostKind.MAP_STOPS, CostKind.of("/v1/map/stops"))
        assertEquals(CostKind.STOPTIMES, CostKind.of("/v6/stoptimes"))
        assertEquals(CostKind.GEOCODE, CostKind.of("/v1/geocode"))
        assertEquals(CostKind.OVAPI, CostKind.of("/nl/vehiclePositions.pb", "gtfs.ovapi.nl"))
        assertEquals(CostKind.NS_VEHICLES, CostKind.of("/ns/vehicles"))
        assertEquals(CostKind.RELAY, CostKind.of("/ns/departures"))
        assertEquals(CostKind.WEATHER, CostKind.of("/v1/forecast", "api.open-meteo.com"))
    }

    @Test fun durationsAndSizes() {
        assertEquals("0 min", BatteryReport.duration(0.0))
        assertEquals("40 s", BatteryReport.duration(40.0))
        assertEquals("6 min", BatteryReport.duration(6 * 60.0))
        assertEquals("2 h 06", BatteryReport.duration(126 * 60.0))
        assertEquals("2.1 MB", BatteryReport.mb(2_202_009))
        assertEquals("41 MB", BatteryReport.mb(41 * 1_048_576))
        assertEquals(CostKind.RELAY, CostKind.of("/ns/trips"))
        assertEquals(CostKind.OTHER, CostKind.of("/something"))
    }

    @Test fun textHasNoPlaces() {
        val l = log()
        l.request(CostKind.PLAN, 1000, t0)
        l.rideStart(t0, 0.5)
        l.rideEnd(t0 + 600, 0.49)
        val text = BatteryReport.text(l.snapshot(t0 + 700), t0, { l.dayKey(it) }, zone)
        assertTrue(text.contains("Ride 18:00–18:10 · 10 min · −1%"))
        for (w in listOf("Veghel", "Breda", "lat", "lon", "51.")) assertFalse(text.contains(w))
    }
}
