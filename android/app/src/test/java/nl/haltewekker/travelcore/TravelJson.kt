package nl.haltewekker.travelcore

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.ride.RideEta
import java.io.File

/** The travel tests' file access (SPEC 3.2): the shared files under docs/travel and the repository root. */
object TravelFiles {
    /** The repository root, seen from the test's working directory (android/app under Gradle). */
    val root: File by lazy {
        listOf("../..", "..", ".").map { File(it).canonicalFile }.first { File(it, "docs/travel").isDirectory }
    }

    fun docs(name: String): File =
        listOf("../../docs/travel/$name", "../docs/travel/$name", "docs/travel/$name").map(::File).first { it.exists() }

    fun json(name: String): JsonObject = Json.parseToJsonElement(docs(name).readText()).jsonObject

    /** A source file by its repository path, for example `android/app/src/main/java/nl/haltewekker/ride/RideService.kt`. */
    fun repo(path: String): File = File(root, path)
}

/** Small readers for the vector files: null and absent read alike. */
object J {
    fun isNull(e: JsonElement?): Boolean = e == null || e is JsonNull
    fun num(e: JsonElement?): Double? = if (isNull(e)) null else e!!.jsonPrimitive.doubleOrNull
    fun long(e: JsonElement?): Long? = num(e)?.let { Num.round(it) }
    fun int(e: JsonElement?): Int? = long(e)?.toInt()
    fun str(e: JsonElement?): String? = if (isNull(e)) null else e!!.jsonPrimitive.contentOrNull
    fun bool(e: JsonElement?): Boolean? = if (isNull(e)) null else e!!.jsonPrimitive.booleanOrNull
    fun obj(e: JsonElement?): JsonObject? = if (isNull(e)) null else e!!.jsonObject
    fun arr(e: JsonElement?): JsonArray = if (isNull(e)) JsonArray(emptyList()) else e!!.jsonArray
    fun strings(e: JsonElement?): List<String> = arr(e).map { (it as JsonPrimitive).content }

    /** The cases of one section of a unit vector file (VECTORS-PLAN 3: name, in, want, why). */
    fun cases(file: JsonObject, section: String): List<JsonObject> = file[section]!!.jsonArray.map { it.jsonObject }

    /** The function sections of a unit vector file: every array member (the envelope keys are not arrays). */
    fun sections(file: JsonObject): Set<String> = file.filterValues { it is JsonArray }.keys
}

/** The steps in order and the step being built (docs/travel/tc-claims.json `order`, `current`). d1 is never shipped. */
object TravelSteps {
    private val claims: JsonObject by lazy { TravelFiles.json("tc-claims.json") }
    val order: List<String> by lazy { J.strings(claims["order"]) }
    val current: String by lazy { J.str(claims["current"])!! }

    fun known(step: String): Boolean = step == "d1" || step in order
    fun shipped(step: String): Boolean = step in order && order.indexOf(step) <= order.indexOf(current)
}

/**
 * The canonical frame JSON (VECTORS-PLAN 4.2 rule 5, 7.1): sorted keys, nulls left out, integers for times and metres.
 * Expectations read their paths here, and the runner writes it to build/travel-out for `tools/travel/compare.mjs`.
 */
object TravelCanon {
    fun frame(f: Frame): JsonObject = obj(
        "t" to JsonPrimitive(f.t),
        "watch" to f.watch?.let { w ->
            obj(
                "watching" to JsonPrimitive(w.watching), "idle" to JsonPrimitive(w.idle), "dockedKey" to w.dockedKey?.let(::JsonPrimitive),
                "anchor" to w.anchor?.let(::JsonPrimitive), "verdict" to JsonPrimitive(w.verdict.key), "hold" to JsonPrimitive(w.hold.key),
                "moved" to JsonPrimitive(w.moved), "deadline" to w.deadline?.let(::JsonPrimitive), "mayStop" to JsonPrimitive(w.mayStop),
            )
        },
        "ride" to f.ride?.let(::ride),
        "start" to f.start?.let(::start),
        "change" to f.change?.let(::change),
        "trip" to f.trip?.let(::trip),
        "dock" to f.dock?.let(::dock),
        "itinerary" to f.itinerary?.let(::itinerary),
        "plan" to f.plan?.let(::plan),
        "fed" to f.fed?.let(::fed),
    )

    /** S8b: `frame.fed` (INV-34, tc-feed-vectors.json fedEnd). */
    fun fed(f: FedFrame): JsonObject = obj("destAt" to JsonPrimitive(f.destAt), "source" to JsonPrimitive(f.source), "lateS" to JsonPrimitive(f.lateS))

    /** S8a: `frame.plan` (tc-plan-vectors.json). */
    fun plan(p: PlanFrame): JsonObject = obj(
        "mode" to JsonPrimitive(p.mode), "at" to p.at?.let(::JsonPrimitive),
        "rows" to JsonArray(p.rows.map { obj("id" to JsonPrimitive(it.id), "state" to JsonPrimitive(it.state), "takeable" to JsonPrimitive(it.takeable)) }),
        "keep" to JsonArray(p.keep.map(::JsonPrimitive)), "window" to JsonPrimitive(p.window), "words" to p.words?.let(::JsonPrimitive),
        "failed" to (if (p.failed) JsonPrimitive(true) else null), "askDue" to JsonPrimitive(p.askDue), "lastAsk" to p.lastAsk?.let(::JsonPrimitive),
    )

    /** S5: `frame.dock` (TCKeys part) and `frame.itinerary` (tc-keys-vectors.json). */
    fun dock(d: DockFrame): JsonObject = obj(
        "state" to JsonPrimitive(d.state), "tripKey" to d.tripKey?.let(::JsonPrimitive),
        "rides" to d.rides?.let { l -> JsonArray(l.map { obj("key" to JsonPrimitive(it.key), "line" to JsonPrimitive(it.line), "at" to JsonPrimitive(it.at)) }) },
        "dep" to d.dep?.let(::JsonPrimitive), "start" to d.start?.let(::JsonPrimitive), "end" to d.end?.let(::JsonPrimitive),
        "inAnswer" to d.inAnswer?.let(::JsonPrimitive), "remindKey" to d.remindKey?.let(::JsonPrimitive), "watchKey" to d.watchKey?.let(::JsonPrimitive),
        "selected" to d.selected?.let(::JsonPrimitive), "tapped" to d.tapped?.let(::JsonPrimitive), "best" to d.best?.let(::JsonPrimitive),
        "told" to d.told?.let { l -> JsonArray(l.map(::JsonPrimitive)) },
        // S6a: TCDock's part
        "metres" to d.metres?.let(::JsonPrimitive), "fixAge" to d.fixAge?.let(::JsonPrimitive), "rough" to d.rough?.let(::JsonPrimitive),
        "toward" to d.toward?.let(::JsonPrimitive), "atStop" to d.atStop?.let(::JsonPrimitive), "permission" to d.permission?.let(::JsonPrimitive),
        "departure" to d.departure?.let(::time), "verdict" to d.verdict?.let(::JsonPrimitive),
        "boardingVehicle" to d.boardingVehicle?.let(::boardingVehicle), "ask" to d.ask?.let(::JsonPrimitive), "primary" to d.primary?.let(::JsonPrimitive),
        "ring" to d.ring?.let { obj("target" to JsonPrimitive(it.target), "minutes" to JsonPrimitive(it.minutes)) }, "next" to d.next?.let(::JsonPrimitive),
        // S6b: the one leave clock
        "leaveAt" to d.leaveAt?.let(::JsonPrimitive), "leaveWords" to d.leaveWords?.let(::JsonPrimitive),
    )

