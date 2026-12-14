package nl.haltewekker

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import nl.haltewekker.travelcore.J
import nl.haltewekker.travelcore.TravelFiles
import nl.haltewekker.travelcore.TravelSteps
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * SPEC 2.6, A.2: once a step moves a screen's fields to the frame, the listed files and builder bodies no longer read
 * the legacy fields. The lists are shared with iOS in docs/travel/legacy-readers.json (rule in its `about`). Each step
 * adds `@Test fun <step>()` calling `checkStep("<step>")` with its entries; S0 has none, only the harness self-test.
 */
class LegacyReaderTest {
    private val file: JsonObject by lazy { TravelFiles.json("legacy-readers.json") }
    private fun checks(): List<JsonObject> = J.arr(file["checks"]).map { it.jsonObject }

    /** The android entries of `step`, each read and checked; a shipped step needs at least one. */
    fun checkStep(step: String) {
        val mine = checks().filter { J.str(it["step"]) == step && J.str(it["platform"]) == "android" }
        if (TravelSteps.shipped(step)) assertTrue("$step has no android entry in legacy-readers.json", mine.isNotEmpty())
        val bad = mine.flatMap { violations(it) }
        assertEquals("legacy reads left in $step (SPEC A.2):\n" + bad.joinToString("\n"), emptyList<String>(), bad)
    }

    fun violations(c: JsonObject): List<String> {
        val path = J.str(c["file"])!!
        val f = TravelFiles.repo(path)
        assertTrue("$path exists", f.isFile)
        val text = f.readText()
        val within = J.str(c["within"])
        val scope = if (within == null) text else {
            val r = SourceScan.bodyRange(text, within) ?: throw AssertionError("$path: no body for $within")
            text.substring(r)
        }
        val roots = J.strings(c["roots"]).ifEmpty { listOf("frame") }
        return SourceScan.reads(scope, J.strings(c["forbidden"]), roots).map { "$path${within?.let { " ($it)" } ?: ""} $it" }
    }

    /**
     * S1b (SPEC 3.6, A.2): the ride notification (`Notifications.ride`) and the dock ride row (`TripDockRide`) read the
     * core's frame; and no screen reads a lock title of its own: `RideState.lockTitle` moved into the core (`TCRide` rule
     * 8), so no app file outside `travelcore` reads a `lockTitle` that isn't the frame's.
     */
    @Test fun s1b() {
        checkStep("s1b")
        val root = TravelFiles.repo("android/app/src/main/java/nl/haltewekker")
        val bad = root.walk().filter { it.isFile && it.extension == "kt" && it.parentFile.name != "travelcore" }.flatMap { f ->
            SourceScan.reads(f.readText(), listOf("lockTitle")).map { "${f.relativeTo(root)} $it" }
        }.toList()
        assertEquals("lock titles read outside the frame (S1b):\n" + bad.joinToString("\n"), emptyList<String>(), bad)
    }

    /**
     * S1c (SPEC 4.5, 2.6, A.2; ride-8, K12): the ride screen, its tabs and stops, friends' Wait for me arrival and trip
     * card, the shared trip (`FriendTravelShare`) and the live link (`LiveLinkStore`) read the frame (`TravelScreens`:
     * `Project.tab`, `friends`, `liveLink`), never the legacy times, delay, titles, words or distance.
     */
    @Test fun s1c() {
        checkStep("s1c")
    }

    /**
     * S3a (SPEC 4.8, 4.9, 2.6, A.2; ride-5, ride-6, change-14, INV-13, INV-36): the ride tabs and arrival card, the ride
     * notification, the live page's trip (`LiveTripV2.fromRide`), the shared trip (`FriendTravelShare.build`) and the
     * live link (`LiveLinkStore.state`) read the one trip end (`frame.trip`: `TravelScreens.doorEnd`, `walkAfterMin`)
     * and the next ride's departure (`frame.change`: `TravelScreens.nextDep`), never the trip's own `end` or walk, or a
     * change guide of their own (`ChangeGuide`); the tabs' next ride and the 'Your change' row count down to the core's.
     */
    @Test fun s3a() {
        checkStep("s3a")
    }

