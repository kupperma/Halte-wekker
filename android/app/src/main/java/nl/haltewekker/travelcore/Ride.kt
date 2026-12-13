package nl.haltewekker.travelcore

import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.match.OwnCalls
import nl.haltewekker.match.TrainRules
import nl.haltewekker.ride.RideBar
import nl.haltewekker.ride.RideEta
import kotlin.math.abs

/** SPEC 4.3 `RideIn.phase`: the host maps `SLEEPING`/`AWAKE`/`ALARM` to `riding`. */
enum class RidePhase(val key: String) {
    IDLE("idle"), BOARDING("boarding"), RIDING("riding"), TRANSFER("transfer"), ENDED("ended");

    companion object {
        fun of(key: String): RidePhase = entries.first { it.key == key }
    }
}

/** A public stop (SPEC 4.3 `StopRef`). */
data class StopRef(
    val name: String,
    val short: String = name,
    val spoken: String = short,
    val key: String,
    val lat: Double? = null,
    val lon: Double? = null,
) {
    val point: GeoPoint? get() = if (lat != null && lon != null) GeoPoint(lat, lon) else null
}

/** The planned leg: its stops, its ride and the planner's times. */
data class LegIn(
    val from: StopRef,
    val to: StopRef,
    val kind: String,
    val line: String,
    val plannedTripId: String,
    val plannedDep: Double? = null,
    val plannedArr: Double? = null,
    val headsign: String = "",
)

/** The vehicle the ride is on (its own kind, line, title and headsign; `how` it was found). */
data class VehicleIn(
    val tripId: String,
    val line: String,
    val kind: String,
    val headsign: String,
    val title: String,
    val how: String = "gps",
    val source: String? = null,
)

/** One call; S4 `alongM`: its metres along the vehicle's road (same origin as the anchor; only differences matter). */
data class CallIn(val name: String, val key: String, val lat: Double, val lon: Double, val arr: Double?, val sched: Double?, val alongM: Double? = null)

/** A trip's calls, with their owner (the trip they are of) and their age; S4 `live`: `arr` are per-stop live times. */
data class CallsIn(val owner: String, val asOf: Double?, val origin: Origin, val list: List<CallIn>, val live: Boolean = false)

/** `RideEta.Stop`s of the leg (metres along its road to your stop, timetable time), with their owner. */
data class EtaStopsIn(val owner: String, val list: List<RideEta.Stop>)

/**
 * S1c: an NS "ends early" notice for a vehicle (`TrainNotice.endsEarly`, SPEC 4.3 rule 2): owned by the trip it is of;
 * `stopKey` the call's key when the host found it, `name` the station NS names (the call is found by key, else by name).
 */
data class CutAtIn(val owner: String, val stopKey: String?, val name: String)

/** The existing off-plan pick (SPEC 4.3 `offPlan`). */
data class OffPlanIn(val name: String, val short: String, val key: String, val callIndex: Int?)

/** The host's next stop, kept until S4, with its owner. */
data class NextStopIn(val owner: String, val name: String, val at: Double?)

/**
 * (S1u, U3) The host's way on from the vehicle's own calls, owned by the trip whose calls it was planned from: the stop to
 * get off at (Android: the off-plan better-stop card "Get off at 's-Hertogenbosch · bus 306 · home";
 * iOS: the OwnCalls way-on offer). Rule 13 adopts it.
 */
data class WayOnIn(val owner: String, val name: String, val short: String, val key: String, val lat: Double?, val lon: Double?) {
    val point: GeoPoint? get() = if (lat != null && lon != null) GeoPoint(lat, lon) else null
}

/**
 * One full snapshot of the leg (SPEC 4.3), the same keys as iOS `TC.RideIn`. `legNo` is 0-based; `choosing` how many
 * candidates the matcher still weighs; `stayOnTo` the stay-on headline's stop; `roadM` the road length of the leg (owned
 * by `roadOwner`, as `alongM`). `legacyArrival` is read only for the `ride truth` line and never enters the frame;
 * `routeVersion` never enters the key (INV-08).
 */
