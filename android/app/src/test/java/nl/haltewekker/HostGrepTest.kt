package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import nl.haltewekker.travelcore.J
import nl.haltewekker.travelcore.TravelFiles
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * SPEC A.5: source checks for fixes in host code the core cannot see, from docs/travel/host-greps.json (rule in its
 * `about`). Each android entry gets `@Test fun <method>() = check("<method>")` in the step that adds it. S0: none; S1a: six.
 */
class HostGrepTest {
    private val file: JsonObject by lazy { TravelFiles.json("host-greps.json") }
    private fun greps(): List<JsonObject> = J.arr(file["greps"]).map { it.jsonObject }

    /** Runs the android entry named `method`. */
    fun check(method: String) {
        val e = greps().singleOrNull { J.str(it["method"]) == method && J.str(it["file"])!!.startsWith("android/") }
            ?: throw AssertionError("no android entry $method in host-greps.json")
        val bad = problems(e, TravelFiles.repo(J.str(e["file"])!!).readText())
        assertEquals("$method (SPEC A.5):\n" + bad.joinToString("\n"), emptyList<String>(), bad)
    }

    /** The failed rules of one entry on `text`. */
    fun problems(e: JsonObject, text: String): List<String> {
        val within = J.str(e["within"])
        val noComments = SourceScan.code(text, keepStrings = true)
        val scope = if (within == null) noComments else {
            val r = SourceScan.bodyRange(text, within) ?: return listOf("no body for $within")
            noComments.substring(r)
        }
        val out = mutableListOf<String>()
        for (rx in J.strings(e["mustContain"])) if (!Regex(rx).containsMatchIn(scope)) out += "missing /$rx/${within?.let { " in $it" } ?: ""}"
        for (rx in J.strings(e["mustNotContain"])) Regex(rx).find(scope)?.let { out += "found /$rx/: ${it.value}" }
        return out
    }

    /** (travel S1a, SPEC 4.4) The dock reads the service's live departures; its own fetch loops are gone. */
    @Test fun dockDueFromService() = check("dockDueFromService")

    /** (travel S1a, dock-6) Every watching look asks the travel core and keeps the watched way's live departure fresh. */
    @Test fun watchLookAsksCore() = check("watchLookAsksCore")

    /** (travel S1a, dock-6) `WaitWatch.autoStop` keeps "after 3 hours" and "you're there"; "has gone" is the core's. */
    @Test fun autoStopLeavesGoneToCore() = check("autoStopLeavesGoneToCore")

    /** (travel S1a, dock-7) Watch again on the chosen page never docks the departed trip again. */
    @Test fun watchAgainNotTheDeparted() = check("watchAgainNotTheDeparted")

    /** (travel S1a, dock-7) Watch again in the dock bar's ENDED pill too. */
    @Test fun watchAgainInDockBar() = check("watchAgainInDockBar")

    /** (travel S1a review) A sheet or Plan closing keeps the docked trip while the watching runs (`WatchedRide.rewatch`). */
    @Test fun rewatchKeepsDockedWhileWatching() = check("rewatchKeepsDockedWhileWatching")

    /** (travel S1b review, K15) No call near your stop in the trip look: the vehicle's calls still reach the core. */
    @Test fun ownCallsWithoutAnswer() = check("ownCallsWithoutAnswer")

    /** (travel S1b review, K15) Those calls come from the answer just kept or the saved copy: no new ask. */
    @Test fun ownCallsNoNewAsk() = check("ownCallsNoNewAsk")

    /** (travel S1b review) The core hears of a ring only after the alarm rings and its repeat is set. */
    @Test fun coreAfterTheRing() = check("coreAfterTheRing")

    /** (travel S1b review) The core hears of the gentle wake-up only after it is out and watched. */
    @Test fun coreAfterTheGentleRing() = check("coreAfterTheGentleRing")

    /** (travel S1b review) At a leg's end the next leg's backup is set (or the last one cancelled) before the core hears. */
    @Test fun coreAfterTheBackup() = check("coreAfterTheBackup")

    /** (travel S1u, U3) The core's effects after a ride snapshot are run (the way on, its notice). */
    @Test fun wayOnEffectsRun() = check("wayOnEffectsRun")

    /** (travel S1u, U3) The way on is taken only while it fits the ride (its stop still ahead), through "Do this". */
    @Test fun wayOnTakenOnlyWhenItFits() = check("wayOnTakenOnlyWhenItFits")

