package nl.haltewekker.ride

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.Ride

/** How the ride knows which bus or train you're on. */
@Serializable
enum class VehicleSource { NONE, BY_HAND, BY_GPS, BY_TIMES }

/** A running ride (iOS `TripManager`'s published state), saved so it survives the process being restarted. */
@Serializable
data class RideState(
    val trip: DoorTrip,
    val destination: String,
    val index: Int = 0,
    val phase: Phase = Phase.SLEEPING,
    val startedAt: Double,
    val legStart: Double,
    val wakeKm: List<Double>,
    val vehicleTripId: String? = null,
    val vehicleLine: String? = null,
    val vehicleSource: VehicleSource = VehicleSource.NONE,
    /** (travel S1c, match-12) The vehicle's own kind: a train or not; null: not known (the leg's). Written by `setVehicle` only. */
    val vehicleIsTrain: Boolean? = null,
    /**
     * (travel S1u, U3) The vehicle whose own GPS fitted you when the ride took it (the matcher's evidence: a look that
     * passed it by its own position, not by its times or its route alone); null: none. It counts only while it is
     * [vehicleTripId]. `BY_GPS` alone says less: it is also written for a find by its times while you move.
     */
    val vehicleOwnGps: String? = null,
    val distance: Double? = null,
    val accuracy: Double? = null,
    val speed: Double? = null,
    val eta: Double? = null,
    val lastFixAt: Double? = null,
    val quiet: Boolean = false,
    val roughGPS: Boolean = false,
    /** (0.10.9, iOS 0.42.12) The rough tier of a long ride (network location), and of a wait at a change. */
    val reducedGPS: Boolean = false,
    val changeLowGPS: Boolean = false,
    val note: String? = null,
    /** (A2) Started by itself, on leaving a home stop or School. */
    val auto: Boolean = false,
    /** (A3) The last fix (5 decimals), for friends you show your trips to. */
    val lastLat: Double? = null,
    val lastLon: Double? = null,
    /** (A4) The leg the ride started at (0: from the start, so a finished trip counts on the leaderboard). */
    val firstLeg: Int? = null,
    /** (A6, iOS 0.33) Rung by time: the minutes it rang at (the alarm says "in about 3 min"). */
    val ringMinutes: Int? = null,
    /** (A6, iOS 0.34) No good GPS for a while: the place goes on along the vehicle's route. */
    val reckoning: Boolean = false,
    /** (A6, iOS 0.35) where you were when it started (if known) and when that fix was, for the leaderboard's start. */
    val startLat: Double? = null,
    val startLon: Double? = null,
    val startFixAt: Double? = null,
    /** (A6, iOS 0.35) the ride that was latest at your stop so far, and by how many minutes. */
    val lateLine: String? = null,
    val lateMins: Double? = null,
    /** (A6, iOS 0.36) the trains' minutes late at their stops, and the train part's planned and actual end (money back). */
    val trainLates: List<Double> = emptyList(),
    val trainEndPlanned: Double? = null,
    val trainEndActual: Double? = null,
    /** (A6, iOS 0.34) when you got off at a change (for the change time you need), and the vehicle you got off. */
    val changeArrived: Double? = null,
    val changeFromVehicle: String? = null,
    /** (A7) choosing between these ("Bus 305", "IC to Breda"): the ride screen says it's checking. */
    val choosing: List<String> = emptyList(),
    /** (A7, iOS 0.34 / 0.38) the one-time "305 or 306?" card: its two ids and buttons. */
    val ask: AskCard? = null,
    /** (A7, iOS 0.39.1) "You’re on the 154 to Schijndel, not your 306", once a ride; and "That’s the 154 — not yours". */
    val wrongBus: RideAlert? = null,
    val wrongBusTold: Boolean = false,
    val otherAtStop: RideAlert? = null,
    /** (A7) when it rang (the one repeat 30 s later), and whether that went. */
    val rangAt: Double? = null,
    val againSent: Boolean = false,
    /** (A8) this leg's ring was noted for the adaptive wake-up. */
    val wakeNoted: Boolean = false,
    /** (A8, iOS 0.39) the quiet "Get ready" went for this leg; no network: going by the saved stops and times. */
    val readyTold: Boolean = false,
    val offline: Boolean = false,
    /** (A8, iOS 0.39) the next stop (not yours), the delay at your stop and the change line, for the lock screen. */
    val nextStop: String? = null,
    val delayMin: Int? = null,
    val changeLine: String? = null,
    val changeMiss: String? = null,
    val changeSwitch: String? = null,
    /** (0.10.1) "Platform 7 now (was 5): your 08:02 Intercity" after a platform change, or a cancelled train. */
    val platformNote: String? = null,
    /** (0.9.1, iOS 0.42.3 `ShortLeg`) awake without the alarm (a short leg, or one started inside its wake distance), and
     *  how far from its stop this leg started (its first good fix). */
    val quietLeg: Boolean = false,
    val legStartMetres: Double? = null,
    /** (0.10.7, iOS 0.42.9) where the vehicle you're on really goes (the headline), and this leg staying on it past a
     *  planned change ("Stay on to Eindhoven"); a faster way from a later stop of it, offered. */
    val headsign: String? = null,
    val stayOnTo: String? = null,
    val better: BetterCard? = null,
    /** (0.21.30, iOS 0.54.28 `OwnCalls`) the one you're on doesn't stop at this leg's stop ("This train doesn't stop at
     *  Eindhoven"): the screen goes by its own calls; the way on from them is being looked for, or none was found yet. */
    val offWords: String? = null,
    val offLooking: Boolean = false,
    val offNone: Boolean = false,
    /** (0.10.6) which side you get out at this leg's stop ("Exit on the left · platform 4", `DoorSide`), and what was
     *  asked for it (the station, platform and stop before: asked again only when that changes). */
    val doorSide: String? = null,
    val doorKey: String? = null,
    /** (0.10.25, iOS 0.43.4) "Out loud this ride": without headphones the alarm rings out loud on this ride only (never a
     *  setting; it ends with the ride). Headphones in right now (followed as they come and go). */
    val loudThisRide: Boolean = false,
    val headphonesIn: Boolean = false,
    /** (0.13.1, iOS 0.46.1 `ChangeChoices`) at a change onto a bus: every bus of the station's stop letters that gets to
     *  the next stop, earliest there first; and one clearly sooner than the planned one, offered quietly. */
    val changeChoices: List<ChangeChoices.Option> = emptyList(),
    val changeFaster: FasterCard? = null,
    /** (travel S4, carried over from S3b change-22) Legs a Switch or Faster rewrote ("k|tripId", `RideTick.switchedKey`):
     *  their change's outcome is "took another". Kept with the ride, so a restart of the service doesn't lose it. */
    val switchedLegs: List<String> = emptyList(),
    /** (0.19.9, iOS 0.52.5 `RideStops`) "Bolkenplein isn't on the 158 · nearest: Veghel, Noord"; and the stop you had
     *  before you tapped another one (its name, for "Your stop: … · Undo"). */
    val exitNote: String? = null,
    val stopUndo: String? = null,
    /** (0.21.23, iOS 0.54.21 `RideEta`) the time at your stop shown when the prediction is clearly impossible by the
     *  distance left (null: the prediction), and how far along this leg by its road (0…1). */
    val shownEta: Double? = null,
    val routeProgress: Double? = null,
    /** (0.21.27, iOS 0.54.25 `RideEta.Trust`) where `shownEta` comes from ("live", "late", "timetable", "physics"; null: not
     *  riding), the minutes late to say (only from live data or the stops it passed late) and the timetable's time there. */
    val etaSource: String? = null,
    val etaDelay: Int? = null,
    val etaSched: Double? = null,
    /** (0.21.23, iOS 0.54.21 `ArrivalAlert`) the wake-up's level ("none", "inApp", "notify", "full"), since when gentle,
     *  from how far; the stops a wake-up was acknowledged for on this trip (nothing rings again for them). */
    val alertLevel: String = "none",
    val alertSince: Double? = null,
    val alertStartMetres: Double? = null,
    val ackedStops: List<String> = emptyList(),
    /**
     * (travel S5, SPEC 3.8) The travel core's Memo while a ride runs (`TravelMemo` JSON): the docked trip's key and
     * snapshot, the itinerary's version, the notices told, the guard lines logged. Written only by `TravelMemoStore` (from
     * the core's `memo` effect, through `TravelHost`) and read back for the `restore` event at launch. No alarm input.
     */
    val travelMemo: String? = null,
) {
    /** (0.21.23) The time at your stop as every screen shows it (ride screen, stop row, card, dock, notification, live link). */
    /** (0.21.28, iOS 0.54.26) One time for the leg on all of them (`RideEta.screen`), never the trip's own end. */
    val shownArrival: Double? get() = RideEta.screen(shownEta, legArrival, null, null).leg
    /** (0.21.28, iOS 0.54.26) The leg you're on (`RideTabs.onBoard`): followed by its own position; live (also by its
     *  times alone: a train by its timetable's way with NS's live time at your stop). */
    val legTracked: Boolean get() = vehicleTripId != null && vehicleSource != VehicleSource.NONE && vehicleSource != VehicleSource.BY_TIMES
    val legLive: Boolean get() = vehicleTripId != null && vehicleSource != VehicleSource.NONE &&
        RideTabs.onBoard(legTracked, etaSource == RideEta.Source.LIVE.raw).second
    /** (0.21.27, iOS 0.54.25) The minutes late the ride says ("+2"): by the order of trust while it runs, else the trip's own. */
    val shownDelay: Int? get() = if (etaSource != null) etaDelay else delayMin
    val alert: ArrivalAlert.Level get() = ArrivalAlert.Level.entries.firstOrNull { it.raw == alertLevel } ?: ArrivalAlert.Level.NONE
    /** (0.10.25, iOS 0.43.4) "No headphones: the alarm will only buzz": this leg's wake-up armed, and it would only vibrate. */
    fun buzzOnly(headphonesOnly: Boolean, outLoudLater: Boolean): Boolean =
        RingRule.buzzOnly(phase == Phase.SLEEPING && !quietLeg && leg != null, headphonesOnly, headphonesIn, loudThisRide, outLoudLater)

    val leg: Ride? get() = trip.rides.getOrNull(index)
    /**
     * "Intercity", "Sprinter", "Bus 305": the vehicle you're on (else the planned one). (travel S1c, match-12) By the
     * vehicle's own kind (`isTrainNow`), not the leg's: a train found on a bus leg is a train, a bus on a train leg a bus.
     */
    val vehicleTitle: String? get() {
        val l = leg ?: return null
        val line = vehicleLine ?: l.line
        return if (isTrainNow) (when (line) { "IC" -> "Intercity"; "SPR" -> "Sprinter"; else -> line }) else "Bus $line"
    }
    /** (travel S1c, match-12) The one you're on is a train: by its own kind once known, else the leg's. */
    val isTrainNow: Boolean get() = vehicleIsTrain.takeIf { vehicleTripId != null } ?: (leg?.isTrain ?: false)
    /** Where the vehicle goes: its own trip's headsign, else the planned ride's when it's that one. */
    private val sign: String get() = headsign ?: leg?.let { l -> l.headsign.takeIf { vehicleTripId == null || vehicleTripId == l.tripId } }.orEmpty()
    /** (iOS 0.42.9 `TrainRules.headline`) "Intercity to Zwolle" / "Get off at Tilburg"; "Stay on to Eindhoven". */
    val headline: Pair<String, String?>? get() {
        val l = leg ?: return null
        val v = vehicleTitle ?: return null
        return nl.haltewekker.match.TrainRules.headline(v, sign, l.toStop, stayOnTo)
    }
    // (travel S1b) the one-line title for the notification moved to the core (`TCRide` rule 8, `frame.ride.lockTitle`)
    val wakeMetres: Double get() = (wakeKm.getOrNull(index) ?: WakeRules.BUS_KM) * 1000
    val finished: Boolean get() = phase == Phase.FINISHED
    /** When this leg gets you to your stop: live once it's known, else the plan's. */
    val legArrival: Double? get() = eta ?: leg?.arrival
}