data class RideIn(
    val t: Double,
    val tz: Int,
    val phase: RidePhase = RidePhase.RIDING,
    val legNo: Int = 0,
    val legCount: Int = 1,
    val leg: LegIn,
    val vehicle: VehicleIn? = null,
    val calls: CallsIn? = null,
    val boardIndex: Int? = null,
    val times: List<TimeIn> = emptyList(),
    val alongM: Double? = null,
    val roadOwner: String? = null,
    val roadM: Double? = null,
    val straightM: Double? = null,
    val startStraightM: Double? = null,
    val fixAcc: Double? = null,
    val fixAge: Double? = null,
    val speed: Double? = null,
    val stopsLeft: Int? = null,
    val etaStops: EtaStopsIn? = null,
    val offPlan: OffPlanIn? = null,
    val nextStop: NextStopIn? = null,
    val legacyArrival: Double? = null,
    val routeVersion: Int = 0,
    val choosing: Int = 1,
    val stayOnTo: String? = null,
    /** S1u: the host's way on (rule 13); null without one. */
    val wayOn: WayOnIn? = null,
    /** S1c: the vehicle's NS "ends early" notice (rule 2); null without one. */
    val cutAt: CutAtIn? = null,
    /**
     * S3a: the planned trip's last arrival and the walk after it (TCTrip, SPEC 4.9; JSON `trip`); null: no frame.trip. Named
     * `tripIn` so the host's `RideIn(tripIn = …)` never reads as a write of `RideState.trip` (check-a0, ride/ files).
     */
    val tripIn: TripIn? = null,
    /** S4: the vehicle's own GPS fix along its road (SPEC 4.10 source 2); null without one. */
    val anchor: AnchorIn? = null,
    /** S6b (logs-13): metres from your best fix to the leg's first stop (the resume rule); null without a fix. */
    val fromBoardM: Double? = null,
)

enum class Calls(val key: String) {
    YES("yes"), NO("no"), UNKNOWN("unknown");

    companion object {
        fun of(key: String): Calls = entries.first { it.key == key }
    }
}

data class VehicleFrame(val key: String, val line: String, val kind: String, val headsign: String, val title: String, val how: String, val source: String?)

/** Where the leg ends on this vehicle (SPEC 4.3 rule 4): `planned` the leg's own stop (short), `index` its call. */
data class ToFrame(
    val name: String,
    val short: String,
    val spoken: String,
    val key: String,
    val calls: Calls,
    val index: Int?,
    val planned: String,
    val offPlan: Boolean,
    /** S1c: the stop the vehicle ends at today (an NS "ends early" notice) when it no longer reaches yours; else null. */
    val cutAt: String? = null,
)

data class NextStopFrame(val name: String, val at: Long?)

/**
 * `frame.ride` (SPEC 3.3), S1b. `legNo` is 1-based; `known` a vehicle is known; `planned` it is the planned trip (or none
 * yet); `boardIndex` the board call (null without the vehicle's own calls); whole seconds and metres.
 */
data class RideFrame(
    val key: String,
    val legNo: Int,
    val legCount: Int,
    val phase: RidePhase,
    val tz: Int,
    val known: Boolean,
    val planned: Boolean,
    val boardIndex: Int?,
    val vehicle: VehicleFrame,
    val to: ToFrame,
    val arrival: TimeView?,
    val metres: Long?,
    val distanceText: String?,
    val progress: Double?,
    val nextStop: NextStopFrame?,
    val lockTitle: String,
    val dockTitle: String,
    val kicker: String?,
    val words: String?,
    val showChange: Boolean,
    /** S4: the rows of the vehicle's stops (null without its own calls), where it is, and what km to go is measured by. */
    val stops: List<RowFrame>? = null,
    val along: AlongFrame? = null,
    val metresBy: String? = null,
    /** S6b (logs-13): the host's metres from your best fix to the leg's first stop, when given (Project.resume). */
    val fromBoardM: Long? = null,
) {
    /** It doesn't call at the leg's stop and there is no off-plan pick (INV-03). */
    val notCalling: Boolean get() = to.calls == Calls.NO && !to.offPlan
}

/** The ride's memory (SPEC 3.3 `RideMemory`): the last snapshot and frame, the frame's own Trust per key, the truth log. */
class RideMemory {
    var last: RideIn? = null
    var frame: RideFrame? = null
    /** The inputs the frame's arrival rests on (INV-02); empty without an arrival. */
    var used: List<TimeIn> = emptyList()
    var key: String? = null
    var trust = RideEta.Trust()
    var late = RideEta.Late()
    val samples = mutableListOf<RideEta.Sample>()
    val truthAt = mutableMapOf<String, Double>()
    val truthSource = mutableMapOf<String, String>()
    /** S1u: the way on adopted and not yet seen in the host's snapshot (rule 13); null: none. */
    var adopted: Adopted? = null
    /** S4: the passed index per vehicle key (INV-19). */
    val along = AlongMemory()
    /** S4: the lateness (s) at the last two stops Late saw passed; the asOf of the live beaten by them (INV-21). */
    val cross = mutableListOf<Double>()
    var over: Double? = null
    /** S4: km to go: the last reading of a good fix and the last shown (held until a newer good reading replaces it). */
    var reading: Reading? = null
    var shown: Reading? = null
}

/** S1u: an adopted way on, waiting for the host's snapshot of the moved leg (`from`: the leg's stop it replaced). */
data class Adopted(val legNo: Int, val vehicleKey: String, val stopKey: String, val short: String, val from: String, val isTrain: Boolean)

/** TCRide (SPEC 4.3, iOS `TC.Ride`): the leg, its target, its one time. Vectors: docs/travel/tc-ride-vectors.json. */
object Ride {
    const val BOARD_NEAR = 1500.0
    const val SAMPLE_EVERY = 5.0