    fun itinerary(i: ItinFrame): JsonObject = obj("version" to JsonPrimitive(i.version), "plannedBy" to JsonArray(i.plannedBy.map(::JsonPrimitive)),
        // S7: once an edit was applied
        "userVersion" to i.userVersion?.let(::JsonPrimitive), "dest" to i.dest?.let(::JsonPrimitive),
        "legs" to i.legs?.let { l -> JsonArray(l.map(::itinLeg)) }, "meant" to i.meant?.let { m -> JsonArray(m.map(::JsonPrimitive)) },
        "offer" to i.offer?.let { o -> obj("kind" to JsonPrimitive(o.kind), "version" to JsonPrimitive(o.version), "to" to JsonPrimitive(o.to)) })

    fun itinLeg(l: ItinLeg): JsonObject = obj("no" to JsonPrimitive(l.no), "ride" to JsonPrimitive(l.ride), "line" to JsonPrimitive(l.line),
        "to" to JsonPrimitive(l.to), "by" to JsonPrimitive(l.by))

    /** S3a: `frame.change` (tc-change-vectors.json). */
    fun change(c: ChangeFrame): JsonObject = obj(
        "tz" to JsonPrimitive(c.tz), "fromLeg" to JsonPrimitive(c.fromLeg), "toLeg" to JsonPrimitive(c.toLeg), "anchor" to JsonPrimitive(c.anchor),
        "ride" to c.ride.let { r ->
            obj("key" to JsonPrimitive(r.key), "line" to JsonPrimitive(r.line), "kind" to JsonPrimitive(r.kind), "name" to JsonPrimitive(r.name),
                "from" to r.from?.let(::JsonPrimitive), "dep" to r.dep?.let(::time), "arr" to r.arr?.let(::time), "switched" to JsonPrimitive(r.switched))
        },
        "inWindow" to JsonPrimitive(c.inWindow), "call" to JsonPrimitive(c.call), "reason" to c.reason?.let(::JsonPrimitive),
        "showChange" to JsonPrimitive(c.showChange),
        "instead" to JsonArray(c.instead.map { i ->
            obj("key" to JsonPrimitive(i.key), "line" to JsonPrimitive(i.line), "kind" to JsonPrimitive(i.kind), "name" to JsonPrimitive(i.name),
                "from" to i.from?.let(::JsonPrimitive), "dep" to time(i.dep), "arr" to i.arr?.let(::time))
        }),
        "walkS" to c.walkS?.let(::JsonPrimitive),
        // S3b (absent in S3a's frame)
        "fresh" to c.fresh?.let(::JsonPrimitive), "reach" to c.reach?.let(::JsonPrimitive), "seen" to c.seen?.let(::JsonPrimitive),
        "near" to c.near?.let(::JsonPrimitive), "aboard" to c.aboard?.let(::JsonPrimitive), "boarded" to c.boarded?.let(::JsonPrimitive),
        "choices" to c.choices?.let { l -> JsonArray(l.map { i ->
            obj("key" to JsonPrimitive(i.key), "line" to JsonPrimitive(i.line), "kind" to JsonPrimitive(i.kind), "name" to JsonPrimitive(i.name),
                "from" to i.from?.let(::JsonPrimitive), "dep" to i.dep?.let(::time), "arr" to i.arr?.let(::time), "reach" to JsonPrimitive(i.reach),
                "yours" to JsonPrimitive(i.yours), "run" to JsonPrimitive(i.run))
        }) },
        "canSwitch" to c.canSwitch?.let(::JsonPrimitive),
    )

    /** S3a: `frame.trip` (tc-trip-vectors.json). */
    fun trip(t: TripFrame): JsonObject = obj("end" to t.end?.let(::time), "doorEnd" to t.doorEnd?.let(::JsonPrimitive),
        "walkAfterS" to JsonPrimitive(t.walkAfterS), "legsLeft" to JsonPrimitive(t.legsLeft))

    /** S3a: the projections of the full frame (`project.next`, `activityS3a`, `notificationS3a`, `legsS3a`). */
    fun projectS3a(f: Frame): JsonObject {
        fun s(x: String?) = x?.let(::JsonPrimitive)
        fun l(x: Long?) = x?.let(::JsonPrimitive)
        val a = Project.activityS3a(f, f.t.toDouble(), null)
        val n = Project.notificationS3a(f, f.t.toDouble(), null)
        val g = Project.legsS3a(f)
        fun end(e: Project.End) = obj("dep" to l(e.dep), "end" to l(e.end))
        return obj(
            "next" to Project.next(f)?.let { x ->
                obj("key" to s(x.key), "line" to s(x.line), "kind" to s(x.kind), "name" to s(x.name), "from" to s(x.from), "dep" to l(x.dep),
                    "label" to s(x.label), "arr" to l(x.arr), "call" to s(x.call), "words" to s(x.words))
            },
            "activityS3a" to obj("nextText" to s(a.nextText), "changeText" to s(a.changeText), "changeLeaves" to l(a.changeLeaves), "arrival" to l(a.arrival)),
            "notificationS3a" to obj("change" to s(n.change), "end" to l(n.end)),
            "legsS3a" to obj("friends" to end(g.friends), "liveLink" to end(g.liveLink), "tabs" to end(g.tabs)),
        )
    }

    /** S6b: the projections of the whole frame (`project.widget`, `planWait`, `resume`), with or without a ride frame. */
    fun projectS6b(f: Frame): JsonObject = obj(
        "widget" to Project.widget(f)?.let(::widget),
        "planWait" to Project.planWait(f)?.let { obj("leaveIn" to JsonPrimitive(it)) },
        "resume" to Project.resume(f.ride)?.let { obj("offer" to JsonPrimitive(it)) },
    )

    fun widget(w: Project.Widget): JsonObject = obj("tripKey" to JsonPrimitive(w.tripKey), "leaveAt" to JsonPrimitive(w.leaveAt),
        "leaveWords" to JsonPrimitive(w.leaveWords), "departure" to w.departure?.let(::time))