    /** (travel S1u review) The way on is taken after the call that sent the snapshot returns, never inside it; notices are quiet. */
    @Test fun wayOnAfterTheCaller() = check("wayOnAfterTheCaller")

    /** (travel S1u review) Only the vehicle's own GPS makes it "gps" (confirmed); Android never says "live". */
    @Test fun confirmedOnlyByOwnGps() = check("confirmedOnlyByOwnGps")

    /** (travel S1u, U3) The off-plan card names its vehicle, also when only the core sees it skip your stop, and the core hears of it. */
    @Test fun wayOnCardForTheCore() = check("wayOnCardForTheCore")

    /** (travel S1u, U7) Taking the better stop or the way on gives each new ride the wake distance your settings give it. */
    @Test fun wayOnKmsBySettings() = check("wayOnKmsBySettings")

    /** (travel S1c, K12, INV-01) Wait for me's arrival on board is the frame's (`Project.friends`), never the legacy arrival. */
    @Test fun friendsReadFrame() = check("friendsReadFrame")

    /**
     * (U1, SPEC 7.3, ride-3) `setVehicle` lets go of the old vehicle's wake inputs on a real change: its live arrival, road,
     * stops and trip times in the service, its `eta`, next stop and delay in the state (`VehicleChangeTest`), and asks
     * nothing new for that (the new one's answer comes with the next trip look).
     */
    @Test fun vehicleChangeLetsGo() = check("vehicleChangeLetsGo")

    /**
     * (U1) A trip answer that comes after the vehicle, the leg or the leg's stop changed while it was asked is the old
     * one's: the tick writes none of it (`VehicleChange.answerFor`, with the stop it was asked for), its kept calls
     * neither, so a pick, a switch or a stay-on during the ask can't bring the old times back.
     */
    @Test fun staleAnswerKeptOut() = check("staleAnswerKeptOut")

    /** (U8, SPEC 7.3, R5) The school wake-up for coming days plans from your saved Home, never from where the phone last was. */
    @Test fun schoolPlansFromHome() = check("schoolPlansFromHome")

    /** (U8, review low) The school morning check's other way to school plans from your saved Home too, never from the last fix. */
    @Test fun morningCheckPlansFromHome() = check("morningCheckPlansFromHome")

    /**
     * (travel S2b rule 8, dock-12) A dock row is a start by hand: only a row whose vehicle is near you (its metres known,
     * yours within its kind's own reach, another within the rows' reach) counts as a vehicle known near you, so a row far
     * off goes through the core's far-start ask like "I'm on it" does.
     */
    @Test fun byHandRows() = check("byHandRows")

    /** (travel S2b rule 8, INV-12) "I'm on it" starts through the core's `byHand` (`HandStart.go`), not the old far-start rule. */
    @Test fun byHandThroughCore() = check("byHandThroughCore")

    /** (travel S2b rule 8) A pick by hand on the ride goes through the core's `byHand` too (`HandStart.onRide`). */
    @Test fun byHandOnRide() = check("byHandOnRide")

    /** (travel S2b, SPEC 4.6) Going away from a leg's stop, the next leg starts only through the gate's `nextLeg` look (`runRide`). */
    @Test fun nextLegOnlyFromGate() = check("nextLegOnlyFromGate")

    /**
     * (travel S2b, carried over from S2a) The start gate's plain "Which one?" has a screen: the watching publishes its open
     * ask's rows for the dock, and a tapped row of it is the gate's `user pick` (`RideService.gatePick`), not a start by hand.
     */
    @Test fun dockPicksTheGateAsk() = check("dockPicksTheGateAsk")

    /** (travel S2b) The rows the dock lists come from the gate's open ask, published with its boarding vehicle. */
    @Test fun gateAskPublished() = check("gateAskPublished")

    /**
     * (travel S2b, carried over from S2a; iOS `holdDocked`, F18) While the dock holds its ride, the watching look's pick is
     * the docked ride against another line below E3 (`StartLook.held`); it only changes the look, never starts a ride.
     */
    @Test fun heldDockedPick() = check("heldDockedPick")

    /** (travel S3b, change-15) The ride instead (and its Switch) is the core's first offered one, never the line's next on the board. */
    @Test fun insteadPoolFiltered() = check("insteadPoolFiltered")