    fun isPlanned(i: RideIn): Boolean = i.vehicle == null || i.vehicle.tripId == i.leg.plannedTripId

    fun vehicleKey(i: RideIn): String = i.vehicle?.tripId ?: i.leg.plannedTripId

    /** Rule 2: the calls, only if the vehicle's own and at least two; else null (unknown). */
    fun calls(c: CallsIn?, vehicleKey: String): List<CallIn>? = c?.takeIf { it.owner == vehicleKey && it.list.size >= 2 }?.list

    fun trainCalls(list: List<CallIn>): List<TrainRules.Call> = list.map { TrainRules.Call(GeoPoint(it.lat, it.lon), it.arr, it.name) }

    /** Rule 3: the host's index; else the call nearest `from` within 1500 m (ties: the lower index); else 0. */
    fun boardIndex(calls: List<CallIn>, from: GeoPoint?, given: Int?): Int {
        if (given != null) return given
        if (from == null) return 0
        var best = 0
        var bm: Double? = null
        for ((i, c) in calls.withIndex()) {
            val m = Geo.metres(GeoPoint(c.lat, c.lon), from)
            if (m <= BOARD_NEAR && (bm == null || m < bm)) { best = i; bm = m }
        }
        return best
    }

    /**
     * Rule 4 (K15, ride-4, live-20): the leg's stop among the calls after the board one, for every vehicle; else the
     * off-plan pick when its call comes after the board one; else not called at. Unknown calls: unknown.
     */
    fun target(calls: List<CallIn>?, to: StopRef, board: Int, offPlan: OffPlanIn?, cutName: String? = null): ToFrame {
        val base = ToFrame(to.name, to.short, to.spoken, to.key, Calls.UNKNOWN, null, to.short, false)
        if (calls == null) return base
        val p = to.point
        val i = if (p == null) -1 else stopCall(p, to.name, trainCalls(calls), board + 1)
        if (i >= 0) return base.copy(calls = Calls.YES, index = i)
        val o = offPlan?.callIndex
        if (offPlan != null && o != null && o > board && o < calls.size) {
            return ToFrame(offPlan.name, offPlan.short, offPlan.short, offPlan.key, Calls.YES, o, to.short, true)
        }
        return base.copy(calls = Calls.NO, cutAt = cutName)
    }

    /**
     * Rule 2 (S1c): the call an NS "ends early" notice cuts the list after: owned by the vehicle, naming one of its calls
     * after the board call by key, else by station name (`TrainRules.stationKey`). -1: no cut. Rule 4 then runs on
     * `calls.take(i + 1)` with the notice's name, so a leg's stop past the cut is not called at (`to.cutAt`).
     */
    fun cutIndex(calls: List<CallIn>?, cut: CutAtIn?, vehicleKey: String, board: Int): Int {
        if (calls == null || cut == null || cut.owner != vehicleKey) return -1
        for (i in board + 1 until calls.size) if (cut.stopKey != null && calls[i].key == cut.stopKey) return i
        val want = TrainRules.stationKey(cut.name)
        if (want.isNotEmpty()) for (i in board + 1 until calls.size) if (TrainRules.stationKey(calls[i].name) == want) return i
        return -1
    }

    /** S1c: "This train ends at 's-Hertogenbosch today" ("This bus …" for every other kind). */
    fun cutWords(isTrain: Boolean, cut: String): String = "This ${if (isTrain) "train" else "bus"} ends at $cut today"

    /** S1c: the lock and dock title when the vehicle ends before your stop: "Intercity · ends at 's-Hertogenbosch today". */
    fun cutTitle(title: String, cut: String): String = "$title · ends at $cut today"

    /**
     * S1c (SPEC 4.3 `vehicle.kind`, INV-07, match-12): the vehicle's own kind. The NS "bus instead of train" flag or GTFS
     * route type 714: `replacementBus`; else the route type (0, 900-999 tram; 1, 400-499 metro; 2, 100-199 train; 3,
     * 200-299, 700-799 bus; 4, 1000-1099, 1200 ferry); else the trip's mode words; else `isTrain`; else the leg's kind.
     */
    fun kindOf(legKind: String, mode: String?, routeType: Int?, busInstead: Boolean, isTrain: Boolean?): String {
        if (busInstead || routeType == 714) return "replacementBus"
        if (routeType != null) when {
            routeType == 0 || routeType in 900..999 -> return "tram"
            routeType == 1 || routeType in 400..499 -> return "metro"
            routeType == 2 || routeType in 100..199 -> return "train"
            routeType == 3 || routeType in 200..299 || routeType in 700..799 -> return "bus"
            routeType == 4 || routeType in 1000..1099 || routeType == 1200 -> return "ferry"
        }
        val m = mode.orEmpty().uppercase()
        if (m.isNotEmpty()) when {
            "TRAM" in m -> return "tram"
            "SUBWAY" in m || "METRO" in m -> return "metro"
            "FERRY" in m -> return "ferry"
            "BUS" in m || "COACH" in m -> return "bus"
            TRAIN_MODES.any { it in m } -> return "train"
        }
        if (isTrain != null) return if (isTrain) "train" else "bus"
        return legKind
    }