    /** `frame.start` (S2a, SPEC 4.6): nulls left out. */
    fun start(st: StartFrame): JsonObject = obj(
        "place" to JsonPrimitive(st.place), "best" to st.best?.let(::JsonPrimitive), "level" to st.level?.let(::JsonPrimitive),
        "tie" to JsonArray(st.tie.map(::JsonPrimitive)), "looks" to JsonPrimitive(st.looks), "decision" to JsonPrimitive(st.decision.key),
        "key" to st.key?.let(::JsonPrimitive), "why" to JsonPrimitive(st.why), "ask" to st.ask?.let(::ask), "longWay" to JsonPrimitive(st.longWay),
        "boardingVehicle" to st.boardingVehicle?.let(::boardingVehicle),
    )

    /** S2b rule 7: `frame.start.boardingVehicle`. */
    fun boardingVehicle(v: BoardingVehicle): JsonObject = obj("key" to JsonPrimitive(v.key), "line" to JsonPrimitive(v.line),
        "kind" to JsonPrimitive(v.kind), "level" to JsonPrimitive(v.level))

    /** S2b rule 7: the dock's board (no title for none). */
    fun board(b: Board): JsonObject = obj("state" to JsonPrimitive(b.state.key), "title" to b.title?.let(::JsonPrimitive))

    fun ask(a: AskIn): JsonObject = obj("rows" to JsonArray(a.rows.map(::JsonPrimitive)), "loud" to JsonPrimitive(a.loud), "why" to JsonPrimitive(a.why))

    /** An effect as the shared files write it (`kind` and its members). */
    fun effect(e: Effect): JsonObject = when (e) {
        is Effect.Log -> obj("kind" to JsonPrimitive("log"), "line" to JsonPrimitive(e.line), "logKind" to JsonPrimitive(e.kind.key))
        is Effect.StopWatching -> obj("kind" to JsonPrimitive("stopWatching"), "why" to JsonPrimitive(e.why))
        is Effect.AdoptWayOn -> obj("kind" to JsonPrimitive("adoptWayOn"), "id" to JsonPrimitive(e.id), "legNo" to JsonPrimitive(e.legNo),
            "vehicleKey" to JsonPrimitive(e.vehicleKey), "stopKey" to JsonPrimitive(e.stopKey), "name" to JsonPrimitive(e.name),
            "callIndex" to JsonPrimitive(e.callIndex))
        is Effect.Notice -> obj("kind" to JsonPrimitive("notice"), "id" to JsonPrimitive(e.id), "noticeKind" to JsonPrimitive(e.kind),
            "title" to JsonPrimitive(e.title), "body" to JsonPrimitive(e.body))
        is Effect.StartRide -> obj("kind" to JsonPrimitive("startRide"), "vehicleKey" to JsonPrimitive(e.vehicleKey), "why" to JsonPrimitive(e.why),
            "allowLongWayRefusal" to JsonPrimitive(e.allowLongWayRefusal))
        is Effect.Ask -> obj("kind" to JsonPrimitive("ask"), "rows" to JsonArray(e.ask.rows.map(::JsonPrimitive)), "loud" to JsonPrimitive(e.ask.loud),
            "why" to JsonPrimitive(e.ask.why))
        is Effect.Outcome -> obj("kind" to JsonPrimitive("outcome"), "toLeg" to JsonPrimitive(e.toLeg), "outcome" to JsonPrimitive(e.outcome),
            "plannedKey" to JsonPrimitive(e.plannedKey), "boardedKey" to e.boardedKey?.let(::JsonPrimitive))
        is Effect.Want -> obj("kind" to JsonPrimitive("want"), "what" to JsonPrimitive(e.what), "rideKey" to JsonPrimitive(e.rideKey))
        is Effect.Memo -> obj("kind" to JsonPrimitive("memo"), "memo" to nl.haltewekker.ride.TravelMemo.toJson(e.memo))
        is Effect.Edit -> obj("kind" to JsonPrimitive("edit"), "what" to JsonPrimitive(e.what), "version" to JsonPrimitive(e.version), "by" to JsonPrimitive(e.by))
        is Effect.Offer -> obj("kind" to JsonPrimitive("offer"), "what" to JsonPrimitive(e.what), "version" to JsonPrimitive(e.version))
    }

    /** `frame.ride` (S1b): the SPEC 3.3 keys plus phase, tz, known, planned and boardIndex. */
    fun ride(r: RideFrame): JsonObject = obj(
        "key" to JsonPrimitive(r.key), "legNo" to JsonPrimitive(r.legNo), "legCount" to JsonPrimitive(r.legCount),
        "phase" to JsonPrimitive(r.phase.key), "tz" to JsonPrimitive(r.tz), "known" to JsonPrimitive(r.known),
        "planned" to JsonPrimitive(r.planned), "boardIndex" to r.boardIndex?.let(::JsonPrimitive),
        "vehicle" to r.vehicle.let { v ->
            obj("key" to JsonPrimitive(v.key), "line" to JsonPrimitive(v.line), "kind" to JsonPrimitive(v.kind), "headsign" to JsonPrimitive(v.headsign),
                "title" to JsonPrimitive(v.title), "how" to JsonPrimitive(v.how), "source" to v.source?.let(::JsonPrimitive))
        },
        "to" to r.to.let { t ->
            obj("name" to JsonPrimitive(t.name), "short" to JsonPrimitive(t.short), "spoken" to JsonPrimitive(t.spoken), "key" to JsonPrimitive(t.key),
                "calls" to JsonPrimitive(t.calls.key), "index" to t.index?.let(::JsonPrimitive), "planned" to JsonPrimitive(t.planned),
                "offPlan" to JsonPrimitive(t.offPlan), "cutAt" to t.cutAt?.let(::JsonPrimitive))
        },
        "arrival" to r.arrival?.let(::time),
        "metres" to r.metres?.let(::JsonPrimitive), "distanceText" to r.distanceText?.let(::JsonPrimitive),
        "progress" to r.progress?.let(::JsonPrimitive),
        "nextStop" to r.nextStop?.let { obj("name" to JsonPrimitive(it.name), "at" to it.at?.let(::JsonPrimitive)) },
        "lockTitle" to JsonPrimitive(r.lockTitle), "dockTitle" to JsonPrimitive(r.dockTitle), "kicker" to r.kicker?.let(::JsonPrimitive),
        "words" to r.words?.let(::JsonPrimitive), "showChange" to JsonPrimitive(r.showChange),
        "stops" to r.stops?.let { rows -> JsonArray(rows.map(::row)) },
        "along" to r.along?.let { a ->
            obj("key" to JsonPrimitive(a.key), "by" to JsonPrimitive(a.by), "m" to a.m?.let(::JsonPrimitive), "passed" to a.passed?.let(::JsonPrimitive),
                "moved" to a.moved?.let(::JsonPrimitive))
        },
        "metresBy" to r.metresBy?.let(::JsonPrimitive),
        "fromBoardM" to r.fromBoardM?.let(::JsonPrimitive),
    )