    /** (travel S3b, change-15) An option calls at the leg's end only by its way or the choices pool (rides that get there). */
    @Test fun insteadCallsAtLegEnd() = check("insteadCallsAtLegEnd")

    /** (travel S3b, change-15, SPEC 4.8) Switch picks the plan by the ride's RideKey; the minute's match only as the fallback. */
    @Test fun switchByRideKey() = check("switchByRideKey")

    /** (travel S3b, change-17, INV-16) On the last leg (and once the next is boarded) the choices and Faster go. */
    @Test fun choicesClearedOnFinalLeg() = check("choicesClearedOnFinalLeg")

    /** (travel S3b, change-16) The change guide's call is the core's: no "fresh" because a vehicle is known, no hold of its own. */
    @Test fun callFromFrame() = check("callFromFrame")

    /** (travel S3b, change-8) The detect look's find is the ride you move with, for the change call: by its own GPS, and at a change also by its times while you move like a vehicle (S3b review, as iOS). */
    @Test fun movingWithFromDetect() = check("movingWithFromDetect")

    /** (travel S3b) Where you are goes to the change call only at the change, from a fresh fix good to 150 m (as iOS). */
    @Test fun youOnlyAtChange() = check("youOnlyAtChange")

    /** (travel S3b, change-22, logs-11) Change odds count made and missed, never a ride taken on purpose. */
    @Test fun oddsSkipsTookAnother() = check("oddsSkipsTookAnother")

    /** (travel S3b, change-22) Boarding no longer guesses whether you made the change: only the core's outcome counts. */
    @Test fun oddsOnlyFromOutcome() = check("oddsOnlyFromOutcome")

    /** (travel S3b, change-22) The core's outcome effect is run after a ride or change step. */
    @Test fun outcomeRun() = check("outcomeRun")

    /** (travel S6a, dock-20) The dock reads the core's frame; no last-known fix, `DueLeft` verdict or bus speed of its own. */
    @Test fun noLocatorLastInDock() = check("noLocatorLastInDock")

    /** (travel S6a, plan-16) Plan's "From where you are" is the core's best fix (`Reach.best`), never a last-known one. */
    @Test fun noLocatorLastInPlan() = check("noLocatorLastInPlan")

    /** (travel S6a, dock-13) The chosen page's "Which one are you on?" opens the list, never a start on the planned line. */
    @Test fun pickOpensList() = check("pickOpensList")

    /** (travel S6a, dock-13, dock-14) The chosen page shows the list for the core's pick and counts to the core's ring. */
    @Test fun chosenPickOpensList() = check("chosenPickOpensList")

    /** (travel S6a, SPEC 3.4) The core's `want` effects are run by the host, not dropped. */
    @Test fun wantRun() = check("wantRun")

    /** (travel S6a, SPEC 4.11) A want asks the docked trip's own trip (its first ride's), through the watching's own ask. */
    @Test fun wantAsksTheTrip() = check("wantAsksTheTrip")

    /** (travel S6a, SPEC 3.4) Every fix the watching hears is a dock look for the core (throttled in `DockFeed`). */
    @Test fun dockLookOnEachFix() = check("dockLookOnEachFix")

    /** (travel S6a, SPEC 3.4) Every watching look sends the dock's look with it. */
    @Test fun dockLookOnEachWatchLook() = check("dockLookOnEachWatchLook")

    /** (travel S6a, carried over from S5) A watched docked trip comes back watched after a restart. */
    @Test fun watchedDockKept() = check("watchedDockKept")

    /** (travel S6a, carried over from S5) A watched docked trip is kept on the phone, as one for later is. */
    @Test fun watchedDockSaved() = check("watchedDockSaved")
    @Test fun endedWatchNotKept() = check("endedWatchNotKept")

    /** (travel S6a review, K10, INV-26) "At <stop>" in the dock bar's may-be-late words only with the core's at-stop. */
    @Test fun lateAtTheStopOnlyWithTheBit() = check("lateAtTheStopOnlyWithTheBit")

    /** (travel S6a review, K10, INV-26) The dock bar and chosen page draw may be late as at the stop only with the bit. */
    @Test fun mayBeLateShownByTheBit() = check("mayBeLateShownByTheBit")

    /** (travel S6a review, plan-16) Plan keeps the origin it found while open, else says it plans from home. */
    @Test fun planKeepsItsOrigin() = check("planKeepsItsOrigin")