    private val TRAIN_MODES = listOf("RAIL", "TRAIN", "HIGHSPEED", "LONG_DISTANCE", "SUBURBAN")

    /** S1c rule 11: the source of the vehicle's own times: the overlay ("irail" when IRail.overlay patched it), else its feed. */
    fun sourceOf(feed: String?, overlay: String?): String? = overlay ?: feed

    /** Rule 8's kicker word while candidates are weighed: train for a train, bus for every other kind (match-16c). */
    fun checking(kind: String): String = if (kind == "train") "Checking which train" else "Checking which bus"

    /**
     * Rule 4's call (S1b review): the first run of calls from `from` that are the leg's stop by `OwnCalls.at`'s rule
     * (within `TrainRules.STAY_NEAR`, or the same station name within `STAY_NAME_NEAR`), and in that run the call nearest
     * the stop (ties: the lower index). A city bus's stop before yours can lie within 400 m of yours: the first match
     * would be that one, while the host stamps its times with your stop's own call (the nearest), so they never bound.
     * A loop's later pass is another run, so the first pass is still taken (live-20). -1: none.
     */
    fun stopCall(p: GeoPoint, name: String, calls: List<TrainRules.Call>, from: Int): Int {
        val first = OwnCalls.at(p, name, calls, from)
        if (first < 0) return first
        var best = first
        var bm = Geo.metres(calls[first].p, p)
        var j = first + 1
        while (j < calls.size && OwnCalls.at(p, name, calls, j) == j) {
            val m = Geo.metres(calls[j].p, p)
            if (m < bm) { best = j; bm = m }
            j++
        }
        return best
    }

    /** The bound inputs by index, and the dropped ones with the kind of mismatch (`owner`, `call`, `stop`). */
    data class Bound(val used: List<Int>, val dropped: List<Pair<Int, String>>)

    /**
     * Rule 5 (INV-02): a time binds only if the vehicle's own and at the target by call index (or, without one, by stop
     * key). Before a vehicle is known, or on the planned ride with unknown calls, the planned trip's time at `leg.to`
     * binds too.
     */
    fun bind(times: List<TimeIn>, vehicleKey: String, plannedTripId: String, known: Boolean, planned: Boolean, to: ToFrame, legToKey: String): Bound {
        val used = mutableListOf<Int>()
        val dropped = mutableListOf<Pair<Int, String>>()
        val fallback = fallback(known, planned, to.calls)
        for ((i, x) in times.withIndex()) {
            val kind = when {
                x.owner != vehicleKey -> "owner"
                x.callIndex != null -> if (to.index != null && x.callIndex == to.index) null else "call"
                x.stopKey == to.key -> null
                else -> "stop"
            }
            if (kind == null || (fallback && x.owner == plannedTripId && x.stopKey == legToKey)) used += i else dropped += i to kind
        }
        return Bound(used, dropped)
    }

    /** The planned trip's time at the leg's stop binds: no vehicle yet, or the planned one with unknown calls. */
    fun fallback(known: Boolean, planned: Boolean, calls: Calls): Boolean = !known || (planned && calls == Calls.UNKNOWN)

    /** Rule 7 (INV-08, ride-11): `legNo + 1 | vehicle | target`, no route version. */
    fun trustKey(legNo: Int, vehicleKey: String, toKey: String): String = "${legNo + 1}|$vehicleKey|$toKey"

    /**
     * A ride's title by its kind (the planned ride's before a vehicle is known; S1c: the vehicle's own): Intercity,
     * Sprinter or the line ("Train" without one) for a train; "Bus" for a replacement bus; "Tram 1", "Metro E",
     * "Ferry F3"; "Bus <line>" ("Bus" without one).
     */
    fun plannedTitle(line: String, kind: String): String {
        when (kind) {
            "train" -> return if (line.isEmpty()) "Train" else when (line) {
                "IC" -> "Intercity"
                "SPR" -> "Sprinter"
                else -> line
            }
            "replacementBus" -> return "Bus"
        }
        val word = when (kind) { "tram" -> "Tram"; "metro" -> "Metro"; "ferry" -> "Ferry"; else -> "Bus" }
        return if (line.isEmpty()) word else "$word $line"
    }

    data class Titles(val lockTitle: String, val dockTitle: String, val kicker: String?)

