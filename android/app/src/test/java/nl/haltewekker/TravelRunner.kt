package nl.haltewekker

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonObject
import nl.haltewekker.travelcore.Effect
import nl.haltewekker.travelcore.Event
import nl.haltewekker.travelcore.Frame
import nl.haltewekker.travelcore.J
import nl.haltewekker.travelcore.RideFrame
import nl.haltewekker.travelcore.State
import nl.haltewekker.travelcore.TC
import nl.haltewekker.travelcore.TravelCanon
import nl.haltewekker.travelcore.TravelCoreTest
import nl.haltewekker.travelcore.TravelDecode
import kotlin.math.abs

/**
 * The scenario runner (VECTORS-PLAN 4.2, 4.3, 7.1), shared by `TravelScenarioTest.all` and `TravelFieldReplayTest`. The
 * rules are the scenario files' `about`; the iOS twin is `TravelScenarioTests`' dispatcher. S1a events: `watch`, `clock`.
 * S1b: `ride` (a full RideIn without t), `ridePatch` (an RFC 7386 merge patch on the last snapshot) and the
 * `project.<surface>.<field>` paths (TCProject of `frame.ride` at the event's t). S1u: the `adoptWayOn` and `notice`
 * effects; an effects expectation's optional `id` and `title` must match the effect's, and `once` counts the effects of
 * that kind (and id) over the run. S2a: `look`, `startResult` and `user` events, the `startRide` and `ask` effects; an
 * effects expectation's other members ([EFFECT_KEYS], as iOS) must equal the effect's. S3a: `change` and `changePatch`
 * events, `change.*` and `trip.*` paths, and `project.next`, `activityS3a`, `notificationS3a`, `legsS3a` of the full frame. S3b: the `outcome` effect (members
 * outcome, toLeg, plannedKey, boardedKey).
 */
object TravelRunner {
    /** One event's step result: its t, the canonical frame, the effects and the violations' ids. */
    class Result(val t: Long, val frame: JsonObject, val effects: List<Effect>, val violations: List<String>, val ride: RideFrame? = null,
                 val full: Frame? = null) {
        val kinds: List<String> get() = effects.map(::kind)
        val lines: List<String> get() = effects.filterIsInstance<Effect.Log>().map { it.line }
    }

    fun kind(e: Effect): String = when (e) {
        is Effect.StopWatching -> "stopWatching"
        is Effect.Log -> "log"
        is Effect.AdoptWayOn -> "adoptWayOn"
        is Effect.Notice -> "notice"
        is Effect.StartRide -> "startRide"
        is Effect.Ask -> "ask"
        is Effect.Outcome -> "outcome"
    }

    /** An effect's id (S1u: `adoptWayOn`, `notice`), null for the others. */
    fun id(e: Effect): String? = when (e) {
        is Effect.AdoptWayOn -> e.id
        is Effect.Notice -> e.id
        else -> null
    }

    /** The members an effects expectation may name; each named one must equal the effect's (iOS `TravelScenarioTests`). */
    val EFFECT_KEYS = listOf("id", "why", "line", "loud", "vehicleKey", "stopKey", "callIndex", "noticeKind", "title", "body",
        "allowLongWayRefusal", "rows", "outcome", "toLeg", "plannedKey", "boardedKey")

    /** An effect of `kind` whose members equal the expectation's (VECTORS-PLAN 4.1; S1u id and title, S2a the rest). */
    fun matches(x: JsonObject, e: Effect, kind: String): Boolean {
        if (kind(e) != kind) return false
        val o = TravelCanon.effect(e)
        return EFFECT_KEYS.all { k -> !x.containsKey(k) || (o.containsKey(k) && TravelCanon.same(x[k], o[k])) }
    }

    /** The kind of an event: its one member besides `t`. */
    fun kindOf(e: JsonObject): String = e.keys.first { it != "t" }

