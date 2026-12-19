import ActivityKit
import AVFoundation
import CoreLocation
import Foundation
import LocalAuthentication
import UIKit
import UserNotifications

/// The bus or train you're on, once it's recognised.
struct Vehicle: Equatable {
    let tripId: String
    let line: String
    let isTrain: Bool
    var title: String { isTrain ? (line == "IC" ? "Intercity" : line == "SPR" ? "Sprinter" : line) : "Bus \(line)" }
}

/// A bus or train that fits where you've been: `meters` from where its times put it; `cost`, how well it fits by itself
/// (classic matching: those metres; the matcher: the seconds you are off its times), for the one-look and "about as
/// well" thresholds; `score` to rank by (the matcher: the planned one 45 s less; classic: the metres).
struct Match: Equatable {
    let vehicle: Vehicle
    let meters: Double
    let score: Double
    let cost: Double
    /// (travel S2a, match-15) Judged by its own GPS in this look (`Evidence.gps`, or a rough look's `MovingWith` fit).
    var byGPS: Bool = false
    /// (travel S2a, match-15) That fix's age in this look's own judgement (never the last shared look's), as `WaitStart`
    /// takes it (an NS train's too, as before); nil: judged by its times.
    var gpsAge: TimeInterval? = nil
    /// (travel S2a, live-14) Its position has no age of its own (NS's trains are stamped when fetched): the start gate
    /// gets no GPS age for it (`GatePick.gateAge`), so it is never E3 there; `WaitStart` keeps `gpsAge`.
    var noOwnAge: Bool = false
    /// Its times are live ones (the judgement's `realTime`).
    var live: Bool = false
}

/// Runs a trip: follows GPS (also with the phone locked), rings before each stop with an announcement,
/// recognises the vehicle you're on, keeps the arrival time up to date and drives the Live Activity.
/// With "Start trips by itself" on, it watches your stations and starts a trip when you leave on a bus or train.
@MainActor
final class TripManager: NSObject, ObservableObject, CLLocationManagerDelegate, UNUserNotificationCenterDelegate {
    enum Phase: Equatable { case idle, sleeping, awake, alarm(approach: Bool), transfer, finished }

    /// A direction you picked yourself sticks for 3 hours, then it follows the clock again.
    @Published private(set) var direction: Direction = TripManager.savedDirection()
    @Published var toast: String?
    @Published private(set) var phase: Phase = .idle {
        didSet {
            // the home screen's stills (some 25 MB decoded) aren't kept while a trip runs; back when it's over
            LiveStore.rideOn = phase != .idle     // (the home's own on-board look waits while a trip runs)
            if phase != oldValue { syncBackup() }  // (0.43.4) the backup by the arrival: only while the wake-up is armed
            if phase != oldValue { sendTravel() }  // (travel S1b) every phase change: the ride's frame follows
            if oldValue == .idle, phase != .idle { StillCache.shared.purge() }
            else if oldValue != .idle, phase == .idle, UIApplication.shared.applicationState != .background { StillCache.shared.warm() }
        }
    }
    @Published private(set) var route: RoutePlan? { didSet { if route != oldValue { watchTrains() } } }
    @Published private(set) var legs: [Leg] = []
    @Published private(set) var index = 0
    @Published private(set) var distance: Double?
    @Published private(set) var accuracy: Double?
    @Published private(set) var arrival: Date?
    @Published private(set) var next: Ride?
    @Published private(set) var vehicle: Vehicle? {
        didSet {
            if oldValue?.tripId != vehicle?.tripId { wakeLive = nil; wakeRoute = []; etaTripReset() }   // (another one's times aren't this one's)
            if oldValue?.tripId != vehicle?.tripId { alongTrip = nil; alongFix = nil }   // (travel S4 review) nor its road
            if oldValue?.tripId != vehicle?.tripId { foundSince = vehicle.map { (tripId: $0.tripId, at: Date()) } }   // (travel S8a)
            sendTravel()                                  // (travel S1b) the ride's frame follows the vehicle
            // (0.36) at a change, the next leg found the one you got off: still on board, no "Did you check out?"
            if let p = checkOutPending, let v = vehicle, v.tripId == p.gotOff, oldValue?.tripId != v.tripId { checkOutLook(speed: nil, sameVehicle: true) }
        }
    }
    @Published private(set) var legArrival: Date? { didSet { if legArrival != oldValue { syncBackup() } } }
    @Published private(set) var legFrom: Date?          // when this bus or train left (or should have)
    // when it reaches your stop: live, or from the timetable (0.43.4: the backup by the arrival moves with it)
    @Published private(set) var legTo: Date? { didSet { if legTo != oldValue { syncBackup() } } }
    /// (0.54.21) The time at your stop the screens show: the prediction (`legArrival`/`legTo`), or later when the distance
    /// left makes it clearly impossible (`RideEta`). Only what's shown: the alarm, the backup and GPS keep their own.
    /// (8 December: the backup "3 min after the arrival" rang by the stale 10:09 at 10:12, 2.9 km out: it goes by this.)
    @Published private(set) var rideEta: Date? { didSet { if rideEta != oldValue { syncBackup() } } }
    /// (0.54.21) How far along this leg you are by the distance along its road (0…1); nil: not known.
    @Published private(set) var routeProgress: Double?
    /// The time at your stop as every screen shows it: the ride screen, its stop row and card, the dock, the lock
    /// screen and Dynamic Island, the live link.
    /// (0.54.26) One time for the leg on all of them (`RideEta.screen`): never the trip's own end (9 December, the IC to
    /// Breda: "10:17" over the hero and your stop, "3 min to change" by 10:10 under it).
    var shownArrival: Date? {
        let s: RideEta.Screen = RideEta.screen(trusted: rideEta?.timeIntervalSince1970, legArrival: legArrival?.timeIntervalSince1970,
                                               legTo: legTo?.timeIntervalSince1970, tripArrival: arrival?.timeIntervalSince1970)
        return s.leg.map { Date(timeIntervalSince1970: $0) }
    }
    /// (0.54.26) The leg you're on (`RideTabs.onBoard`): followed by its own live position, and live (its time at your
    /// stop is live too while it goes by its timetable's way: a train, 9 December "now · timetable" under NS's live times).
    var legTracked: Bool { vehicle != nil && !byTimetable }
    var legLive: Bool { vehicle != nil && RideTabs.onBoard(tracked: legTracked, liveTimes: etaPick?.source == .live).live }
    /// (0.54.25) Where that time comes from and the minutes late to say (`RideEta.Trust`); nil: not riding.
    @Published private(set) var etaPick: RideEta.Pick?
    private var etaTrust = RideEta.Trust()
    private var etaLate = RideEta.Late()
    private var etaSamples: [RideEta.Sample] = []
    private var etaKey: String = ""
    /// (0.54.25) This leg of its own trip: its stops along its road with their timetable times (`RideEta.Late`), the
    /// timetable's time at your stop, and your stop's id for OVapi's trip updates (`noteWakeTrip`).
    private var etaStops: [RideEta.Stop] = []
    private var etaSched: Date?
    /// (0.54.25) The timetable's time at your stop by the trip you're on (nil: not known).
    var etaScheduled: Date? { etaSched }
    private var etaStopId: String = ""
    private var etaTripLive = false
    /// (0.54.25) OVapi's trip update for your stop (no live time from Transitous), and when it was asked.
    private var ovLive: (arrival: Date, at: Date)?
    private var ovAskedAt: Date = .distantPast
    /// (travel S1b, SPEC 3.4) Who each value above belongs to, written beside it (never instead of it), for the travel
    /// core's one leg time: the trip of the answer `wakeLive`, `etaSched`, `etaStops` and `wakeRoute` came from, which
    /// of its stops is yours (where, and how many stops at that place came before it: a loop passes it twice) and
    /// whether that answer was the copy saved on the phone; OVapi's trip; the trip whose stops `vehicleAllStops` are;
    /// the route's version (+1 on each rewrite of it); the metres along the vehicle's road `reconcileEta` last had.
    private var wakeLiveOwner: String?
    private var wakeLiveStop: TravelSnap.Pass?
    private var wakeLiveSaved = false
    private var ovLiveOwner: String?
    /// (travel S8b, INV-35) The frame's copy of OVapi's time at your stop with the feed's own time
    /// (`TripUpdatesStore.fedArrivals`), and the trip it is for. `ovLive` (the alarm's, A0) holds the same value
    /// stamped when the ask came back, also for a feed kept through failed fetches.
    private var ovFed: (owner: String, fed: TripUpdatesStore.Fed)?
    private var vehicleStopsOwner: String?
    private var routeVersion = 0
    /// (travel S1c review) The NS cut seen for the leg's planned train, kept while the board no longer lists it.
    private var keptCut: TravelSnap.KeptCut?
    private var travelAlong: Double?
    /// (travel S4) The vehicle's own trip answer its calls' metres along its road come from (`LiveTrip.metres(ofStop:)`),
    /// with the trip it was asked for; and the vehicle's last GPS fix put on that road (once per fix).
    private var alongTrip: (owner: String, trip: LiveTrip)?
    private var alongFix: (owner: String, at: Date, metres: Double)?
    private func etaTripReset() { etaStops = []; etaSched = nil; etaStopId = ""; etaTripLive = false; ovLive = nil; ovAskedAt = .distantPast; ovLiveOwner = nil; ovFed = nil }
    // (0.54.21) the wake-up's alert level (`ArrivalAlert`): what it is now, since when gentle, from how far
    @Published private(set) var alertLevel: ArrivalAlert.Level = .none
    private var alertSince: Date?
    private var alertStartMetres: Double?
    private var alertApproach = true
    private var alertTask: Task<Void, Never>?
    private var ackedStops: Set<String> = []          // stops a wake-up was acknowledged for on this trip
    @Published private(set) var locationDenied = false
    @Published private(set) var autoStarted = false
    @Published var arrivedAt: String?

    @Published var busKm: Double = UserDefaults.standard.object(forKey: "busKm") as? Double ?? 2 { didSet { UserDefaults.standard.set(busKm, forKey: "busKm") } }
    @Published var trainKm: Double = UserDefaults.standard.object(forKey: "trainKm") as? Double ?? 5 { didSet { UserDefaults.standard.set(trainKm, forKey: "trainKm") } }
    /// 0.33: Settings › Trips & alarm › "Wake me … before my stop": by time (the default) or by distance.
    @Published var wake: WakeSettings = WakeSettings.load() { didSet { wake.save() } }
    @Published var ringAtStop: Bool = UserDefaults.standard.object(forKey: "ringAtStop") as? Bool ?? true { didSet { UserDefaults.standard.set(ringAtStop, forKey: "ringAtStop") } }
    @Published var announce: Bool = UserDefaults.standard.object(forKey: "announce") as? Bool ?? true { didSet { UserDefaults.standard.set(announce, forKey: "announce") } }
    @Published var movingStation: Bool = UserDefaults.standard.object(forKey: "movingStation") as? Bool ?? true { didSet { UserDefaults.standard.set(movingStation, forKey: "movingStation") } }
    @Published var autoStart: Bool = UserDefaults.standard.object(forKey: "autoStart") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoStart, forKey: "autoStart"); updateWatching() }
    }
    @Published var soundKind: AlarmSound.Kind { didSet { sound.kind = soundKind } }
    @Published var pauseMusic: Bool = UserDefaults.standard.bool(forKey: "pauseMusic") {
        didSet { UserDefaults.standard.set(pauseMusic, forKey: "pauseMusic"); sound.pauseMusic = pauseMusic }
    }
    /// Without headphones the alarm and the announcer only vibrate. In Settings.
    @Published var headphonesOnly: Bool = UserDefaults.standard.object(forKey: "headphonesOnly") as? Bool ?? true {
        didSet { UserDefaults.standard.set(headphonesOnly, forKey: "headphonesOnly"); sound.headphonesOnly = headphonesOnly }
    }
    /// (0.42.9) Settings › Trips & alarm › "Out loud if I don't stop it (after 1 min)": without headphones the alarm
    /// goes out loud after a minute. Off for everyone (it would wake the whole train); existing installs too, once.
    @Published var outLoudLater: Bool = TripManager.loadOutLoudLater() {
        didSet { UserDefaults.standard.set(outLoudLater, forKey: "outLoudLater"); sound.loudLaterOn = outLoudLater }
    }
    /// Off once for every install (`outLoudLaterSet`: the one-time switch-off done), then as you set it.
    nonisolated static func loadOutLoudLater() -> Bool {
        let d = UserDefaults.standard
        if !d.bool(forKey: "outLoudLaterSet") { d.set(false, forKey: "outLoudLater"); d.set(true, forKey: "outLoudLaterSet") }
        return d.bool(forKey: "outLoudLater")
    }
    /// If you're using your phone when it would ring, you're awake: one notification instead of the alarm.
    @Published var quietWhenInUse: Bool = UserDefaults.standard.object(forKey: "quietWhenInUse") as? Bool ?? true {
        didSet { UserDefaults.standard.set(quietWhenInUse, forKey: "quietWhenInUse") }
    }
    /// The backup alarm on every leg, even if GPS drops out or iOS stops the app. In Settings. (0.43.4) On by default:
    /// 3 minutes after the leg's arrival at your stop (`RingRule.backupAtArrival`, -1), moved with its live time; never
    /// set reads as that, so only a choice of Off (0) stays off; a number of minutes on the leg, as picked before.
    @Published var backupMinutes: Int = UserDefaults.standard.object(forKey: "backupMinutes") as? Int ?? RingRule.backupAtArrival {
        didSet { UserDefaults.standard.set(backupMinutes, forKey: "backupMinutes") }
    }
    /// (0.43.4) "Out loud this ride": without headphones the alarm rings out loud on this ride only (never stored; it
    /// ends with the trip). Off unless you tap it.
    @Published var loudThisRide = false {
        didSet { sound.loudThisRide = loudThisRide; if loudThisRide != oldValue { rideLog("ring · out loud this ride: \(loudThisRide ? "on" : "off")"); syncBackup(); pushActivity(force: true) } }
    }
    /// (0.43.4) Headphones (wired, USB, Bluetooth) in right now: kept up to date as they come and go.
    @Published private(set) var headphonesIn: Bool = AlarmSound.privateOutput()
    @Published var autoHome: Bool = UserDefaults.standard.object(forKey: "autoHome") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoHome, forKey: "autoHome"); updateWatching() }
    }
    /// Wake distance per stop, once you've picked one ("bus:ht" → 2.5).
    @Published private(set) var kmMem: [String: Double] = UserDefaults.standard.dictionary(forKey: "kmMem") as? [String: Double] ?? [:]
    @Published private(set) var backupAt: Date?
    @Published private(set) var lastScore: ScoreResult?
    // Before you're on board, and at a transfer: what leaves next for this leg.
    @Published private(set) var upcoming: [PanelTrip] = []
    @Published private(set) var upcomingAt: Date?
    @Published private(set) var upcomingError: String?
    @Published private(set) var upcomingBoard: [BoardDeparture] = []    // buses: the stop's board, with cancelled and departed ones
    /// When the next departures shown were the live answer, while they're the leg's saved answer (nil: live). Shown as
    /// "as of 08:12".
    @Published private(set) var upcomingAsOf: Date?
    /// The last next departures per leg, saved in `<Caches>/answers` and shown at once when that leg comes up again. A leg
    /// from where you were (an alarm for one stop) also keeps where that was: its list is used only within 300 m of it.
    struct SavedUpcoming: Codable {                                                                  // "upcoming|<leg key>"
        let upcoming: [PanelTrip]
        let board: [BoardDeparture]
        let lat: Double?
        let lon: Double?
    }
    // Once it knows which bus or train you're on.
    @Published private(set) var vehicleStops: [TripStop] = []
    @Published private(set) var matchMeters: Int?            // how far its live position was from yours
    @Published private(set) var pickedByHand = false
    @Published private(set) var byTimetable = false         // no live position matched: it took the planned one once you'd clearly left
    @Published private(set) var speed: Double?               // m/s, from GPS, for the screens: only when it's worth drawing again
    /// The GPS speed of the newest fix (m/s), for the trip's own decisions; `speed` follows it on screen.
    private(set) var currentSpeed: Double?
    @Published private(set) var startDistance: Double?       // how far you are from where this leg starts
    @Published private(set) var always = false
    /// A pretend ride (the demo): it moves along by itself, without your GPS.
    @Published private(set) var demo = false
    private var demoTask: Task<Void, Never>?
    private var guessDirection = true            // on launch (and back after a while): where you are decides the direction
    private var awaySince: Date?

    let sound = AlarmSound()
    let music = NowPlaying()
    private let location = CLLocationManager()
    private var activity: Activity<TripAttributes>?
    private var legStart = Date()
    private var forceArrival = false
    private var lastEta = Date.distantPast
    private var lastActivity = Date.distantPast
    private var lastActivityKey = ""
    private var lastActivitySay = ""                       // what the lock screen said you should do (title, awake, ringing, kicker)
    private var lastActivityLook = ""                      // (0.42.12) the distance and the bar it showed
    private var endedActivity: Activity<TripAttributes>?   // after the last stop: ended, still on the lock screen for a while
    private var samples: [CLLocation] = []
    private var detectTask: Task<Void, Never>?
    private var watchLeft: (place: Place, at: Date)?      // auto-start: which station you just left (while it looks)
    /// (power P3, 2.7) The look after leaving one of your stations runs (`PowerQuiet`).
    var lookingAfterLeaving: Bool { watchLeft != nil }
    /// (power P3, 2.9, `RideClock.near`) Near the leg's stop for the extras on the ride's clock: within the wake distance
    /// and 2 km, the last 5 minutes, or not known; anything but asleep on a leg (awake, ringing, at a change, arrived)
    /// counts as near, so nothing slows there.
    var rideClockNear: Bool {
        RideClock.near(metresToStop: distance ?? metresToLegStop, wakeMetres: gpsWakeMetres,
                       secondsToStop: (legArrival ?? legTo).map { $0.timeIntervalSinceNow }, awake: phase != .sleeping)
    }
    private var gpsApplied: GPSPolicy.Plan?               // what GPS was last set to (`applyGPS`)
    private var gpsAppliedAt: Date?                       // (travel S6a fix) when `gpsApplied` was set
    /// (travel S6a fix) The distance filter the GPS has run with since a fix taken at `fix` (nil: off, or its plan changed
    /// after that fix): no newer fix means you moved less than this since it (the dock machine's look, `DockLook.held`).
    /// Read only: the GPS stays `GPSPolicy`'s.
    func gpsFilter(since fix: Date) -> Double? {
        guard let p = gpsApplied, p.on, let at = gpsAppliedAt, fix >= at else { return nil }
        return p.filter
    }
    private var transferAnchor: TransferPolicy.Anchor?    // at a change: where you've stood, since when
    private var changeSince: Date?                        // at a change: when you got off
    private var changeFirst: TransferPolicy.Listed?       // …the first departure listed for the next leg after that (live)
    private var changePlanned: TransferPolicy.Listed?     // …the planned next one, at its live time while it's listed
    private var lastRegionRetry = Date.distantPast
    private var finishedAt: Date?                         // after the last stop: when you got there
    private var finishTask: Task<Void, Never>?
    private var tightTold: String?                        // the leg (and bus) it told you had a tight change after it
    private var maxDistance: Double?                      // furthest from the stop on this leg, for progress without times
    private var tripStart: Date?
    // (0.37.1) the alarm's one repeat after 30 s, for a paired Apple Watch: which ring it's for, and whether it went
    private var againTask: Task<Void, Never>?
    private var ringSerial = 0
    private var againSent = false
    private var startedAtLeg = 0
    private var backupTask: Task<Void, Never>?
    private var backupOnArrival = false                    // (0.43.4) this trip's backup goes by the leg's arrival
    private var backupHold = false                         // …not while a leg begins (the last one's times still there)
    // (0.57.0, Berlin) the time ring before a German stop (`RingRule.beforeStop`): on with the leg's backup, its time,
    // its timer and how its notification sounds
    private var beforeStopOn = false
    private var beforeStopAt: Date?
    private var beforeStopTask: Task<Void, Never>?
    private var beforeStopSoundSet: Bool?
    // (improve A3) the underground change's "Start next leg" notification: its per-leg look, and whether it was posted
    private var nudgeTask: Task<Void, Never>?
    private var nudgeTold = false
    private var lastWatchCheck = Date.distantPast
    private var upcomingKey = ""
    private var upcomingBusy = false
    private var lastVehicleRefresh = Date.distantPast
    private var lastIdleMatch = Date.distantPast
    // 0.20.7: less battery and data
    private var lastNetTick: Date?                         // a ride's network: what's due goes on one 30 s tick
    private var rideFarOn = false                          // the far GPS tier is on (`RideGPS`)
    private var backstopHit = false                        // …the region around this leg's stop was entered: the best
    private var backstopKey: String?                       // the leg the backstop region is up for
    private var farTask: Task<Void, Never>?                // while far: a look every minute (time can bring the stop near)
    private var lastEnd: (place: String, at: Date)?        // where a leg last ended (no station look right after)
    private var lastEndSpot: (spot: CLLocationCoordinate2D, at: Date)?     // and where that was (off the corridor, 0.24)
    private var tripStartSpot: CLLocationCoordinate2D?    // where you were when the trip started (its score), if that fix was fresh
    private var tripPlannedEnd: Date?                     // (0.35) the trip's scheduled arrival as it started (a replan keeps it)
    private var tripLate: (line: String, mins: Double)?   // (0.35) its latest ride at your stop so far
    /// (0.36) "Did you check out?" waiting to come (a minute after you got off), taken back if you're still on board.
    private struct CheckOutPending { let id: String; let at: Date; var speeds: [Double]; let gotOff: String?; let end: Bool }
    private var checkOutPending: CheckOutPending?
    /// (0.54.29) The vehicles of rides that ended (trip id → when) and when the last one ended: Go's watch doesn't start
    /// on one again by itself (`WaitStart.ended`), and counts your moving from then (`WaitStart.since`).
    private(set) var endedRides: [String: Date] = [:]
    private(set) var rideEndedAt: Date?
    private var leftAtChange: String?                     // (0.54.29) the one the leg before the change rode
    private var trainLate: [Double] = []                  // (0.36) this trip's trains' delays at your stops (money back from NS)
    private var claimTold: Date?                          // …the trip (by its start) it told you about
    private var activityLater: Task<Void, Never>?          // a Live Activity change held back for the 30 s
    private var gpsWhy: GPSReason?                         // why GPS is on, as the battery log has it
    private var sameOK: (tripId: String, looks: Int)?      // "still the same bus?" looks in a row that passed, for this one
    // 0.42.12 (`RideSaver`): the rough GPS of a long ride and of a wait at a change, and when a look last passed
    private var rideReducedOn = false
    private var changeLowOn = false
    private var sameOKAt: Date?
    private var reducedTrip: String?
    private var reducedFoundAt = Date.distantPast
    private var prefilterLogged: [String: Date] = [:]
    private nonisolated static let backstopId = "backstop"
    // 0.33: waking by time (`WakeRule`), and Motion & Fitness (`MotionRules`)
    private var smoother = SpeedSmoother()                 // your speed, smoothed, for the time to your stop
    private var lastSpeedFix: Fix?
    private var wakeLive: (arrival: Date, at: Date)?       // your stop's live arrival by the vehicle's own answer, asked when
    private var wakeRoute: [GeoPoint] = []                 // the vehicle's road from where you got on to your stop
    private var motionVehicle = false                      // Motion & Fitness said "automotive" at the last change
    private var waitLowOn = false                          // the rough GPS while you wait for the one you get on
    private var regionRoughOn = false                      // (power P3, 2.3) the look after leaving a station on rough GPS
    private var regionGPS = RegionLookGPS.State()          // (power P3, 2.3) that look's looks on foot, rough, woke
    private var regionMotionOn = false                     // (power P3, 2.3) Motion's live updates asked for that look
    private var firstStopAnchor: TransferPolicy.Anchor?    // (power P3, 2.1) at the first stop: where you've stood, since when
    private var firstStopLowOn = false                     // (power P3, 2.1) the rough GPS while you wait there (`GoGPS.firstStop`)
    private var detectWake: (id: Int, c: CheckedContinuation<Void, Never>)?
    private var detectWakeN = 0
    private var idleBest: String?
    private var notSureLogged: [String: Date] = [:]          // the matcher's last "not sure" line in the field log, per place
    private let arriveM = 450.0
    // still the same bus? (on board, every half minute)
    private var sameCheckAt = Date.distantPast
    private var offRoad = 0
    private var offLooks: (tripId: String, looks: [OffRoute.Look])?     // (0.45.1) the same-bus looks' road distances
    private var offRouteTold = false                                    // (0.45.1) "You've left bus 374's route": told on this leg
    private var checkingSame = false
    private var roadOf: (tripId: String, trip: LiveTrip, at: Date)?
    private var farLooks = 0                               // looks in a row far from where its own times put it
    // still choosing between buses that fit about as well (two that left a stop together)
    private struct Candidate {
        let vehicle: Vehicle
        var trip: LiveTrip?
        var fetched = Date.distantPast
        var road: [Double] = []           // how far you were from its road, look by look
        var time: [Double] = []           // how far from where its times put it
    }
    private var cands: [Candidate] = []
    private var candSince: Date?
    private var candLead: (id: String, n: Int)?
    private var candSwitch = SwitchState()                // the matcher: who has been beating the one it shows, since when
    private var candMisses: [String: Int] = [:]           // …and the looks in a row each one failed
    private var candGPS = GPSChoice()                     // …and what their own GPS said (0.26.1): it decides, not "planned"
    private var candTimedOut: TimedOut?                   // the last choice that ran out of time, between which ones
    private var candCheckAt = Date.distantPast
    private var resolving = false
    /// While it's still choosing: the buses it could be (the first is the one it shows).
    @Published private(set) var choosing: [Vehicle] = []
    private var boardAlternatives: [DoorTrip] = []        // started from Fastest trip: the ways it was choosing between
    private var legClosest: Double?                       // the nearest you've been to this leg's stop
    private var awayLooked = false                        // it looked once already: going another way than this leg
    private var legStartMetres: Double?                   // how far from its stop this leg started (its first good fix)
    /// The ride you said you're on for this leg ("I'm on it" before it knew which one): it holds against another one it
    /// sees that doesn't go where the leg goes, while you're on its road (`RideGuards.onOtherVehicle`).
    private var heldPick: String?
    private var heldFromPlan = false                      // …made at a change from the planned one's road, not by you
    private var rideLogged: [String: Date] = [:]          // the field log's last ride line per thing, so a look doesn't repeat it
    /// 0.20.5: you said during the ride which one you're on (the "I'm actually on…" sheet), or "none of these": the
    /// matcher doesn't change the ride's vehicle by itself for the rest of this leg (`HandLock`).
    @Published private(set) var handLock: HandLock?
    /// The one you picked, off its road for 3 minutes: "Still on bus 306?" on the ride screen (nil: not asked now).
    @Published private(set) var stillOnAsk: Vehicle?
    /// 0.34: two trains still tied after 2 minutes that go different ways: "IC to 's-Hertogenbosch or IC to Eindhoven?"
    /// on the ride screen and as a notification (empty: not asked now). `whichTrainTo`: where each goes, by trip id.
    @Published private(set) var whichTrain: [Vehicle] = []
    @Published private(set) var whichTrainTo: [String: String] = [:]
    private var whichTrainAsked = false                   // asked once for this choice
    private var rivalLookAt = Date.distantPast            // the next look at the other trains on your track (0.34)
    private var trainSeen: [String: TrainRules.Seen] = [:] // what you did at the stations while choosing between trains
    private var lastJudged: [Judgement] = []              // the matcher's last look (`matchByJudging`), for the rivals look
    /// (0.42.25) Why the last look of a place found nothing by the vehicles' own GPS, per source (`roughMatches`).
    private(set) var emptyWhy: [String: String] = [:]
    // 0.38: picking the one you're on (`PickRules`)
    private var departure: Departure?                     // the last time you went from standing at a stop to moving
    private var departLogged: (at: Date, line: String)?   // …its field log line, once per moment and outcome
    private var busSeen: [String: BusStops.Seen] = [:]    // what you did at the bus stops while choosing between buses
    private var busLogged = ""                            // the stop pattern's last field log line, this choice
    private var usualHeld: String?                        // your usual line's tie-break holds this one (hysteresis)
    private var candLeftAt: Date?                         // when you left the stop, as a choice began (for asking sooner)
    private var lastLines: [String: String] = [:]
    nonisolated static let whichTrainId = "which-train"
    nonisolated static let whichTrainCategory = "WHICHTRAIN"
    // 0.34: following in tunnels and dead zones (`DeadReckon`)
    private var reckonTimer: Timer?
    private var reckonOrigin: Date?                        // (power P2) when the reckon steps began on this leg (5 s apart from here)
    private var beatTimer: Timer?                          // (0.42.23) the network tick without a fix while shared (`LiveBeat`)
    private var lastGood: (at: Date, coordinate: CLLocationCoordinate2D)?   // this leg's newest good fix
    private var reckonFrom: (metres: Double, at: Date)?   // where along the leg's route it reckons from
    /// The ride's place is reckoned along its route now (no good GPS: a tunnel, a dead zone).
    @Published private(set) var reckoning = false
    // 0.39: smoother rides
    /// The change ahead (`ChangeGuide`): platforms, the walk, the minutes; that you'll miss it and what instead.
    @Published private(set) var changeGuide: ChangeGuide.Guide?
    /// Switching the rest of the trip onto the next one you make (the change guide's button).
    @Published private(set) var switchingChange = false
    /// The platform you get in at on this ride, and how late it is there (minutes), by its live times.
    @Published private(set) var arrivePlatform: String?
    @Published private(set) var legDelay: Int?
    /// No answer from the network: the ride goes on from the stops and times saved when it started (`RideCache`).
    @Published private(set) var offline = false
    @Published private(set) var usingSaved = false
    private var nextOptions: [Ride] = []                  // the next leg's rides after this one gets in (`refreshEta`)
    private var nextOptionsAt: Date?                       // (travel S3a) when `refreshEta`'s answer with them came
    // 0.46.1: a field report of 1 December ('s-Hertogenbosch, the 306 21 min late, the 158 not listed: `ChangeChoices`)
    /// At a change: every bus from the station's stop letters that gets to the next leg's stop, earliest there first.
    @Published private(set) var changeChoices: [ChangeChoices.Option] = []
    /// One of those that gets there clearly sooner than the planned one: offered quietly, taken only by a tap.
    @Published private(set) var changeFaster: FasterOffer?
    struct FasterOffer: Equatable {
        let option: ChangeChoices.Option
        let sooner: Int
        let text: String
        let detail: String
    }
    private var choicesAt: Date?
    private var choicesKey = ""
    private var choicesBusy = false
    /// The ride you picked for a leg at a change ("Faster:"): what that leg expects to get on, over the plan's.
    private var legPick: (leg: Int, planned: PlannedRide, ride: Ride)?
    /// The ride planned for leg `k`: the one picked at the change, else the plan's.
    func plannedRide(_ k: Int) -> PlannedRide? {
        if let p = legPick, p.leg == k { return p.planned }
        return route?.planned?[safe: k]
    }
    /// The trip ids the next leg counts as yours (the change list's "yours").
    var pickedTripId: String? { legPick?.ride.tripId }

    private func clearChoices() {
        legPick = nil; changeFaster = nil; changeChoices = []; choicesAt = nil; choicesKey = ""; choicesRun = false
    }
    /// (travel S3b, INV-18) The planned ride in the choices is "Yours · run": it leaves before your walk by the board,
    /// but it may still come or you can run for it.
    @Published private(set) var choicesRun = false
    private var readyTold = false                         // "Get ready" one stop before yours, told for this leg
    // 0.42.3: a field log of 27 November (`MissCall`, `ShortLeg`, `RideGuards.plannedNextAmong`)
    private var missHold = MissCall.Hold()                // a miss is told only once it has held a minute
    /// (travel S3b, change-8, logs-7) At a change, the next leg's look has you moving with this ride (its key, the leg,
    /// when): the change's call is `made`, never "maybe missing" (`movingWithNext`).
    private var nextMovingWith: (leg: Int, key: String, at: Date)?
    /// (travel S3b, change-22, logs-11) The ride a Switch or Faster took for a leg (its index, the trip id): boarding
    /// it is "took another", never counted as a change made or missed (`noteBoarding`).
    private var changeSwitched: (leg: Int, key: String)?
    private var quietLeg = false {                        // awake without the alarm (short, or started inside its wake)
        // (0.57.0) to a German stop the ring by time stays on a quiet leg (`RingRule.quietRing`); set before the phase
        // goes awake, so it is kept, not dropped and armed again. Dutch and Belgian stops: nothing to do here
        didSet { if quietLeg != oldValue { syncBeforeStop() } }
    }
    private var ringInUse = false                         // (0.42.9) the ring now is the one chime while you used the phone
    /// (0.42.9) Where the vehicle you're on really goes (its last stop, else the planned headsign): the ride's headline.
    @Published private(set) var headsign = ""
    /// (0.42.9) This leg stays on the vehicle past a planned change: "Stay on to Eindhoven". Nil: no such change.
    @Published private(set) var stayOnTo: String?
    /// The ring before your stop, for the adaptive wake-up (`AdaptiveWake`): when, which mode, when you stopped it.
    private var ringNote: (at: Date, train: Bool, stopped: Date?)?
    private var plannedNextAt = Date.distantPast           // the next leg's planned ride last asked (its live time, platform)
    private var plannedNextTrip: (id: String, trip: LiveTrip, at: Date)?   // …and its answer (where its own GPS puts it)
    // 0.39.1: the field report of 25 November (`MissRule`, `TimetableStart`, `WrongBus`, `OtherAtStop`)
    // (travel S7, SPEC 4.13) the ride a leg was meant with is derived (`meantRide`, `meantTo`), never kept apart
    /// (travel S7, INV-31) The legs done before the route's first leg: a rebuild from the vehicle you're on makes the
    /// rest of the trip a route of its own (index 0), while the itinerary keeps every leg's number (absolute, 1-based:
    /// `legNo`).
    private var legBase = 0
    /// (travel S7, INV-30) The rides the trip's legs were planned with and the stops those legs went to, by ride (trip
    /// id): the details of the ride the core says you meant (`meantRide`). Your own edits write them; the engine's only
    /// add a ride not seen yet, so a stay-on of the engine never moves where your own leg went.
    private var rideBook: [String: (ride: PlannedRide, to: Place)] = [:]
    /// (travel S7, INV-32) Since when the vehicle you're on is known by its own GPS or its live times without a break
    /// (each snapshot's `how`): the RebuildGate's 60 s.
    private var confirmedSince: (tripId: String, at: Date)?
    /// (travel S8a, S7 parity) The vehicle you're on and when it came (the `vehicle` didSet): the RebuildGate's leg age
    /// counts from then (`ItinGate.legAge`, as Android's `TravelEdits.legAge`), so a wait at the change or the time on the
    /// one before a switch is not counted.
    private var foundSince: (tripId: String, at: Date)?
    /// (travel S8a, SPEC 4.13, change-11) Your route as it was before an automatic edit for the vehicle you were on
    /// (stay on, a better stop or its own calls' way on, by itself) on this leg, while that route was your plan as the
    /// itinerary holds it: a later switch of the matcher to another vehicle that still reaches your planned stop puts it
    /// back (`revertAfterSwitch`, the core's `revert`). Per trip start, leg and leg base; any other edit drops it.
    private var autoRoute: (start: Date?, route: RoutePlan, index: Int, base: Int, vehicle: String?)?
    private var gpsRuns: [String: WrongBus.Run] = [:]     // each vehicle's run of fits by its own GPS
    private var wrongBusTold = false                      // "You're on the 154, not your 306": told on this trip
    /// "You're on the 154 to Schijndel, not your 306" and the best way on, on the ride screen (`WrongBus`).
    @Published private(set) var wrongBus: WrongBus.Alert?
    /// Waiting at your stop: "That's the 154 to Schijndel — not yours" (`OtherAtStop`).
    @Published private(set) var otherAtStop: WrongBus.Alert?
    private var otherTold: Set<String> = []               // …told by notification, by trip id
    private var otherClosed: Set<String> = []             // …its card closed, by trip id
    private var otherBoard: (key: String, at: Date, list: [BoardDeparture])?   // the stop's whole board, every line
    private var otherLooking = false
    // 0.34: what it learns from your rides (`HabitStore`)
    private var changeArrived: (at: Date, fromLine: String)?   // at a change: when you got off, and off what
    private var changeToRecord = false                    // the next leg's change outcome isn't noted yet
    private var boardedNoted = false                      // this trip's first boarding stop is noted
    /// "Pick again" (on the ride screen or the notification): the ride screen opens the sheet, and sets it back.
    @Published var pickAgain = false
    private var headsignOf: [String: String] = [:]        // where the sheet's vehicles go, by trip id
    /// Friends (0.26): told on each ride network tick, to send what's due on the same wake (it only reads the trip).
    var onNetTick: (@MainActor () -> Void)?
    /// Friends (0.29): told when you get to or leave a region (its id, true: got there), before the trip looks at it;
    /// for "Show friends when I'm at school" and the wake-up buddy. It only reads.
    var onRegion: (@MainActor (String, Bool) -> Void)?
    /// (0.29) "Show friends when I'm at school" is on: School's region also tells when you get there and leave.
    static let campusRegionKey = "friends.campusRegion"

    var leg: Leg? { index < legs.count ? legs[index] : nil }
    var wakeKm: Double { leg.map(km(for:)) ?? busKm }
    var finalName: String {
        if let r = route, !r.isFixed { return r.custom != nil ? r.station.short : (leg?.to.short ?? "") }
        // (a fixed route ends at Breda station; off the corridor there are none: your school)
        return direction == .home ? "Home" : RoleWords.current.toSchoolWord
    }
    func km(for l: Leg) -> Double { kmMem["\(l.mode.rawValue):\(l.to.key)"] ?? (l.mode == .bus ? busKm : trainKm) }
    /// This leg is by train (the one you're on, else the plan).
    private var legIsTrain: Bool { vehicle?.isTrain ?? (leg?.mode == .train) }
    /// The wake settings the rules go by (0.39): yours, a little earlier where the adaptive wake-up learned that
    /// (`AdaptiveWake`: only ever earlier, never later than you set it).
    var effectiveWake: WakeSettings { AdaptiveWakeStore.shared.effective(wake) }
    /// The wake distance the far GPS tier and its backstop keep clear of: by time, the time rule's reach (0.33).
    private var gpsWakeMetres: Double { WakeRule.gpsWakeMetres(wakeMetres: wakeKm * 1000, effectiveWake, isTrain: legIsTrain) }
    /// What the notifications say it rings: "3 min before your stop (or 5 km)", "2 km before your stop".
    var wakeWords: String { WakeRule.says(effectiveWake, isTrain: legIsTrain, wakeMetres: wakeKm * 1000) }
    var here: CLLocationCoordinate2D? { location.location?.coordinate }
    /// Your last GPS fix.
    var lastFix: CLLocation? { samples.last ?? location.location }
    /// Your fixes of the last 2 minutes with a known accuracy under 150 m, each at its own time, for the matcher.
    var recentFixes: [Fix] {
        let since = Date().addingTimeInterval(-120)
        return samples.filter { $0.timestamp > since && $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy < 150 }.map { Fix($0) }
    }

    /// (0.42.21) Every fix of the last 4 minutes, rough ones too, for the speed you move at (`VehicleSpeed`): in a train
    /// a rough fix is often worse than 150 m and says speed 0, but two of them far apart still say how fast you went.
    var speedFixes: [Fix] {
        samples.filter { $0.horizontalAccuracy >= 0 }.map { Fix($0) }
    }

    /// Moving like a bus or train in the last three minutes (by the GPS's speed, or between two fixes): standing at a
    /// stop on board still counts.
    /// (Indoors the GPS can jump a hundred metres between two fixes and still say it's within 40: one jump isn't a bus.
    /// So: its own speed, sure of it, twice; or three fixes of 25 m or better, half a minute or more apart, every stretch
    /// at bus speed.)
    var movedRecently: Bool {
        let r = samples.filter { $0.timestamp > Date().addingTimeInterval(-180) && LiveStore.goodFix($0) }
        if r.filter(LiveStore.movingFix).count >= 2 { return true }
        let g = r.filter { $0.horizontalAccuracy <= 25 }
        guard g.count >= 3, let a = g.first, let b = g.last, b.timestamp.timeIntervalSince(a.timestamp) >= 30 else { return false }
        let mid = g[g.count / 2]
        func v(_ p: CLLocation, _ q: CLLocation) -> Double { q.distance(from: p) / max(1, q.timestamp.timeIntervalSince(p.timestamp)) }
        return v(a, mid) >= 4 && v(mid, b) >= 4 && v(a, b) >= 5
    }
    /// `movedRecently`, with Motion & Fitness's word (0.33): "automotive" is moving like a bus or train at once;
    /// walking quickly, running or cycling (at your own speeds) isn't. Without it: `movedRecently`.
    var movingLikeVehicle: Bool {
        MotionRules.movingLikeVehicle(byFixes: movedRecently, motion: Motion.shared.now(), speed: currentSpeed)
    }
    /// The Fastest trip screen is open: it needs GPS (also locked) to plan from where you are and notice when you get on.
    private(set) var going = false

    private static func savedDirection() -> Direction {
        let d = UserDefaults.standard
        if let at = d.object(forKey: "dirAt") as? Date, Date().timeIntervalSince(at) < 3 * 3600, let raw = d.string(forKey: "dir"), let dir = Direction(rawValue: raw) { return dir }
        return Calendar.current.component(.hour, from: Date()) < 12 ? .toSchool : .home
    }
    /// You tapped the big button.
    func pick(_ d: Direction) {
        direction = d
        UserDefaults.standard.set(d.rawValue, forKey: "dir"); UserDefaults.standard.set(Date(), forKey: "dirAt")
        UserDefaults.standard.set(Date(), forKey: "dirPickedAt")
    }

    /// When the app opens (or comes back after half an hour): in Veghel you're going to Breda, in Breda you're going home.
    /// Somewhere else it keeps what it had. A direction you just picked yourself (in the last 20 minutes) stays.
    func guessFromPlace(_ l: CLLocation) {
        guard guessDirection, !isRiding, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 1500, l.timestamp.timeIntervalSinceNow > -600 else { return }
        guessDirection = false
        if let at = UserDefaults.standard.object(forKey: "dirPickedAt") as? Date, Date().timeIntervalSince(at) < 20 * 60 { return }
        func near(_ p: Place, _ m: Double) -> Bool { l.distance(from: CLLocation(latitude: p.coordinate.latitude, longitude: p.coordinate.longitude)) < m }
        let corridor = RoleSnapshot.corridor != nil
        let d: Direction? = near(.home, 5000) ? .toSchool : ((corridor && near(.breda, 6000)) || near(.school, 6000)) ? .home : nil
        guard let d, d != direction else { return }
        direction = d
        UserDefaults.standard.set(d.rawValue, forKey: "dir"); UserDefaults.standard.set(Date(), forKey: "dirAt")
        toast = d == .toSchool ? RoleWords.current.atHomeToast : RoleWords.current.atSchoolTownToast
    }
    /// After 3 hours the direction follows the clock again.
    private func followClock() {
        guard !isRiding else { return }
        let d = Self.savedDirection()
        if d != direction { direction = d }
    }

    /// Reaching BUas switches to going home, once a day.
    func maybeAutoHome(_ l: CLLocation) {
        let today = Fmt.ymd.string(from: Date())
        guard autoHome, direction == .toSchool, !isRiding, UserDefaults.standard.string(forKey: "autoHomeDay") != today, NearMe.atSchool(l) else { return }
        UserDefaults.standard.set(today, forKey: "autoHomeDay")
        pick(.home)
        toast = RoleWords.current.autoHomeToast
    }
    var isRiding: Bool { phase != .idle }

    override init() {
        soundKind = AlarmSound.Kind(rawValue: UserDefaults.standard.string(forKey: "sound") ?? "") ?? .steam
        super.init()
        Watchdog.shared.mark("starting the trip engine (location, notifications)")
        BatteryMeter.start()                              // the battery and data log (0.20.7)
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.distanceFilter = 25
        location.activityType = .otherNavigation
        location.pausesLocationUpdatesAutomatically = false
        always = location.authorizationStatus == .authorizedAlways
        DispatchQueue.main.async { [weak self] in self?.updateKeepAlive() }
        music.onChange = { [weak self] in self?.pushActivity(force: true) }
        LineWatchStore.shared.onChange = { [weak self] in self?.updateKeepAlive() }
        Motion.shared.listen("trip") { [weak self] in self?.motionChanged() }
        GoStore.shared.trip = self
        GoStore.shared.listenScene()                      // (power P2, 1.1) a trip only looked at ends once you leave the app
        SchoolAlarm.shared.trip = self
        // (0.43.4) headphones in or out: the ride screen's and the lock screen's "it will only buzz", and the backup's sound
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.headphonesChanged() }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.awaySince = Date()
                // (whatever screen is up, a ride's too: what's waiting to be written goes now)
                FieldLog.shared.flush(); DelayBook.shared.save()
                if self?.phase != .idle { StillCache.shared.purge() }     // (a trip runs: the home screen's stills go)
                self?.endFinishedIfDue()
            }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.endFinishedIfDue(back: true)
                if self.phase == .idle {
                    StillCache.shared.warm()
                    // (a trip that ended in the background may have asked for GPS for a line watch from there)
                    if self.gpsApplied?.on == true { self.applyGPS(restart: true) }
                }
            }
        }
        // Home or School moved (Your places): the wake distances for the old one are gone (`ProfileStore` cleared them
        // in the saved copy), and the regions go where they are now
        NotificationCenter.default.addObserver(forName: .rolesMoved, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.kmMem = UserDefaults.standard.dictionary(forKey: "kmMem") as? [String: Double] ?? [:]
                self.updateWatching(force: true)
            }
        }
        // "Stop alarm" right on the alarm notification. (No .foreground or .authenticationRequired: it runs on the
        // phone in the background, locked or not, so it also works from a paired Apple Watch, 0.37.1.)
        let stop = UNNotificationAction(identifier: WristNotice.stopAction, title: WristNotice.stopTitle, options: [],
                                        icon: UNNotificationActionIcon(systemImageName: "stop.circle.fill"))
        // "Still on bus 306?" after a pick by hand (0.20.5): Yes, or Pick again (that one opens the app)
        let yes = UNNotificationAction(identifier: "STILL_YES", title: "Yes", options: [])
        let again = UNNotificationAction(identifier: "STILL_PICK", title: "Pick again", options: [.foreground])
        UNUserNotificationCenter.current().setNotificationCategories([
            // (customDismissAction: swiping the alarm away is reported, and stops it, 0.24.6)
            // (0.42.1: its title shows even with Show Previews "When Unlocked", so you see what rings before you stop it)
            UNNotificationCategory(identifier: WristNotice.alarmCategory, actions: [stop], intentIdentifiers: [],
                                   options: [.customDismissAction, .hiddenPreviewsShowTitle]),
            // (0.37.1) the heads-up, arriving and the backup: Stop alarm too (the chime, the announcement, or the alarm
            // ringing meanwhile)
            UNNotificationCategory(identifier: WristNotice.tripCategory, actions: [stop], intentIdentifiers: [], options: []),
            // the school wake-up's notifications: Stop alarm takes the repeats away (0.37.1)
            UNNotificationCategory(identifier: WristNotice.wakeCategory, actions: [stop], intentIdentifiers: [],
                                   options: [.customDismissAction, .hiddenPreviewsShowTitle]),
            UNNotificationCategory(identifier: Self.stillOnCategory, actions: [yes, again], intentIdentifiers: [], options: []),
            // 0.34: "IC to 's-Hertogenbosch or IC to Eindhoven?" (its buttons are named when it asks)
            Self.whichTrainButtons(["The first one", "The other one"]),
            // (0.42.18) "Was it full?" after a bus ride: Full, Busy, Fine
            BusyStore.category,
            // (improve A3) an underground change in Germany: Start next leg, in the background (the in-app button's path)
            UNNotificationCategory(identifier: Self.nextLegCategory,
                                   actions: [UNNotificationAction(identifier: Self.nextLegAction,
                                                                  title: NextLegNudge.action, options: [])],
                                   intentIdentifiers: [], options: []),
        ])
        // (0.42.1) `AlarmResponder` is the notifications' delegate from launch on (so a button pressed while the app
        // wasn't running isn't lost); from here it hands them all to this, as before
        AlarmResponder.shared.attach(self)
        sound.pauseMusic = pauseMusic
        sound.headphonesOnly = headphonesOnly
        sound.loudLaterOn = outLoudLater
        WatchStore.shared.holdAlerts = { [weak self] in self?.phase == .sleeping }
        // (0.42.4) a platform change of a train of this trip: on the change card and the lock screen at once
        WatchStore.shared.onChange = { [weak self] in
            guard let self, self.phase != .idle else { return }
            self.updateChangeGuide()
            self.pushActivity(force: true)
        }
        WatchStore.shared.chime = { [weak self] in
            guard let self else { return }
            self.sound.play(preview: self.soundKind)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self] in
                guard let self, WatchStore.shared.alert != nil else { return }
                self.sound.play(preview: self.soundKind)
            }
        }
        updateWatching()
        // a trip doesn't outlive the app: whatever is still on the lock screen from before is stale
        Self.endLeftoverActivities()
        RideCacheStore.shared.clear()                     // (0.39) and so is a saved copy of its rides
    }

    // MARK: trip flow

    /// `picked`: you said you're on `v` (as "I'm on this one" in the list): it's the one, not a guess to check.
    /// `onIt`: without `v`, you said you're on the ride this leg was planned with ("I'm on it"): it holds while you're on
    /// its road. `how`: how it started, for the field log.
    /// (travel S7, match-5) `yours`: with a start by itself (`auto`), the trip you planned (docked or watched); the
    /// itinerary keeps it as what you meant when the start is on another vehicle (`itinStart`).
    func start(_ r: RoutePlan, at legIndex: Int = 0, vehicle v: Vehicle? = nil, auto: Bool = false, kms: [Double]? = nil, backup: Int? = nil, stops: [TripStop]? = nil,
               alternatives: [DoorTrip] = [], couldBe: [Vehicle] = [], picked: Bool = false, onIt: Bool = false, how: String = "hand",
               dest: Place? = nil, yours: RoutePlan? = nil) {
        if !demo { BatteryMeter.rideStart() }             // (a ride already on ends there first)
        resumable = nil                                   // (a new trip: the one you ended isn't gone on with)
        clearChoices()
        changeSwitched = nil
        route = r
        tripDest = dest ?? Self.destOf(r, direction); finalLooked = nil      // (0.54.28)
        boardAlternatives = alternatives
        legs = r.legs(direction)
        index = min(legIndex, legs.count - 1)
        // (travel S7, SPEC 4.13) the trip is your version of the itinerary, its legs numbered from its first; a start by
        // itself on the vehicle it found is the engine's switch from the trip you planned (match-5: never what you meant)
        legBase = 0; rideBook = [:]; confirmedSince = nil
        itinStart(r, guessed: auto && !picked && how != ItinStart.pickedHow, yours: yours)
        autoStarted = auto
        if let kms {
            for (l, k) in zip(legs, kms) { kmMem["\(l.mode.rawValue):\(l.to.key)"] = k }
            UserDefaults.standard.set(kmMem, forKey: "kmMem")
        }
        tripStart = Date(); startedAtLeg = index; lastScore = nil; betterKept = []
        ackedStops = []                                   // (0.54.21) a new trip: no stop acknowledged yet
        wrongBusTold = false; wrongBus = nil; gpsRuns = [:]; otherTold = []; otherClosed = []; otherAtStop = nil; otherBoard = nil
        tripStartSpot = lastFix.flatMap { Date().timeIntervalSince($0.timestamp) < ScoreRules.freshStart ? $0.coordinate : nil }
        tripPlannedEnd = r.plannedEnd; tripLate = nil; trainLate = []
        if !demo { TravelNotes.shared.tripStarted(); TravelNotes.shared.noteLegs(legs) }   // (0.36) your usual trains
        boardedNoted = demo || index > 0 || r.custom == nil; changeArrived = nil
        if !demo, index == 0, let first = r.custom?.first { HabitStore.shared.plannedFrom(first.from.name) }
        setBackup(backup ?? backupMinutes)
        sound.startTrip()
        music.start()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        if location.authorizationStatus == .notDetermined { location.requestWhenInUseAuthorization() }
        beginLeg(vehicle: v, stops: stops, how: how)
        watchLeft = nil                                   // (a trip runs: the look after leaving a station is over)
        if picked, v != nil { pickedByHand = true }
        if onIt, v == nil { heldPick = r.planned?[safe: index]?.tripId }
        if let v { beginChoosing([v] + couldBe) }
        startActivity()
        saveRidesAhead()                                  // (0.39) the trip's rides on the phone, for stretches without signal
        recheckHome()                                     // (0.43.2) a way home: off at your own home stop
        // (0.52.5) on a bus or train you didn't plan (by itself, or picked on board): off where it's nearest home
        unplannedStart = (auto || how.contains("on board")) && (v.map { $0.tripId != r.planned?.first?.tripId } ?? false)
        exitNote = nil; yourStopUndo = nil
        recheckExit()
        keepFinalLeg()                                    // (0.54.28) one that stops short of where it goes: the way on
        GoStore.shared.closeOnStart()                     // (power P2, 1.7) the open or docked trip closes with any start
    }

    private func beginLeg(vehicle v: Vehicle? = nil, stops: [TripStop]? = nil, how: String = "hand") {
        routeVersion += 1                                 // (travel S1b)
        // GPS was running already (a ride, a change, Fastest trip, a station you left): a fix that has had no newer one
        // is still where you are (it comes every 25 m)
        let tracked: Bool
        switch phase {
        case .idle, .finished: tracked = going || watchLeft != nil
        default: tracked = true
        }
        backupHold = true                                 // (0.43.4: not by the last leg's arrival, as this one begins)
        phase = .sleeping
        distance = nil; forceArrival = false; maxDistance = legSpan; legStartMetres = nil; heldPick = nil; heldFromPlan = false
        legStart = Date()
        arrival = nil; next = nil; legArrival = nil; legFrom = nil; legTo = nil
        backupHold = false; syncBackup()
        vehicle = v
        vehicleStops = []; matchMeters = nil; pickedByHand = false; byTimetable = false; startDistance = nil
        handLock = nil; stillOnAsk = nil
        roadOf = nil; offRoad = 0; farLooks = 0; sameCheckAt = Date().addingTimeInterval(45); offLooks = nil; offRouteTold = false
        cands = []; choosing = []; candSince = nil; candLead = nil; candSwitch = SwitchState(); candMisses = [:]; candTimedOut = nil; candGPS = GPSChoice()
        legClosest = nil; awayLooked = false
        transferAnchor = nil; changeSince = nil; finishedAt = nil; finishTask?.cancel(); finishTask = nil
        firstStopAnchor = nil                             // (power P3, 2.1)
        backstopHit = false; sameOK = nil; sameOKAt = nil
        smoother = SpeedSmoother(); lastSpeedFix = nil; wakeLive = nil; wakeRoute = []; etaTripReset()
        whichTrain = []; whichTrainTo = [:]; whichTrainAsked = false; trainSeen = [:]; rivalLookAt = Date().addingTimeInterval(60)
        lastGood = nil; reckonFrom = nil; reckoning = false
        readyTold = false; ringNote = nil; arrivePlatform = nil; legDelay = nil; changeGuide = nil; nextOptions = []; usingSaved = false
        DoorSideStore.shared.reset()                      // (0.42.11) the exit side is asked for this leg's stop
        missHold = MissCall.Hold(); quietLeg = false; ringInUse = false; headsign = ""; stayOnTo = nil
        alertTask?.cancel(); alertTask = nil; alertLevel = .none; alertSince = nil      // (0.54.21: acknowledged stops kept)
        betterOffer = nil; betterTask?.cancel(); betterTask = nil; betterAt = .distantPast
        notStopping = nil; offLooking = false; offNone = false                                 // (0.54.28)
        startNudge()                                      // (improve A3) the underground change's notification, per leg
        wrongBus = nil; otherAtStop = nil                 // (0.39.1; travel S7: the ride you meant is `meantRide`)
        if index > 0, !demo, let a = changeArrived, let l = leg { noteChangeWalk(arrived: a.at, at: l.from) }
        changeToRecord = index > 0 && changeArrived != nil
        Motion.shared.live(!demo, for: "trip")
        applyGPS(restart: true)                           // the best GPS, also locked (far from the stop: `RideGPS`)
        // A leg that starts inside its wake distance (a short one, or one started near its stop): awake from the start,
        // without the alarm, whenever its first fix comes; the announcement comes at the stop. (Without a fix that says
        // where you are now, the first fix within 20 s decides, in `handle`.)
        if let f = startFix(tracked: tracked), let l = leg {
            legStartMetres = f.distance(from: CLLocation(latitude: l.to.coordinate.latitude, longitude: l.to.coordinate.longitude))
        }
        rideLog(FieldFormat.rideStart(how: how, vehicle: v.map(Self.logLabel), stopMetres: legStartMetres, leg: index + 1, of: legs.count))
        // (0.54.27) where you get off, and how far that is from School or Home (the stop's name and metres only)
        if !demo, route?.custom != nil, let end = legs.last?.to {
            rideLog(MyStop.logLine(stop: end.name, at: GeoPoint(end.coordinate), places: [(name: "School", point: Place.school.point), (name: "Home", point: Place.home.point)]))
        }
        if !demo, RideGuards.wakeAtStart(targetMetres: legStartMetres, wakeMetres: wakeKm * 1000) == .awakeSilently {
            quietLeg = true; phase = .awake; forceArrival = true      // (0.57.0: quiet first, `RingRule.quietRing`)
            rideLog(FieldFormat.rideWake(startedMetres: legStartMetres))
        }
        // (travel S2b) a leg begun on a vehicle took it from the start gate (Go's and the region's looks, a start by hand,
        // the in-ride `nextLeg` look); with none, the in-ride `detect` look finds it
        if let v { Task { await self.vehicleFound(v, stops: stops) } } else { startDetecting() } // TC: look S2b
        refreshEta(force: true)
        Task { await loadUpcoming(force: true) }
    }

    /// Your fix as a leg starts, when it still says where you are: one within 100 m of the last minute, or, with GPS
    /// running already, of the last two.
    private func startFix(tracked: Bool) -> CLLocation? {
        guard let f = lastFix, f.horizontalAccuracy >= 0, f.horizontalAccuracy < 100 else { return nil }
        let age = -f.timestamp.timeIntervalSinceNow
        return age <= 60 || (tracked && age <= 120) ? f : nil
    }

    /// "bus 321·1280" in the field log.
    nonisolated static func logLabel(_ v: Vehicle) -> String { FieldFormat.vehicle(line: v.line, tripId: v.tripId, isTrain: v.isTrain) }

    /// (0.42.4) Every train of the trip is watched for a platform change or a cancellation, not only a first ride that is
    /// a train (bus 305, then the Intercity at Eindhoven): its station, number and planned time (`PlatformWatch`), again
    /// whenever the trip is planned again. No trip: none of the trip's watches.
    private func watchTrains() {
        guard !demo, let r = route, let custom = r.custom, let planned = r.planned, planned.count == custom.count else {
            if route == nil || demo { WatchStore.shared.setRideWatches([]) }
            return
        }
        let now = Date()
        let list: [PlatformWatch.Leg] = custom.indices.map { k in
            let p: PlannedRide = planned[k]
            let code: String? = p.isTrain ? NSStore.railCode(custom[k].from) : nil
            return PlatformWatch.Leg(train: p.isTrain, num: p.num, code: code, planned: p.scheduled ?? p.departure)
        }
        let rides: [WatchStore.RideWatch] = PlatformWatch.toWatch(list, now: now).compactMap { k -> WatchStore.RideWatch? in
            guard let c = list[k].code else { return nil }
            let p: PlannedRide = planned[k]
            let name: String = p.line == "IC" ? "Intercity" : p.line
            let label: String = "\(Fmt.hhmm(list[k].planned)) \(name) to \(custom[k].to.short)"
            return WatchStore.RideWatch(code: c, num: p.num, planned: list[k].planned, label: label, from: custom[k].from.short,
                                        platform: p.platform)
        }
        WatchStore.shared.setRideWatches(rides)
    }

    /// (0.42.4) How long a vehicle's own GPS has fitted you without a long gap (`WrongBus.Run`; nil: not lately).
    func gpsWithYou(_ tripId: String, now: Date = Date()) -> TimeInterval? {
        guard let r = gpsRuns[tripId], now.timeIntervalSince(r.last) <= WrongBus.fresh else { return nil }
        return r.last.timeIntervalSince(r.first)
    }

    /// A ride line in the field log; with `once`, not again for the same thing within `every` seconds.
    private func rideLog(_ text: String, once key: String? = nil, every: TimeInterval = 30) {
        if let key {
            let now = Date()
            if let t = rideLogged[key], now.timeIntervalSince(t) < every { return }
            if rideLogged.count > 60 { rideLogged = rideLogged.filter { now.timeIntervalSince($0.value) < 600 } }
            rideLogged[key] = now
        }
        FieldLog.shared.add(.ride, text)
    }

    /// How far your last fix is from this leg's stop.
    private var metresToLegStop: Double? {
        guard let f = lastFix, let l = leg else { return nil }
        return f.distance(from: CLLocation(latitude: l.to.coordinate.latitude, longitude: l.to.coordinate.longitude))
    }

    /// A ride started without you (by itself, by Fastest trip, or planned again from a vehicle) whose first stop is
    /// where you are already would ring and say "You're at …" at once: refused (`RideGuards.startsAtItsStop`), with a
    /// line in the field log. (Started by hand it still goes.)
    /// `onTheWay` (0.43.2, Go board): moving now on a leg with more after it, it isn't refused (`BoardStart.refuses`):
    /// the leg is at its stop at once and the change takes over.
    func refusesAtItsStop(_ r: RoutePlan, at i: Int = 0, direction dir: Direction? = nil, what: String, vehicle v: Vehicle,
                          onTheWay: Bool = false) -> Bool {
        let legs: [Leg] = r.legs(dir ?? direction)
        guard let f = lastFix, let l = legs[safe: i] else { return false }
        let d = f.distance(from: CLLocation(latitude: l.to.coordinate.latitude, longitude: l.to.coordinate.longitude))
        guard RideGuards.startsAtItsStop(targetMetres: d, accuracy: f.horizontalAccuracy) else { return false }
        let left: Int = legs.count - i
        let moving: Bool = BoardStart.movingNow(recentFixes, now: Date())
        if onTheWay, !BoardStart.refuses(stopMetres: d, accuracy: f.horizontalAccuracy, legsLeft: left, movingNow: moving) {
            rideLog("near its stop · \(what) \(Self.logLabel(v)): its stop \(FieldFormat.metres(d)) from you, moving, leg \(i + 1)/\(legs.count): "
                    + "started, the change takes over", once: "near|\(what)|\(v.tripId)", every: 60)
            return false
        }
        rideLog(FieldFormat.rideRefused(what, vehicle: Self.logLabel(v), stopMetres: d, accuracy: f.horizontalAccuracy)
                + " · leg \(i + 1)/\(legs.count)\(moving ? ", moving" : "")", once: "refused|\(what)|\(v.tripId)", every: 60)
        return true
    }

    /// Still at the start of this leg (within 2 km) and not on board yet: show what leaves next.
    /// (Not once you said "none of these" during the ride: then you're on board, going by your location.)
    var waitingToBoard: Bool { phase == .sleeping && vehicle == nil && handLock == nil && (startDistance ?? 0) < 2000 }

    func stopAlarm() {
        ringInUse = false
        sound.stop()
        cancelAgain()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        guard case .alarm(let approach) = phase else { return }
        // (0.54.21) acknowledged (Got it, Stop alarm, the notification opened): nothing rings again for this stop
        if approach, let k = legStopKey { ackedStops.insert(k) }
        rideLog("alert · acknowledged (\(alertLevel.name)): nothing rings again for this stop")
        alertTask?.cancel(); alertTask = nil
        alertLevel = .none; alertSince = nil
        if approach, var n = ringNote, n.stopped == nil { n.stopped = Date(); ringNote = n }   // (0.39) how soon you reacted
        if approach && (ringAtStop || forceArrival) { phase = .awake; pushActivity(force: true); WatchStore.shared.showNext() } else { legDone(why: "alarm stopped") }
    }

    /// You're at the end of a leg (by GPS, by the alarm, or "I'm off"); `why`, for the field log.
    /// (0.43.5) "Was it full?" held back until the leg has really ended (or the trip is over).
    private var pendingBusy: (line: String, stop: String, at: Date)?

    func legDone(why: String = "by hand") {
        rideLog(FieldFormat.rideArrive(why: why, metres: distance, accuracy: accuracy, legAge: Date().timeIntervalSince(legStart), started: legStartMetres))
        // (0.39) at your stop (by GPS, or you said you're off): how much time the ring before it left you
        if ["by GPS", "by GPS, quietly", "by hand"].contains(why) { noteWakeOutcome(arrivedRinging: false) }
        ringNote = nil
        let gotOff = vehicle?.tripId
        if !demo, TravelNotes.shared.checkOut { remindCheckOut(gotOff: gotOff) }     // (0.36)
        let rideId: String? = demo ? nil : leg.flatMap { l in tripStart.flatMap { keepRide(l, tripStart: $0) } }
        if let v = vehicle, let l = leg, !demo { noteDelay(v, at: l.to, rideId: rideId) }
        // (0.42.18) off a bus after a real ride: the quiet "Was it full?" (the busy-bus warning learns from it)
        // (0.43.5) only once the leg has really ended (`BusyAsk`): a wake-up stopped before the stop waits for the end
        let ringingNow: Bool = { if case .alarm = phase { return true }; return false }()
        let busyNow: Bool = BusyAsk.timing(why: why, ringing: ringingNow, secondsToWake: nil) == .now
        if busyNow, let p = pendingBusy { pendingBusy = nil; BusyStore.shared.ask(line: p.line, stop: p.stop, scheduled: p.at) }
        if !demo, let l = leg, l.mode == .bus, vehicle?.isTrain != true, Date().timeIntervalSince(legStart) >= 180,
           let line = vehicle?.line ?? plannedRide(index)?.line {
            let p: PlannedRide? = plannedRide(index)
            let at: Date = p.map { $0.scheduled ?? $0.departure } ?? legStart
            if busyNow { BusyStore.shared.ask(line: line, stop: l.from.name, scheduled: at) }
            else { pendingBusy = (line, l.from.name, at); rideLog("busy ask · later (\(why))") }
        }
        // 0.38: a ride it found by itself and you rode to the end of the leg teaches your usual line (a pick by hand
        // taught it already)
        // 0.39.1: only on the line it was planned with (`UsualLine.learnsFound`): not the 154 you were on by mistake
        // (travel S7, match-5) the line of your own plan, never the guess it switched the leg to
        if let v = vehicle, !pickedByHand, handLock == nil, Date().timeIntervalSince(legStart) >= 120 {
            let m: PlannedRide? = meantRide(index)
            if UsualLine.learnsFound(line: v.line, train: v.isTrain, plannedLine: m?.line, plannedTrain: m?.isTrain) {
                learnLine(v, weight: UsualLine.confirmed)
            } else {
                rideLog("usual line · not learned: \(Self.logLabel(v)) isn't the planned \(m?.line ?? "?")")
            }
        }
        handLock = nil; stillOnAsk = nil                   // (a pick by hand holds for its leg only)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.stillOnId])
        sound.stop()
        cancelAgain()
        setBackup(0)
        arrivedAt = leg?.to.short
        if let l = leg { lastEnd = (l.to.key, Date()); lastEndSpot = (l.to.coordinate, Date()) }
        stopReckon()
        whichTrain = []; whichTrainTo = [:]
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.whichTrainId])
        if index + 1 < legs.count {
            phase = .transfer
            changeArrived = (Date(), plannedRide(index)?.line ?? vehicle?.line ?? "")
            changeSince = Date(); changeFirst = nil
            changePlanned = plannedRide(index + 1).map { TransferPolicy.Listed(id: $0.tripId, departure: $0.departure) }
            transferAnchor = lastFix.flatMap { TransferPolicy.update(nil, with: Fix($0)) }      // standing where you got off
            // Keep looking for the next bus or train, so the next leg starts by itself once you're on board: not the one
            // you just got off (unless the next leg was planned with it too).
            let exclude = gotOff.flatMap { id in plannedRide(index + 1)?.tripId == id ? nil : id }
            leftAtChange = gotOff
            vehicle = nil; pickedByHand = false; startDetecting(forNextLeg: true, excluding: exclude)
            updateChangeGuide()                           // (0.39) the platforms, the walk, the minutes to the next one
            Task { await loadUpcoming(force: true) }
        } else {
            phase = .finished
            finishedAt = Date()
            scoreTrip()
            considerClaim()                                   // (0.36) a train 30 min late: money back from NS
        }
        applyGPS()                  // a change: as on the ride, until you stand still a while; the end: off
        pushActivity(force: true)
        if phase == .finished { afterArrival() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { WatchStore.shared.showNext() }
    }

    /// (0.36) "Did you check out?" a minute after you got off, where the OV-chipkaart wants you to (`CheckOut`): the
    /// trip's end, off a bus, between bus and train, between train companies. Taken back when you turn out to be still
    /// on board in that minute (the next leg found the one you got off; at the end, two fixes at a vehicle's speed).
    private func remindCheckOut(gotOff: String?) {
        guard TravelNotes.shared.checkOut, let l = leg else { return }      // (0.42.4: off unless you turn it on)
        guard !l.to.inBelgium, !l.to.inGermany else { return }               // (0.42.17, 0.57.0: no OV-chipkaart there)
        let planned = route?.planned
        var rides: [CheckOut.Ride] = legs.indices.map { k in CheckOut.Ride(train: legs[k].mode == .train, company: planned?[safe: k]?.agency) }
        if let v = vehicle, rides.indices.contains(index) { rides[index] = CheckOut.Ride(train: v.isTrain, company: rides[index].company) }
        guard CheckOut.due(after: index, of: rides) else { return }
        let next: CheckOut.Ride? = index + 1 < rides.count ? rides[index + 1] : nil
        let t = CheckOut.text(at: l.to.short, change: next.map { (fromTrain: rides[index].train, toTrain: $0.train) })
        if let p = checkOutPending { TravelNotes.cancel(id: p.id) }
        let id = "checkout-\(Int(Date().timeIntervalSince1970))-\(index)"
        checkOutPending = CheckOutPending(id: id, at: Date(), speeds: [], gotOff: gotOff, end: next == nil)
        TravelNotes.post(id: id, title: t.title, body: t.body, kind: "info", after: CheckOut.after)
        rideLog("check-out reminder in \(Int(CheckOut.after)) s (\(next == nil ? "the end" : "a change"))")
    }

    /// In the minute after you got off: still on board takes the reminder back.
    private func checkOutLook(speed: Double?, sameVehicle: Bool) {
        guard var p = checkOutPending else { return }
        guard Date().timeIntervalSince(p.at) < CheckOut.after else { checkOutPending = nil; return }
        if let s = speed { p.speeds.append(s) }
        if CheckOut.stillAboard(speeds: p.speeds, sameVehicle: sameVehicle) {
            TravelNotes.cancel(id: p.id)
            checkOutPending = nil
            rideLog("check-out reminder taken back: still on board")
        } else {
            checkOutPending = p
        }
    }

    /// (0.36) NS's money back for a late train (`DelayClaim`): after the trip, once, when its trains got you there 30
    /// minutes late or more, with a link to NS's claim page.
    private func considerClaim() {
        guard !demo, TravelNotes.shared.delayClaim, let s = tripStart, claimTold != s else { return }
        guard phase == .finished || phase == .idle else { return }
        // (0.42.17) trains only in Belgium: NS's money back isn't for them (SNCB's own rules aren't told)
        let trains: [Leg] = legs.filter { $0.mode == .train }
        if !trains.isEmpty, trains.allSatisfy({ $0.from.inBelgium && $0.to.inBelgium }) { return }
        // (0.57.0) nor trains only in Germany (`Country.allAbroad`: a trip from the Netherlands keeps NS's rules)
        if !trains.isEmpty, trains.allSatisfy({ $0.from.inGermany && $0.to.inGermany }) { return }
        let lastIsTrain = phase == .finished && legs.last?.mode == .train
        let end: Date? = phase == .finished ? finishedAt : nil
        let m = DelayClaim.minutesLate(plannedEnd: lastIsTrain ? tripPlannedEnd : nil, actualEnd: lastIsTrain ? end : nil, trainDelays: trainLate)
        guard DelayClaim.due(minutesLate: m, told: false), let mins = m else { return }
        claimTold = s
        let t = DelayClaim.text(minutesLate: mins)
        TravelNotes.post(id: "nsclaim-\(Int(s.timeIntervalSince1970))", title: t.title, body: t.body, kind: "late", after: 60, url: DelayClaim.claimURL)
        rideLog("money back from NS: \(Int(mins.rounded())) min late")
    }

    /// The trip at its last stop goes on the leaderboard (`ScoreRules.board`): a corridor route by its name, a planned
    /// trip between Home and School as "home→school" / "school→home", on or off the corridor (0.35: until then a
    /// planned trip on the corridor, which is every trip the new look's home starts, was never scored).
    private func scoreTrip() {
        guard let r = route, let s = tripStart else { return }
        let kind: ScoreRules.Kind = r.isFixed ? .fixed(r.name) : r.single != nil ? .single : .custom
        var starts: [GeoPoint] = []
        if let a = tripStartSpot { starts.append(GeoPoint(a)) }
        if let f = r.custom?.first?.from.coordinate { starts.append(GeoPoint(f)) }
        let f = ScoreRules.Finished(kind: kind, demo: demo, startedAtLeg: startedAtLeg, home: direction == .home, starts: starts,
                                    end: legs.last.map { GeoPoint($0.to.coordinate) },
                                    homePlace: Place.home.point, school: Place.school.point)
        guard let k = ScoreRules.board(f) else { return }
        if case .fixed = kind {
            lastScore = ScoreBook.shared.log(route: r, home: k.home, start: s)
        } else {
            let plan = tripPlannedEnd.map { $0.timeIntervalSince(s) / 60 }
            lastScore = ScoreBook.shared.log(door: k.route, home: k.home, start: s, plan: plan, lateLine: tripLate?.line, late: tripLate?.mins)
        }
    }

    /// After the last stop: once the arrival chime has played, the silent keep-alive sound, the music look and the lock
    /// screen's updates stop (nothing is left to ring: the backup alarm went at the stop); after 10 minutes the trip
    /// ends by itself (also when the app comes back after that, if iOS paused it meanwhile).
    private func afterArrival() {
        finishTask?.cancel()
        guard let at = finishedAt else { return }
        finishTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(AfterArrival.quietAfter * 1_000_000_000))
            guard let self, !Task.isCancelled, self.phase == .finished, self.finishedAt == at else { return }
            // (what the last stop wrote, its delay and the ride lines, before iOS may pause the app)
            FieldLog.shared.flush(); DelayBook.shared.save()
            self.sound.endTrip()
            self.music.stop()
            if let a = self.activity {
                // "You're there" stays on the lock screen until the trip would end by itself
                let content = ActivityContent(state: self.state, staleDate: nil)
                self.activity = nil; self.endedActivity = a
                Task { await a.end(content, dismissalPolicy: .after(at.addingTimeInterval(AfterArrival.endAfter))) }
            }
            try? await Task.sleep(nanoseconds: UInt64((AfterArrival.endAfter - AfterArrival.quietAfter) * 1_000_000_000))
            // after 10 minutes, once the app isn't on screen (with "You're there" in front of you, it waits for Done)
            while !Task.isCancelled, self.phase == .finished, self.finishedAt == at {
                if self.endFinishedIfDue() { return }
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }

    /// The finished trip ends 10 minutes after the last stop, in the background only: now (`back`: coming back to the
    /// screen, if those 10 minutes went by while the app was away). True: it ended.
    @discardableResult private func endFinishedIfDue(back: Bool = false) -> Bool {
        guard phase == .finished, let f = finishedAt, AfterArrival.end(finishedAt: f, now: Date()) else { return false }
        if back {
            guard let a = awaySince, a <= f.addingTimeInterval(AfterArrival.endAfter) else { return false }
        } else {
            guard UIApplication.shared.applicationState == .background else { return false }
        }
        rideLog(FieldFormat.rideEnd("10 min after the last stop"))
        endTrip()
        return true
    }

    /// (travel S2b, SPEC 4.6 rule 8) "Start next leg" by hand goes through the start gate's `byHand`: at a change a ride
    /// runs, so near. True when the gate starts it (the next leg's planned ride, else the leg itself).
    func nextLegByHand() -> Bool {
        guard phase == .transfer, index + 1 < legs.count else { return false }
        let p: PlannedRide? = plannedRide(index + 1)
        return StartLook.byHand(key: p?.tripId ?? "leg \(index + 1)", line: p?.line ?? "", isTrain: p?.isTrain ?? false, near: true)
    }

    /// `held`: the ride it holds on its road (see `heldPick`): one you picked, or (`fromPlan`) the planned one you're on
    /// the road of at a change.
    func nextLeg(vehicle v: Vehicle? = nil, backup: Int? = nil, stops: [TripStop]? = nil, how: String = "next leg by hand", held: String? = nil,
                 fromPlan: Bool = false) {
        guard index + 1 < legs.count else { return }
        index += 1
        // (travel S3b, change-17, INV-16) the change is made: its choices and Faster go (the pick stays the leg's ride)
        changeFaster = nil; changeChoices = []; choicesAt = nil; choicesKey = ""
        NoticeSweep.drop(.legStarted)                     // (0.42.25) the last leg's notices are old now
        sound.startTrip()
        setBackup(backup ?? backupMinutes)
        beginLeg(vehicle: v, stops: stops, how: how)
        if v == nil { heldPick = held; heldFromPlan = held != nil && fromPlan }
        pushActivity(force: true)
    }

    // MARK: (improve A3) the underground change: "Start next leg" from a notification

    /// Its notification, category and action.
    nonisolated static let nextLegId = "next-leg-nudge"
    nonisolated static let nextLegCategory = "NEXT_LEG"
    nonisolated static let nextLegAction = "NEXT_LEG_GO"
    /// How often the per-leg look runs.
    private static let nudgeEvery: UInt64 = 30_000_000_000

    /// A leg begins: the last leg's notification goes, and for a plainly German change stop with a next leg (not the
    /// pretend ride) a look every 30 s whether it is due (`NextLegNudge.due`). No other ride loop runs underground in the
    /// awake phase without fixes; the trip's silent sound keeps the app running, as for the alarm's own timers. Dutch and
    /// Belgian change stops: none, as before.
    private func startNudge() {
        stopNudge()
        guard !demo, let l = leg, l.to.inGermany, index + 1 < legs.count else { return }
        nudgeTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: TripManager.nudgeEvery)
                guard let self, !Task.isCancelled else { return }
                if self.nudgeStep() { return }
            }
        }
    }

    /// No look, nothing posted for this leg, and its notification gone (a leg begins, the trip ends).
    private func stopNudge() {
        nudgeTask?.cancel(); nudgeTask = nil
        nudgeTold = false
        let c = UNUserNotificationCenter.current()
        c.removePendingNotificationRequests(withIdentifiers: [Self.nextLegId])
        c.removeDeliveredNotifications(withIdentifiers: [Self.nextLegId])
    }

    /// The state for `NextLegNudge`: awake (rang and stopped, or a quiet leg), at the change, or anything else.
    private var nudgeState: String {
        switch phase {
        case .awake: return NextLegNudge.awake
        case .transfer: return NextLegNudge.transfer
        default: return NextLegNudge.other
        }
    }

    /// A by-time ring of this leg is still to come (the time ring before a German stop, the backup): compared with now, as
    /// a timer that fired without ringing can leave its time set.
    private func ringByTimePending(_ now: Date) -> Bool {
        (beforeStopAt.map { $0 > now } ?? false) || (backupAt.map { $0 > now } ?? false)
    }

    /// The arrival this leg's backup and time ring use: live or re-planned, else the planned ride's when it leaves within
    /// 40 minutes of the leg's start (`RingRule.beforeStop`'s rule).
    private var nudgeArrival: Date? {
        if let a = rideEta ?? legTo ?? legArrival { return a }
        guard let p = plannedRide(index), let a = p.arrival,
              abs(p.departure.timeIntervalSince(legStart)) < RingRule.beforePlannedWindow else { return nil }
        return a
    }

    /// One look: true once it is over for this leg (posted, or the trip is idle or finished).
    private func nudgeStep() -> Bool {
        switch phase {
        case .idle, .finished: return true
        default: break
        }
        guard !nudgeTold, !demo, let l = leg else { return true }
        let now = Date()
        let state: String = nudgeState
        // (review) the next ride's departure at its live time when known (as Android's), else as planned
        let planned: Date? = plannedRide(index + 1).map { liveDeparture(of: $0, leg: index + 1).at }
        let next: Date? = phase == .transfer ? (changePlanned?.departure ?? planned) : planned
        let since: Double? = NextLegNudge.since(state: state, arrival: nudgeArrival?.timeIntervalSince1970,
                                                ended: changeSince?.timeIntervalSince1970, nextDeparture: next?.timeIntervalSince1970)
        let good: CLLocation? = samples.last { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy < 100 }
        guard NextLegNudge.due(german: l.to.inGermany, hasNext: index + 1 < legs.count, state: state, since: since,
                               lastFix: good?.timestamp.timeIntervalSince1970, now: now.timeIntervalSince1970, told: nudgeTold,
                               ringPending: ringByTimePending(now)) else { return false }
        // (review) standing at a change above ground sends no fixes either: a last good fix at the change stop says GPS
        // works here, unless Motion & Fitness says you're in a vehicle now (gone underground from there)
        let stop = CLLocation(latitude: l.to.coordinate.latitude, longitude: l.to.coordinate.longitude)
        guard NextLegNudge.noGPS(fixMetres: good.map { $0.distance(from: stop) },
                                 inVehicle: MotionRules.inVehicle(Motion.shared.now())) else { return false }
        nudgeTold = true
        let w = NextLegNudge.words(line: plannedRide(index + 1)?.line ?? "")
        let c = UNMutableNotificationContent()
        c.title = w.title
        c.body = w.body
        c.sound = sound.quietNow ? nil : .default         // the usual sound, never the alarm's; no headphones: no ding
        c.interruptionLevel = .active
        c.categoryIdentifier = Self.nextLegCategory
        c.threadIdentifier = WristNotice.thread(tripStart: tripStart)
        c.userInfo = ["kind": "info", "leg": legBase + index, "trip": tripStart?.timeIntervalSince1970 ?? 0]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.nextLegId, content: c, trigger: nil)) { _ in }
        rideLog("next leg · asked by notification (\(state), no GPS), leg \(index + 1)/\(legs.count)")
        return true
    }

    /// Start next leg on the notification: only for this leg of this trip, awake or at the change, with a next leg and no
    /// by-time ring of this leg still to come (`NextLegNudge.acts`); then exactly the in-app buttons' path: the leg ends
    /// ("I'm off", but with its own why: "by hand" would teach the wake learning a long spare time and ring later on
    /// later rides), then "Start next leg" through the start gate. A stale tap does nothing.
    func nextLegFromNotice(leg nudgeLeg: Int?, trip nudgeTrip: Double?) {
        let now = Date()
        guard let k = nudgeLeg, let t = nudgeTrip,
              NextLegNudge.acts(nudgeLeg: k, nudgeTrip: t, currentLeg: legBase + index, currentTrip: tripStart?.timeIntervalSince1970 ?? -1,
                                state: nudgeState, hasNext: index + 1 < legs.count, ringPending: ringByTimePending(now)) else {
            rideLog("next leg · from the notification: not for now (\(nudgeState)), nothing done")
            return
        }
        if phase == .awake { legDone(why: "next leg from the notification") }
        if nextLegByHand() { nextLeg() } // TC: hand S2b
        rideLog("next leg · from the notification: \(phase == .transfer ? "the gate did not start it, still at the change" : "started")")
    }

    /// A trip you ended by hand before its last leg (0.26.2): the home offers to go on with it for a while, from that
    /// leg (`TripResume`). Kept while the app runs; a new trip forgets it.
    struct Resumable {
        let route: RoutePlan
        let direction: Direction
        let leg: Int
        let legs: [Leg]
        let endedAt: Date
        /// (0.35) How the trip began, so going on with it is still the same trip on the leaderboard.
        var began: (start: Date, leg: Int, spot: CLLocationCoordinate2D?, plannedEnd: Date?, late: (line: String, mins: Double)?)?
        var from: Place { legs[leg].from }
        var next: Leg { legs[leg] }
        var destName: String { legs.last?.to.short ?? route.station.short }
    }
    @Published private(set) var resumable: Resumable?

    /// Go on with the trip you ended by hand (`resumable`): from its leg, looking for the one you get on, as at a change.
    func resumeTrip() {
        guard phase == .idle, let r = resumable else { return }
        resumable = nil
        if direction != r.direction { pick(r.direction) }
        start(r.route, at: r.leg, how: "go on after ending by hand")
        // (0.35) the same trip as before: scored from where and when it first started
        if let b = r.began {
            tripStart = b.start; startedAtLeg = b.leg; tripStartSpot = b.spot; tripPlannedEnd = b.plannedEnd; tripLate = b.late
        }
    }

    /// "Not now" on the home's offer to go on with it.
    func forgetResumable() { resumable = nil }

    /// `byHand`: you ended it (Hold to end trip, End trip here): before its last leg it can be gone on with (`resumable`).
    func endTrip(byHand: Bool = false) {
        if let p = pendingBusy, !demo { pendingBusy = nil; BusyStore.shared.ask(line: p.line, stop: p.stop, scheduled: p.at) }      // (0.43.5)
        var resume: Resumable?
        let wasOn: Bool = phase != .idle && !demo
        if byHand, phase != .idle, !demo {
            rideLog(FieldFormat.rideEnd(phase == .transfer ? "by hand at a change" : "by hand"))
            // (travel S6b, logs-13) go on with it only when the ride had got going: at a change (a leg was ridden), or the
            // core's rule on the ride frame (a confirmed vehicle, or more than 500 m from the leg's first stop); never
            // right after a start at its first stop with no vehicle (F17: "go on" started the trip just ended)
            let going: Bool = phase == .transfer || TC.Project.resume(TravelHost.shared.frame) == true
            if let r = route, going, let n = TripResume.leg(atChange: phase == .transfer, finished: phase == .finished, index: index, count: legs.count) {
                resume = Resumable(route: r, direction: direction, leg: n, legs: legs, endedAt: Date(),
                                   began: tripStart.map { (start: $0, leg: startedAtLeg, spot: tripStartSpot, plannedEnd: tripPlannedEnd, late: tripLate) })
            }
        }
        if phase != .idle, !demo { BatteryMeter.rideEnd(legs: max(1, index - startedAtLeg + 1)) }   // its line in the field log
        if phase != .idle, let v = vehicle { HomeActions.rideEnded(on: v) }   // (the home doesn't start it again by itself)
        // (0.54.29) nor Go's watch: the one you rode, at a change the one the leg before rode (`WaitStart.ended`)
        if phase != .idle, !demo {
            let now = Date()
            let left: String? = vehicle?.tripId ?? (phase == .transfer ? leftAtChange : nil)
            if let id = left {
                endedRides = endedRides.filter { now.timeIntervalSince($0.value) < WaitStart.endedFor }
                endedRides[id] = now
                if vehicle == nil { HomeActions.rideEnded(on: Vehicle(tripId: id, line: "", isTrain: legs[safe: index]?.mode == .train)) }
            }
            rideEndedAt = now
        }
        leftAtChange = nil
        activityLater?.cancel(); activityLater = nil
        farTask?.cancel(); farTask = nil; rideReducedOn = false; changeLowOn = false
        detectTask?.cancel(); detectTask = nil
        demoTask?.cancel(); demoTask = nil; demo = false
        finishTask?.cancel(); finishTask = nil; finishedAt = nil
        watchLeft = nil; transferAnchor = nil; changeSince = nil; changeFirst = nil; changePlanned = nil; nextMovingWith = nil
        changeSwitched = nil
        setBackup(0)
        loudThisRide = false                              // (0.43.4) "Out loud this ride" ends with it
        sound.endTrip()
        music.stop()
        phase = .idle
        route = nil; legs = []; distance = nil; arrival = nil; next = nil; vehicle = nil; legArrival = nil; arrivedAt = nil
        clearChoices()
        upcoming = []; upcomingAt = nil; upcomingError = nil; upcomingKey = ""; upcomingBoard = []; upcomingAsOf = nil; vehicleStops = []; matchMeters = nil; speed = nil; currentSpeed = nil; startDistance = nil
        roadOf = nil; offRoad = 0; farLooks = 0; boardAlternatives = []; offLooks = nil; offRouteTold = false
        cands = []; choosing = []; candSince = nil; candLead = nil; candSwitch = SwitchState(); candMisses = [:]; candTimedOut = nil; candGPS = GPSChoice()
        legFrom = nil; legTo = nil; maxDistance = nil
        handLock = nil; stillOnAsk = nil; pickAgain = false; headsignOf = [:]
        smoother = SpeedSmoother(); lastSpeedFix = nil; wakeLive = nil; wakeRoute = []; etaTripReset(); waitLowOn = false
        firstStopAnchor = nil; firstStopLowOn = false     // (power P3, 2.1)
        stopReckon(); whichTrain = []; whichTrainTo = [:]; changeArrived = nil; changeToRecord = false
        changeGuide = nil; switchingChange = false; arrivePlatform = nil; legDelay = nil; nextOptions = []; readyTold = false; ringNote = nil
        missHold = MissCall.Hold(); quietLeg = false; ringInUse = false; headsign = ""; stayOnTo = nil
        alertTask?.cancel(); alertTask = nil; alertLevel = .none; alertSince = nil; ackedStops = []     // (0.54.21)
        stopNudge()                                       // (improve A3)
        betterOffer = nil; betterTask?.cancel(); betterTask = nil; betterAt = .distantPast
        offline = false; usingSaved = false; plannedNextAt = .distantPast; plannedNextTrip = nil
        gpsRuns = [:]; wrongBus = nil; otherAtStop = nil; otherTold = []; otherClosed = []; otherBoard = nil
        legBase = 0; rideBook = [:]; confirmedSince = nil  // (travel S7)
        RideCacheStore.shared.clear()                     // (0.39) the saved copy of the trip's rides goes with it
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.whichTrainId])
        if wasOn { NoticeSweep.drop(.rideEnded) }        // (0.42.25) its notices are old now
        NoticeSweep.liveActivity(false); lastNextStop = nil; activityMiss = nil
        Motion.shared.live(false, for: "trip")
        let a = activity, e = endedActivity; activity = nil; endedActivity = nil
        Task {
            await a?.end(nil, dismissalPolicy: .immediate)
            await e?.end(nil, dismissalPolicy: .immediate)
        }
        resumable = resume
        considerClaim()                                   // (0.36) ended by hand after a late train: still told once
        updateKeepAlive()                                 // GPS off, unless Fastest trip or a line watch wants it
        FieldLog.shared.flush(); DelayBook.shared.save()
    }

    /// While you watch a bus line (and no trip runs), cheap location keeps the app awake to check it,
    /// and notices when you get on that bus. (No trip: `applyGPS` for what's open.)
    func updateKeepAlive() {
        guard phase == .idle else { return }
        applyGPS()
    }

    private var gpsPhase: GPSPolicy.Phase {
        switch phase {
        case .idle: return .idle
        case .transfer: return .transfer
        case .finished: return .finished
        case .sleeping, .awake, .alarm: return .riding
        }
    }

    /// GPS as `GPSPolicy` has it for now: the trip's phase, Fastest trip, a line watch, the look after leaving a station;
    /// far from the stop with the vehicle confirmed (`RideGPS`), or Fastest trip standing with long to go (`GoGPS`).
    /// `restart`: start it again even when nothing changed (a fresh fix as a leg begins).
    private func applyGPS(restart: Bool = false) {
        let far = rideFarNow()
        let low = waitLowNow()
        let reduced = rideReducedNow()
        let changeLow = changeLowNow()
        let regionRough = regionRoughNow()
        let firstStopLow = firstStopLowNow()
        let p = GPSPolicy.plan(phase: gpsPhase, demo: demo, going: going, lineWatch: !LineWatchStore.shared.watches.isEmpty,
                               regionLook: watchLeft != nil, rideFar: far, goCoarse: goCoarseNow(), waitLow: low,
                               rideReduced: reduced, changeLow: changeLow, goWalk: goWalkNow(), regionRough: regionRough,
                               firstStopLow: firstStopLow)
        updateBeat(gpsOn: p.on)
        noteRegionLook(rough: regionRough)
        if firstStopLow != firstStopLowOn {
            firstStopLowOn = firstStopLow
            rideLog(GoGPS.firstStopLine(firstStopLow), once: "firstStop|\(firstStopLow)", every: 60)
        }
        if low != waitLowOn {
            waitLowOn = low
            rideLog(low ? "gps · waiting, standing or walking about (motion): 100 m, every 50 m"
                        : "gps · the best again (\(motionWords))", once: "waitLow|\(low)", every: 60)
        }
        if far != rideFarOn {
            rideFarOn = far
            rideLog(far ? "gps · far from the stop, the vehicle confirmed: 10 m, every 75 m"
                        : "gps · the best again (\(FieldFormat.metres(metresToLegStop)) from the stop)", once: "far|\(far)", every: 60)
        }
        noteSaverTiers(reduced: reduced, changeLow: changeLow)
        updateBackstop(far || reduced)
        // (the battery log: the mode and why, also when only the why changed, as from a ride to a change)
        let why = p.on ? gpsReason : nil
        if restart || p != gpsApplied || why != gpsWhy { gpsWhy = why; BatteryMeter.tripGPS(p, reason: why) }
        guard restart || p != gpsApplied else { return }
        gpsApplied = p
        gpsAppliedAt = Date()
        if p.on {
            switch p.accuracy {
            case .best: location.desiredAccuracy = kCLLocationAccuracyBest
            case .tenMetres: location.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
            case .hundredMetres: location.desiredAccuracy = kCLLocationAccuracyHundredMeters
            }
            location.distanceFilter = p.filter
            location.allowsBackgroundLocationUpdates = p.background
            location.showsBackgroundLocationIndicator = p.background
            if location.authorizationStatus == .notDetermined { location.requestWhenInUseAuthorization() }
            location.startUpdatingLocation()
        } else {
            location.stopUpdatingLocation()
            location.allowsBackgroundLocationUpdates = false
        }
    }

    /// Why GPS is on, for the battery log.
    private var gpsReason: GPSReason? {
        switch gpsPhase {
        case .riding: return .ride
        case .transfer: return .change
        case .finished: return nil
        case .idle:
            if going { return .fastest }
            if watchLeft != nil { return .regionLook }
            return LineWatchStore.shared.watches.isEmpty ? nil : .lineWatch
        }
    }

    /// The vehicle you're on is confirmed: its "still the same bus?" look passed (the last one, for this one), none to
    /// choose between, on its road and near its times, not picked by hand during the ride (that one is watched on its
    /// road), not taken by its timetable alone.
    private var rideConfirmed: Bool {
        guard let v = vehicle, let ok = sameOK, ok.tripId == v.tripId, ok.looks >= 1 else { return false }
        return cands.isEmpty && choosing.isEmpty && offRoad == 0 && farLooks == 0 && handLock == nil && stillOnAsk == nil
            && !byTimetable && !demo
    }

    /// A "still the same bus?" look on `v`: passed (counted on), or not (back to none).
    private func noteSameLook(_ v: Vehicle, passed: Bool) {
        if passed { sameOK = (v.tripId, sameOK?.tripId == v.tripId ? (sameOK?.looks ?? 0) + 1 : 1) } else { sameOK = nil }
        sameOKAt = passed ? Date() : nil
        applyGPS()
    }

    /// The far GPS tier for this leg now (`RideGPS.far`).
    private func rideFarNow() -> Bool {
        guard gpsPhase == .riding, !demo, let l = leg else { return false }
        let f = lastFix
        let input = RideGPS.Input(enabled: RideGPS.enabled(), asleep: phase == .sleeping, confirmed: rideConfirmed,
                                  metresToStop: metresToLegStop, accuracy: f?.horizontalAccuracy,
                                  fixAge: f.map { -$0.timestamp.timeIntervalSinceNow }, wakeMetres: gpsWakeMetres,
                                  isTrain: vehicle?.isTrain ?? (l.mode == .train), speed: currentSpeed,
                                  secondsToStop: (legArrival ?? legTo).map { $0.timeIntervalSinceNow },
                                  backstop: backstopHit, wasFar: rideFarOn,
                                  steady: MotionRules.steadyVehicle(Motion.shared.now(), now: Date()))
        return RideGPS.far(input)
    }

    /// (0.42.12) The vehicle you're on fits, for the rough tier: two "still the same one?" looks in a row passed for it
    /// (by your GPS or its own position: also one taken by its timetable), nothing to choose between, on its road, near
    /// its times, not picked by hand during the ride.
    private var rideFits: Bool {
        guard let v = vehicle, let ok = sameOK, ok.tripId == v.tripId, ok.looks >= 2 else { return false }
        return cands.isEmpty && choosing.isEmpty && offRoad == 0 && farLooks == 0 && handLock == nil && stillOnAsk == nil && !demo
    }

    /// (0.42.12) How often the ridden trip's live times are asked for: every 2 minutes far from the stop, 45 s near it
    /// (`RideNet`). (Its arrival for the time rule comes with them.)
    private var rideTripEvery: TimeInterval {
        let near = RideNet.near(secondsToStop: (legArrival ?? legTo).map { $0.timeIntervalSinceNow }, metresToStop: distance ?? metresToLegStop,
                                wakeMetres: gpsWakeMetres, awake: phase != .sleeping)
        return RideNet.tripEvery(near: near)
    }

    /// (0.42.12) The rough tier of a long ride now (`RideAccuracy`): 100 m, a fix every 300 m.
    private func rideReducedNow() -> Bool {
        guard gpsPhase == .riding, phase == .sleeping, !demo, leg != nil else { return false }
        let f = lastFix
        let now = Date()
        // (the leg's age from when its vehicle was found: getting on keeps the best for 2 minutes)
        if vehicle?.tripId != reducedTrip { reducedTrip = vehicle?.tripId; reducedFoundAt = now }
        let since = max(legStart, reducedFoundAt)
        var i = RideAccuracy.Input(isTrain: legIsTrain, wakeMetres: gpsWakeMetres, legAge: now.timeIntervalSince(since))
        i.enabled = RideGPS.enabled()
        i.confirmed = rideFits
        i.confirmedAge = sameOKAt.map { now.timeIntervalSince($0) }
        i.metresToStop = metresToLegStop
        i.accuracy = f?.horizontalAccuracy
        i.fixAge = f.map { now.timeIntervalSince($0.timestamp) }
        i.speed = currentSpeed
        i.secondsToStop = (legArrival ?? legTo).map { $0.timeIntervalSince(now) }
        i.backstop = backstopHit
        i.wasReduced = rideReducedOn
        return RideAccuracy.tier(i) == .reduced
    }

    /// (0.42.12) Rough GPS while you wait at a change (`ChangeWait`): stood 3 minutes, the next one more than 3 minutes off.
    /// (0.42.25) The next leg's departures to keep the best GPS around (`ChangeWait.nearDeparture`): the planned one
    /// (by its live time when listed) and the first listed after you got there. Not every one listed: a bus every 10
    /// minutes would keep it the best all the time.
    private func changeDepartures() -> [Date] {
        var times: [Date] = []
        if let p = changePlanned { times.append(p.departure) }
        if let f = changeFirst { times.append(f.departure) }
        if let p = plannedRide(index + 1) { times.append(p.departure) }
        return times
    }

    private func changeLowNow() -> Bool {
        guard phase == .transfer, !demo, RideGPS.enabled() else { return false }
        let now = Date()
        var times = changeListed().map(\.departure)
        if let p = changePlanned { times.append(p.departure) }
        // (0.42.25) around a departure (3 min before to 10 min after: late, or listed by its planned time) the best GPS
        if ChangeWait.nearDeparture(changeDepartures(), now: now) { return false }
        let next = times.filter { $0 > now }.min()
        let moving = movedRecently || RideGuards.movingNow(recentFixes, now: now)
        return ChangeWait.low(standingFor: transferAnchor.map { now.timeIntervalSince($0.since) },
                              nextIn: next.map { $0.timeIntervalSince(now) }, moving: moving,
                              inVehicle: MotionRules.inVehicle(Motion.shared.now()))
    }

    /// (0.42.12) The rough tiers' lines in the ride log, and a look every 30 s besides the fixes while far, rough or at
    /// a change (time brings the stop, or the next departure, near without a new fix).
    private func noteSaverTiers(reduced: Bool, changeLow: Bool) {
        if reduced != rideReducedOn {
            rideReducedOn = reduced
            let mins = (legArrival ?? legTo).map { " · \(Int(($0.timeIntervalSinceNow / 60).rounded())) min" } ?? ""
            rideLog(reduced ? "gps · rough on a long ride, the vehicle confirmed: 100 m, every 300 m (\(FieldFormat.metres(metresToLegStop)) from the stop\(mins))"
                            : "gps · rough off: the best again (\(FieldFormat.metres(metresToLegStop)) from the stop\(mins))",
                    once: "reduced|\(reduced)", every: 60)
        }
        if changeLow != changeLowOn {
            changeLowOn = changeLow
            rideLog(changeLow ? "gps · waiting at a change: 100 m, every 100 m, until 3 min before the next one"
                              : "gps · the best again at the change", once: "changeLow|\(changeLow)", every: 60)
        }
        // (power P3, 2.1) also while rough at the first stop: time alone brings its 3 minutes before the leg leaves
        let wanted = !demo && (rideFarOn || rideReducedOn || phase == .transfer || firstStopLowOn || roughAtFirstStop)
        guard wanted else { farTask?.cancel(); farTask = nil; return }
        guard farTask == nil else { return }
        farTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(RideAccuracy.lookEvery * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                self.applyGPS()
                self.firstStopTick()
            }
        }
    }

    /// (power P3 review, 2.1) Waiting at the first stop on a rough tier (`firstStopLowOn`, or Motion's own wait), standing
    /// still: hardly a fix comes, and the ride's network tick runs on fixes (`handle`). So its 30 s look also runs the
    /// tick's work when one is due (`RideTick.due`), as `beatStep` does while something is shared: the departures at the
    /// stop (the live departure the rough wait itself reads), another bus at it, the train's platform, the planned next
    /// ride, the waiting Live Activity. Nothing here reads or writes a wake input.
    private var roughAtFirstStop: Bool { phase == .sleeping && index == 0 && waitingToBoard && vehicle == nil && (firstStopLowOn || waitLowOn) }

    private func firstStopTick() {
        guard !demo, roughAtFirstStop else { return }
        let now = Date()
        guard RideTick.due(last: lastNetTick, now: now) else { return }
        lastNetTick = now
        onNetTick?()
        if handLock == nil { Task { await loadUpcoming() }; checkOtherAtStop() }
        noteNetwork(); refreshPlannedNext(); updateChangeGuide()
        refreshEta(force: false)
        pushActivity(force: false)
        if now.timeIntervalSince(lastWatchCheck) >= 59 { lastWatchCheck = now; Task { await WatchStore.shared.check() } }
    }

    /// (power P3, 2.1, ios-gps-L6; Android and-gps-L6) Rough GPS while you wait at the trip's FIRST stop, as at a change
    /// (`GoGPS.firstStop`, docs/power-save-vectors.json `goGPS.firstStop`): the first leg, nothing found or picked yet,
    /// asleep, its look for the one you get on running, "Save battery on long rides" on; you stood 3 minutes by your
    /// fixes (`firstStopAnchor`), the leg leaves (live, else planned) more than 3 minutes from now, no fix or Motion &
    /// Fitness says you move or ride, and the leg's stop is more than the wake distance and 2 km away. The best again at
    /// once on any of those, and from 3 minutes before it leaves (a 30 s look: `noteSaverTiers`, which also runs the
    /// ride's network tick then: `firstStopTick`). Nothing it decides reads or writes a wake input. (P3 review) The leg's
    /// alarm may ring on any good fix while asleep (`handle`, `wakeFire`), with no vehicle found: its safety here is the
    /// leg's stop more than the wake distance and 2 km away (`GoGPS.firstStopRoom`), the wait ending once you are 2 km
    /// from the first stop (`waitingToBoard`), and the best GPS back on any move: a good fix's move or speed, a bus or
    /// train's speed by any fix, rough ones too (`VehicleSpeed.suspect`), walking or a vehicle by Motion.
    private func firstStopLowNow() -> Bool {
        guard phase == .sleeping, !demo, index == 0, waitingToBoard, detectTask != nil, RideGPS.enabled(),
              let p = plannedRide(0) else { return false }
        let now = Date()
        let departIn: TimeInterval = liveDeparture(of: p, leg: 0).at.timeIntervalSince(now)
        // (P3 review) rough fixes in a bus or train are often worse than 150 m: their speed between them counts too
        let moving: Bool = movedRecently || RideGuards.movingNow(recentFixes, now: now)
            || VehicleSpeed.suspect(speedFixes, now: now) || MotionRules.afoot(Motion.shared.now())
        return GoGPS.firstStop(standingFor: firstStopAnchor.map { now.timeIntervalSince($0.since) }, departIn: departIn,
                               moving: moving, inVehicle: MotionRules.inVehicle(Motion.shared.now()),
                               metresToStop: metresToLegStop, wakeMetres: gpsWakeMetres)
    }

    /// The rough GPS while you wait for the one you get on (`MotionRules.waitLow`, 0.33): at a leg's first stop with
    /// nothing found yet, or at a change; Motion & Fitness says you stand or walk about, and your fixes don't move.
    private func waitLowNow() -> Bool {
        guard !demo, Motion.shared.usable else { return false }
        let fixesMove = movedRecently || RideGuards.movingNow(recentFixes, now: Date())
        if phase == .transfer, let n = legs[safe: index + 1], let f = lastFix {
            // (0.42.25) not around the next leg's departure: a standing coarse GPS gives no fix to see it leave by
            if ChangeWait.nearDeparture(changeDepartures(), now: Date()) { return false }
            let d = f.distance(from: CLLocation(latitude: n.to.coordinate.latitude, longitude: n.to.coordinate.longitude))
            return MotionRules.waitLow(waiting: true, motion: Motion.shared.now(), movingByFixes: fixesMove, metresToStop: d,
                                       wakeMetres: WakeRule.gpsWakeMetres(wakeMetres: km(for: n) * 1000, effectiveWake, isTrain: n.mode == .train))
        }
        return MotionRules.waitLow(waiting: waitingToBoard && detectTask != nil, motion: Motion.shared.now(), movingByFixes: fixesMove,
                                   metresToStop: metresToLegStop, wakeMetres: gpsWakeMetres)
    }

    /// "motion: walking (high)", for the ride log.
    private var motionWords: String {
        guard let m = Motion.shared.now() else { return Motion.shared.on ? "motion: nothing yet" : "motion off" }
        return "motion: \(m.kind.rawValue) (\(m.confidence))"
    }

    /// Motion & Fitness said something new (0.33): during a trip, a line in the ride log; "automotive" while you wait
    /// for the one you get on (at its stop, or at a change) looks for it at once; and the GPS as it should be now.
    private func motionChanged() {
        // (power P2) Fastest trip: walking, standing or in a vehicle sets its GPS (`goWalkNow`), at once
        if phase == .idle, going, !demo { applyGPS(); return }
        // (power P3, 2.3) the look after leaving a station: "automotive" brings the best GPS back at once
        if phase == .idle, watchLeft != nil, !demo { applyGPS(); return }
        guard phase != .idle, !demo else { return }
        let m = Motion.shared.now()
        let v = MotionRules.inVehicle(m)
        defer { motionVehicle = v }
        if let m { rideLog("motion · \(m.kind.rawValue) (\(m.confidence))", once: "motion|\(m.kind.rawValue)", every: 120) }
        if v, !motionVehicle, detectTask != nil, waitingToBoard || phase == .transfer {
            rideLog("motion · automotive: looking for the one you're on now", once: "motionKick", every: 30)
            wakeDetect()
        }
        applyGPS()
    }

    /// The detect loop's wait between looks: `seconds`, or less once `wakeDetect` says to look now.
    private func detectPause(_ seconds: TimeInterval) async {
        detectWakeN += 1
        let id = detectWakeN
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            if let old = detectWake { old.c.resume() }
            detectWake = (id, c)
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                self?.wakeDetect(id)
            }
        }
    }

    /// The detect loop looks now (nil), or the pause `id` is over.
    private func wakeDetect(_ id: Int? = nil) {
        guard let w = detectWake, id == nil || w.id == id else { return }
        detectWake = nil
        w.c.resume()
    }

    /// Fastest trip's rough GPS now: you leave more than 3 minutes from now (P2: 12), standing (`GoGPS`).
    private func goCoarseNow() -> Bool {
        guard going, phase == .idle, !demo, let b = GoStore.shared.best else { return false }
        let fixes = samples.map { Fix($0) }
        // (0.42.21) maybe on a bus or train (a fix's own speed, or rough fixes far apart): the best GPS at once, so the
        // next half minute decides. Rough GPS in a train said "standing" and kept itself rough for as long as you had
        // long to go (30 November, on a train past Kleinder-Liempde with the walk to Boxtel on screen).
        let now = Date()
        let suspect: Bool = VehicleSpeed.suspect(fixes, now: now)
        if suspect { rideLog("gps · bus or train speed suspected: the best GPS", once: "goSuspect", every: 300) }
        // (power P3, 2.1, ios-gps-L1) Motion & Fitness saying, sure of it, that you walk, run, cycle or are in a vehicle:
        // not standing, whatever the rough fixes say (they keep "standing" for some 200 m of walking)
        let m: MotionNow? = Motion.shared.now()
        let standing: Bool = GoGPS.standing(fixes, now: now) && !MotionRules.afoot(m) && !MotionRules.inVehicle(m)
        // (power P2 review) by the rule the shared vectors pin (`GoGPS.rough`, docs/power-save-vectors.json `goGPS`;
        // Android's the same)
        return GoGPS.rough(leaveIn: b.start.timeIntervalSinceNow, standing: standing, suspect: suspect)
    }

    /// (power P2, 1.7, ios-gps-L7) Fastest trip while you walk to the stop: 10 m GPS every 15 m (`GoGPS.walking`); the
    /// best at once on a bus or train's speed (`VehicleSpeed.suspect`) or when Motion & Fitness says automotive.
    private func goWalkNow() -> Bool {
        guard going, phase == .idle, !demo else { return false }
        let fixes = samples.map { Fix($0) }
        let now = Date()
        let m = Motion.shared.now()
        return GoGPS.walking(fixes, now: now, afoot: MotionRules.afoot(m), inVehicle: MotionRules.inVehicle(m),
                             suspect: VehicleSpeed.suspect(fixes, now: now))
    }

    /// Fastest trip looked again: its GPS as it should be now (the time to leave comes nearer without a new fix).
    func goGPSCheck() { if phase == .idle { applyGPS() } }

    /// (power P3, 2.3, ios-gps-L4) The look after leaving one of your stations on rough GPS now: its looks have gone
    /// rough (`RegionLookGPS.step`: on foot by Motion 3 looks in a row), and (`RegionLookGPS.hold`, each fix and each
    /// word from Motion) Motion still says, sure of it, walking, running or cycling, no fix says bus speed, no bus or
    /// train's speed suspected; else the best at once, and the look gets its extra looks. Motion off or unsure: the best,
    /// as before. Not with Fastest trip open (its own GPS rules).
    private func regionRoughNow() -> Bool {
        guard phase == .idle, watchLeft != nil, !going, !demo else { return false }
        guard regionGPS.rough else { return false }
        let fixes: [Fix] = speedFixes
        let now = Date()
        let m = Motion.shared.now()
        regionGPS = RegionLookGPS.hold(regionGPS, afoot: MotionRules.afoot(m),
                                       wakes: RegionLookGPS.wakes(motion: m, fixes: fixes, now: now, suspect: VehicleSpeed.suspect(fixes, now: now)))
        return regionGPS.rough
    }

    /// (power P3, 2.3) One look of the look after leaving a station (`RegionLookGPS.step`), after its ask: `found`, the
    /// matcher had a bus or train for you. Then its GPS as it should be now.
    private func regionLookStep(found: Bool) {
        let fixes: [Fix] = speedFixes
        let now = Date()
        let m = Motion.shared.now()
        let wakes: Bool = found || RegionLookGPS.wakes(motion: m, fixes: fixes, now: now, suspect: VehicleSpeed.suspect(fixes, now: now))
        regionGPS = RegionLookGPS.step(regionGPS, afoot: MotionRules.afoot(m), wakes: wakes)
        applyGPS()
    }

    /// (power P3, 2.3) The region look's rough GPS in the ride log, and Motion's live updates while that look runs, so
    /// "automotive" brings the best GPS back at once (`motionChanged`). Live updates come from the motion coprocessor,
    /// which runs anyway.
    private func noteRegionLook(rough: Bool) {
        if rough != regionRoughOn {
            regionRoughOn = rough
            rideLog(rough ? "gps · leaving on foot 3 looks (motion): 100 m, every 50 m, the best again at bus speed or standing"
                          : "gps · the look after leaving: the best (\(motionWords))\(regionGPS.woke ? ", 2 more looks" : "")",
                    once: "regionRough|\(rough)", every: 60)
        }
        let wantMotion: Bool = phase == .idle && watchLeft != nil && !demo
        if wantMotion != regionMotionOn {
            regionMotionOn = wantMotion
            Motion.shared.live(wantMotion, for: "region")
        }
    }

    /// The backstop for the far tier: a region around this leg's stop (its wake distance and 4 km more) while the far tier
    /// is on, so it's the best GPS again well before the wake point even if the fixes say otherwise. Needs "Always".
    private func updateBackstop(_ far: Bool) {
        let key: String? = far ? leg.map { "\(index)|\($0.to.key)|\(Int(gpsWakeMetres))" } : nil
        guard key != backstopKey else { return }
        for r in location.monitoredRegions where r.identifier == Self.backstopId { location.stopMonitoring(for: r) }
        backstopKey = nil
        guard let key, let l = leg, location.authorizationStatus == .authorizedAlways,
              CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        let radius = min(RideGPS.backstopRadius(wakeMetres: gpsWakeMetres), location.maximumRegionMonitoringDistance)
        let r = CLCircularRegion(center: l.to.coordinate, radius: radius, identifier: Self.backstopId)
        r.notifyOnEntry = true
        r.notifyOnExit = false
        location.startMonitoring(for: r)
        backstopKey = key
    }

    /// The region around the leg's stop was entered: the best GPS for the rest of the leg.
    private func backstopEntered() {
        guard gpsPhase == .riding, !backstopHit else { return }
        backstopHit = true
        rideLog("gps · backstop entered: the best again (\(FieldFormat.metres(metresToLegStop)) from the stop)")
        applyGPS()
    }

    /// The next leg's departures as listed just now, live: the first after you got there is latched, and it and the
    /// planned one follow their live times while they're listed (`TransferPolicy.firstListed`).
    /// `listFrom`: the time the list was asked from (older ones aren't in it because they're old, not cancelled).
    private func noteChangeList(listFrom: Date) {
        guard phase == .transfer, upcomingAsOf == nil, let since = changeSince else { return }
        let list = changeListed()
        changeFirst = TransferPolicy.firstListed(changeFirst, live: list, arrived: since, listFrom: listFrom)
        if let p = changePlanned { changePlanned = TransferPolicy.firstListed(p, live: list, arrived: since, listFrom: listFrom) }
    }

    /// The next leg's departures as listed now (not the cancelled ones).
    private func changeListed() -> [TransferPolicy.Listed] {
        guard let n = legs[safe: index + 1] else { return [] }
        return upcoming.filter { $0.from.key == n.from.key && !$0.trip.first.cancelled }
            .map { TransferPolicy.Listed(id: $0.trip.first.tripId, departure: $0.trip.first.departure) }
    }

    /// At a change with no ride an hour after the last one you could take (the latest of: you got there, the planned
    /// next one, the first listed after you got there, at their live times), while you've stood at the change for 10
    /// minutes: the trip ends, and says so. (Nothing rings at a change: the next leg's alarm comes only once you're on
    /// it.) True: it ended.
    private func endIfNoRide() -> Bool {
        let now = Date()
        guard phase == .transfer, let since = changeSince else { return false }
        let known = [changePlanned?.departure, changeFirst?.departure].compactMap { $0 }.max()
        guard TransferPolicy.giveUp(since: since, firstKnown: known, standingSince: transferAnchor?.since,
                                    listed: changeListed().map(\.departure), now: now) else { return false }
        let at = leg?.to.short ?? "the change"
        rideLog(FieldFormat.rideEnd("no ride an hour after the change"))
        let c = UNMutableNotificationContent()
        c.title = "Trip ended"
        c.body = "You didn’t get on at \(at) within the hour, so the trip has ended. Start it again when you go on."
        c.sound = .default
        c.userInfo = ["kind": "info"]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "trip-ended", content: c, trigger: nil)) { _ in }
        endTrip()
        return true
    }

    /// The Fastest trip screen opened or closed.
    func setGo(_ on: Bool) {
        going = on
        updateKeepAlive()
    }

    /// When the app comes back to the screen: start the Live Activity if a trip started by itself in the background.
    func appBecameActive() {
        Watchdog.shared.mark("coming back to the screen")
        always = location.authorizationStatus == .authorizedAlways
        Task { await NoticeLog.shared.collectDelivered() }       // off the lock screen, into the app's list
        WakeAlarm.stopRinging()                                   // the school alarm still ringing: you're up (0.24.6)
        Task { await SchoolAlarm.shared.refresh() }               // the timetable may have changed: plan again (5 minutes apart at most)
        Morning.shared.checkAfterAlarm()                          // just woke up from the school alarm: the morning screen
        if let a = awaySince, Date().timeIntervalSince(a) > 30 * 60 { guessDirection = true }
        awaySince = nil
        followClock()
        if isRiding && activity == nil { startActivity() }
    }

    // MARK: location

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        NoticeSweep.soon()                                         // old notifications off the lock screen (once a minute)
        HereNow.note(loc)                                          // (0.57.0) search's bias in Germany
        Task { @MainActor in if !self.demo { DockWalker.shared.seen(loc); self.handle(loc) } }      // (0.54.9) the dock's walker
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let s = manager.authorizationStatus
        Task { @MainActor in
            self.locationDenied = (s == .denied || s == .restricted)
            self.always = s == .authorizedAlways
            self.updateWatching()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        let center = (region as? CLCircularRegion)?.center
        let id = region.identifier
        NoticeSweep.soon()
        Task { @MainActor in
            BatteryMeter.wake(.regionExit)                             // (0.56.0, power P1: counted only, behind the screen)
            self.onRegion?(id, false)
            // (School's exit watched only for "at school" (0.29) starts nothing: the trip sees only the exits it asked for)
            if id == RoleRegions.schoolId, !RoleRegions.exitStartsTrip(id, base: self.wantedRegions()) { return }
            self.leftRegion(id, center: center)
        }
    }

    /// A region iOS couldn't watch (it says so once): register them all again, at most every 10 minutes.
    nonisolated func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
        Task { @MainActor in
            guard Date().timeIntervalSince(self.lastRegionRetry) > 600 else { return }
            self.lastRegionRetry = Date()
            self.updateWatching(force: true)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        NoticeSweep.soon()
        let wake: WakeReason = region.identifier == Self.backstopId ? .backstop : .regionEnter
        Task { @MainActor in BatteryMeter.wake(wake) }                 // (0.56.0, power P1: counted only, behind the screen)
        if region.identifier == Self.backstopId { Task { @MainActor in self.backstopEntered() }; return }
        guard region.identifier == RoleRegions.schoolId else { return }
        let id = region.identifier
        Task { @MainActor in self.onRegion?(id, true) }
        Task { @MainActor in self.maybeAutoHome(CLLocation(latitude: Place.school.coordinate.latitude, longitude: Place.school.coordinate.longitude)) }
    }

    private func handle(_ loc: CLLocation) {
        // (0.32: Help improve Haltewekker › GPS points during rides, only when turned on and a trip runs; it only reads)
        if LogShareStore.shared.fixesOn { LogShareStore.shared.heard(loc, trip: self) }
        samples.append(loc)
        samples.removeAll { $0.timestamp < Date().addingTimeInterval(-240) }
        if phase == .finished, checkOutPending?.end == true, loc.speed >= 0 { checkOutLook(speed: loc.speed, sameVehicle: false) }   // (0.36)
        if loc.speed >= 0 {
            currentSpeed = loc.speed
            // (each new value redraws every screen that shows the trip: the home screen too, on every fix while idle)
            if SpeedPublish.worth(old: speed, new: loc.speed) { speed = loc.speed }
        }
        // A ride's network on one clock (0.20.7): whatever is due goes on the same 30 s tick, so the radio wakes once.
        let now = Date()
        let tick = (phase == .transfer || phase == .sleeping || phase == .awake) && RideTick.due(last: lastNetTick, now: now)
        if tick { lastNetTick = now; onNetTick?() }
        if phase == .transfer {
            transferAnchor = TransferPolicy.update(transferAnchor, with: Fix(loc))     // (standing at the change: for the hour's end)
            if tick { Task { await loadUpcoming() }; refreshPlannedNext(); updateChangeGuide(); checkOtherAtStop(); pushActivity(force: false) }
            // (0.42.4) the next train's platform at a change too (`WatchStore.check` asks at most once a minute)
            if tick { Task { await WatchStore.shared.check() } }
            applyGPS()                                    // (0.42.12: rough while you stand, the best when you move)
        }
        // Fastest trip: rough GPS while you stand with long to go, the best as soon as you move (`GoGPS`)
        if phase == .idle, going { applyGPS() }
        // (the look after leaving a station takes some 6 minutes: if it went without saying so, GPS doesn’t stay on for it)
        if phase == .idle, let w = watchLeft, Date().timeIntervalSince(w.at) > RegionLookGPS.endAfter(regionGPS) { watchLeft = nil; applyGPS() }
        // (power P3, 2.3) its GPS as it should be now: rough on foot, the best on a fix at bus speed
        else if phase == .idle, !going, watchLeft != nil { applyGPS() }
        if phase == .idle, !LineWatchStore.shared.watches.isEmpty, Date().timeIntervalSince(lastIdleMatch) > 20 {
            lastIdleMatch = Date()
            Task {
                let R = MatchRules.current()
                guard let m = await self.matchVehicle(mode: .bus) else { self.idleBest = nil; return }
                let watched = LineWatchStore.shared.watches.contains { $0.line == m.vehicle.line }
                if watched && (m.cost < R.oneLookWatched || self.idleBest == m.vehicle.tripId) { LineWatchStore.shared.boarded(line: m.vehicle.line); self.idleBest = nil }
                else { self.idleBest = m.vehicle.tripId }
            }
        }
        // (0.43.4) while it rings: the distance and the lock screen go on (they froze at the ring); at the stop the one
        // chime while you used the phone, never stopped, goes on as at the stop (a ring on repeat rings on until stopped)
        if case .alarm(let approach) = phase, let leg {
            let d = loc.distance(from: CLLocation(latitude: leg.to.coordinate.latitude, longitude: leg.to.coordinate.longitude))
            if loc.horizontalAccuracy >= 0 && loc.horizontalAccuracy < 250 { distance = d; accuracy = loc.horizontalAccuracy }
            // (0.54.21) a gentle one not acknowledged by the final distance rings as usual (`ArrivalAlert`)
            if approach, loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 250 { checkAlert() }
            pushActivity(force: false)
            return
        }
        guard let leg, phase == .sleeping || phase == .awake else { return }
        // (0.34) a good fix: where you are, and the end of any reckoning; on a ride its timer follows you meanwhile
        if DeadReckon.good(accuracy: loc.horizontalAccuracy) {
            lastGood = (loc.timestamp, loc.coordinate)
            if reckoning { reckoning = false; reckonFrom = nil; rideLog("reckon · good GPS again: where you are", once: "reckon-back") }
        }
        if vehicle != nil, !demo { startReckon() }
        startDistance = loc.distance(from: CLLocation(latitude: leg.from.coordinate.latitude, longitude: leg.from.coordinate.longitude))
        // (power P3, 2.1) waiting at the first stop: where you've stood since when, for its rough wait (`GoGPS.firstStop`)
        if phase == .sleeping, index == 0, waitingToBoard { firstStopAnchor = TransferPolicy.update(firstStopAnchor, with: Fix(loc)) }
        else { firstStopAnchor = nil }
        if vehicle == nil { if handLock == nil, tick { Task { await loadUpcoming() }; checkOtherAtStop() } }
        else if tick, now.timeIntervalSince(lastVehicleRefresh) >= rideTripEvery - 1 { lastVehicleRefresh = now; Task { await refreshVehicle() } }
        // (choosing between buses is doubt: on its own 12 s clock)
        if vehicle != nil, !cands.isEmpty, Date() >= candCheckAt { candCheckAt = Date().addingTimeInterval(12); Task { await resolveCandidates() } }
        else if vehicle != nil, cands.isEmpty, tick, now >= sameCheckAt.addingTimeInterval(-1) {
            sameCheckAt = now.addingTimeInterval(rideReducedOn ? 60 : 30)          // (0.42.12: a minute on the rough tier)
            Task { await checkSameBus() }
        }
        let d = loc.distance(from: CLLocation(latitude: leg.to.coordinate.latitude, longitude: leg.to.coordinate.longitude))
        distance = d
        // Further from this leg's stop than you've been, at train or bus speed (800 m when it's near, 2 km else): you're going
        // another way (past Boxtel to Den Bosch where it planned Eindhoven; on the 306 out of Den Bosch where it thought
        // you were on a bus into it). It looks at what you're really on, by the road, and plans the rest from it.
        if loc.horizontalAccuracy >= 0 && loc.horizontalAccuracy < 150 {
            legClosest = min(legClosest ?? d, d)
            let gap: Double = (legClosest ?? d) < 3000 ? 800 : 2000
            if !awayLooked, !demo, route?.single == nil, HandLock.autoSwitch(handLock, leg: index), let c = legClosest, d > c + gap, LiveStore.movingFix(loc) {
                awayLooked = true
                Task { await self.wrongWay(loc) } // TC: edit S7
            }
        }
        if loc.horizontalAccuracy >= 0 && loc.horizontalAccuracy < 250 { maxDistance = max(maxDistance ?? 0, d) }
        accuracy = loc.horizontalAccuracy
        let good = loc.horizontalAccuracy >= 0 && loc.horizontalAccuracy < 250
        if good, legStartMetres == nil { legStartMetres = d }
        noteSpeed(loc)
        if good { reconcileEta(at: GeoPoint(loc.coordinate)) }           // (0.54.21) the time shown, by the distance left
        // The distance rule as it always was; by time (0.33) also the time rule, whichever comes first (`WakeRule`).
        // Within 20 s of the leg's start either one wakes it silently, as a leg that starts inside its wake distance.
        if phase == .sleeping && good, let fire = wakeFire(loc, metres: d) {
            // (0.42.3) a short leg doesn't ring; nothing rings in a leg's first minute (`ShortLeg.onFire`)
            let age: TimeInterval = Date().timeIntervalSince(legStart)
            let short: Bool = legIsShort
            switch ShortLeg.onFire(legAge: age, short: short) {
            case .quiet:
                // (a short leg: no alarm at the start, a quiet word a stop before, the announcement at the stop)
                quietLeg = true; phase = .awake; forceArrival = true  // (0.57.0: quiet first, `RingRule.quietRing`)
                if short { rideLog(FieldFormat.rideShort(spanMetres: legSpan, wakeMetres: wakeKm * 1000, after: age)) }
                else { rideLog(FieldFormat.rideWake(startedMetres: d, after: age)) }
            case .wait:
                rideLog(FieldFormat.rideRingHeld(legAge: age, metres: d), once: "ring-held|\(index)", every: 120)
            case .ring:
                ring(approach: true, why: WakeRule.log(fire), fire: fire)
            }
        } else if phase == .awake && d <= arriveM && loc.horizontalAccuracy <= 600 {
            // (0.42.3) a quiet leg is at its stop only after its first minute, and nearer (`ShortLeg.mayArrive`)
            let early: Bool = quietLeg && !ShortLeg.mayArrive(legAge: Date().timeIntervalSince(legStart), metres: d, startedMetres: legStartMetres)
            if early {
                rideLog("arrive · not yet: \(Int(d.rounded())) m from the stop of a short leg", once: "arrive-early|\(index)", every: 60)
            } else if ringAtStop || forceArrival { arrive() } else { legDone(why: "by GPS, quietly") }
        } else if case .alarm(approach: true) = phase, d <= arriveM, loc.horizontalAccuracy <= 600 {
            noteWakeOutcome(arrivedRinging: true)         // (0.39) there before you stopped it: next time a little earlier
            // (0.42.9) the one chime while you used the phone, never stopped: at the stop it goes on as before (the
            // announcement, or the leg ends quietly); a ring on repeat rings on until you stop it
            if ringInUse {
                ringInUse = false
                sound.stop(); cancelAgain()
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [WristNotice.alarmId])
                if ringAtStop || forceArrival { arrive() } else { legDone(why: "by GPS, quietly") }
            }
        }
        if phase == .sleeping { checkGetReady() }         // (0.39) "Get ready" one stop before yours
        if phase == .awake, quietLeg { checkShortNotice(metres: d) }    // (0.42.3) "Get off at the next stop"
        applyGPS()                                        // (far from the stop, or the best again: `RideGPS`)
        if tick { noteNetwork(); refreshPlannedNext(); updateChangeGuide() }
        if tick { refreshEta(force: false) }
        pushActivity(force: false)
        if tick, now.timeIntervalSince(lastWatchCheck) >= 59 { lastWatchCheck = now; Task { await WatchStore.shared.check() } }
    }

    /// Your speed for the time rule, from a good fix (`SpeedSmoother`).
    private func noteSpeed(_ loc: CLLocation) {
        guard loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 100 else { return }
        let f = Fix(loc)
        if let v = SpeedSmoother.reading(f, previous: lastSpeedFix) { smoother.add(v, at: f.t) }
        lastSpeedFix = f
    }

    /// What rings this leg now, from a good fix `metres` from its stop (`WakeRule.decide`; nil: nothing yet).
    private func wakeFire(_ loc: CLLocation, metres d: Double) -> WakeRule.Fire? {
        let train = legIsTrain
        let w = wakeKm * 1000
        let wake = effectiveWake                          // (0.39: a little earlier where it learned that)
        // (further than the time rule ever rings from: only the distance rule could, and it doesn't)
        if d > w, wake.by == .distance || d > WakeRule.reach(isTrain: train, minutes: wake.minutes(isTrain: train)) { return nil }
        let now = Date()
        let input = WakeRule.Input(by: wake.by, minutes: wake.minutes(isTrain: train), isTrain: train, metres: d,
                                   routeMetres: RouteLeft.metres(from: GeoPoint(loc.coordinate), along: wakeRoute), wakeMetres: w,
                                   liveArrival: wakeLive?.arrival, liveAge: wakeLive.map { now.timeIntervalSince($0.at) },
                                   speed: smoother.speed(now: loc.timestamp), fromStartMetres: startDistance, now: now)
        return WakeRule.decide(input)
    }

    /// The vehicle's own answer (asked `at`): your stop's live arrival for the time rule, and its road from where you got
    /// on to your stop for the distance left along it. Not live (timetable only): no arrival, the road still counts.
    private func noteWakeTrip(_ t: LiveTrip, at: Date) {
        guard let l = leg, t.stops.count >= 2 else { return }
        alongTrip = vehicle.map { (owner: $0.tripId, trip: t) }      // (travel S4) its calls' metres along its road
        alongFix = nil
        func d(_ i: Int, _ c: CLLocationCoordinate2D) -> Double { Geo.metres(GeoPoint(t.stops[i].coordinate), GeoPoint(c)) }
        guard let mine = t.stops.indices.min(by: { d($0, l.to.coordinate) < d($1, l.to.coordinate) }), d(mine, l.to.coordinate) < 1500 else {
            wakeLive = nil; wakeRoute = []; etaTripReset()
            return
        }
        let before = t.stops.indices.filter { $0 < mine }
        let board = before.min(by: { d($0, l.from.coordinate) < d($1, l.from.coordinate) }).flatMap { d($0, l.from.coordinate) < 1500 ? $0 : nil } ?? 0
        wakeRoute = t.road(from: t.metres(ofStop: board), to: t.metres(ofStop: mine)).map { GeoPoint($0) }
        wakeLive = t.live ? t.arrival(mine).map { (arrival: $0, at: at) } : nil
        // (travel S1b) whose answer this is, and which of its stops is yours
        wakeLiveOwner = vehicle?.tripId; wakeLiveStop = TravelSnap.pass(of: mine, in: t.stops.map { GeoPoint($0.coordinate) })
        wakeLiveSaved = false
        noteEtaTrip(t, board: board, mine: mine)
    }

    // MARK: alarm + announcement

    /// At the stop: the jingle and the announcement once, and a notification. The leg ends by itself: no second alarm.
    private func arrive() {
        let place = leg?.to.short
        let text = announcement(approach: false)
        let then = nextText
        legDone(why: "by GPS")
        sound.chime(announcement: text)
        let c = UNMutableNotificationContent()
        let t = WristNotice.arrived(stop: place, then: then, finished: phase == .finished)
        c.title = t.title
        c.body = t.body
        c.sound = sound.quietNow ? nil : .default         // no headphones: no ding for the whole train
        c.interruptionLevel = .timeSensitive
        c.userInfo = ["kind": "ok"]
        tripNotice(c, .arrived, category: WristNotice.tripCategory)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: NoticeExpiry.arrivedId, content: c, trigger: nil)) { _ in }
    }

    private func announcement(approach: Bool) -> String? {
        guard announce, let leg else { return nil }
        let place = leg.mode == .train && !leg.to.spoken.contains("station") && !leg.to.spoken.contains("Central") ? "\(leg.to.spoken) station" : leg.to.spoken
        let veh = leg.mode == .train ? "train" : "bus"
        return approach ? "Attention please. We are now approaching \(place). Please get ready to leave the \(veh)."
                        : "Arriving at \(place). This is your stop. Please leave the \(veh) here."
    }

    /// (0.42.9) Every ring rings the same way (`RingShow`): the ringing state with Stop on the lock screen, the alarm's
    /// own notification, the alarm card in the app. No headphones, vibration only.
    /// (0.54.21) How loud by whether you're clearly awake (`ArrivalAlert`, docs/arrival-alert-vectors.json): the app in
    /// front, a haptic and the card; unlocked, a notification with its normal sound; locked, the full alarm as always. A
    /// gentle one not acknowledged in 60 s (or by the final distance, or locked meanwhile) rings as usual. A stop you
    /// acknowledged never rings again on this trip.
    /// (0.57.0) `learn`: false for the time ring before a German stop, which is no sample for the adaptive wake-up (its
    /// learned minutes act on Dutch rides too, and a ring by a planned time on a late train would teach the wrong room).
    private func ring(approach: Bool, why: String = "approach", fire: WakeRule.Fire? = nil, learn: Bool = true) {
        if approach, let k = legStopKey, ackedStops.contains(k) {
            rideLog("alert · not again: acknowledged for this stop · \(why)", once: "acked|\(k)", every: 120)
            phase = .awake
            pushActivity(force: true)
            return
        }
        var secs: Double?
        if case .time(_, _, let s)? = fire { secs = s }
        let a: ArrivalAlert.Input = ArrivalAlert.Input(screen: alertScreen(), gentleWhenAwake: quietWhenInUse && !demo, acked: false,
                                                       metres: distance, startedMetres: distance)
        let level: ArrivalAlert.Level = ArrivalAlert.decide(a)
        rideLog(ArrivalAlert.why(a, level: level) + " · " + why)
        alertApproach = approach
        alertTask?.cancel(); alertTask = nil
        if level.gentle {
            gentleRing(approach: approach, level: level, why: why, secs: secs, learn: learn)
            return
        }
        alertLevel = .full; alertSince = nil
        // (0.43.4) the sound in one pure place (`RingRule`, docs/ring-vectors.json)
        let input: RingRule.Input = ringInput(inUse: false)
        let decision: RingRule.Decision = RingRule.decide(input)
        let quiet: Bool = RingRule.quiet(input)
        let kind: RingShow.Kind = decision.kind
        let how: String = quiet ? ", no headphones: vibration only" : ""
        rideLog(FieldFormat.rideRing(why + how + ", ringing on the lock screen", metres: distance,
                                     legAge: Date().timeIntervalSince(legStart), started: legStartMetres))
        setBackup(0)
        phase = .alarm(approach: approach)
        ringInUse = false
        if approach, !demo, learn { ringNote = (Date(), legIsTrain, nil) }      // (0.39) for the adaptive wake-up
        sound.ring(announcement: announcement(approach: approach))
        postRingNotice(approach: approach, secs: secs, kind: kind, gentle: false)
        pushActivity(force: true)
        scheduleAgain(approach: approach, secs: secs)
    }

    /// (0.37.1) The ring's own notification: short and the stop first, for a glance at a paired Apple Watch ("Get off at
    /// Breda · 2 min"); its Stop alarm stops it. Gentle (0.54.21): "Get off at … · next stop", its normal sound.
    private func postRingNotice(approach: Bool, secs: Double?, kind: RingShow.Kind, gentle: Bool) {
        let t = WristNotice.ring(approach: approach, stop: leg?.to.short, soon: soonText(secs), inUse: gentle)
        let c = UNMutableNotificationContent()
        c.title = gentle && approach ? ArrivalAlert.cardTitle(stop: leg?.to.short ?? "your stop") : t.title
        c.body = DoorSide.withLine(t.body, doorLine)      // (0.42.11) "Exit on the left · platform 4"
        c.sound = sound.quietNow ? nil : .default         // no headphones: it buzzes instead
        c.interruptionLevel = .timeSensitive
        c.userInfo = ["kind": "go"]
        tripNotice(c, .alarm, category: RingShow.category(kind))
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: RingShow.notificationId(kind) ?? WristNotice.alarmId, content: c, trigger: nil))
    }

    /// (0.54.21) You're clearly awake: no alarm. The app in front, a strong haptic and the card ("Get off at … · next
    /// stop", Got it); unlocked, a time-sensitive notification with its normal sound. Watched every 5 s (and on each
    /// fix) for when it has to ring as usual after all (`checkAlert`).
    private func gentleRing(approach: Bool, level: ArrivalAlert.Level, why: String, secs: Double?, learn: Bool = true) {
        rideLog(FieldFormat.rideRing(why + ", \(level.name): no alarm, as usual if not acknowledged in \(Int(ArrivalAlert.escalateAfter)) s",
                                     metres: distance, legAge: Date().timeIntervalSince(legStart), started: legStartMetres))
        setBackup(0)
        phase = .alarm(approach: approach)
        ringInUse = false
        alertLevel = level
        alertSince = Date()
        alertStartMetres = distance
        if approach, !demo, learn { ringNote = (Date(), legIsTrain, nil) }
        if level == .inApp { strongHaptic() } else { postRingNotice(approach: approach, secs: secs, kind: .phoneInUse, gentle: true) }
        pushActivity(force: true)
        alertTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, !Task.isCancelled, self.checkAlert() else { return }
            }
        }
    }

    /// (0.54.21) A gentle wake-up as things are now (`ArrivalAlert.decide`): the app gone behind, a notification; not
    /// acknowledged in time, by the final distance, or locked meanwhile, the full alarm. False: nothing to watch any more.
    @discardableResult private func checkAlert() -> Bool {
        guard alertLevel.gentle, case .alarm = phase else { return false }
        let a: ArrivalAlert.Input = ArrivalAlert.Input(screen: alertScreen(), gentleWhenAwake: quietWhenInUse && !demo, acked: false,
                                                       current: alertLevel, since: alertSince.map { Date().timeIntervalSince($0) },
                                                       metres: distance, startedMetres: alertStartMetres)
        let next: ArrivalAlert.Level = ArrivalAlert.decide(a)
        guard next != alertLevel else { return true }
        rideLog(ArrivalAlert.why(a, level: next) + " (was \(alertLevel.name))")
        if next == .full { escalate(); return false }
        alertLevel = next
        if next == .notify { postRingNotice(approach: alertApproach, secs: nil, kind: .phoneInUse, gentle: true) }
        pushActivity(force: true)
        return true
    }

    /// (0.54.21) The gentle one wasn't acknowledged: it rings as usual (the sound by the headphone rules), with its
    /// repeat after 30 s.
    private func escalate() {
        alertTask?.cancel(); alertTask = nil
        alertLevel = .full
        let full: RingRule.Decision = RingRule.full(ringInput(inUse: false))
        rideLog(FieldFormat.rideRing("not acknowledged: rings as usual" + (full.kind == .headphonesQuiet ? ", no headphones: vibration only" : ""),
                                     metres: distance, legAge: Date().timeIntervalSince(legStart), started: legStartMetres))
        sound.ring(announcement: announcement(approach: alertApproach))
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [WristNotice.alarmId])
        postRingNotice(approach: alertApproach, secs: nil, kind: full.kind, gentle: false)
        pushActivity(force: true)
        scheduleAgain(approach: alertApproach, secs: nil)
    }

    /// (0.54.21) The app in front (the screen on), unlocked with it behind, or locked (or the screen off).
    private func alertScreen() -> ArrivalAlert.Screen {
        if UIApplication.shared.applicationState == .active { return .foreground }
        return phoneInUse() ? .unlocked : .locked
    }

    /// (0.54.21) A strong haptic in the app, three times.
    private func strongHaptic() {
        let n = UINotificationFeedbackGenerator()
        n.notificationOccurred(.warning)
        for k in 1...2 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45 * Double(k)) { UIImpactFeedbackGenerator(style: .heavy).impactOccurred() }
        }
    }

    /// (0.54.21) This leg's stop as a key (`ArrivalAlert.stopKey`).
    private var legStopKey: String? { leg.map { ArrivalAlert.stopKey(lat: $0.to.coordinate.latitude, lon: $0.to.coordinate.longitude) } }

    /// What the ring rule goes by now (`RingRule.Input`).
    private func ringInput(inUse: Bool) -> RingRule.Input {
        RingRule.Input(inUse: inUse, quietWhenInUse: quietWhenInUse, headphonesOnly: headphonesOnly, headphonesIn: AlarmSound.privateOutput(),
                       loudThisRide: loudThisRide, outLoudLater: outLoudLater, demo: demo)
    }

    /// How soon, as the title says it: by the time rule's seconds, else the distance.
    private func soonText(_ secs: Double?) -> String { secs.map(WristNotice.minutes) ?? Fmt.distance(distance ?? 0) }

    /// The trip's notifications: grouped per trip, the ringing ones on top, and their Stop alarm button (0.37.1).
    private func tripNotice(_ c: UNMutableNotificationContent, _ kind: WristNotice.Kind, category: String) {
        c.categoryIdentifier = category
        c.threadIdentifier = WristNotice.thread(tripStart: tripStart)
        c.relevanceScore = WristNotice.relevance(kind)
    }

    /// (0.37.1) The alarm's notification once more after 30 s while it still rings, so a paired Apple Watch taps your
    /// wrist again. Only for that same alarm (a new ring, Stop alarm or the leg ending cancels it), and only once.
    private func scheduleAgain(approach: Bool, secs: Double?) {
        cancelAgain()
        ringSerial += 1
        let serial = ringSerial, rangAt = Date()
        againTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(WristNotice.againAfter * 1_000_000_000))
            guard let self, !Task.isCancelled, self.ringSerial == serial else { return }
            let ringing: Bool = { if case .alarm(let a) = self.phase { return a == approach }; return false }()
            guard WristNotice.againDue(rangAt: rangAt, now: Date(), stillRinging: ringing, sent: self.againSent) else { return }
            self.againSent = true
            let t = WristNotice.ring(approach: approach, stop: self.leg?.to.short, soon: self.soonText(WristNotice.secsAtAgain(secs)), again: true)
            let c = UNMutableNotificationContent()
            c.title = t.title
            c.body = t.body
            c.sound = self.sound.quietNow ? nil : .default
            c.interruptionLevel = .timeSensitive
            c.userInfo = ["kind": "go"]
            self.tripNotice(c, .again, category: WristNotice.alarmCategory)
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: WristNotice.againId, content: c, trigger: nil)) { _ in }
        }
    }

    private func cancelAgain() {
        againTask?.cancel(); againTask = nil
        againSent = false
    }

    /// Unlocked and in use. (Without a passcode the phone never says it's locked, so then it always rings.)
    private func phoneInUse() -> Bool {
        guard UIApplication.shared.isProtectedDataAvailable else { return false }
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    // MARK: the demo

    /// A pretend bus ride from `c`, two and a half minutes long, to try everything at home: the ring with the bus going round,
    /// the stops, the speed, your song, the alarm at the wake distance and again at the stop, and arriving.
    func startDemo(from c: CLLocationCoordinate2D?, line: String = "300") {
        guard phase == .idle else { return }
        let a = c ?? here ?? Place.home.coordinate
        let k = cos(a.latitude * .pi / 180)
        let total = 4600.0, secs = 150.0
        func along(_ m: Double) -> CLLocationCoordinate2D { .init(latitude: a.latitude + m * 0.3 / 110_540, longitude: a.longitude + m * 0.95 / (111_320 * k)) }
        let dn = RoleWords.current.demoNames          // (the corridor's villages to Den Bosch; off it made-up stops, 0.24)
        let names = dn.rideStops
        let now = Date()
        let stops = names.enumerated().map { i, n in
            TripStop(name: n, coordinate: along(total * Double(i) / Double(names.count - 1)), arrival: now.addingTimeInterval(secs * Double(i) / Double(names.count - 1)))
        }
        let end = along(total)
        let from = Place(key: "demo-from", name: "Your stop", short: "Your stop", ids: ["\(a.latitude),\(a.longitude)"], coordinate: a, spoken: "your stop")
        let to = Place(key: "demo-to", name: dn.rideEnd, short: dn.rideEndShort, ids: ["\(end.latitude),\(end.longitude)"], coordinate: end, spoken: dn.rideEndShort)
        demo = true
        start(RoutePlan(id: "demo", name: "Demo ride", station: to, custom: [Leg(mode: .bus, from: from, to: to)]),
              vehicle: Vehicle(tripId: "demo-\(line)", line: line, isTrain: false), backup: 0, stops: stops, how: "demo")
        location.stopUpdatingLocation()                     // the pretend ride doesn't use your GPS
        let t0 = Date()
        demoTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.demo, self.phase != .idle, self.phase != .finished else { return }
                let f = min(1.0, Date().timeIntervalSince(t0) / secs)
                let loc = CLLocation(coordinate: along(total * f), altitude: 0, horizontalAccuracy: 6, verticalAccuracy: 6,
                                     course: 75, speed: f >= 1 ? 0 : 14 + 4 * sin(f * 14), timestamp: Date())
                self.handle(loc)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    // MARK: notifications

    /// "Stop alarm" on the notification (or tapping it while it rings).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let id = response.notification.request.identifier, action = response.actionIdentifier
        // (0.42.18) "Was it full?": the answer, kept on this phone
        let busy: BusyBus.Report? = id.hasPrefix(BusyStore.idPrefix)
            ? BusyStore.report(action: action, info: response.notification.request.content.userInfo, at: Date()) : nil
        // (0.43.5) its body tapped: the question over whatever is open (the ride too)
        let busyRoute: BusyAsk.Route = BusyAsk.route(action: action, isBusyAsk: id.hasPrefix(BusyStore.idPrefix),
                                                     defaultAction: UNNotificationDefaultActionIdentifier, full: BusyStore.actionFull,
                                                     busy: BusyStore.actionBusy, fine: BusyStore.actionFine)
        let busyInfo = BusyStore.Prompt.from(response.notification.request.content.userInfo)
        // (improve A3) the underground change's Start next leg: which leg of which trip it was for (read here: the info
        // isn't Sendable)
        let nudgeLeg: Int? = id == Self.nextLegId ? (response.notification.request.content.userInfo["leg"] as? NSNumber)?.intValue : nil
        let nudgeTrip: Double? = id == Self.nextLegId ? (response.notification.request.content.userInfo["trip"] as? NSNumber)?.doubleValue : nil
        // (0.27) a friend's message: Friends opens at that chat
        if id.hasPrefix("friends-chat-"), action == UNNotificationDefaultActionIdentifier {
            FriendChats.tapped(response.notification.request.content.userInfo)
        }
        Task { @MainActor in
            // (Stop alarm from a paired Apple Watch comes here too, the phone still locked, 0.37.1)
            // (0.42.1: the rules in `AlarmStop`, the same with the phone locked, from the Watch, or in the app)
            let how: AlarmStop.Action = AlarmStop.action(action, open: UNNotificationDefaultActionIdentifier,
                                                         dismiss: UNNotificationDismissActionIdentifier)
            AlarmResponder.apply(AlarmStop.plan(id: id, action: how), trip: self)
            // (0.36) "claim money back from NS": NS's claim page
            if id.hasPrefix("nsclaim-"), action == UNNotificationDefaultActionIdentifier, let u = URL(string: DelayClaim.claimURL) {
                _ = await UIApplication.shared.open(u)
            }
            if let b = busy { BusyStore.shared.answered(b, how: "from the notification") }
            if busyRoute == .sheet, let p = busyInfo { BusyStore.shared.show(p) }
            if id == Self.stillOnId, action == "STILL_YES" || action == "STILL_PICK" {
                self.answerStillOn(yes: action == "STILL_YES", fromNotification: true)
            }
            if id == Self.whichTrainId, action == "TRAIN_A" || action == "TRAIN_B" {
                let k = action == "TRAIN_A" ? 0 : 1
                if let v = self.whichTrain[safe: k] { await self.answerWhichTrain(v.tripId, fromNotification: true) }
            }
            if id == Self.nextLegId, action == Self.nextLegAction { self.nextLegFromNotice(leg: nudgeLeg, trip: nudgeTrip) }
            done()
        }
    }

    /// With the app open: the alarm and platform alerts are already on screen; the rest pop up inside the app (with their
    /// sound), and stay in the notification list.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        let id = notification.request.identifier
        let c = notification.request.content
        let title = c.title, body = c.body, kind = Notices.kind(of: c.title, c.userInfo)
        let at = notification.date
        Task { @MainActor in NoticeLog.shared.add(key: id, title: title, body: body, kind: kind, at: at) }
        if id == WristNotice.alarmId || id == WristNotice.againId || id.hasPrefix("platform-") { done([]); return }
        // (improve A3, review) the underground change's question as the system's own banner, kept in the list: its Start
        // next leg action stays there (the ride screen shows "I'm off" until the leg ends)
        if id == Self.nextLegId { done([.banner, .list, .sound]); return }
        // in the app as a banner, with its sound; kept in the app's list instead of the notification centre
        Task { @MainActor in Notices.shared.show(title: title, body: body, kind: kind) }
        done([.sound])
    }

    func testAlarm() {
        let text = announce ? "This is a test. Attention please. We are now arriving at Breda station." : nil
        sound.ring(announcement: text)
        DispatchQueue.main.asyncAfter(deadline: .now() + 14) { [weak self] in if self?.phase == .idle { self?.sound.stop() } }
    }

    // MARK: backup alarm

    /// Rings after this many minutes even if GPS drops out (0 = off). (0.43.4) `RingRule.backupAtArrival` (-1, the
    /// default): 3 minutes after the leg's arrival at your stop instead, moved with its live time (`syncBackup`).
    private func setBackup(_ minutes: Int) {
        backupTask?.cancel(); backupTask = nil; backupAt = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["backup"])
        backupOnArrival = false
        // (0.57.0) the time ring before a German stop follows the leg's own backup: on unless it's off (a ring, a stop,
        // the trip's end and the demo set it off; a trip's start and each next leg on again)
        let hadBefore: Bool = beforeStopAt != nil
        beforeStopTask?.cancel(); beforeStopTask = nil; beforeStopAt = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [TripManager.beforeStopId])
        beforeStopOn = RingRule.backup(stored: minutes) != .off
        syncBeforeStop()
        if hadBefore, beforeStopAt == nil { rideLog("ring · by time before the stop: dropped") }
        switch RingRule.backup(stored: minutes) {
        case .off: return
        case .atArrival:
            backupOnArrival = true
            syncBackup()
        case .after(let m):
            scheduleBackup(at: Date().addingTimeInterval(Double(m) * 60), why: "backup", awakeToo: true)
        }
    }

    /// (0.43.4) The backup by the leg's arrival, as things stand: armed while this leg's wake-up is (asleep, not a
    /// quiet leg), at its arrival at your stop (live when known) plus 3 minutes; moved when that moves, gone when it
    /// rang, was stopped, or the leg ended or was switched.
    private func syncBackup() {
        syncBeforeStop()                                  // (0.57.0) before the guard: also with the backup by minutes
        guard backupOnArrival, !backupHold else { return }
        let wakeUp: Bool = phase == .sleeping && !quietLeg && leg != nil
        // (0.54.21) by the time reconciled with the distance left: never sooner than the prediction, later only once the
        // prediction is clearly impossible (8 December it rang 3 min after a stale 10:09, the bus still 2.9 km out)
        let to: Date? = RingRule.backupAt(.atArrival, arrival: rideEta ?? legTo ?? legArrival, legStart: legStart, now: Date(), wakeUp: wakeUp)
        guard RingRule.backupMoves(was: backupAt, to: to) || (to != nil && backupSoundSet != backupSoundNow) else { return }
        backupTask?.cancel(); backupTask = nil; backupAt = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["backup"])
        guard let to else { return }
        scheduleBackup(at: to, why: "backup, 3 min after the arrival", awakeToo: false)
    }

    /// Whether the backup's notification would sound now (headphones in, out loud this ride, or "Out loud if I don't
    /// stop it"), and as it was scheduled.
    private var backupSoundNow: Bool {
        RingRule.backupSound(headphonesOnly: headphonesOnly, headphonesIn: AlarmSound.privateOutput(), loudThisRide: loudThisRide, outLoudLater: outLoudLater)
    }
    private var backupSoundSet: Bool?

    private func scheduleBackup(at: Date, why: String, awakeToo: Bool) {
        backupAt = at
        let wait: TimeInterval = max(1, at.timeIntervalSinceNow)
        backupTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            // (by minutes also awake: a leg that started inside its wake distance has had no alarm yet; one that rang
            // cancelled this. By the arrival only while its wake-up is armed)
            guard let self, !Task.isCancelled, self.phase == .sleeping || (awakeToo && self.phase == .awake) else { return }
            self.ring(approach: true, why: why)
        }
        // A notification as well, in case iOS stops the app (a little after the ring in the app, which takes it back).
        let c = UNMutableNotificationContent()
        let t = WristNotice.backup(stop: leg?.to.short)
        c.title = t.title
        c.body = t.body
        // (0.42.9) without headphones, not out of the speaker (unless "Out loud if I don't stop it" is on, or out loud
        // this ride)
        let loud: Bool = backupSoundNow
        backupSoundSet = loud
        c.sound = loud ? .default : nil
        c.interruptionLevel = .timeSensitive
        c.userInfo = ["kind": "go"]
        tripNotice(c, .backup, category: RingShow.category(.backup))
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "backup", content: c,
                                                                     trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait + 15, repeats: false))) { _ in }
    }

    // MARK: (0.57.0, Berlin) OVapi's and NS's downloads in Germany

    /// Where you are for the live-feed rules: your last fix.
    private var feedsHere: GeoPoint? { lastFix.map { GeoPoint($0.coordinate) } }

    /// OVapi's and NS's downloads would be for nothing on this look (`LiveNeed.skipFeeds`): where you are is plainly
    /// German and so is this leg (its from and to, not an OpenOV trip). Then no hold on the feeds, no fetch and no train
    /// numbers asked; one thing Dutch or unknown keeps today's handling (a German leg has no vehicle in either feed).
    private var feedsSkip: Bool {
        var trips: [LiveNeed.Trip] = []
        if let l = leg {
            let id: String = vehicle?.tripId ?? plannedRide(index)?.tripId ?? ""
            trips.append(LiveNeed.Trip(tripId: id, stops: [l.from.liveStop, l.to.liveStop]))
        }
        // at a change the next leg's ride is looked for too: a German change onto a train to the Netherlands keeps the feeds
        if phase == .transfer, let n = legs[safe: index + 1] {
            trips.append(LiveNeed.Trip(tripId: plannedRide(index + 1)?.tripId ?? "", stops: [n.from.liveStop, n.to.liveStop]))
        }
        return LiveNeed.skipFeeds(place: feedsHere, trips: trips)
    }

    // MARK: (0.57.0, Berlin) the time ring before a German stop

    /// Its notification's identifier: taken off wherever the backup's is, and with it when the alarm is stopped.
    static let beforeStopId = "backup-early"

    /// (0.57.0) The time ring before a German stop, as things stand (`RingRule.beforeStop`): underground (the U-Bahn) there
    /// is no GPS and no vehicle feed, so without it the first ring would be the backup 3 minutes after the arrival. Armed
    /// while the leg's wake-up is, with the leg's backup on, for a plainly German stop only; at the backup's own arrival
    /// (read only) minus max(2 min, the wake distance at 25 m/s on a train, 10 m/s on a bus), so always before the backup.
    /// It rings as the backup's own timer does (`ring` while the leg sleeps), never by the short-leg path, and never
    /// writes the shown backup time. Dutch and Belgian stops: nothing changes.
    private func syncBeforeStop() {
        let l: Leg? = leg
        let p: PlannedRide? = plannedRide(index)
        let to: Date? = RingRule.beforeStop(german: l?.to.inGermany ?? false, sleeping: phase == .sleeping, awake: phase == .awake,
                                            quietLeg: quietLeg, hasLeg: l != nil, backupHold: backupHold, on: beforeStopOn,
                                            arrival: rideEta ?? legTo ?? legArrival, planned: p?.arrival, plannedDeparture: p?.departure,
                                            legStart: legStart, isTrain: l?.mode != .bus, wakeMetres: wakeKm * 1000, now: Date(),
                                            armed: beforeStopAt)
        guard RingRule.backupMoves(was: beforeStopAt, to: to) || (to != nil && beforeStopSoundSet != backupSoundNow) else { return }
        let was: Date? = beforeStopAt
        beforeStopTask?.cancel(); beforeStopTask = nil; beforeStopAt = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [TripManager.beforeStopId])
        guard let to else {
            if was != nil { rideLog("ring · by time before the stop: dropped") }
            return
        }
        let train: Bool = l?.mode != .bus
        let lead: Int = Int(max(RingRule.beforeLeadMin, wakeKm * 1000 / (train ? RingRule.beforeTrainSpeed : RingRule.beforeBusSpeed)).rounded())
        rideLog("ring · by time before the stop: \(was == nil ? "armed" : "moved"), \(lead) s before the arrival, in \(Int(max(0, to.timeIntervalSinceNow).rounded())) s")
        scheduleBeforeStop(at: to)
    }

    private func scheduleBeforeStop(at: Date) {
        beforeStopAt = at
        let wait: TimeInterval = max(1, at.timeIntervalSinceNow)
        beforeStopTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            // as the backup's own timer: only while this leg's wake-up is armed, or (0.57.0) on a quiet leg to a German stop
            guard let self, !Task.isCancelled else { return }
            let quiet: Bool = self.phase == .awake && self.quietLeg
            guard RingRule.quietRing(sleeping: self.phase == .sleeping, awake: self.phase == .awake, quiet: self.quietLeg,
                                     german: self.leg?.to.inGermany ?? false) else { return }
            self.beforeStopAt = nil
            // its notification goes now, whichever way the ring goes (a stop you acknowledged rings nothing)
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [TripManager.beforeStopId])
            if quiet {
                // a quiet leg rings as a sleeping one: from now on a leg that rang, no quiet word after it
                self.readyTold = true
                self.quietLeg = false
            }
            self.rideLog("ring · by time before the stop: rings\(quiet ? ", a quiet leg" : "")")
            self.ring(approach: true, why: "before the stop by time", learn: false)
        }
        // A notification as well, in case iOS stops the app (a little after the ring in the app, which takes it back); as
        // the backup's: never louder than it
        let c = UNMutableNotificationContent()
        let t = WristNotice.backup(stop: leg?.to.short)
        c.title = t.title
        c.body = t.body
        let loud: Bool = backupSoundNow
        beforeStopSoundSet = loud
        c.sound = loud ? .default : nil
        c.interruptionLevel = .timeSensitive
        c.userInfo = ["kind": "go"]
        tripNotice(c, .backup, category: RingShow.category(.backup))
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.beforeStopId, content: c,
                                                                     trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait + 15, repeats: false))) { _ in }
    }

    /// (0.43.4) Headphones in or out: the "it will only buzz" line, the lock screen and the backup's sound follow.
    private func headphonesChanged() {
        let now: Bool = AlarmSound.privateOutput()
        guard now != headphonesIn else { return }
        headphonesIn = now
        guard phase != .idle else { return }
        rideLog("ring · headphones \(now ? "in" : "out")")
        syncBackup()
        pushActivity(force: true)
    }

    /// (0.43.4) "No headphones: the alarm will only buzz": this leg's wake-up armed, and it would only vibrate.
    var buzzOnly: Bool {
        let armed: Bool = phase == .sleeping && !quietLeg && leg != nil
        return RingRule.buzzOnly(wakeUpArmed: armed, headphonesOnly: headphonesOnly, headphonesIn: headphonesIn,
                                 loudThisRide: loudThisRide, outLoudLater: outLoudLater)
    }

    // MARK: which bus or train you're on

    /// Keeps comparing your GPS with every bus and train nearby until it knows which one you're on.
    /// One look is enough when it's one of the departures it expected; otherwise it wants the same one twice.
    /// At a change (`forNextLeg`) it takes none until you're going and away from the stop you got off at, and never
    /// plans again from `gotOff`, the one you just got off (one that goes on to the next leg's stop it still takes).
    /// At a change, once you're going, on the road of the ride the next leg was planned with: that's its line, and the
    /// next leg starts (no vehicle, its alarm armed), holding on that road. One that doesn't go where the leg goes
    /// replaces the ride held (`heldPick`) only once you're clearly off that one's road; otherwise the rest is planned
    /// again from it. A plan again refused (its stop where you are), or not to be had at a change, is tried again after
    /// a minute while you're going. A look that comes back after you picked one by hand does nothing.
    private func startDetecting(forNextLeg: Bool = false, excluding gotOff: String? = nil) {
        detectTask?.cancel()
        detectTask = Task { [weak self] in
            var lastBest: String?
            var rejected = Set<String>()
            var wait: TimeInterval = 3
            var leftSince: Date?                                    // since when you've clearly left on the planned one
            var pickLooks: [(at: Date, metres: Double?)] = []       // the one you picked: how far you were from its road, look by look
            var fitLooks: [RideGuards.FitLook] = []                 // (0.43.4) look by look: the best, and the held one's road
            var retryAt: [String: Date] = [:]                       // a plan again refused: not again before then
            var calls: [String: TC.RideFrame.Calls] = [:]           // (travel S2b) each one's calls at the leg's stop, once known
            var stopsOf: [String: [TripStop]] = [:]                 // (travel S2b) the stops had for them (asked once each)
            while !Task.isCancelled {
                // (Motion & Fitness saying "automotive" ends the wait at once: `motionChanged`)
                await self?.detectPause(wait)
                guard let self, !Task.isCancelled else { return }
                // first look soon, then every 7 seconds; standing or walking about at the stop by Motion & Fitness, and
                // your fixes not moving, every 15 (0.33)
                wait = MotionRules.lookWait(base: 7, motion: Motion.shared.now(), movingByFixes: self.movedRecently)
                if forNextLeg {
                    guard self.phase == .transfer else { return }
                    if self.endIfNoRide() { return }
                }
                else { guard self.vehicle == nil, self.phase == .sleeping || self.phase == .awake else { return } }
                let li = forNextLeg ? self.index + 1 : self.index
                let mode = self.legs[safe: li]?.mode
                let planned = self.plannedRide(li)
                let R = MatchRules.current()
                // At a change: standing or walking about among the buses at a bus station isn't riding one, and the one
                // you came in on may still be moving: none until you're going and away from where you got off. (The
                // planned one by its timetable still can, once you've clearly left: below.)
                var ranked: [Match] = []
                let gateOpen = !forNextLeg || self.goingFromChange()
                if gateOpen {
                    // every kind: you can be on a train where it planned a bus (it'll plan again from it); the kind it
                    // planned comes first
                    ranked = await self.matchVehicles(mode: nil, excluding: rejected, planned: planned?.tripId, place: "detect")
                    guard !Task.isCancelled, !self.pickedByHand else { return }
                }
                let kind = ranked.filter { mode == nil || $0.vehicle.isTrain == (mode == .train) }
                guard var m = kind.first ?? ranked.first else {
                    lastBest = nil
                    fitLooks.append(RideGuards.FitLook(at: Date(), best: nil, fits: false, sameKind: false, heldMetres: nil))
                    // At a change, going and away, none matched: on the planned one's road, that's its line (late, missed
                    // and a later one, or none of them showing): the next leg, held on that road. Your own routes plan
                    // nothing for the next leg: the one listed for it that just left (`changeReference`) is the road.
                    if forNextLeg, gateOpen, let p = planned ?? self.changeReference() {
                        let how = planned == nil ? "next leg, on the listed one's road" : "next leg, on the planned one's road"
                        if await self.startOnPlannedRoad(p, how: how) { return } // TC: look S2b
                        guard !Task.isCancelled, !self.pickedByHand else { return }
                    }
                    // No live match (some have no live position): the one it planned, once you've clearly left on it.
                    // (The matcher before your fixes span 20 s isn't "no match" but not sure yet: it waits, but a minute
                    // at most once you've clearly left: sparse GPS, on a train, may never give it enough fixes.)
                    let now = Date()
                    // 0.39.1: by its live departure, and never more than 2 minutes before it (`TimetableStart`): the
                    // 305 that leaves at 17:35 isn't the one you're on at 17:24, so the looks for the one you're on go on
                    var left = false
                    if let p = planned, let l = self.legs[safe: li], self.leftAtSpeed(from: l.from) {
                        let dep: Date = self.liveDeparture(of: p, leg: li).at
                        left = TimetableStart.allowed(now: now, departure: dep)
                        // (travel S3b, change-8) clearly away on it by its timetable: moving with it
                        if left, forNextLeg { self.nextMovingWith = (leg: li, key: p.tripId, at: now) }
                        if !left, now < dep {
                            let label = TripManager.logLabel(Vehicle(tripId: p.tripId, line: p.line, isTrain: p.isTrain))
                            let mins = Int((dep.timeIntervalSince(now) / 60).rounded())
                            self.rideLog(TimetableStart.waitLine(label: label, leaves: Fmt.hhmm(dep), minutes: mins), once: "tt-wait|\(p.tripId)", every: 120)
                        }
                    }
                    leftSince = VehicleMatch.heldSince(leftSince, holds: left, now: now)
                    let sure = MatchSettings.classic()
                        || VehicleMatch.fallbackSure(enough: VehicleMatch.enough(self.recentFixes), leftSince: leftSince, now: now)
                    if sure, left, let p = planned {
                        // (travel S2b, SPEC 4.6 rule 10) this rule's yes is a look at the start gate with the planned ride by
                        // its timetable (`nextLeg` at a change, `detect` in a ride): it starts only on the gate's `startRide`
                        guard self.rideGate(nextLeg: forNextLeg, [], planned: p, ready: true) else { continue }
                        let v = Vehicle(tripId: p.tripId, line: p.line, isTrain: p.isTrain)
                        if forNextLeg { if self.phase == .transfer { self.nextLeg(vehicle: v, how: "next leg by its timetable"); self.byTimetable = true } } // TC: look S2b
                        else { self.byTimetable = true; await self.vehicleFound(v) } // TC: look S2b
                        return
                    }
                    continue
                }
                // Two buses that leave a stop together (the 305 and the 306 at Veghel) fit about the same at first: the
                // one it planned wins when it fits nearly as well.
                if let p = planned, m.vehicle.tripId != p.tripId,
                   let pm = ranked.first(where: { $0.vehicle.tripId == p.tripId }), pm.score < m.score + R.plannedEdge { m = pm }
                // 0.38: nothing planned decides it: your usual line here at this time breaks a tie (`UsualLine.tieBreak`)
                if planned.map({ $0.tripId != m.vehicle.tripId }) ?? true, let u = self.usualTie(kind.isEmpty ? ranked : kind, best: m) { m = u }
                // (0.43.4) this look for `RideGuards.switchToFitting`: the best, whether it fits, and its kind against the
                // planned one's
                let fitsNow: Bool = m.cost < R.expected
                // (travel S3b, change-8, logs-7) going away from the change with one that fits you: moving with it
                if forNextLeg, gateOpen, fitsNow { self.nextMovingWith = (leg: li, key: m.vehicle.tripId, at: Date()) }
                let sameKindNow: Bool = planned.map { $0.isTrain == m.vehicle.isTrain } ?? false
                fitLooks.append(RideGuards.FitLook(at: Date(), best: m.vehicle.tripId, fits: fitsNow, sameKind: sameKindNow, heldMetres: nil))
                if fitLooks.count > 6 { fitLooks.removeFirst(fitLooks.count - 6) }
                // One look is enough for one it expects, or one right with you of the line it planned; others it wants
                // to see twice.
                let otherKind = mode != nil && m.vehicle.isTrain != (mode == .train)
                // (a saved list of next departures isn't one it expects: only a live answer can)
                let expected = ((self.upcomingAsOf == nil && self.upcoming.contains { $0.trip.first.tripId == m.vehicle.tripId })
                                || planned?.tripId == m.vehicle.tripId) && m.cost < R.expected && !otherKind
                let sameLine = (planned.map { $0.line == m.vehicle.line } ?? true) && !otherKind
                if expected || (m.cost < R.oneLook && sameLine) || m.vehicle.tripId == lastBest {
                    // Its own timetable must still have your stop ahead: not one going the other way, not an earlier run.
                    // (on its way like the matching itself: during a pause after a 429 a background ask gets nothing,
                    // and with no stops it would trust the match)
                    // (travel S2b) once each while it looks: the gate's looks come again for the same one
                    let urgentAsk = self.isRiding || self.going
                    let mk: String = m.vehicle.tripId
                    let stops: [TripStop]
                    if let had = stopsOf[mk] { stops = had } else { stops = await Transit.$urgent.withValue(urgentAsk) { await Transit.tripStops(mk) } }
                    guard !Task.isCancelled, !self.pickedByHand else { return }
                    if !stops.isEmpty { stopsOf[mk] = stops }
                    let dests: [Place] = forNextLeg ? [self.legs[safe: self.index + 1]?.to].compactMap { $0 } : self.legDestinations
                    calls[mk] = dests.contains(where: { self.goesAhead(stops, to: $0) }) ? .yes : .no
                    guard calls[mk] == .yes else {
                        // Not where this leg goes. Seen twice: you're on another one than it planned (the Sprinter to Den
                        // Bosch where it planned the Intercity to Eindhoven). On a trip from Fastest trip the rest is
                        // planned again from that one; on your own route it's not yours.
                        // (the one you just got off, going on elsewhere: not one to plan again from)
                        if m.vehicle.tripId == gotOff { rejected.insert(m.vehicle.tripId); lastBest = nil; continue }
                        if m.vehicle.tripId == lastBest {
                            guard self.route?.isFixed == false else { rejected.insert(m.vehicle.tripId); lastBest = nil; continue }
                            if let t = retryAt[m.vehicle.tripId], t > Date() { lastBest = nil; continue }
                            // At a change, on the planned one's road: that's its line (the next Intercity to Breda, where
                            // the Den Bosch one on the track they share is what it sees): the next leg, held on that road.
                            if forNextLeg, let p = planned, p.tripId != m.vehicle.tripId {
                                if await self.startOnPlannedRoad(p, seen: [m]) { return } // TC: look S2b
                                guard !Task.isCancelled, !self.pickedByHand else { return }
                            }
                            // The ride you said you're on holds while you're on its road: on a track two trains share
                            // (the Intercity to Breda and the one to Den Bosch, out of Eindhoven to Boxtel) until their
                            // roads part.
                            let held = planned.flatMap { p in p.tripId == self.heldPick && p.tripId != m.vehicle.tripId ? p : nil }
                            var ruledOut = true
                            if let p = held {
                                let look = await self.roadLook(of: p.tripId)
                                if let look { pickLooks.append(look) }
                                guard !Task.isCancelled, !self.pickedByHand else { return }
                                ruledOut = RideGuards.pickRuledOut(pickLooks, isTrain: p.isTrain, fromPlan: self.heldFromPlan)
                                // (0.43.4) another one of its kind fits your GPS on two looks in a row while the held one
                                // is off its road (27 November: kept 10 minutes): switch at once
                                if let last = fitLooks.last, let lm = look?.metres {
                                    fitLooks[fitLooks.count - 1] = RideGuards.FitLook(at: last.at, best: last.best, fits: last.fits,
                                                                                      sameKind: last.sameKind, heldMetres: lm)
                                }
                                if !ruledOut, RideGuards.switchToFitting(fitLooks, heldIsTrain: p.isTrain) == m.vehicle.tripId {
                                    ruledOut = true
                                    let heldName: String = FieldFormat.vehicle(line: p.line, tripId: p.tripId, isTrain: p.isTrain)
                                    let other: String = FieldFormat.vehicle(line: m.vehicle.line, tripId: m.vehicle.tripId, isTrain: m.vehicle.isTrain)
                                    self.rideLog("switch · \(other) fits on 2 looks, \(heldName) \(FieldFormat.metres(look?.metres ?? 0)) from its road: plan again from it")
                                }
                            }
                            switch RideGuards.onOtherVehicle(atChange: forNextLeg, picked: held != nil, ruledOut: ruledOut) {
                            case .keepPick:
                                if let p = held {
                                    self.rideLog(FieldFormat.pickKept(FieldFormat.vehicle(line: p.line, tripId: p.tripId, isTrain: p.isTrain),
                                                                      metres: pickLooks.last?.metres), once: "pick|\(p.tripId)", every: 60)
                                }
                                continue
                            case .startNextLeg:
                                // (never waiting at a change without an alarm: the next leg, on the one you picked)
                                // (travel S2b, SPEC 4.6 rule 10) with no vehicle of its own only on the gate's start of the
                                // planned ride by its timetable (E1, inside `TimetableStart.allowed`): else it looks again
                                guard let p = held, self.rideGate(nextLeg: true, [m], planned: p, ready: true, vehicleless: true) else {
                                    lastBest = nil
                                    continue
                                }
                                if self.phase == .transfer { self.nextLeg(how: "next leg, on the picked one's road", held: p.tripId) } // TC: look S2b
                                return
                            case .replan:
                                let result = await self.replanOnto(m.vehicle, stops: stops) // TC: edit S7
                                if result == .done { return }
                                guard !Task.isCancelled, !self.pickedByHand else { return }
                                // refused (its stop where you are just now), or not to be had at a change: again in a minute
                                // while you're going (you may well be on it); standing (a bus at the bus station), not again
                                if result == .refused || forNextLeg, RideGuards.movingNow(self.recentFixes, now: Date()) {
                                    retryAt[m.vehicle.tripId] = Date().addingTimeInterval(60); lastBest = nil
                                    continue
                                }
                            }
                            rejected.insert(m.vehicle.tripId); lastBest = nil
                        } else {
                            lastBest = m.vehicle.tripId
                        }
                        continue
                    }
                    // (travel S2b, SPEC 4.6 rule 10) this rule's yes for it (its stops take you on) is a look at the start gate
                    // with the matcher's best 4 on their own evidence (`nextLeg` at a change, `detect` in a ride with no
                    // vehicle yet): it starts only on the gate's `startRide`. One the gate ranks apart from it runs as a
                    // tie ("Which one?" while you ride, settled at the 3rd look: the rows' calls asked once each); the
                    // gate's own choice starts only when its stops are had and take you on.
                    let first: TC.LookIn = self.rideLook(nextLeg: forNextLeg, ranked, planned: planned, plannedRow: false, calls: calls,
                                                         ready: true, pick: mk)
                    await self.rideCalls(first, ranked, dests: dests, calls: &calls, stopsOf: &stopsOf)
                    guard !Task.isCancelled, !self.pickedByHand else { return }
                    let look: TC.LookIn = self.rideLook(nextLeg: forNextLeg, ranked, planned: planned, plannedRow: false, calls: calls,
                                                        ready: true, pick: mk)
                    let fx: [TC.Effect] = TravelHost.shared.send(.look(look))
                    if let a = StartLook.ask(fx) { StartLook.tellLoud(a, ranked, inRide: true) }
                    // (S2b fix) a start the gate holds for this look counts (a start by hand, rule 10's start with no vehicle)
                    guard let k = StartLook.startedRide(fx, look: look) else { lastBest = mk; continue }
                    var take: Match = m
                    var takeStops: [TripStop] = stops
                    if k != mk {
                        guard let km = ranked.first(where: { $0.vehicle.tripId == k }), calls[k] == .yes, let ks = stopsOf[k] else {
                            self.rideStarted(k, refused: "its calls not known")
                            lastBest = mk
                            continue
                        }
                        take = km
                        takeStops = ks
                    }
                    let tk: String = take.vehicle.tripId
                    // the ones that fit about as well stay in the running, until there's real distance between them
                    let close = ranked.filter { $0.vehicle.tripId != tk && $0.cost < take.cost + R.close }.map(\.vehicle)
                    if forNextLeg {
                        if self.phase == .transfer { self.nextLeg(vehicle: take.vehicle, stops: takeStops, how: "next leg"); self.matchMeters = Int(take.meters) } // TC: look S2b
                    } else {
                        await self.vehicleFound(take.vehicle, meters: take.meters, stops: takeStops) // TC: look S2b
                    }
                    self.rideStarted(tk, refused: nil)
                    self.beginChoosing([take.vehicle] + close)
                    return
                }
                lastBest = m.vehicle.tripId
            }
        }
    }

    /// At a change: going (100 m in the last 30 s) and away from the stop you got off at (600 m: past its arrival
    /// radius). Not yet: a line in the field log, once a minute at most.
    private func goingFromChange() -> Bool {
        let now = Date(), fixes = recentFixes
        let from = metresToLegStop                  // (at a change this leg is the one you finished: its stop is where you got off)
        // (0.33: walking quickly or cycling away from the change, by Motion & Fitness, isn't going on a bus or train)
        let byFixes = MotionRules.movingLikeVehicle(byFixes: RideGuards.movingNow(fixes, now: now), motion: Motion.shared.now(), speed: currentSpeed)
        // (0.42.25) or like a bus or train by every fix, rough ones too (`VehicleSpeed`): at Breda station the fixes were
        // too few under 150 m to see the train leave by ("too few fixes" every minute for 17 minutes, 30 November)
        let rough: WaitStart.Moving = WaitStart.moving(speedFixes, now: now)
        let bySpeed: Bool = WaitStart.movingRule(rough, motion: WaitStart.hint(Motion.shared.now())) == nil
        if RideGuards.mayTakeAtChange(moving: byFixes || bySpeed, fromChangeStop: from) { return true }
        rideLog(FieldFormat.rideWait(moved: RideGuards.movedMetres(fixes, now: now), fromStop: from, rough: rough), once: "wait", every: 60)
        return false
    }

    /// At a change, going: one look at the planned one's road (`RideGuards.atChange`). On it, the next leg starts with
    /// no vehicle, its alarm armed, the planned one held on that road (from the plan: it gives way off its road, or
    /// after a minute of its road not to be had). True then.
    /// (travel S2b, SPEC 4.6 rule 10) With no vehicle of its own only on the start gate's `startRide` for that ride from a
    /// `nextLeg` look whose best it is, by its timetable (E1), inside `TimetableStart.allowed` (`TC.Start.vehicleless`).
    /// `seen`: the one the matcher sees that does not go where the next leg goes (a row that does not fit).
    private func startOnPlannedRoad(_ p: PlannedRide, how: String = "next leg, on the planned one's road", seen: [Match] = []) async -> Bool {
        guard let road = await roadLook(of: p.tripId), !Task.isCancelled, !pickedByHand, phase == .transfer,
              RideGuards.atChange(plannedRoadMetres: road.metres, isTrain: p.isTrain) == .startNextLeg else { return false }
        guard rideGate(nextLeg: true, seen, planned: p, ready: true, vehicleless: true) else { return false }
        nextLeg(how: how, held: p.tripId, fromPlan: true) // TC: look S2b
        return true
    }

    // MARK: (travel S2b) the start gate in a ride

    /// (travel S2b, SPEC 4.6 rule 10) A look for the start gate in a ride: `nextLeg` at a change (the next leg's planned
    /// ride `planned`), `detect` on a ride with no vehicle yet (this leg's). The matcher's best 4, each on its own
    /// evidence, with its calls at the leg's stop where known (`calls`: one that does not get you there does not fit,
    /// "not your way"); with `plannedRow`, `planned` as a row by its timetable on your road when the matcher left it out
    /// (the in-ride rules that start it by its timetable or on its road found you on it); `ready` and `pick` the in-ride
    /// rule's own yes and the one it takes. No candidate is near a stop: in a ride, nothing is "boarding".
    private func rideLook(nextLeg: Bool, _ ms: [Match], planned p: PlannedRide?, plannedRow: Bool,
                          calls: [String: TC.RideFrame.Calls], ready: Bool, pick: String?) -> TC.LookIn {
        let now = Date()
        let li: Int = nextLeg ? index + 1 : index
        let moving: WaitStart.Moving = WaitStart.moving(speedFixes, now: now)
        let allowed: Bool = p.map { TimetableStart.allowed(now: now, departure: liveDeparture(of: $0, leg: li).at) } ?? false
        var cs: [TC.LookIn.Candidate] = ms.prefix(4).map { m in
            let c: TC.RideFrame.Calls = calls[m.vehicle.tripId] ?? .unknown
            return StartLook.candidate(m, planned: p?.tripId, docked: nil, fail: c == .no ? "not your way" : nil, calls: c)
        }
        if plannedRow, let p, !cs.contains(where: { $0.key == p.tripId }) {
            cs.append(TC.LookIn.Candidate(key: p.tripId, line: p.line, kind: p.isTrain ? .train : .bus, evidence: .timetable,
                                          onYourRoad: true, planned: true, callsAtTarget: .yes, source: "transitous"))
        }
        return TC.LookIn(t: now.timeIntervalSince1970, tz: TravelHost.tz(now), place: nextLeg ? "nextLeg" : "detect",
                         movingMps: moving.speed, movingS: moving.seconds, roughAcc: StartLook.roughAcc(lastFix?.horizontalAccuracy),
                         ready: ready, watched: nil, justEnded: StartLook.ended(WaitStart.ended(endedRides, now: now)),
                         timetableAllowed: allowed, target: legs[safe: li]?.to.name, candidates: cs, pick: pick)
    }

    /// (travel S2b) An in-ride look for the planned ride (by its timetable, or on its road: `vehicleless`, rule 10) sent
    /// to the start gate: true when the gate starts it (its `startRide` for the planned ride; with no vehicle of its own
    /// only when `TC.Start.vehicleless` holds for the look). What came of it goes back to the gate (`startResult`); a loud
    /// "Which one?" is a heads-up.
    private func rideGate(nextLeg: Bool, _ seen: [Match], planned p: PlannedRide, ready: Bool, vehicleless: Bool = false) -> Bool {
        var calls: [String: TC.RideFrame.Calls] = [:]
        for m in seen { calls[m.vehicle.tripId] = .no }
        let look: TC.LookIn = rideLook(nextLeg: nextLeg, seen, planned: p, plannedRow: true, calls: calls, ready: ready, pick: p.tripId)
        let fx: [TC.Effect] = TravelHost.shared.send(.look(look))
        if let a = StartLook.ask(fx) { StartLook.tellLoud(a, seen, inRide: true) }
        // (rule 10: a start without a vehicle key is the planned ride by its timetable, inside its window; S2b fix: a start
        // the gate holds for this look counts, as one made by hand before)
        guard let k = StartLook.startedRide(fx, look: look) else { return false }
        let ok: Bool = k == p.tripId && (!vehicleless || TC.Start.vehicleless(look))
        let why: String? = ok ? nil : (k == p.tripId ? "no vehicle of its own outside its timetable window" : "not the one the ride's look took")
        rideStarted(k, refused: why)
        return ok
    }

    /// (travel S2b) What the host did with the gate's `startRide` in a ride (`refused` nil: started on it).
    private func rideStarted(_ k: String, refused: String?) {
        TravelHost.shared.send(.startResult(TC.StartResultIn(t: Date().timeIntervalSince1970, key: k, refused: refused)))
    }

    /// (travel S2b) A ready in-ride look's tied rows (`TC.Start.tied`) whose calls are not known: their stops, two at
    /// most a look and once each while it looks (`stopsOf` keeps them), and whether they take you to the leg's stop
    /// (`dests`), so rule 5.2 can start the first of rows that all call there instead of asking loudly for ever.
    private func rideCalls(_ look: TC.LookIn, _ ms: [Match], dests: [Place], calls: inout [String: TC.RideFrame.Calls],
                           stopsOf: inout [String: [TripStop]]) async {
        guard look.ready else { return }
        let unknown: [String] = TC.Start.tied(look).map(\.key).filter { calls[$0] == nil }
        for k in unknown.prefix(2) {
            guard StartLook.vehicle(k, in: ms) != nil else { continue }
            let urgentAsk: Bool = isRiding || going
            let stops: [TripStop] = await Transit.$urgent.withValue(urgentAsk) { await Transit.tripStops(k) }
            guard !stops.isEmpty else { continue }                  // (not had: not known, asked again next time)
            stopsOf[k] = stops
            calls[k] = dests.contains(where: { goesAhead(stops, to: $0) }) ? .yes : .no
        }
    }

    /// At a change on one of your own routes (nothing planned for the next leg, as by the big button): the ride to go
    /// by the road of (`RideGuards.roadReference`): of the next leg's list, the newest that has left since you got off,
    /// else the first after. Nil: a planned trip (it has its own), or nothing listed.
    private func changeReference() -> PlannedRide? {
        guard phase == .transfer, plannedRide(index + 1) == nil, let n = legs[safe: index + 1], let since = changeSince else { return nil }
        let list = upcoming.filter { $0.from.key == n.from.key }.map(\.trip.first)
        guard let i = RideGuards.roadReference(list.map(\.departure), arrived: since, now: Date()) else { return nil }
        let r = list[i]
        return PlannedRide(tripId: r.tripId, line: r.line, isTrain: r.isTrain, departure: r.departure)
    }

    /// One look at how far you are from a trip's road: your newest fix within 150 m of the last 30 s (none: no look),
    /// and its distance from that road (nil: its road couldn't be had).
    private func roadLook(of tripId: String) async -> (at: Date, metres: Double?)? {
        let now = Date()
        guard let fix = samples.last(where: { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy < 150 && $0.timestamp > now.addingTimeInterval(-30) })
        else { return nil }
        let urgentAsk = isRiding || going
        let t = await Transit.$urgent.withValue(urgentAsk, operation: { await Transit.liveTrip(tripId) })
        guard let t, t.path.count >= 2 else { return (at: fix.timestamp, metres: nil) }
        return (at: fix.timestamp, metres: Self.metres(from: fix.coordinate, to: t.path))
    }

    /// You've left the start of the leg at bus or train speed (when the planned one leaves: `TimetableStart`, 0.39.1).
    private func leftAtSpeed(from start: Place) -> Bool {
        let now = Date()
        let last3 = samples.suffix(3)
        guard last3.count == 3, let last = last3.last, last.timestamp > now.addingTimeInterval(-30), last.horizontalAccuracy < 150,
              last3.allSatisfy({ $0.speed >= 4 }) else { return false }
        return last.distance(from: CLLocation(latitude: start.coordinate.latitude, longitude: start.coordinate.longitude)) > 400
    }

    /// Compares where you've been in the last minutes with where every nearby bus or train should have been.
    func matchVehicle(mode: Mode?, excluding: Set<String> = []) async -> Match? {
        await matchVehicles(mode: mode, excluding: excluding).first
    }

    /// Every bus or train that moves with you, the best first (see `matchByJudging`); `planned` (the one it planned or
    /// shows) gets 45 s off, `place` names the look in the field log.
    /// Classic matching: every bus or train whose timetable position follows where you've been, the closest first (score:
    /// those metres). (Two that leave a stop together both fit at first: the one you meant to take can be a close second.)
    func matchVehicles(mode: Mode?, excluding: Set<String> = [], planned: String? = nil, place: String = "match") async -> [Match] {
        if !MatchSettings.classic() { return await matchByJudging(mode: mode, excluding: excluding, planned: planned, place: place) }
        let recent = samples.filter { $0.timestamp > Date().addingTimeInterval(-120) && $0.horizontalAccuracy < 150 }
        guard let last = recent.last, recent.count >= 2 else { return [] }
        let speed = max(last.speed, recent.first.map { last.distance(from: $0) / max(1, last.timestamp.timeIntervalSince($0.timestamp)) } ?? 0)
        guard speed > 2.5 else { return [] }                    // not moving: not on board yet
        BatteryLog.shared.check()
        // Each bus or train in pieces from stop to stop: put them together, so it isn't lost when it passes a stop.
        let urgentAsk = going || isRiding      // someone is waiting for it on a ride or on Fastest trip
        let segs = await Transit.$urgent.withValue(urgentAsk) { await Transit.vehicles(near: last.coordinate, radiusDeg: speed > 15 ? 0.04 : 0.02) }
        let byTrip = Dictionary(grouping: segs, by: { $0.tripId })
        func at(_ list: [VehicleSegment], _ t: Date) -> CLLocationCoordinate2D? {
            list.first(where: { t >= $0.departure && t <= $0.arrival })?.position(at: t) ?? list.lazy.compactMap { $0.position(at: t) }.first
        }
        // Which way you're going, in metres east and north.
        let pts = Array(recent.suffix(4)), a = pts.first!, b = pts.last!
        func vec(_ p: CLLocationCoordinate2D, _ q: CLLocationCoordinate2D) -> (Double, Double) {
            ((q.longitude - p.longitude) * 111_320 * cos(p.latitude * .pi / 180), (q.latitude - p.latitude) * 110_540)
        }
        let me = vec(a.coordinate, b.coordinate), meLen = hypot(me.0, me.1)
        var found: [(vehicle: Vehicle, meters: Double)] = []
        for (id, list) in byTrip {
            guard let s = list.first else { continue }
            if let mode, (mode == .train) != s.isTrain { continue }
            if excluding.contains(id) { continue }
            // A bus at the same stop that leaves the other way is not yours.
            if meLen > 40, let pa = at(list, a.timestamp), let pb = at(list, b.timestamp) {
                let v = vec(pa, pb), vLen = hypot(v.0, v.1)
                if vLen > 40 && (me.0 * v.0 + me.1 * v.1) / (meLen * vLen) < 0.5 { continue }
                // standing at a stop by its times (waiting at the bus station) while you ride on: not the one you're on
                if meLen > 80 && vLen < 15 { continue }
            }
            var total = 0.0, n = 0.0
            for p in recent.suffix(4) {
                guard let c = at(list, p.timestamp) else { continue }
                total += p.distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude)); n += 1
            }
            guard n >= 2 else { continue }
            let avg = total / n
            if avg < LiveStore.matchTolerance(train: s.isTrain, speed: speed) { found.append((Vehicle(tripId: s.tripId, line: s.isTrain ? Transit.trainLabel(s.line) : s.line, isTrain: s.isTrain), avg)) }
        }
        let sorted = found.sorted { $0.meters < $1.meters }
        let logged: [(label: String, metres: Double)] = sorted.map { (label: FieldFormat.label($0.vehicle.tripId, [$0.vehicle.tripId: $0.vehicle.line]), metres: $0.meters) }
        FieldLog.shared.add(.match, FieldFormat.classic(place, logged))
        return sorted.map { Match(vehicle: $0.vehicle, meters: $0.meters, score: $0.meters, cost: $0.meters) }
    }

    /// The matcher's `matchVehicles`: every bus or train near you judged on your fixes of the last half minute, each
    /// compared with where its own times put it at that fix's time: on its path, going its way, at a possible speed,
    /// keeping pace with its times and near them (today's allowed distance). The ones that pass, by the seconds you are
    /// off their times; `planned` 45 s less (it only ranks: `cost` is without it). The best 10, and `planned` when it
    /// passed. Not sure yet (none, and a line in the field log at most every 30 s per place) until your fixes span 20 s.
    /// One with a fresh GPS fix of its own is judged by where that puts it (0.20.3; the matcher's places fetch the
    /// positions meanwhile, `RealPositionsStore.forMatcher`). Boarding (`fastLanePlaces`): before 20 s, the fast lane
    /// may take one after 8 s (`MatchRules.fastLane`); then it's the only one.
    private func matchByJudging(mode: Mode?, excluding: Set<String>, planned: String?, place: String) async -> [Match] {
        let rough: Bool = Self.roughPlaces.contains(place)
        if rough { emptyWhy[place] = nil }
        let recent = samples.filter { $0.timestamp > Date().addingTimeInterval(-120) && $0.horizontalAccuracy < 150 }
        // (0.42.25) too few fixes under 150 m (in a train they're often 165 m or worse): what moves with you by its own
        // GPS, when every fix says you move like a bus or train (`MovingWith`)
        guard let last = recent.last, recent.count >= 2 else {
            return rough ? await roughMatches(mode: mode, excluding: excluding, place: place) : []
        }
        let speed = max(last.speed, recent.first.map { last.distance(from: $0) / max(1, last.timestamp.timeIntervalSince($0.timestamp)) } ?? 0)
        guard speed > 2.5 else {                                // not moving by the good fixes: not on board yet
            return rough ? await roughMatches(mode: mode, excluding: excluding, place: place) : []
        }
        let gpsLook = Self.gpsPlaces.contains(place)
        // (looking for the one you're on: the positions are fetched from now on, so the next looks have them)
        if gpsLook, !feedsSkip { RealPositionsStore.shared.matcherLooks(trains: mode == .train) }
        let spread = VehicleMatch.spread(recentFixes)
        let enough = spread.fixes >= VehicleMatch.minFixes && spread.span >= VehicleMatch.minSpan
        let laneTry = !enough && Self.fastLanePlaces.contains(place) && spread.fixes >= MatchRules.fastFixes
            && spread.span >= MatchRules.fastSpan && speed > MatchRules.fastSpeed && RealPositionsStore.shared.hasFixes
        func notSure(_ s: (fixes: Int, span: TimeInterval)) {
            if Date().timeIntervalSince(notSureLogged[place] ?? .distantPast) >= 30 {
                notSureLogged[place] = Date()
                FieldLog.shared.add(.match, FieldFormat.notSure(place, fixes: s.fixes, span: s.span))
            }
        }
        guard enough || laneTry else {
            // not sure yet: nothing would pass, so no need to ask
            notSure(spread)
            return rough ? await roughMatches(mode: mode, excluding: excluding, place: place) : []
        }
        BatteryLog.shared.check()
        // every trip on a piece several share (coupled and through trains), each put together from its pieces
        let urgentAsk = going || isRiding      // someone is waiting for it on a ride or on Fastest trip
        // (no trip running: an answer of the last 10 s from within 50 m does; on a ride or at a change always a new one)
        let reuse = phase == .idle
        let segs = await Transit.$urgent.withValue(urgentAsk) {
            await Transit.vehicles(near: last.coordinate, radiusDeg: speed > 15 ? 0.04 : 0.02, allTrips: true, reuse: reuse, speed: speed)
        }
        // (a late bus by its times without catching up: its live times have it make its delay up within a few stops)
        let all = VehicleTrack.group(Transit.noCatchUp(segs, asOf: Date()).map { MapPiece($0) })
        var tracks = all.filter { v in
            !excluding.contains(v.tripId) && (mode.map { ($0 == .train) == v.isTrain } ?? true)
        }
        // (0.42.12) the ones that can't be yours left out before anything is asked or judged for them: coaches, a route
        // never within 1 km of you; after their own GPS is in, one 3 km (a bus) or 10 km (a train) away (`CandidatePrefilter`)
        let youNow: [GeoPoint] = recentFixes.suffix(8).map(\.p)
        let asked = tracks.count
        let pre = CandidatePrefilter.filter(tracks, you: youNow, planned: planned) { Self.prefilterCandidate($0, now: Date()) }
        tracks = pre.kept
        // each one with its own fresh GPS fix, when the open data has one
        if gpsLook { tracks = await RealPositionsStore.shared.forMatcher(tracks, skip: feedsSkip) }
        let post = CandidatePrefilter.filter(tracks, you: youNow, planned: planned) { Self.prefilterCandidate($0, now: Date()) }
        tracks = post.kept
        notePrefilter(place, dropped: pre.dropped + post.dropped, of: asked)
        let fixesNow = recentFixes                                      // with the fixes that came in while it asked
        let judged: [Judgement]
        let ranked: [Ranked]
        var lane: String?
        if enough {
            judged = VehicleMatch.judgeAll(fixesNow, tracks)
            // (0.26.2) getting on: a train by its own GPS before one of about the same fit by its times (`trainGPSEdge`)
            var byRank: [Ranked] = Self.fastLanePlaces.contains(place) ? OnBoardRules.rank(judged, planned: planned)
                                                                         : VehicleMatch.rank(judged, planned: planned)
            // 0.38: getting on, the one that alone left your stop when you did comes first (`DepartMatch.bonuses`)
            if Self.fastLanePlaces.contains(place) { byRank = VehicleMatch.nudged(byRank, departBonuses(judged, tracks: tracks)) }
            ranked = VehicleMatch.top(byRank, keep: planned)
        } else {
            // the fast lane: with 2 fixes over 8 s, only one by its own GPS right with you, nothing else near
            judged = VehicleMatch.judgeAll(fixesNow, tracks, minFixes: MatchRules.fastFixes, minSpan: MatchRules.fastSpan)
            let s = VehicleMatch.spread(fixesNow)
            lane = MatchRules.fastLane(VehicleMatch.lane(judged), yourSpeed: speed, fixes: s.fixes, span: s.span)
            guard let id = lane else { notSure(s); return [] }
            ranked = VehicleMatch.rank(judged.filter { $0.id == id }, planned: planned)
        }
        let lines = Dictionary(tracks.map { ($0.tripId, $0.line) }, uniquingKeysWith: { a, _ in a })
        lastJudged = judged; lastLines = lines
        noteGPSRuns(judged)                               // (0.39.1)
        let outcome = ranked.first.map { (lane != nil ? "fast lane " : "best ") + FieldFormat.label($0.id, lines) } ?? "none"
        let plannedLeftOut = planned.map { p in all.contains { $0.tripId == p } && !tracks.contains { $0.tripId == p } } ?? false
        FieldLog.shared.add(.match, FieldFormat.match(place, judged, outcome: outcome, planned: planned, count: judged.count, plannedExcluded: plannedLeftOut))
        if let id = lane, let j = judged.first(where: { $0.id == id }) {
            let s = VehicleMatch.spread(fixesNow)
            FieldLog.shared.add(.match, FieldFormat.fastLane(place, label: FieldFormat.label(id, lines), metres: j.evidence.map { abs($0.offset) },
                                                             gpsAge: j.evidence?.gpsAge, fixes: s.fixes, span: s.span, speed: speed))
        }
        return ranked.compactMap { r -> Match? in
            guard let v = tracks.first(where: { $0.tripId == r.id }), let j = judged.first(where: { $0.id == r.id }),
                  case .success(let cost) = j.result else { return nil }
            var m = Match(vehicle: Vehicle(tripId: v.tripId, line: v.line, isTrain: v.isTrain),
                          meters: abs(j.evidence?.offset ?? 0), score: r.cost, cost: cost)
            // (travel S2a, match-15) this look's own GPS age for this one, never the last shared look's; an NS train's
            // position has none of its own (live-14)
            m.byGPS = j.evidence?.gps == true
            m.gpsAge = m.byGPS ? max(0, j.evidence?.gpsAge ?? 0) : nil
            m.noOwnAge = m.byGPS && StartLook.noOwnAge(v.tripId, isTrain: v.isTrain)
            m.live = j.realTime
            return m
        }
    }

    /// (0.42.12) A track as the prefilter sees it: its pieces' paths, its own GPS fix and how old that is.
    private static func prefilterCandidate(_ t: VehicleTrack, now: Date) -> CandidatePrefilter.Candidate {
        CandidatePrefilter.Candidate(tripId: t.tripId, line: t.line, isTrain: t.isTrain, paths: t.pieces.map(\.path),
                                     gps: t.gps?.fix.point, gpsAge: t.gps.map { now.timeIntervalSince($0.fix.at) })
    }

    /// (0.42.12) How many the prefilter left out: a line in the field log, at most once a minute per place.
    private func notePrefilter(_ place: String, dropped: CandidatePrefilter.Counts, of total: Int) {
        guard dropped.total > 0, Date().timeIntervalSince(prefilterLogged[place] ?? .distantPast) >= 60 else { return }
        prefilterLogged[place] = Date()
        FieldLog.shared.add(.match, CandidatePrefilter.line(place: place, dropped: dropped, of: total))
    }

    /// (0.42.25) The looks that, with too few good fixes, take what moves with you by its own GPS (`roughMatches`).
    private static let roughPlaces: Set<String> = ["board", "detect"]

    /// (0.42.25) With too few fixes under 150 m but every fix, rough ones too, saying you move like a bus or train
    /// (`WaitStart.movingRule`): every bus or train near you (Transitous, a wider box) with a fresh fix of its own (NS's
    /// trains by their number, OVapi's buses by their trip) that is near your newest fix and goes your way
    /// (`MovingWith`). Nothing: why, per source, in `emptyWhy` for the look's line ("ns 0 (3 far) · ovapi 0 …").
    private func roughMatches(mode: Mode?, excluding: Set<String>, place: String) async -> [Match] {
        let now = Date()
        let fixes: [Fix] = speedFixes
        let moving: WaitStart.Moving = WaitStart.moving(fixes, now: now)
        guard WaitStart.movingRule(moving, motion: WaitStart.hint(Motion.shared.now())) == nil,
              let you = MovingWith.you(fixes, now: now) else { return [] }
        let store = RealPositionsStore.shared
        func nothing(_ ns: String, _ ov: String, _ tr: String) -> [Match] {
            emptyWhy[place] = MovingWith.emptyLine(ns: ns, ovapi: ov, transitous: tr)
            return []
        }
        guard RealPositionsStore.enabled else { return nothing("ns 0 (real positions off)", "ovapi 0 (real positions off)", "transitous -") }
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return nothing("ns 0 (low power mode)", "ovapi 0 (low power mode)", "transitous -") }
        let trains: Bool = mode.map { $0 == .train } ?? true
        let skip: Bool = feedsSkip                        // (0.57.0) in Germany: nothing of yours in them
        if !skip {
            store.matcherLooks(trains: trains, now: now)
            await store.refresh(trains: trains, ifOlderThan: 30, now: now)
        }
        BatteryLog.shared.check()
        let here = CLLocationCoordinate2D(latitude: you.point.lat, longitude: you.point.lon)
        let urgentAsk: Bool = going || isRiding
        let reuse: Bool = phase == .idle
        let pace: Double = you.speed
        let segs: [VehicleSegment] = await Transit.$urgent.withValue(urgentAsk) {
            await Transit.vehicles(near: here, radiusDeg: 0.04, allTrips: true, reuse: reuse, speed: pace)
        }
        let all: [VehicleTrack] = VehicleTrack.group(Transit.noCatchUp(segs, asOf: now).map { MapPiece($0) })
        var tracks: [VehicleTrack] = all.filter { v in
            !excluding.contains(v.tripId) && (mode.map { ($0 == .train) == v.isTrain } ?? true)
        }
        let listed: Int = tracks.count
        if tracks.isEmpty {
            let why: String = segs.isEmpty ? "none near, or no answer" : "none of this kind"
            return nothing("ns 0", "ovapi 0", MovingWith.part("transitous", count: 0, why: why))
        }
        // the nearest first: the trains whose number it still has to ask for (4 a look) are the ones near you
        func near(_ t: VehicleTrack) -> Double {
            var best: Double = .infinity
            for piece in t.pieces { for p in piece.path { best = min(best, Geo.metres(p, you.point)) } }
            return best
        }
        var nearBy: [String: Double] = [:]
        for t in tracks { nearBy[t.tripId] = near(t) }
        tracks.sort { (nearBy[$0.tripId] ?? .infinity) < (nearBy[$1.tripId] ?? .infinity) }
        tracks = await store.forMatcher(tracks, skip: skip, now: Date())
        var ns: [MovingWith.Vehicle] = [], ov: [MovingWith.Vehicle] = []
        var nsNone: Int = 0, ovNone: Int = 0
        for t in tracks {
            let isNS: Bool = t.isTrain && store.feed(for: t.tripId) == "ns"
            guard let g = t.gps else { if t.isTrain { nsNone += 1 } else { ovNone += 1 }; continue }
            let v = MovingWith.Vehicle(id: t.tripId, isTrain: t.isTrain, point: g.fix.point, at: g.fix.at,
                                       bearing: g.fix.bearing, speed: g.fix.speed, previous: g.previous?.point)
            if isNS { ns.append(v) } else { ov.append(v) }
        }
        let nsIds: Set<String> = Set(ns.map(\.id))
        let a = MovingWith.pick(ns, you: fixes, now: Date())
        let b = MovingWith.pick(ov, you: fixes, now: Date())
        // (0.54.29) the best two about as good: your rough fixes can't tell which (`MovingWith.settle`): none
        let settled = MovingWith.settle(a.fits + b.fits)
        let fits: [MovingWith.Fit] = settled.fits
        guard !fits.isEmpty else {
            let nsWhy: String? = store.trainFixes.isEmpty ? "not in" : (nsNone > 0 ? "\(nsNone) no fix" : nil)
            let ovWhy: String? = store.fixes.isEmpty ? "not in" : (ovNone > 0 ? "\(ovNone) no fix" : nil)
            let trWhy: String? = settled.tied > 0 ? "can't tell \(settled.tied) apart" : nil
            return nothing(MovingWith.part("ns", count: 0, misses: a.misses, why: nsWhy),
                           MovingWith.part("ovapi", count: 0, misses: b.misses, why: ovWhy),
                           MovingWith.part("transitous", count: listed, why: trWhy))
        }
        var out: [Match] = []
        var shown: [String] = []
        lastJudged = []                                     // (this look judged none by its times)
        for f in fits.prefix(10) {
            guard let t = tracks.first(where: { $0.tripId == f.id }) else { continue }
            let v = Vehicle(tripId: t.tripId, line: t.line, isTrain: t.isTrain)
            var m = Match(vehicle: v, meters: f.gap, score: f.cost, cost: f.cost)
            m.byGPS = true
            m.gpsAge = max(0, f.gpsAge)
            m.noOwnAge = nsIds.contains(f.id)                               // (travel S2a, live-14: NS has no own age)
            out.append(m)
            if shown.count < 3 { shown.append("\(Self.logLabel(v)) \(FieldFormat.metres(f.gap)) \(Int(f.gpsAge.rounded())) s") }
        }
        if Date().timeIntervalSince(notSureLogged["rough|" + place] ?? .distantPast) >= 30 {
            notSureLogged["rough|" + place] = Date()
            FieldLog.shared.add(.match, "\(place) · rough fixes (±\(Int(you.accuracy.rounded())) m): by their own gps · n=\(fits.count) · " + shown.joined(separator: " | "))
        }
        return out
    }

    /// The looks for the one you're on that judge by the vehicles' own GPS (0.20.3; not the idle look for a watched line).
    private static let gpsPlaces: Set<String> = ["board", "confirm", "detect", "same bus", "find nearby", "rivals"]
    /// …and those that may take one in the fast lane: boarding.
    private static let fastLanePlaces: Set<String> = ["board", "confirm", "detect"]

    /// Where this leg can take you: on the first leg of a route either station (it follows the one you take).
    private var legDestinations: [Place] {
        guard let l = leg else { return [] }
        return index == 0 && route?.isFixed == true && !RoutePlan.all.isEmpty ? RoutePlan.all.map { $0.legs(direction)[0].to } : [l.to]
    }

    /// Does this bus or train still reach `dest` from where you are now?
    /// False for one going the other way (it passed your stop already) or one that doesn't go there at all.
    private func goesAhead(_ stops: [TripStop], to dest: Place) -> Bool {
        let timed = stops.filter { $0.arrival != nil }
        guard !timed.isEmpty else { return true }                // no times known: trust the match
        func d(_ s: TripStop, _ c: CLLocationCoordinate2D) -> Double {
            CLLocation(latitude: c.latitude, longitude: c.longitude).distance(from: CLLocation(latitude: s.coordinate.latitude, longitude: s.coordinate.longitude))
        }
        guard let ti = timed.indices.min(by: { d(timed[$0], dest.coordinate) < d(timed[$1], dest.coordinate) }),
              d(timed[ti], dest.coordinate) < 1500 else { return false }
        if timed[ti].arrival! < Date().addingTimeInterval(-120) { return false }
        if let here = samples.last?.coordinate,
           let hi = timed.indices.min(by: { d(timed[$0], here) < d(timed[$1], here) }), hi > ti { return false }
        return true
    }

    /// "I'm on this one", picked on the stop's board.
    /// (travel S2b, SPEC 4.6 rule 8) A pick by hand goes through the start gate's `byHand`: in a ride, near (a ride runs).
    func choose(board d: BoardDeparture) {
        if let p = upcoming.first(where: { $0.trip.first.tripId == d.tripId }) { choose(p); return }
        guard StartLook.byHand(key: d.tripId, line: d.line, near: true) else { return }
        detectTask?.cancel()
        pickedByHand = true
        let v = Vehicle(tripId: d.tripId, line: d.line, isTrain: false)
        learnLine(v, weight: UsualLine.said, at: d.scheduled)       // (0.38)
        Task { await vehicleFound(v, meters: nil) } // TC: hand S2b
    }

    /// "I'm on this one": you picked it in the list.
    func choose(_ p: PanelTrip) {
        let f = p.trip.first
        // (travel S2b, SPEC 4.6 rule 8) through the start gate's `byHand`: in a ride, near
        guard StartLook.byHand(key: f.tripId, line: f.line, isTrain: f.isTrain, near: true) else { return }
        detectTask?.cancel()
        pickedByHand = true
        let v = Vehicle(tripId: f.tripId, line: f.line, isTrain: f.isTrain)
        learnLine(v, weight: UsualLine.said, at: f.scheduledDeparture)       // (0.38)
        Task { await vehicleFound(v, meters: nil, dest: p.to) } // TC: hand S2b
    }

    /// Found it: use that vehicle's own live arrival at your stop. On the first leg it follows the route
    /// of the bus or train you actually took (via Den Bosch or via Eindhoven).
    private func vehicleFound(_ v: Vehicle, meters: Double? = nil, dest: Place? = nil, stops known: [TripStop]? = nil) async {
        vehicle = v
        if let meters { matchMeters = Int(meters) }
        if v.isTrain { WatchStore.shared.boarded(num: upcoming.first(where: { $0.trip.first.tripId == v.tripId })?.trip.first.num ?? "") }
        else { LineWatchStore.shared.boarded(line: v.line) }
        var stops: [TripStop]
        if let known { stops = known } else { stops = await Transit.tripStops(v.tripId) }
        // (0.39) no answer: the copy saved when the trip started (`RideCache`)
        if stops.isEmpty, !demo { stops = RideCacheStore.shared.tripStops(v.tripId, trip: tripStart); if !stops.isEmpty { noteNoAnswer() } }
        if index == 0, let r = route, r.isFixed {
            // (0.54.28) by its own calls first (`OwnCalls.hub`): 9 December the Intercity to Zwolle, listed as the first
            // train of a way via Eindhoven, turned the route via Den Bosch into one via Eindhoven, where it never goes
            func word(_ p: Place) -> String { p == .denBosch ? "hertogenbosch" : "eindhoven" }
            let hubs: [Place] = RoutePlan.all.map(\.station)
            let fromList: Place? = upcoming.first(where: { $0.trip.first.tripId == v.tripId })?.to
            let listed: Place? = dest ?? fromList
            let pick: String? = OwnCalls.hub(current: word(r.station), listed: listed.map(word), hubs: hubs.map(word), calls: stops.map(\.name))
            let to: Place? = pick.flatMap { k in hubs.first { word($0) == k } }
            if let l = listed, l != r.station, to != l, stops.count >= 2 {
                rideLog("route · \(Self.logLabel(v)) doesn’t stop at \(l.short): stays via \(to?.short ?? r.station.short)")
            }
            if let to, to != r.station, let nr = RoutePlan.via(to) {
                itinEdit("replanOnto", by: TC.Itinerary.engine, at: legNo(0), parts: itinParts(nr, from: 0))     // (travel S7, U9)
                route = nr; legs = nr.legs(direction); distance = nil; maxDistance = legSpan
            }
        }
        boardedHere(v, stops: stops)
        noteBoarding(v, stops: stops)
        if vehicle == v { headsign = ""; noteHeadsign(v, stops: stops) }
        stayOnIfItGoes(stops)
        applyStops(stops, owner: v.tripId)
        lookForBetterStop(stops)                          // (0.54.28) off the plan: the way on from its calls, at once
        if !demo {
            // (0.39) its road, platforms and delay; saved on the phone for the stretches without signal
            if let c = await Transit.cachedLiveTrip(v.tripId), vehicle == v {
                // (0.42.9) its train number, now known: the plan may have split this very train
                if !c.trip.num.isEmpty, stayOnIfItGoes(stops, num: c.trip.num) { applyStops(stops, owner: v.tripId) }
                noteRideDetails(c.trip)
                RideCacheStore.shared.save(c.trip, tripId: v.tripId, at: c.at, trip: tripStart, force: true)
                if wakeRoute.isEmpty { noteWakeTrip(c.trip, at: c.at) }
            } else if vehicle == v {
                useSaved(v)
            }
        }
        refreshEta(force: true)
        pushActivity(force: true)
    }

    /// Your bus or train also goes to where a later leg starts, in time for it: stay on instead of changing. A Sprinter
    /// to Tilburg, then an Intercity to Breda, when the Sprinter goes on to Breda anyway and makes the same bus.
    /// 0.34 (`TrainRules.stayOn`): also when it goes to where the trip's last ride ends: stay on to there.
    /// 0.42.9: on 2026-11-27 the Intercity you were on went on to Eindhoven, where the plan changed at Tilburg to another
    /// train to Eindhoven and the bus from there; it rang at Tilburg. It only looked for the train at the next ride's
    /// boarding stop (the bus bay, a stop of its own by the station, often further than the 400 m it allowed) and by
    /// that bus's departure, never at where the next leg itself gets off, and only once, when the vehicle was found.
    /// Now, by the vehicle's own stops: where a later leg gets off (by place, or by the station's name) or where the
    /// ride after it gets on, no later than the planned ride gets there (+2 min) and a minute before the ride after it;
    /// always when the plan split one train (the same number); looked at again with each new answer of its stops.
    /// `num`: the vehicle's train number when its trip answer said it. True: the legs were merged.
    @discardableResult
    private func stayOnIfItGoes(_ stops: [TripStop], num known: String = "") -> Bool {
        guard let r = route, var custom = r.custom, var planned = r.planned, planned.count == custom.count,
              index + 1 < custom.count, let v = vehicle else { return false }
        let now = Date()
        let num: String = v.isTrain ? stayNum(v, known: known) : ""        // (a train's number only: buses' trip names repeat)
        let spots: [TrainRules.StayLeg] = custom.indices.map { k in
            let l: Leg = custom[k], p: PlannedRide = planned[k]
            return TrainRules.StayLeg(from: GeoPoint(l.from.coordinate), to: GeoPoint(l.to.coordinate), fromName: l.from.name,
                                      toName: l.to.name, departure: p.departure, arrival: p.arrival, tripId: p.tripId,
                                      num: p.isTrain ? p.num : "")
        }
        let calls: [TrainRules.StayCall] = stops.map { TrainRules.StayCall(name: $0.name, p: GeoPoint($0.coordinate), arrival: $0.arrival) }
        guard let hit = TrainRules.stayOn(index: index, legs: spots, tripId: v.tripId, num: num, calls: calls, now: now) else { return false }
        let k = hit.leg
        let to: Place
        var reachesAt: Date? = planned[k].arrival
        if let ci = hit.call {
            let s = stops[ci]
            let name = Fmt.place(s.name)
            to = Place(key: "s:\(s.name)|\(s.coordinate.latitude),\(s.coordinate.longitude)", name: s.name, short: name,
                       ids: ["\(s.coordinate.latitude),\(s.coordinate.longitude)"], coordinate: s.coordinate, spoken: name)
            reachesAt = s.arrival ?? reachesAt
        } else {
            to = custom[k].to
        }
        let skipped: [String] = custom[(index + 1)...k].map(\.from.short)
        let changeAt: String = custom[index].to.short
        let changeTime: String = (planned[index].arrival ?? legTo).map(Fmt.hhmm) ?? ""
        let was: PlannedRide = planned[index + 1]
        let wasLabel: String = was.num.isEmpty ? was.line : "\(was.line) \(TrainRules.digits(was.num))"
        let mineLabel: String = num.isEmpty ? Self.logLabel(v) : "\(v.line) \(TrainRules.digits(num))"
        let cur = custom[index]
        let nextRide: PlannedRide? = k + 1 < planned.count ? planned[k + 1] : nil
        var mine: PlannedRide = planned[index]
        mine.arrival = reachesAt
        custom = Array(custom[..<index]) + [Leg(mode: cur.mode, from: cur.from, to: to)] + Array(custom[(k + 1)...])
        planned = Array(planned[..<index]) + [mine] + Array(planned[(k + 1)...])
        let nr = RoutePlan(id: r.id, name: r.name, station: r.station, custom: custom, planned: planned, plannedEnd: r.plannedEnd)
        // (travel S7, INV-32, change-11) staying on by itself is an edit of the engine through the RebuildGate: on a
        // vehicle not confirmed for a minute, on a leg under 2 minutes old, near the stop or with nothing gained it is
        // refused (one `ride edit · refused` line) and the route stays as it is (looked at again with the next answer)
        let sameEnd: Bool = planned.last?.tripId == r.planned?.last?.tripId
        guard itinEdit("stayOn", by: TC.Itinerary.engine, at: legNo(index), parts: itinParts(nr, from: index),
                       gate: rebuildGate(newEnd: sameEnd ? nil : planned.last?.arrival, now: now)) else { return false }
        applyStayRoute(nr, to: to)
        rideLog(TrainRules.stayLog(vehicle: mineLabel, reaches: to.short, at: reachesAt.map(Fmt.hhmm) ?? "", changeAt: changeAt,
                                   changeTime: changeTime, next: wasLabel, nextTime: Fmt.hhmm(was.departure), sameTrain: hit.sameTrain))
        let no: String = skipped.joined(separator: ", ")
        if let nextRide {
            let then = nextRide.isTrain ? (nextRide.line == "IC" ? "Intercity" : nextRide.line) : "bus \(nextRide.line)"
            tellBus("Stay on to \(to.short)", "This \(v.title) goes on to \(to.short) in time for the same \(then) at \(Fmt.hhmm(nextRide.departure)): no change at \(no).")
        } else {
            tellBus("Stay on to \(to.short)", "This \(v.title) goes all the way to \(to.short): no change at \(no).")
        }
        return true
    }

    /// (0.42.9) The trip now stays on the vehicle you're on to `to` (this leg's new end), the rest as in `nr`: the
    /// wake-up for the new stop, no ring for the change it skips (one ringing for it goes), the lock screen and the
    /// change guide after it.
    private func applyStayRoute(_ nr: RoutePlan, to: Place, stay: Bool = true) {
        routeVersion += 1                                 // (travel S1b)
        clearChoices()
        route = nr
        legs = nr.legs(direction)
        distance = nil; arrival = nil; next = nil; legArrival = nil; legTo = nil
        maxDistance = legSpan
        // the wake-up goes by the new stop: not by the old one's live arrival or road
        wakeLive = nil; wakeRoute = []; etaTripReset(); legClosest = nil; awayLooked = false
        dropOldVersion()                                  // (travel S7, INV-29) the old version's offer and next rides go
        stayOnTo = stay ? to.short : nil
        if phase == .awake { phase = .sleeping; forceArrival = false; quietLeg = false }
        if case .alarm = phase {
            // it rang for the change it now skips: that ring goes, the alarm is for the new stop
            ringInUse = false; ringNote = nil
            alertTask?.cancel(); alertTask = nil; alertLevel = .none; alertSince = nil     // (0.54.21)
            sound.stop(); cancelAgain()
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [WristNotice.alarmId, WristNotice.againId])
            phase = .sleeping; forceArrival = false; quietLeg = false
        }
        watchTrains()
        updateChangeGuide()
        pushActivity(force: true)
        Task { await loadUpcoming(force: true) }
    }

    // MARK: (0.43.2) a way home already on: off at your own home stop

    private var homeLooked: String?

    /// Once per trip (and again after a switch changed its last ride): a way home started anywhere (by itself, from a
    /// plan, a resumed one) gets Fastest trip's look (`Transit.homeAlight`): off at your own home stop when its last ride
    /// calls there. Only while that stop is still at least 2 minutes off and never while it rings on the last leg
    /// (`HomeAlight.runningKeep`); on the last leg the wake-up goes by the new stop, as staying on does.
    private func recheckHome() {
        guard !demo, direction == .home, let r = route, let custom = r.custom, let planned = r.planned,
              custom.count == planned.count, let lastLeg = custom.last, let lastRide = planned.last, !lastRide.tripId.isEmpty else { return }
        let key: String = "\(tripStart?.timeIntervalSince1970 ?? 0)|\(lastRide.tripId)|\(custom.count)"
        guard homeLooked != key else { return }
        homeLooked = key
        let own: [HomeAlight.Own] = StopsStore.shared.boardStops.map { b in
            HomeAlight.Own(id: b.id, point: b.lat.flatMap { a in b.lon.map { GeoPoint(lat: a, lon: $0) } })
        }
        guard !own.isEmpty else { return }
        let place = GeoPoint(lat: Place.home.coordinate.latitude, lon: Place.home.coordinate.longitude)
        let speed: Double = HabitStore.pedestrianSpeed() ?? WalkFirst.plannerSpeed
        let start: Date? = tripStart
        Task { [weak self] in
            guard let stops = await Transit.boardStops(lastRide.tripId, maxAge: RideTick.tripCache) else { return }
            guard let me = self, me.tripStart == start, me.route?.planned?.last?.tripId == lastRide.tripId else { return }
            let calls: [HomeAlight.Call] = stops.map { HomeAlight.Call(id: $0.id, name: $0.name, point: $0.point, arrival: $0.arrival ?? $0.departure) }
            guard let fi = HomeAlight.index(of: lastLeg.from.ids.first ?? "", point: GeoPoint(lastLeg.from.coordinate), in: calls),
                  let ti = HomeAlight.index(of: "", point: GeoPoint(lastLeg.to.coordinate), in: calls, after: fi),
                  let pi = HomeAlight.pick(calls: calls, from: fi, plannerTo: ti, own: own, place: place, speed: speed),
                  let at = calls[pi].arrival else { return }
            me.applyHomeStop(calls[pi], at: at, was: lastLeg.to.name, wasAt: lastRide.arrival, speed: speed, place: place)
        }
    }

    // MARK: (0.52.5) a bus or train you didn't plan: off at its stop nearest where you're going

    /// The ride started on one you didn't plan (by itself, or picked on board).
    private var unplannedStart = false
    private var exitLooked: String?
    /// "Bolkenplein isn't on the 158 · nearest: Veghel, Noord": your own stop isn't one of its stops.
    @Published private(set) var exitNote: String?

    /// Field, 2 December: the 158 to Veghel started by itself and woke you for Veghel, Busstation while Bolkenplein is
    /// nearer home. Of its stops still to come, the one with the shortest walk to Home (or where the trip goes) is your
    /// stop (`RideStops.nearest`), on the last leg; when your own home stop isn't one of them, it says so. Once a ride
    /// (and again after its last ride changed); only the stop: the wake rules stay as they are.
    private func recheckExit() {
        guard !demo, unplannedStart, let r = route, let custom = r.custom, let planned = r.planned,
              custom.count == planned.count, let lastLeg = custom.last, let lastRide = planned.last, !lastRide.tripId.isEmpty else { return }
        let key: String = "\(tripStart?.timeIntervalSince1970 ?? 0)|\(lastRide.tripId)|\(custom.count)"
        guard exitLooked != key else { return }
        exitLooked = key
        let home: Bool = direction == .home
        let dest: CLLocationCoordinate2D = home ? Place.home.coordinate : lastLeg.to.coordinate
        let place = GeoPoint(lat: dest.latitude, lon: dest.longitude)
        let speed: Double = HabitStore.pedestrianSpeed() ?? WalkFirst.plannerSpeed
        let own: [(name: String, point: GeoPoint)] = home ? StopsStore.shared.boardStops.compactMap { (b: BoardStop) -> (name: String, point: GeoPoint)? in
            guard let a = b.lat, let o = b.lon else { return nil }
            return (name: Fmt.place(b.short), point: GeoPoint(lat: a, lon: o))
        } : []
        let start: Date? = tripStart
        let line: String = lastRide.line
        let train: Bool = lastLeg.mode == .train
        Task { [weak self] in
            guard let stops = await Transit.boardStops(lastRide.tripId, maxAge: RideTick.tripCache) else { return }
            guard let me = self, me.tripStart == start, me.route?.planned?.last?.tripId == lastRide.tripId else { return }
            let calls: [RideStops.Call] = stops.map { RideStops.Call(name: $0.name, point: $0.point, arrival: ($0.arrival ?? $0.departure)?.timeIntervalSince1970) }
            let hc: [HomeAlight.Call] = stops.map { HomeAlight.Call(id: $0.id, name: $0.name, point: $0.point, arrival: $0.arrival ?? $0.departure) }
            guard let fi = HomeAlight.index(of: lastLeg.from.ids.first ?? "", point: GeoPoint(lastLeg.from.coordinate), in: hc) else { return }
            let ti: Int = HomeAlight.index(of: "", point: GeoPoint(lastLeg.to.coordinate), in: hc, after: fi) ?? -1
            let pi: Int? = RideStops.nearest(calls: calls, from: fi, current: ti, place: place, speed: speed)
            let best: Int? = pi ?? (ti >= 0 ? ti : nil)
            me.exitNote = RideStops.notOn(own: own, calls: calls, from: fi, line: line, isTrain: train, nearest: best.map { HomeAlight.fullName(calls[$0].name) })
            if let n = me.exitNote { me.rideLog("exit · \(n)") }
            guard let pi, let at = hc[pi].arrival else {
                me.rideLog("exit · \(lastLeg.to.name) is already its stop nearest \(home ? "home" : lastLeg.to.short)")
                return
            }
            me.applyHomeStop(hc[pi], at: at, was: lastLeg.to.name, wasAt: lastRide.arrival, speed: speed, place: place, why: "nearest \(home ? "home" : lastLeg.to.short) on it",
                             edit: "myStop")
        }
    }

    // MARK: (0.52.5) your stop, by hand: tap a stop ahead

    /// The stop before the one you tapped, for Undo (the route as it was).
    struct YourStopUndo: Equatable {
        let route: RoutePlan
        let to: Place
        let name: String
        static func == (a: YourStopUndo, b: YourStopUndo) -> Bool { a.name == b.name && a.to == b.to }
    }
    @Published private(set) var yourStopUndo: YourStopUndo?

    /// A stop ahead can be your stop: on the last leg of a trip you planned or that was planned on from on board.
    var canSetYourStop: Bool {
        guard phase == .sleeping || phase == .awake, index == legs.count - 1, let r = route else { return false }
        return r.custom != nil && r.planned != nil && r.custom?.count == r.planned?.count
    }

    /// "Your stop: Bolkenplein": the tapped stop is where this leg gets off now, the wake-up goes by it (as staying on
    /// does); Undo puts back the one it had.
    func setYourStop(_ s: TripStop) {
        guard canSetYourStop, let r = route, let lastLeg = r.custom?.last, let at = s.arrival, at > Date() else { return }
        let undo = YourStopUndo(route: r, to: lastLeg.to, name: s.name)
        let c = HomeAlight.Call(id: "", name: s.name, point: GeoPoint(s.coordinate), arrival: at)
        let place = GeoPoint(lastLeg.to.coordinate)
        applyHomeStop(c, at: at, was: lastLeg.to.name, wasAt: r.planned?.last?.arrival, speed: HabitStore.pedestrianSpeed() ?? WalkFirst.plannerSpeed,
                      place: place, why: "by hand", force: true, edit: "yourStop", by: TC.Itinerary.user)
        yourStopUndo = undo
        if !vehicleAllStops.isEmpty { applyStops(vehicleAllStops, owner: vehicleStopsOwner) }
    }

    func undoYourStop() {
        guard let u = yourStopUndo else { return }
        yourStopUndo = nil
        rideLog("your stop · back to \(u.to.name)")
        itinEdit("yourStop", by: TC.Itinerary.user, at: legNo(index), parts: itinParts(u.route, from: index))     // (travel S7, U9)
        applyStayRoute(u.route, to: u.to, stay: false)
        if !vehicleAllStops.isEmpty { applyStops(vehicleAllStops, owner: vehicleStopsOwner) }
    }

    func dropYourStopUndo() { yourStopUndo = nil }

    /// (travel S7) `kind`, `by`: the itinerary edit it is (your home stop by itself, the stop nearest where you go on
    /// one you didn't plan, your own stop by hand).
    private func applyHomeStop(_ c: HomeAlight.Call, at: Date, was: String, wasAt: Date?, speed: Double, place: GeoPoint,
                               why: String = "your stop", force: Bool = false, edit kind: String = "homeStop",
                               by: String = TC.Itinerary.engine) {
        guard let r = route, var custom = r.custom, var planned = r.planned, let lastLeg = custom.last, let lastRide = planned.last else { return }
        let onLast: Bool = index == custom.count - 1
        let ringing: Bool = { if case .alarm = phase { return true }; return false }()
        guard force || HomeAlight.runningKeep(arrival: at, now: Date(), onLastLeg: onLast, ringing: ringing) else { return }
        let name: String = HomeAlight.fullName(c.name)
        let to = Place(key: "s:\(c.name)|\(c.point.lat),\(c.point.lon)", name: c.name, short: name, ids: ["\(c.point.lat),\(c.point.lon)"],
                       coordinate: .init(latitude: c.point.lat, longitude: c.point.lon), spoken: name)
        custom[custom.count - 1] = Leg(mode: lastLeg.mode, from: lastLeg.from, to: to)
        var ride: PlannedRide = lastRide
        ride.arrival = at
        planned[planned.count - 1] = ride
        let nr = RoutePlan(id: r.id, name: r.name, station: r.station, custom: custom, planned: planned, plannedEnd: r.plannedEnd)
        let walk: Int = HomeAlight.walkMinutes(c.point, place, speed: speed)
        let wasTime: String = wasAt.map { " " + Fmt.hhmm($0) } ?? ""
        rideLog("home · off at \(c.name) \(Fmt.hhmm(at)) (\(why), \(walk) min walk) instead of \(was)\(wasTime) · on the way")
        homeLooked = "\(tripStart?.timeIntervalSince1970 ?? 0)|\(ride.tripId)|\(custom.count)"
        exitLooked = homeLooked
        // (travel S7, U9) the last leg's new stop is an edit of that leg
        itinEdit(kind, by: by, at: legNo(custom.count - 1), parts: itinParts(nr, from: custom.count - 1))
        if onLast {
            applyStayRoute(nr, to: to, stay: false)
        } else {
            route = nr
            legs = nr.legs(direction)
            pushActivity(force: true)
        }
    }

    // MARK: (0.42.9) the best place to get off

    /// A faster way from a later stop of the vehicle you're on (`BetterStop`): offered, taken only with a tap.
    /// (0.54.28) `offPlan`: you're on another one than the leg was planned with, or one that doesn't stop at its stop
    /// (`OwnCalls`): "Get off at 's-Hertogenbosch 17:50 · bus 306 17:58 · home 18:33".
    struct BetterOffer: Equatable {
        let stop: Place
        let reachesAt: Date             // when the vehicle gets there
        let trip: DoorTrip              // the plan from there
        let text: String
        let log: String
        var offPlan: Bool = false
        /// (travel S1u) The trip whose calls it was planned from: the way on's owner for the travel core (U3).
        var vehicleId: String = ""
    }
    @Published private(set) var betterOffer: BetterOffer?
    /// (travel S1u) The way-on stop the travel core took by itself, being taken now (its offer isn't told meanwhile).
    private var wayOnPending: String?
    /// (travel S1u review) That offer's quiet word, held while it is being taken: told after all when it isn't taken.
    private var wayOnHeld: UNMutableNotificationContent?
    private var betterAt = Date.distantPast
    private var betterTask: Task<Void, Never>?
    private var betterKept: Set<String> = []        // stops you said "Keep my plan" to, this trip

    /// (0.54.28) The vehicle you're on doesn't call at this leg's stop (`OwnCalls.doesntStop`): "This train doesn't stop
    /// at Eindhoven". The ride screen then goes by its own calls, and the way on is planned from them (`lookForBetterStop`).
    @Published private(set) var notStopping: String?
    /// The way on from its calls is being looked for; looked, and none found yet.
    @Published private(set) var offLooking = false
    @Published private(set) var offNone = false
    private var ownLogged: String?

    /// Its own calls against this leg's stop (each new answer of its stops).
    private func updateOwnCalls(_ stops: [TripStop]) {
        defer { sendTravel() }                            // (travel S1b)
        guard !demo, let l = leg, let v = vehicle, plannedRide(index)?.tripId != v.tripId else {
            if notStopping != nil { notStopping = nil; offNone = false }
            return
        }
        let calls: [TrainRules.StayCall] = stops.map { TrainRules.StayCall(name: $0.name, p: GeoPoint($0.coordinate), arrival: $0.arrival) }
        let off: Bool = OwnCalls.doesntStop(GeoPoint(l.to.coordinate), name: l.to.name, in: calls)
        let words: String? = off ? OwnCalls.words(isTrain: v.isTrain, stop: l.to.short) : nil
        guard words != notStopping else { return }
        notStopping = words
        offNone = false
        guard off else { return }
        let key: String = "\(v.tripId)|\(l.to.key)"
        if ownLogged != key {
            ownLogged = key
            let n: Int = OwnCalls.next(calls, now: Date())
            let next: String? = n >= 0 ? "\(Fmt.place(stops[n].name)) \(stops[n].arrival.map(Fmt.hhmm) ?? "")" : nil
            rideLog(OwnCalls.log(vehicle: Self.logLabel(v), stop: l.to.short, next: next, last: stops.last.map { Fmt.place($0.name) }))
        }
        // (a new state: looked at at once, within the same limits)
        betterAt = .distantPast
    }

    /// The vehicle's stops go on past where this leg gets off: plan from a few of them (at most every 5 minutes, a
    /// question each, on the planner's own limits), and offer one that gets you there sooner.
    /// (0.54.28) Also on your own two routes, and when you're on another one than planned: from the leg's stop itself
    /// too; and when it doesn't call at the leg's stop, from its calls still to come (the plan's time is out of reach).
    private func lookForBetterStop(_ all: [TripStop]) {
        guard !demo, betterOffer == nil, betterTask == nil, let v = vehicle, phase == .sleeping || phase == .awake,
              let r = route, r.single == nil, let l = leg, let final = legs.last else { return }
        let now = Date()
        guard now.timeIntervalSince(betterAt) >= BetterStop.every else { return }
        // (travel S1c review) NS says it ends early today: only its stops up to there (the frame's cut), so your stop past
        // the cut is not among them and the way on is planned from the stops it does reach (never "Finding…" forever)
        let stops: [TripStop] = TravelSnap.lookCalls(all, names: \.name, frame: TravelHost.shared.frame.ride,
                                                     tripId: v.tripId, legIndex: index)
        let calls: [TrainRules.StayCall] = stops.map { TrainRules.StayCall(name: $0.name, p: GeoPoint($0.coordinate), arrival: $0.arrival) }
        let stop: Int = TrainRules.callAt(GeoPoint(l.to.coordinate), name: l.to.name, in: calls, now: now) ?? -1
        // (travel S1u) also when the frame says it never reaches the leg's stop by its own calls: the planned ride too
        let frameOff: Bool = TravelSnap.notCalling(TravelHost.shared.frame.ride, tripId: v.tripId, legIndex: index)
        let off: Bool = (notStopping != nil || frameOff) && stop < 0
        let offPlan: Bool = off || (plannedRide(index).map { $0.tripId != v.tripId } ?? false)
        // (as before: with legs after this one, or off the plan; never on a leg whose stop it already passed)
        guard off || (stop >= 0 && (index + 1 < legs.count || offPlan)) else { return }
        let dest: Place = tripDest ?? final.to
        let picks: [Int] = OwnCalls.picks(calls: calls, stop: stop, offPlan: offPlan, dest: GeoPoint(dest.coordinate), now: now)
            .filter { !betterKept.contains(stops[$0].name) }
        // (it doesn't stop there: the plan's time can't be had, any way on is better)
        let current: Date? = off ? Date.distantFuture : (arrival ?? r.planned?.last?.arrival)
        // (no time for the plan yet: looked at again with the next answer, not in 5 minutes)
        guard let current else { return }
        betterAt = now
        guard !picks.isEmpty else {
            if off { offNone = true }
            return
        }
        let changes: Int = off ? Int.max : legs.count - index - 1
        let destKey: String = "\(dest.coordinate.latitude),\(dest.coordinate.longitude)"
        let destWord: String = direction == .home ? "home" : dest.short
        if off { offLooking = true }
        betterTask = Task { [weak self] in
            var options: [BetterStop.Option] = []
            var plans: [Int: DoorTrip] = [:]
            for i in picks {
                guard let a = calls[i].arrival else { continue }
                let from: String = "\(calls[i].p.lat),\(calls[i].p.lon)"
                let found: [DoorTrip] = await Transit.plan(from: from, to: destKey, modes: nil, at: a.addingTimeInterval(BetterStop.changeRoom),
                                                           count: 3, maxTransfers: 2)
                guard let self, !Task.isCancelled else { return }
                guard self.vehicle == v else { self.betterTask = nil; self.offLooking = false; return }
                let ok: [DoorTrip] = found.filter { $0.first.tripId != v.tripId && $0.first.departure >= a.addingTimeInterval(BetterStop.changeRoom) }
                guard let t = ok.min(by: { $0.last.arrival < $1.last.arrival }), RoutePlan.from(t) != nil else { continue }
                options.append(BetterStop.Option(stop: i, arrival: t.last.arrival, changes: t.rides.count - 1))
                plans[i] = t
            }
            guard let self else { return }
            self.betterTask = nil
            self.offLooking = false
            guard self.vehicle == v, self.betterOffer == nil,
                  let o = BetterStop.best(current: current, currentChanges: changes, options: options), let t = plans[o.stop] else {
                if off, self.vehicle == v { self.offNone = true }
                return
            }
            self.offNone = false
            self.offerBetterStop(stops[o.stop], trip: t, current: current, destWord: destWord, offPlan: offPlan, owner: v.tripId)
        }
    }

    private func offerBetterStop(_ s: TripStop, trip t: DoorTrip, current: Date, destWord: String, offPlan: Bool = false,
                                 owner: String = "") {
        let name = Fmt.place(s.name)
        let stop = Place(key: "s:\(s.name)|\(s.coordinate.latitude),\(s.coordinate.longitude)", name: s.name, short: name,
                         ids: ["\(s.coordinate.latitude),\(s.coordinate.longitude)"], coordinate: s.coordinate, spoken: name)
        let f = t.first
        let trainName: String = f.line == "IC" ? "Intercity" : f.line
        let what: String = f.isTrain ? trainName : "bus \(f.line)"
        let then: String = "\(what) at \(Fmt.hhmm(f.departure))"
        let newAt: String = Fmt.hhmm(t.last.arrival)
        let reaches: Date = s.arrival ?? t.first.departure
        let text: String = offPlan
            ? OwnCalls.offerText(stop: name, at: Fmt.hhmm(reaches), then: OwnCalls.rideWords(line: Transit.trainLabel(f.line), isTrain: f.isTrain, at: Fmt.hhmm(f.departure)),
                                 dest: destWord, destAt: newAt)
            : BetterStop.offerText(stop: name, dest: destWord, newAt: newAt, oldAt: Fmt.hhmm(current), then: then)
        let minutes: Int = current == Date.distantFuture ? 0 : BetterStop.minutesSooner(current: current, better: t.last.arrival)
        let log = BetterStop.log(stop: name, dest: destWord, newAt: newAt, minutes: minutes) + (offPlan ? " · off the plan" : "")
        // (travel S7, INV-32, change-10) offered only as the engine's edit, a better stop through the RebuildGate
        // (confirmed, the leg 2 minutes old, not near the stop, 3 minutes gained on the live trip end, or a change fewer
        // with the change off this vehicle counted): refused, nothing is offered
        guard offerEdit(stop: stop, trip: t, offPlan: offPlan) else { return }
        betterOffer = BetterOffer(stop: stop, reachesAt: reaches, trip: t, text: text, log: log, offPlan: offPlan,
                                  vehicleId: owner)
        rideLog(log)
        sendTravel()                                      // (travel S1u) on a confirmed vehicle the core takes it by itself
        pushActivity(force: true)
        // a quiet word (no sound): the card on the ride screen has the buttons
        let c = UNMutableNotificationContent()
        c.title = offPlan ? (notStopping ?? "A faster way \(destWord)") : "Stay on to \(name)"
        c.body = text
        c.sound = nil
        c.interruptionLevel = .passive
        c.userInfo = ["kind": "info"]
        // (travel S1u) being taken by itself: its own notice says so, not this one (held, told if it isn't taken)
        guard wayOnPending == nil else { wayOnHeld = c; return }
        postBetterStopNotice(c)
    }

    /// The better-stop offer's quiet word, with the trip's notices.
    private func postBetterStopNotice(_ c: UNMutableNotificationContent) {
        tripNotice(c, .headsUp, category: WristNotice.tripCategory)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "betterstop", content: c, trigger: nil)) { _ in }
    }

    /// "Do this": this leg goes on to that stop (the wake-up there), then the new plan from there.
    /// (0.54.28) On your own two routes too: the trip becomes a planned one, the vehicle you're on as this leg's ride.
    /// (travel S1u) `byItself`: the travel core took it (U3, `adoptWayOn`), not a tap. True: taken.
    /// (review) Taken by itself, the plan is checked first: when it can't be applied the offer stays for "Do this",
    /// with a line saying so.
    @discardableResult
    func takeBetterStop(byItself: Bool = false) -> Bool {
        guard let o = betterOffer else { return false }
        if byItself, !betterStopApplies(o) {
            rideLog("better stop · not taken by itself: the plan can’t be applied · Do this stays")
            return false
        }
        betterOffer = nil
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["betterstop"])
        guard let r = route, r.single == nil, index < legs.count,
              let from = RoutePlan.from(o.trip), let newLegs = from.custom, let newRides = from.planned else { return false }
        var custom: [Leg] = r.custom ?? legs
        var planned: [PlannedRide] = r.planned ?? legs.map { l in
            PlannedRide(tripId: "", line: "", isTrain: l.mode == .train, departure: legFrom ?? tripStart ?? Date())
        }
        guard planned.count == custom.count, index < custom.count else { return false }
        let cur = custom[index]
        var mine: PlannedRide = planned[index]
        if let v = vehicle, mine.tripId != v.tripId {
            mine = PlannedRide(tripId: v.tripId, line: v.line, isTrain: v.isTrain, departure: legFrom ?? mine.departure, headsign: headsign)
        }
        mine.arrival = o.reachesAt
        custom = Array(custom[..<index]) + [Leg(mode: cur.mode, from: cur.from, to: o.stop)] + newLegs
        planned = Array(planned[..<index]) + [mine] + newRides
        let last: Place = custom.last?.to ?? o.stop
        let nr = RoutePlan(id: r.custom == nil ? "trip-own-\(o.trip.id)" : r.id, name: r.custom == nil ? "To \(last.short)" : r.name,
                           station: r.custom == nil ? last : r.station, custom: custom, planned: planned, plannedEnd: from.plannedEnd)
        notStopping = nil; offNone = false
        // (travel S7, U9) "Do this" is your edit from this leg on; the way on taken by itself (U3), the engine's
        itinEdit(o.offPlan ? "ownCallsReroute" : "betterStop", by: byItself ? TC.Itinerary.engine : TC.Itinerary.user,
                 at: legNo(index), parts: itinParts(nr, from: index))
        applyStayRoute(nr, to: o.stop, stay: !o.offPlan)
        rideLog(o.log + (byItself ? " · taken by itself (U3)" : " · taken"))
        Task { await refreshVehicle() }
        return true
    }

    /// (travel S1u review) `takeBetterStop`'s own checks of the plan, before anything is cleared: a route of legs, and
    /// the offer's plan can be made a route of this one's length.
    private func betterStopApplies(_ o: BetterOffer) -> Bool {
        guard let r = route, r.single == nil, index < legs.count, let from = RoutePlan.from(o.trip),
              from.custom != nil, from.planned != nil else { return false }
        let customCount: Int = r.custom?.count ?? legs.count
        let plannedCount: Int = r.planned?.count ?? legs.count
        return plannedCount == customCount && index < customCount
    }

    /// (travel S1u, user decision U3) The travel core adopted the way on (`adoptWayOn`): "Do this" runs here when it
    /// is still that offer, for the same vehicle, the alarm isn't ringing, the vehicle you're on is confirmed by its own
    /// GPS or live data now (`travelHow`, review: never a pick by its times alone) and it reaches that stop more than a
    /// minute from now (review: never a stop it already passed); the wake-up goes to that stop. The core then sees the
    /// moved leg in the next snapshot and gives its notice ("Your stop changed to 's-Hertogenbosch; the alarm moved",
    /// `wayOnNotice`). Else the offer stays for a tap, with its quiet word, and no notice comes.
    private func adoptWayOn(vehicleKey: String, stopKey: String) {
        wayOnPending = nil
        let held: UNMutableNotificationContent? = wayOnHeld
        wayOnHeld = nil
        let now = Date()
        let offer: BetterOffer? = betterOffer
        var how = "none"
        if let v = vehicle, let l = leg { how = travelHow(v, times: travelTimes(l), now: now) }
        let sameOffer: Bool = offer.map { o in o.offPlan && o.stop.key == stopKey } ?? false
        let reachesIn: Double = offer.map { o in o.reachesAt.timeIntervalSince(now) } ?? 0
        let riding: Bool = phase == .sleeping || phase == .awake
        if let why = TravelSnap.wayOnRefusal(sameOffer: sameOffer, sameVehicle: vehicle?.tripId == vehicleKey,
                                             riding: riding, how: how, reachesIn: reachesIn) {
            rideLog("better stop · not taken by itself: \(why) · Do this stays")
            if let c = held, sameOffer, betterOffer != nil { postBetterStopNotice(c) }
            return
        }
        guard takeBetterStop(byItself: true) else {
            if let c = held, sameOffer, betterOffer != nil { postBetterStopNotice(c) }
            return
        }
        sendTravel()                                      // the moved leg to the core: its notice
    }

    /// (travel S1u) The core's notice that the wake-up moved: quiet (no sound) like the offer it replaces, with the
    /// trip's notices.
    private func wayOnNotice(title: String, body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = nil
        c.interruptionLevel = .active
        c.userInfo = ["kind": "info"]
        tripNotice(c, .headsUp, category: WristNotice.tripCategory)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "wayon", content: c, trigger: nil)) { _ in }
    }

    /// "Keep my plan": not offered again for that stop on this trip.
    func keepPlanNotBetterStop() {
        guard let o = betterOffer else { return }
        betterKept.insert(o.stop.name)
        betterOffer = nil
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["betterstop"])
        rideLog("better stop · kept the plan (not at \(o.stop.short))")
    }

    /// The train number of the vehicle you're on: from its trip answer, else the ride this leg was planned with when
    /// it's that one, else the departures listed (`upcoming`).
    private func stayNum(_ v: Vehicle, known: String) -> String {
        if !known.isEmpty { return known }
        if let p = plannedRide(index), p.tripId == v.tripId, !p.num.isEmpty { return p.num }
        return upcoming.first(where: { $0.trip.first.tripId == v.tripId })?.trip.first.num ?? ""
    }

    /// (0.42.9) Where the vehicle really goes, for the ride's headline: its trip's last stop (else the planned headsign).
    private func noteHeadsign(_ v: Vehicle, stops: [TripStop]) {
        if let last = stops.last?.name, !last.isEmpty { headsign = Fmt.place(last); return }
        if headsign.isEmpty, let p = plannedRide(index), p.tripId == v.tripId, !p.headsign.isEmpty { headsign = Fmt.place(p.headsign) }
    }

    /// It got you there: how late it was against its timetable (by its own live times when it has them), so next time
    /// a change after it gets the room it needs.
    /// (0.35) The ride just ended, kept for Your year in travel (`TravelLogStore`, this phone only): from the planned
    /// departure once that had passed (else from when the leg began), its line, stops, kilometres and your coach.
    /// Nil: under a minute, nothing to keep.
    private func keepRide(_ l: Leg, tripStart ts: Date) -> String? {
        let now = Date()
        let planned: PlannedRide? = plannedRide(index)
        var dep: Date = legStart
        if let p = planned?.departure, p > legStart, p < now { dep = p }
        guard now.timeIntervalSince(dep) >= 60 else { return nil }
        let train: Bool = vehicle?.isTrain ?? planned?.isTrain ?? (l.mode == .train)
        let label: String = vehicle?.title ?? planned.map { Vehicle(tripId: $0.tripId, line: $0.line, isTrain: $0.isTrain).title } ?? l.mode.title
        let share = FriendTravelShare.shared
        let coach: Int? = train && vehicle != nil && share.coachTrip == vehicle?.tripId ? share.coach?.n : nil
        let metres: Double = Geo.metres(GeoPoint(l.from.coordinate), GeoPoint(l.to.coordinate))
        let id = "r" + String(Int(dep.timeIntervalSince1970), radix: 36) + "-\(index)"
        TravelLogStore.shared.add(RideRecord(id: id, trip: ts, dep: dep, arr: now, train: train, label: label, from: l.from.short,
                                             to: l.to.short, km: TravelYear.km(metres: metres, train: train), coach: coach))
        return id
    }

    private func noteDelay(_ v: Vehicle, at stop: Place, rideId: String? = nil) {
        let now = Date(), start = tripStart
        Task {
            guard let t = await Transit.liveTrip(v.tripId) else { return }
            let target = CLLocation(latitude: stop.coordinate.latitude, longitude: stop.coordinate.longitude)
            func d(_ i: Int) -> Double { target.distance(from: CLLocation(latitude: t.stops[i].coordinate.latitude, longitude: t.stops[i].coordinate.longitude)) }
            guard let i = t.stops.indices.min(by: { d($0) < d($1) }), d(i) < 1200, let sch = t.stops[i].scheduled else { return }
            // no live times: when you got there (it notices a little before the stop)
            let real = t.live ? (t.stops[i].arrival ?? now) : now.addingTimeInterval(45)
            let late = real.timeIntervalSince(sch) / 60
            DelayBook.shared.record(line: v.line, stop: t.stops[i].name, scheduled: sch, delay: late)
            self.noteLate(v, mins: late, tripStart: start)
            if v.isTrain, start != nil, start == self.tripStart { self.trainLate.append(late); self.considerClaim() }   // (0.36)
            if let rideId { TravelLogStore.shared.noteLate(rideId, mins: late) }
        }
    }

    /// (0.35) A ride's delay at your stop, for today's ranking ("the 305 was 18 min late"): the trip keeps its latest
    /// ride; once it's scored already (the last ride's delay comes after), its board entry gets it. Not a trip since then.
    private func noteLate(_ v: Vehicle, mins: Double, tripStart start: Date?) {
        guard mins >= 1, start != nil, start == tripStart else { return }
        let w = ScoreRules.worse(tripLate, (line: v.isTrain ? v.title : v.line, mins: mins))
        tripLate = w
        if let id = lastScore?.entry.id { ScoreBook.shared.noteLate(id, line: w.line, mins: w.mins) }
    }

    // MARK: "I'm actually on…": picked by hand during the ride (0.20.5)

    static let stillOnId = "still-on"
    static let stillOnCategory = "STILLON"

    /// What the sheet lists now (`RidePick.gather`): the one it shows and the ones it's choosing between, and the buses
    /// and trains of the live map pieces around you that move with you or are within 600 m of you (by their own fresh
    /// GPS fix, else by their times), each judged on your fixes as the matcher does; with where each one goes.
    func handPickChoices() async -> [RidePick.Row] {
        guard phase == .sleeping || phase == .awake, let here = lastFix, here.horizontalAccuracy >= 0 else { return [] }
        let now = Date()
        let segs = await Transit.$urgent.withValue(true) { await Transit.vehicles(near: here.coordinate, radiusDeg: 0.02, allTrips: true) }
        var tracks = VehicleTrack.group(Transit.noCatchUp(segs, asOf: now).map { MapPiece($0) })
        var modes: [String: String] = [:]
        for s in segs where modes[s.tripId] == nil { modes[s.tripId] = s.mode }
        // the one it shows and the ones it's choosing between, also when the map pieces around you don't have them
        var known = cands.map(\.vehicle)
        if let v = vehicle { known.insert(v, at: 0) }
        var seen = Set(tracks.map(\.tripId))
        let missing = known.filter { seen.insert($0.tripId).inserted }
        let jobs: [@Sendable () async -> LiveTrip?] = missing.map(\.tripId).map { id in { @Sendable in await Transit.liveTrip(id) } }
        let trips = await Progressive.all(jobs)
        for (v, t) in zip(missing, trips) {
            guard let t else { continue }
            RealPositionsStore.shared.learn(v.tripId, trip: t)
            if modes[v.tripId] == nil { modes[v.tripId] = t.mode }
            if !t.headsign.isEmpty { headsignOf[v.tripId] = Fmt.place(t.headsign) }
            if let k = VehicleTrack(tripId: v.tripId, line: v.line, isTrain: v.isTrain, trip: t.noCatchUp(asOf: now, isTrain: v.isTrain)) {
                tracks.append(k)
            }
        }
        tracks = await RealPositionsStore.shared.forMatcher(tracks, skip: feedsSkip)
        let judged = VehicleMatch.judgeAll(recentFixes, tracks, strictTimes: false)
        let here2 = lastFix ?? here
        var rows = RidePick.gather(here: GeoPoint(here2.coordinate), now: Date(), tracks: tracks, judged: judged,
                                   candidates: cands.map(\.vehicle.tripId), current: vehicle?.tripId, modes: modes)
        // (0.45.1) and every line leaving the stops around you lately, so the one you're on is always there to pick
        rows = RidePick.addStops(rows, await pickStopRides(near: here2), now: Date())
        // where each one goes (its trip, asked once a sheet)
        let ask = rows.map(\.tripId).filter { headsignOf[$0] == nil }
        let headJobs: [@Sendable () async -> String?] = ask.map { id in { @Sendable in await Transit.liveTrip(id)?.headsign } }
        let heads = await Progressive.all(headJobs)
        if headsignOf.count > 200 { headsignOf = [:] }
        for (id, h) in zip(ask, heads) { if let h, !h.isEmpty { headsignOf[id] = Fmt.place(h) } }
        for k in rows.indices { rows[k].headsign = headsignOf[rows[k].tripId] ?? "" }
        return rows
    }

    /// (0.45.1) The departures of the stops within 500 m of you from 20 minutes ago (`RidePick.addStops`), for the
    /// "I'm actually on…" sheet; asked once a minute at most within 150 m of where they were asked (the sheet looks
    /// every 10 s).
    private func pickStopRides(near loc: CLLocation) async -> [RidePick.StopRide] {
        let now = Date()
        if let k = pickStopsKept, now.timeIntervalSince(k.at) < 60, loc.distance(from: k.at2) < 150 { return k.rides }
        let stops: [Transit.NearStop] = await Transit.$urgent.withValue(true) { await Transit.nearStops(loc.coordinate) }
        let close: [Transit.NearStop] = Array(stops.filter { $0.meters <= RidePick.stopsNear }.prefix(6))
        guard !close.isEmpty else { return [] }
        let byId: [String: Transit.NearStop] = Dictionary(close.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let deps: [BoardDeparture] = await Transit.$urgent.withValue(true) {
            await Transit.board(stopIds: close.map(\.id), from: now.addingTimeInterval(-RidePick.stopsBack), n: 40)
        }
        let rides: [RidePick.StopRide] = deps.compactMap { d in
            guard let s = byId[d.stopId] else { return nil }
            return RidePick.StopRide(tripId: d.tripId, line: d.line, isTrain: d.train, headsign: Fmt.place(d.headsign),
                                     stop: Fmt.place(d.stopName.isEmpty ? s.name : d.stopName), time: d.time, metres: s.meters,
                                     cancelled: d.cancelled)
        }
        pickStopsKept = (now, loc, rides)
        return rides
    }
    private var pickStopsKept: (at: Date, at2: CLLocation, rides: [RidePick.StopRide])?

    /// A row picked in the sheet, looked at before the ride takes it.
    struct HandPick: Identifiable {
        let vehicle: Vehicle
        let stops: [TripStop]
        let route: RoutePlan?           // the rest planned again from it (nil: the route stays)
        let alternatives: [DoorTrip]
        let warning: String?            // it doesn't go to this leg's stop: what then (asked before switching)
        let leg: Int
        let routeId: String?
        let metres: Double?             // how far from you it was in the sheet, and by what (for the field log)
        let byGPS: Bool
        var id: String { vehicle.tripId }
    }

    /// What picking `row` would do, as an automatic switch does it: its stops (does it still go to this leg's stop?), and
    /// on a trip from Fastest trip the rest planned again from it (the way it was choosing between, or the planner's from
    /// it: `switchVehicle`). On one of your own routes or a single stop it follows the station it goes to by itself
    /// (`vehicleFound`); on your own routes one that goes to neither gets the rest planned from it too. One that doesn't go
    /// to this leg's stop: what then, said before switching (`warning`). Nil: the ride moved on meanwhile.
    func previewHandPick(_ row: RidePick.Row) async -> HandPick? {
        guard phase == .sleeping || phase == .awake, let l = leg else { return nil }
        let i = index, rid = route?.id
        let v = Vehicle(tripId: row.tripId, line: row.line, isTrain: row.isTrain)
        let stops = await Transit.$urgent.withValue(true) { await Transit.tripStops(v.tripId) }
        guard phase == .sleeping || phase == .awake, index == i, route?.id == rid else { return nil }
        let same = v.tripId == vehicle?.tripId
        let goes = same || legDestinations.contains { goesAhead(stops, to: $0) }
        var plan: DoorTrip?, alts: [DoorTrip] = []
        if !same, let r = route, r.single == nil, !r.isFixed || !goes, let final = goingTo {
            if !r.isFixed, let alt = boardAlternatives.first(where: { $0.first.tripId == v.tripId }), RoutePlan.from(alt) != nil {
                plan = alt; alts = boardAlternatives
            } else if let here = samples.last,
                      let ob = await Transit.$urgent.withValue(true, operation: { await LiveStore.onBoardTrips(here, to: final, tripId: v.tripId) }),
                      let t = ob.1.first, RoutePlan.from(t) != nil {
                plan = t; alts = ob.1
            }
            guard phase == .sleeping || phase == .awake, index == i, route?.id == rid else { return nil }
        }
        var warning: String?
        if !goes {
            let then = plan.map { t in t.rides.dropFirst().map { "\(GoStore.what($0)) at \(Fmt.hhmm($0.departure))" } } ?? []
            let end = plan.flatMap { t in legs.last.map { "\($0.to.short) at \(Fmt.hhmm(t.end))" } }
            warning = RidePick.doesntGo(v.title, to: l.to.short, getOff: plan.map { Fmt.place($0.first.toStop) }, then: then, end: end)
        }
        return HandPick(vehicle: v, stops: stops, route: plan.flatMap { RoutePlan.from($0) }, alternatives: alts, warning: warning,
                        leg: i, routeId: rid, metres: row.metres, byGPS: row.byGPS)
    }

    /// You're on this one (picked in the sheet): the ride takes it the way an automatic switch does (the rest planned
    /// again from it when `previewHandPick` did; its stops, its times, the alarm for its stop on this leg, the Live
    /// Activity), and the matcher doesn't change it by itself for the rest of this leg (`HandLock`).
    func applyHandPick(_ p: HandPick) async {
        guard phase == .sleeping || phase == .awake, index == p.leg, route?.id == p.routeId else { return }
        // (travel S2b, SPEC 4.6 rule 8) a pick by hand goes through the start gate's `byHand`: in a ride, near
        guard StartLook.byHand(key: p.vehicle.tripId, line: p.vehicle.line, isTrain: p.vehicle.isTrain, near: true) else { return }
        let old = vehicle
        detectTask?.cancel(); detectTask = nil
        cands = []; choosing = []; candSince = nil; candLead = nil; candSwitch = SwitchState(); candMisses = [:]; candGPS.restart()
        roadOf = nil; offRoad = 0; farLooks = 0; heldPick = nil; heldFromPlan = false
        pickedByHand = true; byTimetable = false; matchMeters = nil
        // (its own times come with its stops; until then the timetable's)
        legArrival = nil; legFrom = nil; legTo = nil
        if let nr = p.route {
            boardAlternatives = p.alternatives
            setRoute(nr, edit: "take", by: TC.Itinerary.user)     // (travel S7) your pick and the plan from it: your version
        }
        handLock = HandLock(tripId: p.vehicle.tripId, leg: index)
        stillOnAsk = nil; whichTrain = []; whichTrainTo = [:]
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.stillOnId])
        // 0.38: what you said teaches your usual line (the one it had: not this one)
        learnLine(p.vehicle, weight: UsualLine.said)
        if let o = old, o.tripId != p.vehicle.tripId, o.line != p.vehicle.line { learnLine(o, weight: UsualLine.notThis) }
        await vehicleFound(p.vehicle, stops: p.stops) // TC: hand S2b
        rideLog(FieldFormat.handPick(Self.logLabel(p.vehicle), was: old.map { FieldFormat.label($0.tripId, [$0.tripId: $0.line]) },
                                     metres: p.metres, byGPS: p.metres == nil ? nil : p.byGPS))
        if p.route != nil {
            rideLog(FieldFormat.rideStart(how: "hand pick, planned again", vehicle: Self.logLabel(p.vehicle), stopMetres: metresToLegStop,
                                          leg: index + 1, of: legs.count))
            // planned again to a stop you're inside the wake distance of already: awake from now, without the alarm, as a
            // leg that starts there (the announcement comes at the stop)
            if !demo, phase == .sleeping, let f = startFix(tracked: true), let l = leg {
                let d = f.distance(from: CLLocation(latitude: l.to.coordinate.latitude, longitude: l.to.coordinate.longitude))
                legStartMetres = d
                if RideGuards.wakeAtStart(targetMetres: d, wakeMetres: wakeKm * 1000) == .awakeSilently {
                    quietLeg = true; phase = .awake; forceArrival = true      // (0.57.0: quiet first, `RingRule.quietRing`)
                    rideLog(FieldFormat.rideWake(startedMetres: d))
                }
            }
        }
        sameCheckAt = Date().addingTimeInterval(30)
        // (0.52.5) planned again from one you picked: off where it's nearest where you're going
        if p.route != nil { unplannedStart = true; exitNote = nil; recheckExit() }
        pushActivity(force: true)
    }

    /// "None of these: just use my location": the trip and the alarm go on without a vehicle (as a leg started with
    /// "I'm on it" before it knows which one), by your GPS to this leg's stop, and the matcher takes none by itself for
    /// the rest of this leg.
    func noneOfThese() {
        guard phase == .sleeping || phase == .awake, leg != nil else { return }
        let old = vehicle
        detectTask?.cancel(); detectTask = nil
        cands = []; choosing = []; candSince = nil; candLead = nil; candSwitch = SwitchState(); candMisses = [:]; candGPS.restart()
        roadOf = nil; offRoad = 0; farLooks = 0; heldPick = nil; heldFromPlan = false
        vehicle = nil; vehicleStops = []; matchMeters = nil; byTimetable = false; pickedByHand = true
        legArrival = nil; legFrom = nil; legTo = nil
        handLock = HandLock(tripId: nil, leg: index)
        stillOnAsk = nil; whichTrain = []; whichTrainTo = [:]
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.stillOnId])
        rideLog(FieldFormat.handPick(nil, was: old.map { FieldFormat.label($0.tripId, [$0.tripId: $0.line]) }, metres: nil, byGPS: nil))
        refreshEta(force: true)
        pushActivity(force: true)
    }

    /// The answer to "Still on bus 306?": yes (not asked again for this pick), or pick again (the sheet opens).
    func answerStillOn(yes: Bool, fromNotification: Bool = false) {
        guard let v = stillOnAsk ?? (fromNotification && handLock?.tripId != nil ? vehicle : nil) else { return }
        stillOnAsk = nil
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.stillOnId])
        rideLog(FieldFormat.stillOnAnswered(Self.logLabel(v), yes: yes, fromNotification: fromNotification))
        if yes { handLock?.confirmed() } else { pickAgain = true }
    }

    /// The "same bus" look while you picked by hand: the matcher judges the one you picked as it always does (a line in
    /// the field log), and your last fix's distance from its road goes to `HandLock.look`. It never switches, chooses or
    /// plans again: off its road for 3 minutes, it asks you once.
    private func watchHandPick() async {
        guard let v = vehicle, handLock?.tripId == v.tripId, !demo, !checkingSame, phase == .sleeping || phase == .awake else { return }
        let now = Date()
        guard let last = samples.last(where: { $0.timestamp > now.addingTimeInterval(-45) && $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy < 80 })
        else { return }
        checkingSame = true
        defer { checkingSame = false }
        if roadOf?.tripId != v.tripId || roadOf.map({ now.timeIntervalSince($0.at) > 60 }) ?? true {
            let urgentAsk = isRiding || going
            if let t = await Transit.$urgent.withValue(urgentAsk, operation: { await Transit.liveTrip(v.tripId, maxAge: RideTick.tripCache) }), t.path.count >= 2 {
                roadOf = (v.tripId, t, now)
            }
        }
        guard vehicle == v, handLock?.tripId == v.tripId else { return }
        let road = roadOf.flatMap { $0.tripId == v.tripId ? $0 : nil }
        let metres = road.map { Self.metres(from: last.coordinate, to: $0.trip.path) }
        var judged: [Judgement] = []
        if let r = road, let plain = VehicleTrack(tripId: v.tripId, line: v.line, isTrain: v.isTrain, trip: r.trip.noCatchUp(asOf: r.at, isTrain: v.isTrain)) {
            RealPositionsStore.shared.learn(v.tripId, trip: r.trip)
            // (only looking, on its road: the positions at most every 2 minutes, no hold on the feed: 0.20.7)
            let skip: Bool = feedsSkip                    // (0.57.0) none in Germany
            if !skip { await RealPositionsStore.shared.refresh(trains: v.isTrain, ifOlderThan: FeedPolicy.confirmedEvery) }
            let tracks = await RealPositionsStore.shared.forMatcher([plain], hold: false, skip: skip)
            judged = VehicleMatch.judgeAll(recentFixes, tracks, strictTimes: false)
            BatteryLog.shared.check()
        }
        guard vehicle == v, var lock = handLock, lock.tripId == v.tripId else { return }
        let at = Date()
        let look = lock.look(metres: metres, isTrain: v.isTrain, now: at)
        handLock = lock
        let shown = FieldFormat.label(v.tripId, [v.tripId: v.line])
        let off = metres.map { VehicleMatch.offRoad($0, isTrain: v.isTrain) } ?? false
        let note = metres == nil ? " · its road not known" : off ? " · off its road \(Int(lock.offFor(now: at).rounded())) s" : ""
        FieldLog.shared.add(.match, FieldFormat.match("same bus", judged, outcome: "keep \(shown) · picked by hand" + note,
                                                      planned: v.tripId, count: judged.count))
        if look == .ask { askStillOn(v, metres: metres, offFor: lock.offFor(now: at)) }
    }

    /// "Still on bus 306?": on the ride screen, and as a notification when the app isn't in front.
    private func askStillOn(_ v: Vehicle, metres: Double?, offFor: TimeInterval) {
        stillOnAsk = v
        rideLog(FieldFormat.stillOnAsked(Self.logLabel(v), offFor: offFor, metres: metres))
        guard UIApplication.shared.applicationState != .active else { return }
        let c = UNMutableNotificationContent()
        c.title = RidePick.stillOn(line: v.line, isTrain: v.isTrain)
        c.body = "Your GPS has been off its route for a few minutes. On another one? Pick it, so it wakes you at the right stop."
        c.sound = .default
        c.categoryIdentifier = Self.stillOnCategory
        c.userInfo = ["kind": "info"]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.stillOnId, content: c, trigger: nil)) { _ in }
    }

    // MARK: two trains on the same track (0.34)

    /// The confirmed train passes by its times or road, not by its own NS position: the other trains on your track, each
    /// judged by its own (`matchByJudging`, "rivals"). One with you by its NS position while the one shown isn't starts a
    /// choice between them (`TrainRules.rivals`). True: it started one.
    private func lookAtRivals(_ v: Vehicle, mine: Judgement?) async -> Bool {
        lastJudged = []; lastLines = [:]
        _ = await matchVehicles(mode: .train, excluding: [v.tripId], place: "rivals")
        guard vehicle == v, cands.isEmpty, phase == .sleeping || phase == .awake, HandLock.autoSwitch(handLock, leg: index) else { return false }
        let ids = TrainRules.rivals(shown: mine, others: lastJudged)
        guard !ids.isEmpty else { return false }
        let found = ids.map { Vehicle(tripId: $0, line: lastLines[$0] ?? "", isTrain: true) }
        let names = lastLines.merging([v.tripId: v.line]) { a, _ in a }
        FieldLog.shared.add(.match, "rivals · \(FieldFormat.label(v.tripId, names)) not with you by its own GPS · "
                            + found.map { FieldFormat.label($0.tripId, names) }.joined(separator: ", ") + " by theirs → choose")
        beginChoosing([v] + found)
        return !cands.isEmpty
    }

    /// The trains it's choosing between that the stopping pattern rules out (`TrainRules.outByStops`): their stations from
    /// their trips (a station counts as on a train's track when its track passes within 150 m), what you did at each by
    /// your fixes of the last 4 minutes, kept for the rest of the choice.
    private func trainPatternOut(_ list: [Candidate]) -> Set<String> {
        var stations: [String: GeoPoint] = [:], calls: [String: Set<String>] = [:]
        for c in list {
            guard let t = c.trip else { return [] }
            var mine = Set<String>()
            for st in t.stops {
                let k = Habits.key(st.name)
                guard !k.isEmpty else { continue }
                mine.insert(k)
                if stations[k] == nil { stations[k] = GeoPoint(st.coordinate) }
            }
            calls[c.vehicle.tripId] = mine
        }
        var through: [String: Set<String>] = [:]
        for c in list {
            let path = (c.trip?.path ?? []).map { GeoPoint($0) }
            guard path.count >= 2 else { continue }
            through[c.vehicle.tripId] = Set(stations.filter { st in Geo.project(st.value, on: path).map { $0.crossTrack <= 150 } ?? false }.keys)
        }
        let fixes = samples.map { Fix($0) }
        for (k, p) in stations { if let seen = TrainRules.seen(fixes, at: p) { trainSeen[k] = seen } }
        return TrainRules.outByStops(calls: calls, runsThrough: through, seen: trainSeen)
    }

    // MARK: picking the one you're on (0.38, `PickRules`)

    private static let pickCalendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Amsterdam") ?? .current
        return c
    }()

    /// The moment you last went from standing at a stop to moving (`DepartMatch.moment`, from the last 4 minutes of
    /// fixes), while it's fresh enough to judge by.
    private func departureNow(_ now: Date = Date()) -> Departure? {
        let fixes: [Fix] = samples.map { Fix($0) }
        if let d = DepartMatch.moment(fixes), d.t > (departure?.t ?? .distantPast) { departure = d }
        return DepartMatch.usable(departure, now: now)
    }

    /// "depart · stood 40 s, left 07:42:25 · 305·7821 left then (live 5 s) · …", once per moment and outcome.
    private func logDeparture(_ d: Departure, _ clues: [DepartClue], lines: [String: String]) {
        let said: [DepartClue] = Array(clues.filter { $0.offBy != nil || $0.elsewhere }.prefix(4))
        let line: String = DepartMatch.logLine(d, said, lines: lines, calendar: Self.pickCalendar)
        if let l = departLogged, l.at == d.t, l.line == line { return }
        departLogged = (d.t, line)
        FieldLog.shared.add(.match, line)
    }

    /// Looking for the one you got on: `DepartMatch.bonus` off the one of those that passed that alone left your stop when
    /// you did.
    private func departBonuses(_ judged: [Judgement], tracks: [VehicleTrack]) -> [String: Double] {
        guard let d = departureNow() else { return [:] }
        let passed: Set<String> = Set(judged.filter { (j: Judgement) -> Bool in
            if case .success = j.result { return true }
            return false
        }.map(\.id))
        let clues: [DepartClue] = tracks.filter { passed.contains($0.tripId) }.map { DepartMatch.clue($0, at: d) }
        guard !clues.isEmpty else { return [:] }
        let lines: [String: String] = Dictionary(tracks.map { ($0.tripId, $0.line) }, uniquingKeysWith: { a, _ in a })
        logDeparture(d, clues, lines: lines)
        return DepartMatch.bonuses(clues, ids: clues.map(\.id))
    }

    /// While choosing: the one of `ids` that left the stop with you (`DepartMatch.pick`), by their tracks (with their
    /// own GPS). Nil: no fresh moment, or it doesn't tell them apart.
    private func departPick(_ tracks: [VehicleTrack], ids: [String], lines: [String: String], now: Date) -> String? {
        guard ids.count > 1, let d = departureNow(now) else { return nil }
        let clues: [DepartClue] = tracks.map { DepartMatch.clue($0, at: d) }
        logDeparture(d, clues, lines: lines)
        return DepartMatch.pick(clues, ids: ids)
    }

    /// While choosing between buses: the stopping pattern (`BusStops`). Every candidate's stop near your fixes of the
    /// last 4 minutes, which of them call there (a stop within 60 m), wait there by their timetable, or drive past it
    /// (their road within 40 m); what you did there, kept for the rest of the choice (standing wins). Seconds added to
    /// each one's cost.
    private func busPatternNudge(_ list: [Candidate], lines: [String: String]) -> [String: Double] {
        let fixes: [Fix] = samples.map { Fix($0) }
        guard fixes.count >= 3 else { return [:] }
        var stops: [String: BusStops.Stop] = [:]
        for c in list {
            guard let t = c.trip else { continue }
            for st in t.stops {
                let p = GeoPoint(st.coordinate)
                guard fixes.contains(where: { Geo.metres($0.p, p) <= 300 }) else { continue }
                let k = Habits.key(st.name) + String(format: "|%.4f,%.4f", p.lat, p.lon)
                if stops[k] == nil { stops[k] = BusStops.Stop(key: k, point: p) }
            }
        }
        guard !stops.isEmpty else { return [:] }
        for c in list {
            guard let t = c.trip else { continue }
            let id = c.vehicle.tripId
            let path: [GeoPoint] = t.path.map { GeoPoint($0) }
            for k in Array(stops.keys) {
                guard var s = stops[k] else { continue }
                let calls: [LiveTrip.Stop] = t.stops.filter { Geo.metres(GeoPoint($0.coordinate), s.point) <= BusStops.serves }
                if !calls.isEmpty { s.served.insert(id) }
                for x in calls {
                    let a: Date? = x.scheduledArrival ?? x.arrival, dp: Date? = x.scheduledDeparture ?? x.departure
                    if let a, let dp, dp.timeIntervalSince(a) >= BusStops.dwell { s.waits.insert(id) }
                }
                if path.count >= 2, let pr = Geo.project(s.point, on: path), pr.crossTrack <= BusStops.passes { s.passing.insert(id) }
                stops[k] = s
            }
        }
        for (k, s) in stops where busSeen[k] != .stood {
            if let seen = BusStops.seen(fixes, at: s.point) { busSeen[k] = seen }
        }
        let ids: [String] = list.map(\.vehicle.tripId)
        let against: [String: Int] = BusStops.against(Array(stops.values), seen: busSeen, ids: ids)
        let pen: [String: Double] = BusStops.penalties(against, ids: ids)
        if !pen.isEmpty {
            let words: [String] = pen.keys.sorted().map { id in
                "\(FieldFormat.label(id, lines)) +\(Int(pen[id] ?? 0)) s (\(against[id] ?? 0) against it)"
            }
            let line = "choose · bus stop pattern · " + words.joined(separator: ", ")
            if line != busLogged { busLogged = line; FieldLog.shared.add(.match, line) }
        }
        return pen
    }

    /// While choosing: your usual line breaks a tie (`UsualLine.tieBreak`, held with hysteresis for the rest of the
    /// choice while it stays close). Its slot: the moment you left, else the planned departure, else when choosing began.
    private func usualChoice(_ list: [Candidate], judged: [Judgement], nudge: [String: Double], now: Date) -> String? {
        let planned: Date? = plannedRide(index)?.departure
        let at: Date = DepartMatch.usable(departure, now: now)?.t ?? planned ?? candSince ?? now
        let cands: [(id: String, line: String, train: Bool)] = list.map { (id: $0.vehicle.tripId, line: $0.vehicle.line, train: $0.vehicle.isTrain) }
        let u: String? = HabitStore.shared.usual(cands, at: at)
        let costs: [UsualLine.Cand] = judged.compactMap { (j: Judgement) -> UsualLine.Cand? in
            guard case .success(let c) = j.result else { return nil }
            return UsualLine.Cand(id: j.id, cost: c + (nudge[j.id] ?? 0), byGPS: VehicleMatch.passedByGPS(j))
        }
        let was = usualHeld
        usualHeld = UsualLine.tieBreak(costs, usual: u, held: was)
        let names: [String: String] = Dictionary(list.map { ($0.vehicle.tripId, $0.vehicle.line) }, uniquingKeysWith: { a, _ in a })
        if let h = usualHeld, h != was {
            FieldLog.shared.add(.match, "choose · usual line · \(FieldFormat.label(h, names)) breaks the tie (\(Int(UsualLine.bonus)) s)")
        } else if let w = was, usualHeld == nil {
            FieldLog.shared.add(.match, "choose · usual line · lets go of \(FieldFormat.label(w, names))")
        }
        return usualHeld
    }

    /// Looking for the one you got on: of `list` (best first), your usual line here at this time when it fits about as
    /// well as `best` (`UsualLine.tieBreak`; never over one that fits by its own GPS while it doesn't).
    private func usualTie(_ list: [Match], best: Match) -> Match? {
        guard list.count > 1 else { return nil }
        let at: Date = DepartMatch.usable(departure, now: Date())?.t ?? Date()
        let cands: [(id: String, line: String, train: Bool)] = list.map { (id: $0.vehicle.tripId, line: $0.vehicle.line, train: $0.vehicle.isTrain) }
        guard let u = HabitStore.shared.usual(cands, at: at), u != best.vehicle.tripId,
              let um = list.first(where: { $0.vehicle.tripId == u }) else { return nil }
        let byGPS: Set<String> = Set(lastJudged.filter { VehicleMatch.passedByGPS($0) }.map(\.id))
        let costs: [UsualLine.Cand] = list.map { UsualLine.Cand(id: $0.vehicle.tripId, cost: $0.score, byGPS: byGPS.contains($0.vehicle.tripId)) }
        guard UsualLine.tieBreak(costs, usual: u, held: nil) == u else { return nil }
        let names: [String: String] = [u: um.vehicle.line, best.vehicle.tripId: best.vehicle.line]
        let gap = Int((um.score - best.score).rounded())
        FieldLog.shared.add(.match, "detect · usual line · \(FieldFormat.label(u, names)) over \(FieldFormat.label(best.vehicle.tripId, names)) (\(gap) s apart)")
        return um
    }

    /// 0.38: what you rode teaches your usual line (`UsualLine`): `weight` confirmed, said, or not this one; its slot the
    /// planned departure (`at`, else the planned one's for this leg, else the moment you left, else when it left).
    private func learnLine(_ v: Vehicle, weight: Int, at: Date? = nil) {
        guard !demo, !v.line.isEmpty else { return }
        let planned: Date? = plannedRide(index).flatMap { $0.tripId == v.tripId ? $0.departure : nil }
        let when: Date = at ?? planned ?? DepartMatch.usable(departure, now: Date())?.t ?? legFrom ?? Date()
        HabitStore.shared.rode(line: v.line, train: v.isTrain, at: when, weight: weight)
        rideLog("usual line · \(Self.logLabel(v)) \(weight > 0 ? "+" : "")\(weight)")
    }

    /// The notification's buttons for "IC to 's-Hertogenbosch or IC to Eindhoven?".
    nonisolated static func whichTrainButtons(_ titles: [String]) -> UNNotificationCategory {
        let a = UNNotificationAction(identifier: "TRAIN_A", title: titles.first ?? "The first one", options: [])
        let b = UNNotificationAction(identifier: "TRAIN_B", title: titles.dropFirst().first ?? "The other one", options: [])
        return UNNotificationCategory(identifier: whichTrainCategory, actions: [a, b], intentIdentifiers: [], options: [])
    }

    /// Ask once which of two trains you're on: on the ride screen (`whichTrain`), and as a notification with both as
    /// buttons when the app isn't in front.
    private func askWhichTrain(_ a: Vehicle, _ b: Vehicle, to dest: [String: String]) {
        whichTrainAsked = true
        whichTrain = [a, b]
        whichTrainTo = dest.filter { $0.key == a.tripId || $0.key == b.tripId }
        let train = a.isTrain
        let same = a.line.lowercased() == b.line.lowercased()
        let words = [a, b].map { AskSooner.answer(line: $0.line, to: dest[$0.tripId] ?? "", train: train, sameLine: same) }
        let title = AskSooner.title((a.line, dest[a.tripId] ?? ""), (b.line, dest[b.tripId] ?? ""), train: train)
        rideLog("which \(train ? "train" : "bus") · asked: " + title)
        guard UIApplication.shared.applicationState != .active else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationCategories { cats in
            var all = cats.filter { $0.identifier != TripManager.whichTrainCategory }
            all.insert(TripManager.whichTrainButtons(words))
            center.setNotificationCategories(all)
            let c = UNMutableNotificationContent()
            c.title = title
            c.body = AskSooner.body(train: train)
            c.sound = .default
            c.categoryIdentifier = TripManager.whichTrainCategory
            c.userInfo = ["kind": "info"]
            center.add(UNNotificationRequest(identifier: TripManager.whichTrainId, content: c, trigger: nil)) { _ in }
        }
    }

    /// The answer: that train, as a pick by hand (`previewHandPick`/`applyHandPick`: the rest of the trip follows it, and
    /// it isn't changed by itself for the rest of this leg).
    func answerWhichTrain(_ tripId: String, fromNotification: Bool = false) async {
        guard let v = whichTrain.first(where: { $0.tripId == tripId }) else { return }
        whichTrain = []; whichTrainTo = [:]
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.whichTrainId])
        rideLog("which \(v.isTrain ? "train" : "bus") · " + Self.logLabel(v) + (fromNotification ? " (notification)" : " (ride screen)"))
        let row = RidePick.Row(tripId: v.tripId, line: v.line, isTrain: v.isTrain, metres: nil, byGPS: false, moves: true,
                               current: v.tripId == vehicle?.tripId, candidate: true)
        guard let p = await previewHandPick(row) else { return }
        await applyHandPick(p)
    }

    // MARK: following without GPS (0.34)

    /// On a ride with its vehicle known: a step every 5 s (`reckonStep`). (power P2, 1.5) Only while a step can do
    /// something: the timer is armed for the first moment reckoning is needed after the newest good fix, then on the very
    /// same 5 s steps the old repeating timer took from here (`reckonOrigin`) while it is needed, and not at all while the
    /// GPS is good or after `DeadReckon.maxFor` (`DeadReckon.nextStep`). Each fix arms it again. So reckoning never starts
    /// later than before, and a reckoned ring never comes later (PowerSaveTests `test_nextStep_neverLater`). No tolerance.
    private func startReckon() {
        if reckonOrigin == nil { reckonOrigin = Date() }
        armReckon()
    }

    private func armReckon() {
        guard let origin = reckonOrigin else { return }
        let now = Date()
        let wanted: Date? = DeadReckon.nextStep(lastGoodAt: lastGood?.at, origin: origin, now: now)
        // (review) a step already due is never moved later (`DeadReckon.rearm`): it fires as it is, then arms the next
        if let t = reckonTimer, t.isValid {
            switch DeadReckon.rearm(pending: t.fireDate, wanted: wanted, now: now) {
            case .keep: break
            case .move(let d): t.fireDate = d
            case .cancel: t.invalidate(); reckonTimer = nil
            }
            return
        }
        guard let at = wanted else { reckonTimer = nil; return }
        let t = Timer(fire: at, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.reckonOrigin != nil else { return }
                self.reckonStep()
                self.armReckon()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        reckonTimer = t
    }

    // MARK: the network tick without a fix (0.42.23)

    /// While GPS runs for a trip, the app runs in the background too, and so does this timer: standing on a platform brings
    /// few fixes (a 50 m filter, rough GPS), so the ride's network tick (the live link, friends, the departures and the
    /// lock screen) comes from here when no fix brought it and something is shared (`LiveBeat.tick`). Nothing more is
    /// asked of GPS, and no fix is made up: the tick is what a fix would have brought.
    /// (power P2, 1.5) The timer runs only while it can tick: something is shared (`LiveBeat.timer`; `beatStep` never
    /// ticks without it). A share that starts or stops arms it again (`sharingChanged`).
    private func updateBeat(gpsOn: Bool) {
        let active: Bool = phase != .idle && phase != .finished
        // (the shares are read only with a trip on: as `beatStep` read them)
        let want: Bool = gpsOn && !demo && active && LiveBeat.timer(gpsOn: gpsOn, demo: demo, active: active, sharing: sharingTrip)
        if !want { beatTimer?.invalidate(); beatTimer = nil; return }
        guard beatTimer == nil else { return }
        let t = Timer(timeInterval: LiveBeat.look, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.beatStep() }
        }
        t.tolerance = 3
        RunLoop.main.add(t, forMode: .common)
        beatTimer = t
    }

    /// (power P2, 1.5) A live link or your trip with friends started or stopped being shared (`LiveLinkStore`,
    /// `FriendTravelShare`): the beat's timer follows at once.
    func sharingChanged() { updateBeat(gpsOn: gpsApplied?.on == true) }

    /// Something is shared now: a live link (until it says "Arrived"), or your trip with friends.
    private var sharingTrip: Bool {
        let link: Bool = LiveLinkStore.shared.link.map { !$0.arrived } ?? false
        return link || FriendTravelShare.shared.sharing
    }

    private func beatStep() {
        guard !demo, gpsApplied?.on == true, phase != .idle, phase != .finished else { updateBeat(gpsOn: false); return }
        // (ringing: the tick waits, as it does with a fix)
        let running: Bool = phase == .transfer || phase == .sleeping || phase == .awake
        let now = Date()
        guard LiveBeat.tick(running: running, sharing: sharingTrip, lastTick: lastNetTick, now: now) else { return }
        lastNetTick = now
        onNetTick?()
        if phase == .transfer {
            Task { await loadUpcoming() }; refreshPlannedNext(); updateChangeGuide(); pushActivity(force: false)
            Task { await WatchStore.shared.check() }
            return
        }
        if vehicle == nil {
            if handLock == nil { Task { await loadUpcoming() } }
        } else if now.timeIntervalSince(lastVehicleRefresh) >= rideTripEvery - 1 {
            lastVehicleRefresh = now
            Task { await refreshVehicle() }
        }
        noteNetwork(); refreshPlannedNext(); updateChangeGuide()
        refreshEta(force: false)
        pushActivity(force: false)
        if now.timeIntervalSince(lastWatchCheck) >= 59 { lastWatchCheck = now; Task { await WatchStore.shared.check() } }
    }

    private func stopReckon() {
        reckonTimer?.invalidate(); reckonTimer = nil
        reckonOrigin = nil
        reckonFrom = nil
        if reckoning { reckoning = false }
    }

    /// No good fix for 15 s on a confirmed ride (a tunnel, a dead zone): the ride's place goes on along the vehicle's
    /// route from your last good fix (`DeadReckon.along`): by the vehicle's own fresh GPS, else at its pace (the distance
    /// left over the time to its own arrival, else your last speed). The distance, the time rule, the ETA, the ride screen
    /// and the lock screen keep going by it; only the time rule may ring on it (`DeadReckon.mayRing`). A good fix ends it
    /// (`handle`).
    private func reckonStep() {
        guard phase == .sleeping || phase == .awake, let v = vehicle, let l = leg, !demo else { stopReckon(); return }
        let now = Date()
        guard cands.isEmpty, DeadReckon.needed(lastGoodAt: lastGood?.at, now: now), wakeRoute.count >= 2, let g = lastGood else { return }
        let end = Geo.length(wakeRoute)
        if reckonFrom == nil {
            guard let pr = Geo.project(GeoPoint(g.coordinate), on: wakeRoute), pr.crossTrack <= RouteLeft.offRoute else { return }
            reckonFrom = (pr.along, g.at)
            reckoning = true
            rideLog("reckon · no good GPS for \(Int(now.timeIntervalSince(g.at))) s · on along its route", once: "reckon-start")
        }
        guard let from = reckonFrom else { return }
        let train = legIsTrain
        let pace = DeadReckon.pace(remaining: end - from.metres, arrival: legArrival ?? legTo, now: from.at, lastSpeed: currentSpeed, isTrain: train)
        // the vehicle's own fresh fix, on its route, moved on at that pace (2 minutes at most)
        var byGPS: Double?
        if let f = RealPositionsStore.shared.fix(for: v.tripId, now: now), now.timeIntervalSince(f.at) <= RealPositions.matchFresh,
           let pr = Geo.project(f.point, on: wakeRoute), pr.crossTrack <= 150 {
            byGPS = pr.along + (pace ?? 0) * min(RealPositions.maxAdvanceSeen, max(0, now.timeIntervalSince(f.at)))
        }
        let e = DeadReckon.along(from: from.metres, at: from.at, now: now, pace: pace, gps: byGPS, times: nil, end: end, isTrain: train)
        guard let at = Geo.point(atMetres: e.metres, on: wakeRoute) else { return }
        let d = Geo.metres(at, GeoPoint(l.to.coordinate))
        distance = d
        reconcileEta(at: at, now: now)                    // (0.54.21)
        let tick = RideTick.due(last: lastNetTick, now: now)
        if tick { lastNetTick = now; onNetTick?() }
        if tick, now.timeIntervalSince(lastVehicleRefresh) >= rideTripEvery - 1 { lastVehicleRefresh = now; Task { await refreshVehicle() } }
        if phase == .sleeping, now.timeIntervalSince(legStart) >= ShortLeg.noRingFor {   // (0.42.3: not in the first minute)
            let wake = effectiveWake
            let input = WakeRule.Input(by: wake.by, minutes: wake.minutes(isTrain: train), isTrain: train, metres: d,
                                       routeMetres: max(0, end - e.metres), wakeMetres: wakeKm * 1000,
                                       liveArrival: wakeLive?.arrival, liveAge: wakeLive.map { now.timeIntervalSince($0.at) },
                                       speed: pace, fromStartMetres: startDistance, now: now)
            let fire = DeadReckon.decide(input)
            if DeadReckon.mayRing(fire, deadReckoned: true), let fire {
                if legIsShort {
                    // (0.42.3) a short leg doesn't ring: awake, the quiet word and the announcement (`ShortLeg`)
                    quietLeg = true; phase = .awake; forceArrival = true      // (0.57.0: quiet first, `RingRule.quietRing`)
                    rideLog(FieldFormat.rideShort(spanMetres: legSpan, wakeMetres: wakeKm * 1000))
                    pushActivity(force: true)
                    return
                }
                ring(approach: true, why: "reckoned (\(e.source.rawValue)) · " + WakeRule.log(fire), fire: fire)
                return
            }
        }
        if phase == .sleeping { checkGetReady() }
        if tick { noteNetwork(); updateChangeGuide(); refreshEta(force: false) }
        pushActivity(force: false)
    }

    // MARK: smoother rides (0.39)

    /// The network said so, or a ride's answer didn't come: `offline` (the ride goes on from its saved copy). Back
    /// online after it was gone: ask again at once.
    private var netDown = false
    private var noAnswer = false
    private func setOffline() {
        let o = netDown || noAnswer
        if o != offline { offline = o }
    }

    private func noteNetwork() {
        let on = Net.online
        if RideCache.backOnline(wasOffline: netDown, online: on) {
            netDown = false
            rideLog("network · back: asking again", once: "net-back", every: 60)
            lastVehicleRefresh = Date()
            Task { await refreshVehicle() }
            refreshEta(force: true)
            refreshPlannedNext(force: true)
        } else if !on, !netDown {
            netDown = true
            rideLog("network · gone: the ride goes by its saved stops and times", once: "net-gone", every: 60)
        }
        setOffline()
    }

    private func noteAnswer() {
        noAnswer = false
        if usingSaved { usingSaved = false }
        setOffline()
    }

    private func noteNoAnswer() {
        noAnswer = true
        setOffline()
    }

    /// No answer for the ride: its stops, times, platform and road from the copy saved on the phone (`RideCache`), where
    /// the ride doesn't have them already. The ride screen, the wake rules and the following without GPS go on by it.
    private func useSaved(_ v: Vehicle) {
        guard !demo, let c = RideCacheStore.shared.liveTrip(v.tripId, trip: tripStart) else { return }
        if vehicleStops.isEmpty || legTo == nil { applyStops(RideCacheStore.shared.tripStops(v.tripId, trip: tripStart), owner: v.tripId) }
        if wakeRoute.isEmpty {
            noteWakeTrip(c.trip, at: c.at)
            wakeLiveSaved = true                          // (travel S1b) the copy saved on the phone: never live
        }
        if arrivePlatform == nil { noteRideDetails(c.trip) }
        if !usingSaved {
            usingSaved = true
            rideLog("saved · no answer: going by the copy saved at \(Fmt.hhmm(c.at))", once: "saved|\(v.tripId)", every: 300)
        }
        updateChangeGuide()
        pushActivity(force: false)
    }

    /// The ride's own answer: the platform you get in at, and how late it is at your stop.
    private func noteRideDetails(_ t: LiveTrip) {
        if !t.headsign.isEmpty { headsign = Fmt.place(t.headsign) }      // (0.42.9) where it really goes
        guard let l = leg, t.stops.count >= 2 else { return }
        let mine = GeoPoint(l.to.coordinate)
        func d(_ i: Int) -> Double { Geo.metres(GeoPoint(t.stops[i].coordinate), mine) }
        guard let i = t.stops.indices.min(by: { d($0) < d($1) }), d(i) < RideCache.near else { return }
        let s = t.stops[i]
        let track: String? = s.track?.trimmingCharacters(in: .whitespaces)
        arrivePlatform = (track?.isEmpty ?? true) ? nil : track
        askDoorSide(t, to: l)                             // (0.42.11) which side you get out
        if t.live, let sch = s.scheduledArrival ?? s.scheduled, let a = s.arrival ?? s.departure {
            legDelay = Int((a.timeIntervalSince(sch) / 60).rounded())
        } else {
            legDelay = nil
        }
    }

    /// (0.42.11) Which side you get out at this leg's stop (`DoorSideStore`): from the train's own trip, never while it rings.
    private func askDoorSide(_ t: LiveTrip, to l: Leg) {
        guard !demo else { return }
        let ringing: Bool = { if case .alarm = phase { return true }; return false }()
        let stops: [DoorSide.Stop] = t.stops.map { DoorSide.Stop(point: GeoPoint($0.coordinate), track: $0.track) }
        DoorSideStore.shared.look(train: legIsTrain, stops: stops, to: GeoPoint(l.to.coordinate), toName: l.to.name,
                                  code: NSStore.sideStation(l.to), ringing: ringing)
    }

    /// (0.42.11) "Exit on the left · platform 4" for this train leg's stop; nil: not known (or not a train).
    var doorLine: String? { legIsTrain ? DoorSideStore.shared.line(for: leg?.to.name) : nil }

    /// As the trip starts: its planned rides (from this leg on) saved on the phone, for the stretches without signal.
    private func saveRidesAhead() {
        guard !demo, let start = tripStart else { return }
        let ids: [String] = (route?.planned ?? []).dropFirst(index).map(\.tripId).filter { !$0.isEmpty && !Demo.isDemo($0) }
        let list: [String] = Array(ids.prefix(RideCache.maxRides))
        guard !list.isEmpty else { return }
        Task { [weak self] in
            var n = 0
            for id in list {
                guard let t = await Transit.liveTrip(id) else { continue }
                guard let me = self, me.tripStart == start else { return }
                RideCacheStore.shared.save(t, tripId: id, at: Date(), trip: start, force: true)
                n += 1
            }
            self?.rideLog("saved · \(n) of \(list.count) rides of the trip on the phone")
        }
    }

    /// With a change within 25 minutes (or at it): the next leg's planned ride asked again every 2 minutes, for its live
    /// time and platform (and saved).
    private func refreshPlannedNext(force: Bool = false) {
        guard !demo, index + 1 < legs.count, let p = plannedRide(index + 1), Net.online else { return }
        let now = Date()
        let soon: Bool = phase == .transfer || ((legTo ?? legArrival).map { $0.timeIntervalSince(now) < 25 * 60 } ?? false)
        guard soon, force || now.timeIntervalSince(plannedNextAt) >= RideCache.every else { return }
        plannedNextAt = now
        let start = tripStart, id = p.tripId
        Task { [weak self] in
            guard let t = await Transit.liveTrip(id, maxAge: 60), let me = self, me.tripStart == start else { return }
            RideCacheStore.shared.save(t, tripId: id, at: Date(), trip: start, force: true)
            RealPositionsStore.shared.learn(id, trip: t)
            me.plannedNextTrip = (id: id, trip: t, at: Date())      // (0.39.1: where its own GPS puts it)
            me.updateChangeGuide()
            me.pushActivity(force: false)
        }
    }

    /// A ride as the change guide takes it: its platform by NS's live one when there is.
    /// (travel S3a) A ride of the core's change (`frame.change`) for the guide: its key, line and own departure; the
    /// platform and the walk from the app's ride of that key (`base`, else the rides it holds).
    private func guideRide(key: String, line: String, kind: TC.Kind, dep d: TC.TimeView?, base: ChangeGuide.Ride?) -> ChangeGuide.Ride {
        let own: ChangeGuide.Ride? = base.flatMap { $0.tripId == key ? $0 : nil }
            ?? changePool().first(where: { $0.ride.tripId == key }).map { guideRide($0.ride) }
        let dep: Date = d.map { Date(timeIntervalSince1970: Double($0.at)) } ?? own?.departure ?? Date()
        var g = ChangeGuide.Ride(tripId: key, line: line, isTrain: kind == .train, departure: dep, platform: own?.platform,
                                 walk: own?.walk ?? base?.walk ?? 0)
        if let f = own?.from {
            g.from = f
        } else if let p = legs[safe: index + 1]?.from.coordinate {
            g.from = GeoPoint(lat: p.latitude, lon: p.longitude)
        }
        return g
    }

    private func guideRide(_ r: Ride) -> ChangeGuide.Ride {
        var plat: String? = NSStore.shared.rail(r)?.track ?? r.platform
        // (0.42.4) a watched train's platform as NS has it now, the moment it changes
        if r.isTrain, let w = WatchStore.shared.liveTrack(num: r.num, planned: r.scheduledDeparture) { plat = w }
        var g = ChangeGuide.Ride(tripId: r.tripId, line: r.line, isTrain: r.isTrain, departure: r.departure, platform: plat, walk: r.walkBefore)
        if let a = r.fromLat, let o = r.fromLon { g.from = GeoPoint(lat: a, lon: o) }      // (0.42.3: where it leaves from)
        return g
    }

    /// The next leg's planned ride at its live time (the planner's answer, the change's list, or its own saved answer),
    /// else the next one found. 0.39.1: its own answer of the last minutes first (asked every 2 minutes at a change):
    /// the change's list can be older, and the plan's time is the timetable's.
    /// (0.42.3) With whether its departure is a live one (`live`; a ride the plan doesn't name: its own flag).
    private func plannedGuideRide() -> (ride: ChangeGuide.Ride, live: Bool)? {
        guard let p = plannedRide(index + 1) else {
            guard let n = next else { return nil }
            return (ride: guideRide(n), live: n.live)
        }
        let pool: [Ride] = [next].compactMap { $0 } + nextOptions + (phase == .transfer ? upcoming.map(\.trip.first) : [])
        let found: Ride? = pool.first(where: { $0.tripId == p.tripId })
        let d = liveDeparture(of: p, leg: index + 1)
        if let r = found, !d.fresh { return (ride: guideRide(r), live: r.live) }
        var plat: String? = p.platform
        if let r = found, let rp = guideRide(r).platform { plat = rp }
        if plat == nil, let l = legs[safe: index + 1], let sr = RideCacheStore.shared.ride(p.tripId, trip: tripStart),
           let k = RideCache.stop(near: GeoPoint(l.from.coordinate), in: sr) {
            plat = sr.stops[k].platform
        }
        // (0.42.4) a watched train's platform as NS has it now, the moment it changes
        if p.isTrain, let w = WatchStore.shared.liveTrack(num: p.num, planned: p.scheduled ?? p.departure) { plat = w }
        let walk: Int = found?.walkBefore ?? next?.walkBefore ?? 0
        let ride = ChangeGuide.Ride(tripId: p.tripId, line: p.line, isTrain: p.isTrain, departure: d.at, platform: plat, walk: walk)
        return (ride: ride, live: d.live)
    }

    /// 0.39.1: a planned ride's departure from leg `li`'s stop, live when it can be had: its own answer saved in the last
    /// `liveFresh` (`fresh`), else the planner's answer or the leg's list, else its own saved answer, else the plan's.
    private func liveDeparture(of p: PlannedRide, leg li: Int) -> (at: Date, live: Bool, fresh: Bool) {
        let now = Date()
        var saved: (at: Date, live: Bool, savedAt: Date)?
        if let l = legs[safe: li], let sr = RideCacheStore.shared.ride(p.tripId, trip: tripStart),
           let k = RideCache.stop(near: GeoPoint(l.from.coordinate), in: sr), let d = sr.stops[k].departure ?? sr.stops[k].arrival {
            saved = (at: d, live: sr.live, savedAt: sr.savedAt)
        }
        if let s = saved, s.live, now.timeIntervalSince(s.savedAt) <= Self.liveFresh { return (s.at, true, true) }
        let pool: [Ride] = [next].compactMap { $0 } + nextOptions + upcoming.map(\.trip.first)
        if let r = pool.first(where: { $0.tripId == p.tripId }) { return (r.departure, r.live, false) }
        if let s = saved { return (s.at, s.live, false) }
        return (p.departure, false, false)
    }

    /// s: a planned ride's own answer this new is its live time (`liveDeparture`).
    private static let liveFresh: TimeInterval = 180

    /// 0.39.1: the next leg's planned ride is at its stop or still before it by its own GPS (`MissRule.notLeft`).
    /// 0.42.3: or well past it (`MissCall.seen`); nothing to go by: `none`.
    private func plannedSeen(_ id: String) -> MissCall.Seen {
        guard let c = plannedNextTrip, c.id == id, let l = legs[safe: index + 1], c.trip.stops.count >= 2,
              let f = RealPositionsStore.shared.fix(for: id) else { return .none }
        let trip: LiveTrip = c.trip
        let mine = GeoPoint(l.from.coordinate)
        let ds: [Double] = trip.stops.map { Geo.metres(GeoPoint($0.coordinate), mine) }
        guard let k = ds.indices.min(by: { ds[$0] < ds[$1] }), ds[k] < RideCache.near else { return .none }
        let now = Date()
        let at: Double? = trip.gpsPlace(f, now: now)?.raw
        let stopAt: Double = trip.metres(ofStop: k)
        return MissCall.seen(vehicleMetres: at, stopMetres: stopAt, fixAge: now.timeIntervalSince(f.at))
    }

    /// (travel S3b, change-8, logs-7) The ride the next leg's look has you moving with at this change, while that look
    /// is at most `MissCall.hold` old; nil otherwise.
    private func movingWithNext(now: Date) -> String? {
        guard phase == .transfer, let m = nextMovingWith, m.leg == index + 1, now.timeIntervalSince(m.at) <= MissCall.hold else { return nil }
        return m.key
    }

    /// (0.42.3) The ride you're on has fresh data on when you're in (`MissCall.fresh`): its own GPS, or its live times.
    private func feedingFresh(now: Date) -> Bool {
        let gpsAge: TimeInterval? = vehicle.flatMap { RealPositionsStore.shared.fix(for: $0.tripId, now: now) }.map { now.timeIntervalSince($0.at) }
        let liveAge: TimeInterval? = wakeLive.map { now.timeIntervalSince($0.at) }
        return MissCall.fresh(gpsAge: gpsAge, liveAge: liveAge)
    }

    /// (0.42.3) The ride into the change (on it, or just off it): never the one offered instead.
    private func feedingRide() -> MissCall.Feeding? {
        let p: PlannedRide? = plannedRide(index)
        if let v = vehicle { return MissCall.Feeding(tripId: v.tripId, line: v.line, isTrain: v.isTrain) }
        if let p { return MissCall.Feeding(tripId: p.tripId, line: p.line, isTrain: p.isTrain) }
        guard let l = legs[safe: index], let a = changeArrived, !a.fromLine.isEmpty else { return nil }
        return MissCall.Feeding(tripId: nil, line: a.fromLine, isTrain: l.mode == .train)
    }

    /// The change ahead (or at it): the platforms, the walk and the minutes; when your ride's live times have you there
    /// too late for the planned one, which one you make instead (`ChangeGuide`).
    private func updateChangeGuide() {
        // (travel S3a) the core's change first: the guide below goes by its next ride (INV-13)
        sendChange()
        let on: Bool = phase == .sleeping || phase == .awake || phase == .transfer
        guard !demo, on, index + 1 < legs.count else {
            if changeGuide != nil { changeGuide = nil }
            return
        }
        let now = Date()
        // (0.54.25) by the time the card shows (`shownArrival`): 9 December "8 min to change" by 09:33 under "09:44"
        let arrive: Date? = phase == .transfer ? (changeSince ?? now) : shownArrival
        guard let arr = arrive, let pg0 = plannedGuideRide() else {
            if changeGuide != nil { changeGuide = nil }
            return
        }
        // (travel S3a, INV-13) the next ride is the core's (`frame.change.ride`): its key and its own departure, made
        // again at every look; the platform and the walk from the app's own ride when it is the same one
        let fc: TC.ChangeFrame? = frameChange
        let pg: (ride: ChangeGuide.Ride, live: Bool) = fc.map { c in
            (ride: guideRide(key: c.ride.key, line: c.ride.line, kind: c.ride.kind, dep: c.ride.dep, base: pg0.ride),
             live: c.ride.dep?.live ?? false)
        } ?? pg0
        let planned: ChangeGuide.Ride = pg.ride
        var later: [ChangeGuide.Ride] = []
        var seenIds = Set<String>()
        let pool: [Ride] = nextOptions + (phase == .transfer ? upcoming.map(\.trip.first) : [])
        for r in pool where !r.cancelled && seenIds.insert(r.tripId).inserted { later.append(guideRide(r)) }
        let learned: Double? = Habits.changeMinutes(HabitStore.shared.book)
        let fromTrain: Bool = phase == .transfer ? legs[index].mode == .train : legIsTrain
        let grade: String? = phase == .transfer ? nil : rideGradeNow
        // (travel S3a, change-1, logs-12) the planned ride outside the next-ride window: missed, never tight nor "run",
        // its time never shown; the rides the core offers instead, in its order; the next ones looked up once a minute.
        // (travel S3b) said as the core calls it: at once (the S3a guide's own minute's hold is the core's now, for the
        // misses it holds); taken back when it comes back
        // (travel S3b, change-6, INV-15) a cancelled next ride: said so at once (no hold), never counted down, the core's
        // rides instead with the switch
        if let c = fc, c.call == TC.Change.cancelled {
            let instead: [ChangeGuide.Ride] = c.instead.map { guideRide(key: $0.key, line: $0.line, kind: $0.kind, dep: $0.dep, base: nil) }
            let g = ChangeGuide.guide(arrive: arr, arrivePlatform: arrivePlatform, fromTrain: fromTrain, grade: grade, next: planned,
                                      later: instead, learned: learned, now: now, hhmm: { Fmt.hhmm($0) }, cancelled: true)
            rideLog("change · the planned \(ChangeGuide.label(planned)) is cancelled", once: "cancelled|\(index)|\(planned.tripId)", every: 300)
            if instead.isEmpty, phase != .transfer, Date().timeIntervalSince(lastEta) >= 60 { refreshEta(force: true) }
            if g != changeGuide { changeGuide = g }
            return
        }
        // (travel S3b review, change-8, logs-7, INV-17) the core calls made: you move with the next ride. The guide says
        // so in the core's words ("On the bus 1"): no countdown to a ride you're on ("It leaves before you’re there"), no
        // switch, a miss told before taken back
        if let c = fc, c.call == TC.Change.made {
            let key: String = "\(index)|\(planned.tripId)"
            if changeGuide?.missed == true, changeGuide?.planned?.tripId == planned.tripId {
                rideLog("change · the \(Fmt.hhmm(planned.departure)) not missed after all: on it", once: "unmiss|\(key)", every: 300)
            }
            missHold = MissCall.Hold(key: key)
            let g = ChangeGuide.made(next: planned, words: TC.Change.words(c) ?? "On the \(c.ride.name)")
            if g != changeGuide { changeGuide = g }
            return
        }
        // (travel S3b, SPEC 4.8) the core holds a fresh miss a minute itself ("maybe"); a miss outside the window it calls
        // at once (rule 3 waives it at the change while its own GPS says not left, or near its stop with no live time)
        if let c = fc, c.reason == TC.Change.outside, c.call == TC.Change.missed {
            let instead: [ChangeGuide.Ride] = c.instead.map { guideRide(key: $0.key, line: $0.line, kind: $0.kind, dep: $0.dep, base: nil) }
            let g = ChangeGuide.guide(arrive: arr, arrivePlatform: arrivePlatform, fromTrain: fromTrain, grade: grade, next: planned,
                                      later: instead, learned: learned, now: now, hhmm: { Fmt.hhmm($0) }, outsideWindow: true)
            rideLog("change · the planned \(ChangeGuide.label(planned)) is outside the next-ride window: missed",
                    once: "window|\(index)|\(planned.tripId)", every: 300)
            // (on the way only, as before S3a: at the change the next stop's departures are looked up already)
            if instead.isEmpty, phase != .transfer, Date().timeIntervalSince(lastEta) >= 60 { refreshEta(force: true) }
            if g != changeGuide { changeGuide = g }
            return
        }
        // 0.39.1: at the change, missed only once it has left without you (`MissRule`): its own GPS at or before the stop
        // is still coming; near its time the positions are fetched for it
        let atChange: Bool = phase == .transfer
        let toGo: TimeInterval = planned.departure.timeIntervalSince(now)
        if atChange, toGo < 5 * 60, toGo > -20 * 60, !feedsSkip { RealPositionsStore.shared.matcherLooks(trains: planned.isTrain) }
        // 0.42.3 (`MissCall`): at the change also whether its time is a live one and how near its stop you are; on the
        // way whether the ride you're on has fresh data; a miss told only once it held a minute; the one instead from
        // the change, never the ride you're on
        let seen: MissCall.Seen = atChange ? plannedSeen(planned.tripId) : .none
        let nextStop: Place? = legs[safe: index + 1]?.from
        var you: Double?
        if atChange, let f = lastFix, let p = nextStop, now.timeIntervalSince(f.timestamp) < 120, f.horizontalAccuracy >= 0, f.horizontalAccuracy < 150 {
            you = f.distance(from: CLLocation(latitude: p.coordinate.latitude, longitude: p.coordinate.longitude))
        }
        let known = MissCall.Next(live: pg.live, seen: seen, youMetres: you, movingWith: movingWithNext(now: now) == planned.tripId)
        let fresh: Bool = atChange || feedingFresh(now: now)
        // (travel S3b, SPEC 4.8) the core's call on its next ride (cancelled, made, the window, on the way, at the change
        // by `Reach`), held by the core (no second hold here), with only the rides it offers instead (`Reach` not left,
        // cancelled or too late: change-15, change-20); the guide's own call and hold only without a change frame
        let core: MissCall.Call? = fc.flatMap { MissCall.core($0.call) }
        if let c = fc, TC.Change.offers(c.call) {
            later = c.instead.map { guideRide(key: $0.key, line: $0.line, kind: $0.kind, dep: $0.dep, base: nil) }
        }
        let first: MissCall.Call = core
            ?? ChangeGuide.call(arrive: arr, next: planned, learned: learned, now: now, atChange: atChange, seen: known, fresh: fresh)
        let wasMissed: Bool = changeGuide?.missed == true && changeGuide?.planned?.tripId == planned.tripId
        let step: (hold: MissCall.Hold, call: MissCall.Call, retract: Bool) = core.map { c in
            (hold: MissCall.Hold(key: "\(index)|\(planned.tripId)"), call: c, retract: wasMissed && c != .missed)
        } ?? MissCall.step(missHold, call: first, key: "\(index)|\(planned.tripId)", now: now)
        missHold = step.hold
        var changeAt: [GeoPoint] = []
        if let p = nextStop { changeAt.append(GeoPoint(p.coordinate)) }
        if let l = legs[safe: index] { changeAt.append(GeoPoint(l.to.coordinate)) }
        var g = ChangeGuide.guide(arrive: arr, arrivePlatform: arrivePlatform, fromTrain: fromTrain, grade: grade, next: planned,
                                  later: later, learned: learned, now: now, hhmm: { Fmt.hhmm($0) }, atChange: atChange,
                                  seen: known, fresh: fresh, call: step.call, feeding: feedingRide(), changeAt: changeAt,
                                  framed: core != nil, gone: fc.map(ChangeGuide.coreGone) ?? false)
        // (travel S3b review, change-7) the core's maybe with a ride instead: its words (as the lock screen) and its Switch
        // onto the first ride it offers, while the planned one may still come
        if let c = fc, c.call == TC.Change.maybe {
            g = ChangeGuide.maybe(g, planned: planned, instead: later.first, canSwitch: c.canSwitch == true, words: TC.Change.words(c))
        }
        let at: String = Fmt.hhmm(planned.departure)
        if seen == .notLeft, now.timeIntervalSince(planned.departure) > MissRule.grace {
            rideLog("change · the \(at) is still at or before the stop by its own GPS: not missed",
                    once: "notleft|\(planned.tripId)", every: 300)
        }
        if step.retract { rideLog("change · the \(at) not missed after all", once: "unmiss|\(index)|\(planned.tripId)", every: 300) }
        if first == .missed, step.call != .missed {
            rideLog("change · maybe missing the \(at): held a minute before it's told", once: "maybe|\(index)|\(planned.tripId)", every: 300)
        }
        if g.call == .lookOut {
            rideLog(FieldFormat.changeLookOut(at, live: pg.live, youMetres: you), once: "lookout|\(index)|\(planned.tripId)", every: 300)
        }
        if first == .tight, !atChange {
            rideLog("change · tight for the \(at), not missed\(fresh ? "" : " (the ride you're on has no fresh data)")",
                    once: "tight|\(index)|\(planned.tripId)", every: 300)
        }
        // (night fix, change-4) no ride instead on the way: tight while it leaves after you're there, else missed
        if step.call == .missed, !atChange, g.target.tripId == planned.tripId {
            let why: String = core != nil ? "missed (the call: \(fc?.reason ?? "missed"))" : "the \(at) leaves before you're there, missed"
            rideLog(g.call == .tight ? "change · no ride instead from the change: tight, run for the \(at)"
                    : "change · no ride instead from the change: \(why)",
                    once: "noinstead|\(index)|\(planned.tripId)|\(g.missed)", every: 300)
            // (0.54.25) the next ones from when you're there now (`refreshEta` plans from `shownArrival`), once a minute
            if Date().timeIntervalSince(lastEta) >= 60 { refreshEta(force: true) }
        }
        guard g != changeGuide else { return }
        if g.missed, changeGuide?.missed != true { rideLog("change · \(g.missText ?? "missed")", once: "miss|\(index)|\(planned.tripId)", every: 300) }
        changeGuide = g
    }

    /// The change guide's switch is offered: the planned one is missed, another one is made, and the trip is a planned
    /// one (its rides known leg by leg) so the rest can be planned again.
    var canSwitchChange: Bool {
        // (travel S3b) never where the core offers no switch (`frame.change.canSwitch`); (S3b review, change-7) also while
        // the core calls maybe and offers one, not only once a miss is told
        let core: Bool? = frameChange?.canSwitch
        guard core != false else { return false }
        guard let g = changeGuide, ChangeGuide.switchable(g, coreSwitch: core), let r = route,
              let c = r.custom, let pl = r.planned, pl.count == c.count else { return false }
        return index + 1 < c.count
    }

    /// One tap: the rest of the trip from the change, planned again onto the one you make (`ChangeGuide.pickPlan`).
    func switchChange() async {
        guard canSwitchChange, !switchingChange, let g = changeGuide, let r = route, let custom = r.custom, let planned = r.planned,
              let final = custom.last?.to else { return }
        let to = g.target, i = index
        switchingChange = true
        defer { switchingChange = false }
        let from = custom[i + 1].from
        let changes = max(0, custom.count - i - 2) + 1
        let opts = await Transit.$urgent.withValue(true) {
            await Transit.plan(from: from, to: final, modes: nil, at: to.departure.addingTimeInterval(-5 * 60), count: 6, maxTransfers: changes)
        }
        guard route?.id == r.id, index == i, phase != .idle else { return }
        let firsts: [(tripId: String, departure: Date)] = opts.map { (tripId: $0.first.tripId, departure: $0.first.departure) }
        guard let k = ChangeGuide.pickPlan(firsts, instead: to), let rest = RoutePlan.from(opts[k]), let restLegs = rest.custom,
              let restPlanned = rest.planned else {
            toast = "Couldn’t plan the rest from the \(Fmt.hhmm(to.departure)) just now. Try again in a minute."
            return
        }
        let t = opts[k]
        let legsNow: [Leg] = Array(custom[...i]) + restLegs
        let plannedNow: [PlannedRide] = Array(planned[...i]) + restPlanned
        let nr = RoutePlan(id: r.id, name: r.name, station: r.station, custom: legsNow, planned: plannedNow, plannedEnd: r.plannedEnd)
        // (travel S7, U9) your switch at the change is your edit from the next leg on
        itinEdit("switchChange", by: TC.Itinerary.user, at: legNo(i + 1), parts: itinParts(nr, from: i + 1))
        legPick = nil; changeFaster = nil
        changeSwitched = (leg: i + 1, key: t.first.tripId)       // (travel S3b, change-22)
        route = nr
        legs = nr.legs(direction)
        next = t.first
        arrival = t.last.arrival
        if phase == .transfer { changePlanned = TransferPolicy.Listed(id: t.first.tripId, departure: t.first.departure) }
        rideLog("change · switched to \(t.first.line) \(Fmt.hhmm(t.first.departure)) at \(from.short)")
        let plat: String = guideRide(t.first).platform.map { " from platform \($0)" } ?? ""
        toast = "Switched to the \(Fmt.hhmm(t.first.departure))\(plat)"
        updateChangeGuide()
        saveRidesAhead()
        recheckHome()
        recheckExit()
        refreshEta(force: true)
        Task { await loadUpcoming(force: true) }
        pushActivity(force: true)
    }

    /// "Get ready" one stop before yours (`GetReady`), once a leg, while the alarm hasn't rung: quiet.
    private func checkGetReady() {
        guard !demo, phase == .sleeping, !readyTold, let b = GetReady.before(count: vehicleStops.count) else { return }
        let yours: Date? = legTo ?? vehicleStops.last?.arrival
        let ew = effectiveWake
        let within: TimeInterval = ew.by == .time ? Double(ew.minutes(isTrain: legIsTrain)) * 60 : 0
        let now = Date()
        guard GetReady.due(beforeYours: vehicleStops[b].arrival, yours: yours, now: now, alarmWithin: within, asleep: true, told: false) else { return }
        readyTold = true
        let w = GetReady.words(stop: leg?.to.short ?? "", secondsLeft: yours.map { $0.timeIntervalSince(now) })
        rideLog("get ready · one stop before yours", once: "ready|\(index)", every: 600)
        let c = UNMutableNotificationContent()
        c.title = w.title
        c.body = DoorSide.withLine(w.body, doorLine)      // (0.42.11) which side you get out
        c.sound = nil                                     // quiet: the alarm is what rings
        c.interruptionLevel = .active
        c.userInfo = ["kind": "info"]
        tripNotice(c, .arrived, category: WristNotice.tripCategory)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: GetReady.id(tripStart: tripStart, leg: index), content: c, trigger: nil)) { _ in }
        if UIApplication.shared.applicationState == .active { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
        pushActivity(force: true)
    }

    /// (0.42.3) A short leg's quiet "Get off at the next stop" (`ShortLeg`): once a leg, not in its first minute, about
    /// a stop before yours (by its times), a minute and a half before it's in, or (no times) halfway there.
    private func checkShortNotice(metres d: Double) {
        guard !demo, phase == .awake, quietLeg, !readyTold else { return }
        let now = Date()
        let yours: Date? = legTo ?? vehicleStops.last?.arrival
        var reached = false
        if let b = GetReady.before(count: vehicleStops.count), let t = vehicleStops[b].arrival {
            reached = now >= t.addingTimeInterval(-GetReady.early)
        }
        let left: Double? = yours.map { $0.timeIntervalSince(now) }
        let age: TimeInterval = now.timeIntervalSince(legStart)
        guard ShortLeg.noticeDue(legAge: age, told: readyTold, beforeReached: reached, secondsLeft: left, metres: d,
                                 startedMetres: legStartMetres) else { return }
        readyTold = true
        // (improve A4) honest words where a ring by time is still to come (compared with now: a timer that fired without
        // ringing can leave its time set)
        let w = ShortLeg.words(stop: leg?.to.short ?? "", ringsByTime: ringByTimePending(now))
        rideLog("get ready · short leg: get off at the next stop (\(Int(d.rounded())) m, leg \(Int(age.rounded())) s old)",
                once: "short-ready|\(index)", every: 600)
        let c = UNMutableNotificationContent()
        c.title = w.title
        c.body = w.body
        c.sound = nil                                     // quiet: a reminder, not the alarm
        c.interruptionLevel = .active
        c.userInfo = ["kind": "info"]
        tripNotice(c, .arrived, category: WristNotice.tripCategory)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: GetReady.id(tripStart: tripStart, leg: index), content: c, trigger: nil)) { _ in }
        if UIApplication.shared.applicationState == .active { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
        pushActivity(force: true)
    }

    /// (adaptive wake-up) The ring before your stop, as it went: how soon you stopped it, against how soon you were at
    /// your stop (`arrivedRinging`: there with it still ringing). Learned per mode (`AdaptiveWake`).
    private func noteWakeOutcome(arrivedRinging: Bool) {
        guard !demo, let n = ringNote else { return }
        ringNote = nil
        let now = Date()
        let react: Double? = arrivedRinging ? nil : n.stopped.map { $0.timeIntervalSince(n.at) }
        guard arrivedRinging || react != nil else { return }
        let s = WakeSample(train: n.train, react: react, lead: now.timeIntervalSince(n.at), at: now)
        let before = AdaptiveWakeStore.shared.book.extra(isTrain: n.train)
        if AdaptiveWakeStore.shared.note(s) {
            let after = AdaptiveWakeStore.shared.book.extra(isTrain: n.train)
            rideLog("wake · learned: \(n.train ? "trains" : "buses") \(before) → \(after) min earlier")
        }
    }

    // MARK: what it learns from your rides (0.34)

    /// At the start of the leg after a change: how long the walk across took, and how fast you walked it.
    private func noteChangeWalk(arrived: Date, at from: Place) {
        let fixes = samples.filter { $0.timestamp >= arrived }.map { Fix($0) }
        if let m = Habits.changeMinutes(arrived: arrived, fixes: fixes, stop: GeoPoint(from.coordinate)) { HabitStore.shared.addChange(m) }
        if let v = Habits.walkSpeed(of: fixes) { HabitStore.shared.addWalk(v) }
    }

    /// The one you got on, found: where you got on (the trip's first ride), how fast you walked there, and whether you
    /// made the change before it (the one planned, or one leaving with it: `ChangeOdds.made`).
    /// (0.42.4) Got on at another stop of its trip than the leg was planned from (the bus station a stop or two before
    /// Biezendijk): the leg starts where you got on (`WaitStart.repoint`: of its stops, the one nearest to where you
    /// started moving at bus speed); where you get off and the rest of the trip stay as they were.
    private func boardedHere(_ v: Vehicle, stops: [TripStop]) {
        guard !demo, index == 0, let r = route, var custom = r.custom, !custom.isEmpty, let here = samples.last,
              phase == .sleeping || phase == .awake else { return }
        let now = Date()
        let list: [WaitStart.Stop] = stops.map { WaitStart.Stop(name: $0.name, point: GeoPoint($0.coordinate), time: $0.arrival) }
        let cur: Leg = custom[0]
        let had = GeoPoint(cur.from.coordinate)
        let start: GeoPoint? = WaitStart.startedMoving(recentFixes, now: now)
        guard let i = WaitStart.repoint(list, startedAt: start, here: GeoPoint(here.coordinate), planned: had) else { return }
        let s: TripStop = stops[i]
        let name: String = Fmt.place(s.name)
        let spot: String = "\(s.coordinate.latitude),\(s.coordinate.longitude)"
        let from = Place(key: "s:\(s.name)|\(spot)", name: s.name, short: name, ids: [spot], coordinate: s.coordinate, spoken: name)
        // (the alarm first: never a leg made short by it, one that rings no more)
        let to = GeoPoint(cur.to.coordinate)
        let wake: Double = wakeKm * 1000
        let wasShort: Bool = ShortLeg.isShort(spanMetres: Geo.metres(had, to), wakeMetres: wake)
        guard wasShort || !ShortLeg.isShort(spanMetres: Geo.metres(GeoPoint(s.coordinate), to), wakeMetres: wake) else { return }
        custom[0] = Leg(mode: cur.mode, from: from, to: cur.to)
        let nr = RoutePlan(id: r.id, name: r.name, station: r.station, custom: custom, planned: r.planned, plannedEnd: r.plannedEnd)
        route = nr
        legs = nr.legs(direction)
        maxDistance = legSpan
        let off: Int = Int((Geo.metres(had, GeoPoint(s.coordinate)) / 10).rounded()) * 10
        rideLog("board · \(Self.logLabel(v)) got on at its stop \(i + 1) of \(stops.count), \(off) m from where the leg was planned from")
    }

    private func noteBoarding(_ v: Vehicle, stops: [TripStop]) {
        guard !demo, let l = leg else { return }
        if index == 0, !boardedNoted, let here = samples.last {
            boardedNoted = true
            let me = GeoPoint(here.coordinate)
            if let s = stops.min(by: { Geo.metres(GeoPoint($0.coordinate), me) < Geo.metres(GeoPoint($1.coordinate), me) }),
               Geo.metres(GeoPoint(s.coordinate), me) <= 300 {
                HabitStore.shared.boarded(at: s.name)
            }
            let walked = samples.filter { $0.timestamp >= here.timestamp.addingTimeInterval(-240) }.map { Fix($0) }
            if let w = Habits.walkSpeed(of: walked) { HabitStore.shared.addWalk(w) }
        }
        // (travel S3b, change-22, logs-11) against the plan's own ride for the leg (never the one picked at the change);
        // a ride a Switch or Faster took, or one picked by hand that isn't the planned one, is "took another": not
        // counted (`TC.Change.outcome`, the engine's own rule), only made or missed go into your change odds.
        // (travel S4 carry-over, F5) The core's `.outcome` records it first (`recordChange`, from `runTravel`); this is
        // the fallback when it told none (`changeToRecord` still set).
        if index > 0, changeToRecord, changeArrived != nil, let p = route?.planned?[safe: index] {
            let from = GeoPoint(l.from.coordinate)
            let dep = stops.filter { Geo.metres(GeoPoint($0.coordinate), from) <= 1500 }
                .min { Geo.metres(GeoPoint($0.coordinate), from) < Geo.metres(GeoPoint($1.coordinate), from) }?.arrival
            let switched: Bool = changeSwitched.map { $0.leg == index } ?? false
            let boardedDep: Int? = dep.map { TC.Num.whole($0.timeIntervalSince1970) }
            let outcome: String? = TC.Change.outcome(plannedKey: p.tripId, boardedKey: v.tripId, switched: switched, byHand: pickedByHand,
                                                     boardedDep: boardedDep, plannedDep: TC.Num.whole(p.departure.timeIntervalSince1970))
            if outcome == TC.Change.tookAnother {
                recordChange(toLeg: index + 1, outcome: TC.Change.tookAnother, plannedKey: p.tripId, line: v.line)   // logged, not counted
            } else if let o = outcome {
                recordChange(toLeg: index + 1, outcome: o, plannedKey: p.tripId, line: v.line)
            } else {
                changeToRecord = false
            }
        }
    }

    // MARK: still the same bus?

    /// Every half minute on board: are you still on its road, and about where its times say? Two buses that leave a stop
    /// together (the 305 to Eindhoven and the 306 to Den Bosch at Veghel, or two 306s close behind each other) look the
    /// same at first. Off its road: it finds the one you are on and switches to it (its stops, its times, and the rest of
    /// your trip). Far from where its times put it while another of the line is right with you: it looks at both again.
    private func checkSameBus() async {
        // picked by hand during the ride: it only looks (and asks once when you're clearly off its road)
        if !HandLock.autoSwitch(handLock, leg: index) { await watchHandPick(); return }
        guard let v = vehicle, let leg, !demo, !pickedByHand, !checkingSame, cands.isEmpty, phase == .sleeping || phase == .awake else { return }
        let now = Date()
        let recent = samples.filter { $0.timestamp > now.addingTimeInterval(-45) && $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy < 80 }
        guard let last = recent.last, max(last.speed, currentSpeed ?? 0) >= 4 else { return }      // a clear fix, moving with it
        checkingSame = true
        defer { checkingSame = false }
        let every = rideTripEvery                                   // (0.42.12: 2 minutes far from the stop, 45 s near)
        if roadOf?.tripId != v.tripId || now.timeIntervalSince(roadOf!.at) > every {
            // (the same answer as the vehicle's own times, of the last minute or two: one fetch for both)
            guard let t = await Transit.liveTrip(v.tripId, maxAge: every), t.path.count >= 2 else { return }
            roadOf = (v.tripId, t, now)
        }
        guard let road = roadOf, vehicle == v, cands.isEmpty else { return }
        let t = road.trip
        let limit: Double = v.isTrain ? 700 : 300
        if !MatchSettings.classic() {
            await sameBusByJudging(v, trip: t.noCatchUp(asOf: road.at, isTrain: v.isTrain), leg: leg, last: last, limit: limit, now: now)
            return
        }
        noteOffLook(v, metres: Self.metres(from: last.coordinate, to: t.path), now: now)
        if Self.metres(from: last.coordinate, to: t.path) < limit {
            offRoad = 0
            if !v.isTrain, !t.line.isEmpty, t.line != v.line {
                // the same trip, under another number in its own live data
                vehicle = Vehicle(tripId: v.tripId, line: t.line, isTrain: false)
                tellBus("Your bus is listed as \(t.line) now", "The same bus as before, still to \(leg.to.short).")
                pushActivity(force: true)
            }
            // on its road, but far from where its times put it, three looks in a row (a minute and a half): if another of
            // the same line is right where you are, look at both again
            let w = t.position(now), at = t.coordinate(atMetres: w.metres)
            let far = w.done || last.distance(from: CLLocation(latitude: at.latitude, longitude: at.longitude)) > (v.isTrain ? 2500 : 1000)
            farLooks = far ? farLooks + 1 : 0
            noteSameLook(v, passed: !far)
            if farLooks >= 3 {
                farLooks = 0
                let R = MatchRules.current()
                let near = await matchVehicles(mode: leg.mode, excluding: [v.tripId], place: "same bus")
                    .filter { $0.cost < R.sameLineNear && $0.vehicle.line == v.line }.prefix(2).map(\.vehicle)
                if !near.isEmpty, vehicle == v { beginChoosing([v] + near) }
            }
            return
        }
        offRoad += 1
        noteSameLook(v, passed: false)                        // (in doubt: the best GPS, at once)
        guard offRoad >= 2 else { return }                    // off its road twice, half a minute apart
        offRoad = 0
        if let found = await findBusYoureOn(not: v, at: last, limit: limit), vehicle == v {
            await switchVehicle(from: v, to: found.vehicle, stops: found.stops) // TC: D1
            // others fit about as well (lines that share the road out of a bus station): they stay in the running
            // (still on it after the switch: a stop or another switch meanwhile leaves no stale candidates)
            if !found.others.isEmpty, vehicle == found.vehicle { beginChoosing([found.vehicle] + found.others) }
        } else {
            sameCheckAt = Date().addingTimeInterval(120)      // a detour, or no better one: look again in a while
            await tellOffRoute(v)                             // (0.45.1) off its road a minute or more: say so, quietly
        }
    }

    /// `checkSameBus` with the matcher, from its road check on: the one it shows is judged on your fixes along its own
    /// road and times (a timetable-only one by its road and your speed, not by its times). While it's not sure yet (too
    /// few fixes, no times now, no track), today's road check decides: 300 m off a bus's road (700 m off a train's) is
    /// a miss, else it's no look at all. Two misses in a row: it finds the one you're on, and chooses between them, so it
    /// switches (and tells you) only once that one has clearly been the one for a while. Otherwise as today: a new line
    /// number, and the looks far from its times (not for a timetable-only one, or one whose times are done, and not the
    /// same choice again within 10 minutes of one that ran out of time).
    /// Its own GPS (0.20.3): judged by where its fix puts it when it has a fresh one; and within 200 m of you, moving
    /// with you, it's kept (`VehicleMatch.gpsKeeps`: no miss, no looking for another), whatever its judging alone says.
    /// The positions feed (0.20.7): with the vehicle confirmed at most every 2 minutes and no hold on the feed; a look in
    /// doubt (it fails, isn't sure, or was far from its times) fetches fresh positions and judges again before it counts.
    private func sameBusByJudging(_ v: Vehicle, trip t: LiveTrip, leg: Leg, last: CLLocation, limit: Double, now: Date) async {
        let feed = RealPositionsStore.shared
        feed.learn(v.tripId, trip: t)
        let skip: Bool = feedsSkip                        // (0.57.0) in Germany: nothing of yours in OVapi's or NS's feed
        if !skip { await feed.refresh(trains: v.isTrain, ifOlderThan: FeedPolicy.confirmedEvery) }
        guard vehicle == v, cands.isEmpty else { return }
        let plain = VehicleTrack(tripId: v.tripId, line: v.line, isTrain: v.isTrain, trip: t)
        var track = plain
        if let k = plain { track = await feed.forMatcher([k], hold: false, skip: skip).first }
        guard vehicle == v, cands.isEmpty else { return }
        BatteryLog.shared.check()
        var judged = track.map { VehicleMatch.judgeAll(recentFixes, [$0], strictTimes: false) } ?? []
        let roadMetres: Double = Self.metres(from: last.coordinate, to: t.path)
        let away = VehicleMatch.offRoad(roadMetres, isTrain: v.isTrain)
        noteOffLook(v, metres: roadMetres, now: now)
        var verdict = VehicleMatch.verdict(judged.first?.result, offRoad: away)
        var mine = judged.first
        var byGPS = VehicleMatch.gpsKeeps(mine?.evidence, isTrain: v.isTrain)
        if FeedPolicy.fetchOnDoubt(verdict, farLooks: farLooks, keptByGPS: byGPS), !skip, let k = plain,
           await feed.refresh(trains: v.isTrain, ifOlderThan: FeedPolicy.doubtFresh) {
            guard vehicle == v, cands.isEmpty else { return }
            track = await feed.forMatcher([k], hold: false).first
            guard vehicle == v, cands.isEmpty else { return }
            judged = track.map { VehicleMatch.judgeAll(recentFixes, [$0], strictTimes: false) } ?? []
            verdict = VehicleMatch.verdict(judged.first?.result, offRoad: away)
            mine = judged.first
            byGPS = VehicleMatch.gpsKeeps(mine?.evidence, isTrain: v.isTrain)
        }
        let shown = FieldFormat.label(v.tripId, [v.tripId: v.line])
        var keptNote = ""
        if byGPS, verdict != .passes {
            // its GPS has it right with you: kept, whatever its judging alone said
            let instead: String
            if case .failure(let why)? = mine?.result { instead = FieldFormat.reject(why, mine?.evidence) }
            else { instead = away ? "off its road" : "" }
            FieldLog.shared.add(.match, FieldFormat.keptByGPS(label: shown, metres: mine?.evidence.map { abs($0.offset) },
                                                              gpsAge: mine?.evidence?.gpsAge, instead: instead))
            verdict = .passes; keptNote = " · by GPS"
        }
        // its own GPS fitted a moment ago (0.26.1): a failure by its times alone is not sure, not a miss (so it doesn't
        // go looking for another one, and flip back to the one it just left, while the bus's GPS feed is quiet)
        VehicleMatch.noteGPSFits(judged, into: &candGPS.fitAt, now: now)
        noteGPSRuns(judged, kept: byGPS ? v.tripId : nil)                 // (0.39.1)
        if verdict == .fails, !away, let m = mine, VehicleMatch.softened(m, fitAt: candGPS.fitAt[v.tripId], now: now) {
            verdict = .notSure; keptNote = " · its GPS fitted a moment ago"
        }
        // (0.54.29) a train behind its live times with no GPS of its own: late, its live time gone by (`staleLive`), not a miss
        if verdict == .fails, !away, let m = mine, VehicleMatch.staleLive(m) {
            verdict = .notSure; keptNote = " · late, its live times gone by"
        }
        // 0.34: a train whose track went elsewhere (300 m off it, or twice the fixes' accuracy): find the one you're on at
        // once (choosing then switches at once to one that fits: `VehicleMatch.choose`'s roads parted)
        if v.isTrain, verdict == .fails, let m = mine, VehicleMatch.roadsParted(m) { offRoad = max(offRoad, 1) }
        if verdict != .fails {
            if verdict == .passes { offRoad = 0 }            // not sure yet, on its road: neither a miss nor a reset
            // 0.34: a train kept by its times or road, not by its own NS position: the other trains on your track, each by
            // its own, every 2 minutes; one with you by its NS position starts a choice (`TrainRules.rivals`)
            if v.isTrain, !byGPS, now >= rivalLookAt {
                rivalLookAt = now.addingTimeInterval(TrainRules.rivalEvery)
                if await lookAtRivals(v, mine: mine) { return }
            }
            FieldLog.shared.add(.match, FieldFormat.match("same bus", judged, outcome: "keep \(shown)" + (verdict == .notSure ? ", not sure" : "") + keptNote,
                                                          planned: v.tripId, count: judged.count))
            if !v.isTrain, !t.line.isEmpty, t.line != v.line {
                // the same trip, under another number in its own live data
                vehicle = Vehicle(tripId: v.tripId, line: t.line, isTrain: false)
                tellBus("Your bus is listed as \(t.line) now", "The same bus as before, still to \(leg.to.short).")
                pushActivity(force: true)
            }
            // on its road, but far from where its live times put it, three looks in a row (a minute and a half): if
            // another of the same line is right where you are, look at both again (timetable times, or times that are
            // done, can't tell two apart). By its own GPS: far from where that puts it (kept by it: not far).
            let w = t.position(now), at = t.coordinate(atMetres: w.metres)
            let far: Bool
            if let e = mine?.evidence, e.gps {
                far = !byGPS && abs(e.offset) > (v.isTrain ? 2500 : 1000)
            } else {
                far = t.live && !w.done && last.distance(from: CLLocation(latitude: at.latitude, longitude: at.longitude)) > (v.isTrain ? 2500 : 1000)
            }
            farLooks = far ? farLooks + 1 : 0
            // (0.42.12) on the rough tier, not sure (too few fixes a look apart) neither passes nor resets: it holds, and
            // the last pass gets older (`RideAccuracy.confirmFresh` brings the best back for a look within 10 minutes)
            if !(rideReducedOn && verdict == .notSure && !far) { noteSameLook(v, passed: verdict == .passes && !far) }
            if farLooks >= 3 {
                farLooks = 0
                let R = MatchRules.current()
                let near = await matchVehicles(mode: leg.mode, excluding: [v.tripId], place: "same bus")
                    .filter { $0.cost < R.sameLineNear && $0.vehicle.line == v.line }.prefix(2).map(\.vehicle)
                if !near.isEmpty, vehicle == v, !VehicleMatch.sameChoice(([v] + near).map(\.tripId), as: candTimedOut, now: Date()) {
                    beginChoosing([v] + near)
                }
            }
            // 0.39.1: still on another line than planned, its own GPS with you long enough now: say so (once a trip)
            if verdict == .passes, !far, cands.isEmpty, vehicle == v { await checkWrongBus() }
            return
        }
        offRoad += 1
        noteSameLook(v, passed: false)                        // (in doubt: the best GPS, at once)
        let note = VehicleMatch.verdict(judged.first?.result, offRoad: false) != .fails ? " (off its road)" : ""
        FieldLog.shared.add(.match, FieldFormat.match("same bus", judged, outcome: (offRoad >= 2 ? "find another" : "keep \(shown), 1 miss") + note,
                                                      planned: v.tripId, count: judged.count))
        guard offRoad >= 2 else { return }                    // missed twice, half a minute apart
        offRoad = 0
        if let found = await findBusYoureOn(not: v, at: last, limit: limit), vehicle == v {
            // even one that's clearly the best by one look: it chooses between them (and tells you only once it's sure)
            beginChoosing([v, found.vehicle] + found.others)
        } else {
            sameCheckAt = Date().addingTimeInterval(120)      // a detour, or no better one: look again in a while
            await tellOffRoute(v)                             // (0.45.1) off its road a minute or more: say so, quietly
        }
    }

    /// (0.45.1) One same-bus look's distance from the road of the one it follows (`OffRoute`): the last 10 minutes.
    private func noteOffLook(_ v: Vehicle, metres: Double, now: Date) {
        var list: [OffRoute.Look] = offLooks?.tripId == v.tripId ? (offLooks?.looks ?? []) : []
        list.append(OffRoute.Look(at: now, heldMetres: metres.isFinite ? metres : nil))
        list.removeAll { now.timeIntervalSince($0.at) > 600 }
        offLooks = (v.tripId, list)
    }

    /// (0.45.1) Off the road of the one it follows for a minute or more and no other one fits (`OffRoute.due`): once a
    /// leg, quietly (no sound), on the ride screen's card and as a notification, with the way on from where you are to
    /// where you're going. Nothing else changes: the trip, the alarm and the GPS go on as they were.
    private func tellOffRoute(_ v: Vehicle) async {
        guard !demo, let ol = offLooks, ol.tripId == v.tripId, vehicle == v, phase == .sleeping || phase == .awake else { return }
        guard OffRoute.due(ol.looks, isTrain: v.isTrain, otherFits: !cands.isEmpty, byHand: pickedByHand || handLock != nil,
                           told: offRouteTold) else { return }
        offRouteTold = true
        guard let here = samples.last, let final = goingTo else { return }
        let ways: [DoorTrip] = await Transit.$urgent.withValue(true) { await Transit.tripsFrom(here.coordinate, to: final, count: 3, keep: 3) }
        guard vehicle == v, phase == .sleeping || phase == .awake else { return }
        let r: Ride? = ways.first?.rides.first
        let body: String = OffRoute.body(to: final.short, line: r?.line, isTrain: r?.isTrain ?? false, from: r.map { Fmt.place($0.fromStop) },
                                         at: r.map { Fmt.hhmm($0.departure) })
        let title: String = OffRoute.title(line: v.line, isTrain: v.isTrain)
        wrongBus = WrongBus.Alert(title: title, body: body, tripId: v.tripId)
        let m: Double = ol.looks.last?.heldMetres ?? 0
        rideLog(OffRoute.logLine(label: Self.logLabel(v), metres: m, seconds: OffRoute.offSeconds(ol.looks, isTrain: v.isTrain), body: body))
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = nil                                       // quiet: a word, not an alarm
        c.interruptionLevel = .active
        c.userInfo = ["kind": "info"]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "offroute-\(Int((tripStart ?? Date()).timeIntervalSince1970))-\(index)",
                                                                     content: c, trigger: nil)) { _ in }
        pushActivity(force: true)
    }

    /// Start choosing between buses that fit about as well. Nothing changes on screen but "checking"; the one it shows
    /// stays until one is clearly the one.
    private func beginChoosing(_ vs: [Vehicle]) {
        var seen = Set<String>()
        let list = Array(vs.filter { seen.insert($0.tripId).inserted }.prefix(3))
        guard list.count > 1, !demo, !pickedByHand, HandLock.autoSwitch(handLock, leg: index) else { cands = []; choosing = []; return }
        cands = list.map { Candidate(vehicle: $0) }
        choosing = list
        candSince = Date(); candLead = nil; candSwitch = SwitchState(); candMisses = [:]; candGPS.restart()
        whichTrainAsked = false; trainSeen = [:]
        busSeen = [:]; busLogged = ""; usualHeld = nil; candLeftAt = departureNow()?.t
        candCheckAt = Date().addingTimeInterval(8)
        applyGPS()                                            // (choosing: the best GPS, at once)
    }

    /// Every dozen seconds while choosing: how far you are from each one's road and from where its times put it. One
    /// off its road twice is out. Buses of different lines are told apart by their roads (they part somewhere); two
    /// of the same line by their times: once one has been clearly closer (half a kilometre, and less than half as far)
    /// two looks in a row. Still together after twelve minutes: they run as one, it keeps the one it shows.
    private func resolveCandidates() async {
        guard !cands.isEmpty, !resolving, !demo, phase == .sleeping || phase == .awake else { return }
        let now = Date()
        guard let last = samples.last, last.timestamp > now.addingTimeInterval(-30), last.horizontalAccuracy >= 0, last.horizontalAccuracy < 100 else { return }
        resolving = true
        defer { resolving = false }
        var list = cands
        for i in list.indices where list[i].trip == nil || now.timeIntervalSince(list[i].fetched) > 60 {
            if let t = await Transit.liveTrip(list[i].vehicle.tripId) { list[i].trip = t; list[i].fetched = now }
        }
        guard list.map(\.vehicle.tripId) == cands.map(\.vehicle.tripId), phase == .sleeping || phase == .awake else { return }
        if !MatchSettings.classic() { await chooseByJudging(list, last: last, now: now); return }
        let limit: Double = list[0].vehicle.isTrain ? 700 : 300
        for i in list.indices {
            guard let t = list[i].trip, t.path.count >= 2 else { continue }
            list[i].road.append(Self.metres(from: last.coordinate, to: t.path))
            let w = t.position(now), at = t.coordinate(atMetres: w.metres)
            list[i].time.append(w.done ? 99_999 : last.distance(from: CLLocation(latitude: at.latitude, longitude: at.longitude)))
        }
        func offItsRoad(_ c: Candidate) -> Bool { c.road.count >= 2 && c.road.suffix(2).allSatisfy { $0 > limit } }
        let alive = list.filter { !offItsRoad($0) }
        func mean(_ c: Candidate) -> Double { let x = c.time.suffix(4); return x.isEmpty ? .infinity : x.reduce(0, +) / Double(x.count) }
        var winner: Candidate?
        if alive.count == 1 {
            winner = alive[0]
        } else if alive.isEmpty {
            winner = list.min { mean($0) < mean($1) }        // off every road (a detour): the closest by its times
        } else if Set(alive.map(\.vehicle.line)).count == 1, alive.allSatisfy({ $0.time.count >= 3 }) {
            let scored = alive.sorted { mean($0) < mean($1) }
            let a = mean(scored[0]), b = mean(scored[1])
            if b - a > 500 && b > 2 * a {
                let id = scored[0].vehicle.tripId
                let n = candLead?.id == id ? candLead!.n + 1 : 1
                candLead = (id: id, n: n)
                if candLead!.n >= 2 { winner = scored[0] }
            } else {
                candLead = nil
            }
        }
        if winner == nil, let s = candSince, now.timeIntervalSince(s) > 12 * 60 {
            winner = alive.first { $0.vehicle.tripId == vehicle?.tripId } ?? alive.min { mean($0) < mean($1) }
        }
        cands = alive.isEmpty ? list : alive
        choosing = cands.map(\.vehicle)
        if let w = winner { await settle(w.vehicle) }
    }

    /// `resolveCandidates` with the matcher (`VehicleMatch.choose`): each one judged on your fixes (a timetable-only one
    /// by its road and your speed, not by its times). One that fails twice in a row is out ("not sure yet" isn't failing;
    /// the one it shows is never out this way, and while it's not sure yet, today's road check decides whether it
    /// fails). It switches only when the same other one has been a minute better (or the one it shows failed) in 3 looks
    /// in a row spanning 45 s, and never by the times of a timetable-only one: then it keeps the one it shows until their
    /// roads part. Only the one it shows left: it's sure. Still choosing after twelve minutes: it keeps the one it shows,
    /// or, when that one keeps failing, takes the best one.
    private func chooseByJudging(_ list: [Candidate], last: CLLocation, now: Date) async {
        let shown = vehicle?.tripId
        for c in list { RealPositionsStore.shared.learn(c.vehicle.tripId, trip: c.trip) }
        let plain: [VehicleTrack] = list.compactMap { c in
            c.trip.flatMap { VehicleTrack(tripId: c.vehicle.tripId, line: c.vehicle.line, isTrain: c.vehicle.isTrain,
                                          trip: $0.noCatchUp(asOf: c.fetched, isTrain: c.vehicle.isTrain)) }
        }
        // (each with its own fresh GPS fix, when the open data has one)
        let tracks = await RealPositionsStore.shared.forMatcher(plain, skip: feedsSkip)
        guard list.map(\.vehicle.tripId) == cands.map(\.vehicle.tripId), phase == .sleeping || phase == .awake else { return }
        BatteryLog.shared.check()
        let judgedAll = VehicleMatch.judgeAll(recentFixes, tracks, strictTimes: false)
        noteGPSRuns(judgedAll)                            // (0.39.1: how long each one's own GPS has fitted you)
        // 0.34: trains: the stopping pattern rules out the ones that call where you went through at speed, or run through
        // where you stood (never all of them)
        var out: Set<String> = list.allSatisfy({ $0.vehicle.isTrain }) ? trainPatternOut(list) : []
        if !out.isEmpty {
            let names = Dictionary(list.map { ($0.vehicle.tripId, $0.vehicle.line) }, uniquingKeysWith: { a, _ in a })
            FieldLog.shared.add(.match, "choose · stopping pattern · not " + out.sorted().map { FieldFormat.label($0, names) }.joined(separator: ", "))
        }
        if let s = shown, out.contains(s) {
            // the one it shows can't be it: the best of the others that fits now, at once (none fits: as before)
            let rest = list.filter { !out.contains($0.vehicle.tripId) }
            if let best = VehicleMatch.rank(judgedAll.filter { j in rest.contains { $0.vehicle.tripId == j.id } }, planned: nil).first?.id,
               let w = rest.first(where: { $0.vehicle.tripId == best }) {
                await settle(w.vehicle); return
            }
            out.remove(s)
        }
        let kept = list.filter { !out.contains($0.vehicle.tripId) }
        let judged = judgedAll.filter { j in kept.contains { $0.vehicle.tripId == j.id } }
        // the one it shows, by today's road check: your last fix from its road
        let mine = kept.first { $0.vehicle.tripId == shown }
        let road = mine?.trip.flatMap { $0.path.count >= 2 ? Self.metres(from: last.coordinate, to: $0.path) : nil }
        let away = VehicleMatch.offRoad(road, isTrain: mine?.vehicle.isTrain ?? false)
        let lines = Dictionary(kept.map { ($0.vehicle.tripId, $0.vehicle.line) }, uniquingKeysWith: { a, _ in a })
        // 0.38: the one that left the stop with you (`DepartMatch`), the bus stopping pattern (`BusStops`) and your usual
        // line (`UsualLine`, a tie-breaker)
        let keptIds: [String] = kept.map(\.vehicle.tripId)
        let keptTracks: [VehicleTrack] = tracks.filter { t in keptIds.contains(t.tripId) }
        let departed: String? = departPick(keptTracks, ids: keptIds, lines: lines, now: now)
        var nudge: [String: Double] = kept.allSatisfy({ !$0.vehicle.isTrain }) ? busPatternNudge(kept, lines: lines) : [:]
        if let u = usualChoice(kept, judged: judged, nudge: nudge, now: now) { nudge[u, default: 0] -= UsualLine.bonus }
        let choosingFor: TimeInterval = candSince.map { now.timeIntervalSince($0) } ?? 0
        let c = VehicleMatch.choose(keptIds, judged: judged, shown: shown, shownOffRoad: away, choosingFor: choosingFor,
                                    misses: &candMisses, state: &candSwitch, gps: &candGPS, now: now, nudge: nudge, departed: departed)
        var note = ""
        if away, VehicleMatch.verdict(judged.first(where: { $0.id == shown })?.result, offRoad: false) == .notSure { note += " · off its road" }
        switch c.why {
        case .onlyOneLeft?: note += " · the only one left"
        case .timedOut?: note += " · 12 minutes"
        case .byGPS?: note += " · by its GPS"
        case .split?: note += " · roads split"
        case .departed?: note += " · left the stop with you"
        case .farByGPS?: note += " · its own GPS far from you, the other one's fits"
        case .decided?, nil: break
        }
        FieldLog.shared.add(.match, FieldFormat.match("choose", judged, outcome: FieldFormat.outcome(c, shown: shown, lines: lines) + note,
                                                      planned: shown, count: judged.count))
        if c.why == .timedOut { candTimedOut = TimedOut(ids: Set(c.alive), at: now) }
        cands = kept.filter { c.alive.contains($0.vehicle.tripId) }
        choosing = cands.map(\.vehicle)
        // 0.34: two trains still tied that go different ways: ask once which one. 0.38: buses too ("305 or 306?"), a
        // minute after you left the stop (`AskSooner`; 3 minutes while your usual line breaks the tie)
        let sameKind: Bool = kept.allSatisfy({ $0.vehicle.isTrain }) || kept.allSatisfy({ !$0.vehicle.isTrain })
        if c.settle == nil, whichTrain.isEmpty, sameKind {
            let dest = Dictionary(kept.compactMap { x in x.trip.map { (x.vehicle.tripId, Fmt.place($0.headsign)) } }, uniquingKeysWith: { a, _ in a })
            let ago: TimeInterval? = candLeftAt.map { now.timeIntervalSince($0) }
            let movingFor: TimeInterval = min(ago ?? .infinity, choosingFor + VehicleMatch.minSpan)
            if AskSooner.due(alive: c.alive, movingFor: movingFor, asked: whichTrainAsked, tieBroken: usualHeld != nil),
               let a = kept.first(where: { $0.vehicle.tripId == c.alive[0] })?.vehicle,
               let b = kept.first(where: { $0.vehicle.tripId == c.alive[1] })?.vehicle,
               AskSooner.worthAsking(lines: (a.line, b.line), destinations: (dest[a.tripId] ?? "", dest[b.tripId] ?? "")) {
                FieldLog.shared.add(.match, "ask · still tied \(Int(movingFor.rounded())) s after leaving · "
                                    + FieldFormat.label(a.tripId, lines) + " or " + FieldFormat.label(b.tripId, lines))
                askWhichTrain(a, b, to: dest)
            }
        }
        guard let id = c.settle, let w = kept.first(where: { $0.vehicle.tripId == id })?.vehicle else { return }
        await settle(w, split: c.why == .split)
        // the one it shows keeps failing and every other one is out: a detour, or none of these; look again in a while
        if c.why == .onlyOneLeft, c.shownFailing { sameCheckAt = Date().addingTimeInterval(120) }
    }

    /// Sure now: the one it showed (just stop saying "checking"), or the other one (switch to it, and tell you).
    private func settle(_ w: Vehicle, split: Bool = false) async {
        cands = []; choosing = []; candLead = nil; candSince = nil; candSwitch = SwitchState(); candMisses = [:]; candGPS.restart()
        if !whichTrain.isEmpty {
            whichTrain = []; whichTrainTo = [:]
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.whichTrainId])
        }
        offRoad = 0; farLooks = 0; sameCheckAt = Date().addingTimeInterval(30)
        guard let old = vehicle, w.tripId != old.tripId else { pushActivity(force: true); return }
        let urgentAsk = isRiding || going      // on a ride: a pause after a 429 mustn't leave it without stops
        let stops = await Transit.$urgent.withValue(urgentAsk) { await Transit.tripStops(w.tripId) }
        guard vehicle == old else { return }
        await switchVehicle(from: old, to: w, stops: stops, split: split) // TC: D1
    }

    /// The one you're on, when it's not the one it thought: first the one planned for this leg and the others it was
    /// choosing between when you got on, then every one whose timetable follows you. It has to run on the road you're
    /// on, and be about where its times say (it may be running late).
    /// `others`: the ones that fit about as well as it, to keep choosing between (classic matching: none, and the first
    /// that fits is the one).
    private func findBusYoureOn(not v: Vehicle, at here: CLLocation, limit: Double) async -> (vehicle: Vehicle, stops: [TripStop], others: [Vehicle])? {
        if !MatchSettings.classic() { return await findByJudging(not: v) }
        let mode = leg?.mode
        var ids: [(id: String, line: String, train: Bool)] = []
        if let p = plannedRide(index) { ids.append((p.tripId, p.line, p.isTrain)) }
        ids += boardAlternatives.map { ($0.first.tripId, $0.first.line, $0.first.isTrain) }
        ids += await matchVehicles(mode: mode, excluding: [v.tripId]).map { ($0.vehicle.tripId, $0.vehicle.line, $0.vehicle.isTrain) }
        var tried: Set<String> = [v.tripId]
        for c in ids where tried.insert(c.id).inserted {
            if tried.count > 8 { break }
            if let mode, (mode == .train) != c.train { continue }
            guard let t = await Transit.liveTrip(c.id), t.path.count >= 2,
                  Self.metres(from: here.coordinate, to: t.path) < limit else { continue }
            let w = t.position(Date())
            guard !w.done else { continue }
            let at = t.coordinate(atMetres: w.metres)
            guard here.distance(from: CLLocation(latitude: at.latitude, longitude: at.longitude)) < (c.train ? 6000 : 3000) else { continue }
            let line = t.line.isEmpty ? c.line : (c.train ? Transit.trainLabel(t.line) : t.line)
            let urgentAsk = isRiding || going
            let stops = await Transit.$urgent.withValue(urgentAsk) { await Transit.tripStops(c.id) }
            return (Vehicle(tripId: c.id, line: line, isTrain: c.train), stops, [])
        }
        return nil
    }

    /// `findBusYoureOn` with the matcher: every candidate is judged on your fixes (a timetable-only one by its road and
    /// your speed, not by its times), and the best is the one only when it's clearly the best; else it and the ones
    /// close to it stay in the running. On a trip from Fastest trip, when your speed doesn't fit the one it has (or you
    /// don't move with it), the other kind counts too: a train where it planned a bus.
    private func findByJudging(not v: Vehicle) async -> (vehicle: Vehicle, stops: [TripStop], others: [Vehicle])? {
        let mode = leg?.mode
        var anyKind = false
        if route?.custom != nil, let road = roadOf, road.tripId == v.tripId,
           let plain = VehicleTrack(tripId: v.tripId, line: v.line, isTrain: v.isTrain, trip: road.trip.noCatchUp(asOf: road.at, isTrain: v.isTrain)),
           let mine = await RealPositionsStore.shared.forMatcher([plain], skip: feedsSkip).first,
           case .failure(let why)? = VehicleMatch.judgeAll(recentFixes, [mine], strictTimes: false).first?.result {
            anyKind = VehicleMatch.otherKindPossible(why)
        }
        var ids: [(id: String, line: String, train: Bool)] = []
        let planned = plannedRide(index)
        if let p = planned { ids.append((p.tripId, p.line, p.isTrain)) }
        ids += boardAlternatives.map { ($0.first.tripId, $0.first.line, $0.first.isTrain) }
        ids += await matchVehicles(mode: anyKind ? nil : mode, excluding: [v.tripId], place: "find nearby").map { ($0.vehicle.tripId, $0.vehicle.line, $0.vehicle.isTrain) }
        // each once (not the one it has), of this leg's kind unless it may be the other, at most 8
        var seen: Set<String> = [v.tripId]
        let picked = Array(ids.filter { c in
            guard seen.insert(c.id).inserted else { return false }
            return anyKind || (mode.map { ($0 == .train) == c.train } ?? true)
        }.prefix(8))
        let jobs: [@Sendable () async -> LiveTrip?] = picked.map { $0.id }.map { id in
            { @Sendable in await Transit.liveTrip(id) }
        }
        let trips = await Progressive.all(jobs)
        var tracks: [VehicleTrack] = []
        var found: [String: Vehicle] = [:]
        for (c, t) in zip(picked, trips) {
            guard let t else { continue }
            RealPositionsStore.shared.learn(c.id, trip: t)
            let line = t.line.isEmpty ? c.line : (c.train ? Transit.trainLabel(t.line) : t.line)
            guard let track = VehicleTrack(tripId: c.id, line: line, isTrain: c.train, trip: t.noCatchUp(asOf: Date(), isTrain: c.train)) else { continue }
            tracks.append(track)
            found[c.id] = Vehicle(tripId: c.id, line: line, isTrain: c.train)
        }
        // (each with its own fresh GPS fix, when the open data has one)
        tracks = await RealPositionsStore.shared.forMatcher(tracks, skip: feedsSkip)
        let judged = VehicleMatch.judgeAll(recentFixes, tracks, strictTimes: false)
        // 0.39.1: what their own GPS said here goes into the choice that follows (one that fitted a moment ago isn't
        // dropped as "the only one left", and wins when the one shown is far by its own GPS)
        VehicleMatch.noteGPSFits(judged, into: &candGPS.fitAt, now: Date())
        noteGPSRuns(judged)
        let ranked = VehicleMatch.rank(judged, planned: planned?.tripId)
        var state = SwitchState()
        let live = VehicleMatch.liveIds(judged)
        let d = VehicleMatch.decide(shown: nil, ranked: ranked, liveIds: live, state: &state, now: Date())
        // (what it finds is only chosen between: sameBusByJudging starts choosing with it, and switches only once sure)
        FieldLog.shared.add(.match, FieldFormat.match("find", judged, outcome: FieldFormat.outcome(d, lines: found.mapValues(\.line), choosing: true),
                                                      planned: planned?.tripId, count: judged.count))
        let chosen: [String]
        switch d {
        case .switchTo(let id): chosen = [id]
        case .undecided(let xs): chosen = xs
        case .keep, .none: return nil
        }
        guard let first = chosen.first, let x = found[first] else { return nil }
        let urgentAsk = isRiding || going
        let stops = await Transit.$urgent.withValue(urgentAsk) { await Transit.tripStops(first) }
        return (x, stops, chosen.dropFirst().compactMap { found[$0] })
    }

    /// Switch to the bus you're really on, and tell you.
    private func switchVehicle(from old: Vehicle, to v: Vehicle, stops: [TripStop], split: Bool = false) async {
        // (a pick by hand meanwhile holds: never switched away by itself)
        guard HandLock.autoSwitch(handLock, leg: index) else { return }
        routeVersion += 1                                 // (travel S1b)
        roadOf = nil
        // A trip from Fastest trip: the rest of it goes with this bus (the way it was choosing between, or planned again
        // from it), on any leg. Your own two routes follow the station it goes to by themselves.
        var replanned = false
        if let r = route, !r.isFixed, r.single == nil {
            if let alt = boardAlternatives.first(where: { $0.first.tripId == v.tripId }), let nr = RoutePlan.from(alt) {
                setRoute(nr, edit: "vehicleSwitch")
                replanned = true
            } else if let here = samples.last, let final = goingTo,
                      let ob = await LiveStore.onBoardTrips(here, to: final, tripId: v.tripId), let t = Self.reaching(ob.1, final),
                      let nr = RoutePlan.from(t) {
                setRoute(nr, edit: "vehicleSwitch")
                replanned = true
            }
        }
        // (travel S8a, SPEC 4.13, change-11) no new plan from this one: what the engine changed by itself for the one
        // before (stay on, a better stop) goes back to your plan, when this one still takes you to your planned stop
        if !replanned { revertAfterSwitch(to: v, stops: stops) }
        await vehicleFound(v, stops: stops) // TC: D1
        rideLog(FieldFormat.rideStart(how: "switch", vehicle: Self.logLabel(v), stopMetres: metresToLegStop, leg: index + 1, of: legs.count))
        cands = []; choosing = []
        // 0.39.1: on another line than planned, and sure of it: "You're on the 154 to Schijndel, not your 306" instead
        if await checkWrongBus(split: split) { return }
        let to = leg?.to.short ?? "your stop"
        // (travel S1b) the leg's one arrival (the frame's): none when it doesn't stop there
        sendTravel()
        let frame: TC.Frame = TravelHost.shared.frame
        let when = frame.ride?.arrival.map { " · there \(Fmt.hhmm(Date(timeIntervalSince1970: Double($0.at))))" } ?? ""
        if v.line == old.line {
            tellBus("It’s the other \(v.title)", "Two were close together\(legFrom.map { ": you’re on the one from \(Fmt.hhmm($0))" } ?? ""). Fixed its times: it wakes you for \(to)\(when).")
        } else {
            tellBus("You’re on the \(v.title), not the \(old.title)", "They looked the same when you got on. Fixed: it now wakes you for \(to)\(when).")
        }
    }

    /// Going away from where this leg should take you: what you're really on, found by the road you're on (it may be
    /// running well off its times, so where its times put it can be kilometres away), and the rest planned from it. The
    /// one it has is on this road going this way after all (a route that loops round): it carries on. Nothing found: it
    /// looks again after another stretch.
    private func wrongWay(_ loc: CLLocation) async {
        guard let final = goingTo, phase == .sleeping || phase == .awake else { return }
        let onRoad = await LiveStore.vehiclesByRoad(loc)
        if let v = vehicle, cands.isEmpty, onRoad.contains(where: { $0.tripId == v.tripId }) {
            legClosest = distance; awayLooked = false
            return
        }
        // (0.42.3) on the ride the next leg was planned with: you're on the next leg already (`RideGuards.plannedNextAmong`)
        let plannedNext: String? = plannedRide(index + 1)?.tripId
        if let id = RideGuards.plannedNextAmong(onRoad.map { $0.tripId }, plannedNext: plannedNext),
           let r = onRoad.first(where: { $0.tripId == id }) {
            boardedPlannedNext(Vehicle(tripId: r.tripId, line: r.line, isTrain: r.isTrain), why: "on its road") // TC: look S2b
            return
        }
        // Near a station a lot of lines share the first stretch of road (out of Den Bosch: the 154, 306, 3, 60, 156, 1).
        // The ones that also go where you're going come first (the 306 passes Veghel, the 154 doesn't); with more than one,
        // it keeps them all in the running until their roads part.
        let top = Array(onRoad.filter { $0.tripId != vehicle?.tripId }.prefix(6))
        let urgentAsk = isRiding || going
        let goes: Set<String> = await withTaskGroup(of: String?.self) { g in
            for r in top { g.addTask { await Transit.$urgent.withValue(urgentAsk) { await Self.reaches(r.tripId, final) } ? r.tripId : nil } }
            var out = Set<String>()
            for await id in g { if let id { out.insert(id) } }
            return out
        }
        let pool = top.filter { goes.contains($0.tripId) }.isEmpty ? Array(top.prefix(3)) : top.filter { goes.contains($0.tripId) }
        var ob: (LiveStore.OnBoard, [DoorTrip])?
        if let r = pool.first {
            ob = await LiveStore.onBoardTrips(loc, to: final, tripId: r.tripId, late: r.late, line: r.line, isTrain: r.isTrain)
        }
        if ob == nil { ob = await LiveStore.onBoardTrips(loc, to: final, wasMoving: true, history: { self.recentFixes }) }
        guard let ob, ob.0.vehicle.tripId != vehicle?.tripId, let t = ob.1.first, let nr = RoutePlan.from(t),
              phase == .sleeping || phase == .awake, HandLock.autoSwitch(handLock, leg: index) else {
            legClosest = distance; awayLooked = false
            return
        }
        let old = vehicle, v = ob.0.vehicle
        if RideGuards.plannedNextAmong([v.tripId], plannedNext: plannedRide(index + 1)?.tripId) != nil {
            // (0.42.3)
            boardedPlannedNext(v, why: "found on board") // TC: look S2b
            return
        }
        cands = []; choosing = []
        boardAlternatives = ob.1
        setRoute(nr, edit: "wrongWay")
        await vehicleFound(v) // TC: edit S7
        rideLog(FieldFormat.rideStart(how: "wrong way", vehicle: Self.logLabel(v), stopMetres: metresToLegStop, leg: index + 1, of: legs.count))
        let rest = pool.filter { $0.tripId != v.tripId }.prefix(2).map { Vehicle(tripId: $0.tripId, line: $0.line, isTrain: $0.isTrain) }
        if !rest.isEmpty { beginChoosing([v] + rest) }
        if await checkWrongBus() { pushActivity(force: true); return }        // (0.39.1)
        tellBus(old.map { "You’re on the \(v.title), not the \($0.title)" } ?? "You’re going another way than planned",
                "It was taking you the other way, so the rest is planned from the \(v.title): off at \(legs.first?.to.short ?? "the next stop"), \(final.short) at \(Fmt.hhmm(t.end)).")
        pushActivity(force: true)
    }

    /// 0.42.3: going away from this leg's stop on the ride the next leg was planned with: this leg ends (you got off it)
    /// and the next one starts on that ride, as at a change ("next leg"): its alarm armed, nothing to pick, the plan
    /// kept. (It was "wrong way": the rest planned again from it, a choice between it and another train on the same
    /// track, and a pick by hand of the same train.)
    /// (travel S2b, SPEC 4.6 rule 10) Found on it, it is a `nextLeg` look at the start gate: the next leg's planned ride
    /// by its position on your road (its live position: E2), its calls at the next leg's stop being the plan's; this leg
    /// ends and the next one starts only on the gate's `startRide` for it.
    private func boardedPlannedNext(_ v: Vehicle, why: String) {
        guard phase == .sleeping || phase == .awake, index + 1 < legs.count else { return }
        guard let p = plannedRide(index + 1), p.tripId == v.tripId else { return }
        var seenOn = Match(vehicle: v, meters: 0, score: 0, cost: 0)
        seenOn.live = true
        let look: TC.LookIn = rideLook(nextLeg: true, [seenOn], planned: p, plannedRow: false, calls: [v.tripId: .yes], ready: true,
                                       pick: v.tripId)
        let fx: [TC.Effect] = TravelHost.shared.send(.look(look))
        // (S2b fix) a start the gate holds for this look counts too
        guard let k = StartLook.startedRide(fx, look: look) else { return }
        guard k == v.tripId else {
            rideStarted(k, refused: "not the one the ride's look took")
            return
        }
        rideLog("arrive · already on the next leg's \(Self.logLabel(v)) (\(why)): this leg is done", once: "on-next|\(index)", every: 120)
        legDone(why: "on the next leg's ride")
        guard phase == .transfer else {
            rideStarted(k, refused: "this leg not done")
            return
        }
        nextLeg(vehicle: v, how: "next leg (its planned ride, \(why))") // TC: look S2b
        rideStarted(k, refused: nil)
    }

    /// Does this trip still get to `p` (within a kilometre and a half), from now on?
    nonisolated static func reaches(_ tripId: String, _ p: Place) async -> Bool {
        let stops = await Transit.tripStops(tripId)
        let target = CLLocation(latitude: p.coordinate.latitude, longitude: p.coordinate.longitude)
        let now = Date()
        return stops.contains { s in
            (s.arrival ?? .distantFuture) > now && target.distance(from: CLLocation(latitude: s.coordinate.latitude, longitude: s.coordinate.longitude)) < 1500
        }
    }

    private enum Replan { case done, failed, refused }

    /// You're on another bus or train than the one planned, and it doesn't go where this leg does: the rest of the trip
    /// is planned again from it (where to get off, and what then), and the ride follows it.
    /// Not when its next stop is where you are already (a bus standing at the bus station you're at, or pulling in):
    /// that would ring and say "You're at …" at once (`refused`). And not once you've picked one by hand meanwhile.
    private func replanOnto(_ v: Vehicle, stops: [TripStop]) async -> Replan {
        guard let here = samples.last, let final = goingTo else { return .failed }
        let atChange = phase == .transfer
        let urgentAsk = isRiding || going
        let ob = await Transit.$urgent.withValue(urgentAsk) { await LiveStore.onBoardTrips(here, to: final, tripId: v.tripId) }
        let still = atChange ? phase == .transfer : (phase == .sleeping || phase == .awake) && vehicle == nil
        guard !Task.isCancelled, !pickedByHand, still, let ob, let t = Self.reaching(ob.1, final), let nr = RoutePlan.from(t) else { return .failed }
        if refusesAtItsStop(nr, what: atChange ? "replan at a change onto" : "replan onto", vehicle: v) { return .refused }
        routeVersion += 1                                 // (travel S1b) only once the route is really replaced
        boardAlternatives = ob.1
        if atChange {
            // (0.39.1) the ride you meant for the next leg stays what it was planned with: (travel S7) the ride of your
            // own version (`meantRide`), the rebuild being an edit of the engine from the next leg on (U9), the legs
            // keeping their numbers (INV-31)
            itinEdit("replanOnto", by: TC.Itinerary.engine, at: legNo(index + 1), parts: itinParts(nr, from: 0))
            legBase += index + 1
            clearChoices()
            route = nr; legs = nr.legs(direction); index = 0
            // (improve A1) armed as `nextLeg` arms a leg: the leg before ended in `legDone` (`setBackup(0)`), so without
            // this the re-planned leg had no backup alarm and no ring by time before a German stop
            sound.startTrip()
            setBackup(backupMinutes)
            beginLeg(vehicle: v, stops: stops, how: "replan at a change")
        } else {
            setRoute(nr, edit: "replanOnto")
            await vehicleFound(v, stops: stops) // TC: edit S7
            rideLog(FieldFormat.rideStart(how: "replan on board", vehicle: Self.logLabel(v), stopMetres: metresToLegStop, leg: index + 1, of: legs.count))
        }
        // 0.39.1: on another line than planned, and sure of it: "You're on the 154 to Schijndel, not your 306" instead
        if await checkWrongBus() { pushActivity(force: true); return .done }
        tellBus("You’re on the \(v.title)", "Not the one it planned, so the rest is planned from this one: off at \(legs.first?.to.short ?? "the next stop"), \(final.short) at \(Fmt.hhmm(t.end)).")
        pushActivity(force: true)
        return .done
    }

    // MARK: the wrong bus (0.39.1)

    /// This look's fits by each vehicle's own GPS (and `kept`: the ride's own one kept by its GPS), for how long its GPS
    /// has been with you (`WrongBus.Run`).
    private func noteGPSRuns(_ judged: [Judgement], kept: String? = nil) {
        var ids: [String] = judged.filter { VehicleMatch.passedByGPS($0) }.map(\.id)
        if let k = kept { ids.append(k) }
        gpsRuns = WrongBus.note(gpsRuns, fitted: ids, now: Date())
    }

    /// Where a trip goes ("Schijndel"), from its own answer.
    private func headsign(_ tripId: String) async -> String {
        if let c = await Transit.cachedLiveTrip(tripId) { return Fmt.place(c.trip.headsign) }
        let urgentAsk = isRiding || going
        let t = await Transit.$urgent.withValue(urgentAsk) { await Transit.liveTrip(tripId) }
        return t.map { Fmt.place($0.headsign) } ?? ""
    }

    /// Sure you're on another line than the leg was planned with (or the same line somewhere else), one that doesn't
    /// take you where that leg went: say so once a trip, on the ride screen and as a notification, with the best way on
    /// from here (`WrongBus`). Sure: the roads parted (`split`), or its own GPS has been with you 75 s. Never for one you
    /// picked yourself. True: it told you now.
    @discardableResult
    private func checkWrongBus(split: Bool = false) async -> Bool {
        guard !demo, !wrongBusTold, let v = vehicle, let m = meantRide(index), m.tripId != v.tripId, !pickedByHand, handLock == nil,
              cands.isEmpty, phase == .sleeping || phase == .awake else { return false }
        let now = Date()
        guard WrongBus.sure(gpsRuns[v.tripId], split: split, now: now) else { return false }
        let urgentAsk = isRiding || going
        let stops: [TripStop] = await Transit.$urgent.withValue(urgentAsk) { await Transit.tripStops(v.tripId) }
        // (one that takes you where that leg went anyway is no wrong bus)
        if let dest = meantTo(index), !stops.isEmpty, goesAhead(stops, to: dest) { return false }
        let to: String = await headsign(v.tripId)
        let sameLine: Bool = WrongBus.norm(m.line) == WrongBus.norm(v.line)
        var plannedTo = ""
        if sameLine { plannedTo = await headsign(m.tripId) }
        guard WrongBus.differs(plannedLine: m.line, plannedTo: plannedTo, line: v.line, to: to) else { return false }
        guard !wrongBusTold, vehicle == v, !pickedByHand, handLock == nil else { return false }
        wrongBusTold = true
        let next: String? = stops.first(where: { ($0.arrival ?? .distantPast) > Date() }).map { Fmt.place($0.name) }
        let fix: String = await wrongBusFix(v, nextStop: next, stops: stops)
        let title: String = WrongBus.title(line: v.line, to: to, planned: m.line)
        wrongBus = WrongBus.Alert(title: title, body: fix, tripId: v.tripId)
        rideLog(WrongBus.logLine(label: Self.logLabel(v), to: to, planned: m.line, fix: fix) + (split ? " · roads split" : ""))
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = fix
        c.sound = .default
        c.interruptionLevel = .timeSensitive
        c.userInfo = ["kind": "info"]
        let id = WrongBus.id(tripStart: tripStart ?? now)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil)) { _ in }
        pushActivity(force: true)
        return true
    }

    /// The best way on from the wrong one, by the planner: the trip planned again from it already (Fastest trip: where
    /// it has you get off, and what then), else planned now from where you are. (travel S8a, change-23, SPEC 4.13) A way
    /// planned now is taken only when it starts on this vehicle and gets you off at one of its own calls still ahead
    /// (`TC.Itinerary.wrongBusFix`, as Android): never the planner's first way when that is another ride's plan.
    private func wrongBusFix(_ v: Vehicle, nextStop: String?, stops: [TripStop]) async -> String {
        if let pl = route?.planned, pl[safe: index]?.tripId == v.tripId, let l = leg {
            let stop: String = l.to.short
            guard let n = pl[safe: index + 1] else { return WrongBus.fix(getOff: stop, nextStop: nextStop == stop, then: nil, at: nil) }
            return WrongBus.fix(getOff: stop, nextStop: nextStop == stop, then: n.line, at: Fmt.hhmm(n.departure))
        }
        guard let here = samples.last, let final = goingTo else { return WrongBus.noFix }
        let ob = await Transit.$urgent.withValue(true) { await LiveStore.onBoardTrips(here, to: final, tripId: v.tripId) }
        let trips: [DoorTrip] = ob?.1 ?? []
        let ahead: [TripStop] = Self.callsAhead(stops, from: here.coordinate)
        let ways: [TC.Itinerary.Way] = trips.map { w in
            TC.Itinerary.Way(rides: w.rides.map { TC.Itinerary.Way.Ride(trip: $0.tripId, to: Self.callName($0, ahead)) })
        }
        guard let i = TC.Itinerary.wrongBusFix(vehicle: v.tripId, ways: ways, callsAhead: ahead.map { Fmt.place($0.name) }),
              i < trips.count else { return WrongBus.noFix }
        let t: DoorTrip = trips[i]
        let stop: String = Fmt.place(t.first.toStop)
        guard t.rides.count >= 2 else { return WrongBus.fix(getOff: stop, nextStop: nextStop == stop, then: nil, at: nil) }
        let n: Ride = t.rides[1]
        return WrongBus.fix(getOff: stop, nextStop: nextStop == stop, then: n.line, at: Fmt.hhmm(n.departure))
    }

    /// (travel S8a, change-23) A vehicle's calls from the one nearest `here` on.
    private static func callsAhead(_ stops: [TripStop], from here: CLLocationCoordinate2D) -> [TripStop] {
        let me = TC.Itinerary.Point(lat: here.latitude, lon: here.longitude)
        func d(_ s: TripStop) -> Double {
            TC.Itinerary.metres(TC.Itinerary.Point(lat: s.coordinate.latitude, lon: s.coordinate.longitude), me)
        }
        guard let near = stops.indices.min(by: { d(stops[$0]) < d(stops[$1]) }) else { return [] }
        return Array(stops[near...])
    }

    /// (travel S8a, change-23) The call a planned ride gets you off at, by name: the call within 150 m of its stop (as
    /// Android's), else its stop's own name.
    private static func callName(_ r: Ride, _ calls: [TripStop]) -> String {
        if let la = r.toLat, let lo = r.toLon {
            let p = TC.Itinerary.Point(lat: la, lon: lo)
            if let c = calls.first(where: { s in
                TC.Itinerary.metres(TC.Itinerary.Point(lat: s.coordinate.latitude, lon: s.coordinate.longitude), p) <= 150
            }) { return Fmt.place(c.name) }
        }
        return Fmt.place(r.toStop)
    }

    /// The ride screen's wrong-bus card, closed.
    func dismissWrongBus() { wrongBus = nil }

    /// The "not yours" card at the stop, closed.
    func dismissOtherAtStop() {
        if let a = otherAtStop { otherClosed.insert(a.tripId) }
        otherAtStop = nil
    }

    /// The one you wait for at leg `li`'s stop: the planned one at its live time, else (your own routes) the first of
    /// the leg's list, every line of it yours.
    private func yoursAtStop(leg li: Int, now: Date) -> OtherAtStop.Yours? {
        if let p = plannedRide(li) {
            let dep: Date = liveDeparture(of: p, leg: li).at
            return OtherAtStop.Yours(line: p.line, departure: dep, lines: [p.line])
        }
        let rides: [Ride] = upcoming.map(\.trip.first).filter { !$0.cancelled && !$0.isTrain && $0.departure > now.addingTimeInterval(-60) }
        guard let first = rides.min(by: { $0.departure < $1.departure }) else { return nil }
        return OtherAtStop.Yours(line: first.line, departure: first.departure, lines: Set(rides.map(\.line)))
    }

    /// 0.39.1: waiting at the stop you get on at (at a change, or before the first leg), another line's bus stands there
    /// before yours, by its own GPS (`OtherAtStop`): a card, and once a bus a notification. Quiet when you're not at the
    /// stop, or yours is more than 10 minutes off. The stop's whole board is asked once a minute meanwhile.
    private func checkOtherAtStop() {
        let li: Int = phase == .transfer ? index + 1 : index
        let waiting: Bool = phase == .transfer || (phase == .sleeping && vehicle == nil && handLock == nil)
        let now = Date()
        guard !demo, waiting, let l = legs[safe: li], l.mode == .bus, let f = lastFix, f.horizontalAccuracy >= 0,
              f.horizontalAccuracy < 100, now.timeIntervalSince(f.timestamp) < 60, let y = yoursAtStop(leg: li, now: now) else {
            if otherAtStop != nil { otherAtStop = nil }
            return
        }
        let stop = CLLocation(latitude: l.from.coordinate.latitude, longitude: l.from.coordinate.longitude)
        let toStop: Double = f.distance(from: stop)
        let wait: TimeInterval = y.departure.timeIntervalSince(now)
        guard toStop <= OtherAtStop.near, wait >= -60, wait <= OtherAtStop.within else {
            if otherAtStop != nil { otherAtStop = nil }
            return
        }
        if !feedsSkip { RealPositionsStore.shared.matcherLooks(trains: false) }     // (the buses' own positions, while it may matter)
        guard !otherLooking else { return }
        otherLooking = true
        let key: String = l.from.key
        let me = GeoPoint(f.coordinate)
        Task { [weak self] in
            guard let self else { return }
            defer { self.otherLooking = false }
            var list: [BoardDeparture] = self.otherBoard.flatMap { $0.key == key ? $0.list : nil } ?? []
            let stale: Bool = self.otherBoard.map { $0.key != key || Date().timeIntervalSince($0.at) >= 60 } ?? true
            if stale {
                let b = await Transit.board(stopIds: l.from.ids, from: Date().addingTimeInterval(-5 * 60), n: 30)
                if !b.isEmpty { list = b; self.otherBoard = (key: key, at: Date(), list: b) }
            }
            guard self.phase == .transfer || self.phase == .sleeping, self.legs[safe: li]?.from.key == key else { return }
            let at = Date()
            let seen: [OtherAtStop.Seen] = list.filter { !$0.cancelled && !$0.train }.map { (d: BoardDeparture) -> OtherAtStop.Seen in
                let g: GPSFix? = RealPositionsStore.shared.fix(for: d.tripId, now: at)
                let m: Double? = g.map { Geo.metres($0.point, me) }
                let age: TimeInterval? = g.map { at.timeIntervalSince($0.at) }
                return OtherAtStop.Seen(tripId: d.tripId, line: d.line, to: Fmt.place(d.headsign), departure: d.time, metres: m, fixAge: age)
            }
            guard let s = OtherAtStop.pick(seen, yours: y, youToStop: toStop, now: at) else {
                if self.otherAtStop != nil { self.otherAtStop = nil }
                return
            }
            let w = OtherAtStop.words(s, yours: y, now: at)
            let a = WrongBus.Alert(title: w.title, body: w.body, tripId: s.tripId)
            if self.otherClosed.contains(s.tripId) {                // (closed: stays closed)
                if self.otherAtStop != nil { self.otherAtStop = nil }
            } else if self.otherAtStop != a {
                self.otherAtStop = a
            }
            guard self.otherTold.insert(s.tripId).inserted else { return }
            let label = FieldFormat.label(s.tripId, [s.tripId: s.line])
            self.rideLog("other at stop · \(label) to \(s.to) by its own GPS \(Int((s.metres ?? 0).rounded())) m from you · not yours · your \(y.line) at \(Fmt.hhmm(y.departure))")
            let c = UNMutableNotificationContent()
            c.title = w.title
            c.body = w.body
            c.sound = .default
            c.userInfo = ["kind": "info"]
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: OtherAtStop.id(s.tripId), content: c, trigger: nil)) { _ in }
        }
    }

    // MARK: (travel S7, SPEC 4.13) the itinerary: every rebuild is one versioned edit

    /// One leg as an edit writes it: the leg (its stop) and the ride it is planned with.
    private struct ItinPart {
        let leg: Leg
        let ride: PlannedRide?
    }

    /// The legs of `nr` from its leg `k` on, with their rides.
    private func itinParts(_ nr: RoutePlan, from k: Int) -> [ItinPart] {
        let all: [Leg] = nr.legs(direction)
        guard k >= 0, k < all.count else { return [] }
        return (k..<all.count).map { j in ItinPart(leg: all[j], ride: nr.planned?[safe: j]) }
    }

    /// The absolute number (1-based) of the route's leg `k` (INV-31).
    private func legNo(_ k: Int) -> Int { legBase + k + 1 }

    /// (travel S7, U9) A rebuild as one edit of the itinerary (`TC.Itinerary`): `kind`, by you or by the engine, the
    /// legs from absolute leg `at` on (a take is the whole trip: the legs already done as the itinerary has them, then
    /// these). True: applied (with `offer`: offered). An automatic stay-on or better stop (`gate`) is refused when the
    /// RebuildGate doesn't pass, and its caller then makes none of its writes. Every other rebuild keeps its writes
    /// where and as they were (U9: the per-file counts unchanged): the core refuses those only on the host's own slip
    /// (a leg out of range), which it logs, and a rebuild main makes is never held back by it. A pretend ride (the demo)
    /// leaves the itinerary alone. `seed`: false only for the start's own edits (`itinStart`), which make the itinerary.
    @discardableResult
    private func itinEdit(_ kind: String, by: String, at: Int, parts: [ItinPart], dest: Place? = nil,
                          gate: TC.GateIn? = nil, offer: Bool = false, seed: Bool = true) -> Bool {
        guard !demo else { return true }
        if seed, kind != "take", !itinHoldsTrip() { seedItinerary() }
        // (travel S8a) the route before this edit, and whether it is your plan as the itinerary holds it (no engine leg)
        let before: RoutePlan? = route
        let wasYours: Bool = itinHoldsTrip()
            && (TravelHost.shared.frame.itinerary?.legs ?? []).allSatisfy { $0.by == TC.Itinerary.user }
        var written: [TC.EditLeg] = parts.map(Self.editLeg)
        var first: Int = at
        if kind == "take", at > 1 {
            let done: [TC.ItinLeg] = (TravelHost.shared.frame.itinerary?.legs ?? []).filter { $0.no < at }
            written = done.map { TC.EditLeg(ride: $0.ride, line: $0.line, to: $0.to) } + written
            first = 1
        }
        let e = TC.EditIn(t: Date().timeIntervalSince1970, kind: kind, by: by, at: first, legs: written, dest: dest?.key,
                          offer: offer, gate: gate)
        let fx: [TC.Effect] = TravelHost.shared.send(.edit(e))
        let made: Bool = fx.contains { x in
            switch x {
            case .edit: return !offer
            case .offer: return offer
            default: return false
            }
        }
        if made, !offer {
            noteRides(parts, mine: by == TC.Itinerary.user)
            noteAuto(kind, by: by, at: at, before: before, wasYours: wasYours)
        }
        return made
    }

    /// (travel S8a, SPEC 4.13) The automatic edits made for the vehicle you're on (Android's `TravelEdits.VEHICLE_BOUND`):
    /// a switch of the matcher to another vehicle takes them back to your plan.
    private static let vehicleBound: Set<String> = ["stayOn", "betterStop", "ownCallsReroute"]

    /// (travel S8a) After an applied edit: an automatic one for the vehicle you're on, on this leg, keeps your route as it
    /// was before it (only while that was your plan; a second one on the same leg keeps the first's); any other edit (yours,
    /// a switch, a replan, a revert, a way on after the last leg) drops it.
    private func noteAuto(_ kind: String, by: String, at: Int, before: RoutePlan?, wasYours: Bool) {
        if by == TC.Itinerary.engine, Self.vehicleBound.contains(kind), at == legNo(index) {
            if wasYours, let r = before {
                autoRoute = (start: tripStart, route: r, index: index, base: legBase, vehicle: vehicle?.tripId)
            }
            return
        }
        autoRoute = nil
    }

    /// (travel S8a, SPEC 4.13, change-11; Android `revertAfterSwitch`) The matcher switched to `v`, and the route is still
    /// the one an automatic edit made for the vehicle before on this leg: it goes back to your plan (the core's `revert`,
    /// written as a stay-on is, without its "stay on" line), only while the wake-up sleeps (never while it rings or you're
    /// awake for the stop) and only when `v`'s own timed calls still reach your planned stop ahead (else the route stays
    /// as it is: its own calls' checks look at it). True: put back.
    @discardableResult
    private func revertAfterSwitch(to v: Vehicle, stops: [TripStop]) -> Bool {
        guard !demo, let a = autoRoute, a.start == tripStart, a.index == index, a.base == legBase, a.vehicle != v.tripId,
              phase == .sleeping else { return false }
        let mine: [Leg] = a.route.legs(direction)
        guard index < mine.count else {
            autoRoute = nil
            return false
        }
        let to: Place = mine[index].to
        guard stops.contains(where: { $0.arrival != nil }), goesAhead(stops, to: to) else { return false }
        guard itinEdit("revert", by: TC.Itinerary.engine, at: 1, parts: []) else { return false }
        autoRoute = nil
        applyStayRoute(a.route, to: to, stay: false)
        homeLooked = nil
        rideLog("edit · back to your plan after the switch: off at \(to.short)")
        return true
    }

    /// One part as the edit writes it: the ride's trip id and line (none: empty) and the leg's stop.
    private static func editLeg(_ p: ItinPart) -> TC.EditLeg {
        TC.EditLeg(ride: p.ride?.tripId ?? "", line: p.ride?.line ?? "", to: p.leg.to.key)
    }

    /// (travel S7, SPEC 4.13, INV-30, match-5) The trip's first versions in the itinerary (`ItinStart.edits`): a start of
    /// yours is your take of the trip; a start by itself on the vehicle it found (`guessed`) is your take of the trip you
    /// planned (`yours`), or of the trip's stops with no ride of yours when nothing was planned, then the engine's switch
    /// onto the rides it started with. So `meantRide` is the ride you planned (or none), never the guess: the wrong-bus
    /// check and the usual line compare with it after the ride switches to the vehicle you're really on.
    private func itinStart(_ r: RoutePlan, guessed: Bool, yours: RoutePlan?) {
        let started: [ItinPart] = itinParts(r, from: 0)
        let planned: [ItinPart]? = yours.map { itinParts($0, from: 0) }
        let plan: [ItinStart.Edit] = ItinStart.edits(guessed: guessed, started: started.map(Self.editLeg),
                                                     yours: planned?.map(Self.editLeg))
        for e in plan {
            let parts: [ItinPart]
            switch e.legs {
            case .started: parts = started
            case .yours: parts = planned ?? started
            case .bare: parts = started.map { ItinPart(leg: $0.leg, ride: nil) }
            }
            itinEdit(e.kind, by: e.by, at: 1, parts: parts, dest: e.kind == "take" ? tripDest : nil, seed: false)
        }
    }

    /// The itinerary holds the trip as it is now: a leg for each leg done before this route and one for each of its
    /// legs, numbered on, with the ride each goes by now and its stop.
    private func itinHoldsTrip() -> Bool {
        let held: [TC.ItinLeg] = TravelHost.shared.frame.itinerary?.legs ?? []
        guard !held.isEmpty, held.count == legBase + legs.count else { return false }
        for (k, l) in legs.enumerated() {
            let h: TC.ItinLeg = held[legBase + k]
            if h.no != legNo(k) || h.to != l.to.key || h.ride != (plannedRide(k)?.tripId ?? "") { return false }
        }
        return true
    }

    /// (travel S7, SPEC 2.5) The itinerary doesn't hold the trip as it is (a trip started before this version, another
    /// trip docked meanwhile, a slip of the host): your trip as it is now is taken first, the legs done as the itinerary
    /// had them (else empty), so the numbers stay. Only a downgrade: what you meant becomes the trip as it is.
    private func seedItinerary() {
        guard let r = route else { return }
        let held: [TC.ItinLeg] = TravelHost.shared.frame.itinerary?.legs ?? []
        var written: [TC.EditLeg] = []
        for j in 0..<legBase {
            if let h = held.first(where: { $0.no == j + 1 }) {
                written.append(TC.EditLeg(ride: h.ride, line: h.line, to: h.to))
            } else {
                written.append(TC.EditLeg(ride: "", to: ""))
            }
        }
        var parts: [ItinPart] = itinParts(r, from: 0)
        for k in parts.indices { parts[k] = ItinPart(leg: parts[k].leg, ride: plannedRide(k)) }
        written += parts.map(Self.editLeg)
        rideLog("itinerary · it didn’t hold this trip: taken again as it is", once: "itin-seed|\(legBase)|\(legs.count)", every: 600)
        autoRoute = nil                                   // (travel S8a) the trip as it is is your plan now
        let fx: [TC.Effect] = TravelHost.shared.send(.edit(TC.EditIn(t: Date().timeIntervalSince1970, kind: "take",
                                                                     by: TC.Itinerary.user, legs: written, dest: tripDest?.key)))
        if fx.contains(where: { if case .edit = $0 { return true } else { return false } }) { noteRides(parts, mine: true) }
    }

    /// The rides an applied edit wrote, into `rideBook`: yours always, the engine's only when not seen yet.
    private func noteRides(_ parts: [ItinPart], mine: Bool) {
        for p in parts {
            guard let r = p.ride, !r.tripId.isEmpty, mine || rideBook[r.tripId] == nil else { continue }
            rideBook[r.tripId] = (ride: r, to: p.leg.to)
        }
    }

    /// (travel S7, INV-30, match-5, change-9) The ride you meant for the route's leg `k`: that leg's ride in the latest
    /// version you planned yourself (`TC.Itinerary.meant` on the frame), never the guess or the rebuild of the engine
    /// that took its place. The itinerary not holding the trip (a pretend ride, a slip): the plan's own ride, as before.
    private func meantRide(_ k: Int) -> PlannedRide? {
        let it: TC.ItinFrame? = TravelHost.shared.frame.itinerary
        guard !demo, itinHoldsTrip() else { return plannedRide(k) }
        guard let id = TC.Itinerary.meant(it, no: legNo(k)), !id.isEmpty else { return nil }
        if let b = rideBook[id] { return b.ride }
        return plannedRide(k).flatMap { $0.tripId == id ? $0 : nil }
    }

    /// …and where that leg of yours went.
    private func meantTo(_ k: Int) -> Place? {
        let it: TC.ItinFrame? = TravelHost.shared.frame.itinerary
        guard !demo, itinHoldsTrip() else { return legs[safe: k]?.to }
        guard let id = TC.Itinerary.meant(it, no: legNo(k)), !id.isEmpty else { return nil }
        if let b = rideBook[id] { return b.to }
        return plannedRide(k)?.tripId == id ? legs[safe: k]?.to : nil
    }

    /// (travel S7, INV-32) The vehicle you're on, as each snapshot knows it: its own GPS or live times start the clock
    /// (kept while it stays that vehicle and that sure), anything else stops it.
    private func noteConfirmed(_ tripId: String?, how: String?, now: Date) {
        guard let id = tripId, how == "gps" || how == "live" else {
            confirmedSince = nil
            return
        }
        if confirmedSince?.tripId != id { confirmedSince = (tripId: id, at: now) }
    }

    /// (travel S7, INV-32) What the RebuildGate is given now: how the vehicle you're on is known and for how long without
    /// a break, the leg's age, the metres and seconds to this leg's stop (the frame's arrival), the new trip end (nil:
    /// the same last ride, so the live end itself) and the live trip end (the trip frame's, else `arrival`).
    private func rebuildGate(newEnd: Date?, now: Date) -> TC.GateIn {
        var how: String?
        var confirmed: Double?
        if let v = vehicle, let l = leg {
            let h: String = travelHow(v, times: travelTimes(l), now: now)
            noteConfirmed(v.tripId, how: h, now: now)
            how = h
            if let c = confirmedSince, c.tripId == v.tripId { confirmed = now.timeIntervalSince(c.at) }
        }
        let f: TC.Frame = TravelHost.shared.frame
        let t: Double = now.timeIntervalSince1970
        let live: Double? = f.trip?.end.map { Double($0.at) } ?? arrival?.timeIntervalSince1970
        let stopAt: Double? = f.ride?.arrival.map { Double($0.at) } ?? legTo?.timeIntervalSince1970
        let end: Double = newEnd?.timeIntervalSince1970 ?? live ?? t
        // (travel S8a, S7 parity) the leg's age from when you got on the vehicle you're on, as Android's
        let age: Double = ItinGate.legAge(now: t, legStart: legStart.timeIntervalSince1970, vehicle: vehicle?.tripId,
                                          found: foundSince?.tripId, foundAt: foundSince?.at.timeIntervalSince1970 ?? 0)
        return TC.GateIn(how: how, confirmedS: confirmed, legAgeS: age, toStopM: distance,
                         toStopS: stopAt.map { $0 - t }, newEnd: end, liveEnd: live)
    }

    /// (travel S7, INV-32) A better stop offered (or the way on from its own calls, off the plan) as the engine's edit
    /// offer: this leg on to `stop` on the vehicle you're on, then the plan from there. A better stop goes through the
    /// RebuildGate; the way on off the plan is not gated (nothing better can be had). True: offered.
    private func offerEdit(stop: Place, trip t: DoorTrip, offPlan: Bool) -> Bool {
        guard let l = leg, let from = RoutePlan.from(t) else { return false }
        var mine: PlannedRide? = plannedRide(index)
        if let v = vehicle, mine?.tripId != v.tripId {
            mine = PlannedRide(tripId: v.tripId, line: v.line, isTrain: v.isTrain, departure: legFrom ?? tripStart ?? Date())
        }
        let parts: [ItinPart] = [ItinPart(leg: Leg(mode: l.mode, from: l.from, to: stop), ride: mine)] + itinParts(from, from: 0)
        let gate: TC.GateIn? = offPlan ? nil : rebuildGate(newEnd: t.last.arrival, now: Date())
        return itinEdit(offPlan ? "ownCallsReroute" : "betterStop", by: TC.Itinerary.engine, at: legNo(index), parts: parts,
                        gate: gate, offer: true)
    }

    /// (travel S7, INV-29, change-13) A route rebuilt from the vehicle: what the old version offered goes with it (the
    /// better stop and its word, the stay-on line, the next leg's other rides of the old route).
    private func dropOldVersion() {
        if betterOffer != nil { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["betterstop"]) }
        betterOffer = nil; stayOnTo = nil; nextOptions = []
    }

    /// The rest of the trip, changed under way (still on its first leg).
    /// (travel S7, SPEC 4.13) An edit of the itinerary (`kind`, by the engine unless said) from this leg on (U9): the
    /// legs done keep their numbers (INV-31), and what the old version offered goes with it (INV-29).
    private func setRoute(_ nr: RoutePlan, edit kind: String, by: String = TC.Itinerary.engine) {
        routeVersion += 1                                 // (travel S1b)
        itinEdit(kind, by: by, at: legNo(index), parts: itinParts(nr, from: 0))
        legBase += index
        clearChoices()
        dropOldVersion()
        route = nr
        legs = nr.legs(direction)
        index = 0
        distance = nil; arrival = nil; next = nil; legArrival = nil; legFrom = nil; legTo = nil
        maxDistance = legSpan
        legClosest = nil; awayLooked = false; legStartMetres = nil; heldPick = nil; heldFromPlan = false
        missHold = MissCall.Hold()
        if phase == .awake { phase = .sleeping; quietLeg = false }
        Task { await loadUpcoming(force: true) }
        keepFinalLeg()                                    // (0.54.28) a rebuilt trip still ends where it was going
    }

    // MARK: (0.54.28) where the trip goes

    /// Where the trip goes: the place it was started for (Fastest trip's destination, Home or School), else its last stop
    /// then. A trip rebuilt on the way (another bus, its own calls) is planned to here, and one that stops short of it
    /// gets the way on from its last stop (`keepFinalLeg`).
    private(set) var tripDest: Place?
    /// The rebuilds' target: where the trip goes, else its last stop now.
    private var goingTo: Place? { tripDest ?? legs.last?.to }
    private var finalLooked: String?

    private static func destOf(_ r: RoutePlan, _ dir: Direction) -> Place? {
        if r.isFixed { return dir == .home ? Place.home : Place.school }
        return r.custom?.last?.to ?? r.single?.to
    }

    /// Of the ways planned on, the soonest there that gets you where you're going (`OwnCalls.reaches`), else the first.
    private static func reaching(_ ways: [DoorTrip], _ dest: Place) -> DoorTrip? {
        let to = GeoPoint(dest.coordinate)
        let ok: [DoorTrip] = ways.filter { w in
            guard let a = w.last.toLat, let o = w.last.toLon else { return false }
            return OwnCalls.reaches(last: GeoPoint(lat: a, lon: o), dest: to)
        }
        return ok.min(by: { $0.last.arrival < $1.last.arrival }) ?? ways.first
    }

    /// (0.54.28) A trip ends where it was going: field, 9 December 17:40, a trip rebuilt on a bus you weren't on ended at
    /// 's-Hertogenbosch, without the 306 to Veghel. Its last stop more than `OwnCalls.reachNear` from there: the way on
    /// from that stop, at its time there, is added (once for that stop, one planner question per destination stop).
    private func keepFinalLeg() {
        guard !demo, let r = route, let custom = r.custom, let planned = r.planned, custom.count == planned.count,
              let last = custom.last, let d = tripDest,
              !OwnCalls.reaches(last: GeoPoint(last.to.coordinate), dest: GeoPoint(d.coordinate)) else { return }
        let key: String = "\(tripStart?.timeIntervalSince1970 ?? 0)|\(last.to.key)"
        guard finalLooked != key else { return }
        finalLooked = key
        let at: Date = max(Date(), planned.last?.arrival ?? Date()).addingTimeInterval(BetterStop.changeRoom)
        let from: String = "\(last.to.coordinate.latitude),\(last.to.coordinate.longitude)"
        let ids: [String] = PlanMemo.unique(d.ids)
        let km: Double = (Geo.metres(GeoPoint(last.to.coordinate), GeoPoint(d.coordinate)) / 100).rounded() / 10
        rideLog("final leg · the trip ends at \(last.to.short), \(km) km from \(d.short): the way on from there")
        let start: Date? = tripStart
        Task { [weak self] in
            var found: [DoorTrip] = []
            for b in ids { found += await Transit.plan(from: from, to: b, modes: nil, at: at, count: 3, maxTransfers: 2) }
            guard let self, self.tripStart == start, let now = self.route, now.custom?.last?.to == last.to else { return }
            let ok: [DoorTrip] = found.filter { $0.first.departure >= at.addingTimeInterval(-60) && RoutePlan.from($0) != nil }
            // (only one that gets you a good deal nearer: a walk from a stop a little further away stays a walk)
            let was: Double = Geo.metres(GeoPoint(last.to.coordinate), GeoPoint(d.coordinate))
            guard let t = ok.min(by: { $0.last.arrival < $1.last.arrival }), let more = RoutePlan.from(t), let ml = more.custom,
                  let mp = more.planned, let c0 = now.custom, let p0 = now.planned, c0.count == p0.count, let end = ml.last,
                  Geo.metres(GeoPoint(end.to.coordinate), GeoPoint(d.coordinate)) + 1000 < was else {
                self.rideLog("final leg · no way on from \(last.to.short) found")
                return
            }
            let nr = RoutePlan(id: now.id, name: "To \(end.to.short)", station: end.to, custom: c0 + ml, planned: p0 + mp, plannedEnd: more.plannedEnd)
            // (travel S7, U9) the way on from the last stop is the engine's edit after the last leg
            self.itinEdit("ownCallsReroute", by: TC.Itinerary.engine, at: self.legNo(c0.count), parts: self.itinParts(nr, from: c0.count))
            self.route = nr
            self.legs = nr.legs(self.direction)
            let words: String = t.rides.map { "\($0.isTrain ? Transit.trainLabel($0.line) : $0.line) \(Fmt.hhmm($0.departure))" }.joined(separator: ", ")
            self.rideLog("final leg · added \(words) → \(end.to.short) \(Fmt.hhmm(t.last.arrival))")
            self.saveRidesAhead()
            self.updateChangeGuide()
            self.pushActivity(force: true)
            self.refreshEta(force: true)
        }
    }

    private func tellBus(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        c.userInfo = ["kind": "info"]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: NoticeExpiry.sameBusId, content: c, trigger: nil)) { _ in }
    }

    /// How far a point is from a road (a line through points), in metres.
    nonisolated static func metres(from c: CLLocationCoordinate2D, to path: [CLLocationCoordinate2D]) -> Double {
        guard path.count >= 2 else { return .greatestFiniteMagnitude }
        let kx = cos(c.latitude * .pi / 180) * 111_320, ky = 110_540.0
        var best = Double.greatestFiniteMagnitude
        for i in 1..<path.count {
            let ax = (path[i - 1].longitude - c.longitude) * kx, ay = (path[i - 1].latitude - c.latitude) * ky
            let bx = (path[i].longitude - c.longitude) * kx, by = (path[i].latitude - c.latitude) * ky
            let dx = bx - ax, dy = by - ay, l2 = dx * dx + dy * dy
            let f = l2 > 0 ? max(0, min(1, -(ax * dx + ay * dy) / l2)) : 0
            let px = ax + f * dx, py = ay + f * dy
            best = min(best, px * px + py * py)
        }
        return best.squareRoot()
    }

    /// Every minute while riding: the vehicle's live times (delays, next stop).
    private func refreshVehicle() async {
        guard let v = vehicle, !demo else { return }
        let stops = await Transit.tripStops(v.tripId, maxAge: rideTripEvery)
        guard vehicle == v else { return }
        guard !stops.isEmpty else {
            // (0.39) no answer (a tunnel, bad 5G): on from the copy saved when the trip started
            noteNoAnswer()
            useSaved(v)
            return
        }
        noteAnswer()
        // (0.42.9) a new answer of its stops: does it go on past the change after all (the first answer may have been
        // none, or a copy saved without the stops further on)
        noteHeadsign(v, stops: stops)
        let num: String = await Transit.cachedLiveTrip(v.tripId)?.trip.num ?? ""
        guard vehicle == v else { return }
        stayOnIfItGoes(stops, num: num)
        applyStops(stops, owner: v.tripId)
        lookForBetterStop(stops)                          // (0.42.9) a later stop of it may be the faster way
        // (the same answer, as it was asked: no request of its own)
        if let c = await Transit.cachedLiveTrip(v.tripId), vehicle == v {
            noteWakeTrip(c.trip, at: c.at)
            noteRideDetails(c.trip)
            RideCacheStore.shared.save(c.trip, tripId: v.tripId, at: c.at, trip: tripStart)
        }
        askTripUpdate()                                   // (0.54.25) no live time from Transitous: OVapi's
        reconcileEta()
        updateChangeGuide()
        pushActivity(force: false)
    }

    /// (0.52.5) All of its stops, as the trip's answer had them (before they're cut to yours): a tapped stop or Undo
    /// cuts them again at once.
    @Published private(set) var vehicleAllStops: [TripStop] = []        // (0.54.28: read by the ride screen)

    /// `owner`: the trip these stops were asked for (travel S1b), never simply the vehicle at the time they arrive: a
    /// switch or another pick during the wait for them must not put the first one's calls under the second one's name
    /// (the core then leaves them out as another trip's). A re-cut of the same list keeps its owner.
    private func applyStops(_ stops: [TripStop], owner: String?) {
        defer { sendTravel() }                            // (travel S1b) the ride's frame follows its calls
        vehicleAllStops = stops
        vehicleStopsOwner = owner                         // (travel S1b)
        updateOwnCalls(stops)                             // (0.54.28) it doesn't stop at this leg's stop: said
        guard let leg else { return }
        let calls: [RideStops.Call] = stops.map { RideStops.Call(name: $0.name, point: GeoPoint($0.coordinate), arrival: $0.arrival?.timeIntervalSince1970) }
        guard let cut = RideStops.legCut(calls, from: GeoPoint(leg.from.coordinate), to: GeoPoint(leg.to.coordinate),
                                         now: Date().timeIntervalSince1970) else { vehicleStops = stops; return }
        // Only the stops from where you got on up to yours. (night fix, ride-1) Also once your stop's time has passed
        // (a late bus without live times): it was the whole trip then, stops after yours listed as still to come.
        vehicleStops = Array(stops[cut.start...cut.end])
        // (its times only while your stop's is still to come: an old timetable time isn't when you're there)
        guard cut.fresh, let arr = stops[cut.end].arrival else { return }
        legArrival = arr
        legTo = arr
        if cut.boarded, let dep = stops[cut.start].arrival { legFrom = dep }
        reconcileEta()                                    // (0.54.21) a new prediction against the distance left
        checkTightChange()
    }

    /// On a slow bus (C-rank: much slower than the fastest seen on its stretch) with a change ahead: once the room left
    /// for the next one drops under the 6 minutes a change after such a bus needs, it tells you, once for this leg, so
    /// you're at the doors and go straight across; with no room left at all, that you'll likely miss it and when the
    /// next one leaves. (Only a notification: the alarm is as it was.)
    /// (travel S3a, change-12, ride-4) By the frame's change: the next ride's own departure (`frame.change.ride.dep`,
    /// INV-13) and the walk at the change; not run when the change isn't shown (a vehicle that doesn't call at
    /// your stop). (S3a review) For a ride the frame calls missed: never "tight" for it, but still "You'll likely miss",
    /// without its time and naming the first ride offered instead (`SlowBusPush`).
    private func checkTightChange() {
        guard !demo, phase == .sleeping || phase == .awake, let v = vehicle, !v.isTrain, let r = route, index + 1 < legs.count,
              let arr = shownArrival, let c = frameChange, c.showChange, c.call != TC.Change.cancelled, c.call != TC.Change.made,
              let d = c.ride.dep else { return }
        let key = "\(r.id)|\(index)"
        guard tightTold != key else { return }
        let dep = Date(timeIntervalSince1970: Double(d.at))
        // the walk itself, as before S3a (the frame's walkS is the time you need, learned change time included)
        let walk: Double = Double(changeWalkMin(key: c.ride.key))
        let room = dep.timeIntervalSince(arr) / 60 - walk
        guard let g = rideGrade(v), ChangeRoom.warnOnRide(grade: g, roomMinutes: room) else { return }
        func what(_ train: Bool, _ line: String, _ name: String) -> String { train ? (line == "IC" ? "Intercity" : name.isEmpty ? line : name) : "bus \(line)" }
        // (0.42.3) the next one named only when it isn't this line again: the first ride the core offers instead of a
        // missed one; else the next one refreshEta found that you can make, if it's a later one
        var later: String = ""
        if TC.Change.offers(c.call) {
            if let i = c.instead.first, !(i.line == v.line && (i.kind == .train) == v.isTrain) {
                later = " The next \(i.name) leaves \(Fmt.hhmm(Date(timeIntervalSince1970: Double(i.dep.at))))."
            }
        } else if let n = next {
            let again: Bool = n.tripId == v.tripId || (n.line == v.line && n.isTrain == v.isTrain)
            if n.departure > dep && !again { later = " The next \(what(n.isTrain, n.line, n.name)) leaves \(Fmt.hhmm(n.departure))." }
        }
        // (0.42.3) "likely miss" only more than a minute short with fresh data of this bus (`MissCall`)
        guard let w = SlowBusPush.words(missed: c.missed, room: room, fresh: feedingFresh(now: Date()), then: c.ride.name,
                                        at: leg?.to.short ?? "your stop", depText: Fmt.hhmm(dep), vehicle: v.title, grade: g,
                                        later: later) else { return }
        tightTold = key
        rideLog(FieldFormat.rideTight(Self.logLabel(v), grade: g, minutes: room))
        tellBus(w.title, w.body)
    }

    /// The speed rank of the bus you're on, only read: its ride as planned (the stretch the planner ranks), with its own
    /// times on this leg once it's known. Not in the list it was chosen from (a ride that started by itself): by its
    /// own timetable, its live minutes on this leg against the timetable's (`ChangeRoom.ownTimetableGrade`).
    private func rideGrade(_ v: Vehicle) -> String? {
        let rides = upcoming.map(\.trip.first) + boardAlternatives.flatMap(\.rides)
        if let r = rides.first(where: { $0.tripId == v.tripId }) {
            let dep = legFrom ?? r.departure, arr = legTo ?? r.arrival
            return Ratings.shared.peekGrade(key: "\(r.fromId)>\(r.toStop)", minutes: arr.timeIntervalSince(dep) / 60,
                                            scheduled: r.scheduledArrival.timeIntervalSince(r.scheduledDeparture) / 60, cancelled: r.cancelled)
        }
        // its own stop times (its road, as the same-bus check last had it)
        guard let l = leg, let road = roadOf, road.tripId == v.tripId, let from = legFrom, let to = legTo else { return nil }
        func nearest(_ p: Place) -> LiveTrip.Stop? {
            let c = CLLocation(latitude: p.coordinate.latitude, longitude: p.coordinate.longitude)
            func d(_ s: LiveTrip.Stop) -> Double { c.distance(from: CLLocation(latitude: s.coordinate.latitude, longitude: s.coordinate.longitude)) }
            return road.trip.stops.min { d($0) < d($1) }.flatMap { d($0) < 1500 ? $0 : nil }
        }
        guard let a = nearest(l.from)?.scheduled, let b = nearest(l.to)?.scheduled, b > a else { return nil }
        return ChangeRoom.ownTimetableGrade(liveMinutes: to.timeIntervalSince(from) / 60, scheduledMinutes: b.timeIntervalSince(a) / 60)
    }

    /// The speed rank of the bus you're on, for the ride screen's change ahead (read only: nothing is remembered).
    var rideGradeNow: String? { vehicle.flatMap { $0.isTrain ? nil : rideGrade($0) } }

    /// The next stop the bus or train reaches, and when. (travel S4) Only the snapshot's legacy input (rule 9, before
    /// the frame has rows): no screen reads it; "Next:" is the frame's (`frame.ride.nextStop`, from its rows).
    var nextStop: TripStop? { vehicleStops.first { ($0.arrival ?? .distantPast) > Date() } }

    // MARK: what leaves next

    /// The next buses or trains for the leg you're about to take (before you're on board, and at a transfer).
    /// On the first leg it lists both routes: towards BUas via Den Bosch or Eindhoven, or home the same way.
    func loadUpcoming(force: Bool = false) async {
        var target: (from: Place, to: [Place], mode: Mode)?
        if phase == .transfer, let n = legs[safe: index + 1] { target = (n.from, [n.to], n.mode) }
        else if (phase == .sleeping || phase == .awake) && vehicle == nil, let l = leg {
            let both = index == 0 && route?.isFixed == true && !RoutePlan.all.isEmpty
            target = (l.from, both ? RoutePlan.all.map { $0.legs(direction)[0].to } : [l.to], l.mode)
        }
        guard let t = target else { return }
        if phase == .transfer && t.mode == .bus { Task { await self.loadChoices(force: force) } }    // (0.46.1)
        let k = "\(t.from.key)>\(t.to.map(\.key).joined(separator: ","))>\(t.mode.rawValue)>\(index)"
        if k != upcomingKey {
            upcomingKey = k; upcomingAt = nil; upcomingError = nil
            // This leg's last answer at once, minus what has left, "as of" until the live one is in; nothing saved: none.
            let now = Date()
            var s = SnapshotStore.shared.load(SavedUpcoming.self, key: "upcoming|\(k)", now: now)
            if let v = s?.value, let la = v.lat, let lo = v.lon,
               !Snapshots.closeEnough(saved: (lat: la, lon: lo), here: (lat: t.from.coordinate.latitude, lon: t.from.coordinate.longitude), metres: 300) { s = nil }
            upcoming = Snapshots.upcoming(s?.value.upcoming ?? [], now: now) { $0.trip.rides.first?.departure ?? .distantPast }
            upcomingBoard = Snapshots.upcoming(s?.value.board ?? [], now: now) { $0.cancelled ? $0.scheduled : $0.time }
            upcomingAsOf = upcoming.isEmpty && upcomingBoard.isEmpty ? nil : s?.at
        }
        // (at a change, standing, with the next one more than 10 minutes off: every 3 minutes, 0.20.7)
        var gap: TimeInterval = 60
        if phase == .transfer {
            let next = changeListed().map(\.departure).filter { $0 > Date() }.min()
            gap = ChangePace.gap(standingFor: transferAnchor.map { Date().timeIntervalSince($0.since) }, nextIn: next.map { $0.timeIntervalSinceNow })
        }
        guard !upcomingBusy, force || upcomingAt.map({ Date().timeIntervalSince($0) >= gap }) ?? true else { return }
        upcomingBusy = true
        defer { upcomingBusy = false }
        let asked = Date()          // (what comes in is at least this new: it's saved as of then)
        let rail = t.mode == .train
        let from = t.from.key == "veghel" ? StopsStore.shared.homePlace : t.from
        // For buses also the stop's own board (asked first, so it runs beside the plans): it shows cancelled buses
        // (the planner leaves them out) and the ones that left.
        async let boardAsk: [BoardDeparture] = rail ? [] : Transit.board(stopIds: from.ids, from: Date().addingTimeInterval(-30 * 60), n: 40)
        // (0.42.12) behind the screen at a change: 5 ways from just before you got there, not 10 from half an hour back
        let ask = phase == .transfer ? RideNet.changeList(inFront: UIApplication.shared.applicationState == .active, arrived: changeSince, now: Date())
                                     : (from: Date().addingTimeInterval(-30 * 60), count: 10)
        let planJobs: [@Sendable () async -> [DoorTrip]] = t.to.map { dest in
            { @Sendable in
                await Transit.plan(from: from, to: dest, modes: rail ? "RAIL" : "BUS", at: ask.from, count: ask.count, maxTransfers: rail ? 1 : 0)
            }
        }
        let planned = await Progressive.all(planJobs)
        var all: [PanelTrip] = []
        for (dest, l) in zip(t.to, planned) {
            Ratings.shared.learn(from, dest, l)
            all += l.map { PanelTrip(trip: $0, from: from, to: dest) }
        }
        var keptSavedBoard = false
        if !rail {
            let names = t.to.map(\.short) + t.to.map(\.name)
            let ids = Set(all.map { $0.trip.first.tripId })
            let b = await boardAsk
            guard k == upcomingKey else { return }
            if b.isEmpty && upcomingAsOf != nil {
                // The board didn't come: the saved one stays, minus what has left, still "as of".
                upcomingBoard = Snapshots.upcoming(upcomingBoard, now: Date()) { $0.cancelled ? $0.scheduled : $0.time }
                keptSavedBoard = !upcomingBoard.isEmpty
            } else {
                upcomingBoard = b.filter { d in ids.contains(d.tripId) || names.contains { !$0.isEmpty && d.headsign.localizedCaseInsensitiveContains($0) } }
            }
        } else {
            guard k == upcomingKey else { return }       // (a late round for another leg leaves its lists alone)
            upcomingBoard = []
        }
        upcomingAt = Date()
        guard !all.isEmpty else {
            if upcomingAsOf != nil {
                // Nothing live yet: the saved list stays, minus what has left; once nothing of it is left, it's gone.
                upcoming = Snapshots.upcoming(upcoming, now: Date()) { $0.trip.rides.first?.departure ?? .distantPast }
                if upcoming.isEmpty && upcomingBoard.isEmpty { upcomingAsOf = nil }
            }
            if upcoming.isEmpty { upcomingError = "Couldn’t load the next \(rail ? "trains" : "buses") just now. It tries again in a minute." }
            return
        }
        // The same bus can come up from both Veghel stops: keep it once, with the least walking.
        var seen = Set<String>()
        let once = all.sorted { $0.trip.first.walkBefore < $1.trip.first.walkBefore }.filter { seen.insert($0.trip.first.tripId).inserted }
        // Hide an option when one that leaves later still gets you there as early.
        let kept = once.filter { o in !once.contains { q in q.id != o.id && q.to == o.to && q.trip.first.departure > o.trip.first.departure && q.trip.last.arrival <= o.trip.last.arrival } }
        upcoming = kept.sorted { $0.trip.first.departure < $1.trip.first.departure }
        upcomingError = nil
        // A saved board that stayed (its own answer didn't come) goes with the rest of the saved answer: all that shows is live.
        if keptSavedBoard { upcomingBoard = [] }
        upcomingAsOf = nil
        noteChangeList(listFrom: ask.from)                // (at a change: what the hour’s end counts from; 0.42.12: as asked)
        let fromHere = t.from.key == "here"        // (a leg from where you were: saved with where that was)
        SnapshotStore.shared.save(SavedUpcoming(upcoming: upcoming, board: upcomingBoard,
                                                lat: fromHere ? t.from.coordinate.latitude : nil, lon: fromHere ? t.from.coordinate.longitude : nil),
                                  key: "upcoming|\(k)", at: asked)
        if rail {
            let rows = upcoming.map { ($0.trip, $0.from, $0.to) }
            Task { await NSStore.shared.enrich(rows) }     // the trains show first; NS fills in after
        }
    }

    // MARK: the change list from every stop letter (0.46.1)

    /// At a change onto a bus: the station's own board with each bus's next stops, every one that gets to the next
    /// leg's stop, earliest there first, with the walk to its stop letter (`ChangeChoices`); and a quiet "Faster:" when
    /// one gets there clearly sooner than the planned one. At most every 2 minutes; nothing changes by itself.
    func loadChoices(force: Bool = false) async {
        guard !demo, phase == .transfer, let n = legs[safe: index + 1], n.mode == .bus else {
            if !changeChoices.isEmpty || changeFaster != nil { changeChoices = []; changeFaster = nil }
            return
        }
        let k = "\(index)|\(n.from.key)>\(n.to.key)"
        if k != choicesKey { choicesKey = k; choicesAt = nil; changeChoices = []; changeFaster = nil }
        // (a board with every bus's next stops is big: every 2 minutes in front, every 5 behind the screen)
        let gap: TimeInterval = UIApplication.shared.applicationState == .active ? 120 : 300
        guard !choicesBusy, Net.online, force || choicesAt.map({ Date().timeIntervalSince($0) >= gap }) ?? true else { return }
        // a stop of the station's bus stops (one stop's board is the whole station's): the planned one's, else any listed
        let ids: [String?] = [legPick?.ride.fromId, next?.fromId, upcoming.first?.trip.first.fromId] + n.from.ids.map { Optional($0) }
        guard let sid = ids.compactMap({ $0 }).first(where: { !$0.isEmpty && !$0.contains(",") }) else { return }
        choicesBusy = true
        defer { choicesBusy = false }
        let asked = Date()
        let got: [ChangeChoices.Option] = await Transit.reachBoard(stopId: sid, from: asked.addingTimeInterval(-120), n: 20,
                                                                   toIds: n.to.ids, to: GeoPoint(n.to.coordinate))
        guard k == choicesKey, phase == .transfer else { return }
        choicesAt = Date()
        guard !got.isEmpty else { return }          // (nothing came: the last list stays)
        // the board's first 20 can end before the planned one or a later one the planner has: those too (the board's
        // own, live, first)
        var pool: [ChangeChoices.Option] = got
        let planned: [Ride] = upcoming.filter { $0.trip.rides.count == 1 && $0.to.key == n.to.key }.map(\.trip.first) + [next].compactMap { $0 }
        for r in planned where !r.isTrain { pool.append(Self.choice(r)) }
        // the walk to each stop letter: from where you are (a fresh, good fix), else from where the last leg got in
        var origin = GeoPoint(legs[index].to.coordinate)
        if let f = lastFix, Date().timeIntervalSince(f.timestamp) < 120, f.horizontalAccuracy >= 0, f.horizontalAccuracy < 150 {
            origin = GeoPoint(f.coordinate)
        }
        let speed: Double = HabitStore.pedestrianSpeed() ?? 0
        let opts: [ChangeChoices.Option] = pool.map { o in
            var w = o
            if let a = o.lat, let b = o.lon {
                w.walk = ChangeChoices.walkSeconds(metres: Geo.metres(origin, GeoPoint(lat: a, lon: b)), speed: speed)
            } else {
                w.walk = 60
            }
            return w
        }
        let now: TimeInterval = Date().timeIntervalSince1970
        // (travel S3b, change-5, logs-9, INV-18) the planned one stays while the core keeps it in its choices (it can
        // still come or you can run for it: `frame.change.choices`, its own `Reach`), marked "Yours · run" for a run
        let fc: TC.ChangeFrame? = frameChange
        let mine: String? = plannedRide(index + 1)?.tripId ?? fc?.ride.key
        let yours: TC.ChangeFrame.Choice? = fc?.choices?.first { $0.yours && $0.key == mine }
        let ranked: [ChangeChoices.Option] = ChangeChoices.keepingYours(opts, now: now, ahead: Double(TC.Change.windowAhead),
                                                                        yoursKey: mine, keep: yours != nil)
        let run: Bool = yours?.run ?? false
        if run != choicesRun { choicesRun = run }
        if ranked != changeChoices { changeChoices = ranked }
        let summary: String = ranked.prefix(5).map { o in
            "\(o.line) \(Fmt.hhmm(Date(timeIntervalSince1970: o.departure)))\(o.letter.isEmpty ? "" : " \(o.letter)") → \(Fmt.hhmm(Date(timeIntervalSince1970: o.arrival)))"
        }.joined(separator: ", ")
        rideLog("change · choices: \(summary)", once: "choices|\(index)|\(summary)", every: 300)
        updateFaster(opts, leg: n, now: now)
    }

    /// A planned bus as a change choice (its arrival: where the leg ends).
    private static func choice(_ r: Ride) -> ChangeChoices.Option {
        ChangeChoices.Option(tripId: r.tripId, line: r.line, letter: r.platform ?? "", stop: r.fromStop,
                             departure: r.departure.timeIntervalSince1970, scheduled: r.scheduledDeparture.timeIntervalSince1970,
                             live: r.live, cancelled: r.cancelled, arrival: r.arrival.timeIntervalSince1970, walk: 0,
                             isTrain: r.isTrain, stopId: r.fromId, lat: r.fromLat, lon: r.fromLon, headsign: r.headsign)
    }

    private func updateFaster(_ opts: [ChangeChoices.Option], leg n: Leg, now: TimeInterval) {
        let p: PlannedRide? = plannedRide(index + 1)
        let plannedId: String? = p?.tripId ?? next?.tripId
        let plannedLine: String = p?.line ?? next?.line ?? ""
        var plannedArr: TimeInterval?
        if let nx = next, nx.tripId == plannedId { plannedArr = nx.arrival.timeIntervalSince1970 }
        guard let pid = plannedId, !pid.isEmpty,
              let f = ChangeChoices.faster(opts, planned: pid, plannedArrival: plannedArr, now: now) else {
            if changeFaster != nil { changeFaster = nil }
            return
        }
        let o = f.option
        let dep: String = Fmt.hhmm(Date(timeIntervalSince1970: o.departure))
        let arr: String = Fmt.hhmm(Date(timeIntervalSince1970: o.arrival))
        let dest: String = n.to.key == RoleLogic.homeKey ? "home" : n.to.short
        let text: String = ChangeChoices.text(line: o.line, letter: o.letter, stop: Fmt.place(o.stop), departure: dep, dest: dest, arrival: arr)
        let walk: Int = Int((o.walk / 60).rounded())
        let detail: String = "\(f.sooner) min sooner than the \(plannedLine.isEmpty ? "planned one" : plannedLine) · \(walk) min walk"
        let offer = FasterOffer(option: o, sooner: f.sooner, text: text, detail: detail)
        if offer != changeFaster {
            changeFaster = offer
            rideLog("change · faster: \(o.line) \(dep)\(o.letter.isEmpty ? "" : " from \(o.letter)"), there \(arr), \(f.sooner) min before the \(plannedLine)", once: "faster|\(index)|\(o.tripId)", every: 900)
        }
    }

    /// "Take the 158": the next leg expects that one now (the change guide, the list's "yours", the boarding check
    /// and the times ahead). Nothing else changes, nothing rings differently.
    func takeFaster() {
        guard phase == .transfer, let offer = changeFaster, let n = legs[safe: index + 1] else { return }
        let o = offer.option
        let dep = Date(timeIntervalSince1970: o.departure), arr = Date(timeIntervalSince1970: o.arrival)
        let ride = Ride(tripId: o.tripId, line: o.line, name: o.line, isTrain: o.isTrain, departure: dep,
                        scheduledDeparture: Date(timeIntervalSince1970: o.scheduled), arrival: arr, scheduledArrival: arr,
                        fromStop: o.stop, fromId: o.stopId, toStop: n.to.name, platform: o.letter.isEmpty ? nil : o.letter,
                        live: o.live, cancelled: false, walkBefore: Int((o.walk / 60).rounded()), headsign: o.headsign,
                        fromLat: o.lat, fromLon: o.lon, toLat: n.to.coordinate.latitude, toLon: n.to.coordinate.longitude)
        let planned = PlannedRide(tripId: o.tripId, line: o.line, isTrain: o.isTrain, departure: dep,
                                  platform: o.letter.isEmpty ? nil : o.letter, scheduled: Date(timeIntervalSince1970: o.scheduled),
                                  arrival: arr, headsign: o.headsign)
        let was: String = plannedRide(index + 1)?.line ?? next?.line ?? ""
        // (travel S7) your faster ride is your edit of the next leg (the legs after it as they are)
        if let r = route {
            var parts: [ItinPart] = itinParts(r, from: index + 1)
            if let first = parts.first { parts[0] = ItinPart(leg: first.leg, ride: planned) }
            itinEdit("takeFaster", by: TC.Itinerary.user, at: legNo(index + 1), parts: parts)
        }
        legPick = (leg: index + 1, planned: planned, ride: ride)
        changeSwitched = (leg: index + 1, key: o.tripId)         // (travel S3b, change-22)
        next = ride
        if index + 2 == legs.count { arrival = arr }
        changePlanned = TransferPolicy.Listed(id: o.tripId, departure: dep)
        changeFaster = nil
        rideLog("change · took the faster one: \(o.line) \(Fmt.hhmm(dep))\(o.letter.isEmpty ? "" : " from \(o.letter)") instead of the \(was)")
        toast = "The \(o.line) at \(Fmt.hhmm(dep)) it is\(o.letter.isEmpty ? "" : ", from stop \(o.letter)")"
        updateChangeGuide()
        refreshEta(force: true)
        pushActivity(force: true)
    }

    // MARK: starting by itself

    /// Watches your stations with region monitoring (cheap): full GPS only switches on once you leave one.
    /// The regions iOS already watches (it keeps them across launches) stay when they're the ones wanted: no stopping and
    /// starting all of them at every launch and every authorization callback.
    /// `force`: register them again even when they look the same (one of them failed).
    private func updateWatching(force: Bool = false) {
        // On the corridor its stations' regions start your fixed routes (0.21's list exactly); off it, your home stops
        // and School start a door-to-door trip (0.24: `RoleRegions`).
        var wanted: [RegionSpec] = wantedRegions()
        // (0.29) "Show friends when I'm at school": School's region tells both ways too
        if location.authorizationStatus == .authorizedAlways, UserDefaults.standard.bool(forKey: Self.campusRegionKey) {
            let c = Place.school.coordinate
            wanted = RoleRegions.withCampus(wanted, school: GeoPoint(lat: c.latitude, lon: c.longitude), radius: NearMe.schoolRadius)
        }
        // (the far tier's backstop around a ride's stop is its own: `updateBackstop`)
        let current: [RegionSpec] = location.monitoredRegions.filter { $0.identifier != Self.backstopId }.map { r in
            let c = r as? CLCircularRegion
            return RegionSpec(id: r.identifier, lat: c?.center.latitude ?? .nan, lon: c?.center.longitude ?? .nan,
                              radius: c?.radius ?? -1, entry: r.notifyOnEntry, exit: r.notifyOnExit)
        }
        if force || !RegionPlan.same(wanted: wanted, current: current) {
            for r in location.monitoredRegions where r.identifier != Self.backstopId { location.stopMonitoring(for: r) }
            for w in wanted {
                let r = CLCircularRegion(center: CLLocationCoordinate2D(latitude: w.lat, longitude: w.lon), radius: w.radius, identifier: w.id)
                r.notifyOnEntry = w.entry; r.notifyOnExit = w.exit
                location.startMonitoring(for: r)
            }
        }
        guard autoStart || autoHome else { return }
        if location.authorizationStatus != .authorizedAlways,
           autoStart && location.authorizationStatus == .authorizedWhenInUse { location.requestAlwaysAuthorization() }
    }

    /// The regions the trip itself wants (auto-start, auto-home): as before 0.29.
    private func wantedRegions() -> [RegionSpec] {
        guard location.authorizationStatus == .authorizedAlways else { return [] }
        let homeStops = StopsStore.shared.boardStops.compactMap { b in b.lat.flatMap { la in b.lon.map { GeoPoint(lat: la, lon: $0) } } }
        return RoleRegions.wanted(roles: RoleSnapshot.current, homeStops: homeStops, autoStart: autoStart, autoHome: autoHome,
                                  schoolRadius: NearMe.schoolRadius)
    }

    /// (0.29) A Friends switch that watches School's region changed: the regions again.
    func regionsChanged() { updateWatching() }

    /// (0.29) Whether location is allowed always (regions work only then).
    var locationAlways: Bool { location.authorizationStatus == .authorizedAlways }

    func askForAlways() { location.requestAlwaysAuthorization() }

    private func leftRegion(_ key: String, center: CLLocationCoordinate2D? = nil) {
        guard autoStart, phase == .idle else { return }
        let place: Place
        var ended = lastEnd
        if RoleSnapshot.corridor != nil {
            guard let p = Place.all.first(where: { $0.key == key }) else { return }
            place = p
        } else {
            // off the corridor (0.24): a home stop's region or School's
            guard let role = RoleRegions.role(ofRegion: key) else { return }
            place = role == .home ? .home : .school
            // (a door-to-door trip's last stop has its own key: it ended "here" when it ended inside this region)
            if let e = lastEndSpot, let c = center,
               CLLocation(latitude: e.spot.latitude, longitude: e.spot.longitude).distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude)) < RoleRegions.homeRadius + 150 {
                ended = (key, e.at)
            }
        }
        // right after a ride ended there: you're walking away from the bus you got off (unless at vehicle speed)
        let fresh = lastFix.flatMap { -$0.timestamp.timeIntervalSinceNow < 60 && $0.speed >= 0 ? $0.speed : nil }
        if RegionLook.skip(place: key, lastEnd: ended, speed: fresh, now: Date()) {
            rideLog("look · left \(key == "veghel" || place == .home ? "the home station" : place == .school ? "school" : "a station") right after a ride ended there: not looking",
                    once: "regionSkip|\(key)", every: 600)
            return
        }
        watchLeft = (place, Date())
        regionGPS = RegionLookGPS.State()                 // (power P3, 2.3) the best until 3 looks on foot
        applyGPS()
        detectTask?.cancel()
        detectTask = Task { [weak self] in
            var lastBest: String?
            var ways: [String: String] = [:]    // (travel S2a fix) each tied row's way from here, asked once a row
            // (0.33: Motion & Fitness, asked once on this wake-up: already "automotive", the first look in 12 s, not 35)
            await Motion.shared.refresh()
            var first = true
            var n = 0
            // (power P3 review, 2.3) 10 looks as before, 2 more once the look woke from rough GPS (`RegionLookGPS.lookCount`)
            while n < RegionLookGPS.lookCount(self?.regionGPS ?? RegionLookGPS.State()) {
                n += 1
                let wait = first ? MotionRules.firstRegionLook(Motion.shared.now()) : MotionRules.regionLookUsual
                if first, wait < MotionRules.regionLookUsual { self?.rideLog("motion · automotive on leaving a station: looking in \(Int(wait)) s") }
                first = false
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard let self, !Task.isCancelled, self.phase == .idle else { return }
                let ranked: [Match] = await self.matchVehicles(mode: nil)
                guard self.phase == .idle else { return }
                self.regionLookStep(found: !ranked.isEmpty)
                guard let v = ranked.first?.vehicle else { lastBest = nil; continue }
                // (travel S2a, SPEC 4.6) the region's rule (the same best in two looks in a row) is the start gate's
                // `ready`, that best its `pick` (run as a tie with the gate's own best when the gate ranks them apart);
                // the trip starts only on its `startRide`
                let ready: Bool = v.tripId == lastBest
                lastBest = v.tripId
                var look: TC.LookIn = self.regionLook(ranked)
                look.ready = ready
                look.pick = v.tripId
                (look, ways) = await self.regionWays(look, ranked, from: place, known: ways)
                guard self.phase == .idle else { return }
                if await self.regionStart(TravelHost.shared.send(.look(look)), ranked, from: place) { return }
            }
            guard let self, self.phase == .idle else { return }
            self.watchLeft = nil                            // nothing found: back to cheap watching (or what's open)
            self.applyGPS()
        }
    }

    /// (travel S2a, SPEC 4.6) A region look for the start gate (`place: region`): the matcher's best 4, each on its own
    /// evidence, the rides just ended, how you move. Not `ready` yet (the caller sets it and its `pick`).
    private func regionLook(_ ms: [Match]) -> TC.LookIn {
        let now = Date()
        let moving: WaitStart.Moving = WaitStart.moving(speedFixes, now: now)
        return TC.LookIn(t: now.timeIntervalSince1970, tz: TravelHost.tz(now), place: "region", movingMps: moving.speed,
                         movingS: moving.seconds, roughAcc: StartLook.roughAcc(lastFix?.horizontalAccuracy), ready: false,
                         watched: nil, justEnded: StartLook.ended(WaitStart.ended(endedRides, now: now)),
                         timetableAllowed: false, target: nil,
                         candidates: ms.prefix(4).map { StartLook.candidate($0, planned: nil, docked: nil) })
    }

    /// (travel S2a fix) A ready region look whose rows tie (`TC.Start.tied`): each row's way from here, as the region's
    /// start would take it (`corridorLeg`: by the corridor's station names, its stops going there ahead). A row on no way
    /// of yours does not fit ("not your way": the region's start refuses it anyway); rows that all get you off at the
    /// same stop call at it, so rule 5.2 starts the first at the 3rd look instead of asking loudly for ever
    /// (`GatePick.region`). Off the corridor (door to door) the ways are not known: the look as it is. Their stops come
    /// from the trip answers the region's start reads (`Transit.tripStops`), only for a tie, and once a row while the
    /// region looks (`known`: the ways had so far, returned with the new ones).
    private func regionWays(_ look: TC.LookIn, _ ms: [Match], from place: Place,
                            known: [String: String]) async -> (TC.LookIn, [String: String]) {
        guard look.ready, RoleSnapshot.corridor != nil else { return (look, known) }
        let tied: [TC.LookIn.Candidate] = TC.Start.tied(look)
        guard tied.count >= 2 else { return (look, known) }
        var ways: [String: String] = known
        for c in tied where ways[c.key] == nil {
            guard let v = StartLook.vehicle(c.key, in: ms) else { continue }
            let stops: [TripStop] = await Transit.tripStops(v.tripId)
            guard !stops.isEmpty else { continue }
            ways[c.key] = corridorLeg(from: place, on: v, stops: stops)?.to.key ?? ""
        }
        return (GatePick.region(look, ways: ways), ways)
    }

    /// (travel S2a) The gate's effects for a region look: its `startRide` starts the trip on that one (`autoStartTrip`)
    /// and its result goes back to the gate; a loud ask is a heads-up. True: started.
    private func regionStart(_ fx: [TC.Effect], _ ms: [Match], from place: Place) async -> Bool {
        for e in fx {
            if case .ask(let a) = e { StartLook.tellLoud(a, ms) }
            guard case .startRide(let k, _, _) = e, let v = StartLook.vehicle(k, in: ms), phase == .idle else { continue }
            let ok: Bool = await autoStartTrip(from: place, on: v) // TC: look S2a
            TravelHost.shared.send(.startResult(TC.StartResultIn(t: Date().timeIntervalSince1970, key: k,
                                                                 refused: ok ? nil : "not on a way of yours from here")))
            if ok { return true }
        }
        return false
    }

    /// Works out which of your routes this bus or train belongs to, then starts the trip at that leg.
    private func autoStartTrip(from place: Place, on v: Vehicle) async -> Bool {
        // (by the corridor's station names; off it, door to door)
        guard RoleSnapshot.corridor != nil else { return await autoStartDoor(from: place, on: v) }
        let stops = await Transit.tripStops(v.tripId)
        guard let leg = corridorLeg(from: place, on: v, stops: stops) else { return false }
        let (dir, r, i) = (leg.dir, leg.route, leg.index)
        guard !refusesAtItsStop(r, at: i, direction: dir, what: "auto-start on", vehicle: v) else { return false }
        direction = dir
        start(r, at: i, vehicle: v, auto: true, stops: stops, how: "auto (station left)")
        let c = UNMutableNotificationContent()
        c.title = "Trip started by itself"
        // (a leg that started inside its wake distance has no alarm: it tells you at the stop)
        c.body = "\(v.title): get off at \(legs[safe: i]?.to.short ?? "your stop"). "
            + (phase == .awake ? "It tells you when you’re there." : "It rings \(wakeWords).")
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "autostart", content: c, trigger: nil)) { _ in }
        return true
    }

    /// The leg of yours a bus or train you left `place` on takes, by the corridor's station names (`stops`: its trip's):
    /// the direction, the route, the leg and the stop it gets you off at, when its stops get there ahead (`goesAhead`).
    /// Nil: on no way of yours from here. (Moved out of `autoStartTrip`, which starts on it; travel S2a fix: the region
    /// look's tied rows are judged by it too.)
    private func corridorLeg(from place: Place, on v: Vehicle, stops: [TripStop]) -> (dir: Direction, route: RoutePlan, index: Int, to: Place)? {
        let names = stops.map { $0.name.lowercased() }
        func goes(_ p: Place) -> Bool {
            let w = p == .denBosch ? "hertogenbosch" : p == .eindhoven ? "eindhoven" : p == .breda ? "breda" : "veghel"
            return names.contains { $0.contains(w) }
        }
        var pick: (Direction, RoutePlan, Int)?
        switch place {
        case .home where !v.isTrain:
            if goes(.denBosch) { pick = (.toSchool, RoutePlan.via(.denBosch)!, 0) } else if goes(.eindhoven) { pick = (.toSchool, RoutePlan.via(.eindhoven)!, 0) }
        case .breda where v.isTrain:
            if goes(.denBosch) { pick = (.home, RoutePlan.via(.denBosch)!, 0) } else if goes(.eindhoven) { pick = (.home, RoutePlan.via(.eindhoven)!, 0) }
        case .denBosch, .eindhoven:
            if v.isTrain && goes(.breda) { pick = (.toSchool, RoutePlan.via(place)!, 1) }
            else if !v.isTrain && goes(.home) { pick = (.home, RoutePlan.via(place)!, 1) }
        default: break
        }
        guard let chosen = pick else { return nil }
        let (dir, r, i) = chosen
        guard let target = r.legs(dir)[safe: i]?.to, goesAhead(stops, to: target) else { return nil }
        return (dir, r, i, target)
    }

    /// Off the corridor (0.24): you left your home stop (or School) on this bus or train. The trip to the other one is
    /// planned on from it, the same way Fastest trip starts one when it sees you on board (`LiveStore.onBoardTrips` →
    /// `RoutePlan.from`), and starts.
    private func autoStartDoor(from place: Place, on v: Vehicle) async -> Bool {
        let home = place == .home
        let dest: Place = home ? .school : .home
        guard let here = lastFix,
              let ob = await LiveStore.onBoardTrips(here, to: dest, tripId: v.tripId), ob.0.vehicle.tripId == v.tripId,
              let t = ob.1.first, let r = RoutePlan.from(t), phase == .idle else { return false }
        let dir: Direction = home ? .toSchool : .home
        guard !refusesAtItsStop(r, direction: dir, what: "auto-start on", vehicle: v) else { return false }
        direction = dir
        start(r, vehicle: v, auto: true, alternatives: ob.1, how: "auto (stop left)", dest: dest)
        let c = UNMutableNotificationContent()
        c.title = "Trip started by itself"
        // (a leg that started inside its wake distance has no alarm: it tells you at the stop)
        c.body = "\(v.title): get off at \(legs.first?.to.short ?? "your stop"), on your way to \(home ? RoleWords.current.school : "home"). "
            + (phase == .awake ? "It tells you when you’re there." : "It rings \(wakeWords).")
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "autostart", content: c, trigger: nil)) { _ in }
        return true
    }

    // MARK: expected arrival

    /// (0.54.21, 0.54.25) The time at your stop the screens show, from `here` (nil: the last fix), by the order of trust
    /// (`RideEta.Trust`): a live time for this trip at your stop (Transitous's, else OVapi's trip updates), else the
    /// timetable later by how late it passed its last stops (`RideEta.Late`); the distance left moves it only when it
    /// can't be (`RideEta.impossible`). 9 December the 30 km/h floor made the 158 "+11 · 09:44" against the bus's own
    /// 09:35. The prediction stays as it came (`legArrival`/`legTo`, the wake rule goes by its own live time).
    private func reconcileEta(at here: GeoPoint? = nil, now: Date = Date()) {
        defer { sendTravel(now: now) }                    // (travel S1b) the ride's frame, at every new prediction
        let key: String = "\(index)|\(vehicle?.tripId ?? "")"
        if key != etaKey {
            etaKey = key; etaTrust = RideEta.Trust(); etaLate = RideEta.Late(); etaSamples = []
            rideEta = nil; etaPick = nil; routeProgress = nil
        }
        guard vehicle != nil, leg != nil else { rideEta = nil; etaPick = nil; routeProgress = nil; return }
        switch phase {
        case .sleeping, .awake, .alarm: break
        default: rideEta = nil; etaPick = nil; return
        }
        let p: GeoPoint? = here ?? lastFix.map { GeoPoint($0.coordinate) }
        let along: Double? = p.flatMap { RouteLeft.metres(from: $0, along: wakeRoute) }
        travelAlong = along                               // (travel S1b)
        let total: Double? = wakeRoute.count >= 2 ? Geo.length(wakeRoute) : nil
        let remaining: Double? = along ?? distance
        routeProgress = along == nil ? nil : RideEta.progress(remaining: along, total: total)
        let t: Double = now.timeIntervalSince1970
        if let r = remaining {
            if etaSamples.last.map({ t - $0.t >= 5 }) ?? true { etaSamples.append(RideEta.Sample(t: t, remaining: r)) }
            etaSamples.removeAll { t - $0.t > RideEta.speedWindow + 60 }
        }
        // how late it passed its stops: only along its road (the stops are measured along it)
        if let r = along, !etaStops.isEmpty { etaLate.note(RideEta.Sample(t: t, remaining: r), stops: etaStops) }
        let late: Double? = along == nil || etaStops.isEmpty ? nil : etaLate.lateness(stops: etaStops, now: t)
        let predicted: Date? = legArrival ?? legTo
        let ov: Date? = ovLive.flatMap { now.timeIntervalSince($0.at) <= RideEta.ovFresh ? $0.arrival : nil }
        let live: Double? = (wakeLive?.arrival ?? ov)?.timeIntervalSince1970
        // the timetable at your stop: its own trip's, else (no live time anywhere) the prediction, which is it then
        let sched: Double? = etaSched?.timeIntervalSince1970 ?? (live == nil && !etaTripLive ? predicted?.timeIntervalSince1970 : nil)
        let gps: Double? = currentSpeed.flatMap { $0 > RideEta.movingFrom ? $0 : nil }
        let speed: Double? = RideEta.speed(etaSamples, now: t) ?? gps
        let left: Int = stopsLeft(remaining: distance)
        let train: Bool = legIsTrain
        let was: RideEta.Pick? = etaPick
        let pick: RideEta.Pick? = etaTrust.update(now: t, live: live, scheduled: sched, late: late, remaining: remaining, speed: speed,
                                                  stopsLeft: left, isTrain: train)
        etaPick = pick
        rideEta = pick.map { Date(timeIntervalSince1970: $0.eta) }
        guard let pk = pick else { return }
        let shown: Date = Date(timeIntervalSince1970: pk.eta)
        if pk.source != was?.source {
            let wasAt: String? = was.map { Fmt.hhmm(Date(timeIntervalSince1970: $0.eta)) }
            rideLog(RideEta.sourceLog(pk, shown: Fmt.hhmm(shown), was: was?.source, wasShown: wasAt))
            if pk.source == .physics, let pr = predicted, let r = remaining {
                rideLog(RideEta.log(shown: Fmt.hhmm(shown), predicted: Fmt.hhmm(pr), remaining: r, speed: speed, stopsLeft: left))
            }
            pushActivity(force: true)
        }
    }

    /// (0.54.25) This leg of its own trip (`noteWakeTrip`): its stops from where you got on to yours, each by the metres
    /// along its road to your stop and its timetable time; the timetable's time at your stop; your stop's id.
    private func noteEtaTrip(_ t: LiveTrip, board: Int, mine: Int) {
        guard mine < t.stops.count, board <= mine else { etaTripReset(); return }
        let end: Double = t.metres(ofStop: mine)
        var out: [RideEta.Stop] = []
        for i in board...mine {
            let s = t.stops[i]
            let at: Date? = i == mine ? (s.scheduledArrival ?? s.scheduled) : (s.scheduledDeparture ?? s.scheduled ?? s.scheduledArrival)
            guard let at else { continue }
            out.append(RideEta.Stop(remaining: max(0, end - t.metres(ofStop: i)), scheduled: at.timeIntervalSince1970))
        }
        etaStops = out
        etaSched = t.stops[mine].scheduledArrival ?? t.stops[mine].scheduled
        etaStopId = t.stops[mine].stopId
        etaTripLive = t.live
        if t.live { ovLive = nil }
        if t.live { ovFed = nil }   // (travel S8b) its own live times: the frame's OVapi copy goes with the alarm's
    }

    /// (0.54.25) No live time from Transitous for the bus you're on: OVapi's trip updates for your stop
    /// (`TripUpdatesStore`, the dock's: at most once a minute for everyone), asked every `RideEta.ovEvery`.
    private func askTripUpdate() {
        guard !demo, let v = vehicle, !v.isTrain, !etaTripLive, !etaStopId.isEmpty, let sch = etaSched,
              Date().timeIntervalSince(ovAskedAt) >= RideEta.ovEvery else { return }
        ovAskedAt = Date()
        let ask = TripUpdatesStore.Ask(tripId: v.tripId, stopId: etaStopId, scheduled: sch, line: v.line)
        Task { [weak self] in
            // (power P4) asked first from the relay for your line (at most `TripLines.relayWait`), then OVapi's whole feed
            // with the 8 s it always had: the bound grows by the relay's own, so a slow relay never cuts the whole feed short
            // (P4 review: twice, for a relay ask for other lines on its way that this ask waits for first, `TripFeed`)
            let got: [String: Date] = await Net.within(8 + TripFeed.relayWaits) { await TripUpdatesStore.shared.arrivals([ask]) } ?? [:]
            // (travel S8b, INV-35) the frame's copy from the feed just read, with the feed's own time
            let fed: [String: TripUpdatesStore.Fed] = await TripUpdatesStore.shared.fedArrivals([ask])
            guard let self, self.vehicle?.tripId == v.tripId else { return }
            if let c = fed[v.tripId] { self.ovFed = (owner: v.tripId, fed: c) }
            if let a = got[v.tripId] { self.ovLive = (arrival: a, at: Date()) }
            if got[v.tripId] != nil { self.ovLiveOwner = v.tripId }   // (travel S1b)
            self.reconcileEta()
        }
    }

    /// (0.54.21) Where a stop is along this leg's road (0…1), so the bar's stops sit where the bar (by the distance)
    /// gets to them. Nil: no road, or the stop is off it.
    func roadFraction(_ c: CLLocationCoordinate2D) -> Double? {
        guard wakeRoute.count >= 2, let pr = Geo.project(GeoPoint(c), on: wakeRoute), pr.crossTrack <= 300 else { return nil }
        let total: Double = Geo.length(wakeRoute)
        guard total > 0 else { return nil }
        return min(1, max(0, pr.along / total))
    }

    /// The stops still to come before yours (by how far each is from your stop against how far you are).
    private func stopsLeft(remaining d: Double?) -> Int {
        guard let d, let l = leg, vehicleStops.count > 2 else { return 0 }
        let to = GeoPoint(l.to.coordinate)
        return vehicleStops.dropLast().filter { Geo.metres(GeoPoint($0.coordinate), to) < d - 30 }.count
    }

    private func refreshEta(force: Bool) {
        if demo { arrival = shownArrival; return }
        // (0.54.28) it doesn't stop at this leg's stop: no time there to plan (9 December: the plan from Breda to
        // Eindhoven, changing at Tilburg, made it "there at 18:09" on the Intercity to Zwolle)
        if notStopping != nil { arrival = nil; next = nil; return }
        // every 5 minutes; every 2 when a change is within 15 (the vehicle's own arrival comes every minute anyway)
        let changeIn = index + 1 < legs.count ? (legArrival ?? legTo).map { $0.timeIntervalSinceNow } : nil
        guard force || Date().timeIntervalSince(lastEta) >= RideTick.etaGap(changeIn: changeIn) else { return }
        lastEta = Date()
        let legs = self.legs, i = index, start = legStart, known = shownArrival     // (0.54.21) reconciled
        let asked: Int = routeVersion                     // (travel S7) the route's version this answer is for
        // (0.57.0) each leg's planned ride, for the tram ask's answers (`ReplanModes.takes`)
        let plannedOf: [PlannedRide?] = legs.indices.map { plannedRide($0) }
        let pick = legPick.map { (leg: $0.leg, ride: $0.ride) }
        let ways = RideNet.ways(4, inFront: UIApplication.shared.applicationState == .active)   // (0.42.12: 3 behind the screen)
        Task {
            guard i < legs.count else { return }
            var t: Date
            var window: (Date, Date)?
            if let known, known > Date().addingTimeInterval(-120) { t = known } else {
                // Not recognised yet: the ride that left closest to when you started this leg.
                let l = legs[i]
                // (0.57.0) "RAIL" as before; a train leg it finds no ride for (a Berlin tram; improve B19: a Dutch tram
                // too) asks once more for a tram or ferry (`ReplanModes`): not after a failed ask, and only the planned
                // line's tram, not arriving later than planned
                var opts: [DoorTrip] = []
                let p: PlannedRide? = plannedOf[safe: i] ?? nil
                for (n, m) in ReplanModes.asks(isBus: l.mode == .bus, german: l.from.inGermany && l.to.inGermany,
                                                    belgian: l.from.inBelgium || l.to.inBelgium).enumerated() {
                    let got = await Transit.planChecked(from: l.from, to: l.to, modes: m, at: start.addingTimeInterval(-40 * 60), count: 8, maxTransfers: l.mode == .train ? 1 : 0)
                    opts = got.trips.filter { abs($0.first.departure.timeIntervalSince(start)) < 40 * 60 }
                        .filter { ReplanModes.takes(ask: n, plannedLine: p?.line, lines: $0.rides.map(\.line), arrival: $0.rides.last!.arrival,
                                                    plannedArrival: p?.arrival, current: true) }
                    if !ReplanModes.askNext(found: opts.count, failed: got.failed) { break }
                }
                guard let on = opts.min(by: { abs($0.first.departure.timeIntervalSince(start)) < abs($1.first.departure.timeIntervalSince(start)) }) else { return }
                t = on.rides.last!.arrival
                window = (on.first.departure, t)
            }
            var firstNext: Ride?
            var options: [Ride] = []
            for k in (i + 1)..<max(i + 1, legs.count) {
                // (0.46.1) a leg whose ride you picked at the change ("Faster:"): that one, as picked
                if let pk = pick, pk.leg == k {
                    if firstNext == nil { firstNext = pk.ride }
                    t = pk.ride.arrival
                    continue
                }
                let l = legs[k]
                // (0.57.0) as above: a later tram leg (German; improve B19: Dutch too) no longer ends the whole update here
                // (a tram's answer only for a leg planned with that tram line: never a tram as the next ride of a U-Bahn leg)
                var opts: [DoorTrip] = []
                let after: Date = t
                let pk: PlannedRide? = plannedOf[safe: k] ?? nil
                for (n, m) in ReplanModes.asks(isBus: l.mode == .bus, german: l.from.inGermany && l.to.inGermany,
                                                    belgian: l.from.inBelgium || l.to.inBelgium).enumerated() {
                    let got = await Transit.planChecked(from: l.from, to: l.to, modes: m, at: after.addingTimeInterval(120), count: ways, maxTransfers: l.mode == .train ? 1 : 0)
                    opts = got.trips.filter { $0.start >= after.addingTimeInterval(60) }
                        .filter { ReplanModes.takes(ask: n, plannedLine: pk?.line, lines: $0.rides.map(\.line), arrival: $0.rides.last!.arrival,
                                                    plannedArrival: pk?.arrival, current: false) }
                    if !ReplanModes.askNext(found: opts.count, failed: got.failed) { break }
                }
                guard let best = opts.min(by: { ($0.rides.last!.arrival, $0.first.departure) < ($1.rides.last!.arrival, $1.first.departure) }) else { return }
                if firstNext == nil { firstNext = best.first; options = opts.map(\.first) }   // (0.39) the others, for the change guide
                t = best.rides.last!.arrival
            }
            await MainActor.run {
                guard self.index == i, self.phase != .idle else { return }
                // (travel S7, SPEC 4.13, INV-29) the route was rebuilt while this was asked: its screen fields (the trip
                // end, the next ride, the guide's other rides) belong to the old route and are not written back; the
                // leg's own times below are written as before (alarm inputs, rule A0)
                if TC.Itinerary.sameVersion(asked: asked, now: self.routeVersion) {
                    self.arrival = t; self.next = firstNext
                    if !options.isEmpty { self.nextOptions = options }
                    self.nextOptionsAt = Date()
                    self.updateChangeGuide()
                } else {
                    self.rideLog("eta · answer for route v\(asked) not used: the route is v\(self.routeVersion) now",
                                 once: "eta-stale|\(asked)", every: 600)
                }
                if let window, self.legArrival == nil { self.legFrom = window.0; self.legTo = window.1 }
                self.pushActivity(force: true)
                self.checkTightChange()
            }
        }
    }

    /// (travel S3a, INV-13) The next line from the frame's next ride (`TC.Project.activityS3a`): "Then bus 1 at HH:MM
    /// from Stop B" while it is to come; none for a missed one (its words are the change line) or without a change.
    var nextText: String? {
        guard index + 1 < legs.count, frameChange != nil else { return nil }
        return travelS3a.nextText
    }

    /// (travel S3a) The Live Activity's change part from the frame (`TC.Project.activityS3a`): the next line, the change
    /// words (the guide's while pending, the core's when missed), the departure counted down and the trip end.
    private var travelS3a: TC.Project.ActivityS3a {
        TC.Project.activityS3a(TravelHost.shared.frame, now: Date().timeIntervalSince1970, legacyChangeText: legacyChange.text)
    }

    /// How far along this leg you are, 0…1: by the clock when the times are known, else by distance.
    /// How far this leg's two ends are apart: the least the leg can be (also when you start it halfway, on board).
    private var legSpan: Double? {
        guard let l = leg else { return nil }
        return CLLocation(latitude: l.from.coordinate.latitude, longitude: l.from.coordinate.longitude)
            .distance(from: CLLocation(latitude: l.to.coordinate.latitude, longitude: l.to.coordinate.longitude))
    }

    /// (0.42.3) This leg is shorter than its wake distance (`ShortLeg.isShort`): it doesn't ring at the start.
    private var legIsShort: Bool { ShortLeg.isShort(spanMetres: legSpan, wakeMetres: wakeKm * 1000) }

    /// (travel S1b) Frame-driven: the frame's progress as last published (each fix, answer and clock tick), whatever
    /// `now` is; kept for the ride screen's callers until S1c moves them to the frame.
    func progress(at now: Date = Date()) -> Double {
        switch phase {
        case .transfer, .finished: return 1
        case .idle: return 0
        default: break
        }
        // (travel S1b, ride-13) the frame's: along its road, else the straight distance against the leg's start, else
        // the clock to the leg's one arrival (`TC.Ride.progress`)
        let frame: TC.Frame = TravelHost.shared.frame
        return min(1, max(0, frame.ride?.progress ?? 0))
    }

    private var kicker: String {
        switch phase {
        case .transfer: return "CHANGE HERE"
        case .finished: return "YOU’RE THERE"
        case .alarm(let a): return a ? "WAKE UP" : "GET OFF NOW"
        case .awake: return "GET READY"
        // (0.39) the quiet "Get ready" one stop before yours
        default: return waitingToBoard ? "WAITING TO BOARD" : readyTold ? "GET READY" : "NOW RIDING"
        }
    }

    // MARK: Live Activity

    private var state: TripAttributes.ContentState {
        // (travel S1b) the leg's title, your stop, its one arrival, the distance and the bar from the frame
        // (`TC.Project.activity`): on a train that doesn't stop at your stop, no stop name and no time for it
        let a: TC.Project.Activity? = travelActivity
        let title: String
        switch phase {
        case .transfer: title = "Change at \(leg?.to.short ?? "")"
        case .finished: title = "You’re there"
        case .alarm(let x): title = x ? "Wake up: \(leg?.to.short ?? "")" : "Get off now"
        default: title = a?.legTitle ?? leg?.title ?? ""
        }
        var awake = false
        if case .alarm = phase { awake = true } else if phase == .awake { awake = true }
        // (no ride in the frame, a trip over: the leg's own stop, as before)
        let stop: String = a.map { $0.stopName ?? "" } ?? (leg?.to.spoken ?? "")
        let shown: TripManager.ActivityShown = .init(title: title, isTrain: a?.isTrain ?? legIsTrain, distanceText: a?.distanceText ?? "–",
                                                     stopName: stop, progress: (progress() * 100).rounded() / 100,
                                                     arrive: a?.arrival.map { Date(timeIntervalSince1970: Double($0)) }, awake: awake)
        var st: TripAttributes.ContentState = activityContent(shown)
        let extra = lockExtras
        // (0.39) the next stop, the delay and the platform; the change ahead
        st.nextStop = extra.stop
        st.delay = extra.delay
        st.platform = extra.platform
        st.changeText = extra.changeText
        st.changeLeaves = extra.changeLeaves
        st.changeMiss = extra.changeMiss
        st.walkTurn = isRiding ? walkTurn : nil                         // (0.41) walking with arrows
        st.buzzOnly = buzzOnly                                          // (0.43.4) "No headphones: the alarm will only buzz"
        return st
    }

    /// (travel S1b) What the Live Activity shows of the leg, from the frame (`state`).
    struct ActivityShown {
        let title: String
        let isTrain: Bool
        let distanceText: String
        let stopName: String
        let progress: Double
        let arrive: Date?
        let awake: Bool
    }

    /// (travel S1b) The Live Activity's state around the leg's values from the frame: the song, the stops, the ride's
    /// kind as before. (travel S3a) The trip's end is the frame's at the last stop (station kind, INV-36) and the next
    /// line the frame's next ride (INV-13); demo: as before.
    private func activityContent(_ x: ActivityShown) -> TripAttributes.ContentState {
        let song = music.song
        let ride = rideKind
        let end: Date? = demo ? arrival : frameTripEnd
        return TripAttributes.ContentState(legTitle: x.title, isTrain: x.isTrain, distanceText: x.distanceText, arrival: end,
                     finalName: finalName, nextText: nextText, awake: x.awake, goingHome: direction == .home,
                     kicker: kicker, stopName: x.stopName, progress: x.progress,
                     legFrom: legFrom, legTo: x.arrive, song: song?.title, artist: song?.artist, songPlaying: song?.playing ?? false,
                     musicApp: song?.app, stops: TC.Project.activityS4(TravelHost.shared.frame).stops, ringing: { () -> Bool in if case .alarm = phase { return true }; return false }(),
                     vehicle: ride.kind.rawValue, line: ride.line)
    }

    /// (travel S1b) The Live Activity's ride values (`TC.Project.activity`), the change ahead as before until S3a (none
    /// when the frame shows no change).
    private var travelActivity: TC.Project.Activity? {
        let frame: TC.Frame = TravelHost.shared.frame
        return TC.Project.activity(frame, now: Date().timeIntervalSince1970, legacyChange: legacyChange)
    }

    /// The change ahead as the lock screen said it before S3a: the guide's line and when its ride leaves.
    private var legacyChange: (text: String?, leaves: Double?) {
        var text: String?
        if let g = changeGuide {
            let parts: [String] = [g.lockLine, g.countdown, g.note ?? ""].filter { !$0.isEmpty }    // (0.42.3: "Look out for it")
            text = parts.joined(separator: " · ")
        }
        return (text, changeGuide?.target.departure.timeIntervalSince1970)
    }

    /// (0.41) Walking with arrows (`WalkGuideView`) to the next stop during a trip: its next turn on the lock screen
    /// ("→ 40 m · Hoogstraat"). Nil when it's closed.
    var walkTurn: String? {
        didSet { if walkTurn != oldValue, activity != nil { pushActivity(force: false) } }
    }

    /// (0.39) The lock screen's next stop (not yours), delay and platform, and the change ahead.
    /// (travel S1b) The next stop, the delay and the change from the frame (`TC.Project.activity`): the minutes late only
    /// from a live, last live or late time; no change when the frame shows none (a train that doesn't stop there).
    private var lockExtras: (stop: String?, delay: Int?, platform: String?, changeText: String?, changeLeaves: Date?, changeMiss: String?) {
        let riding = phase == .sleeping || phase == .awake
        let frame: TC.Frame = TravelHost.shared.frame
        let a: TC.Project.Activity? = travelActivity
        // (the next stop, not when it's yours: the frame's own test)
        let yours: Bool = frame.ride.map { TC.Project.nextIsYours($0) } ?? false
        let stopNext: String? = riding && !yours ? activityStop.map { Fmt.stop($0) } : nil
        // (0.42.11) "platform 4 · exit on the left"
        let door: DoorSide.Answer? = legIsTrain ? DoorSideStore.shared.answer(for: leg?.to.name) : nil
        let platform: String? = riding ? DoorSide.lockPlatform(arrivePlatform, door) : nil
        // the change ahead only while the frame shows one (none on a train that doesn't stop there); no ride in the
        // frame (the trip over): as before
        let lc = legacyChange
        var change: Bool = frame.ride?.showChange ?? true
        var text: String? = a.map { $0.changeText } ?? lc.text
        var leaves: Date? = a.map { $0.changeLeaves.map { Date(timeIntervalSince1970: Double($0)) } } ?? lc.leaves.map { Date(timeIntervalSince1970: $0) }
        // (travel S3a, INV-13) with the frame's change: its words and the next ride's departure (pending only, never a
        // missed ride's); the guide's miss words only while the ride is to come
        if let c = frameChange {
            let s3: TC.Project.ActivityS3a = travelS3a
            text = s3.changeText
            leaves = s3.changeLeaves.map { Date(timeIntervalSince1970: Double($0)) }
            change = c.showChange && c.counted
            // (travel S3a review) the guide told a miss of the frame's ride (`MissCall`, the frame still pending): its words
            // name the ride instead, so no countdown to the one that has left
            if frameGuide?.missed == true { leaves = nil }
        }
        return (stopNext, riding ? a?.delay : nil, platform, text, leaves, change ? frameGuide?.missText : nil)
    }

    /// (travel S1b) The next stop's name in the frame's Live Activity values (`lockExtras`).
    private var activityStop: String? { travelActivity?.next }

    /// What the Live Activity draws on its track and puts on its pill: from the bus or train you're on (else the one
    /// this leg was planned with, else the leg's own mode), by its mode and its line.
    private var rideKind: (kind: VehicleKind, line: String) {
        // ("none of these" during the ride: not the planned one's line either)
        let planned = handLock == nil ? plannedRide(index) : nil
        let line = vehicle?.line ?? planned?.line ?? ""
        let train = vehicle?.isTrain ?? planned?.isTrain ?? (leg?.mode == .train)
        // (improve B17) a German feed's trip by its own mode (a U-Bahn a metro, a MetroTram a tram, an S-Bahn a train);
        // every other trip "RAIL"/"BUS" as before
        let trip: String = vehicle?.tripId ?? planned?.tripId ?? ""
        let mode: String = VehicleKind.rideMode(raw: RideModes.shared.of(trip), tripId: trip, train: train)
        return (VehicleKind.of(mode: mode, line: line, isTrain: train), line)
    }

    /// (0.42.25) Why there was no Live Activity, once per ride and reason, in the ride log: from the field report of 30
    /// November (only "You're on the Bus 305 · started by itself" on the lock screen, no Live Activity). iOS lets an app
    /// start one only while it's in front: a ride that starts by itself with the phone locked gets it when you open the
    /// app (`appBecameActive`), and until then its notice stays the lock screen's (`NoticeExpiry`: not the 2 minutes).
    /// (0.43.2) Not done: a "waiting" Live Activity started while Fastest trip watches in front, to be updated into the
    /// ride when it starts by itself on a locked phone. iOS would allow that (only `Activity.request` needs the app in
    /// front; an update from the background is fine), but: the field logs show the watching going on and off every few
    /// seconds while you look around the app (on, closed, on, closed), so it would flash on the lock screen and spend
    /// ActivityKit's request budget; the lock screen's layout is a ride's ("Get off at …", "… to go"), so a waiting one
    /// needs its own layout, which can't be checked on a phone tonight; and a watch that ends without a ride (you're
    /// there, the trip has gone, 3 hours) must end it on every path. Until then: the notice "You're on the …" stays on
    /// the lock screen with its full time, and the Live Activity starts when the app is opened (`appBecameActive`).
    private var activityMiss: String?
    private var lastNextStop: String?                     // the Live Activity's next stop at its last push
    private var activityWatch: Task<Void, Never>?

    /// (0.43.5) "Keep looking with the screen off": a small "Looking for your bus or train" Live Activity, started on that
    /// tap (the app is in front, so iOS allows it; never on the watching flipping on and off). The ride that starts by
    /// itself takes this same one over (`startActivity` finds it there, `pushActivity` makes it the ride's): a ride
    /// started on a locked phone has its Live Activity now. False: not started (Live Activities off, one running).
    @discardableResult func startLookingActivity(to dest: String, line: String?, isTrain: Bool) -> Bool {
        guard phase == .idle, activity == nil, ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
        Self.endLeftoverActivities()
        let what: String = line.map { isTrain ? "the \($0)" : "the \($0)" } ?? "your bus or train"
        let st = TripAttributes.ContentState(legTitle: "Looking for \(what)", isTrain: isTrain, distanceText: "", arrival: nil, finalName: dest,
                                             nextText: "It starts your ride and the wake-up by itself", awake: false, goingHome: false,
                                             kicker: "LOOKING", stopName: dest, progress: 0, legFrom: nil, legTo: nil, song: nil, artist: nil,
                                             songPlaying: false, musicApp: nil)
        do {
            let a = try Activity.request(attributes: TripAttributes(routeName: "To \(dest)"),
                                         content: ActivityContent(state: st, staleDate: Date().addingTimeInterval(BackgroundLook.limit)), pushType: nil)
            activity = a
            lookingActivity = true
            rideLog("activity · looking for your bus or train (screen off)")
            return true
        } catch {
            noteActivityMiss("looking: " + String(String(describing: error).prefix(100)))
            return false
        }
    }

    /// The looking ended without a ride (Stop, nothing found, the watching ended): its Live Activity goes.
    func endLookingActivity() {
        guard lookingActivity, phase == .idle, let a = activity else { lookingActivity = false; return }
        activity = nil; lookingActivity = false
        Task { await a.end(nil, dismissalPolicy: .immediate) }
    }

    /// The Live Activity there now is the looking one (until a ride takes it over).
    private(set) var lookingActivity = false

    private func startActivity() {
        // (0.43.5) the looking one becomes the ride's: the same Live Activity, now with the ride
        if lookingActivity, let a = activity {
            lookingActivity = false
            activityMiss = nil
            NoticeSweep.liveActivity(true)
            watchActivity(a)
            rideLog("activity · the looking one is the ride's now")
            pushActivity(force: true)
            return
        }
        guard let route, activity == nil, phase != .finished else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { noteActivityMiss("Live Activities are off for Haltewekker"); return }
        Self.endLeftoverActivities()
        do {
            let stale: Date = Date().addingTimeInterval(LiveStale.after(secondsToStop: (legArrival ?? legTo).map { $0.timeIntervalSinceNow }))
            sendTravel()                                  // (travel S1b) the frame the state is built from, now
            let a = try Activity.request(attributes: TripAttributes(routeName: route.name), content: ActivityContent(state: state, staleDate: stale), pushType: nil)
            activity = a
            activityMiss = nil
            NoticeSweep.liveActivity(true)
            watchActivity(a)
        } catch {
            let front: Bool = UIApplication.shared.applicationState == .active
            let what: String = String(String(describing: error).prefix(120))
            let lead: String = front ? "" : "the app isn't in front (iOS starts one only then): "
            noteActivityMiss(lead + what)
        }
    }

    private func noteActivityMiss(_ why: String) {
        NoticeSweep.liveActivity(false)
        guard activityMiss != why else { return }
        activityMiss = why
        rideLog("activity · not started: \(why)")
    }

    /// A Live Activity that ends or goes from the lock screen before the trip does (you swiped it away, iOS ended it):
    /// a line in the ride log, and the ride's notices keep their full time.
    private func watchActivity(_ a: Activity<TripAttributes>) {
        activityWatch?.cancel()
        activityWatch = Task { @MainActor [weak self] in
            for await st in a.activityStateUpdates {
                guard let self, !Task.isCancelled else { return }
                if st == .ended || st == .dismissed {
                    // (ended by the trip itself: it let go of it first)
                    // (kept: not started again while the trip runs, as before)
                    if self.activity?.id == a.id {
                        let how: String = st == .dismissed ? "taken off the lock screen" : "ended by iOS"
                        self.rideLog("activity · ended early: \(how) · \(FieldFormat.metres(self.metresToLegStop)) from the stop")
                        NoticeSweep.liveActivity(false)
                    }
                    return
                }
            }
        }
    }

    /// Live Activities from an earlier run of the app (it was closed, or updated, during a trip): iOS keeps them on the lock
    /// screen, but nothing updates them any more. They go.
    static func endLeftoverActivities(keeping id: String? = nil) {
        for a in Activity<TripAttributes>.activities where a.id != id {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// The lock screen follows (0.20.7, `ActivityThrottle`): only what really changed, at most every 30 s (the countdown is
    /// a timer text: it runs by itself), and what it says you should do (waking, ringing, a change, arriving, the
    /// vehicle) at once. A change held back goes once the 30 s are up. `force`: a moment worth looking (as before), not a
    /// reason to send what didn't change.
    private func pushActivity(force: Bool) {
        // riding without one (it couldn't start, or it was lost): start it now
        guard let activity else { if isRiding { startActivity() }; return }
        sendTravel()                                      // (travel S1b) the frame the state is built from, now
        let s = state
        // (0.42.25) a stop passed: "started by itself" and the like are old, the Live Activity says what's next
        if let n = s.nextStop, let was = lastNextStop, n != was { NoticeSweep.drop(.stopPassed, onlyWithActivity: true) }
        lastNextStop = s.nextStop
        // (0.42.12, `ActivityCadence`) what it says goes at once; a meaningful change (the arrival minute, a stop passed,
        // the delay, the vehicle, the next ride, the platform, the song) at most once a minute far from the stop; the
        // distance and the bar alone every 3 minutes; anything every 20 s in the last 5 minutes
        var key: String = "\(s.legTitle)|\(ActivityCadence.minute(s.arrival))|\(s.awake)"
            + "|\(s.song ?? "")|\(s.artist ?? "")|\(s.songPlaying)|\(s.ringing)|\(s.nextText ?? "")|\(s.vehicle)|\(s.line)"
            + "|\(ActivityCadence.minute(s.legFrom))|\(ActivityCadence.minute(s.legTo))|\(s.stops.count)|\(s.finalName)"
        let more: String = "|\(s.nextStop ?? "")|\(s.delay ?? -999)|\(s.platform ?? "")|\(s.changeText ?? "")|\(s.changeMiss ?? "")"
            + "|\(s.walkTurn ?? "")"
        key += more                                                       // (0.39)
        let look: String = "\(s.distanceText)|\(ActivityThrottle.progressStep(s.progress))"
        let say: String = "\(s.legTitle)|\(s.awake)|\(s.ringing)|\(s.kicker)|\(s.changeMiss ?? "")"
            + "|\(s.walkTurn ?? "")"                                       // (0.41: a new turn goes at once; it changes only per turn)
            + "|\(s.buzzOnly)"                                             // (0.43.4: "it will only buzz", at once)
        let since = Date().timeIntervalSince(lastActivity)
        let change = ActivityCadence.change(say: say != lastActivitySay, meaningful: key != lastActivityKey, look: look != lastActivityLook)
        let near = activityNear
        // (0.43.4) a stale date a few minutes ahead (`LiveStale`): sent again before it, also when nothing changed
        let toStop: Double? = (legArrival ?? legTo).map { $0.timeIntervalSinceNow }
        let refresh: Bool = LiveStale.refreshDue(sinceLast: since, secondsToStop: toStop)
        guard refresh || ActivityCadence.send(change, near: near, sinceLast: since) else {
            if let after = ActivityCadence.later(change, near: near, sinceLast: since) { pushActivityLater(after: after) }
            return
        }
        activityLater?.cancel(); activityLater = nil
        lastActivity = Date(); lastActivityKey = key; lastActivitySay = say; lastActivityLook = look
        // (0.56.0, power P1) why it went: the same decision, named (`ActivityCause.of`)
        BatteryLog.shared.activityUpdate(cause: ActivityCause.of(change, near: near, sinceLast: since, refreshDue: refresh))
        let stale: Date = Date().addingTimeInterval(LiveStale.after(secondsToStop: toStop))
        Task { await activity.update(ActivityContent(state: s, staleDate: stale)) }
    }

    /// (0.42.12) The lock screen is near the stop: awake or ringing, the stop within 5 minutes; at a change, the next
    /// ride within 5 minutes (`ActivityCadence.near`).
    private var activityNear: Bool {
        switch phase {
        case .sleeping: return ActivityCadence.near(secondsToStop: (legArrival ?? legTo).map { $0.timeIntervalSinceNow }, awake: false)
        case .transfer:
            let next = changeListed().map(\.departure).filter { $0 > Date() }.min() ?? changePlanned?.departure
            return ActivityCadence.near(secondsToStop: next.map { $0.timeIntervalSinceNow }, awake: false)
        default: return true
        }
    }

    /// A change held back: it goes then (with whatever changed meanwhile).
    private func pushActivityLater(after seconds: TimeInterval) {
        guard activityLater == nil else { return }
        activityLater = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(1, seconds) * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.activityLater = nil
            self.pushActivity(force: false)
        }
    }

    /// Settings → Reset everything.
    func resetAll() {
        if isRiding { endTrip() }
        let d = UserDefaults.standard
        for k in ["busKm", "trainKm", "ringAtStop", "announce", "movingStation", "autoStart", "sound", "pauseMusic", "autoHome", "kmMem", "dir", "dirAt", "autoHomeDay", "quietWhenInUse", "headphonesOnly", "outLoudLater", "backupMinutes", RideGPS.settingKey] { d.removeObject(forKey: k) }
        BatteryLog.shared.clear(); BatteryLog.shared.flush()          // (the battery and data log too)
        busKm = 2; trainKm = 5; ringAtStop = true; announce = true; movingStation = true; autoStart = true
        soundKind = .steam; pauseMusic = false; autoHome = true; quietWhenInUse = true; headphonesOnly = true; outLoudLater = false; kmMem = [:]; lastScore = nil
        direction = Self.savedDirection()
        Ratings.shared.reset(); ScoreBook.shared.reset(); TravelLogStore.shared.reset(); WatchStore.shared.reset(); StopsStore.shared.reset(); LineWatchStore.shared.reset()
        music.disconnectSpotify(); music.source = .off
    }

    /// Settings → "Preview on the lock screen": a made-up trip for a minute, so you can see how it looks.
    func previewActivity() {
        guard ActivityAuthorizationInfo().areActivitiesEnabled, activity == nil else { return }
        let now = Date(), home = direction == .home
        let song = music.song
        // (on the corridor today's bus 306 home and Intercity to Breda; off it a bus to Home or your school: 0.24)
        let ride = RoleWords.current.previewRide(home: home)
        let stop = home ? Place.home.spoken : RoleSnapshot.corridor != nil ? Place.breda.spoken : Place.school.spoken
        let s = TripAttributes.ContentState(
            legTitle: ride.legTitle, isTrain: ride.isTrain, distanceText: Fmt.distance(ride.metres),
            arrival: now.addingTimeInterval(ride.arrivalMinutes * 60), finalName: finalName,
            nextText: ride.nextText, awake: false, goingHome: home,
            kicker: "NOW RIDING", stopName: stop, progress: 0.15,
            legFrom: now.addingTimeInterval(-4 * 60), legTo: now.addingTimeInterval(ride.legEndMinutes * 60),
            song: song?.title ?? "Your song", artist: song?.artist ?? "The artist", songPlaying: true, musicApp: song?.app ?? "Spotify",
            vehicle: ride.isTrain ? VehicleKind.ic.rawValue : VehicleKind.bus.rawValue, line: ride.line)
        guard let a = try? Activity.request(attributes: TripAttributes(routeName: "Preview"), content: ActivityContent(state: s, staleDate: nil), pushType: nil) else { return }
        Task {
            // the vehicle drives along, so you can see it move
            for p in [0.35, 0.55, 0.75, 0.95] {
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                var n = s; n.progress = p
                n.distanceText = Fmt.distance(ride.metres * (1 - p))
                await a.update(ActivityContent(state: n, staleDate: nil))
            }
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            await a.end(nil, dismissalPolicy: .immediate)
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// MARK: - travel core (S1b)

extension TripManager {
    /// (travel S1b, SPEC 3.4) The ride's snapshot to the travel core, at every new prediction, answer, vehicle and phase
    /// and before the Live Activity is built: the frame is what the dock row, the Live Activity and the switch notice
    /// show. The alarm, the wake-up, the backup and GPS keep going by their own values.
    func sendTravel(now: Date = Date()) {
        runTravel(TravelHost.shared.send(.ride(travelSnapshot(now: now))))
        sendChange(now: now)                              // (travel S3a) the change ahead on the same beat (SPEC 3.4)
    }

    /// (travel S1u) The core's effects for the ride, through the existing paths: `adoptWayOn` (U3) runs "Do this" for
    /// that offer just after this (never inside the didSet or the step that sent the snapshot); `notice` (the wake-up
    /// moved) is posted.
    private func runTravel(_ fx: [TC.Effect]) {
        for e in fx {
            switch e {
            case .adoptWayOn(_, _, let vehicleKey, let stopKey, _, _):
                wayOnPending = stopKey
                Task { @MainActor [weak self] in
                    self?.adoptWayOn(vehicleKey: vehicleKey, stopKey: stopKey)
                }
            case .notice(_, let kind, let title, let body):
                if kind == TC.Ride.wayOnKind { wayOnNotice(title: title, body: body) }
            case .outcome(let toLeg, let outcome, let plannedKey, _):
                recordChange(toLeg: toLeg, outcome: outcome, plannedKey: plannedKey, line: vehicle?.line ?? "")
            default:
                break
            }
        }
    }

    /// (travel S4 carry-over, S3b F5) How the change to this leg went, into your change odds: from the core's `.outcome`
    /// (SPEC 4.8, change-22), else `noteBoarding`'s own reading when the core told none (the leg under way without a
    /// vehicle the core knows, or no telling): once per change either way (`changeToRecord`). Only the change to this
    /// leg (`toLeg` 1-based) against the plan's own ride for it; "took another" is not counted. True: recorded or
    /// logged here.
    @discardableResult
    private func recordChange(toLeg: Int, outcome: String, plannedKey: String, line: String) -> Bool {
        guard !demo, index > 0, index + 1 == toLeg, changeToRecord, let a = changeArrived, let l = leg,
              let p = route?.planned?[safe: index], p.tripId == plannedKey else { return false }
        changeToRecord = false
        if outcome == TC.Change.tookAnother {
            rideLog("change · took another · \(a.fromLine) → \(line) at \(l.from.short): not counted")
            return true
        }
        guard outcome == TC.Change.made || outcome == TC.Change.missed else { return true }
        let ok: Bool = outcome == TC.Change.made
        HabitStore.shared.recordChange(from: a.fromLine, to: p.line, at: l.from.name, time: p.departure, made: ok)
        rideLog("change · \(ok ? "made it" : "missed it") · \(a.fromLine) → \(p.line) at \(l.from.short)")
        return true
    }

    /// (travel S1b, SPEC 4.3) The leg as the travel core takes it: every value with its owner and its own age, public
    /// stops only (your own position only as metres). No leg: an idle ride (the frame has none).
    func travelSnapshot(now: Date = Date()) -> TC.RideIn {
        let t: Double = now.timeIntervalSince1970
        guard let l = leg else {
            let none = TC.StopRef(name: "", key: "")
            return TC.RideIn(t: t, tz: TravelHost.tz(now), phase: .idle, leg: TC.RideIn.Leg(from: none, to: none, kind: .bus))
        }
        let planned: PlannedRide? = plannedRide(index)
        var phaseIn: TC.RideIn.Phase
        switch phase {
        case .idle: phaseIn = .idle
        case .finished: phaseIn = .ended
        case .transfer: phaseIn = .transfer
        case .sleeping, .awake, .alarm: phaseIn = waitingToBoard ? .boarding : .riding
        }
        let dep: Date? = planned?.departure ?? legFrom
        let legIn = TC.RideIn.Leg(from: Self.travelStop(l.from), to: Self.travelStop(l.to), kind: l.mode == .train ? .train : .bus,
                                  line: planned?.line ?? "", plannedTripId: planned?.tripId ?? "",
                                  plannedDep: dep?.timeIntervalSince1970, plannedArr: planned?.arrival?.timeIntervalSince1970,
                                  headsign: planned.map { Fmt.place($0.headsign) } ?? "")
        var r = TC.RideIn(t: t, tz: TravelHost.tz(now), phase: phaseIn, legNo: index, legCount: legs.count, leg: legIn)
        r.times = travelTimes(l)
        if let v = vehicle {
            let how: String = travelHow(v, times: r.times, now: now)
            r.vehicle = TravelSnap.vehicle(tripId: v.tripId, line: v.line, isTrain: v.isTrain, legIsTrain: l.mode == .train,
                                           legLine: legIn.line, headsign: headsign, how: how, times: r.times,
                                           overlaid: Transit.overlaid.has(v.tripId))
        }
        noteConfirmed(r.vehicle == nil ? nil : vehicle?.tripId, how: r.vehicle?.how, now: now)     // (travel S7, INV-32)
        r.cutAt = travelCutAt(l, planned: planned)
        if let owner = vehicleStopsOwner, !vehicleAllStops.isEmpty {
            // (travel S4) each call's metres along the vehicle's road and its timetable time, from its own trip answer
            // when that answer has these very calls; its times are per-stop live times when that answer is live
            let trip: LiveTrip? = alongTrip.flatMap { a in
                a.owner == owner && a.trip.stops.map(\.name) == vehicleAllStops.map(\.name) ? a.trip : nil
            }
            var list: [TC.RideIn.Call] = []
            for (i, s) in vehicleAllStops.enumerated() {
                let st: LiveTrip.Stop? = trip?.stops[i]
                let sched: Date? = st.flatMap { $0.scheduledArrival ?? $0.scheduled ?? $0.scheduledDeparture }
                list.append(Self.travelCall(s, alongM: trip?.metres(ofStop: i), sched: sched?.timeIntervalSince1970))
            }
            // (S4 review) without that answer, its calls' `arr` are the live times of the answer noteWakeTrip read for
            // it when that one was live: not counted late twice (`TravelSnap.callsLive`)
            let live: Bool = TravelSnap.callsLive(tripLive: trip?.live, usingSaved: usingSaved, owner: owner,
                                                  wakeOwner: wakeLiveOwner, wakeLive: wakeLive != nil, wakeSaved: wakeLiveSaved)
            r.calls = TC.RideIn.Calls(owner: owner, asOf: nil, origin: usingSaved ? .saved : .fetched, list: list, live: live)
        }
        r.anchor = travelAnchor(now: now)                 // (travel S4) the vehicle's own GPS along its road
        if !wakeRoute.isEmpty {
            r.alongM = travelAlong
            r.roadOwner = wakeLiveOwner
            r.roadM = wakeRoute.count >= 2 ? Geo.length(wakeRoute) : nil
        }
        r.straightM = distance
        r.startStraightM = maxDistance.flatMap { $0 > 200 ? $0 : nil }
        r.fixAcc = accuracy
        r.fixAge = lastFix.map { now.timeIntervalSince($0.timestamp) }
        r.speed = currentSpeed
        r.stopsLeft = stopsLeft(remaining: distance)
        if let owner = wakeLiveOwner, !etaStops.isEmpty { r.etaStops = TC.RideIn.EtaStops(owner: owner, list: etaStops) }
        if let n = nextStop, let owner = vehicleStopsOwner {
            r.nextStop = TC.RideIn.NextStop(owner: owner, name: n.name, at: n.arrival?.timeIntervalSince1970)
        }
        r.legacyArrival = shownArrival?.timeIntervalSince1970          // (only for the `ride truth` line)
        r.routeVersion = routeVersion
        r.choosing = max(1, choosing.count)
        r.stayOnTo = stayOnTo
        r.wayOn = travelWayOn(now: now)
        r.trip = travelTripIn                             // (travel S3a) the trip end's planned input (SPEC 4.9)
        // (travel S6b, logs-13) your metres from the leg's first stop: "Continue your trip" reads it from the frame
        r.fromBoardM = lastFix.map { $0.distance(from: CLLocation(latitude: l.from.coordinate.latitude,
                                                                   longitude: l.from.coordinate.longitude)) }
        return r
    }

    /// (travel S1c) NS's "ends early" for this leg's planned train, from its departure board as already read (no new
    /// ask), owned by the planned trip. (review) Kept for the leg once seen (`TravelSnap.keepCut`): the board stops
    /// listing the train once it has left, and a later read of it (the live link, friends, the planner) must not make
    /// the cut fall away mid-ride.
    private func travelCutAt(_ l: Leg, planned: PlannedRide?) -> TC.RideIn.CutAt? {
        guard let p = planned, p.isTrain, l.mode == .train, let code = NSStore.railCode(l.from) else { return nil }
        let when: Date = p.scheduled ?? p.departure
        let ns = NSStore.shared
        let fresh: TC.RideIn.CutAt? = TravelSnap.cutAt(ns.notices(code: code, num: p.num, planned: when), plannedTripId: p.tripId)
        let key: String = "\(index)|\(p.tripId)|\(Int(when.timeIntervalSince1970))"
        let k = TravelSnap.keepCut(fresh, listed: ns.lists(code: code, num: p.num, planned: when), key: key, kept: keptCut)
        keptCut = k.kept
        return k.cut
    }

    /// (travel S1c review) The vehicle was found by the matcher, not taken as the planned one by its times
    /// (`byTimetable`): friends see your trip from then on, as on main (`TravelSnap.shareMatched`).
    var foundByMatcher: Bool { !byTimetable }

    /// (travel S1u review, U3) How the vehicle you're on is known now (`TravelSnap.how`): by its own GPS, sure it's that
    /// one (`WrongBus.sure`: its GPS has fitted you 75 s, the newest fit at most 120 s old, as for "You're on the 154,
    /// not your 306"), or its own fresh live data at your stop; else by hand or by its times. Never "gps" for a pick
    /// judged by its times alone. Only the way on (`TC.Ride.wayOn`, `adoptWayOn`) reads more than "hand" of it.
    private func travelHow(_ v: Vehicle, times: [TC.TimeIn], now: Date) -> String {
        TravelSnap.how(byHand: pickedByHand, byTimetable: byTimetable,
                       ownGPS: WrongBus.sure(gpsRuns[v.tripId], split: false, now: now),
                       ownLive: TravelSnap.ownLive(times, owner: v.tripId, t: now.timeIntervalSince1970))
    }

    /// (travel S1u, U3) The way on offered from the calls of the vehicle you're on (`betterOffer`, off the plan),
    /// owned by the trip whose calls it was planned from; nil: none. The core finds its call itself (rule 13).
    /// (review) Only while you ride and the alarm isn't ringing (as Android): the core spends its once-per-leg adoption
    /// on it, which the host would refuse while it rings.
    /// Nor once the vehicle reaches that stop within a minute or has passed it (`TC.Ride.wayOnAhead`), nor when its own
    /// calls come within `TravelSnap.nearMiss` of the leg's stop (a stop under another name or across the road, where
    /// "it never gets there" may be wrong): those wait for "Do this".
    private func travelWayOn(now: Date) -> TC.RideIn.WayOn? {
        guard phase == .sleeping || phase == .awake, let l = leg else { return nil }
        guard let o = betterOffer, o.offPlan, !o.vehicleId.isEmpty,
              o.reachesAt.timeIntervalSince(now) > TC.Ride.wayOnAhead else { return nil }
        guard vehicleStopsOwner == o.vehicleId,
              !TravelSnap.passesNear(vehicleAllStops.map { GeoPoint($0.coordinate) }, stop: GeoPoint(l.to.coordinate))
        else { return nil }
        return TC.RideIn.WayOn(owner: o.vehicleId, name: o.stop.name, short: o.stop.short, key: o.stop.key,
                               lat: o.stop.coordinate.latitude, lon: o.stop.coordinate.longitude)
    }

    /// The times at your stop, each with its owner: the vehicle's own answer (live, else its timetable; from the copy
    /// saved on the phone: never live) and OVapi's trip update for it. The planner's arrival goes in the leg
    /// (`plannedArr`); the re-planned `legTo` before a vehicle is known never enters the frame (SPEC 4.3).
    /// Each is stamped with the index of your stop in the vehicle's calls (`TravelSnap.callIndex`: the same place, the
    /// same pass of it), so it binds to the call the core targets (SPEC 4.3 rules 4-5).
    private func travelTimes(_ l: Leg) -> [TC.TimeIn] {
        let wake: TravelSnap.Wake? = wakeLiveOwner.map { owner in
            TravelSnap.Wake(owner: owner, arrival: wakeLive?.arrival.timeIntervalSince1970, asOf: wakeLive?.at.timeIntervalSince1970,
                            saved: wakeLiveSaved, stop: wakeLiveStop)
        }
        // (travel S8b, INV-35) OVapi's time aged from the feed's own time (`ovFed`), never from when the ask came back;
        // else (no copy yet) as before
        var ov: TravelSnap.Ov?
        if let f = ovFed {
            ov = TravelSnap.Ov(owner: f.owner, arrival: f.fed.at.timeIntervalSince1970, asOf: f.fed.asOf.timeIntervalSince1970)
        } else if let o = ovLive, let owner = ovLiveOwner {
            ov = TravelSnap.Ov(owner: owner, arrival: o.arrival.timeIntervalSince1970, asOf: o.at.timeIntervalSince1970)
        }
        return TravelSnap.times(toKey: l.to.key, sched: etaSched?.timeIntervalSince1970, wake: wake, ov: ov,
                                callsOwner: vehicleStopsOwner, calls: vehicleAllStops.map { GeoPoint($0.coordinate) })
    }

    /// A public stop as the core takes it.
    nonisolated static func travelStop(_ p: Place) -> TC.StopRef {
        TC.StopRef(name: p.name, short: p.short, spoken: p.spoken, key: p.key, lat: p.coordinate.latitude, lon: p.coordinate.longitude)
    }

    /// One call of the vehicle: its stop and its time there; (travel S4) its metres along the vehicle's road and its
    /// timetable time, when known.
    nonisolated static func travelCall(_ s: TripStop, alongM: Double? = nil, sched: Double? = nil) -> TC.RideIn.Call {
        let lat: Double = s.coordinate.latitude, lon: Double = s.coordinate.longitude
        let key: String = "c:\(s.name)|\(String(format: "%.5f,%.5f", lat, lon))"
        return TC.RideIn.Call(name: s.name, key: key, lat: lat, lon: lon, arr: s.arrival?.timeIntervalSince1970, sched: sched,
                              alongM: alongM)
    }

    /// (travel S4, SPEC 4.10) The vehicle's own GPS fix (OVapi's, NS's for a train) put on its own road, the same road
    /// its calls' metres count along: its owner, its metres and the fix's own time. Put on the road once per fix (no new
    /// ask: the fixes the positions feed already has). Nil: no usable fix, or not on its road.
    private func travelAnchor(now: Date) -> TC.RideIn.Anchor? {
        guard let a = alongTrip, a.owner == vehicle?.tripId, let f = RealPositionsStore.shared.fix(for: a.owner, now: now) else { return nil }
        if let k = alongFix, k.owner == a.owner, k.at == f.at {
            return TC.RideIn.Anchor(owner: a.owner, alongM: k.metres, asOf: f.at.timeIntervalSince1970)
        }
        guard let p = a.trip.gpsPlace(f, now: now) else { return nil }
        alongFix = (owner: a.owner, at: f.at, metres: p.raw)
        return TC.RideIn.Anchor(owner: a.owner, alongM: p.raw, asOf: f.at.timeIntervalSince1970)
    }

    // MARK: travel S3a: the change ahead (SPEC 4.8, 4.9)

    /// (travel S3a) The change ahead as the core takes it: leg `index + 1`'s planned ride and the rides offered for it
    /// (the change guide's list, the `refreshEta` re-plan answer, the next stop's departures at a change, a ride picked
    /// at the change), with absolute times and their own ages. On the last leg `isLastLeg` (no change ahead). Nil: no
    /// trip, or the demo.
    func changeSnapshot(now: Date = Date()) -> TC.ChangeIn? {
        guard !demo, phase != .idle, index < legs.count else { return nil }
        let t: Double = now.timeIntervalSince1970
        let tz: Int = TravelHost.tz(now)
        // (travel S7, INV-29, change-13) the itinerary version it is made for (built and sent at once here: the current one)
        let version: Int? = TravelHost.shared.frame.itinerary?.version
        guard index + 1 < legs.count, let n = legs[safe: index + 1] else {
            return TC.ChangeIn(t: t, tz: tz, nextLeg: index + 1, legCount: legs.count, isLastLeg: true, planned: nil,
                               version: version)
        }
        let original: PlannedRide? = route?.planned?[safe: index + 1]
        let pick: Ride? = legPick.flatMap { $0.leg == index + 1 ? $0.ride : nil }
        var planned: TC.ChangeIn.Ride?
        if let p = original {
            planned = changePlanned(p, leg: n, now: now)
        } else if let r = next {
            planned = changeOption(r, leg: n, asOf: nextOptionsAt)
        }
        guard var pl = planned else { return nil }
        // the next leg is the last: its planned arrival is the trip's (the trip end, INV-36)
        if pl.arrSched == nil, index + 2 == legs.count { pl.arrSched = tripLastArr }
        var c = TC.ChangeIn(t: t, tz: tz, nextLeg: index + 1, legCount: legs.count, planned: pl, version: version)
        c.arrive = changeArrive(now: now)
        // (S3a review, as Android) the time you need at the change, the guide's own: the core offers instead only a ride
        // you make with it, so its first row is the guide's Switch target
        c.walkS = ChangeGuide.needS(walk: changeWalkMin(key: pl.key), learned: Habits.changeMinutes(HabitStore.shared.book))
        c.options = changeOptions(leg: n, pick: pick)
        c.switchedTo = pick.map(\.tripId)
        // (travel S3b, SPEC 4.7, 4.8) the next ride's own GPS against its stop, you at the change and your walk
        let own: (left: Bool?, age: Double?) = changeOwnGps(pl.key, now: now)
        c.planned?.ownGpsLeft = own.left
        c.planned?.ownGpsAgeS = own.age
        c.you = changeYou(stop: n.from, now: now)
        c.walk = Self.walkIn()
        // (travel S3b review, change-22) a Switch rewrote this leg onto the ride you chose: told to the core (`switchedTo`),
        // so its outcome is "took another", as `noteBoarding` records it
        return TravelSnap.switched(c, switchedLeg: changeSwitched?.leg, switchedKey: changeSwitched?.key)
    }

    /// (travel S3b, SPEC 4.7) Your walk as `WalkPlan.mine` takes it: your learned speed, its walks, the planner's speed.
    static func walkIn() -> TC.WalkIn {
        let b: HabitBook = HabitStore.shared.book
        return TC.WalkIn(speedMps: Habits.walkSpeed(b), walks: b.walks.count,
                         plannerSpeedMps: HabitStore.pedestrianSpeed() ?? Habits.plannerWalk)
    }

    /// (travel S3b) The next ride's own GPS at the change (`plannedSeen`): past its stop (true), at or before it (false),
    /// and how old that fix is; nil, nil: none that places it.
    private func changeOwnGps(_ id: String, now: Date) -> (left: Bool?, age: Double?) {
        guard phase == .transfer, let f = RealPositionsStore.shared.fix(for: id) else { return (nil, nil) }
        let age: Double = now.timeIntervalSince(f.at)
        switch plannedSeen(id) {
        case .gone: return (true, age)
        case .notLeft: return (false, age)
        case .none: return (nil, nil)
        }
    }

    /// (travel S3b, SPEC 4.8 `you`) At the change: how far you are from the next ride's stop (a fix at most 2 minutes
    /// old and good to 150 m), whether you are going toward it (20 m nearer than half a minute before), and the ride
    /// the next leg's look has you moving with. On the way: you, nothing known yet (the core calls by your arrival).
    private func changeYou(stop: Place, now: Date) -> TC.ChangeIn.You {
        guard phase == .transfer else { return TC.ChangeIn.You() }
        let p = CLLocation(latitude: stop.coordinate.latitude, longitude: stop.coordinate.longitude)
        var metres: Double?
        if let f = lastFix, now.timeIntervalSince(f.timestamp) < 120, f.horizontalAccuracy >= 0, f.horizontalAccuracy < 150 {
            metres = f.distance(from: p)
        }
        var toward = false
        if let m = metres, let before = samples.last(where: { now.timeIntervalSince($0.timestamp) >= 30 && now.timeIntervalSince($0.timestamp) < 90 }),
           before.horizontalAccuracy >= 0, before.horizontalAccuracy < 150 {
            toward = before.distance(from: p) - m >= 20
        }
        return TC.ChangeIn.You(metresToStop: metres, movingToward: toward, movingWithKey: movingWithNext(now: now))
    }

    /// (travel S3a) The planned walk at the change, minutes: the ride picked at the change, else the held ride of the
    /// next ride's key, else `refreshEta`'s.
    private func changeWalkMin(key: String) -> Int {
        let pick: Ride? = legPick.flatMap { $0.leg == index + 1 ? $0.ride : nil }
        return max(0, pick?.walkBefore ?? changePool().first(where: { $0.ride.tripId == key })?.ride.walkBefore ?? next?.walkBefore ?? 0)
    }

    /// (travel S3a, SPEC 4.9) The trip input of the ride snapshot: the planned trip's arrival at the last stop and the
    /// walk after it. Nil: no planned trip.
    var travelTripIn: TC.TripIn? {
        guard !demo, route != nil else { return nil }
        return TC.TripIn(lastArr: tripLastArr, walkAfterS: tripWalkAfterS)
    }

    /// (travel S3a) The planned trip's arrival at its last stop (station kind).
    private var tripLastArr: Double? {
        (route?.plannedEnd ?? plannedRide(legs.count - 1)?.arrival)?.timeIntervalSince1970
    }

    /// (travel S3b, change-17, INV-16) The change section's choices and Faster are shown only while the frame shows the
    /// change (not once leg k+1 is boarded, not on the last leg, not when the ride doesn't call at its stop) and you are
    /// not on the next ride already (made: `frame.change.choices` is empty then).
    var changeShown: Bool {
        guard index + 1 < legs.count else { return false }
        guard let c = frameChange else { return true }
        return c.showChange && c.call != TC.Change.made
    }

    /// (travel S3b) The frame's next ride is gone: missed or cancelled (the screens offer the first ride instead).
    nonisolated static func changeGone(_ c: TC.ChangeFrame) -> Bool {
        c.call == TC.Change.missed || c.call == TC.Change.cancelled
    }

    /// (travel S3a) The change of the frame after the leg you're on (`fromLeg` is that leg, 1-based); nil otherwise.
    var frameChange: TC.ChangeFrame? {
        guard let c = TravelHost.shared.frame.change, c.fromLeg == index + 1 else { return nil }
        return c
    }

    /// (travel S3b, parity with Android's `TravelScreens.nextDep`) The next ride's lateness as the live page takes it
    /// (`TC.Project.pageLate`): 0 ("on time") only from a live time, a lent or late one only when not 0; none when it is
    /// not counted down (missed, cancelled, look out, maybe, made).
    var frameNextLate: Int? {
        guard let c = frameChange, c.showChange, c.counted, let d = c.ride.dep else { return nil }
        return TC.Project.pageLate(TC.Project.shareLate(d), live: d.source == .live)
    }

    /// (travel S3a, INV-13) The next ride every surface shows (`TC.Project.next`): its departure only while pending.
    var frameNext: TC.Project.Next? {
        guard frameChange != nil else { return nil }
        return TC.Project.next(TravelHost.shared.frame)
    }

    /// (travel S3a, INV-13, INV-36) What friends, the live link and the tabs show at a change (`TC.Project.legsS3a`):
    /// the next ride's departure (pending only) and the trip end at the door.
    var frameLegs: TC.Project.LegsS3a { TC.Project.legsS3a(TravelHost.shared.frame) }

    /// (travel S3a, INV-36) The trip end at the last stop (station kind) and at the door (`frame.trip`).
    var frameTripEnd: Date? { TravelHost.shared.frame.trip?.end.map { Date(timeIntervalSince1970: Double($0.at)) } }
    var frameDoorEnd: Date? { TravelHost.shared.frame.trip?.doorEnd.map { Date(timeIntervalSince1970: Double($0)) } }

    /// (travel S3a, INV-13) The ride the screens offer at the change (the Go to card, the dock): the frame's next ride
    /// while pending; a missed one is never offered: the first ride offered instead then (`instead`, the core's order).
    private var frameOffered: (key: String, line: String, kind: TC.Kind, dep: TC.TimeView, arr: TC.TimeView?)? {
        guard let c = frameChange, c.showChange else { return nil }
        if Self.changeGone(c) {
            guard let i = c.instead.first else { return nil }
            return (i.key, i.line, i.kind, i.dep, i.arr)
        }
        guard let d = c.ride.dep else { return nil }
        return (c.ride.key, c.ride.line, c.ride.kind, d, c.ride.arr)
    }

    /// (travel S3a, INV-13) The next ride as the screens show it (`frameOffered`) with its own times; the app's ride of
    /// that key for its platform, number and walk. Nil: no change part, or none to offer.
    var frameNextRide: Ride? {
        guard let x = frameOffered else { return nil }
        let held: Ride? = changePool().first(where: { $0.ride.tripId == x.key })?.ride
        let l: Leg? = legs[safe: index + 1]
        let d: TC.TimeView = x.dep
        let dep = Date(timeIntervalSince1970: Double(d.at))
        let sched = Date(timeIntervalSince1970: Double(d.scheduled ?? d.at))
        let arr: Date = x.arr.map { Date(timeIntervalSince1970: Double($0.at)) } ?? held?.arrival ?? dep
        let schedArr: Date = x.arr.map { Date(timeIntervalSince1970: Double($0.scheduled ?? $0.at)) } ?? held?.scheduledArrival ?? arr
        let train: Bool = x.kind == .train
        let p: PlannedRide? = plannedRide(index + 1).flatMap { $0.tripId == x.key ? $0 : nil }
        let name: String = held?.name ?? (train ? Transit.trainLabel(x.line) : x.line)
        let fromStop: String = held?.fromStop ?? l?.from.name ?? ""
        let fromId: String = held?.fromId ?? l?.from.key ?? ""
        let toStop: String = held?.toStop ?? l?.to.name ?? ""
        let platform: String? = held?.platform ?? p?.platform
        let walkS: Int = frameChange?.walkS ?? 0
        let walk: Int = held?.walkBefore ?? walkS / 60
        let num: String = held?.num ?? p?.num ?? ""
        let headsign: String = held?.headsign ?? p?.headsign ?? ""
        let planPlatform: String? = held?.plannedPlatform ?? p?.platform
        let fromLat: Double? = held?.fromLat ?? l?.from.coordinate.latitude
        let fromLon: Double? = held?.fromLon ?? l?.from.coordinate.longitude
        let toLat: Double? = held?.toLat ?? l?.to.coordinate.latitude
        let toLon: Double? = held?.toLon ?? l?.to.coordinate.longitude
        return Ride(tripId: x.key, line: x.line, name: name, isTrain: train, departure: dep, scheduledDeparture: sched,
                    arrival: arr, scheduledArrival: schedArr, fromStop: fromStop, fromId: fromId, toStop: toStop,
                    platform: platform, live: d.live, cancelled: held?.cancelled ?? false, walkBefore: walk, num: num,
                    headsign: headsign, plannedPlatform: planPlatform, fromLat: fromLat, fromLon: fromLon, toLat: toLat,
                    toLon: toLon)
    }

    /// (travel S3a, INV-36) A planned door-to-door trip's end at the door as the screens show it: while it is the trip
    /// running (the same rides), the frame's door end; else its own. (travel S8b, live-4, INV-34) Before you are on a
    /// trip: the docked one's end as the core says it (`frame.fed`, `DockLook.end`), any other its own.
    func doorEnd(of t: DoorTrip) -> Date {
        if phase == .idle {
            let f: TC.Frame = TravelHost.shared.frame
            let e: Double = DockLook.end(trip: t.key, end: t.end.timeIntervalSince1970, dockKey: f.dock?.tripKey, fed: f.fed)
            return Date(timeIntervalSince1970: e)
        }
        guard let d = frameDoorEnd, let p = route?.planned, p.count == t.rides.count,
              zip(p, t.rides).allSatisfy({ $0.tripId == $1.tripId }) else { return t.end }
        return d
    }

    /// (travel S3a) The arrival at the next leg's end of `frameNextRide` (the frame's own time).
    var frameNextArr: Date? {
        frameOffered?.arr.map { Date(timeIntervalSince1970: Double($0.at)) }
    }

    /// (travel S3a, INV-13) The change guide as the screens show it: only while it goes by the frame's next ride (the
    /// guide's planned ride is the frame's); before the first change part, as it is.
    var frameGuide: ChangeGuide.Guide? {
        guard let g = changeGuide else { return nil }
        guard let c = frameChange else { return g }
        return (g.planned?.tripId ?? g.target.tripId) == c.ride.key ? g : nil
    }

    /// (travel S3a, SPEC 3.4) The core's change, with each ride snapshot (`sendTravel`) and at each change-guide refresh
    /// (`updateChangeGuide`: a `refreshEta` answer, the next-leg loop at a change). No new timer: it rides on those.
    func sendChange(now: Date = Date()) {
        guard let c = changeSnapshot(now: now) else { return }
        runTravel(TravelHost.shared.send(.change(c)))
    }

    /// (travel S3a, SPEC 4.9) The planned trip's walk after its last ride (the chosen trip's `end − last.arrival`, as the
    /// ride tabs and the chosen trip said it), seconds; nil when the trip isn't the chosen one.
    private var tripWalkAfterS: Double? {
        guard let c = GoStore.shared.chosen, let p = route?.planned, c.rides.count == p.count,
              zip(c.rides, p).allSatisfy({ $0.tripId == $1.tripId }) else { return nil }
        return Double(c.walkAfter * 60)
    }

    /// (travel S3a) When you're at the change: when you got off (`off`, the window stays there); else leg k's arrival
    /// in the frame, else the shown one.
    private func changeArrive(now: Date) -> TC.ChangeIn.Arrive? {
        if phase == .transfer {
            let at: Date = changeSince ?? now
            return TC.ChangeIn.Arrive(at: at.timeIntervalSince1970, off: true)
        }
        // (travel S3b, change-16) fresh only from the ride's own GPS (its age here) or the frame's live arrival (the core
        // reads that from the ride frame itself), never from "a vehicle is known"
        let gpsAge: Double? = vehicle.flatMap { RealPositionsStore.shared.fix(for: $0.tripId, now: now) }.map { now.timeIntervalSince($0.at) }
        if let a = TravelHost.shared.frame.ride?.arrival {
            return TC.ChangeIn.Arrive(at: Double(a.at), gpsAgeS: gpsAge)
        }
        return shownArrival.map { TC.ChangeIn.Arrive(at: $0.timeIntervalSince1970, gpsAgeS: gpsAge) }
    }

    /// (travel S3a) The rides the app holds for the next leg, each with when it was had: the ride picked at the change,
    /// the `refreshEta` answer, the next stop's departures at a change.
    private func changePool() -> [(ride: Ride, asOf: Date?)] {
        var out: [(ride: Ride, asOf: Date?)] = []
        if let p = legPick, p.leg == index + 1 { out.append((p.ride, nextOptionsAt)) }
        if let n = next { out.append((n, nextOptionsAt)) }
        out += nextOptions.map { ($0, nextOptionsAt) }
        if phase == .transfer { out += upcoming.map { ($0.trip.first, upcomingAsOf) } }
        return out
    }

    /// (travel S3a) A stop of the change as the core takes it.
    nonisolated static func changeStop(_ s: TC.StopRef) -> TC.ChangeIn.Stop {
        TC.ChangeIn.Stop(name: s.name, short: s.short, key: s.key)
    }

    /// (travel S3a) The planned ride of the next leg with every time the app has for it: its own saved answer, NS's board
    /// for a train, the rides the app holds; the plan's time as the plan.
    private func changePlanned(_ p: PlannedRide, leg n: Leg, now: Date) -> TC.ChangeIn.Ride {
        let from: TC.StopRef = Self.travelStop(n.from)
        var dep: [TC.TimeIn] = []
        var arr: [TC.TimeIn] = []
        if let sr = RideCacheStore.shared.ride(p.tripId, trip: tripStart),
           let k = RideCache.stop(near: GeoPoint(n.from.coordinate), in: sr), let d = sr.stops[k].departure ?? sr.stops[k].arrival {
            let sched: Double? = (sr.stops[k].scheduled ?? p.scheduled)?.timeIntervalSince1970
            dep.append(Self.changeTime(p.tripId, stop: from.key, at: d.timeIntervalSince1970, sched: sched, kind: .dep, source: .transitous,
                                       asOf: sr.live ? sr.savedAt : nil))
        }
        if p.isTrain, let code = NSStore.railCode(n.from), let m = NSStore.shared.match(code, num: p.num, planned: p.scheduled ?? p.departure),
           let a = m.actual, let at = NSStore.shared.boardAt(code) {
            let feed: TC.TimeIn.Feed = code.hasPrefix("be:") ? .irail : .ns
            dep.append(Self.changeTime(p.tripId, stop: from.key, at: a.timeIntervalSince1970,
                                       sched: (m.planned ?? p.scheduled)?.timeIntervalSince1970, kind: .dep, source: feed, asOf: at))
        }
        let pool: [(ride: Ride, asOf: Date?)] = changePool()
        for x in pool where x.ride.tripId == p.tripId {
            let r: Ride = x.ride
            dep.append(Self.changeTime(p.tripId, stop: from.key, at: r.departure.timeIntervalSince1970,
                                       sched: r.scheduledDeparture.timeIntervalSince1970, kind: .dep, source: .transitous,
                                       asOf: r.live ? x.asOf : nil))
            arr.append(Self.changeTime(p.tripId, stop: Self.travelStop(n.to).key, at: r.arrival.timeIntervalSince1970,
                                       sched: r.scheduledArrival.timeIntervalSince1970, kind: .arr, source: .transitous,
                                       asOf: r.live ? x.asOf : nil))
        }
        let cancelled: Bool = pool.contains { $0.ride.tripId == p.tripId && $0.ride.cancelled }
        return TC.ChangeIn.Ride(key: p.tripId, line: p.line, kind: p.isTrain ? .train : .bus, from: Self.changeStop(from),
                                depSched: (p.scheduled ?? p.departure).timeIntervalSince1970, depTimes: dep,
                                arrSched: p.arrival?.timeIntervalSince1970, arrTimes: arr, cancelled: cancelled,
                                callsAtLegEnd: true)
    }

    /// (travel S3a) A time of a ride at a stop: live with its own age (`asOf`), else its timetable's.
    nonisolated static func changeTime(_ owner: String, stop: String, at: Double, sched: Double?, kind: TC.TimeIn.Kind,
                                       source: TC.TimeIn.Feed, asOf: Date?) -> TC.TimeIn {
        guard let a = asOf else {
            let s: Double = sched ?? at
            return TC.TimeIn(owner: owner, stopKey: stop, at: s, scheduled: s, kind: kind, source: source, asOf: nil)
        }
        return TC.TimeIn(owner: owner, stopKey: stop, at: at, scheduled: sched, kind: kind, source: source,
                         asOf: a.timeIntervalSince1970)
    }

    /// (travel S3a) One ride the app holds for the next leg, as the core takes it.
    private func changeOption(_ r: Ride, leg n: Leg, asOf: Date?) -> TC.ChangeIn.Ride {
        let legFrom: TC.StopRef = Self.travelStop(n.from)
        let fromKey: String = r.fromId.isEmpty ? legFrom.key : r.fromId
        let from = TC.ChangeIn.Stop(name: r.fromStop.isEmpty ? legFrom.name : r.fromStop, key: fromKey)
        let dep: TC.TimeIn = Self.changeTime(r.tripId, stop: fromKey, at: r.departure.timeIntervalSince1970,
                                             sched: r.scheduledDeparture.timeIntervalSince1970, kind: .dep, source: .transitous,
                                             asOf: r.live ? asOf : nil)
        let arr: TC.TimeIn = Self.changeTime(r.tripId, stop: Self.travelStop(n.to).key, at: r.arrival.timeIntervalSince1970,
                                             sched: r.scheduledArrival.timeIntervalSince1970, kind: .arr, source: .transitous,
                                             asOf: r.live ? asOf : nil)
        return TC.ChangeIn.Ride(key: r.tripId, line: r.line, kind: r.isTrain ? .train : .bus, from: from,
                                depSched: r.scheduledDeparture.timeIntervalSince1970, depTimes: [dep],
                                arrSched: r.scheduledArrival.timeIntervalSince1970, arrTimes: [arr], cancelled: r.cancelled,
                                callsAtLegEnd: Self.callsAt(r, n.to))
    }

    /// (travel S3a) The rides offered for the next leg (each once, the freshest answer first), with whether each calls
    /// at the leg's end; the ride picked at the change always does.
    private func changeOptions(leg n: Leg, pick: Ride?) -> [TC.ChangeIn.Ride] {
        var out: [TC.ChangeIn.Ride] = []
        var seen = Set<String>()
        for x in changePool() where seen.insert(x.ride.tripId).inserted {
            var o: TC.ChangeIn.Ride = changeOption(x.ride, leg: n, asOf: x.asOf)
            if x.ride.tripId == pick?.tripId { o.callsAtLegEnd = true }
            out.append(o)
        }
        return out
    }

    /// (travel S3a) A ride gets to the leg's end: its own last stop within 400 m of it, else the same station name.
    nonisolated static func callsAt(_ r: Ride, _ to: Place) -> Bool {
        if let a = r.toLat, let o = r.toLon {
            return Geo.metres(GeoPoint(lat: a, lon: o), GeoPoint(to.coordinate)) <= 400
        }
        let k: String = TrainRules.stationKey(r.toStop)
        return !k.isEmpty && k == TrainRules.stationKey(to.name)
    }
}