    /**
     * Rule 8: the lock and dock titles and the kicker. Not called at: the OwnCalls headline to the leg's own stop
     * ("… · doesn’t stop at X") on both; else TrainRules' lock headline and RideBar's title ("To X" before a vehicle).
     */
    fun titles(title: String, known: Boolean, headsign: String, how: String, to: ToFrame, legToShort: String, stayOnTo: String?, choosing: Int, isTrain: Boolean): Titles {
        val notCalling = to.calls == Calls.NO
        val cut = to.cutAt
        val lock = when {
            notCalling && cut != null -> cutTitle(title, cut)
            notCalling -> OwnCalls.lockHeadline(title, headsign, legToShort)
            else -> TrainRules.lockHeadline(title, headsign, to.short, stayOnTo)
        }
        val dock = if (notCalling) lock else RideBar.title(if (known) title else null, to.short)
        val kicker = when {
            !known -> null
            how == "hand" -> "You picked"
            choosing > 1 -> checking(if (isTrain) "train" else "bus")
            else -> "You’re on"
        }
        return Titles(lock, dock, kicker)
    }

    /** SPEC 4.3 rule 10 and `Fmt.distance`: "850 m", "18.4 km", "120 km", from whole metres. */
    fun distanceText(metres: Long): String {
        val m = maxOf(0L, metres)
        if (m < 1000) return "${Num.round(m / 10.0) * 10} m"
        if (m < 100_000) {
            val tenths = Num.round(m / 100.0)
            return "${tenths / 10}.${tenths % 10} km"
        }
        return "${Num.round(m / 1000.0)} km"
    }

    /** The scheduled arrival the Trust counts from: an arrival before a departure, then the newest asOf, then input order. */
    fun scheduledInput(used: List<TimeIn>): TimeIn? {
        var best: TimeIn? = null
        for (x in used) {
            if (x.scheduled == null || x.source == Feed.PLAN || x.origin == Origin.PLANNED) continue
            val b = best
            if (b == null) { best = x; continue }
            if (x.kind == TimeKind.ARR && b.kind != TimeKind.ARR) { best = x; continue }
            if (x.kind != b.kind) continue
            if ((x.asOf ?: 0.0) > (b.asOf ?: 0.0)) best = x
        }
        return best
    }

    private fun fin(x: Double?): Double? = x?.takeIf { it.isFinite() }

    /** S1u: a vehicle confirmed by its own GPS or bound live data (SPEC 6 S1u, U3); never its times, a hand pick or location. */
    val CONFIRMED = setOf("gps", "live")

    /**
     * Rule 13 (S1u, U3), conditions 1-4 on one snapshot: the way-on stop's call index when the core adopts it, else null.
     * While riding, on a known vehicle confirmed (`how` gps or live) with no other candidate weighed, whose own target
     * (rule 4) says it doesn't call at the leg's stop (no off-plan pick), a way on of its own calls after the board call.
     * (S2a carry-over) Both on the calls an NS "ends early" notice leaves (rule 2's cut, as the frame's target): a leg's
     * stop past the cut is not called at, and a way on past the cut is not one (the train ends before it today).
     */
    fun wayOn(i: RideIn): Int? {
        val w = i.wayOn ?: return null
        if (i.phase != RidePhase.RIDING) return null
        val v = i.vehicle ?: return null
        if (v.how !in CONFIRMED || i.choosing > 1) return null
        val vKey = vehicleKey(i)
        val full = calls(i.calls, vKey) ?: return null
        val board = boardIndex(full, i.leg.from.point, i.boardIndex)
        val cut = cutIndex(full, i.cutAt, vKey, board)
        val own = if (cut >= 0) full.take(cut + 1) else full
        val to = target(own, i.leg.to, board, i.offPlan, if (cut >= 0) i.cutAt?.name else null)
        if (to.calls != Calls.NO || to.offPlan || w.owner != vKey) return null
        val p = w.point ?: return null
        return stopCall(p, w.name, trainCalls(own), board + 1).takeIf { it >= 0 }
    }

    /** S1u: the id of an adopted way on (its adoption and its notice): `ride.wayOn|<legNo+1>|<vehicleKey>|<stopKey>`. */
    fun wayOnId(legNo: Int, vehicleKey: String, stopKey: String): String = "ride.wayOn|${legNo + 1}|$vehicleKey|$stopKey"

    /** S1u: the notice once the wake target moved: "Your stop changed to 's-Hertogenbosch; the alarm moved". */
    fun wayOnTitle(short: String): String = "Your stop changed to $short; the alarm moved"