    /** Thinned by the sparse rules (VECTORS-PLAN 4.3); the order is kept. */
    fun sparse(events: List<JsonObject>): List<JsonObject> {
        val out = mutableListOf<JsonObject>()
        val last = mutableMapOf<String, Pair<Double, JsonElement>>()
        for ((i, e) in events.withIndex()) {
            val k = kindOf(e)
            val edge = i == 0 || i == events.lastIndex
            when (k) {
                "clock" -> if (edge) out += e
                "watch", "look", "dock", "change" -> {
                    val t = J.num(e["t"])!!
                    val prev = last[k]
                    if (edge || prev == null || t - prev.first >= 60 || e[k] != prev.second) {
                        out += e
                        last[k] = t to e[k]!!
                    }
                }
                else -> out += e
            }
        }
        return out
    }

    /** Runs the events through a fresh State; `fail` gets every problem. Unknown event kinds fail (a later step adds them). */
    /** RFC 7386: a member set to null is removed, an object is merged member by member, anything else replaces. */
    fun mergePatch(target: JsonElement?, patch: JsonElement): JsonElement {
        if (patch !is JsonObject) return patch
        val out = (target as? JsonObject)?.toMutableMap() ?: mutableMapOf()
        for ((k, v) in patch) if (v is JsonNull) out.remove(k) else out[k] = mergePatch(out[k], v)
        return JsonObject(out)
    }

    fun run(events: List<JsonObject>, fail: (String) -> Unit): List<Result> {
        val s = State()
        var tz = 3600
        var last: JsonObject? = null
        var lastChange: JsonObject? = null
        val out = mutableListOf<Result>()
        for (e in events.sortedBy { J.num(it["t"])!! }) {
            val t = J.num(e["t"])!!
            val ev: Event = when (val k = kindOf(e)) {
                "watch" -> {
                    val w = J.obj(e["watch"])!!
                    tz = J.int(w["tz"]) ?: tz
                    Event.Watch(TravelCoreTest.watchIn(JsonObject(w + ("t" to JsonPrimitive(t)))))
                }
                "clock" -> Event.Clock(t, tz)
                "ride", "ridePatch" -> {
                    val r = if (k == "ride") J.obj(e["ride"])!! else {
                        val base = last
                        if (base == null) { fail("ridePatch before a ride at ${J.long(e["t"])}"); continue }
                        mergePatch(base, e["ridePatch"]!!) as JsonObject
                    }
                    last = r
                    tz = J.int(r["tz"]) ?: tz
                    Event.Ride(TravelDecode.rideIn(JsonObject(r + ("t" to JsonPrimitive(t)))))
                }
                // S3a: the change snapshot, or a merge patch on the last one
                "change", "changePatch" -> {
                    val c = if (k == "change") J.obj(e["change"])!! else {
                        val base = lastChange
                        if (base == null) { fail("changePatch before a change at ${J.long(e["t"])}"); continue }
                        mergePatch(base, e["changePatch"]!!) as JsonObject
                    }
                    lastChange = c
                    Event.Change(t, TravelDecode.changeIn(c))
                }
                "look", "startResult", "user" -> {
                    val ev = TravelDecode.gateEvent(e, t, tz)!!
                    if (ev is Event.Look) tz = ev.i.tz
                    ev
                }
                else -> { fail("unknown event kind $k at ${J.long(e["t"])}"); continue }
            }
            val step = TC.step(s, ev)
            out += Result(step.frame.t, TravelCanon.frame(step.frame), step.effects, step.violations.map { it.inv }, step.frame.ride, step.frame)
        }
        return out
    }

    private val NEGATIVE = setOf("notContains", "notContainsKind")

