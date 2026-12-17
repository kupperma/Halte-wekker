package nl.haltewekker

import nl.haltewekker.ride.RideThrift
import nl.haltewekker.travelcore.TravelFiles
import nl.haltewekker.ui.Locator
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (power P3, and-gps-L5) The home and walk screens ask the network only as the GPS's backup. */
class NetBackupTest {
    @Test fun homeWaitsLongerThanAWalkersGap() {
        // walking (about 1.4 m/s), a fix 25 m apart comes about every 18 s: the network waits longer than that
        assertTrue(Locator.NET_QUIET > 25 / 1.4)
        assertFalse(RideThrift.networkWanted(gps = true, goodAge = 30.0, near = false, quiet = Locator.NET_QUIET))
        assertTrue(RideThrift.networkWanted(gps = true, goodAge = Locator.NET_QUIET, near = false, quiet = Locator.NET_QUIET))
        assertTrue(RideThrift.networkWanted(gps = true, goodAge = null, near = false, quiet = Locator.NET_QUIET))   // no good fix yet
        assertTrue(RideThrift.networkWanted(gps = false, goodAge = 1.0, near = false, quiet = Locator.NET_QUIET))  // no GPS: on
        assertTrue(RideThrift.goodGps(60.0)); assertFalse(RideThrift.goodGps(61.0)); assertFalse(RideThrift.goodGps(-1.0))
    }

    /** Only the home asks for it; the setup's first fix keeps both, as before. */
    @Test fun onlyTheHomeUsesTheBackup() {
        val ui = File(TravelFiles.root, "android/app/src/main/java/nl/haltewekker/ui")
        val home = File(ui, "screens/HomeScreen.kt").readText()
        val setup = File(ui, "screens/SetupScreen.kt").readText()
        assertTrue(home.contains("Locator.updates(context, 5000, 25f, netBackup = true)"))
        assertFalse(setup.contains("netBackup"))
        val walk = File(ui, "screens/WalkScreen.kt").readText()
        assertTrue(walk.contains("main.postDelayed(netAgain, 15_000L)"))
        assertTrue(walk.contains("main.removeCallbacks(netAgain)"))
    }
}