    /**
     * Rule 13 (S1u, U3) on a ride snapshot, after rules 1-12. First the notice: the first snapshot of the same leg and
     * vehicle whose leg ends at the adopted stop (the host moved the wake target there) says so, once; another leg or
     * vehicle drops it unsaid. Then the adoption (once per leg, vehicle and leg stop): `adoptWayOn` for the host's
     * existing way-on edit, and one `ride edit ·` line. The frame stays rule 1-12's: the target moves with the host's
     * snapshot, never before.
     */
    fun adopt(m: RideMemory, once: MutableSet<String>, i: RideIn): List<Effect> {
        val out = mutableListOf<Effect>()
        val vKey = vehicleKey(i)
        m.adopted?.let { a ->
            if (i.legNo != a.legNo || vKey != a.vehicleKey) m.adopted = null
            else if (i.leg.to.key == a.stopKey) {
                m.adopted = null
                val id = wayOnId(a.legNo, a.vehicleKey, a.stopKey)
                if (once.add("notice|$id")) out += Effect.Notice(id, "wayOn", wayOnTitle(a.short), OwnCalls.words(a.isTrain, a.from))
            }
        }
        val j = wayOn(i) ?: return out
        if (!once.add("wayOn|${i.legNo}|$vKey|${i.leg.to.key}")) return out
        val w = i.wayOn!!
        val v = i.vehicle!!
        out += Effect.AdoptWayOn(wayOnId(i.legNo, vKey, w.key), i.legNo, vKey, w.key, w.name, j)
        out += Effect.Log(LogKind.RIDE, Log.wayOn(w.short, Log.label(v.line, vKey), i.leg.to.short))
        m.adopted = Adopted(i.legNo, vKey, w.key, w.short, i.leg.to.short, v.kind == "train")
        return out
    }

    /** One result of the rules on a snapshot: the frame and the log lines. */
    data class Out(val frame: RideFrame?, val logs: List<String>)