    /** S4: one row of frame.ride.stops (SPEC 4.10). */
    fun row(x: RowFrame): JsonObject = obj("index" to JsonPrimitive(x.index), "name" to JsonPrimitive(x.name), "key" to JsonPrimitive(x.key),
        "lat" to x.lat?.let(::JsonPrimitive), "lon" to x.lon?.let(::JsonPrimitive), "state" to JsonPrimitive(x.state),
        "at" to x.at?.let(::JsonPrimitive), "m" to x.m?.let(::JsonPrimitive))

    /**
     * S1b: the TCProject surfaces of a ride frame at `now`, for the scenarios' `project.*` paths. S1c: rideHero, tab,
     * bus (the sheet of the ride's own vehicle), friends and liveLink.
     */
    fun project(r: RideFrame, now: Double): JsonObject {
        val d = Project.dockRide(r, now)
        val a = Project.activity(r, now, null)
        val n = Project.notification(r, now)
        fun s(x: String?) = x?.let(::JsonPrimitive)
        fun hero(h: Project.Hero) = obj("arrival" to h.arrival?.let(::JsonPrimitive), "label" to s(h.label), "kicker" to s(h.kicker))
        fun leg(l: Project.Leg) = obj("to" to s(l.to), "eta" to l.eta?.let(::JsonPrimitive), "late" to l.late?.let(::JsonPrimitive),
            "pageLate" to l.pageLate?.let(::JsonPrimitive))
        return obj(
            "rideHero" to hero(Project.rideHero(r, now)),
            "tab" to hero(Project.tab(r, now)),
            "bus" to hero(Project.bus(r, now, Project.Sheet(r.vehicle.key))),
            "friends" to leg(Project.friends(r)),
            "liveLink" to leg(Project.liveLink(r)),
            "dockRide" to obj("title" to s(d.title), "countdown" to d.countdown?.let { obj("value" to s(it.value), "unit" to s(it.unit)) },
                "next" to s(d.next), "detail" to s(d.detail), "arrival" to d.arrival?.let(::JsonPrimitive)),
            "activity" to obj("legTitle" to s(a.legTitle), "stopName" to s(a.stopName), "legTo" to a.legTo?.let(::JsonPrimitive),
                "distanceText" to s(a.distanceText), "progress" to JsonPrimitive(a.progress), "isTrain" to JsonPrimitive(a.isTrain),
                "nextStop" to s(a.nextStop), "delay" to a.delay?.let(::JsonPrimitive), "changeText" to s(a.changeText)),
            "notification" to obj("title" to s(n.title), "parts" to JsonArray(n.parts.map(::JsonPrimitive)), "text" to s(n.text),
                "progress" to JsonPrimitive(n.progress), "chronometer" to n.chronometer?.let(::JsonPrimitive)),
        )
    }

    /** A TimeView (SPEC 4.2). */
    fun time(a: TimeView): JsonObject = obj(
        "at" to JsonPrimitive(a.at), "scheduled" to a.scheduled?.let(::JsonPrimitive), "source" to JsonPrimitive(a.source.key),
        "feed" to a.feed?.let { JsonPrimitive(it.key) }, "asOf" to a.asOf?.let(::JsonPrimitive), "ageS" to a.ageS?.let(::JsonPrimitive),
        "live" to JsonPrimitive(a.live), "stale" to JsonPrimitive(a.stale), "delayMin" to a.delayMin?.let(::JsonPrimitive),
        "label" to JsonPrimitive(a.label),
    )

    /** Deep equality of two JSON values with numbers compared by value (1797000900 = 1797000900.0); null and absent alike. */
    fun same(a: JsonElement?, b: JsonElement?): Boolean {
        if (J.isNull(a) || J.isNull(b)) return J.isNull(a) && J.isNull(b)
        return when {
            a is JsonObject && b is JsonObject -> {
                val keys = (a.keys + b.keys).filter { !J.isNull(a[it]) || !J.isNull(b[it]) }
                keys.all { same(a[it], b[it]) }
            }
            a is JsonArray && b is JsonArray -> a.size == b.size && a.indices.all { same(a[it], b[it]) }
            a is JsonPrimitive && b is JsonPrimitive -> if (a.isString || b.isString) a.isString == b.isString && a.content == b.content
            else {
                val x = a.doubleOrNull
                val y = b.doubleOrNull
                if (x != null && y != null) x == y else a.content == b.content
            }
            else -> false
        }
    }

    /** An object with its keys sorted bytewise (`Num.compareKeys`) and null members left out. */
    fun obj(vararg members: Pair<String, JsonElement?>): JsonObject =
        JsonObject(members.filter { it.second != null && it.second !is JsonNull }.sortedWith { a, b -> Num.compareKeys(a.first, b.first) }
            .associate { it.first to it.second!! })

    /** One line of the output file: compact, in key order. */
    fun line(o: JsonObject): String = Json.encodeToString(JsonObject.serializer(), o)

    /** The member at a dotted path (`watch.anchor`), null when absent. */
    fun at(o: JsonObject, path: String): JsonElement? {
        var x: JsonElement? = o
        for (p in path.split('.')) {
            // (S7, as iOS since S4) a list element by its index (`itinerary.legs.0.to`)
            val i = p.toIntOrNull()
            x = if (x is JsonArray && i != null) x.getOrNull(i) ?: return null else (x as? JsonObject)?.get(p) ?: return null
        }
        return x
    }
}

/** Decoders of the shared JSON (S1b): `RideIn` as iOS `TravelJSON` reads it, and the canonical frame back. */
object TravelDecode {
    /** (S2a) A `LookIn` (SPEC 4.6); `t` and `tz` may come from the event around it. Missing flags are false. */
    fun lookIn(o: JsonObject, t: Double? = null, tz: Int? = null): LookIn = LookIn(
        t = J.num(o["t"]) ?: t!!,
        tz = J.int(o["tz"]) ?: tz ?: 3600,
        place = J.str(o["place"]) ?: "board",
        movingMps = J.num(o["movingMps"]) ?: 0.0,
        movingS = J.num(o["movingS"]) ?: 0.0,
        roughAcc = J.num(o["roughAcc"]),
        ready = J.bool(o["ready"]) ?: false,
        pick = J.str(o["pick"]),
        watched = J.obj(o["watched"])?.let { w -> LookIn.Watched(J.str(w["rideKey"]) ?: "", J.str(w["line"]) ?: "", J.str(w["verdict"]) ?: "toCome") },
        justEnded = J.strings(o["justEnded"]),
        timetableAllowed = J.bool(o["timetableAllowed"]) ?: false,
        target = J.str(o["target"]),
        candidates = J.arr(o["candidates"]).map { candidate(it.jsonObject) },
    )