/** (0.13.1, iOS 0.46.1) "Faster: 158 at 19:00 from stop D, home 19:24", with how much sooner and the walk. */
@Serializable
data class FasterCard(val option: ChangeChoices.Option, val sooner: Int, val text: String, val detail: String)

/** (0.10.7, iOS 0.42.9 `BetterOffer`) getting off at `stop` (the vehicle there at `reachesAt`), then `trip` from there. */
@Serializable
data class BetterCard(val stop: String, val lat: Double, val lon: Double, val reachesAt: Double, val trip: DoorTrip, val text: String, val log: String,
    /** (0.21.30) off the plan: another one than planned, or one that doesn't stop at your stop ("Get off at …"). */
    val offPlan: Boolean = false,
    /** (travel S1u) the trip whose own calls the way on was planned from (the core adopts only its own vehicle's, U3). */
    val owner: String? = null)

@Serializable
data class AskCard(val title: String, val body: String, val ids: List<String>, val answers: List<String>, val lines: List<String>, val train: Boolean)

@Serializable
data class RideAlert(val title: String, val body: String, val tripId: String)

/** The ride as state the screens and the notification follow (one per process). */
object RideStore {
    private const val KEY = "ride.v1"
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val _state = MutableStateFlow<RideState?>(null)
    /** (0.21.23) The app is in front (MainActivity started): the wake-up is the card in the app, not the alarm. */
    @Volatile var appInFront: Boolean = false
    val state: StateFlow<RideState?> = _state
    private var loaded = false

    fun load(context: Context) {
        if (loaded) return
        loaded = true
        val s = context.getSharedPreferences("haltewekker", Context.MODE_PRIVATE).getString(KEY, null) ?: return
        _state.value = try { json.decodeFromString<RideState>(s) } catch (_: Exception) { null }
    }

    fun set(context: Context, s: RideState?) {
        val old = _state.value
        _state.value = s
        // (iOS 0.42.6) the school alarm hears a ride start and end (read only): no wake-up when you're already going
        if ((old == null) != (s == null) || (s?.finished == true && old?.finished != true)) nl.haltewekker.school.SchoolAlarm.rideChanged(context, old, s)
        context.getSharedPreferences("haltewekker", Context.MODE_PRIVATE).edit().apply {
            if (s == null) remove(KEY) else putString(KEY, json.encodeToString(s))
        }.apply()
    }

    fun update(context: Context, f: (RideState) -> RideState) { _state.value?.let { set(context, f(it)) } }
}