    /**
     * S6a (SPEC 4.12, 2.6, A.2; dock-14, dock-20, plan-16, INV-25, INV-26): the dock bar, the chosen page and Plan read the
     * core's one dock (`frame.dock` through `DockLooks.view`): no last-known fix, bus speed, `DueLeft` verdict, at-stop or
     * ring target of their own.
     */
    @Test fun s6a() {
        checkStep("s6a")
    }

    /**
     * S6b (SPEC 4.12, 2.6, A.2; dock-15, dock-16, INV-27): the dock bar, the chosen page, the home card, Plan and the
     * widget's docked entry read the core's one leave clock (`frame.dock.leaveAt` and its words, through `DockLooks`,
     * `DockStep.leaveAt`, `DockWidget`): no walk of their own (`WalkPlan`; the dock and the chosen page not `WalkWords`
     * either), no leave words of the plan's start, and no Time to go of their own (the service posts the core's).
     */
    @Test fun s6b() {
        checkStep("s6b")
    }

    /**
     * S8a (SPEC 4.14, 2.6, A.2; plan-3, plan-4, plan-17, INV-33): Plan's chart draws the core's row states and opens at the
     * core's window (`frame.plan`): no catchable rule or initial start of its own. (S8a review) No app file reads the
     * chart's own clock rule or initial start (`ResultsChart.state`, `.catchable`, `.initialStart`) outside the chart
     * itself: Plan's rows, best and words take the core's states (`ResultsChart.judge`, `takeable`, `row`).
     */
    @Test fun s8a() {
        checkStep("s8a")
        val root = TravelFiles.repo("android/app/src/main/java/nl/haltewekker")
        val names = listOf("ResultsChart.state", "ResultsChart.catchable", "ResultsChart.initialStart")
        val bad = root.walk().filter { it.isFile && it.extension == "kt" && it.name != "ResultsChart.kt" }.flatMap { f ->
            SourceScan.reads(f.readText(), names).map { "${f.relativeTo(root)} $it" }
        }.toList()
        assertEquals("the chart's own clock rule read in the app (S8a):\n" + bad.joinToString("\n"), emptyList<String>(), bad)
    }

    /** Every entry is well formed, and every step with android entries has its test method here. */
    /**
     * S4 (SPEC 4.10, 2.6, A.2; ride-2, live-6, ride-10): the ride screen, its tabs, its stops and the live link go by the
     * frame's rows (`frame.ride.stops` through `TravelScreens.ahead`, `dots`, `longRun`, `ownNextRow`, `ownAhead`), never a
     * stop list the screen fetched itself, the legacy next stop, or the stops whose times went by.
     */
    @Test fun s4() {
        checkStep("s4")
        val clock = Regex("""\(it\.arrival \?: it\.departure( \?: 0\.0)?\) > now""")
        val bad = listOf("RideStopsUi.kt", "RideTabsUi.kt", "RideScreen.kt").flatMap { n ->
            val text = SourceScan.code(TravelFiles.repo("android/app/src/main/java/nl/haltewekker/ui/screens/$n").readText())
            text.split('\n').withIndex().filter { (_, l) -> clock.containsMatchIn(l) || "Transit.trip(" in l }.map { (i, l) -> "$n line ${i + 1}: ${l.trim()}" }
        }
        assertEquals("stops by the clock or an own fetch (S4):\n" + bad.joinToString("\n"), emptyList<String>(), bad)
    }

    @Test fun schema() {
        val methods = LegacyReaderTest::class.java.methods.filter { it.isAnnotationPresent(Test::class.java) }.map { it.name }.toSet()
        for (c in checks()) {
            val step = J.str(c["step"])!!
            assertTrue("known step $step", TravelSteps.known(step))
            assertTrue("platform of $c", J.str(c["platform"]) in setOf("ios", "android"))
            assertTrue("forbidden names in $c", J.strings(c["forbidden"]).isNotEmpty())
            if (J.str(c["platform"]) == "android") assertTrue("LegacyReaderTest.$step() exists", step in methods)
        }
    }