    fun candidate(c: JsonObject) = LookIn.Candidate(
        key = J.str(c["key"])!!, line = J.str(c["line"]) ?: "", kind = J.str(c["kind"]) ?: "bus",
        evidence = LookIn.Evidence.of(J.str(c["evidence"]) ?: "speed"), costS = J.num(c["costS"]), fail = J.str(c["fail"]),
        gpsAgeS = J.num(c["gpsAgeS"]), movesWithYou = J.bool(c["movesWithYou"]) ?: false, onYourRoad = J.bool(c["onYourRoad"]) ?: false,
        planned = J.bool(c["planned"]) ?: false, docked = J.bool(c["docked"]) ?: false, nearStop = J.bool(c["nearStop"]) ?: false,
        callsAtTarget = Calls.of(J.str(c["callsAtTarget"]) ?: "unknown"), source = J.str(c["source"]) ?: "",
    )

    fun ask(o: JsonObject) = AskIn(J.strings(o["rows"]), J.bool(o["loud"]) ?: false, J.str(o["why"]) ?: "")

    /** (S2a) `frame.start` from its canonical JSON. */
    fun startFrame(o: JsonObject) = StartFrame(
        place = J.str(o["place"])!!, best = J.str(o["best"]), level = J.int(o["level"]), tie = J.strings(o["tie"]), looks = J.int(o["looks"]) ?: 0,
        decision = StartFrame.Decision.entries.single { it.key == J.str(o["decision"]) }, key = J.str(o["key"]), why = J.str(o["why"]) ?: "",
        ask = J.obj(o["ask"])?.let(::ask), longWay = J.bool(o["longWay"]) ?: false,
        boardingVehicle = J.obj(o["boardingVehicle"])?.let(::boardingVehicle),
    )

    /** (S2b) `frame.start.boardingVehicle`. */
    fun boardingVehicle(o: JsonObject) = BoardingVehicle(J.str(o["key"])!!, J.str(o["line"]) ?: "", J.str(o["kind"]) ?: "bus", J.int(o["level"])!!)

    /** (S2b) The dock's board as a case's `shown` gives it. */
    fun board(o: JsonObject) = Board(Board.State.entries.single { it.key == J.str(o["state"]) }, J.str(o["title"]))

    /** (S2b) A by-hand row: {key, line, kind, metresToStop?, near, sure}. */
    fun hand(o: JsonObject) = HandIn(J.str(o["key"])!!, J.str(o["line"]) ?: "", J.str(o["kind"]) ?: "bus", J.num(o["metresToStop"]),
        J.bool(o["near"]) ?: false, J.bool(o["sure"]) ?: false)

    /** (S2a) The effects of the shared files (`log` lines need their `logKind`, ride by default). */
    fun effect(o: JsonObject): Effect = when (val k = J.str(o["kind"])) {
        "stopWatching" -> Effect.StopWatching(J.str(o["why"])!!)
        "log" -> Effect.Log(LogKind.entries.single { it.key == (J.str(o["logKind"]) ?: "ride") }, J.str(o["line"])!!)
        "startRide" -> Effect.StartRide(J.str(o["vehicleKey"])!!, J.str(o["why"]) ?: "", J.bool(o["allowLongWayRefusal"]) ?: false)
        "ask" -> Effect.Ask(ask(o))
        // S5
        "notice" -> Effect.Notice(J.str(o["id"])!!, J.str(o["noticeKind"]) ?: "", J.str(o["title"]) ?: "", J.str(o["body"]) ?: "")
        "want" -> Effect.Want(J.str(o["what"])!!, J.str(o["rideKey"])!!)
        "memo" -> Effect.Memo(nl.haltewekker.ride.TravelMemo.fromJson(J.obj(o["memo"])!!))
        "outcome" -> Effect.Outcome(J.int(o["toLeg"])!!, J.str(o["outcome"])!!, J.str(o["plannedKey"])!!, J.str(o["boardedKey"]))
        // S7
        "edit" -> Effect.Edit(J.str(o["what"])!!, J.int(o["version"])!!, J.str(o["by"])!!)
        "offer" -> Effect.Offer(J.str(o["what"])!!, J.int(o["version"])!!)
        else -> throw AssertionError("unknown effect $k")
    }

    /** S5: a TripIn ride, a TripIn, a dock answer, the S5 user members, a restore; the frame's dock and itinerary. */
    fun planRide(o: JsonObject) = PlanRide(J.str(o["trip"])!!, J.str(o["line"]) ?: "", J.str(o["from"])!!, J.num(o["dep"])!!, J.num(o["at"]),
        J.num(o["arr"]), J.str(o["kind"]))

    fun planTrip(o: JsonObject) = PlanTrip(J.arr(o["rides"]).map { planRide(it.jsonObject) }, J.num(o["start"]), J.num(o["end"]))

    /** S5 answer; S6a: no `trips` is no answer (null), and the `look` (tc-scenarios-s6a.json about). */
    fun dockIn(o: JsonObject, t: Double) = DockIn(t, if (J.isNull(o["trips"])) null else J.arr(o["trips"]).map { planTrip(it.jsonObject) },
        J.int(o["best"]), J.str(o["source"]) ?: "dock", J.int(o["tz"]), J.obj(o["look"])?.let(::dockLook))

    /** (S6a) The dock event's look. */
    fun dockLook(o: JsonObject) = DockLook(
        fixes = J.arr(o["fixes"]).map { it.jsonObject }.map { FixIn(J.num(it["metres"])!!, J.num(it["acc"])!!, J.num(it["age"])!!) },
        movingToward = J.bool(o["movingToward"]) ?: false, fast = J.bool(o["fast"]) ?: false, standing = J.bool(o["standing"]) ?: false,
        moving = J.bool(o["moving"]) ?: false,
        near = J.arr(o["near"]).map { it.jsonObject }.map { NearIn(J.str(it["trip"])!!, J.str(it["line"]) ?: "", J.bool(it["train"]) ?: false,
            J.str(it["headsign"]) ?: "", J.num(it["metres"])) },
        times = J.arr(o["times"]).map { timeIn(it.jsonObject) }, cancelled = J.bool(o["cancelled"]) ?: false, seen = J.str(o["seen"]),
        walk = J.obj(o["walk"])?.let(::walkIn), permission = J.str(o["permission"]) ?: Dock.IN_USE, watching = J.bool(o["watching"]) ?: true,
        leaveAt = J.num(o["leaveAt"]), canWalk = J.bool(o["canWalk"]) ?: false, next = J.obj(o["next"])?.let(::planTrip),
        walkBefore = J.int(o["walkBefore"]), stop = J.str(o["stop"]), what = J.str(o["what"]),
    )