    /** One scenario in one mode: the problems (empty: it passes) and the results (for the output file). */
    fun check(sc: JsonObject, mode: String): Pair<List<String>, List<Result>> {
        val id = J.str(sc["id"])
        val bad = mutableListOf<String>()
        val all = J.arr(sc["events"]).map { it.jsonObject }.sortedBy { J.num(it["t"])!! }
        val events = if (mode == "sparse") sparse(all) else all
        val rs = run(events) { bad += "$id $mode: $it" }
        val repaired = J.strings(sc["repaired"]).toSet()
        for (r in rs) for (v in r.violations) if (v !in repaired) bad += "$id $mode: violation $v at ${r.t}"
        for (v in repaired) if (rs.none { v in it.violations }) bad += "$id $mode: $v never fired"
        if (rs.isEmpty()) return bad to rs
        val wide = if (mode == "sparse") 60L else 0L
        for (x in J.arr(sc["expect"]).map { it.jsonObject }) {
            val ok = when {
                x.containsKey("once") -> rs.sumOf { r -> r.effects.count { matches(x, it, J.str(x["containsKind"])!!) } } == 1
                x.containsKey("count") -> {
                    val (lo, hi) = window(x)
                    rs.filter { it.t in lo..hi + (if (x.containsKey("within")) wide else 0L) }.sumOf { r -> r.lines.count { it.startsWith(J.str(x["prefix"])!!) } } == J.int(x["count"])
                }
                x.containsKey("within") -> {
                    val (lo, hi) = window(x)
                    if (x.keys.any { it in NEGATIVE }) rs.filter { it.t in lo..hi }.all { holds(x, it) }
                    else rs.filter { it.t in lo..hi + wide }.any { holds(x, it) }
                }
                else -> {
                    val t = J.long(x["t"])!!
                    val r = if (mode == "sparse") rs.firstOrNull { it.t >= t } ?: rs.last() else rs.lastOrNull { it.t <= t } ?: rs.first()
                    holds(x, r)
                }
            }
            if (!ok) bad += "$id $mode: $x"
        }
        return bad to rs
    }

    private fun window(x: JsonObject): Pair<Long, Long> =
        if (x.containsKey("within")) J.arr(x["within"]).let { J.long(it[0])!! to J.long(it[1])!! } else J.long(x["t"])!! to J.long(x["t"])!!

    /** One comparison on one event's result (VECTORS-PLAN 4.1). */
    fun holds(x: JsonObject, r: Result): Boolean {
        when (J.str(x["path"])) {
            "effects" -> {
                J.str(x["containsKind"])?.let { k -> return r.effects.any { matches(x, it, k) } }
                J.str(x["notContainsKind"])?.let { k -> return r.effects.none { matches(x, it, k) } }
            }
            "log" -> {
                J.str(x["contains"])?.let { c -> return r.lines.any { c in it } }
                J.str(x["notContains"])?.let { c -> return r.lines.none { c in it } }
            }
            "violations" -> if (x.containsKey("eq")) return J.strings(x["eq"]) == r.violations
        }
        val path = J.str(x["path"])!!
        val v = if (path.startsWith("project.")) r.ride?.let { ride ->
            // S1b/S1c projections of frame.ride, S3a projections of the full frame (null while there is no ride frame)
            val p = TravelCanon.project(ride, r.t.toDouble())
            val all = r.full?.let { JsonObject(p + TravelCanon.projectS3a(it)) } ?: p
            TravelCanon.at(all, path.removePrefix("project."))
        }
        else TravelCanon.at(r.frame, path)
        if (x.containsKey("isNull")) return (v == null) == J.bool(x["isNull"])
        if (x.containsKey("eq")) return same(v, x["eq"], J.num(x["±"]) ?: 0.0)
        J.str(x["contains"])?.let { c -> return v is JsonPrimitive && v.isString && c in v.content }
        J.str(x["notContains"])?.let { c -> return !(v is JsonPrimitive && v.isString && c in v.content) }
        throw AssertionError("unknown expectation $x")
    }

    private fun same(v: JsonElement?, want: JsonElement?, tolerance: Double): Boolean {
        if (J.isNull(want)) return v == null
        if (v == null || v is JsonNull) return false
        if (want is JsonArray || want is JsonObject) return v == want
        val w = want as JsonPrimitive
        val g = v as? JsonPrimitive ?: return false
        if (w.isString || g.isString) return w.isString && g.isString && w.content == g.content
        w.booleanOrNull?.let { return it == g.booleanOrNull }
        val a = w.doubleOrNull ?: return false
        val b = g.doubleOrNull ?: return false
        return abs(a - b) <= tolerance
    }
}
