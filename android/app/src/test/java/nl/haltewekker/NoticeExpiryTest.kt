package nl.haltewekker

import nl.haltewekker.ride.NoticeExpiry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

/** (0.10.20, iOS 0.42.25 `NoticeExpiryTests`) A ride's notices replace each other and go when they no longer apply. */
class NoticeExpiryTest {
    @Test fun boardingNoticesGoAfterTwoMinutes() {
        assertEquals(2.0, NoticeExpiry.minutes(NoticeExpiry.GO_BOARD)!!, 0.0)
        assertEquals(2.0, NoticeExpiry.minutes("autostart")!!, 0.0)
        assertEquals(10.0, NoticeExpiry.minutes("autostart-ask")!!, 0.0)
        val now = 1_800_000_000.0
        assertEquals(listOf(NoticeExpiry.GO_BOARD), NoticeExpiry.due(listOf(NoticeExpiry.GO_BOARD to now - 130), now))
        assertEquals(emptyList<String>(), NoticeExpiry.due(listOf(NoticeExpiry.GO_BOARD to now - 100), now))
    }

    @Test fun clearedOnMoments() {
        val tags = listOf("alarm", "alarm-again", "backup", "goboard", "autostart", "arrived-Breda", "ready-1800000000-1",
            "wrongbus-1800000000", "otherbus-x", "platform-6F1A", "busy-1", "go-abc", null)
        assertEquals(listOf("goboard", "autostart", "otherbus-x"), NoticeExpiry.dueOn(tags, NoticeExpiry.Moment.STOP_PASSED))
        assertEquals(listOf("goboard", "autostart", "arrived-Breda", "ready-1800000000-1", "wrongbus-1800000000", "otherbus-x"),
            NoticeExpiry.dueOn(tags, NoticeExpiry.Moment.LEG_STARTED))
        assertEquals(listOf("goboard", "autostart", "ready-1800000000-1", "wrongbus-1800000000", "otherbus-x"),
            NoticeExpiry.dueOn(tags, NoticeExpiry.Moment.RIDE_ENDED))
        for (m in NoticeExpiry.Moment.values()) {
            val gone = NoticeExpiry.dueOn(tags, m)
            for (keep in listOf("alarm", "alarm-again", "backup", "platform-6F1A", "busy-1", "go-abc")) assertFalse(keep, gone.contains(keep))
        }
    }
}
