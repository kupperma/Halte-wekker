package nl.haltewekker

import nl.haltewekker.S5Trips.T0
import nl.haltewekker.S5Trips.ride
import nl.haltewekker.S5Trips.trip
import nl.haltewekker.ride.TravelMemo
import nl.haltewekker.ride.TravelMemoStore
import nl.haltewekker.ride.TravelRoute
import nl.haltewekker.travel.TripKeys
import nl.haltewekker.travelcore.AskPlanIn
import nl.haltewekker.travelcore.DockIn
import nl.haltewekker.travelcore.Effect
import nl.haltewekker.travelcore.Event
import nl.haltewekker.travelcore.Keys
import nl.haltewekker.travelcore.LogKind
import nl.haltewekker.travelcore.Memo
import nl.haltewekker.travelcore.State
import nl.haltewekker.travelcore.TC
import nl.haltewekker.travelcore.TakeIn
import nl.haltewekker.travelcore.UserIn
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S5, plan-18, SPEC 3.2, 3.8) The core's `ride plan ·` lines reach the field log and its Memo reaches
 * `TravelMemoStore` through `TravelHost.send` (`TravelRoute`, tested here); the Memo comes back for `restore` once per
 * process. The iOS twin is `TravelHostTests`.
 */
class TravelHostTest {
    private val main = "android/app/src/main/java/nl/haltewekker/"

    /** plan-18: an ask, Plan's answer (once, however often the same answer comes) and the take each write one line. */
    @Test fun logEffectsWritten() {
        val s = State()
        val lines = mutableListOf<String>()
        val memos = mutableListOf<Memo>()
        fun run(e: Event) {
            val o = TravelRoute.split(TC.step(s, e).effects)
            lines += o.logs.filter { it.kind == LogKind.RIDE }.map { it.line }
            o.memo?.let { memos += it }
            assertTrue(o.rest.none { it is Effect.Log || it is Effect.Memo || it is Effect.Want })
        }
        val a = trip(ride("A", T0 + 2400))
        val b = trip(ride("B", T0 + 3000))
        run(Event.User(UserIn(T0, ask = AskPlanIn("leave", T0 + 1800), tz = 0)))
        run(Event.Dock(DockIn(T0 + 5, listOf(a, b).map(TripKeys::trip), best = 0, source = "plan", tz = 0)))
        run(Event.Dock(DockIn(T0 + 6, listOf(a, b).map(TripKeys::trip), best = 0, source = "plan", tz = 0)))
        run(Event.User(UserIn(T0 + 10, take = TakeIn("take", TripKeys.trip(b)), tz = 0)))
        val plan = lines.filter { it.startsWith("ride plan · ") }
        assertEquals(plan.toString(), 3, plan.size)
        assertTrue(plan[0], plan[0].startsWith("ride plan · ask leave "))
        assertTrue(plan[1], plan[1].startsWith("ride plan · answer 2 trips · best " + Keys.short(TripKeys.trip(a)) + " "))
        assertTrue(plan[2], plan[2].startsWith("ride plan · take " + Keys.short(TripKeys.trip(b)) + " "))
        assertTrue(plan[2], plan[2].endsWith(" · docked as watch"))
        assertEquals(TripKeys.of(b), memos.last().tripKey)
        assertEquals(1, memos.last().version)

        // TravelHost.send hands every line to the field log and the Memo to its store; the process restores it first
        val host = SourceRules.source(main + "ride/TravelHost.kt")
        assertEquals(emptyList<String>(), SourceRules.problems(host, "fun send\\(e: Event\\)",
            listOf("TravelRoute\\.split\\(r\\.effects\\)", "for \\(l in o\\.logs\\) if \\(l\\.kind == LogKind\\.MATCH\\) FieldLog\\.match\\(l\\.line\\) else FieldLog\\.ride\\(l\\.line\\)",
                "o\\.memo\\?\\.let\\(::keep\\)", "return o\\.rest"), listOf("getSharedPreferences")))
        assertEquals(emptyList<String>(), SourceRules.problems(host, "private fun keep\\(", listOf("TravelMemoStore\\.save\\(c, m\\)")))
        assertEquals(emptyList<String>(), SourceRules.problems(host, "fun restore\\(context",
            listOf("if \\(restored\\) return", "TravelMemoStore\\.load\\(context\\)", "send\\(Event\\.Restore\\(nl\\.haltewekker\\.travelcore\\.RestoreIn\\(now, m, tz\\(now\\)\\)\\)\\)")))
        assertEquals(emptyList<String>(), SourceRules.problems(SourceRules.source(main + "App.kt"), "override fun onCreate\\(",
            listOf("FieldLog\\.init\\(this\\)\\s*nl\\.haltewekker\\.ride\\.TravelHost\\.restore\\(this\\)")))
        assertEquals(emptyList<String>(), SourceRules.problems(SourceRules.source(main + "ride/RideService.kt"), "override fun onStartCommand\\(",
            listOf("TravelHost\\.restore\\(this\\)\\s*if \\(intent\\?\\.action == ACTION_WATCH\\)")))
        // Plan's question and answers go to the core; the Memo is written only by TravelMemoStore
        val pl = SourceRules.source(main + "ui/screens/PlanScreen.kt")
        assertEquals(emptyList<String>(), SourceRules.problems(pl, null,
            listOf("PlanCore\\.ask\\(whenAt, arriveBy\\)", "if \\(!checked\\.failed\\) nl\\.haltewekker\\.ui\\.PlanCore\\.answer\\(got, nl\\.haltewekker\\.travel\\.WayWords\\.suggested\\(got\\)\\)")))
        val writers = java.io.File(nl.haltewekker.travelcore.TravelFiles.repo(main).path).walkTopDown().filter { it.isFile && it.name.endsWith(".kt") }
            .filter { Regex("travelMemo = ").containsMatchIn(it.readText()) }.map { it.name }.toList()
        assertEquals(listOf("TravelMemo.kt"), writers)
    }