    fun restoreIn(o: JsonObject, t: Double) = RestoreIn(t, J.obj(o["memo"])?.let { nl.haltewekker.ride.TravelMemo.fromJson(it) }, J.int(o["tz"]))

    fun userIn(u: JsonObject, t: Double): UserIn {
        val verb = Keys.TAKES.firstOrNull { u.containsKey(it) }
        val take = verb?.let { v ->
            if (v == "switch") J.obj(u["switch"])!!.let { sw -> TakeIn(v, planTrip(J.obj(sw["to"])!!), J.str(sw["why"])) }
            else TakeIn(v, planTrip(J.obj(u[v])!!))
        }
        return UserIn(t, J.str(u["pick"]), J.obj(u["hand"])?.let(::hand), take = take, remind = J.obj(u["remind"])?.let(::planTrip),
            chip = J.str(u["chip"]), select = J.str(u["select"]),
            ask = J.obj(u["ask"])?.let { AskPlanIn(J.str(it["mode"]) ?: "now", J.num(it["at"])) },
            clear = J.obj(u["clear"])?.let { J.str(it["why"]) ?: "cleared" }, tz = J.int(u["tz"]))
    }

    fun dockFrame(o: JsonObject) = DockFrame(J.str(o["state"]) ?: "none", J.str(o["tripKey"]),
        o["rides"]?.let { r -> J.arr(r).map { it.jsonObject }.map { DockRideFrame(J.str(it["key"])!!, J.str(it["line"]) ?: "", J.long(it["at"])!!) } },
        J.long(o["dep"]), J.long(o["start"]), J.long(o["end"]), J.bool(o["inAnswer"]), J.str(o["remindKey"]), J.str(o["watchKey"]),
        J.str(o["selected"]), J.str(o["tapped"]), J.str(o["best"]), o["told"]?.let { J.strings(it) },
        metres = J.long(o["metres"]), fixAge = J.long(o["fixAge"]), rough = J.bool(o["rough"]), toward = J.bool(o["toward"]), atStop = J.bool(o["atStop"]),
        permission = J.str(o["permission"]), departure = J.obj(o["departure"])?.let(::timeView), verdict = J.str(o["verdict"]),
        boardingVehicle = J.obj(o["boardingVehicle"])?.let(::boardingVehicle), ask = J.str(o["ask"]), primary = J.str(o["primary"]),
        ring = J.obj(o["ring"])?.let { DockRing(J.long(it["target"])!!, J.int(it["minutes"])!!) }, next = J.str(o["next"]),
        leaveAt = J.long(o["leaveAt"]), leaveWords = J.str(o["leaveWords"]))

    fun itinFrame(o: JsonObject) = ItinFrame(J.int(o["version"]) ?: 0, J.strings(o["plannedBy"]), J.int(o["userVersion"]), J.str(o["dest"]),
        o["legs"]?.let { l -> J.arr(l).map { itinLeg(it.jsonObject) } }, o["meant"]?.let { J.strings(it) },
        J.obj(o["offer"])?.let { ItinOffer(J.str(it["kind"])!!, J.int(it["version"])!!, J.str(it["to"])!!) })

    fun itinLeg(o: JsonObject) = ItinLeg(J.int(o["no"])!!, J.str(o["ride"])!!, J.str(o["line"]) ?: "", J.str(o["to"])!!, J.str(o["by"])!!)

    /** (S8a) A plan row and the `plan` event (tc-plan-vectors.json about). */
    fun planRow(o: JsonObject) = PlanRowIn(J.str(o["id"])!!, J.num(o["start"])!!, J.num(o["arrive"])!!, J.num(o["dep"]), J.bool(o["live"]) ?: false,
        J.bool(o["cancelled"]) ?: false, J.num(o["metres"]))

    fun planIn(o: JsonObject, t: Double) = PlanIn(t, J.str(o["mode"]) ?: "now", J.num(o["at"]), J.bool(o["ok"]) ?: true,
        if (o.containsKey("rows")) J.arr(o["rows"]).map { planRow(it.jsonObject) } else null, J.num(o["moved"]), J.obj(o["walk"])?.let { walkIn(it) },
        J.int(o["tz"]), J.bool(o["closed"]) ?: false, J.bool(o["page"]) ?: false)

    /** (S8a) The plan memory of an INV-33 case. */
    fun planMemory(o: JsonObject) = PlanMemory().apply {
        held = true
        mode = J.str(o["mode"]) ?: "now"
        at = J.num(o["at"])
        tz = J.int(o["tz"]) ?: 3600
        rows = if (o.containsKey("rows")) J.arr(o["rows"]).map { planRow(it.jsonObject) } else null
        failed = J.bool(o["failed"]) ?: false
        walk = J.obj(o["walk"])?.let { walkIn(it) }
        moved = J.num(o["moved"]) ?: 0.0
        lastAsk = J.num(o["lastAsk"])
    }

    /** (S8a) A canonical `frame.plan` back. */
    fun planFrame(o: JsonObject) = PlanFrame(J.str(o["mode"])!!, J.long(o["at"]),
        J.arr(o["rows"]).map { it.jsonObject }.map { PlanRow(J.str(it["id"])!!, J.str(it["state"])!!, J.bool(it["takeable"])!!) },
        J.strings(o["keep"]), J.long(o["window"])!!, J.str(o["words"]), J.bool(o["failed"]) ?: false, J.bool(o["askDue"])!!, J.long(o["lastAsk"]))

    /** (S7) The `edit` event (tc-itinerary-vectors.json about). */
    fun editIn(o: JsonObject, t: Double) = EditIn(t, J.str(o["kind"])!!, J.str(o["by"])!!, J.int(o["at"]) ?: 1,
        J.arr(o["legs"]).map { it.jsonObject }.map { EditLeg(J.str(it["ride"])!!, J.str(it["line"]) ?: "", J.str(it["to"])!!) },
        J.str(o["dest"]), J.bool(o["offer"]) ?: false, J.obj(o["gate"])?.let(::gateIn))

    fun gateIn(g: JsonObject) = GateIn(J.num(g["legAgeS"])!!, J.num(g["newEnd"])!!, J.num(g["confirmedS"]), J.num(g["toStopM"]), J.num(g["toStopS"]),
        J.num(g["liveEnd"]), J.str(g["how"]))

    /** (S2a) One scenario event of the start gate, with its t (and the tz of the last look). */
    fun gateEvent(e: JsonObject, t: Double, tz: Int): Event? = when {
        e.containsKey("look") -> Event.Look(lookIn(J.obj(e["look"])!!, t, tz))
        e.containsKey("startResult") -> J.obj(e["startResult"])!!.let { Event.StartResult(StartResultIn(t, J.str(it["key"])!!, J.str(it["refused"]))) }
        e.containsKey("user") -> Event.User(userIn(J.obj(e["user"])!!, t))
        else -> null
    }