    /** Self-test of the read rule (legacy-readers.json `about`) and of the body extraction. */
    @Test fun harness() {
        val src = """
            fun title(frame: Frame, s: RideState): String {
                val a = frame.ride.nextStop            // passes: rooted at frame
                val b = frame.ride?.arrival!!.at       // passes
                // nextStop in a comment passes
                val c = "nextStop in a string passes"
                return nextStop + s.shownArrival + this.nextStop + trip.legTo + list[0].nextStop
            }
            fun other() { val x = shownArrival }
        """.trimIndent()
        val hits = SourceScan.reads(src, listOf("nextStop", "shownArrival", "legTo"))
        assertEquals(listOf(6, 8), hits.map { it.substringAfter("line ").substringBefore(":").toInt() })
        val body = SourceScan.body(src, "fun title\\b")!!
        assertTrue(body.trimEnd().endsWith("}") && !body.contains("fun other"))
        assertEquals(listOf(6), SourceScan.reads(SourceScan.body(src, "fun title\\b")!!, listOf("legTo")).map {
            it.substringAfter("line ").substringBefore(":").toInt()
        })
        assertEquals("frame", SourceScan.root("x = frame.ride?.to!!.name", "x = frame.ride?.to!!.".length))
        assertEquals("self", SourceScan.root("self.nextStop", 5))
        assertEquals(null, SourceScan.root("nextStop", 0))
        assertEquals("?", SourceScan.root("rows[0].nextStop", 8))
        // a leading dot: member reads only, so a local or a named argument of that name passes (legacy-readers.json `about`)
        val member = listOf(
            "val a = Spot(eta = share?.eta)",   // 1: a named argument, and a read rooted at share
            "val b = s?.eta ?: 0",              // 2: hit
            "val eta = 1",                      // 3: a local
            "val c = frame.ride.eta + eta",     // 4: rooted at frame, and a local
            "val d = rows[0].eta",              // 5: hit, no named root
        ).joinToString("\n")
        assertEquals(listOf(2, 5), SourceScan.reads(member, listOf(".eta"), listOf("frame", "share")).map {
            it.substringAfter("line ").substringBefore(":").toInt()
        })
        assertEquals("without the dot a bare name is a hit", listOf(1, 2, 3, 4, 5), SourceScan.reads(member, listOf("eta"), listOf("frame", "share")).map {
            it.substringAfter("line ").substringBefore(":").toInt()
        })
    }

    /** Interpolations are code (legacy-readers.json `about`): a legacy read inside a Kotlin or Swift template is a hit. */
    @Test fun harnessInterpolations() {
        val kt = listOf(
            "val a = \"\${s.eta} min\"",                                    // 1: hit eta
            "val b = \"to go: \$distance\"",                                 // 2: hit distance
            "val c = \"\${Fmt.metres(s.distance ?: s.wakeMetres)} to go\"",  // 3: hit distance (RideScreen's shape)
            "val d = \"\${frame.ride.distance} \${\"distance\"}\"",          // 4: rooted at frame; a string in a template
            "val e = \"\\\$distance and \$ 5\"",                              // 5: an escaped dollar is text
            "val f = \"\"\"to go \${s.eta}\"\"\"",                            // 6: hit eta in a raw string
            "val g = '\$'",                                                  // 7: a char literal
            "fun h() { val x = \"\${if (ok) { 1 } else { 2 }}\"; val y = \"\${s.eta}\" }", // 8: hit eta
            "fun other() { }",
        ).joinToString("\n")
        fun lines(hits: List<String>) = hits.map { it.substringAfter("line ").substringBefore(":").toInt() }
        assertEquals(listOf(1, 2, 3, 6, 8), lines(SourceScan.reads(kt, listOf("eta", "distance"))))
        val h = SourceScan.bodyRange(kt, "fun h\\b")!!
        assertEquals("braces in a template balance", kt.lastIndexOf("fun other") - 2, h.last)
        assertEquals("the same columns", kt.length, SourceScan.code(kt).length)
        val swift = listOf(
            "Text(\"There at \\(Fmt.distance(trip.distance ?? 0)) to go\")", // 1: hit (RideNew's shape)
            "Text(\"\\(frame.ride.distance)\")",                              // 2: rooted at frame
            "Text(\"\\\\(distance) is text\")",                               // 3: an escaped backslash: text
            "Text(\"\\(f(\"distance\")) and \\(trip.distance)\")",            // 4: hit after a string in an interpolation
        ).joinToString("\n")
        assertEquals(listOf(1, 4), lines(SourceScan.reads(swift, listOf("distance"), kotlin = false)))
        assertEquals("with keepStrings only the comment goes", "val s = \"a \${b} c\"    ",
            SourceScan.code("val s = \"a \${b} c\" //x", keepStrings = true))
    }
}