    /** The split keeps the order of lines, the last Memo of a step and every want; other effects come back unchanged. */
    @Test fun routeSplit() {
        val m1 = Memo(version = 1)
        val m2 = Memo(tripKey = "k", version = 2)
        val w = Effect.Want("tripAnswer", "r")
        val stop = Effect.StopWatching("x")
        val o = TravelRoute.split(listOf(Effect.Log(LogKind.RIDE, "a"), Effect.Memo(m1), stop, w, Effect.Log(LogKind.MATCH, "b"), Effect.Memo(m2)))
        assertEquals(listOf("a", "b"), o.logs.map { it.line })
        assertEquals(listOf(LogKind.RIDE, LogKind.MATCH), o.logs.map { it.kind })
        assertEquals(m2, o.memo)
        assertEquals(listOf(w), o.wants)
        assertEquals(listOf<Effect>(stop), o.rest)
    }

    /**
     * Restore reads the prefs copy first: every save writes it, while a `RideService` save that began before the memo came
     * can put an older `travelMemo` back into the ride state. The trip switched during the ride must come back, not the
     * one before it; the ride's copy is only the fallback (prefs missing or unreadable).
     */
    @Test fun memoPrefsFirst() {
        val before = Keys.norm(TripKeys.trip(trip(ride("A", T0 + 600))))
        val switched = Keys.norm(TripKeys.trip(trip(ride("B", T0 + 1200))))
        val old = TravelMemo.encode(Memo(tripKey = before.key, snap = before, version = 1, plannedBy = listOf("user")))
        val new = TravelMemo.encode(Memo(tripKey = switched.key, snap = switched, version = 2, plannedBy = listOf("user")))
        assertEquals("the newer prefs copy wins over an older ride copy", switched.key, TravelMemoStore.pick(new, old)?.tripKey)
        assertEquals(2, TravelMemoStore.pick(new, old)?.version)
        assertEquals("no prefs: the ride's copy", before.key, TravelMemoStore.pick(null, old)?.tripKey)
        assertEquals("unreadable prefs: the ride's copy", before.key, TravelMemoStore.pick("x", old)?.tripKey)
        assertNull(TravelMemoStore.pick(null, null))
        assertEquals(emptyList<String>(), SourceRules.problems(SourceRules.source(main + "ride/TravelMemo.kt"), "fun load\\(c: android",
            listOf("pick\\(text, RideStore\\.state\\.value\\?\\.travelMemo\\)"), listOf("RideStore\\.state\\.value\\?\\.travelMemo\\?\\.let")))
    }

    /** The Memo survives its text (the relaunch input), and a first launch on this version takes the planned dock's trip. */
    @Test fun memoRoundTrip() {
        val t = trip(ride("T1", 1000.0), ride("T2", 2400.0, from = "S2"))
        val snap = Keys.norm(TripKeys.trip(t))
        val m = Memo(tripKey = snap.key, snap = snap, planned = true, remind = snap.key, version = 3, plannedBy = listOf("user", "user"),
            told = listOf("n1", "n2"), once = listOf("guard|INV-02|k"))
        assertEquals(m, TravelMemo.decode(TravelMemo.encode(m)))
        assertNull(TravelMemo.decode("x"))
        assertNull(TravelMemo.decode(null))
        val p = TravelMemoStore.planned(t, 900.0)!!
        assertEquals(TripKeys.of(t), p.tripKey)
        assertEquals(1, p.version)
        assertTrue(p.planned)
        assertNull("gone: nothing to restore", TravelMemoStore.planned(t, 1000.0 + 3600))
        // restoring it in the core gives the same key and version, one line, nothing else
        val s = State()
        val fx = TC.step(s, Event.Restore(nl.haltewekker.travelcore.RestoreIn(900.0, p, 0))).effects
        assertEquals(TripKeys.of(t), TC.step(s, Event.Clock(901.0, 0)).frame.dock?.tripKey)
        assertEquals(listOf("ride restore · " + Keys.short(snap) + " v1 · 0 told"), fx.filterIsInstance<Effect.Log>().map { it.line })
    }
}