    fun stop(o: JsonObject): StopRef {
        val name = J.str(o["name"])!!
        val short = J.str(o["short"]) ?: name
        return StopRef(name, short, J.str(o["spoken"]) ?: short, J.str(o["key"]) ?: "", J.num(o["lat"]), J.num(o["lon"]))
    }

    fun call(o: JsonObject) = CallIn(J.str(o["name"])!!, J.str(o["key"]) ?: "", J.num(o["lat"])!!, J.num(o["lon"])!!, J.num(o["arr"]), J.num(o["sched"]),
        J.num(o["alongM"]))

    fun calls(o: JsonObject) = CallsIn(J.str(o["owner"])!!, J.num(o["asOf"]), Origin.of(J.str(o["origin"]) ?: "fetched"), J.arr(o["list"]).map { call(it.jsonObject) },
        J.bool(o["live"]) ?: false)

    fun timeIn(o: JsonObject) = TimeIn(
        owner = J.str(o["owner"])!!,
        callIndex = J.int(o["callIndex"]),
        stopKey = J.str(o["stopKey"]),
        at = J.num(o["at"]),
        scheduled = J.num(o["scheduled"]),
        kind = TimeKind.of(J.str(o["kind"])!!),
        source = Feed.of(J.str(o["source"])!!),
        asOf = J.num(o["asOf"]),
        origin = Origin.of(J.str(o["origin"])!!),
        fetchedAt = J.num(o["fetchedAt"]),
    )

    fun rideIn(o: JsonObject): RideIn {
        val leg = o["leg"]!!.jsonObject
        return RideIn(
            t = J.num(o["t"])!!,
            tz = J.int(o["tz"]) ?: 3600,
            phase = J.str(o["phase"])?.let(RidePhase::of) ?: RidePhase.RIDING,
            legNo = J.int(o["legNo"]) ?: 0,
            legCount = J.int(o["legCount"]) ?: 1,
            leg = LegIn(
                from = stop(leg["from"]!!.jsonObject),
                to = stop(leg["to"]!!.jsonObject),
                kind = J.str(leg["kind"])!!,
                line = J.str(leg["line"]) ?: "",
                plannedTripId = J.str(leg["plannedTripId"])!!,
                plannedDep = J.num(leg["plannedDep"]),
                plannedArr = J.num(leg["plannedArr"]),
                headsign = J.str(leg["headsign"]) ?: "",
            ),
            vehicle = J.obj(o["vehicle"])?.let(::vehicle),
            calls = J.obj(o["calls"])?.let(::calls),
            boardIndex = J.int(o["boardIndex"]),
            times = J.arr(o["times"]).map { timeIn(it.jsonObject) },
            alongM = J.num(o["alongM"]),
            roadOwner = J.str(o["roadOwner"]),
            roadM = J.num(o["roadM"]),
            straightM = J.num(o["straightM"]),
            startStraightM = J.num(o["startStraightM"]),
            fromBoardM = J.num(o["fromBoardM"]),
            fixAcc = J.num(o["fixAcc"]),
            fixAge = J.num(o["fixAge"]),
            speed = J.num(o["speed"]),
            stopsLeft = J.int(o["stopsLeft"]),
            etaStops = J.obj(o["etaStops"])?.let { e ->
                EtaStopsIn(J.str(e["owner"])!!, J.arr(e["list"]).map { val s = it.jsonObject; RideEta.Stop(J.num(s["remainingM"])!!, J.num(s["scheduled"])!!) })
            },
            offPlan = J.obj(o["offPlan"])?.let { p ->
                val name = J.str(p["name"])!!
                OffPlanIn(name, J.str(p["short"]) ?: name, J.str(p["key"])!!, J.int(p["callIndex"]))
            },
            nextStop = J.obj(o["nextStop"])?.let { n -> NextStopIn(J.str(n["owner"])!!, J.str(n["name"])!!, J.num(n["at"])) },
            legacyArrival = J.num(o["legacyArrival"]),
            routeVersion = J.int(o["routeVersion"]) ?: 0,
            choosing = J.int(o["choosing"]) ?: 1,
            stayOnTo = J.str(o["stayOnTo"]),
            wayOn = J.obj(o["wayOn"])?.let { w ->
                val name = J.str(w["name"])!!
                WayOnIn(J.str(w["owner"])!!, name, J.str(w["short"]) ?: name, J.str(w["key"])!!, J.num(w["lat"]), J.num(w["lon"]))
            },
            cutAt = J.obj(o["cutAt"])?.let(::cutAt),
            tripIn = J.obj(o["trip"])?.let { TripIn(J.num(it["lastArr"]), J.num(it["walkAfterS"])) },
            anchor = J.obj(o["anchor"])?.let { AnchorIn(J.str(it["owner"])!!, J.num(it["alongM"]), J.num(it["asOf"])) },
        )
    }

    /** (S3a) A ChangeIn (tc-change-vectors.json about). */
    fun changeIn(o: JsonObject) = ChangeIn(
        tz = J.int(o["tz"]) ?: 3600,
        nextLeg = J.int(o["nextLeg"]) ?: 0,
        legCount = J.int(o["legCount"]) ?: 1,
        isLastLeg = J.bool(o["isLastLeg"]) ?: false,
        arrive = J.obj(o["arrive"])?.let { a -> J.num(a["at"])?.let { ArriveIn(it, J.bool(a["off"]) ?: false, J.num(a["gpsAgeS"])) } },
        planned = changeRide(J.obj(o["planned"])!!),
        switchedTo = J.str(o["switchedTo"]),
        options = J.arr(o["options"]).map { changeRide(it.jsonObject) },
        walkS = J.num(o["walkS"]),
        you = J.obj(o["you"])?.let { YouIn(J.num(it["metresToStop"]), J.bool(it["movingToward"]) ?: false, J.str(it["movingWithKey"])) },
        walk = J.obj(o["walk"])?.let(::walkIn),
        boardedNextKey = J.str(o["boardedNextKey"]),
        version = J.int(o["version"]),
    )

    /** (S3b) The walk inputs (tc-reach-vectors.json). */
    fun walkIn(w: JsonObject) = WalkIn(J.num(w["speedMps"]), J.int(w["walks"]) ?: 0, J.num(w["plannerSpeedMps"]))

    fun changeRide(o: JsonObject) = ChangeRide(
        key = J.str(o["key"])!!, line = J.str(o["line"]) ?: "", kind = J.str(o["kind"]) ?: "bus",
        from = J.obj(o["from"])?.let { ChangeStop(J.str(it["name"]) ?: "", J.str(it["short"]), J.str(it["key"]) ?: "") },
        depSched = J.num(o["depSched"]), depTimes = J.arr(o["depTimes"]).map { timeIn(it.jsonObject) },
        arrSched = J.num(o["arrSched"]), arrTimes = J.arr(o["arrTimes"]).map { timeIn(it.jsonObject) },
        cancelled = J.bool(o["cancelled"]) ?: false, callsAtLegEnd = J.bool(o["callsAtLegEnd"]) ?: false,
        ownGpsLeft = J.bool(o["ownGpsLeft"]), ownGpsAgeS = J.num(o["ownGpsAgeS"]), metresToStop = J.num(o["metresToStop"]), trip = J.str(o["trip"]),
    )

