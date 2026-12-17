package nl.haltewekker

import nl.haltewekker.auto.ColdStart
import nl.haltewekker.auto.ColdStart.Why
import nl.haltewekker.auto.RegionSpec
import nl.haltewekker.travelcore.TravelFiles
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (0.23.3, power wave P4, PLAN 3.2: and-net-L9, and-ui-L12, and-gps-L11) A light start (`ColdStart`): the home circles
 * kept only when nothing can be missing, set again after a restart, an update, a force-stop and any change; the
 * background work once per phone start, version, day and change. Made-up places only.
 */
class ColdStartTest {
    private val school = RegionSpec("school", 51.0, 5.0, 350.0, entry = true, exit = true)
    private val home0 = RegionSpec("home.0", 51.1, 5.1, 350.0, entry = false, exit = true)
    private val home1 = RegionSpec("home.1", 51.2, 5.2, 350.0, entry = false, exit = true)
    private val set = listOf(school, home0, home1)
    private val allAlive = listOf(true, true, true)

    @Test fun keptWhenSameAndEveryAlertThere() {
        val d = ColdStart.circles(set, set.map { it.copy() }, allAlive)
        assertTrue(d.keep)
        assertEquals(Why.SAME, d.why)
    }

    @Test fun nothingWantedNothingStored() {
        val d = ColdStart.circles(emptyList(), emptyList(), emptyList())
        assertTrue(d.keep)
        assertEquals(Why.NONE, d.why)
    }

    /** A restart: Android forgot every alert (no PendingIntent left): set again (and `BootReceiver` sets them anyway). */
    @Test fun rebootSetsAgain() {
        val d = ColdStart.circles(set, set, listOf(false, false, false))
        assertFalse(d.keep)
        assertEquals(Why.GONE, d.why)
    }

    /** A force-stop (or clearing the app's data) cancels its PendingIntents: even one gone sets them all again. */
    @Test fun forceStopSetsAgain() {
        for (i in set.indices) {
            val alive = set.indices.map { it != i }
            assertFalse("alert $i gone", ColdStart.circles(set, set, alive).keep)
        }
    }

    /** Not one answer per stored circle: not known, so set again. */
    @Test fun aliveOfOtherSizeSetsAgain() {
        assertFalse(ColdStart.circles(set, set, listOf(true, true)).keep)
        assertFalse(ColdStart.circles(set, set, emptyList()).keep)
        assertFalse(ColdStart.circles(set, set, listOf(true, true, true, true)).keep)
    }

    @Test fun changedSetSetsAgain() {
        // a place moved, a radius, a switch (entry / exit), one more or one less, the same ones in another order
        val changes = listOf(
            listOf(school, home0.copy(lat = 51.15), home1),
            listOf(school, home0, home1.copy(radius = 300.0)),
            listOf(school.copy(entry = false), home0, home1),
            listOf(school, home0, home1.copy(exit = false)),
            listOf(school, home0),
            set + RegionSpec("home.2", 51.3, 5.3, 350.0, entry = false, exit = true),
            listOf(home0, school, home1),
            listOf(school, home0, home1.copy(id = "home")),
        )
        for (w in changes) {
            val d = ColdStart.circles(set, w, allAlive)
            assertFalse("$w", d.keep)
            assertEquals(Why.CHANGED, d.why)
        }
    }

    /** Location "all the time" taken away: none wanted, so the stored ones go; given back: they are set again. */
    @Test fun permissionChangesSetAgain() {
        assertEquals(Why.CHANGED, ColdStart.circles(set, emptyList(), allAlive).why)
        assertEquals(Why.CHANGED, ColdStart.circles(emptyList(), set, emptyList()).why)
    }

    /** An app update with the same circles and alerts still there: kept at the start, and `BootReceiver` sets them
     *  again for MY_PACKAGE_REPLACED (checked in the source below); the background work's key changes with the version. */
    @Test fun appUpdate() {
        assertTrue(ColdStart.circles(set, set, allAlive).keep)
        val before = ColdStart.workKey(7, 113, "school=true,calendar=false", "2030-01-02")
        val after = ColdStart.workKey(7, 114, "school=true,calendar=false", "2030-01-02")
        assertNotEquals(before, after)
        assertTrue(ColdStart.workDue(before, after))
    }