    /** Every android entry has its method here and every method here its entry; methods are unique per platform. */
    /** (travel S6b, dock-16) Time to go and the dock's notices are posted by the service's runner (`RideService.tell`); (S6b fix) "on time again" without a sound. */
    @Test fun timeToGoOnlyFromService() = check("timeToGoOnlyFromService")

    /** (travel S6b, dock-16) Every dock notice the core emits, on whatever event, goes to that runner; the host posts none itself. */
    @Test fun dockNoticesRun() = check("dockNoticesRun")

    /** (travel S6b) The route sends the dock's notices (ids `dock.…`) to the runner; the way on's notice goes back as before. */
    @Test fun dockNoticesRouted() = check("dockNoticesRouted")

    /** (travel S6b, dock-16) The screens' own Time to go (Home's or Plan's first trip, only while open) is gone. */
    @Test fun timeToGoGone() = check("timeToGoGone")

    /** (travel S6b, SPEC 4.7) The dock's look carries the planner's walk, the stop and the ride's name for the leave clock. */
    @Test fun dockLookWalk() = check("dockLookWalk")

    /** (travel S6b, logs-13) "Continue your trip" is kept only when the core's resume rule says so, or (S6b fix, as iOS) at a change. */
    @Test fun resumeFromFrame() = check("resumeFromFrame")

    /** (travel S6b, logs-13) The ride snapshot carries the metres from your last fix to the leg's first stop. */
    @Test fun fromBoardSent() = check("fromBoardSent")

    /** (travel S6b, SPEC 3.6) The widget's docked entry is the frame's (`Project.widget`), not a plan of its own. */
    @Test fun widgetDockedFromFrame() = check("widgetDockedFromFrame")

    /** (travel S6b, SPEC 3.6) While a trip is docked the widget draws that entry. */
    @Test fun widgetDrawsDocked() = check("widgetDrawsDocked")

    /** (travel S6b) The widget's entry follows every core step. */
    @Test fun widgetKeptEachStep() = check("widgetKeptEachStep")

    /** (travel S6b fix, INV-27) The dock's walker and its line row set off at the core's leave time, as its words say. */
    @Test fun dockLeaveFromCore() = check("dockLeaveFromCore")

    /** (travel S6b fix, INV-27) The home card counts the core's leave time at its own clock, with the core's walk minutes. */
    @Test fun homeWalkFromCore() = check("homeWalkFromCore")

    /** (travel S7, change-23) The wrong-bus fix is a way that starts on your vehicle, its stop among its own calls ahead. */
    @Test fun wrongBusFixFromOwnCalls() = check("wrongBusFixFromOwnCalls")

    /** (travel S7, U9, SPEC 4.13) Every rebuild of the trip's rides is an edit: its write runs on the core's answer. */
    @Test fun routeWritesThroughEdits() = check("routeWritesThroughEdits")

    /** (travel S7, change-11, INV-32) The automatic stay-on goes through the RebuildGate. */
    @Test fun stayOnThroughGate() = check("stayOnThroughGate")

    /** (travel S7, change-10, change-23, K16) Better stop: live end, the change off the vehicle counted, the core's offer. */
    @Test fun betterStopLiveEnd() = check("betterStopLiveEnd")

    /** (travel S7, change-11) A vehicle switch takes the automatic edits back to your plan. */
    @Test fun revertOnSwitch() = check("revertOnSwitch")

    /** (travel S7, INV-29, change-13) A change snapshot carries the itinerary version it was read at. */
    @Test fun changeCarriesVersion() = check("changeCarriesVersion")

    /** (travel S7 fix, match-5, INV-30) The wrong-bus check compares with the ride you meant, never the started guess. */
    @Test fun wrongBusAgainstMeant() = check("wrongBusAgainstMeant")

    /** (travel S7 fix, match-5) A trip the app started by itself is seeded as your docked plan plus the engine's switch, or as the engine's take. */
    @Test fun seedFromHowItStarted() = check("seedFromHowItStarted")

    /** (travel S7 fix, match-5) Your usual line learns against the ride you meant. */
    @Test fun learnsAgainstMeant() = check("learnsAgainstMeant")

    /** (travel S7 fix, INV-32) The RebuildGate's leg age runs from when you got on the vehicle, not from the leg's start. */
    @Test fun gateLegFromBoarding() = check("gateLegFromBoarding")