    /**
     * The frame of `i` at `i.t` (rules 1-10, 12). `fresh`: the snapshot carries new input (a ride event), so a sample may
     * be added and `RideEta.Late` notes it; a clock tick only moves the time. Mutates `m` and `once`.
     */
    fun step(m: RideMemory, once: MutableSet<String>, i: RideIn, fresh: Boolean): Out {
        if (i.phase == RidePhase.IDLE || i.phase == RidePhase.ENDED) {
            m.frame = null
            m.used = emptyList()
            return Out(null, emptyList())
        }
        val t = i.t
        val logs = mutableListOf<String>()
        val leg = i.leg
        val v = i.vehicle
        val vKey = vehicleKey(i)
        val known = v != null
        val planned = isPlanned(i)
        val kind = v?.kind ?: leg.kind
        val isTrain = kind == "train"
        val line = v?.line ?: leg.line
        val label = Log.label(line, vKey)

        // rules 2-4 (S1c: the list cut after an NS "ends early" call)
        val full = calls(i.calls, vKey)
        val c = i.calls
        if (c != null && c.owner != vKey && once.add("inv02calls|$vKey|${c.owner}")) logs += Log.inv02("calls", c.owner, vKey)
        val board = full?.let { boardIndex(it, leg.from.point, i.boardIndex) } ?: (i.boardIndex ?: 0)
        val cut = cutIndex(full, i.cutAt, vKey, board)
        val own = if (cut >= 0) full!!.take(cut + 1) else full
        val to = target(own, leg.to, board, i.offPlan, if (cut >= 0) i.cutAt!!.name else null)
        val key = trustKey(i.legNo, vKey, to.key)
        if (m.key != key) {
            m.key = key
            m.trust = RideEta.Trust()
            m.late = RideEta.Late()
            m.samples.clear()
            m.cross.clear()
            m.over = null
            m.reading = null
            m.shown = null
        }

        // rule 5
        val clean = i.times.map(Time::finite)
        val bound = bind(clean, vKey, leg.plannedTripId, known, planned, to, leg.to.key)
        for ((idx, why) in bound.dropped) {
            val owner = clean[idx].owner
            if (once.add("inv02|$key|$why|$owner")) logs += Log.inv02(why, owner, vKey)
        }
        val used = bound.used.map { clean[it] }
        val notCalling = to.calls == Calls.NO

        // rule 10 (S4, INV-20): the distance left is road metres only (the vehicle's own road); a reading implausible
        // against the last sample kept is dropped (logged once per key), never noted by Late; the stops passed.
        // S4 fix: every reading is timed by its fix (t - fixAge), so a snapshot of an old fix is no new reading at t
        val roadOk = i.roadOwner == null || i.roadOwner == vKey
        val along = if (roadOk) fin(i.alongM) else null
        val straight = fin(i.straightM)
        val es = i.etaStops
        val stops = if (es != null && es.owner == vKey) es.list else emptyList()
        val tf = Along.fixTime(i.fixAge, t)
        if (fresh && along != null) {
            val prev = m.samples.lastOrNull()
            val bad = prev?.let { Along.implausible(it.t, it.remaining, tf, along, isTrain) }
            if (bad != null) {
                if (once.add("guard|INV-20|$key")) logs += Log.guard("INV-20", label, bad, "dropped")
            } else {
                if (prev == null || tf - prev.t >= SAMPLE_EVERY) m.samples += RideEta.Sample(tf, along)
                if (stops.isNotEmpty() && m.late.note(RideEta.Sample(tf, along), stops)) m.late.passed?.let { lp ->
                    m.cross += lp
                    while (m.cross.size > 2) m.cross.removeAt(0)
                }
            }
            m.samples.removeAll { t - it.t > RideEta.SPEED_WINDOW + 60 }
        }

        // rule 6 (S4: `beatenAt` the live time beaten by the stops passed, INV-21)
        var beatenAt: Long? = null
        val arrival: TimeView? = when {
            notCalling -> null
            !known -> {
                val pa = fin(leg.plannedArr)
                val plan = pa?.let { TimeIn(leg.plannedTripId, null, leg.to.key, it, it, TimeKind.ARR, Feed.PLAN, null, Origin.PLANNED) }
                Time.view(t, isTrain, used + listOfNotNull(plan))
            }
            else -> trusted(m, i, t, used, planned, along, isTrain, along, stops).let { beatenAt = it.second; it.first }
        }
        m.used = if (arrival != null) used else emptyList()

        // rules 8-10
        val title = v?.title ?: plannedTitle(leg.line, leg.kind)
        val headsign = v?.headsign ?: leg.headsign
        val how = v?.how ?: "none"
        val titles = titles(title, known, headsign, how, to, leg.to.short, i.stayOnTo, i.choosing, isTrain)
        // S4 km to go (ride-14, F3): from a fix acc ≤ 100 and age ≤ 60 (unknown counts as good); road metres, else the
        // straight line (labelled); a spike, or straight while road was shown in the last 60 s, is not shown. S4 fix: the
        // last shown holds until a newer good reading replaces it (ride-14 "not updated": the ride GPS sends no fix while
        // the vehicle stands, never hidden); readings timed by their fix
        if (fresh) {
            val acc = fin(i.fixAcc)
            val age = fin(i.fixAge)
            val good = (acc == null || acc <= Along.FIX_ACC) && (age == null || age <= Along.FIX_AGE)
            val x = along ?: straight
            if (good && x != null) {
                val r = Reading(tf, x, if (along != null) "road" else "straight")
                val ok = Along.metresOk(m.reading, m.shown, r, isTrain)
                m.reading = r
                if (ok) m.shown = r.copy(x = Num.round(x).toDouble())
            }
        }
        val sh = m.shown
        val metres = if (!notCalling && sh != null) Num.round(sh.x) else null
        // S4 rows and the next stop by where the vehicle is (4.10); without its own calls, the host's (S1b rule 9)
        val al = Along.rows(m.along, i, vKey, own, board, to, arrival, t)
        val nextStop = when {
            al != null -> Along.nextOf(al.first)
            notCalling -> null
            else -> i.nextStop?.takeIf { it.owner == vKey }?.let { NextStopFrame(it.name, fin(it.at)?.let(Num::round)) }
        }
        val frame = RideFrame(
            key = key,
            legNo = i.legNo + 1,
            legCount = i.legCount,
            phase = i.phase,
            tz = i.tz,
            known = known,
            planned = planned,
            boardIndex = if (full != null) board else null,
            vehicle = VehicleFrame(vKey, line, kind, headsign, title, how, v?.source),
            to = to,
            arrival = arrival,
            metres = metres,
            distanceText = metres?.let(::distanceText),
            progress = progress(i, along, arrival, t),
            nextStop = nextStop,
            lockTitle = titles.lockTitle,
            dockTitle = titles.dockTitle,
            kicker = titles.kicker,
            words = when {
                notCalling && to.cutAt != null -> cutWords(isTrain, to.cutAt)
                notCalling -> OwnCalls.words(isTrain, leg.to.short)
                beatenAt != null && arrival != null -> Along.beatenWords(beatenAt, i.tz)
                else -> null
            },
            showChange = !notCalling && i.legNo + 1 < i.legCount,
            stops = al?.first,
            along = al?.second,
            metresBy = if (metres != null) sh?.by else null,
            fromBoardM = fin(i.fromBoardM)?.let(Num::round),
        )
        m.frame = frame

        // rule 12
        if (notCalling && once.add("inv03|$key")) logs += Log.inv03(label, leg.to.short)
        truth(m, i, frame, key, label)?.let { logs += it }
        return Out(frame, logs)
    }

