package nl.haltewekker

import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.core.PowerKeep
import nl.haltewekker.logs.BatteryLog
import nl.haltewekker.logs.CostKind
import nl.haltewekker.logs.GPSMode
import nl.haltewekker.logs.GPSReason
import nl.haltewekker.travelcore.TravelFiles
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.ZoneId

/** (0.23.1, power P2 item 1.7) The small fixes: answers kept a little longer, logs written only when changed, speech only on a ride. */
class PowerKeepTest {
    private val src = File(TravelFiles.root, "android/app/src/main/java/nl/haltewekker")
    private fun code(path: String) = SourceScan.code(File(src, path).readText())

    @Test fun freshFor() {
        assertTrue(PowerKeep.fresh(0.0, PowerKeep.BOARD))
        assertTrue(PowerKeep.fresh(24.9, PowerKeep.BOARD))
        assertFalse(PowerKeep.fresh(25.0, PowerKeep.BOARD))
        assertFalse("none", PowerKeep.fresh(null, PowerKeep.BOARD))
        assertFalse("from the future (a clock set back)", PowerKeep.fresh(-1.0, PowerKeep.BOARD))
        assertFalse("keep 0: asked as before", PowerKeep.fresh(0.0, 0.0))
        assertTrue(PowerKeep.fresh(3599.0, PowerKeep.FORECAST)); assertFalse(PowerKeep.fresh(3600.0, PowerKeep.FORECAST))
        assertTrue(PowerKeep.fresh(2 * 3600.0, PowerKeep.TOMORROW_PLAN)); assertFalse(PowerKeep.fresh(3 * 3600.0, PowerKeep.TOMORROW_PLAN))
    }

    /** One square per ~150 m: two spots 30 m apart share it mostly; its middle is within the square's half diagonal. */
    @Test fun nearStopsSquare() {
        val a = GeoPoint(52.0001, 5.0001)
        val (k, mid) = PowerKeep.cell(a)
        assertEquals(k, PowerKeep.cell(GeoPoint(mid.lat + 0.0002, mid.lon + 0.0003)).first)
        assertTrue(Geo.metres(a, mid) <= PowerKeep.CELL * 0.75)
        assertNotEquals(k, PowerKeep.cell(GeoPoint(a.lat + 0.003, a.lon)).first)      // 330 m on: another square
    }

    @Test fun speechOnlyForARideThatAnnounces() {
        assertTrue(PowerKeep.speech(ride = true, announce = true))
        assertFalse(PowerKeep.speech(ride = true, announce = false))
        assertFalse("a watch, a look, a school alarm", PowerKeep.speech(ride = false, announce = true))
    }

    /** The speech engine isn't started for the service itself or a school alarm; a ride warms it (`warmSpeech`). */
    @Test fun speechWiring() {
        val ride = code("ride/RideService.kt")
        val onCreate = ride.substringAfter("override fun onCreate()").substringBefore("override fun onStartCommand")
        assertFalse(onCreate.contains("AlarmPlayer.warmUp"))
        assertTrue(ride.substringAfter("private fun begin()").substringBefore("private fun ").contains("warmSpeech()"))
        assertFalse(code("school/WakeService.kt").contains("AlarmPlayer.warmUp"))
    }

    /** (and-net-L20, and-net-L7) The school plan asks without shapes and redraws the widget from what it keeps. */
    @Test fun schoolPlanLight() {
        val s = code("school/SchoolAlarm.kt")
        assertTrue(Regex("""Transit\.plan\(home\.planId, school\.planId, be, count = 6, maxTransfers = 4, arriveBy = true, detailed = false\)""").containsMatchIn(s))
        assertTrue(s.contains("NextLeaveWidget.redraw(c)"))
        assertFalse(s.contains("NextLeaveWidget.updateAll(c)"))
    }

    /** (and-net-L19) The ride's change board and the look after leaving a place ask their board as before (kept 0 s). */
    @Test fun rideBoardsAskAsBefore() {
        val ride = code("ride/RideService.kt")
        val boards = ride.lines().filter { it.contains("Transit.board(") }
        assertEquals(boards.toString(), 2, boards.size)
        assertTrue(boards.toString(), boards.all { it.contains("keep = 0.0") })
    }

    /** (and-ui-L7) The platform watch reads NS's board through the shared, one-at-a-time ask. */
    @Test fun platformWatchSharesTheBoard() {
        val p = code("ride/PlatformWatch.kt")
        assertTrue(p.contains("NsBoardText.get("))
        assertFalse(p.contains("/ns/departures") || File(src, "ride/PlatformWatch.kt").readText().contains("\"/ns/departures\""))
    }

    // MARK: (measure-L11) the battery and data log is written only when something changed

    @Test fun batteryLogWritesOnlyWhenChanged() {
        var writes = 0
        var data: String? = null
        val l = BatteryLog({ data }, { data = it; writes++ }, ZoneId.of("UTC"))
        val t = 1_000_000.0                         // a made-up time
        l.flush(t); assertEquals("nothing changed", 0, writes)
        l.request(CostKind.PLAN, 1000, t + 1); l.flush(t + 2); assertEquals("a request", 1, writes)
        l.flush(t + 3); assertEquals("nothing new", 1, writes)
        l.gps("trip", GPSMode.BEST, GPSReason.RIDE, t + 4); l.flush(t + 5); assertEquals(2, writes)
        l.flush(t + 65); assertEquals("GPS time went on", 3, writes)
        l.gps("trip", null, null, t + 66); l.flush(t + 67); assertEquals(4, writes)
        l.flush(t + 600); assertEquals("GPS off, nothing new", 4, writes)
    }

    /** The battery log waits 2 minutes with the app away, 30 s on screen; the field log too (`LogWrite.wait`). */
    @Test fun logWritesPaced() {
        assertTrue(code("logs/BatteryLogStore.kt").contains("LogWrite.wait(front)"))
        assertTrue(code("logs/FieldLog.kt").contains("LogWrite.wait(BatteryLogStore.front)"))
    }

    /** (and-net-L18) The log share asks `LogShareNet` before it uploads. */
    @Test fun logShareOnWifi() {
        assertTrue(code("logs/LogShareStore.kt").contains("LogShareNet.allowed(metered, dataSaver,"))
    }
}
