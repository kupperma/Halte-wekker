package nl.haltewekker

import nl.haltewekker.travel.BusyBus
import nl.haltewekker.travel.TrainCrowd
import org.junit.Assert.assertEquals
import org.junit.Test

/** (iOS 0.42.18 `NSStore.loadCrowd`) NS's crowd forecast as levels for "Often full". */
class TrainCrowdTest {
    @Test fun readsNSTrips() {
        val t = """{"trips":[{"legs":[{"product":{"number":"3540"},"crowdForecast":"HIGH"},{"product":{"number":"800"},"crowdForecast":"low"}]},
            {"legs":[{"product":{"number":"3640"},"crowdForecast":"MEDIUM"},{"product":{"number":"77"},"crowdForecast":"UNKNOWN"},{"product":{},"crowdForecast":"HIGH"}]}]}"""
        assertEquals(mapOf("3540" to 3, "800" to 1, "3640" to 2), TrainCrowd.parseTrips(t))
        assertEquals(emptyMap<String, Int>(), TrainCrowd.parseTrips("nope"))
        assertEquals(emptyMap<String, Int>(), TrainCrowd.parseTrips(null))
    }

    @Test fun levelsAsIOS() {
        assertEquals(BusyBus.Level.FULL, BusyBus.fromCrowd(TrainCrowd.level("HIGH")))
        assertEquals(BusyBus.Level.BUSY, BusyBus.fromCrowd(TrainCrowd.level("MEDIUM")))
        assertEquals(BusyBus.Level.FINE, BusyBus.fromCrowd(TrainCrowd.level("LOW")))
        assertEquals(null, BusyBus.fromCrowd(TrainCrowd.level("")))
    }
}