    /** (S3a) `frame.change` from its canonical JSON. */
    fun changeFrame(o: JsonObject): ChangeFrame {
        val r = o["ride"]!!.jsonObject
        return ChangeFrame(
            tz = J.int(o["tz"]) ?: 3600, fromLeg = J.int(o["fromLeg"])!!, toLeg = J.int(o["toLeg"])!!, anchor = J.long(o["anchor"])!!,
            ride = NextRideFrame(J.str(r["key"])!!, J.str(r["line"]) ?: "", J.str(r["kind"]) ?: "bus", J.str(r["name"])!!, J.str(r["from"]),
                J.obj(r["dep"])?.let(::timeView), J.obj(r["arr"])?.let(::timeView), J.bool(r["switched"]) ?: false),
            inWindow = J.bool(o["inWindow"])!!, call = J.str(o["call"])!!, reason = J.str(o["reason"]), showChange = J.bool(o["showChange"])!!,
            instead = J.arr(o["instead"]).map { x ->
                val i = x.jsonObject
                InsteadRow(J.str(i["key"])!!, J.str(i["line"]) ?: "", J.str(i["kind"]) ?: "bus", J.str(i["name"])!!, J.str(i["from"]),
                    timeView(i["dep"]!!.jsonObject), J.obj(i["arr"])?.let(::timeView))
            },
            walkS = J.long(o["walkS"]),
            fresh = J.bool(o["fresh"]), reach = J.str(o["reach"]), seen = J.str(o["seen"]), near = J.bool(o["near"]),
            aboard = J.bool(o["aboard"]), boarded = J.bool(o["boarded"]),
            choices = o["choices"]?.let { J.arr(it).map { x ->
                val i = x.jsonObject
                ChoiceRow(J.str(i["key"])!!, J.str(i["line"]) ?: "", J.str(i["kind"]) ?: "bus", J.str(i["name"])!!, J.str(i["from"]),
                    J.obj(i["dep"])?.let(::timeView), J.obj(i["arr"])?.let(::timeView), J.str(i["reach"])!!, J.bool(i["yours"]) ?: false,
                    J.bool(i["run"]) ?: false)
            } },
            canSwitch = J.bool(o["canSwitch"]),
        )
    }

    /** (S3a) `frame.trip` from its canonical JSON. */
    fun tripFrame(o: JsonObject) = TripFrame(J.obj(o["end"])?.let(::timeView), J.long(o["doorEnd"]), J.long(o["walkAfterS"]) ?: 0, J.int(o["legsLeft"]) ?: 0)

    /** A vehicle input `{tripId, line, kind, headsign, title, how, source}` (RideIn.vehicle; S1c inv cases' `vehicle`). */
    fun vehicle(v: JsonObject) = VehicleIn(J.str(v["tripId"])!!, J.str(v["line"]) ?: "", J.str(v["kind"])!!, J.str(v["headsign"]) ?: "",
        J.str(v["title"])!!, J.str(v["how"]) ?: "gps", J.str(v["source"]))

    /** S1c: an NS "ends early" notice `{owner, stopKey, name}`. */
    fun cutAt(c: JsonObject) = CutAtIn(J.str(c["owner"])!!, J.str(c["stopKey"]), J.str(c["name"])!!)

    fun timeView(o: JsonObject) = TimeView(
        at = J.long(o["at"])!!,
        scheduled = J.long(o["scheduled"]),
        source = Source.of(J.str(o["source"])!!),
        feed = J.str(o["feed"])?.let(Feed::of),
        asOf = J.long(o["asOf"]),
        ageS = J.long(o["ageS"]),
        live = J.bool(o["live"])!!,
        stale = J.bool(o["stale"])!!,
        delayMin = J.int(o["delayMin"]),
        label = J.str(o["label"]) ?: "",
    )

    fun rideFrame(o: JsonObject): RideFrame {
        val v = o["vehicle"]!!.jsonObject
        val to = o["to"]!!.jsonObject
        return RideFrame(
            key = J.str(o["key"])!!,
            legNo = J.int(o["legNo"])!!,
            legCount = J.int(o["legCount"])!!,
            phase = RidePhase.of(J.str(o["phase"]) ?: "riding"),
            tz = J.int(o["tz"]) ?: 3600,
            known = J.bool(o["known"])!!,
            planned = J.bool(o["planned"])!!,
            boardIndex = J.int(o["boardIndex"]),
            vehicle = VehicleFrame(J.str(v["key"])!!, J.str(v["line"]) ?: "", J.str(v["kind"])!!, J.str(v["headsign"]) ?: "", J.str(v["title"])!!,
                J.str(v["how"])!!, J.str(v["source"])),
            to = ToFrame(J.str(to["name"])!!, J.str(to["short"])!!, J.str(to["spoken"])!!, J.str(to["key"])!!, Calls.of(J.str(to["calls"])!!),
                J.int(to["index"]), J.str(to["planned"])!!, J.bool(to["offPlan"])!!, J.str(to["cutAt"])),
            arrival = J.obj(o["arrival"])?.let(::timeView),
            metres = J.long(o["metres"]),
            distanceText = J.str(o["distanceText"]),
            progress = J.num(o["progress"]),
            nextStop = J.obj(o["nextStop"])?.let { NextStopFrame(J.str(it["name"])!!, J.long(it["at"])) },
            lockTitle = J.str(o["lockTitle"])!!,
            dockTitle = J.str(o["dockTitle"])!!,
            kicker = J.str(o["kicker"]),
            words = J.str(o["words"]),
            showChange = J.bool(o["showChange"])!!,
            stops = if (J.isNull(o["stops"])) null else J.arr(o["stops"]).map { row(it.jsonObject) },
            along = J.obj(o["along"])?.let { AlongFrame(J.str(it["key"])!!, J.str(it["by"])!!, J.long(it["m"]), J.int(it["passed"]), J.long(it["moved"])) },
            metresBy = J.str(o["metresBy"]),
            fromBoardM = J.long(o["fromBoardM"]),
        )
    }

    /** S4: one row of frame.ride.stops. */
    fun row(o: JsonObject) = RowFrame(J.int(o["index"])!!, J.str(o["name"])!!, J.str(o["key"]) ?: "", J.num(o["lat"]), J.num(o["lon"]),
        J.str(o["state"])!!, J.long(o["at"]), J.long(o["m"]))
}