    /**
     * Rule 6, a vehicle known: the frame's own `RideEta.Trust` over the bound inputs. Live is the view's live input;
     * scheduled the bound non-plan input with a scheduled time (else, with no live value on the planned ride, the plan);
     * late the stops passed late (60 s or more), else the delay a lastLive input lends (shown as lastLive).
     */
    private fun trusted(m: RideMemory, i: RideIn, t: Double, used: List<TimeIn>, planned: Boolean, remaining: Double?, isTrain: Boolean,
                        along: Double?, stops: List<RideEta.Stop>): Pair<TimeView?, Long?> {
        val w = Time.winner(t, isTrain, used)
        val liveIn0 = w?.takeIf { it.first == Source.LIVE }?.second
        val lastIn = w?.takeIf { it.first == Source.LAST_LIVE }?.second
        val sIn = scheduledInput(used)
        var sched = sIn?.scheduled
        var schedFeed = sIn?.source
        val pa = fin(i.leg.plannedArr)
        if (sched == null && liveIn0?.at == null && planned && pa != null) { sched = pa; schedFeed = Feed.PLAN }
        var lateness = if (along != null && stops.isNotEmpty()) m.late.lateness(stops, t) else null
        // S4 (live-1, INV-21): the last two stops passed at least 120 s later than the live says: the live is beaten
        // until a newer live agrees with the lateness now within 60 s
        var liveIn = liveIn0
        var hit: TimeIn? = null
        val s0 = sched
        if (liveIn != null && s0 != null) {
            val delay = liveIn.at!! - s0
            val cond = m.cross.size >= 2 && minOf(m.cross[m.cross.size - 2], m.cross.last()) >= delay + Along.LATE_OVER
            val nowL = lateness ?: m.cross.lastOrNull()
            val asOf = liveIn.asOf!!
            val ov = m.over
            if (cond) {
                m.over = if (ov == null) asOf else maxOf(ov, asOf)
                hit = liveIn
            } else if (ov != null) {
                if (asOf > ov && nowL != null && abs(delay - nowL) <= Along.LIVE_AGREE) m.over = null else hit = liveIn
            }
            if (hit != null) { liveIn = null; lateness = nowL }
        }
        val live = liveIn?.at
        val observed = lateness != null && lateness >= RideEta.LATE_FROM
        val lentDelay = lastIn?.let { x -> (x.scheduled ?: sched)?.let { x.at!! - it } }
        var fromLent = !observed && lentDelay != null
        var late = if (observed) lateness else lentDelay ?: lateness
        if (hit != null) { late = lateness; fromLent = false }
        val bat = hit?.at?.let(Num::round)
        val speed = RideEta.speed(m.samples, t) ?: fin(i.speed)
        val pick = m.trust.update(t, live, sched, late, remaining, speed, maxOf(0, i.stopsLeft ?: 0), isTrain) ?: return null to null
        val at = Num.round(pick.eta)
        val s = sched?.let(Num::round)
        val d = s?.let { Time.delayMin(at.toDouble(), it.toDouble()) }
        return when (pick.source) {
            RideEta.Source.LIVE -> {
                val x = liveIn!!
                TimeView(at, s, Source.LIVE, x.source, Num.round(x.asOf!!), Num.round(t - x.asOf), true, false, d, Time.label(Source.LIVE, d)) to null
            }
            RideEta.Source.LATE -> if (fromLent) {
                val x = lastIn!!
                val stamp = x.asOf ?: x.fetchedAt
                TimeView(at, s, Source.LAST_LIVE, x.source, x.asOf?.let(Num::round), stamp?.let { Num.round(t - it) }, false, true, d,
                    Time.label(Source.LAST_LIVE, d)) to bat
            } else TimeView(at, s, Source.LATE, null, null, null, false, false, d, Time.label(Source.LATE, d)) to bat
            RideEta.Source.TIMETABLE -> {
                val src = if (schedFeed == Feed.PLAN) Source.PLAN else Source.TIMETABLE
                TimeView(at, s, src, schedFeed, null, null, false, false, 0, Time.label(src, 0)) to bat
            }
            RideEta.Source.PHYSICS -> TimeView(at, s, Source.PHYSICS, null, null, null, false, false, d, "") to bat
        }
    }

    /**
     * Rule 10 (ride-13): by the vehicle's own road when its length is known; else by the straight line from where the leg
     * started; else by the clock between the leg's departure and the arrival. Three decimals.
     */
    fun progress(i: RideIn, along: Double?, arrival: TimeView?, t: Double): Double? {
        val p = RideEta.progress(along, fin(i.roadM)) ?: run {
            val s = fin(i.straightM)
            val s0 = fin(i.startStraightM)
            val dep = fin(i.leg.plannedDep)
            when {
                s != null && s0 != null && s0 > 0 -> (1 - s / s0).coerceIn(0.0, 1.0)
                arrival != null && dep != null && arrival.at - dep > 0 -> ((t - dep) / (arrival.at - dep)).coerceIn(0.0, 1.0)
                else -> null
            }
        }
        return p?.let { Num.round(it * 1000) / 1000.0 }
    }

    /**
     * Rule 12: `ride truth ·` when the frame's arrival differs 60 s or more from the legacy one (or one of them is
     * missing), or its source changes; at most once a minute per key.
     */
    private fun truth(m: RideMemory, i: RideIn, f: RideFrame, key: String, label: String): String? {
        val a = f.arrival
        val source = a?.source?.key ?: "none"
        val was = fin(i.legacyArrival)
        val differs = (a != null && was != null && abs(a.at - was) >= 60) || ((a == null) != (was == null))
        val seen = m.truthSource[key]
        val changed = seen != null && seen != source
        if (seen == null) m.truthSource[key] = source
        if (!differs && !changed) return null
        val last = m.truthAt[key]
        if (last != null && i.t - last < 60) return null
        m.truthAt[key] = i.t
        m.truthSource[key] = source
        return Log.truth(f, label, was)
    }
}