    @Test fun workOncePerBootVersionDayAndInputs() {
        val k = ColdStart.workKey(7, 114, "friends=true", "2030-01-02")
        assertFalse("same start, nothing changed", ColdStart.workDue(k, ColdStart.workKey(7, 114, "friends=true", "2030-01-02")))
        assertTrue("a restart", ColdStart.workDue(k, ColdStart.workKey(8, 114, "friends=true", "2030-01-02")))
        assertTrue("what it depends on changed", ColdStart.workDue(k, ColdStart.workKey(7, 114, "friends=false", "2030-01-02")))
        assertTrue("a new day", ColdStart.workDue(k, ColdStart.workKey(7, 114, "friends=true", "2030-01-03")))
        assertTrue("never set up", ColdStart.workDue(null, k))
    }

    /** No boot count from Android: every start sets the work up, as before. */
    @Test fun noBootCountEveryStart() {
        assertNull(ColdStart.workKey(null, 114, "x", "2030-01-02"))
        assertNull(ColdStart.workKey(-1, 114, "x", "2030-01-02"))
        assertTrue(ColdStart.workDue("anything", null))
        assertTrue(ColdStart.workDue(null, null))
        assertEquals("0|114|x|2030-01-02", ColdStart.workKey(0, 114, "x", "2030-01-02"))
    }

    @Test fun logLineHasNoPlaces() {
        assertEquals("start · home circles kept (3)", ColdStart.line(ColdStart.circles(set, set, allAlive), 3))
        assertEquals("start · home circles set again (an alert was gone) (3)", ColdStart.line(ColdStart.circles(set, set, listOf(false, true, true)), 3))
        assertEquals("start · home circles set again (changed) (2)", ColdStart.line(ColdStart.circles(set, listOf(school, home0), allAlive), 2))
        assertEquals("start · home circles none wanted", ColdStart.line(ColdStart.circles(emptyList(), emptyList(), emptyList()), 0))
        for (w in Why.entries) {
            val l = ColdStart.line(ColdStart.Circles(false, w), 6)
            assertFalse(l, Regex("[0-9]+\\.[0-9]+").containsMatchIn(l))      // no coordinates
            assertFalse(l, l.contains("home.") || l.contains("school"))       // no region ids
        }
    }

    @Test fun logOncePerLinePerDay() {
        val t = 1_000_000.0
        assertTrue(ColdStart.logNow("a", null, null, t))
        assertTrue(ColdStart.logNow("a", "b", t, t + 1))
        assertFalse(ColdStart.logNow("a", "a", t, t + 3600))
        assertFalse(ColdStart.logNow("a", "a", t, t + ColdStart.LOG_AGAIN - 1))
        assertTrue(ColdStart.logNow("a", "a", t, t + ColdStart.LOG_AGAIN))
        assertTrue("the clock went back", ColdStart.logNow("a", "a", t, t - 60))
        assertTrue(ColdStart.logNow("a", "a", null, t))
    }

    // MARK: the host: only a start of the process is light; a restart, an update and the settings set them again

    private fun src(path: String) = TravelFiles.repo("android/app/src/main/java/nl/haltewekker/$path").readText()
    private fun body(path: String, decl: String): String =
        SourceScan.body(src(path), decl) ?: throw AssertionError("no body for $decl in $path")

    @Test fun appStartIsLightAndRestoreStaysFirst() {
        val b = body("App.kt", "override fun onCreate\\(")
        assertTrue(b.contains("Regions.atStart(this)"))
        assertFalse("a start keeps the circles when nothing is missing", Regex("Regions\\.update\\(").containsMatchIn(b))
        assertTrue(b.contains("{ Works.update(this) }"))
        assertTrue(b.contains("FriendWork.update(this) }"))
        // the travel core's restore before any other travel event, and after the Friends and log setup as before
        val restore = b.indexOf("TravelHost.restore(this)")
        assertTrue(restore > 0)
        assertTrue(restore < b.indexOf("LiveLinkStore.attach(this)"))
        assertTrue(restore < b.indexOf("LogShareStore.attach(this)"))
    }