    @Test fun entries() {
        val mine = greps().filter { J.str(it["file"])!!.startsWith("android/") }.map { J.str(it["method"])!! }
        assertEquals("one entry per method", mine.size, mine.toSet().size)
        val methods = HostGrepTest::class.java.declaredMethods.filter { it.isAnnotationPresent(Test::class.java) }.map { it.name }.toSet()
        for (m in mine) assertTrue("HostGrepTest.$m() exists", m in methods)
        for (m in methods - setOf("entries", "harness")) assertTrue("an android entry for $m", m in mine)
        for (e in greps()) {
            val path = J.str(e["file"])!!
            assertTrue("platform folder of $path", path.startsWith("ios/") || path.startsWith("android/"))
            assertTrue("rules in ${J.str(e["method"])}", J.strings(e["mustContain"]).isNotEmpty() || J.strings(e["mustNotContain"]).isNotEmpty())
            if (path.startsWith("android/")) assertTrue("$path exists", TravelFiles.repo(path).isFile)
        }
    }

    /** Self-test: `within` limits the check to one body; comments never count, strings do. */
    @Test fun harness() {
        val src = """
            fun timeToGo() {
                RideService.notifyTimeToGo()   // Locator.last in a comment does not count
                val s = "Leave now"
            }
            fun ui() { Locator.last }
        """.trimIndent()
        val e = Json.parseToJsonElement(
            """{"method":"x","file":"android/x.kt","within":"fun timeToGo\\b","mustContain":["RideService\\.notifyTimeToGo","Leave now"],"mustNotContain":["Locator\\.last"]}"""
        ).jsonObject
        assertEquals(emptyList<String>(), problems(e, src))
        val whole = Json.parseToJsonElement(
            """{"method":"x","file":"android/x.kt","within":null,"mustContain":[],"mustNotContain":["Locator\\.last"]}"""
        ).jsonObject
        assertEquals(1, problems(whole, src).size)
    }

    /** (travel S8a, plan-17) Plan's chart opens at the core's window (`frame.plan.window`), never its own initial start. */
    @Test fun chartWindowFromFrame() = check("chartWindowFromFrame")

    /** (travel S8b, live-13) The NS board's merge stamps its times with the board's own fetch time, live only within
     *  the NS limit (`Time.isLive`), never the time of the merge. */
    @Test fun nsAsOfInMerge() = check("nsAsOfInMerge")

    /** (travel S8b review, live-13) Plan passes the time its question went, so a board fetched before it is not laid over
     *  a train already live in the answer. */
    @Test fun nsAnsweredFromAsk() = check("nsAnsweredFromAsk")

    /** (travel S8b review, live-4) The chosen page's Arrive step reads the fed door end (`DockLooks.end`), never the
     *  trip's planned end. */
    @Test fun stepsEndFromCore() = check("stepsEndFromCore")

    /** (Improve wave 1, A1) Android has no re-plan onto another ride at a change; the change's own rewrites re-arm the backup. */
    @Test fun takeFasterArmsBackup() = check("takeFasterArmsBackup")

    /** (Improve wave 1, A1) A switched change re-arms the backup, as a leg start does. */
    @Test fun switchChangeArmsBackup() = check("switchChangeArmsBackup")

    /** (Improve wave 1, A2) The next leg's backup starts from nothing: "armed before the arrival" never crosses a leg. */
    @Test fun legDoneClearsBackupFlag() = check("legDoneClearsBackupFlag")

    /** (Improve wave 1, A2) The backup before the arrival is kept once armed (`RingRule.keepBefore`), its source kept with the time. */
    @Test fun scheduleBackupKeepsBefore() = check("scheduleBackupKeepsBefore")

    /** (Improve wave 1, A2) Cancelling the backup clears the flag with it (a ring, the leg's end, the trip's end). */
    @Test fun cancelBackupClearsFlag() = check("cancelBackupClearsFlag")

    /** (Improve wave 1, A3) The ride's tick (it runs with no fix) looks at the underground change. */
    @Test fun nextLegNudgeInTick() = check("nextLegNudgeInTick")

    /** (Improve wave 1, A3) The look only asks (German stop, the pure rule, no ring to come); it starts nothing itself. */
    @Test fun nextLegNudgeGated() = check("nextLegNudgeGated")