    @Test fun bootUpdateAndClockSetAgainAlways() {
        val b = body("work/Works.kt", "class BootReceiver")
        for (a in listOf("ACTION_BOOT_COMPLETED", "ACTION_MY_PACKAGE_REPLACED", "ACTION_TIME_CHANGED", "ACTION_TIMEZONE_CHANGED"))
            assertTrue(a, b.contains("Intent.$a"))
        assertTrue(b.contains("Regions.update(context)"))
        assertTrue(b.contains("Works.update(context)"))
        assertFalse(b.contains("atStart"))
    }

    @Test fun settingsSetAgainAlways() {
        val school = src("ui/screens/SchoolScreens.kt")
        assertTrue(school.contains("LifecycleResumeEffect(Unit) { tick++; Regions.update(c)"))
        assertTrue(school.contains("it.copy(autoStart = v) }; Regions.update(c)"))
        assertTrue(school.contains("it.copy(autoHome = v) }; Regions.update(c)"))
        assertTrue(src("ui/screens/SetupScreen.kt").contains("Regions.update(context)"))
        assertTrue(src("friends/FriendExtrasStore.kt").contains("Regions.update(ctx)"))
        assertTrue(body("auto/Regions.kt", "fun atStart\\(").contains("update(c)"))
    }

    /** (review fix) The host's side of the force-stop guard: `alive` is one live-PendingIntent check per stored circle,
     *  made exactly as [Regions.update] makes and removes them (same index, same id, FLAG_NO_CREATE: null once Android or
     *  a force-stop dropped it), and the circles are kept only on the rule's `keep`; a failure sets them again. */
    @Test fun atStartAsksEveryStoredAlert() {
        val b = body("auto/Regions.kt", "fun atStart\\(")
        assertTrue(b.contains("val old = current(c)"))
        assertTrue(b.contains("ColdStart.circles(old, wantedNow(c), old.mapIndexed { i, r -> pi(c, i, r.id, PendingIntent.FLAG_NO_CREATE) != null })"))
        assertTrue(b.contains("if (d.keep) d to old.size else d to update(c)"))
        assertFalse(Regex("List\\(|listOf\\(|\\{ true \\}").containsMatchIn(b))
        // the `try` body above; its failure path (after it) sets them again
        val all = SourceScan.code(src("auto/Regions.kt"))
        val at = all.indexOf("fun atStart(")
        val tail = all.substring(at, all.indexOf("fun update(c: Context)", at))
        assertTrue(Regex("\\} catch \\(_: Exception\\) \\{\\s*ColdStart\\.Circles\\(false, ColdStart\\.Why\\.GONE\\) to \\(try \\{ update\\(c\\) \\}")
            .containsMatchIn(tail))
        val u = body("auto/Regions.kt", "fun update\\(c: Context\\)")
        assertTrue(u.contains("old.forEachIndexed { i, r -> pi(c, i, r.id, PendingIntent.FLAG_NO_CREATE)"))
        assertTrue(u.contains("val p = pi(c, i, r.id, PendingIntent.FLAG_UPDATE_CURRENT)"))
        // one PendingIntent per circle, by its index and id, as atStart asks for it
        assertTrue(src("auto/Regions.kt").contains("PendingIntent.getBroadcast(c, 300 + i,"))
        assertTrue(src("auto/Regions.kt").contains(".setData(Uri.parse(\"hw-region:\$id\"))"))
    }

    /** (review fix) The calendar trigger is watched again after every run, also when the plan threw: a light start no
     *  longer sets it again at every start (`App.setUpOnce`). */
    @Test fun calendarWatchedAgainWhateverThePlanDid() {
        val b = body("work/Works.kt", "class CalendarWorker")
        val fail = Regex("catch \\(e: Exception\\) \\{[^}]*rearm\\(\\)\\s*throw e", RegexOption.DOT_MATCHES_ALL)
        assertTrue("a plan that threw re-arms before the failure", fail.containsMatchIn(b))
        assertTrue(Regex("rearm\\(\\)\\s*return Result\\.success\\(\\)").containsMatchIn(b))
        assertTrue(b.contains("catch (e: kotlinx.coroutines.CancellationException) { throw e }"))
        assertTrue(b.contains("if (SchoolAlarm.config.value.on) Works.watchCalendar(applicationContext, ExistingWorkPolicy.APPEND_OR_REPLACE)"))
    }
}