    /** (Improve wave 1, A3) "Start next leg" acts only for its leg and trip, then ends the leg as ending it does (`legDone`). */
    @Test fun nextLegActionUsesLegDone() = check("nextLegActionUsesLegDone")

    /** (Improve wave 1, A3) The action reaches the service. */
    @Test fun nextLegActionRouted() = check("nextLegActionRouted")

    /** (Improve wave 1, A3, A4) "A ring still to come" compares the backup's time with now (a fired one can leave it set). */
    @Test fun ringPendingComparesNow() = check("ringPendingComparesNow")

    /** (Improve wave 1, A3) The notification is the ride's news one: the normal sound, never the alarm's. */
    @Test fun nextLegNoticeNotLoud() = check("nextLegNoticeNotLoud")

    /** (Improve wave 1, A3) It goes when the leg it asked about is over. */
    @Test fun nextLegNoticeCleared() = check("nextLegNoticeCleared")

    /** (Improve wave 1, A4) The quiet short-leg notice says a by-time ring is still to come when one is. */
    @Test fun shortWordsHonest() = check("shortWordsHonest")

    /** (Improve wave 1, B13) Every read of a route's short name goes through `LineLabel.germanShort` (the map's too). */
    @Test fun routeShortNameThroughGermanShort() = check("routeShortNameThroughGermanShort")

    /** (Improve wave 1, B13) The chip label reads a German feed's short name through `germanShort`. */
    @Test fun labelThroughGermanShort() = check("labelThroughGermanShort")

    /** (Improve wave 1, B16) "From <stop>" lists a German board's twins once. */
    @Test fun fromStopTwinsOnce() = check("fromStopTwinsOnce")

    /** (Improve wave 1, B16) Home's departures list a German board's twins once. */
    @Test fun homeBoardTwinsOnce() = check("homeBoardTwinsOnce")

    /** (Improve wave 1, B16) A tapped stop's other departures list a German board's twins once. */
    @Test fun stopAlsoTwinsOnce() = check("stopAlsoTwinsOnce")

    /** (Improve wave 1, B16) Display only: the ride's boards (change list, looks) keep every row. */
    @Test fun boardTwinsNotInTheRide() = check("boardTwinsNotInTheRide")

    /** (Improve wave 1, B17) A live map vehicle's kind and colour: the S-Bahn's one mode. */
    @Test fun mapKindShownMode() = check("mapKindShownMode")

    /** (Improve wave 1, B18) No seat picker on a plainly German leg. */
    @Test fun seatPickerNotGerman() = check("seatPickerNotGerman")

    /** (Improve wave 1, B18) The change line at a German change reads "16", not "Pos. 16". */
    @Test fun changeStandGerman() = check("changeStandGerman")

    /** (Improve wave 1, B18) "From <stop>" reads "Stand 16" at a German bay. */
    @Test fun fromStopStand() = check("fromStopStand")

    /** (Improve wave 1, B18) The ride's tabs read "stop 16" at a German bay. */
    @Test fun rideTabsStand() = check("rideTabsStand")

    /** (Improve wave 1, A3 review) "Start next leg" goes to the ride's service with the leg and trip start it is for. */
    @Test fun nextLegIntentToService() = check("nextLegIntentToService")

    /** (Improve wave 1, A3 review) The next-leg notification stays: opening the app keeps it, no time-out, said once. */
    @Test fun nextLegNoticeStays() = check("nextLegNoticeStays")

    /** (Improve wave 1, A3 review) The ride's own notification carries "Start next leg" while the question is open. */
    @Test fun rideNoticeOffersNextLeg() = check("rideNoticeOffersNextLeg")

    /** (Improve wave 1, A3 review) Offered only awake (never ringing), asked on this leg, a next leg, no ring to come. */
    @Test fun nextLegOfferedGated() = check("nextLegOfferedGated")

    /** (Improve wave 1, A3 review) The ride's notification is built with the offer, and changes when it does. */
    @Test fun rideNoticeGetsOffer() = check("rideNoticeGetsOffer")

    /** (Improve wave 1, A3 review) "awake" is Phase.AWAKE only: a tap while the alarm rings never ends the leg. */
    @Test fun nudgeStateAwakeOnly() = check("nudgeStateAwakeOnly")

    /** (Improve wave 1, A3 review) The trip's end takes the next-leg notification off. */
    @Test fun endClearsNextLeg() = check("endClearsNextLeg")
}
