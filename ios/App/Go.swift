import CoreLocation
import MapKit
import SwiftUI
import UIKit
import UserNotifications

/// "Fastest trip", hands-free: one tap and it plans from where you are, shows what to take next and the walk there,
/// keeps watching the fastest way (late, early, cancelled, or something faster now: it tells you and switches to that
/// one by itself), and starts the trip by itself once you're on board. It stops on its own when you're on board, when
/// you're there, after three hours, or when you leave the screen.
@MainActor
final class GoStore: ObservableObject {
    static let shared = GoStore()
    static let maxHours = 3.0
    weak var trip: TripManager?

    @Published private(set) var isOpen = false { didSet { if oldValue != isOpen { syncDock(closing: !isOpen) } } }
    @Published private(set) var watching = false
    @Published private(set) var dest: Place = .home
    @Published private(set) var best: DoorTrip? {           // the one it's watching: the fastest you can still catch
        didSet {
            defer { syncDock() }            // (travel S5) the core's docked key follows, by its own record
            // (0.43.5) the docked departure follows its own bus's live time; another one doesn't move it
            guard docked, let b = best else { return }
            if dockedTrip == nil { dockedTrip = b.first.tripId; dockedDeparture = b.first.departure }
            else if b.first.tripId == dockedTrip { dockedDeparture = b.first.departure }
        }
    }
    /// (0.43.5) Made small: the trip docked in the bar at the bottom (`TripDock`), over the home and Friends, while the
    /// same watching runs on. Tap the bar for the whole screen again; a trip that starts takes the screen by itself.
    @Published private(set) var docked = false
    /// The departure that was docked, to tell when it has gone (`TripDock.State.gone`).
    @Published private(set) var dockedDeparture: Date?
    private var dockedTrip: String?
    /// (power P2, 1.1) The dock holds a trip of its own (`LookEnd`).
    var hasDockedTrip: Bool { dockedTrip != nil }
    /// The whole Fastest trip screen is in front (open and not docked).
    var fullScreen: Bool { isOpen && !docked }
    /// (0.49.0, overhaul 3.3) Opened from the Trips tab's "Stops around you" only to look: nothing taken yet. Closing it
    /// then closes it (`OpenTrip.onClose`): no trip you didn't pick is left in the dock. Taking one ends the looking.
    @Published private(set) var browsing = false
    @Published private(set) var others: [DoorTrip] = []
    /// (0.54.23) Every way of the last answer, for the chosen trip page's other times of the same lines (`others` keeps
    /// the five soonest, which are mostly other lines). Shown only: nothing watches it.
    @Published private(set) var sameWays: [DoorTrip] = []
    /// The ride you chose in Plan (0.20.2): shown and watched as your trip instead of the fastest, found again in each
    /// answer by its whole `TripKey` (travel S5, SPEC 4.11: never another itinerary with the same first ride); something
    /// faster is only a note. Missing from an answer (a via trip the answers never hold, plan-7) it is kept and its own
    /// trip asked (`want`); it goes only by its own times (left) or a cancellation. Nil: it picks the fastest, as before.
    @Published private(set) var chosen: DoorTrip? { didSet { syncDock() } }
    /// (0.40) The ride was taken from "From <stop>" (`chooseDeparture`).
    private var chosenByHand = false
    /// (travel S5) How the next change of the core's docked TripKey (`TC.Dock`) came: the record the core gets with it
    /// (Take, By train, a choice, Take next, Watch again; else a switch by this store's own rule, and why).
    private var dockVerb: TC.Dock.Take = .switchTo
    private var dockWhy = "dock follows"
    private var toldBeats: Set<String> = []                  // "Faster:" noted for these rides (once each)
    @Published private(set) var error: String?
    @Published private(set) var updated: Date?
    @Published private(set) var notes: [Note] = []           // what it told you, newest first
    @Published private(set) var arrived = false
    @Published private(set) var seen: Vehicle? {             // looks like you're on this one (checking)
        didSet { if oldValue != nil || seen != nil { boardingSign() } }
    }
    @Published private(set) var onBoard: Vehicle? {          // you're on this one already: the plan starts from it
        didSet { if oldValue != nil || onBoard != nil { boardingSign() } }
    }
    @Published private(set) var lookingOnBoard = false {     // just opened: checking whether you're on a bus or train
        didSet { if oldValue || lookingOnBoard { boardingSign() } }
    }
    @Published private(set) var movingUnknown = false {      // going at train or bus speed, but which one isn't clear yet
        didSet { if oldValue || movingUnknown { boardingSign() } }
    }
    @Published private(set) var slow = false                 // the answer is taking long (a slow connection)
    /// What's on screen is its last answer, saved as of then, while it asks again (nil: a live answer, or nothing).
    /// Shown as "as of 08:12 · checking again…"; it never tells you anything about it, nor starts your trip from it.
    @Published private(set) var asOf: Date?
    /// Its last answer per destination, saved in `<Caches>/answers` with where it was asked.
    struct SavedGo: Codable { let trips: [DoorTrip]; let lat: Double; let lon: Double }      // "go|<destination>"
    private var why: String?                                 // why the last look found nothing
    private var looks = 0                                    // the looks for the ways from here, numbered
    private var shownLook = 0                                // the look whose answer is on screen: an older one never replaces it
    private var firstOnly = false                            // what's on screen is a first answer, from before the rest was in
    private var seed: [DoorTrip] = []                        // the home screen's trips from here, to start with
    @Published private(set) var here: CLLocation?
    @Published private(set) var demo = false                 // pretend buses, to try it at home
    private var demoTask: Task<Void, Never>?
    private var look: Task<Void, Never>?                      // the "are you on board?" look, beside the planning
    private var lookRunning = false
    struct Note: Identifiable, Equatable {
        let id = UUID()
        let at: Date
        let text: String
    }

    private var fallback: CLLocation?
    private var loop: Task<Void, Never>?
    private var detect: Task<Void, Never>?
    private var since = Date()
    private var told: [String: Int] = [:]          // a ride's trip id → the delay you were last told about
    private var toldEnd: Date?                       // the arrival you were last told about
    private var missed: (trip: DoorTrip, at: Date)?  // the one you were catching left: tell, unless you turn out to be on it
    private var fedIds: Set<String> = []             // (0.54.24) first rides whose live time is OVapi's trip updates'
    private var fedAt: [String: Date] = [:]          // (travel S6a, dock-6) the feed's own time of each fed live time
    private var fedTime: [String: Date] = [:]        // (power P2 review) each fed live time itself (its `fedAt` says if live)
    private var liveLast: (key: String, metres: Double, at: Date, toward: Bool)?   // (travel S6a) the dock machine's last step
    private var posted: [String] = []                // its notifications, so only the newest stays

    // MARK: open and close

    /// Open the screen and start watching the way to `d`.
    /// `seed`: trips from where you are that the home screen just found: on screen at once, then looked up again.
    /// `planKey`: it's for a trip you planned (`schoolKey`, `arriveKey`), opened by hand or by itself: once it's closed,
    /// it doesn't open by itself for that trip again.
    /// `chosen`: the option you picked in Plan: that one is your trip while it's still to catch (with `seed`, Plan's
    /// options, on screen at once, a Be there by too).
    /// (0.45.0) `docked`: every way in docks the trip at the bottom now (the home's chips, Siri, the morning's Go, a
    /// planned trip opening by itself); a tap on the dock opens it.
    /// (travel S5) `how`: the handoff that docks it (Take, By train), the core's record of the docked key.
    func open(to d: Place, from loc: CLLocation?, deadline dl: Date? = nil, label: String? = nil, planKey: String? = nil, seed: [DoorTrip] = [],
              chosen c: DoorTrip? = nil, docked dk: Bool = true, how: TC.Dock.Take = .take) {
        dockVerb = how
        browsing = false
        avoidTrains = []
        docked = dk
        dockedDeparture = c?.first.departure; dockedTrip = c?.first.tripId
        fallback = loc
        self.seed = dl == nil || c != nil ? seed : []
        chosen = c
        chosenByHand = false
        deadline = dl; deadlineLabel = label; self.planKey = planKey
        isOpen = true
        begin(d)
    }

    /// (0.49.0) The stops around you from the Trips tab: the trip there opened over the tabs (watched, as any open trip),
    /// marked as only looked at until you take one.
    func openToLook(to d: Place, from loc: CLLocation?, seed: [DoorTrip] = []) {
        open(to: d, from: loc, seed: seed, docked: false)
        browsing = true
    }

    /// A trip you planned (a class, a Be there by time): be there by this, leaving as late as possible.
    @Published private(set) var deadline: Date?
    @Published private(set) var deadlineLabel: String?     // "your 09:00 class"
    private var planKey: String?                             // opened for this planned trip: closing it means not by itself again

    /// The planned trips' keys: your first class that day, and a Be there by (or Leave at) plan.
    static func schoolKey(_ classStart: Date) -> String { "school-\(Fmt.ymd.string(from: classStart))" }
    static func arriveKey(_ a: PlannedTrip) -> String { "arrive-\(a.date)-\(a.time)\(a.leaving ? "-leave" : "")" }

    /// When it opens by itself for your next class: from when the alarm rings (or 45 minutes before you leave) until
    /// just after the first bus has left.
    static func schoolWindowOpen(_ n: SchoolAlarm.Day, now: Date) -> Bool {
        guard SchoolAlarm.shared.on, let l = n.leave, let t = n.trip else { return false }
        return now > min(l.addingTimeInterval(-45 * 60), n.alarm ?? l) && now < t.first.departure.addingTimeInterval(5 * 60)
    }
    /// When it opens by itself (0.20.7, `autoGo`): from 20 minutes before you leave (not from the alarm: you'd watch for
    /// an hour behind the morning screen) until just after the first bus has left. The window above stays for the card.
    static func schoolAutoOpen(_ n: SchoolAlarm.Day, now: Date) -> Bool {
        guard SchoolAlarm.shared.on, let l = n.leave, let t = n.trip else { return false }
        return GoPace.autoOpen(leave: l, firstDeparture: t.first.departure, now: now)
    }
    /// …and for a Be there by plan from 20 minutes before you leave (a Leave at plan: a quarter of an hour).
    static func arriveAutoOpen(_ a: PlannedTrip, chosen: DoorTrip?, now: Date) -> Bool {
        guard a.when != nil, let t = chosen else { return false }
        return GoPace.autoOpen(leave: t.start, firstDeparture: t.first.departure, now: now, lead: a.leaving ? 15 * 60 : GoPace.autoOpenLead)
    }
    /// …and for a Be there by plan: from 45 minutes before you leave (a Leave at plan: a quarter of an hour) until just
    /// after its first bus has left.
    static func arriveWindowOpen(_ a: PlannedTrip, chosen: DoorTrip?, now: Date) -> Bool {
        guard a.when != nil, let t = chosen else { return false }
        return now > t.start.addingTimeInterval(a.leaving ? -15 * 60 : -45 * 60) && now < t.first.departure.addingTimeInterval(5 * 60)
    }
    /// The key for one opened by hand for your class: only while it would open by itself for it (outside that, closing
    /// it tonight mustn't stop it opening by itself for tomorrow's class).
    static func schoolKeyIfDue(_ classStart: Date, now: Date) -> String? {
        guard let n = SchoolAlarm.shared.next, n.classStart == classStart, schoolWindowOpen(n, now: now) else { return nil }
        return schoolKey(classStart)
    }

    /// The app opened around the time to leave for a trip you planned: open this screen for it (once; not again after you
    /// close it).
    /// (0.47.0) `seed`, `chosen`: a trip planned by a train's time opens on its own way (the bus, the train, the bus).
    func openForPlan(to d: Place, from loc: CLLocation?, deadline dl: Date?, label: String?, key: String, seed: [DoorTrip] = [],
                     chosen c: DoorTrip? = nil) {
        guard !isOpen, UserDefaults.standard.string(forKey: "go.closedPlan") != key else { return }
        open(to: d, from: loc, deadline: dl, label: label, planKey: key, seed: seed, chosen: c)
    }

    /// (0.47.0) A trip planned by a train's time, as a plan's key (closing its dock means not by itself again).
    static func trainKey(_ t: PlannedTrip) -> String { "train-\(t.date)-\(t.time)-\(t.out ? "out" : "home")" }
    /// This plan's dock was closed with ×.
    static func closedPlan(_ key: String) -> Bool { UserDefaults.standard.string(forKey: "go.closedPlan") == key }

    /// Somewhere else to go (from the menu at the top).
    func retarget(_ d: Place) {
        guard isOpen, d != dest || !watching else { return }
        dockVerb = .take                                // (travel S5) somewhere else, by your hand
        if d != dest { deadline = nil; deadlineLabel = nil; chosen = nil; chosenByHand = false }      // somewhere else: not the planned trip any more
        // (travel S1a, dock-8) the dock's trip goes too: the first answer docks the next one to come (it kept the one
        // that had left, so the watch went on judging that one and stopped again 20 minutes after it)
        dockedTrip = nil; dockedDeparture = nil
        begin(d)
    }

    /// Out of the screen: everything stops, and its notifications go. (0.54.3 `WatchKeep`) `e`: why, as the log says it
    /// (a trip that started read "closed" too).
    func close(_ e: WatchKeep.Event = .close) {
        dockWhy = e.why                                 // (travel S5) the core lets the docked trip go with this why
        stopWatching(why: isOpen ? e.why : "not open")
        // (no trip from it: the trains it watched for you go; a trip that started watches its own)
        if trip?.phase == .idle { WatchStore.shared.setRideWatches([]) }
        trainsWatched = nil
        if let k = planKey { UserDefaults.standard.set(k, forKey: "go.closedPlan") }
        planKey = nil; deadline = nil; deadlineLabel = nil; chosen = nil; chosenByHand = false
        isOpen = false
        browsing = false
        docked = false; dockedDeparture = nil; dockedTrip = nil
        clearPosted()
        demoTask?.cancel(); demoTask = nil
        if demo { demo = false; Demo.buses = [:] }
    }

    /// (power P2, 1.7, ios-gps-L11) A trip that started (by itself, by hand, Siri, a notification, a region) closes the
    /// open or docked trip from the trip engine itself (`TripManager.start`, right after the start, as the board did), not
    /// only when the screen sees the phase change: its watching and GPS stop even when no screen is drawn. Once.
    func closeOnStart() { if isOpen { close(.start) } }

    /// Watch again (after it stopped by itself). (travel S1a, dock-8) The dock lets go of the trip that had gone: the
    /// first answer docks the next one to come, and the watch is about that one.
    func again() {
        dockVerb = .watchAgain                          // (travel S5) the first answer docks by your Watch again
        dockedTrip = nil; dockedDeparture = nil
        begin(dest)
    }

    /// (0.52.1) The trains NS says end before your stop that "Find another way" asked to leave out (by number, for this
    /// open trip only; the planner itself is asked as always).
    private var avoidTrains: Set<String> = []
    /// Is there an open trip to find another way for.
    var canFindAnother: Bool { isOpen && (trip?.phase ?? .idle) == .idle }

    /// (0.52.1) "Find another way": the trip's train ends early. Planned again from here and now to the same place, without
    /// that train (unless there is no other way), and whatever you had chosen is let go.
    func anotherWay(avoid num: String) {
        guard canFindAnother else { return }
        if !num.isEmpty { avoidTrains.insert(num) }
        FieldLog.shared.add(.ride, "notice · find another way without train \(num.isEmpty ? "?" : num)")
        dockVerb = .switchTo; dockWhy = "another way"   // (travel S5)
        chosen = nil; chosenByHand = false
        dockedTrip = nil; dockedDeparture = nil
        begin(dest)
    }

    /// (0.43.5) Make it small: docked at the bottom, watching on.
    func dock() {
        guard isOpen else { return }
        if dockedTrip == nil { dockedDeparture = best?.first.departure; dockedTrip = best?.first.tripId }
        docked = true
    }

    /// The whole screen again.
    func expand() { docked = false }

    /// (0.49.0) The one you have, taken as it is (from Other ways): no longer only looked at, it docks.
    func keep() { browsing = false }

    /// (0.45.0) Back on the whole screen: it never stops the watching, it docks the trip (× in the dock does stop it);
    /// there already, nothing is left to watch and it closes. (0.48.0) The open trip's sheet swiped down, too
    /// (`OpenTrip.onClose`).
    static func back(_ go: GoStore) {
        switch OpenTrip.onClose(arrived: go.arrived, browsing: go.browsing) {
        case .close: go.close()
        case .dock: go.dock()
        }
    }

    /// (0.48.0) What × in the dock let go, so its Undo can dock the same trip again (`DockUndo`).
    struct Snapshot {
        let dest: Place
        let from: CLLocation?
        let deadline: Date?
        let label: String?
        let planKey: String?
        let chosen: DoorTrip?
        let seed: [DoorTrip]
    }

    /// The trip on screen now, for Undo (nil: nothing found yet, or the demo).
    func snapshot() -> Snapshot? {
        guard isOpen, !demo, let b = best else { return nil }
        return Snapshot(dest: dest, from: here ?? fallback, deadline: deadline, label: deadlineLabel, planKey: planKey,
                        chosen: chosen, seed: [b] + others)
    }

    /// Undo after ×: the same trip docked again and watched as before (a planned trip's "closed" mark goes again too).
    func reopen(_ s: Snapshot) {
        guard !isOpen, (trip?.phase ?? TripManager.Phase.idle) == .idle else { return }
        if let k = s.planKey, Self.closedPlan(k) { UserDefaults.standard.removeObject(forKey: "go.closedPlan") }
        open(to: s.dest, from: s.from, deadline: s.deadline, label: s.label, planKey: s.planKey, seed: s.seed, chosen: s.chosen, docked: true)
    }

    /// The docked departure has gone: dock the next one it found instead (the same watching).
    func takeNext() {
        guard let b = best else { return }
        dockedTrip = b.first.tripId; dockedDeparture = b.first.departure
        choose(b, how: .takeNext)
    }

    private var emptyLooks = 0                 // looks in a row that found nothing (the wait grows: 4, 8, 16, 30 s)
    // 0.20.7
    private var unknown = LookBackoff.State()  // moving at bus speed, not sure which one: the looks so far (4, 8, 15, 30 s)
    private var openedFrom: CLLocation?        // where you were when it opened…
    private var movedMax = 0.0                 // …and the furthest you've been from there
    private var watchSeen: GoWatch.Ride?       // (travel S1a) the docked ride as an answer last had it (`GoWatch.current`)
    private var dockedSeen: Vehicle?           // (travel S2a fix) and as a vehicle (its line and kind, for the start gate)
    private var heldLogged: String?            // (travel S2a fix) the docked ride a look last held against another line
    private var extrasKept: [DoorTrip] = []    // the extras of the last look in front (behind the screen: no new ones)
    // 0.42.4: getting on wherever you get on (`WaitStart`)
    private var waitState = WaitStart.State()      // the looks so far at what moves with you
    private var reachKnown: [String: (goes: Bool, toward: Bool, at: Date)] = [:]   // a trip takes you on (from where you were then)
    private var routeStops: [String: (stops: [TripStop], at: Date)] = [:]     // (0.43.2) the planned bus's stops, for its route
    private var lastWatched: DoorTrip?                 // the last live trip it watched (kept while the screen says "moving")
    private var heldPlan: DoorTrip?                    // (0.54.29) the trip it watched before the first look put its guess on screen
    private var fastSince: Date? {                 // at bus speed since (for the pace of the looks)
        didSet { if oldValue != nil || fastSince != nil { boardingSign() } }
    }
    /// (power P2 review) Some time at bus or train speed in the last two minutes (`WaitStart.Moving.seconds`), before
    /// it counts as moving like one (`fastSince`, after half a minute): for `LookEnd`.
    private var movingSome = false { didSet { if oldValue || movingSome { boardingSign() } } }
    private var trainsWatched: String?             // the way whose trains are watched for a platform change
    private var waitLogged: (key: String, at: Date)?                  // the last look's call in the field log, and when
    /// Moving at bus or train speed for half a minute (`WaitStart.movingRule`): the stops around you make no sense now.
    @Published private(set) var atVehicleSpeed = false { didSet { if oldValue || atVehicleSpeed { boardingSign() } } }
    /// (travel S2a) The vehicles of the start gate's open "Which one?" (`TC.AskIn.rows`, in its order); empty: none
    /// open. The dock shows them as its pick list (`BoardAsk`); a pick answers it (`pickGate`).
    @Published private(set) var gateAsk: [Vehicle] = [] { didSet { if !oldValue.isEmpty || !gateAsk.isEmpty { boardingSign() } } }
    private var gateSeen: [String: Vehicle] = [:]      // the vehicles of the gate's last looks, by key (a pick starts on one)
    private var gateToldAt: Date?                      // a loud ask last told you (at most once a minute, SPEC 4.6 rule 5.3)

    private func begin(_ d: Place) {
        loop?.cancel(); detect?.cancel()
        dest = d
        best = nil; others = []; sameWays = []; error = nil; updated = nil; notes = []; arrived = false; seen = nil; onBoard = nil; movingUnknown = false; slow = false
        firstOnly = false; asOf = nil; emptyLooks = 0
        unknown = LookBackoff.State(); openedFrom = nil; movedMax = 0; watchSeen = nil; dockedSeen = nil; heldLogged = nil; extrasKept = []
        watchOff(now: Date())                   // (travel S1a) a new watching: the core's watch starts again too
        told = [:]; toldEnd = nil; missed = nil
        toldBeats = []
        since = Date()
        suspectAt = nil; nearLog = []; startStops = []      // (power P3, 2.2)
        let again: Bool = watching
        watching = true
        waitState = WaitStart.State(); reachKnown = [:]; routeStops = [:]; lastWatched = nil; heldPlan = nil; waitLogged = nil; atVehicleSpeed = false; fastSince = nil; movingSome = false
        gateAsk = []; gateSeen = [:]; gateToldAt = nil
        syncDock()                              // (travel S5) a trip you took is docked by its key at once
        // (0.42.4) the look at what you got on belongs to this store, not to a screen: it runs while it watches, whatever
        // is in front (the cards, the stops around you, a sheet, the home), and with the phone locked (its GPS goes on
        // in the background while it watches: `GPSPolicy`). Motion & Fitness too: it was the home screen's alone.
        Motion.shared.live(true, for: "go")
        FieldLog.shared.add(.ride, WaitStart.onLine(again: again, inFront: UIApplication.shared.applicationState == .active))
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        trip?.setGo(true)
        look?.cancel()
        look = Task { [weak self] in await self?.firstLook() }    // on a bus or train already? at the same time as planning
        // Nothing from the home screen: its own last answer to `d`, from about here and recent, "as of" then.
        let saved = seed.isEmpty ? savedAnswer(d) : nil
        let start = saved?.trips ?? seed, startAt = saved?.at
        seed = []
        loop = Task { [weak self] in
            // what the home screen just found from here (or the last answer), on screen at once
            if let self, !start.isEmpty, let l = self.fallback ?? self.trip?.lastFix {
                self.here = l
                Self.waitFrom = l
                self.asOf = startAt
                await self.apply(start, loc: l, d: d, now: Date(), quiet: startAt != nil)
                if self.best == nil { self.asOf = nil }
            }
            var tried = Date.distantPast            // the last real look (also while it seemed offline)
            while !Task.isCancelled {
                guard let self, self.watching else { return }
                self.tick(now: Date())              // (travel S1a) the core's clock, from this loop (SPEC 3.5)
                if !Net.online, Date().timeIntervalSince(tried) < Self.offlineTry {
                    // No connection: no requests, look again as soon as it's back (or once every half minute anyway: the
                    // phone can be wrong). Meanwhile what's on screen still loses what has left, and it still stops after
                    // `maxHours`.
                    if self.stopIfLong(now: Date()) { return }
                    if self.asOf != nil { self.keepSaved() } else if self.best != nil, let l = self.here { await self.apply([], loc: l, d: d, now: Date()) }
                    if self.best == nil { self.error = "No internet connection right now. It looks again as soon as you’re back online." }
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    continue
                }
                tried = Date()
                await self.refresh()
                // (the saved answer on screen isn't an answer: a dead connection waits longer each time behind it too)
                if self.best != nil && self.asOf == nil { self.emptyLooks = 0 } else if !self.movingUnknown { self.emptyLooks += 1 }
                // moving at bus speed and not sure which one: 4, 8, 15, then 30 s, from 4 again when it sees another
                self.unknown = self.movingUnknown ? LookBackoff.step(self.unknown, key: self.seen?.tripId) : LookBackoff.State()
                let wait: Double
                if self.movingUnknown {
                    wait = LookBackoff.wait(self.unknown)
                } else if self.best == nil || self.asOf != nil {
                    // nothing on screen yet (or only the saved answer): look again soon (no position yet: sooner still)
                    wait = self.here == nil ? 1.5 : Net.nextBackoff(failures: self.emptyLooks - 1)
                } else {
                    // quicker when the one you're catching is close; slower behind the screen, but "Time to go" on time:
                    // (travel S6b, SPEC 3.5) paced to the one leave clock, the core's `frame.dock.leaveAt`, so the look
                    // after `leaveAt - 60` is the event the core's Time to go fires on (no new timer)
                    let fr: TC.Frame = TravelHost.shared.frame
                    let leaveIn: Double? = TC.Project.planWait(fr).map { Double($0) - (Date().timeIntervalSince1970 - Double(fr.t)) }
                    wait = GoPace.planWait(inFront: UIApplication.shared.applicationState == .active,
                                           departureIn: self.best?.first.departure.timeIntervalSinceNow,
                                           leaveIn: leaveIn)
                }
                self.trip?.goGPSCheck()             // (rough GPS while you stand with long to go: `GoGPS`)
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
        detect = Task { [weak self] in
            var last: String?
            var unsure = LookBackoff.State(), nextAt = Date.distantPast
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                guard let self, self.watching, !Task.isCancelled else { return }
                // moving at bus speed and not sure which one: these looks back off too (4, 8, 15, 30 s), from the start
                // again when it sees you with another one
                if self.movingUnknown {
                    guard Date() >= nextAt else { continue }
                } else {
                    unsure = LookBackoff.State(); nextAt = .distantPast
                }
                last = await self.checkBoarding(last)
                // (travel S1a, SPEC 3.4) every pass is a look of the watch too, as the plan look is (not while it is
                // finding which bus or train you are on, nor before any fix, nor offline: as the plan look); else only
                // the clock
                if self.watching, !self.movingUnknown, self.here != nil, Net.online {
                    if self.stopIfMissed(now: Date()) { return }
                    self.sendLook(now: Date())      // (travel S6a) the dock machine's look, from this loop (SPEC 3.5)
                } else {
                    self.tick(now: Date())
                }
                // (0.42.4) the trains of the way it watches, for a platform change, also before the trip starts
                self.watchTrains()
                await WatchStore.shared.check()
                if self.movingUnknown {
                    unsure = LookBackoff.step(unsure, key: last)
                    nextAt = Date().addingTimeInterval(LookBackoff.wait(unsure) - 1)
                }
            }
        }
    }

    private func stopWatching(why: String) {
        if watching { FieldLog.shared.add(.ride, WaitStart.offLine(why: why)) }
        watching = false
        watchOff(now: Date())                   // (travel S1a) the core's watch ends with it
        Motion.shared.live(false, for: "go")
        if atVehicleSpeed { atVehicleSpeed = false }
        waitState = WaitStart.State(); reachKnown = [:]; routeStops = [:]; lastWatched = nil; heldPlan = nil; fastSince = nil; movingSome = false
        gateAsk = []; gateSeen = [:]; gateToldAt = nil
        loop?.cancel(); loop = nil
        detect?.cancel(); detect = nil
        look?.cancel(); look = nil
        seen = nil
        trip?.setGo(false)
        endLookingOff()
        standing = nil; standState = StandingWith.State(); standFetched = nil
        sendLook(now: Date())                   // (travel S6a) the dock machine's last look, watching off: ended
    }

    // MARK: keep looking with the screen off (0.43.5)

    /// "Keep looking with the screen off" was tapped at this time (nil: not looking in the background).
    @Published private(set) var lookingOff: Date?
    private var lookTimer: Task<Void, Never>?

    /// The watching goes on with the phone locked (its GPS goes on in the background while it watches, `GPSPolicy`),
    /// and a small "Looking for your bus or train" Live Activity starts now; it becomes the ride's when one starts.
    /// After `BackgroundLook.limit` with nothing found: it stops, with one quiet notice.
    func keepLookingOff() {
        guard isOpen, watching, trip?.phase == .idle, lookingOff == nil else { return }
        let since = Date()
        lookingOff = since
        let f: Ride? = best?.first
        trip?.startLookingActivity(to: dest.short, line: f.map { $0.isTrain ? Transit.trainLabel($0.line) : $0.line }, isTrain: f?.isTrain ?? false)
        FieldLog.shared.add(.ride, "wait · keep looking with the screen off")
        lookTimer?.cancel()
        lookTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(BackgroundLook.limit * 1_000_000_000))
            guard let self, !Task.isCancelled, let s = self.lookingOff else { return }
            let o = BackgroundLook.outcome(since: s.timeIntervalSince1970, now: Date().timeIntervalSince1970,
                                           riding: self.trip?.phase != .idle, stopTapped: false, watching: self.watching)
            guard o == .timedOut else { return }
            self.stopLookingOff()
            // (power P2 review) a trip only looked at ends with it now, behind the screen (`LookEnd`): closed before the
            // notice, so its close doesn't take this notice off the lock screen again (`clearPosted`)
            self.lookEndCheck(now: Date())
            self.tell(BackgroundLook.timeoutTitle, "Nothing moved with you in \(Int(BackgroundLook.limit / 60)) minutes · open Haltewekker to look again",
                      kind: "info", sound: false)
        }
    }

    /// Stop: the background look ends (its Live Activity goes); the watching on screen goes on.
    func stopLookingOff() {
        FieldLog.shared.add(.ride, "wait · stopped looking in the background")
        endLookingOff()
    }

    private func endLookingOff() {
        lookTimer?.cancel(); lookTimer = nil
        guard lookingOff != nil else { return }
        lookingOff = nil
        trip?.endLookingActivity()
        // (power P2 review, 1.1) it ended behind the screen (its 45 minutes, Stop on its Live Activity): a trip that was
        // only looked at ends as well, as any such look does once you've left the app (`LookEnd.wait`); its watching
        // would otherwise go on with the best GPS for hours. After this call (not inside a close that called it).
        if behindSince != nil { Task { @MainActor [weak self] in self?.armLookEnd() } }
    }

    // MARK: only looked at, and the app left (power P2, 1.1, `LookEnd`)

    private var behindSince: Date?
    private var lookEndTask: Task<Void, Never>?
    private var sceneWatch: [NSObjectProtocol] = []

    /// (power P2 review) The look sees you getting on or riding now (`LookEnd.Input.boarding`): some time at bus or train
    /// speed, moving like one, a bus it thinks you're on, the one it found you on, checking whether you're on one, moving
    /// but not sure which, "Which one?", standing at a stop with a bus, or a start on its way. Such a look never ends
    /// because you left the app: it may be about to start your trip (and its wake alarm).
    private var boardingNow: Bool {
        movingSome || atVehicleSpeed || fastSince != nil || seen != nil || onBoard != nil || lookingOnBoard || movingUnknown
            || !gateAsk.isEmpty || standing != nil || starting > 0
    }
    /// When it last saw you getting on or riding (`LookEnd.Input.sinceBoarding`): each sign notes it as it comes, stays
    /// and goes (`boardingSign`), so the grace counts only from when the last one went.
    private var boardingAt: Date?
    /// Starts on their way (`startOn`, from the gate's `startRide`).
    private var starting = 0 { didSet { boardingSign() } }
    private func boardingSign() { boardingAt = Date() }

    /// From the trip engine's start (`TripManager.init`): the app going behind the screen and coming back.
    func listenScene() {
        guard sceneWatch.isEmpty else { return }
        let nc = NotificationCenter.default
        sceneWatch.append(nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.wentBehind() }
        })
        sceneWatch.append(nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.cameBack() }
        })
    }

    /// Behind the screen: a trip that was only looked at gets `LookEnd.grace` before it ends (a quick look at another
    /// app doesn't end it). Its watching runs meanwhile (its GPS keeps the app running), so the check comes on time.
    private func wentBehind() {
        behindSince = Date()
        armLookEnd()
    }

    /// The look's end checked `LookEnd.wait` from now: when the app went behind the screen, and again when "Keep looking
    /// with the screen off" ended behind it (`endLookingOff`). Nothing to check (in front, not only looked at, a trip
    /// running, still looking with the screen off): no check.
    private func armLookEnd() {
        lookEndTask?.cancel(); lookEndTask = nil
        guard isOpen, let w = LookEnd.wait(lookEndInput(now: Date())) else { return }
        lookEndTask = Task { @MainActor [weak self] in
            if w > 0 { try? await Task.sleep(nanoseconds: UInt64(w * 1_000_000_000)) }
            guard let self, !Task.isCancelled else { return }
            self.lookEndCheck(now: Date())
        }
    }

    private func lookEndInput(now: Date) -> LookEnd.Input {
        LookEnd.Input(browsing: browsing, docked: docked, hasDockedTrip: dockedTrip != nil, lookingOff: lookingOff != nil,
                      idle: (trip?.phase ?? .idle) == .idle, behindFor: behindSince.map { now.timeIntervalSince($0) },
                      boarding: boardingNow, sinceBoarding: boardingAt.map { now.timeIntervalSince($0) })
    }

    private func cameBack() {
        behindSince = nil
        lookEndTask?.cancel(); lookEndTask = nil
    }

    /// It ends as the sheet's own close does when `LookEnd` says so; anything else (a trip running, the dock, a take,
    /// "Keep looking with the screen off") keeps it as before.
    private func lookEndCheck(now: Date) {
        guard isOpen else { return }
        if boardingNow { boardingSign() }
        let i = lookEndInput(now: now)
        guard LookEnd.ends(i) else {
            if let w = LookEnd.wait(i), w > 0 { armLookEnd() }          // (woke a hair early: the rest of the minute)
            return
        }
        FieldLog.shared.add(.ride, "wait · only looked at and the app left: it stops")
        close(.leftApp)
    }

    // MARK: the bus standing at the stop with you (0.43.5, `StandingWith`)

    /// Probably the one you're on, standing at its stop with you: asked "Looks like you're on the 305 (leaves 07:34)".
    @Published private(set) var standing: DoorTrip? { didSet { if oldValue != nil || standing != nil { boardingSign() } } }
    private var standState = StandingWith.State()
    private var standFetched: Date?

    /// Yes: start the ride on it now.
    func standingYes() {
        guard let t = standing else { return }
        FieldLog.shared.add(.match, "stand · yes, on \(t.first.line)")
        standing = nil
        // (0.54.3) standing with it at its stop: near (travel S2b: through the gate's `byHand`, as every start by hand)
        startByHand(t, seen: true) // TC: hand S2b
    }

    /// No: not that one (not asked again for it).
    func standingNo() {
        guard let t = standing else { return }
        FieldLog.shared.add(.match, "stand · no, not the \(t.first.line)")
        standState.declined.insert(t.first.tripId)
        standing = nil
    }

    /// One look while you stand (or just moved off): the ways on screen leaving soon, by their own GPS. Returns a ride
    /// to start now (it left with you on it), else nil.
    private func standLook(moving: Bool, now: Date) async -> (DoorTrip, Vehicle)? {
        guard let trip, let me = trip.lastFix else { return nil }
        let ways: [DoorTrip] = ([best].compactMap { $0 } + others).filter { $0.first.fromId != "onboard" }
        let soon: [DoorTrip] = ways.filter { abs($0.first.departure.timeIntervalSince(now)) <= StandingWith.fetchAhead }
        guard !soon.isEmpty else { return nil }
        // their positions, fetched every 45 s or so while you stand (only then: none of this while nothing leaves soon)
        if StandingWith.fetchDue(departures: soon.map { $0.first.departure.timeIntervalSince1970 }, now: now.timeIntervalSince1970,
                                 lastFetch: standFetched?.timeIntervalSince1970) {
            standFetched = now
            // (0.57.0) not in Germany for German rides only: nothing of theirs in OVapi's or NS's feed
            let trips: [LiveNeed.Trip] = soon.map { LiveNeed.Trip(tripId: $0.first.tripId, stops: $0.first.liveStops) }
            if !LiveNeed.skipFeeds(place: GeoPoint(me.coordinate), trips: trips) {
                RealPositionsStore.shared.matcherLooks(trains: soon.contains { $0.first.isTrain }, now: now)
            }
        }
        let you = GeoPoint(lat: me.coordinate.latitude, lon: me.coordinate.longitude)
        // the one it's been with, else the nearest by its fix
        var pick: (DoorTrip, GPSFix)?
        for t in soon {
            guard let g = RealPositionsStore.shared.gps(for: t.first.tripId, isTrain: t.first.isTrain, now: now) else { continue }
            if t.first.tripId == standState.id { pick = (t, g.fix); break }
            let d: Double = Geo.metres(g.fix.point, you)
            if let p = pick, Geo.metres(p.1.point, you) <= d { continue }
            pick = (t, g.fix)
        }
        guard let p = pick else {
            if standing != nil { standing = nil }
            return nil
        }
        let t: DoorTrip = p.0
        let fix: GPSFix = p.1
        let f: Ride = t.first
        let stop: GeoPoint? = f.fromLat.flatMap { a in f.fromLon.map { GeoPoint(lat: a, lon: $0) } }
        let ride = StandingWith.Ride(id: f.tripId, line: f.line, departure: f.departure.timeIntervalSince1970, stop: stop)
        let look = StandingWith.Look(now: now.timeIntervalSince1970, you: you, bus: fix.point, busAt: fix.at.timeIntervalSince1970, moving: moving)
        let (st, call) = StandingWith.step(standState, ride: ride, look: look)
        standState = st
        switch call {
        case .none:
            if standing != nil && !moving { standing = nil }
            return nil
        case .probably:
            if standing?.id != t.id {
                standing = t
                FieldLog.shared.add(.match, "stand · probably on \(f.line) (\(Int(Geo.metres(fix.point, you))) m, leaves \(Fmt.hhmm(f.departure)))")
            }
            return nil
        case .start:
            FieldLog.shared.add(.match, "stand · it left with you: start on \(f.line)")
            standing = nil
            return (t, Vehicle(tripId: f.tripId, line: f.isTrain ? Transit.trainLabel(f.line) : f.line, isTrain: f.isTrain))
        }
    }

    /// While it seems offline, one real look every this many seconds anyway (the phone can say offline when it isn't).
    static let offlineTry: TimeInterval = 30

    /// The trip didn't happen: it stops by itself, and says so (0.20.7). (travel S1a, dock-6) Every look asks the travel
    /// core (`TC.Watch`, SPEC 4.4), which says so only when the ride docked NOW has left (`DockHold`'s verdict, and
    /// nothing holds it), 20 minutes after its own expected departure, you haven't moved 300 m since it opened, and
    /// nothing else is wanted (no deadline, or it has passed). It went by the departure it watched first, which never
    /// moved: watching stopped while the late or the next bus you were waiting for still came.
    private func stopIfMissed(now: Date) -> Bool {
        let input: TC.WatchIn = watchInput(now: now)
        let effects: [TC.Effect] = TravelHost.shared.send(.watch(input))
        guard effects.contains(where: TC.Inv.isStop) else { return stopIfAway(input, now: now) }
        stopWatching(why: TC.Watch.goneWhy)
        tell("Stopped watching", "The trip you were waiting for has gone and you stayed here · open Fastest trip again when you need it",
             kind: "info", sound: false)
        return true
    }

    // MARK: (power P3, 2.2, ios-gps-L3; Android and-gps-L2) a watch you went away from ends

    /// When a bus or train's speed was last suspected by the trip engine's fixes (`VehicleSpeed.suspect`), this watching.
    private var suspectAt: Date?
    /// (P3 review) Your distance to the nearest boarding stop of the ways planned from where you are, by time (the last
    /// 6 minutes): getting nearer holds the watch (`WatchEnd.nearer`).
    private var nearLog: [(t: Date, metres: Double)] = []
    /// (P3 review) The stops of the ways on screen while you were within 400 m of where the watch began
    /// (`WatchEnd.keepsStart`): they count among the watch's stops, as the docked way's do.
    private var startStops: [GeoPoint] = []

    /// The watch you went away from ends by itself, as the core's own end (`TC.Watch`) but also when you moved 300 m or
    /// more (`WatchEnd.away`, docs/power-wave2-vectors.json `watchEnd`): the ride the core judges (the docked one) left
    /// 20 minutes ago and nothing holds it (the look just sent), no deadline ahead, your newest fix under 200 m (at most 2
    /// minutes old, or older while the trip engine's GPS has run with a distance filter since it: `WatchEnd.phoneAccuracy`),
    /// more than 400 m beyond it from every stop of the watch (`watchStops`: the docked way's, never the ways planned again
    /// from where you are now), and calm for 10 minutes (`calmFor`). (P3 review) Never while "Keep looking with the screen
    /// off" runs, offline, without a live answer of the last 5 minutes, or while you are getting nearer to a stop of the
    /// ways planned from here (`WatchEnd.phoneMay`, `WatchEnd.nearer`). It ends with the quiet "Stopped watching" notice,
    /// as the core's end does. Nothing docked: the watched ride is the fastest you can still catch, which has not left, so
    /// this never ends it.
    private func stopIfAway(_ w: TC.WatchIn, now: Date) -> Bool {
        let fix: CLLocation? = [trip?.lastFix, here].compactMap { $0 }.max { $0.timestamp < $1.timestamp }
        let you: GeoPoint? = fix.map { GeoPoint($0.coordinate) }
        let live: Bool = best != nil && asOf == nil
        // on every look: the ways seen near where the watch began, and how far the ways planned from here are
        if live, let f = fix,
           WatchEnd.keepsStart(fromStart: openedFrom.map { f.distance(from: $0) }, accuracy: f.horizontalAccuracy) {
            noteStartStops()
        }
        let toWays: Double? = you.flatMap { y in Self.boardingStops(waysOnScreen).map { Geo.metres(y, $0) }.min() }
        let nearer: Bool = WatchEnd.nearer(nearLog, metres: live ? toWays : nil, now: now)
        if live, let m = toWays { nearLog.append((t: now, metres: m)) }
        nearLog.removeAll { now.timeIntervalSince($0.t) > WatchEnd.nearerTo + 60 }
        let left: Bool = w.watching && w.idle && w.verdict == .left && w.hold == .none
        guard left, !demo, let f = fix, let p = you, !nearer else { return false }
        let answerAge: TimeInterval? = live ? updated.map { now.timeIntervalSince($0) } : nil
        guard WatchEnd.phoneMay(lookingOff: lookingOff != nil, online: Net.online, answerAge: answerAge) else { return false }
        // the trip engine's GPS has run with its distance filter since its newest fix: that fix still says where you are
        var filter: Double?
        if let t = trip, let tf = t.lastFix, tf.timestamp >= f.timestamp { filter = t.gpsFilter(since: tf.timestamp) }
        let accuracy: Double = WatchEnd.phoneAccuracy(age: now.timeIntervalSince(f.timestamp), accuracy: f.horizontalAccuracy,
                                                      filterSince: filter)
        let nearest: Double? = watchStops().flatMap { stops in stops.map { Geo.metres(p, $0) }.min() }
        let sinceAnchor: TimeInterval? = w.anchor.map { now.timeIntervalSince1970 - $0 }
        guard WatchEnd.away(left: left, sinceAnchor: sinceAnchor, nearestStop: nearest, accuracy: accuracy,
                            calmFor: calmFor(now: now), deadlineIn: deadline.map { $0.timeIntervalSince(now) }) else { return false }
        stopWatching(why: WatchEnd.why)
        tell("Stopped watching", WatchEnd.notice + " · open Fastest trip again when you need it", kind: "info", sound: false)
        return true
    }

    /// The ways on screen: the one it watches, the others, and the same way's later rides.
    private var waysOnScreen: [DoorTrip] { [best].compactMap { $0 } + others + sameWays }

    /// Where each way's first ride boards (stops not known left out).
    private static func boardingStops(_ ways: [DoorTrip]) -> [GeoPoint] {
        ways.compactMap { t in t.rides.first.flatMap { r in r.fromLat.flatMap { a in r.fromLon.map { GeoPoint(lat: a, lon: $0) } } } }
    }

    /// (P3 review) The stops of the ways on screen now (you are near where the watch began), kept for `watchStops`.
    private func noteStartStops() {
        for t in waysOnScreen {
            for r in t.rides {
                let pts: [GeoPoint] = [r.fromLat.flatMap { a in r.fromLon.map { GeoPoint(lat: a, lon: $0) } },
                                       r.toLat.flatMap { a in r.toLon.map { GeoPoint(lat: a, lon: $0) } }].compactMap { $0 }
                for g in pts where startStops.count < 300 && !startStops.contains(where: { Geo.metres($0, g) < 30 }) {
                    startStops.append(g)
                }
            }
        }
    }

    /// The watch's stops: where you're going, the ride the core watches (the docked one), the trip you took or docked
    /// (`chosen`: each ride's stop and where it gets off), and the stops of the ways seen while you were near where the
    /// watch began (`startStops`). (P3 review) Never the ways planned again from where you are now (`best`, `others`,
    /// `sameWays`): wherever you went, the fastest way from there boards near you, so they kept every watch going. Nil
    /// (not known: it watches on) when a stop of the docked ride or the chosen trip is not known.
    private func watchStops() -> [GeoPoint]? {
        var out: [GeoPoint] = [GeoPoint(dest.coordinate)] + startStops
        if let r = watchSeen {
            guard let a = r.lat, let o = r.lon else { return nil }
            out.append(GeoPoint(lat: a, lon: o))
        }
        for r in chosen?.rides ?? [] {
            guard let a = r.fromLat, let o = r.fromLon, let ta = r.toLat, let to = r.toLon else { return nil }
            out.append(GeoPoint(lat: a, lon: o))
            out.append(GeoPoint(lat: ta, lon: to))
        }
        return out
    }

    /// Seconds since you were last at a bus or train's speed, moving like one by the watch's own rule, or with a vehicle
    /// (the signs `boardingNow` notes in `boardingAt`; a bus or train's speed by the trip engine's fixes), or since the
    /// watching began if never; 0 while one of those is on now.
    private func calmFor(now: Date) -> TimeInterval {
        if boardingNow { return 0 }
        if let t = trip, VehicleSpeed.suspect(t.speedFixes, now: now) { suspectAt = now; return 0 }
        let last: Date = [since, boardingAt, suspectAt].compactMap { $0 }.max() ?? since
        return max(0, now.timeIntervalSince(last))
    }

    /// (travel S1a) The watch look for the core: the ride docked now (`GoWatch.current`: the dock's own trip as the
    /// answer on screen has it, else as last seen or as you took it; nothing docked: the one watched), or, once that
    /// one has left while you are at the stop, the next one watched (`GoWatch.watched`; the dock keeps the one that
    /// left), how far you are from its stop, and the watching's own state. In the demo nothing stops by itself (as
    /// before): it counts as not idle.
    private func watchInput(now: Date) -> TC.WatchIn {
        let b: GoWatch.Ride? = best.map { Self.watchRide($0.first) }
        if let r = b, r.tripId == dockedTrip, let f = best?.first {
            watchSeen = r
            dockedSeen = Vehicle(tripId: f.tripId, line: f.line, isTrain: f.isTrain)
        } else if watchSeen?.tripId != dockedTrip, let c = chosen?.first, c.tripId == dockedTrip {
            watchSeen = Self.watchRide(c)           // (the ride you took, before an answer has it)
            dockedSeen = Vehicle(tripId: c.tripId, line: c.line, isTrain: c.isTrain)
        }
        let d = GoWatch.Docked(trip: dockedTrip, departure: dockedDeparture?.timeIntervalSince1970)
        let loc: CLLocation? = here
        let speed: Double = trip?.currentSpeed ?? 0
        let t: Double = now.timeIntervalSince1970
        let r: GoWatch.Ride? = GoWatch.watched(docked: d, best: b, seen: watchSeen,
                                               metres: { Self.watchMetres(loc, to: $0) },
                                               accuracy: loc?.horizontalAccuracy ?? 0, speed: speed, now: t)
        let idle: Bool = !demo && onBoard == nil && trip?.phase == .idle
        return GoWatch.input(ride: r, metres: Self.watchMetres(loc, to: r), speed: speed, now: t,
                             tz: TravelHost.tz(now), watching: watching, idle: idle, movedMax: movedMax,
                             deadline: deadline?.timeIntervalSince1970)
    }

    /// (travel S1a) From `loc` to a watched ride's first stop, in metres (nil: not known).
    nonisolated private static func watchMetres(_ loc: CLLocation?, to r: GoWatch.Ride?) -> Double? {
        guard let l = loc, let a = r?.lat, let o = r?.lon else { return nil }
        return l.distance(from: CLLocation(latitude: a, longitude: o))
    }

    /// (travel S1a) The watching ended or begins again: one look with it off, so the core's watch forgets its first
    /// anchor and the last one it logged.
    private func watchOff(now: Date) {
        let w = GoWatch.input(ride: nil, metres: nil, speed: 0, now: now.timeIntervalSince1970, tz: TravelHost.tz(now),
                              watching: false, idle: false, movedMax: 0, deadline: nil)
        TravelHost.shared.send(.watch(w))
    }

    /// (travel S1a) The time for the core from the loops that run anyway (SPEC 3.5: no new timer).
    private func tick(now: Date) {
        TravelHost.shared.send(.clock(t: now.timeIntervalSince1970, tz: TravelHost.tz(now)))
        sendLook(now: now)
    }

    /// A first ride in `GoWatch`'s plain values (its live time: Transitous's, else OVapi's, `fedTrip`).
    static func watchRide(_ r: Ride) -> GoWatch.Ride {
        GoWatch.Ride(tripId: r.tripId, line: r.line, scheduled: r.scheduledDeparture.timeIntervalSince1970,
                     live: r.live ? r.departure.timeIntervalSince1970 : nil, cancelled: r.cancelled, lat: r.fromLat, lon: r.fromLon)
    }

    /// Watching for `maxHours`: it stops by itself, and says so.
    private func stopIfLong(now: Date) -> Bool {
        guard now.timeIntervalSince(since) > Self.maxHours * 3600 else { return false }
        stopWatching(why: "after \(Int(Self.maxHours)) hours")
        tell("Stopped watching", "After \(Int(Self.maxHours)) hours · open Fastest trip again when you need it", kind: "info", sound: false)
        return true
    }

    // MARK: the fastest way, again and again

    private func refresh() async {
        guard watching else { return }
        // the newest fix; an old one only when no new one comes (indoors)
        let fix = [trip?.lastFix, fallback].compactMap { $0 }.max { $0.timestamp < $1.timestamp }
        guard let loc = fix, loc.timestamp.timeIntervalSinceNow > -300 || Date().timeIntervalSince(since) > 8 else {
            if trip?.locationDenied == true { error = "Location is off for Haltewekker. Turn it on in Settings to plan from where you are." }
            return
        }
        here = loc
        Self.waitFrom = loc
        // (how far you've been from where it opened: not at all, and the one it watched long gone, it stops by itself)
        if openedFrom == nil, loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 200 { openedFrom = loc }
        if let o = openedFrom, loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 200 { movedMax = max(movedMax, loc.distance(from: o)) }
        // The on-board look found the one you're on: its plan is on screen while it makes sure. Leave it.
        if onBoard != nil { return }
        // Going at train or bus speed (faster than a bike): a walk to a stop from here makes no sense. Find which one
        // you're on (beside this, not in the way) and plan from it; until then, say so. (In a car it plans once you stop.)
        // (0.26.2: or by where your fixes went, at that speed: in a train the GPS's own speed is often unknown)
        let byTrack: Bool = trip.map { OnBoardRules.movingByTrack($0.recentFixes, now: Date(), speed: 8) } ?? false
        // (0.42.4: or half a minute at bus speed, a stop on the way included: a bus through town rarely does 8 m/s, and
        // the screen went on planning a walk back to the stop it had passed, with you on the bus)
        let byWait: Bool = trip.map { t in
            WaitStart.movingRule(WaitStart.moving(t.speedFixes, now: Date()), motion: WaitStart.hint(Motion.shared.now())) == nil
        } ?? false
        if (LiveStore.movingFix(loc) && loc.speed >= 8) || byTrack || byWait, loc.timestamp.timeIntervalSinceNow > -30, trip?.phase == .idle, !demo {
            lookAgain()
            movingUnknown = true
            best = nil; others = []; asOf = nil; error = nil
            return
        }
        movingUnknown = false
        let now = Date()
        if stopIfLong(now: now) || stopIfMissed(now: now) { return }
        let target = CLLocation(latitude: dest.coordinate.latitude, longitude: dest.coordinate.longitude)
        if loc.distance(from: target) < 400 && loc.horizontalAccuracy < 200 {
            arrived = true
            stopWatching(why: "you're there")
            return
        }
        let d = dest
        // The ways from here, within 8 seconds (a slow answer doesn't hold the screen: it tries again on the next look).
        let c = loc.coordinate
        // On its own connections (never behind the boards and the school alarm), and kept when it's slow: after 8 seconds
        // it says so, and after 25 it stops for this look, keeping what arrived. The first answer that's in (the plan
        // from your spot) shows at once on an empty screen; the whole answer replaces it.
        looks += 1
        let n = looks
        let slowNote = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if !Task.isCancelled, let self, self.best == nil { self.slow = true }
        }
        let answer = await Transit.$urgent.withValue(true) {
            await Net.withPartials(25, { publish in await Transit.tripsFrom(c, to: d, count: 6, keep: 8, publish: publish) },
                                   partial: { [weak self] list in await self?.fill(list, look: n, loc: loc, d: d, now: now) })
        }
        slowNote.cancel()
        slow = false
        guard !Task.isCancelled, watching, dest == d, onBoard == nil, n >= shownLook else { return }
        let firstOnScreen = firstOnly && best != nil
        let savedOnScreen = asOf != nil && best != nil
        // Out of time with a whole live answer on screen: that stays (what arrived only fills an empty screen, or replaces
        // a first answer or the saved one).
        let found: [DoorTrip] = answer.timedOut && best != nil && !firstOnScreen && !savedOnScreen ? [] : (answer.value ?? [])
        why = answer.timedOut && found.isEmpty ? "No answer within 25 seconds: a slow connection."
            : found.isEmpty ? (Transit.trouble.recent().map { "\($0)." } ?? "Transitous found no way from here.") : nil
        if !found.isEmpty {
            // A first answer or the saved one on screen: this replaces it as if the screen were empty, so neither ever
            // leads to a "Faster:" or "Too late".
            if firstOnScreen { best = nil; others = [] }
            forgetSaved()
            // (what arrived before the time ran out is a first answer too: the next whole one replaces it the same way)
            firstOnly = answer.timedOut
            shownLook = n
        }
        if found.isEmpty && savedOnScreen {
            // No live answer yet: the saved one stays, "as of", minus what's gone; once nothing of it is left, as an
            // empty screen.
            keepSaved()
            if best == nil { await apply([], loc: loc, d: d, now: now) }
        } else {
            await apply(found, loc: loc, d: d, now: now)
            saveShown(found, loc: loc, d: d, at: now)
        }
        // Then, with that on screen, the extras: earlier ways onto the same connection, which the planner leaves out (the
        // same arrival, but you'd leave earlier: the Sprinter that's in Breda before the Intercity and makes the same bus,
        // the earlier 306 that leaves room to change), and for a planned trip the latest that still get you there in time.
        // (Not onto a saved answer's trip: it waits for a live one.)
        // Behind the screen (0.20.7) no new extras (more plans and boards per look): the last ones, while still to come.
        var more: [DoorTrip] = []
        if GoPace.extras(inFront: UIApplication.shared.applicationState == .active) {
            async let late: [DoorTrip] = latestInTime(from: c, to: d, now: now)
            if asOf == nil, let top = best { more += await Transit.$urgent.withValue(true) { await Net.within(8) { await self.earlierWays(onto: top) } } ?? [] }
            // …and onto the planner's own fastest (0.25.1): the one it watches may be an earlier bus onto that one's
            // train (the 158 before the 306), which only ever comes up that way; without this it drops out of the next
            // answer and is kept as a "Hurry", its times frozen
            if asOf == nil, let base = found.min(by: Self.sooner), base.first.tripId != best?.first.tripId {
                more += await Transit.$urgent.withValue(true) { await Net.within(8) { await self.earlierWays(onto: base) } } ?? []
            }
            more += await late
            extrasKept = more
        } else {
            more = extrasKept.filter { $0.first.departure > Date() }
        }
        var ids = Set(found.map(\.id))
        more = more.filter { ids.insert($0.id).inserted }
        guard !more.isEmpty, !Task.isCancelled, watching, dest == d, onBoard == nil, n >= shownLook else { return }
        forgetSaved()               // (the saved answer still on screen: these live ones replace it as if it were empty)
        await apply(found + more, loc: loc, d: d, now: Date())
        saveShown(found + more, loc: loc, d: d, at: now)
    }

    /// Its last answer to `d`, to show at once: asked at most 30 minutes ago within 400 m of where you are, minus the ones
    /// you can't make any more (nil: nothing saved, or nothing left of it).
    private func savedAnswer(_ d: Place) -> (trips: [DoorTrip], at: Date)? {
        let now = Date()
        let you = (fallback ?? trip?.lastFix).map { (lat: $0.coordinate.latitude, lon: $0.coordinate.longitude) }
        guard let s = SnapshotStore.shared.load(SavedGo.self, key: "go|\(d.key)", maxAge: 1800, now: now),
              Snapshots.closeEnough(saved: (lat: s.value.lat, lon: s.value.lon), here: you, metres: 400) else { return nil }
        let left = Self.stillOn(s.value.trips, now: now)
        guard !left.isEmpty else { return nil }
        return (trips: left, at: s.at)
    }

    /// The ones of a saved answer you can still make: not gone, not cancelled, and you'd have had to set off at most a
    /// minute and a half ago (the ones `apply` would keep).
    private static func stillOn(_ l: [DoorTrip], now: Date) -> [DoorTrip] {
        l.filter { t in
            guard let f = t.rides.first else { return false }
            return f.departure > now && !f.cancelled && t.start >= now.addingTimeInterval(-90)
        }
    }

    /// No live answer yet while the saved one is on screen: it stays, minus what's gone (and still tells you nothing);
    /// once nothing of it is left, the screen is empty.
    private func keepSaved() {
        let left = Self.stillOn([best].compactMap { $0 } + others, now: Date())
        guard let b = left.first(where: { $0.id == best?.id }) ?? left.min(by: Self.sooner) else {
            best = nil; others = []; asOf = nil
            return
        }
        best = b
        others = left.filter { $0.id != b.id }
    }

    /// A live answer is in while the saved one is on screen: it replaces that as if the screen were empty, so a saved
    /// answer never leads to a "Faster:", a "Too late" or any other notification.
    private func forgetSaved() {
        guard asOf != nil else { return }
        asOf = nil
        best = nil; others = []
    }

    /// After a live answer: what's on screen is saved (with where it was asked) to show at once next time, when the one
    /// it's watching came in with this answer. (One kept from before, while you're waiting for it or on your way to it,
    /// is older: the file keeps the answer it came with.)
    private func saveShown(_ list: [DoorTrip], loc: CLLocation, d: Place, at: Date) {
        // (by its rides: the one on screen may get on at another stop of its bus than the answer had, `reboarded`)
        guard asOf == nil, dest == d, let b = best, list.contains(where: { $0.rides.map(\.tripId) == b.rides.map(\.tripId) }) else { return }
        SnapshotStore.shared.save(SavedGo(trips: [b] + others, lat: loc.coordinate.latitude, lon: loc.coordinate.longitude),
                                  key: "go|\(d.key)", at: at)
    }

    /// The first answer that's in, while the rest is still coming: shown only on an empty screen, or over the saved
    /// answer (so it never replaces a live one, and never says "Faster:" or "Too late").
    private func fill(_ list: [DoorTrip], look n: Int, loc: CLLocation, d: Place, now: Date) async {
        guard !Task.isCancelled, watching, dest == d, onBoard == nil, best == nil || asOf != nil, !list.isEmpty, n >= shownLook else { return }
        forgetSaved()
        slow = false
        shownLook = n
        firstOnly = true
        await apply(list, loc: loc, d: d, now: now)
        saveShown(list, loc: loc, d: d, at: now)
    }

    /// A planned trip: the latest ways that still get you there in time (within 6 seconds).
    private func latestInTime(from c: CLLocationCoordinate2D, to d: Place, now: Date) async -> [DoorTrip] {
        guard let dl = deadline else { return [] }
        return await Transit.$urgent.withValue(true) { await Net.within(8) {
            // every destination stop at once (the answers keep their order)
            let jobs: [@Sendable () async -> [DoorTrip]] = d.ids.map { b in
                { @Sendable in await Transit.plan(from: "\(c.latitude),\(c.longitude)", to: b, modes: nil, at: dl, count: 5, maxTransfers: 4, arriveBy: true) }
            }
            let out = await Progressive.all(jobs).flatMap { $0 }
            return out.filter { $0.first.departure >= now.addingTimeInterval(-60) }
        } } ?? []
    }

    /// The look at what you're on, again (unless it's looking already).
    private func lookAgain() {
        guard !lookRunning else { return }
        look = Task { [weak self] in await self?.firstLook() }
    }

    /// Choose from what it found, put it on screen, and tell you what changed. `quiet`: the saved answer, put on screen
    /// with nothing to tell (only a live answer tells you things).
    private func apply(_ answer: [DoorTrip], loc: CLLocation, d: Place, now: Date, quiet: Bool = false) async {
        // each way's first bus from the stop of its trip you walk to least and still make (0.25.1, `reboarded`)
        // (the stops are looked up first: by then a newer answer may be on its way in, or the screen gone; that one wins)
        applies += 1
        let mine = applies
        if !quiet { lastAnswer = (answer, loc, d) }
        let found0 = await reboarded(answer, loc: loc, now: now, fetch: !quiet)
        guard mine == applies, !Task.isCancelled, watching, dest == d, onBoard == nil else { return }
        // (0.54.24) a first bus with no live time of its own, close: its time from OVapi's trip updates (`DueLeft`)
        let fed: [String: Date] = quiet || demo ? [:] : await liveTimes(found0 + [best].compactMap { $0 }, now: now)
        guard mine == applies, !Task.isCancelled, watching, dest == d, onBoard == nil else { return }
        let found: [DoorTrip] = found0.map { Self.fedTrip($0, fed) }
        // (travel S5, SPEC 3.4) every live answer goes to the core once this one is done with it: the docked trip's
        // snapshot by its key, or (missing) a `want` for its own trip; never a docked-key change
        defer { if !quiet { sendDock(found, now: now) } }
        // (the same vehicle got on at a closer stop keeps its key, `Ride.keyOf`: a refresh, not another trip)
        if let c = chosen, let k = await reboarded([c], loc: loc, now: now, fetch: false).first, k.id != c.id { chosen = k }
        // Nothing from here, and you were just going at train or bus speed (slowing down, or stopped at a signal between
        // stations): you're on board. Find which one, and don't say there's no way.
        if found.isEmpty, best == nil, trip?.movingLikeVehicle == true, onBoard == nil, trip?.phase == .idle, !demo {
            lookAgain()
            movingUnknown = true; error = nil
            return
        }
        // One empty answer keeps what you had (that hasn't left).
        var list = found.isEmpty ? ([best].compactMap { $0 } + others).filter { $0.first.departure > now } : found
        // (night fix, dock-1 / logs-3) The one you're waiting for at its stop (or on your way to it), or getting on, stays
        // your trip: this answer only brings its times up to date (`DockHold`). It used to swap in another bus or line
        // as soon as the planner's walk or a filter dropped it, and the look at what you got on then planned on that one.
        let held: Held? = heldTrip(list, fed: fed, loc: loc, now: now)
        // The ride you chose: as this answer has it (travel S5: by its whole TripKey, SPEC 4.11; never another itinerary
        // that starts with the same ride, plan-7, dock-21), else kept as it was (its own trip is asked, `want`). Gone
        // only once cancelled, or left by its own times (below); missing from answers never counts (no miss counter).
        var chosenToCome = false
        if let c = chosen {
            // (travel S5 fix) its first ride's times also from an answer that pairs it with another onward ride
            if let k = c.answered(in: list) { chosen = k }
            if let k = chosen, k.rides.contains(where: \.cancelled) {
                dropChosen(.cancelled)
            } else if let k = chosen {
                // (travel S5, plan-15) judged by its own times: its first ride's live time, else the timetable's (and
                // "may be late" at its stop), never by when you'd have had to set off
                // (travel S6a, K10) the dock machine's Reach verdict on it once it has looked (may be late at any
                // distance you can still reach the stop from, moving toward it counts); before that `DueLeft` as it was
                chosenToCome = DockLook.stays(machineVerdict(k),
                                              otherwise: Self.dueVerdict(k.first, metres: Self.metres(loc, to: k.first), now: now) != .left)
                if chosenToCome, !list.contains(where: { $0.key == k.key }) { list.append(k) }
            }
        }
        // The ones you can still make: not cancelled, and you'd have had to set off at most a minute and a half ago;
        // (travel S5, plan-15) the ride you chose while its own times say it is still to come.
        let chosenKey: String? = chosenToCome ? chosen?.key : nil
        let ok0 = list.filter { !$0.first.cancelled && ($0.start >= now.addingTimeInterval(-90) || $0.key == chosenKey) }
        // (0.52.1) "Find another way": not on the train NS says ends early, while there is another way
        let ok1 = avoidTrains.isEmpty ? ok0 : ok0.filter { t in !t.rides.contains { $0.isTrain && avoidTrains.contains($0.num) } }
        let ok = ok1.isEmpty ? ok0 : ok1
        // The one you're waiting for at its stop, just past its time, is still the one: buses run late without the live
        // data knowing. Keep it for a few minutes instead of quietly swapping in another bus (or another line).
        // (0.54.24) By `DueLeft`: a live time (Transitous's, else OVapi's trip updates) keeps it until just after that
        // time, however late; without one, "may be late" for `DueLeft.grace` (it was 6 minutes, also past a live time).
        // (travel S6a, K10) Once the dock machine has looked at it, its Reach verdict decides (`DockLook.stays`): kept
        // unless left or cancelled, "may be late" at any distance you can still reach the stop from, at any speed; the
        // Go card and the dock say so from the same frame. Before its first look, `DueLeft` within 200 m as it was.
        if held == nil, let cur0 = best, !cur0.first.cancelled, !ok.contains(where: { $0.first.tripId == cur0.first.tripId }),
           case let cur = Self.fedTrip(cur0, fed),
           min(cur.first.departure, cur.first.scheduledDeparture) < now.addingTimeInterval(60),
           DockLook.stays(machineVerdict(cur0), otherwise: lateKeeps(cur, loc: loc, now: now)) {
            if cur != cur0 { best = cur }
            others = Self.nextOnes(ok.filter { $0.first.tripId != cur.first.tripId }); sameWays = ok
            error = nil
            updated = now
            return
        }
        // The one you're on your way to, that the planner now leaves out because at its walking pace you can't make it:
        // at a brisk walk you still can. Keep it rather than swap in a worse one (the Go card's "Hurry" is the dock
        // machine's `canRun`). (travel S6a) The machine's verdict once it has looked (`DockLook.makes`), else as it was.
        if held == nil, let cur = best, !cur.first.cancelled, !ok.contains(where: { $0.first.tripId == cur.first.tripId }),
           (trip?.phase ?? .idle) == .idle,
           DockLook.makes(machineVerdict(cur), otherwise: briskMakes(cur, loc: loc, now: now)) {
            others = Self.nextOnes(ok.filter { $0.first.tripId != cur.first.tripId }); sameWays = ok
            error = nil
            updated = now
            return
        }
        // (night fix) held: that one, as this answer has it; nothing below picks another
        var pick: DoorTrip? = held?.trip ?? ok.min(by: Self.sooner)
        if held == nil, let dl = deadline {
            // be there by a time: the one that leaves the latest and still makes it, with changes you're not likely to
            // miss (or else the soonest there)
            let onTime = ok.filter { $0.end <= dl.addingTimeInterval(60) }
            // a safe one leaves at most 35 minutes before the latest that makes it
            let latest = onTime.map(\.start).max()
            let safe = onTime.filter { Risk.penalty($0) < Risk.safe && $0.start >= (latest ?? .distantPast).addingTimeInterval(-35 * 60) }
            pick = (safe.isEmpty ? onTime : safe).max(by: { ($0.start, -$0.rides.count, -Self.outside($0)) < ($1.start, -$1.rides.count, -Self.outside($1)) }) ?? pick
        }
        // Stay with the one you're catching unless another is clearly better: a minute sooner there (or, for a planned
        // trip, still in time and leaving two minutes later).
        if held == nil, let cur = best, let p = pick, p.first.tripId != cur.first.tripId,
           let same = ok.filter({ $0.first.tripId == cur.first.tripId }).min(by: Self.sooner) {
            if let dl = deadline {
                if same.end <= dl.addingTimeInterval(60) && p.start < same.start.addingTimeInterval(120)
                    && (Risk.penalty(same) < Risk.safe || Risk.penalty(p) >= Risk.penalty(same)) { pick = same }
            } else if Risk.score(p) > Risk.score(same) - 1 {
                pick = same
            }
        }
        // The ride you chose stays your trip, whatever's faster (a way that beats it outright is a note, once); one you
        // can't catch any more goes, and then it's the fastest again.
        if held == nil, let c = chosen {
            if let mine = ok.first(where: { $0.key == c.key }) {
                if !quiet, let p = pick, p.id != mine.id, ChosenRide.beats(start: p.start, end: p.end, chosenStart: mine.start, chosenEnd: mine.end),
                   toldBeats.insert(p.first.tripId).inserted {
                    remark("Faster: \(Self.what(p.first)) at \(Fmt.hhmm(p.first.departure)), \(d.short) \(Fmt.hhmm(p.end)) · it stays with the one you chose")
                }
                pick = mine
            } else {
                dropChosen(.left)
            }
        }
        guard let p = pick else {
            if quiet { return }
            if !found.isEmpty || best == nil {
                best = nil; others = []
                error = "No way to \(d.short) found from here right now. It tries again in a few seconds." + (why.map { "\n\($0)" } ?? "")
            }
            return
        }
        let prev = best
        // (night fix, dock-2) A switch takes the dock's "has it left" clock with it (it stayed on the old one: "Your
        // 18:08 has left · next 18:38" while bus 5 still came), unless the old one has really left (`DockHold.follows`):
        // then the dock says so and offers this one ("Take 18:38").
        if docked, let dt = dockedTrip, dt != p.first.tripId, !dockedLeft(prev, loc: loc, now: now) {
            dockedTrip = p.first.tripId; dockedDeparture = p.first.departure
            dockWhy = "dock follows"            // (travel S5) the core's record of this switch
        }
        best = p
        others = Self.nextOnes(ok.filter { $0.first.tripId != p.first.tripId }); sameWays = ok
        error = nil
        if let h = held { logHold(h, loc: loc) }
        if quiet { return }
        updated = now
        if let prev, prev.first.tripId != p.first.tripId {
            await switched(from: prev, to: p, found: found)
        } else if prev != nil {
            changed(p)
        }
        if prev == nil || prev!.first.tripId != p.first.tripId {
            told[p.first.tripId] = p.first.live ? p.first.delay : 0
            toldEnd = p.end
        }
        if let m = missed, now.timeIntervalSince(m.at) >= 120, trip?.phase == .idle {
            missed = nil
            // (travel S6b) the dock's own notice for that ride (has left, too late) said it already: not twice; (S6b
            // review, K10) and while the dock machine has that trip it tells "has left" itself, held while you wait at
            // the stop for a bus with no live time, so this never says it before (or instead of) the machine
            if Self.coreTold(["left", "tooLate"], m.trip.first) || Self.coreOwns(m.trip) { return }
            tell("\(Self.title(m.trip.first)) has left", "Next: \(Self.what(p.first)) at \(Fmt.hhmm(p.first.departure)) from \(Fmt.place(p.first.fromStop)) · \(d.short) \(Fmt.hhmm(p.end))", kind: "late")
        }
    }

    // MARK: the one you wait for stays (night fix, `DockHold`)

    /// The docked one you're waiting for or getting on, as an answer has it (`heldTrip`).
    typealias Held = (trip: DoorTrip, why: DockHold.Why, late: Bool)
    private var holdLogged: String?                 // the last hold in the field log (once per trip and reason)

    /// `DockHold`'s input for a first ride `metres` from you.
    private func holdInput(_ r: Ride, metres: Double?, now: Date) -> DockHold.Input {
        var i = DockHold.Input(scheduled: r.scheduledDeparture.timeIntervalSince1970, now: now.timeIntervalSince1970)
        i.live = r.live ? r.departure.timeIntervalSince1970 : nil
        i.cancelled = r.cancelled
        i.metres = metres
        i.speed = max(0, trip?.currentSpeed ?? 0)
        return i
    }

    /// From `loc` to a ride's first stop, in metres (nil: not known).
    private static func metres(_ loc: CLLocation?, to r: Ride) -> Double? {
        guard let l = loc, let a = r.fromLat, let o = r.fromLon else { return nil }
        return l.distance(from: CLLocation(latitude: a, longitude: o))
    }

    /// The one it watches (or watched, while you were moving; or the one you just took, before its first look) that
    /// you're waiting for or getting on, as `list` has it (its rides, else its first ride with most of the rest), with
    /// OVapi's live time; nil: nothing holds it.
    private func heldTrip(_ list: [DoorTrip], fed: [String: Date], loc: CLLocation, now: Date) -> Held? {
        guard !demo, (trip?.phase ?? .idle) == .idle, let cur0 = best ?? lastWatched ?? chosen, cur0.first.fromId != "onboard" else { return nil }
        // (travel S5) as this answer has it by its whole key; else as it was (another itinerary is not the one you wait for),
        // (travel S5 fix) its first ride's times from an answer trip that starts with that ride (they froze while held)
        let same: DoorTrip? = cur0.answered(in: list)
        let cur: DoorTrip = Self.fedTrip(same ?? cur0, fed)
        guard !cur.rides.contains(where: \.cancelled) else { return nil }
        let i: DockHold.Input = holdInput(cur.first, metres: Self.metres(loc, to: cur.first), now: now)
        let why: DockHold.Why = DockHold.hold(i)
        guard why != .none else { return nil }
        let late: Bool = why == .waiting && DockHold.verdict(i) == .mayBeLate
        return (cur, why, late)
    }

    /// Has the docked departure really left (`DockHold.follows`)? `prev`: the one it watched until now.
    private func dockedLeft(_ prev: DoorTrip?, loc: CLLocation, now: Date) -> Bool {
        guard let p = prev, p.first.tripId == dockedTrip else {
            // (already past it: the dock says it has left)
            return (dockedDeparture ?? .distantPast) < now.addingTimeInterval(-DueLeft.passGrace)
        }
        return !DockHold.follows(old: holdInput(p.first, metres: Self.metres(loc, to: p.first), now: now))
    }

    /// One field-log line per held trip and reason: "dock · keeps 5·6852 (waiting, 40 m, may be late)".
    private func logHold(_ h: Held, loc: CLLocation) {
        let f: Ride = h.trip.first
        let key: String = "\(f.tripId)|\(h.why.rawValue)|\(h.late)"
        guard holdLogged != key else { return }
        holdLogged = key
        let m: String = Self.metres(loc, to: f).map { "\(Int($0)) m" } ?? "? m"
        FieldLog.shared.add(.ride, "dock · keeps \(f.line)·\(String(f.tripId.suffix(4))) (\(h.why.rawValue), \(m)\(h.late ? ", may be late" : ""))")
    }

    // MARK: has it really left (0.54.24)

    /// (travel S6a, K10) The dock machine's Reach verdict on `t` when the core docks it and has looked at it
    /// (`frame.dock.verdict`), else nil (then the old rules below, until its first look).
    private func machineVerdict(_ t: DoorTrip) -> String? {
        let d: TC.DockFrame? = TravelHost.shared.frame.dock
        return DockLook.verdict(dockKey: d?.tripKey, verdict: d?.verdict, trip: t.key)
    }

    /// (0.54.24, before the dock machine's first look) Past its time, missing from the answer: kept by `DueLeft` within
    /// `DueLeft.nearMetres` of its stop, not at vehicle speed.
    private func lateKeeps(_ cur: DoorTrip, loc: CLLocation, now: Date) -> Bool {
        guard let m = Self.metres(loc, to: cur.first), m < DueLeft.nearMetres, (trip?.currentSpeed ?? 0) < 2.5 else { return false }
        return Self.dueVerdict(cur.first, metres: m, now: now) != .left
    }

    /// (before the dock machine's first look) Still to come, left out of the answer: you still make it at a brisk walk.
    private func briskMakes(_ cur: DoorTrip, loc: CLLocation, now: Date) -> Bool {
        guard let m = Self.metres(loc, to: cur.first) else { return false }
        let left: Double = cur.first.departure.timeIntervalSince(now)
        return left > 60 && m > 60 && m * 1.3 / 1.7 <= left
    }

    /// `DueLeft`'s verdict on a first ride, `metres` from its stop.
    static func dueVerdict(_ r: Ride, metres: Double?, now: Date) -> DueLeft.Verdict {
        var i = DueLeft.Input(scheduled: r.scheduledDeparture.timeIntervalSince1970, now: now.timeIntervalSince1970)
        i.live = r.live ? r.departure.timeIntervalSince1970 : nil
        i.metres = metres
        return DueLeft.verdict(i)
    }

    /// OVapi's predicted departures of the first buses of `trips` that have no live time and are close (`DueLeft.asks`).
    private func liveTimes(_ trips: [DoorTrip], now: Date) async -> [String: Date] {
        var asks: [TripUpdatesStore.Ask] = []
        var seen = Set<String>()
        for t in trips {
            let f = t.first
            // (a time it has from the feed already is asked again: it's the feed's, not Transitous's)
            let fedLate: Bool = fedIds.contains(f.tripId) && now.timeIntervalSince(f.departure) <= DueLeft.passGrace
            guard f.fromId != "onboard", seen.insert(f.tripId).inserted,
                  fedLate || DueLeft.asks(isTrain: f.isTrain, live: f.live && !fedIds.contains(f.tripId), cancelled: f.cancelled,
                                          scheduled: f.scheduledDeparture.timeIntervalSince1970, now: now.timeIntervalSince1970) else { continue }
            asks.append(TripUpdatesStore.Ask(tripId: f.tripId, stopId: f.fromId, scheduled: f.scheduledDeparture, line: f.line))
        }
        guard !asks.isEmpty else { return [:] }
        // (power P2, 1.3) the soonest asked bus's best known time sets the 2 MB feed's pace (`TripUpdatesPace`): its kept
        // OVapi time while that is live, else the planner's (review: as Android; `found0` has the planner's times only),
        // and every minute again while a kept OVapi time is 2 minutes off or past (`FedRecheck`)
        let askedIds: Set<String> = Set(asks.map(\.tripId))
        let asked: [(planned: Double, fed: Double?)] = trips.filter { askedIds.contains($0.first.tripId) }.map { t in
            let id: String = t.first.tripId
            let live: Bool = fedAt[id].map { TripUpdatesKeep.live(asOf: $0, now: now) } ?? false
            return (planned: t.first.departure.timeIntervalSince1970, fed: live ? fedTime[id]?.timeIntervalSince1970 : nil)
        }
        let pace: (departIn: Double?, fedIn: Double?) = FedRecheck.inputs(asked, now: now.timeIntervalSince1970)
        let departIn: Double? = pace.departIn, fedIn: Double? = pace.fedIn
        // (power P4) the relay's ask first (at most `TripLines.relayWait`; P4 review: twice, for one on its way for other
        // lines that this ask waits for first, `TripFeed`), then the whole feed with the 6 s it always had
        let fed: [String: TripUpdatesStore.Fed] = await Net.within(6 + TripFeed.relayWaits) {
            await TripUpdatesStore.shared.departures(asks, departIn: departIn, fedIn: fedIn)
        } ?? [:]
        // (travel S5, live-3) the last good feed is kept through a failed fetch, with its own age: its time is live while
        // that age is within OVapi's limit (`TripUpdatesKeep.live`); an older one is not taken as live here
        let at = Date()
        var got: [String: Date] = [:]
        for (id, f) in fed where TripUpdatesKeep.live(asOf: f.asOf, now: at) { got[id] = f.at; fedAt[id] = f.asOf; fedTime[id] = f.at }
        fedIds.formUnion(got.keys)
        return got
    }

    /// The trip with its first ride's live time from `fed` (unchanged when it has its own from Transitous, or none came).
    static func fedTrip(_ t: DoorTrip, _ fed: [String: Date]) -> DoorTrip {
        guard let d = fed[t.first.tripId], d != t.first.departure else { return t }
        return t.fedFirst(d)
    }

    // MARK: where to get on (0.25.1)

    /// The stops of the trips it looked up last (with when), for a look whose answer doesn't come in time (the same stop
    /// as before: no flip back), and for the saved answer.
    private var boardKept: [String: (at: Date, stops: [BoardAt.Stop])] = [:]
    private var applies = 0               // the answers handed to `apply`, numbered
    /// The first buses it looks up the stops of, per answer.
    static let reboardMax = 6
    /// How long an answer waits for those stops before it goes on screen as it is (the stops still come, `reboarded`).
    static let reboardWait: Double = 3
    /// The last answer handed to `apply` live, to use again when the stops come in late.
    private var lastAnswer: (list: [DoorTrip], loc: CLLocation, d: Place)?

    /// Each way's first bus got on at the stop of its own trip you walk to least while you still make it (`BoardAt`).
    /// The planner, and an earlier bus onto the same connection (`earlierWays`), take the stop that was asked about: in
    /// Veghel that was the bus station, a 9 minute walk back, while the same 158 calls round the corner at Bolkenplein a
    /// minute later. Buses only (not a train, not the one you're on), not when you're at its stop already. The ride and
    /// its leg, the alarm, the Live Activity and the on-board look all go by this ride's stop and time.
    /// `fetch`: false only uses the stops it has (the saved answer, put on screen at once).
    private func reboarded(_ list: [DoorTrip], loc: CLLocation, now: Date, fetch: Bool) async -> [DoorTrip] {
        guard !demo, !list.isEmpty else { return list }
        let you = GeoPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude)
        func wanted(_ t: DoorTrip) -> Bool {
            let f = t.first
            return !f.isTrain && f.fromId != "onboard" && f.walkBefore >= 2 && f.departure > now
        }
        var ids: [String] = []
        for t in list where wanted(t) && !ids.contains(t.first.tripId) { ids.append(t.first.tripId) }
        guard !ids.isEmpty else { return list }
        if fetch {
            // (0.40.1) The stops are fetched in a task of their own that the screen's 3 second wait doesn't cancel. Before,
            // a trip whose answer took longer than 3 s (a slow connection, Transitous busy, the requests queued behind
            // the plan and the departures) was cancelled, and asked again from scratch at the next look, and cut off
            // again: it never got the stops, and the 158 stayed at the bus station instead of Bolkenplein round the
            // corner. Now an answer that comes in late is kept, and puts the closer stop on screen when it lands.
            let ask = Array(ids.prefix(Self.reboardMax))
            let startedBy = applies
            let job = Task { @MainActor [weak self] () -> Bool in
                var gotNew = false
                await Transit.$urgent.withValue(true) {
                    await withTaskGroup(of: (String, [BoardAt.Stop]?).self) { g in
                        for id in ask {
                            g.addTask { (id, await Transit.boardStops(id, maxAge: RideTick.tripCache)) }
                        }
                        for await (id, s) in g {
                            guard let self, let s else { continue }
                            if self.boardKept[id] == nil { gotNew = true }
                            self.boardKept[id] = (Date(), s)
                        }
                    }
                }
                return gotNew
            }
            let inTime = await Net.within(Self.reboardWait) { await job.value } != nil
            boardKept = boardKept.filter { now.timeIntervalSince($0.value.at) < 600 }
            if !inTime {
                Task { @MainActor [weak self] in
                    // came in after the screen moved on: put it to use, unless a newer answer is on its way (that one
                    // reads `boardKept` itself)
                    guard await job.value, let self, self.applies == startedBy, let last = self.lastAnswer,
                          self.watching, self.dest == last.d, self.onBoard == nil else { return }
                    await self.apply(last.list, loc: self.here ?? last.loc, d: last.d, now: Date(), quiet: true)
                }
            }
        }
        var seen = Set<String>()          // (two answers' ways onto the same bus can now be one and the same)
        return list.map { t -> DoorTrip in
            guard wanted(t), let stops = boardKept[t.first.tripId]?.stops else { return t }
            let f = t.first
            let from: GeoPoint? = f.fromLat.flatMap { a in f.fromLon.map { GeoPoint(lat: a, lon: $0) } }
            let to: GeoPoint? = f.toLat.flatMap { a in f.toLon.map { GeoPoint(lat: a, lon: $0) } }
            guard let c = BoardAt.better(stops, fromId: f.fromId, from: from, departure: f.departure, to: to, toName: f.toStop,
                                         you: you, now: now, fromName: f.fromStop) else { return t }
            return t.boardingFirst(at: c.stop, walk: c.walk)
        }
        .filter { seen.insert($0.id).inserted }
    }

    private var earlierCache: [String: (at: Date, list: [DoorTrip])] = [:]

    /// Earlier ways onto `t` (looked up again every minute and a half, or when the one it watches changes).
    private func earlierWays(onto t: DoorTrip) async -> [DoorTrip] {
        let now = Date()
        if let c = earlierCache[t.id], now.timeIntervalSince(c.at) < 90 {
            // (still to come; whether you make it, and at which of its stops, `apply` decides: `reboarded`)
            return c.list.filter { $0.first.departure > now }
        }
        let list = await Transit.earlierWays(onto: t, now: now, further: true)
        earlierCache = earlierCache.filter { now.timeIntervalSince($0.value.at) < 90 }
        earlierCache[t.id] = (now, list)
        return list
    }

    /// (0.42.8) The next ones under the card: the five that get you there soonest, shown by when they leave (live).
    static func nextOnes(_ l: [DoorTrip]) -> [DoorTrip] {
        let five: [DoorTrip] = Array(l.sorted(by: sooner).prefix(5))
        return five.sorted { $0.first.departure < $1.first.departure }
    }

    /// Which gets you there first: the earliest arrival; the same arrival, then fewer changes, then the one that leaves later
    /// (less waiting around).
    static func sooner(_ a: DoorTrip, _ b: DoorTrip) -> Bool {
        // when you'd likely be there: the arrival, plus what a change you could well miss would cost (one train missed is
        // often 20 to 30 minutes)
        let sa = Risk.score(a), sb = Risk.score(b)
        if abs(sa - sb) >= 1 { return sa < sb }
        // the same: the one where you stand outside least (on the train sooner, out of the cold)
        let wa = outside(a), wb = outside(b)
        if abs(wa - wb) >= 1.5 { return wa < wb }
        if a.rides.count != b.rides.count { return a.rides.count < b.rides.count }
        return a.first.departure > b.first.departure
    }

    /// Where you are, for how long you'd wait outside (set on each look).
    static var waitFrom: CLLocation?

    /// Minutes you'd stand waiting: at each change, from getting there until it leaves; and at the first stop too when
    /// you're there already (from home you'd simply leave later).
    static func outside(_ t: DoorTrip, now: Date = Date()) -> Double {
        var w = 0.0
        if let h = waitFrom, let a = t.first.fromLat, let o = t.first.fromLon,
           h.distance(from: CLLocation(latitude: a, longitude: o)) < 250 {
            w += max(0, t.first.departure.timeIntervalSince(now) / 60)
        }
        for i in t.rides.indices.dropFirst() {
            let r = t.rides[i], p = t.rides[i - 1]
            w += max(0, r.departure.timeIntervalSince(p.arrival) / 60 - Double(r.walkBefore))
        }
        return w
    }

    /// The fastest way changed: say why, and that it's watching the new one now.
    private func switched(from old: DoorTrip, to new: DoorTrip, found: [DoorTrip]) async {
        let now = Date(), f = new.first
        let take = "\(Self.what(f)) at \(Fmt.hhmm(f.departure)) from \(Fmt.place(f.fromStop))"
        if old.first.departure < now.addingTimeInterval(-20) {
            if missed == nil { missed = (old, now) }         // wait a little: you may be on it
            return
        }
        let o = old.first
        let cancelled = await Self.isCancelled(o)
        guard watching else { return }
        if cancelled, Self.coreTold(["cancelled"], o) {
            return                                       // (travel S6b) the dock's own notice said it: not twice
        } else if cancelled {
            tell("\(Self.title(o)) at \(Fmt.hhmm(o.scheduledDeparture)) is cancelled", "Take \(take) instead · \(dest.short) \(Fmt.hhmm(new.end))", kind: "cancelled")
        } else if old.start < now.addingTimeInterval(-90), Self.coreTold(["tooLate", "left"], o) {
            return                                       // (travel S6b) the dock's own notice said it: not twice
        } else if old.start < now.addingTimeInterval(-90) {
            tell("Too late for \(Self.what(o))", "Take \(take) instead · \(dest.short) \(Fmt.hhmm(new.end))", kind: "late")
        } else if let dl = deadline, new.start > old.start {
            tell("You can leave later: \(Self.title(f)) at \(Fmt.hhmm(f.departure))", "Leave by \(Fmt.hhmm(DockRead.leave(new))) · still at \(dest.short) \(Fmt.hhmm(new.end)), in time for \(deadlineLabel ?? Fmt.hhmm(dl))", kind: "ok")
        } else {
            let oldNow = found.filter { $0.first.tripId == o.tripId }.min(by: { $0.end < $1.end }) ?? old
            let gain = Fmt.mins(oldNow.end.timeIntervalSince(new.end))
            tell("Faster: \(Self.title(f)) at \(Fmt.hhmm(f.departure))", "\(dest.short) \(Fmt.hhmm(new.end))\(gain >= 1 ? ", \(gain) min sooner" : "") · leave by \(Fmt.hhmm(DockRead.leave(new))) · from \(Fmt.place(f.fromStop))", kind: "faster")
        }
    }

    /// The same one, but later or earlier than you were told (or the rest of the trip moved).
    private func changed(_ p: DoorTrip) {
        let f = p.first
        if f.live {
            let dl = f.delay, last = told[f.tripId] ?? 0
            if abs(dl - last) >= 2 || (dl <= -1 && last > -1) || (dl == 0 && abs(last) >= 2) {
                // (travel S6b, SPEC 4.12) the core tells the delay (dock.late, dock.early, dock.onTimeAgain, once per id);
                // the arrival moved with it, so no "<dest> at" for it either
                told[f.tripId] = dl
                toldEnd = p.end
                return
            }
        }
        if let e = toldEnd, abs(p.end.timeIntervalSince(e)) >= 180 {
            toldEnd = p.end
            tell("\(dest.short) at \(Fmt.hhmm(p.end)) now", "Was \(Fmt.hhmm(e)) · still take \(Self.what(f)) at \(Fmt.hhmm(f.departure))", kind: "info", sound: false)
        }
    }

    // MARK: another departure from the stop (0.40)

    /// "From <stop>": take this departure instead of the one it watches. One of the ways it has: that one. Else the rest
    /// is planned from that stop with that bus or train (the planner as always), with your walk to the stop. It's your
    /// trip then as a ride you chose in Plan is, until it has left or is cancelled. False: not found.
    @discardableResult func chooseDeparture(tripId: String, departure: Date, stopId: String, walk given: Int? = nil) async -> Bool {
        guard isOpen, watching, !tripId.isEmpty else { return false }
        let pool: [DoorTrip] = [best].compactMap { $0 } + others
        if let t = pool.first(where: { $0.first.tripId == tripId }) {
            choose(t)
            return true
        }
        let d = dest
        let ids: [String] = PlanMemo.unique(d.ids)
        let at: Date = departure.addingTimeInterval(-60)
        let found: [DoorTrip] = await Transit.$urgent.withValue(true) { () async -> [DoorTrip] in
            var all: [DoorTrip] = []
            for b in ids {
                all += await Transit.plan(from: stopId, to: b, modes: nil, at: at, count: 4, maxTransfers: 4)
            }
            return all
        }
        guard isOpen, watching, dest == d else { return false }
        guard let t = found.filter({ $0.first.tripId == tripId }).min(by: { $0.end < $1.end }) else {
            remark("Couldn’t plan the rest of the way from that one just now")
            return false
        }
        let walk: Int = given ?? best.map { Fmt.place($0.first.fromStop) == Fmt.place(t.first.fromStop) ? $0.first.walkBefore : 0 } ?? 0
        let f: Ride = t.first.walking(walk)
        let rest: [Ride] = Array(t.rides.dropFirst())
        choose(DoorTrip(rides: [f] + rest, start: f.departure.addingTimeInterval(-Double(walk) * 60), end: t.end))
        return true
    }

    /// This one is your trip now (you picked it): watched, nothing told about the switch.
    private func choose(_ t: DoorTrip, how: TC.Dock.Take = .choose) {
        dockVerb = how                          // (travel S5) the core's record of this docked-key change
        chosen = t; chosenByHand = true; toldBeats = []
        browsing = false
        var rest: [DoorTrip] = others
        if let p = best, p.id != t.id { rest.insert(p, at: 0) }
        others = Self.nextOnes(rest.filter { $0.first.tripId != t.first.tripId })
        best = t
        // (0.48.0) the dock follows the one you picked (its "has left" is about this departure now)
        dockedTrip = t.first.tripId; dockedDeparture = t.first.departure
        missed = nil; error = nil
        told[t.first.tripId] = t.first.live ? t.first.delay : 0
        toldEnd = t.end
        remark("You chose \(Self.what(t.first)) at \(Fmt.hhmm(t.first.departure)) · \(dest.short) \(Fmt.hhmm(t.end)) · it watches that one now")
    }

    private static func isCancelled(_ r: Ride) async -> Bool {
        let b = await Transit.board(stopIds: [r.fromId], from: r.scheduledDeparture.addingTimeInterval(-5 * 60), n: 20)
        return b.first(where: { $0.tripId == r.tripId })?.cancelled ?? false
    }

    // MARK: on board already?

    /// Right as it opens: are you on a bus or train already? A fresh GPS fix (a few seconds at most); moving like a bus
    /// or train (or just were: standing at a stop on board), with one going your way right where its times put it, it
    /// plans from that one: stay on, or where to change. One more look a few seconds later to be sure you're with it
    /// (not in a car next to it), and the trip starts by itself. Otherwise it plans from where you are, as before.
    private func firstLook() async {
        guard let trip, trip.phase == .idle, !demo, watching, !lookRunning else { return }
        lookRunning = true
        defer { lookRunning = false }
        let opened = Date()
        var fix: CLLocation?
        // a fix from the last 20 seconds is good enough; else wait for one, two and a half seconds at most
        for _ in 0..<10 {
            if let f = trip.lastFix, f.horizontalAccuracy >= 0, f.horizontalAccuracy < 100, f.timestamp > opened.addingTimeInterval(-20) {
                fix = f
                break
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard watching else { return }
        }
        // (0.26.2: also by where your fixes went: in a train the GPS's own speed is often unknown or unsure)
        // (0.33: Motion & Fitness's "automotive" is moving like one at once; walking quickly or cycling isn't)
        guard let f = fix ?? trip.lastFix else { return }
        let byFixes = LiveStore.movingFix(f) || trip.movedRecently || OnBoardRules.movingByTrack(trip.recentFixes, now: Date())
        guard MotionRules.movingLikeVehicle(byFixes: byFixes, motion: Motion.shared.now(), speed: f.speed) else { return }      // not moving like a bus
        // moving like one: now it's really checking (and says so)
        lookingOnBoard = true
        defer { lookingOnBoard = false }
        let d = dest
        let moving = trip.movingLikeVehicle
        let history: @MainActor @Sendable () -> [Fix] = { trip.recentFixes }        // (read once its request is in)
        guard var ob = await Transit.$urgent.withValue(true, operation: { await Net.within(10, { await LiveStore.onBoardTrips(f, to: d, wasMoving: moving, reuse: true, history: history) }) }) ?? nil,
              watching, dest == d, trip.phase == .idle, !ob.1.isEmpty else { return }
        // (0.54.29) not the one you just ended a ride on (`WaitStart.ended`)
        guard !WaitStart.ended(trip.endedRides, now: Date()).contains(ob.0.vehicle.tripId) else { return }
        movingUnknown = false
        forgetSaved()
        // (0.54.29) the trip it watched (the departure you chose) stays the planned one while it confirms its guess
        let plannedTrip: DoorTrip? = asOf == nil ? (best ?? lastWatched) : nil
        heldPlan = plannedTrip
        defer { heldPlan = nil }
        onBoard = ob.0.vehicle
        best = ob.1.first; others = Array(ob.1.dropFirst())
        here = f; updated = Date(); error = nil
        // (The matcher: a look before your fixes span 20 s isn't sure either way and doesn't count, for a minute at
        // most; the plan from the one it found stays on screen meanwhile, and after that minute it's as if not seen.)
        let confirming = Date()
        var looks = 0
        while looks < 4 {
            if !MatchSettings.classic(), Date().timeIntervalSince(confirming) >= 60 { break }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard watching, dest == d, trip.phase == .idle, let v = onBoard else { return }
            let sure = MatchSettings.classic() || VehicleMatch.enough(trip.recentFixes)
            let R = MatchRules.current()
            // (0.54.29) the planned one is the departure you chose, not the guess, and the guess is taken only on evidence
            // (`WaitStart.confirms`): before, it got the planned head start and was taken at any rank
            let plannedRide: Ride? = plannedTrip?.first
            // (0.54.29) nor the one you just ended a ride on (`WaitStart.ended`): "another one fits you better" below would
            // move the guess onto it, and board() then start it (the guard above checks only the first guess)
            let ranked = await trip.matchVehicles(mode: nil, excluding: WaitStart.ended(trip.endedRides, now: Date()),
                                                  planned: plannedRide?.tripId, place: "confirm")
            guard watching, dest == d, trip.phase == .idle else { return }
            let judgedNow: [WaitStart.Seen] = ranked.map { WaitStart.Seen(id: $0.vehicle.tripId, cost: $0.cost, isTrain: $0.vehicle.isTrain) }
            let sureOfIt: Bool = WaitStart.confirms(guess: v.tripId, planned: plannedRide?.tripId, plannedIsTrain: plannedRide?.isTrain,
                                                    seen: judgedNow, close: R.close)
            // (travel S2a, SPEC 4.6) the confirm is a look at the start gate (`place: confirm`, `WaitStart.confirms` its
            // `ready`; the guess's ways are planned from it, so its calls get you there); it starts only on the gate's
            // `startRide`, through `startOn` as the board look's
            // (S2a fix) the guess is the look's pick: the gate takes the yes for it, and runs it as a tie with its own best
            // when it ranks them apart; while the dock holds its ride against another line, that ride is the pick
            // (`holdDocked`: the line 2 against the docked 370, 0.54.29)
            let ready: Bool = sureOfIt && best != nil && ranked.contains { $0.vehicle.tripId == v.tripId }
            let now = Date()
            // (travel S2b, rule 7) near the stop as Android has it: by its own GPS with you, or you within 300 m of its stop
            let toStop: Double? = toItsStop(plannedRide)
            let rows: [TC.LookIn.Candidate] = ranked.prefix(4).map { m in
                StartLook.candidate(m, planned: plannedRide?.tripId, docked: dockedTrip, calls: m.vehicle.tripId == v.tripId ? .yes : .unknown)
            }
            let cs: [TC.LookIn.Candidate] = GatePick.withNearStop(rows, toStop: toStop)
            var look = gateLook(place: "confirm", cs, planned: plannedRide, watched: plannedTrip,
                                ended: WaitStart.ended(trip.endedRides, now: now),
                                moving: WaitStart.moving(WaitStart.since(trip.speedFixes, ended: trip.rideEndedAt), now: now),
                                ready: ready, now: now)
            look.pick = v.tripId
            var gm: [Match] = ranked
            if let m = holdDocked(&look, planned: plannedRide, cost: R.oneLookWatched + R.close, now: now) { gm.append(m) }
            // (the guess's way is planned from where it found you: as before S2a, not got on elsewhere, `repoint`)
            let guess: String = v.tripId
            let ctx = GateLook(matches: gm, close: R.close, watched: plannedTrip, fixes: trip.recentFixes, how: { _ in "Go board" },
                               repoint: { $0 != guess })
            if sendsLook(look), await runGate(TravelHost.shared.send(.look(look)), ctx) != nil { return }
            guard watching, dest == d, trip.phase == .idle else { return }
            if look.ready, TravelHost.shared.frame.start?.decision == .start { break }   // its stop is where you are: plan from here
            guard sure else { continue }
            looks += 1
            // another one fits you better: plan from that one, and look once more
            if let m = ranked.first, let loc = trip.lastFix,
               let o2 = await LiveStore.onBoardTrips(loc, to: d, tripId: m.vehicle.tripId, reuse: true), !o2.1.isEmpty, watching, dest == d {
                ob = o2
                onBoard = o2.0.vehicle
                best = o2.1.first; others = Array(o2.1.dropFirst()); updated = Date()
            }
        }
        // not seen with it again (or not sure for a whole minute): it plans from where you are right away (and still
        // notices when you're on one)
        onBoard = nil; best = nil; others = []
        await refresh()
    }

    // MARK: on board?

    /// Every few seconds while it watches (0.42.4, `WaitStart`): are you moving like a bus or train, with one that fits
    /// your GPS and takes you on? Wherever you got on (a stop before the planned one too): the ride it watches, another
    /// departure of its line (an earlier 305), or another line that gets you there. Sure of one that doesn't: the wrong-bus
    /// alert. Each look's call goes to the field log. It returns what it saw, for the pace of the looks (a new key each
    /// look while it's on its way to starting keeps them quick).
    /// (Before 0.42.4 one that wasn't among the ways on screen needed the same best twice in a row and a second matcher
    /// to agree on exactly that trip, and nothing was looked at while the bus stood at a stop: boarding the earlier 305
    /// at the bus station, with the 306 on the same road, it never started.)
    private func checkBoarding(_ last: String?) async -> String? {
        guard let trip, WaitStart.lookRuns(watching: watching, tripIdle: trip.phase == .idle, demo: demo) == nil else { return nil }
        let R = MatchRules.current()
        // (only a live answer is one it's watching: a saved one gets no head start; kept while the screen says "moving")
        let live: Bool = asOf == nil
        // (0.54.29) while the first look confirms its guess (on screen as `best`), the trip it watched before stays planned
        if live, heldPlan == nil, let b = best { lastWatched = b }
        let watched: DoorTrip? = live ? (heldPlan ?? best ?? lastWatched) : nil
        let planned: Ride? = watched?.first
        // (0.54.29) not again on the one you just ended a ride on, and your moving counted from then (`WaitStart.ended`)
        let ended: Set<String> = WaitStart.ended(trip.endedRides, now: Date())
        let ranked: [Match] = await trip.matchVehicles(mode: nil, excluding: ended, planned: planned?.tripId, place: "board")
        guard watching, trip.phase == .idle else { return nil }
        let now = Date()
        let fixes: [Fix] = trip.recentFixes
        // (0.42.21) the speed by every fix, rough ones too (`VehicleSpeed`): a rough fix in a train says 0
        let speedFixes: [Fix] = WaitStart.since(trip.speedFixes, ended: trip.rideEndedAt)
        let moving: WaitStart.Moving = WaitStart.moving(speedFixes, now: now)
        let hint: WaitStart.Hint = WaitStart.hint(Motion.shared.now())
        let fast: Bool = WaitStart.movingRule(moving, motion: hint) == nil
        if fast != atVehicleSpeed { atVehicleSpeed = fast }
        if fast { if fastSince == nil { fastSince = now } } else if moving.seconds <= 0 { fastSince = nil }
        movingSome = moving.seconds > 0                 // (power P2 review, `LookEnd`: getting on, before half a minute)
        // (0.43.5) standing at the stop with the bus (`StandingWith`): asked Yes / No; once it leaves with you, started
        // at once (no further looks)
        // (travel S2a) the stand rule's "it left with you" is a look at the start gate with that one alone (`ready`); it
        // starts only on the gate's effect
        if let hit = await standLook(moving: fast, now: now) {
            guard watching, trip.phase == .idle else { return nil }
            let v: Vehicle = hit.1
            let stand: Match = standMatch(v, now: now)
            // (travel S2b, rule 7) you stood with it at its stop: near the stop
            var standing: TC.LookIn.Candidate = StartLook.candidate(stand, planned: planned?.tripId, docked: dockedTrip, calls: .yes)
            standing.nearStop = true
            var look = gateLook(place: "board", [standing],
                                planned: planned, watched: watched, ended: ended, moving: moving, ready: true, now: now)
            look.pick = v.tripId
            let ctx = GateLook(matches: [stand], close: 0, watched: hit.0, fixes: fixes, how: { _ in "standing with it, then moving with it" })
            if let k = await runGate(TravelHost.shared.send(.look(look)), ctx) { return "\(k)|start" }
        }
        guard watching, trip.phase == .idle else { return nil }
        let stretch = VehicleSpeed.stretch(speedFixes, now: now, window: WaitStart.window)
        let kind: VehicleSpeed.Kind = VehicleSpeed.kind(speed: moving.speed, stretchSpeed: stretch.speed)
        let fitting: [Match] = ranked.filter { VehicleSpeed.fits(kind, isTrain: $0.vehicle.isTrain) }
        var cands: [WaitStart.Candidate] = await candidates(fitting, planned: planned, close: R.close, now: now)
        guard watching, trip.phase == .idle else { return nil }
        // (0.43.2) nothing fits while you move like a bus: the planned bus by its route alone (`BoardStart.onRoute`: a
        // late one without GPS of its own, its times far off, isn't listed near you)
        var route: BoardStart.Route?
        if cands.isEmpty, fast, let p = planned, !p.isTrain, VehicleSpeed.fits(kind, isTrain: false), (ranked.first { $0.vehicle.tripId == p.tripId }?.gpsAge ?? .infinity) > WaitStart.gpsFresh {
            route = await onItsRoute(p, fixes: fixes, now: now)
            guard watching, trip.phase == .idle else { return nil }
            if let r = route, r.fits {
                var c = WaitStart.Candidate(id: p.tripId, label: TripManager.logLabel(Vehicle(tripId: p.tripId, line: p.line, isTrain: false)),
                                            line: p.line, cost: R.oneLookWatched + R.close)
                c.planned = true; c.plannedLine = true; c.reaches = true; c.toward = true; c.byRoute = true
                cands = [c]
            }
        }
        let rules = WaitStart.Rules(oneLook: R.oneLookWatched, close: R.close)
        var out: WaitStart.Outcome = WaitStart.step(waitState, moving: moving, motion: hint, candidates: cands, rules: rules)
        waitState = out.state
        // (0.42.25) nothing to choose from while you move: why, per source ("no candidates · ns 0 (3 far) · ovapi 0 …")
        if cands.isEmpty, fast, let why = trip.emptyWhy["board"] {
            out = WaitStart.Outcome(state: out.state, call: out.call,
                                    line: out.line.replacingOccurrences(of: "no candidates", with: why), progress: out.progress)
        }
        // (0.43.2) and why the planned bus isn't one by its route ("· its route: not from its stop")
        if cands.isEmpty, fast, let r = route, !r.fits {
            out = WaitStart.Outcome(state: out.state, call: out.call, line: out.line + " · its route: " + r.why, progress: out.progress)
        }
        let busy: Bool = moving.seconds > 0 || !cands.isEmpty
        switch out.call {
        case .start: logLook(out.line, key: "start", busy: true, now: now)
        case .wrongBus: logLook(out.line, key: "wrong bus", busy: true, now: now)
        case .hold(let why): logLook(out.line, key: why, busy: busy, now: now)
        }
        // (travel S2a, SPEC 4.6) the start gate decides: every candidate on its own evidence, `WaitStart`'s call as the
        // place's own rule (`ready`, its start the look's `pick`: run as a tie with the gate's best when the gate ranks it
        // apart); a start only on its `startRide`, "Which one?" on its `ask`
        var matches: [Match] = fitting
        if route?.fits == true, let p = planned, !matches.contains(where: { $0.vehicle.tripId == p.tripId }) {
            // (0.43.2) the planned bus by its route: by its timetable, on your road
            matches.append(Match(vehicle: Vehicle(tripId: p.tripId, line: p.line, isTrain: false), meters: 0,
                                 score: R.oneLookWatched + R.close, cost: R.oneLookWatched + R.close))
        }
        let pick: String? = { if case .start(let id) = out.call { return id } else { return nil } }()
        var look = gateLook(place: "board", gateCandidates(cands, matches: matches, planned: planned, toStop: toItsStop(planned)), planned: planned,
                            watched: watched, ended: ended, moving: moving, ready: pick != nil, now: now)
        look.pick = pick
        if let m = holdDocked(&look, planned: planned, cost: R.oneLookWatched + R.close, now: now) { matches.append(m) }
        let routeHow: String = BoardStart.how(moving, along: route?.along ?? 0)
        let speedHow: String = VehicleSpeed.how(moving, kind: kind)
        let byRoute: String? = cands.first { $0.byRoute }?.id
        let ctx = GateLook(matches: matches, close: R.close, watched: watched, fixes: fixes,
                           how: { $0 == byRoute ? routeHow : speedHow })
        let sent: Bool = sendsLook(look)
        if sent, let k = await runGate(TravelHost.shared.send(.look(look)), ctx) { return "\(k)|start" }
        guard watching, trip.phase == .idle else { return nil }
        // (travel S2b, SPEC 4.6 rule 7, dock-11) "On the 305? Checking…" names only the vehicle the gate saw near the stop
        // at E2 or higher (`boardingVehicle`): speed alone, or a fit by the timetable alone, is "moving" with "Which one?"
        let boarding: Vehicle? = boardingSeen(look, sent: sent, matches)
        switch out.call {
        case .start(let id):
            // the gate holds it (a tie asked, a look short, refused): the looks stay quick
            if watching { seen = boarding }
            return "\(id)|\(Int(now.timeIntervalSince1970))"
        case .wrongBus(let id):
            if let m = ranked.first(where: { $0.vehicle.tripId == id }) { await tellWrongBus(m.vehicle, planned: planned) }
            return id
        case .hold:
            seen = boarding
            guard let id = ranked.first?.vehicle.tripId else { return nil }
            // (on its way to starting, or in the first 3 minutes at bus speed: a new key each look keeps them every 6 s;
            // after that the looks back off as before; while the gate asks "Which one?", every 6 s too)
            let early: Bool = fastSince.map { now.timeIntervalSince($0) < 180 } ?? (moving.seconds > 0)
            return out.progress > 0 || early || !gateAsk.isEmpty ? "\(id)|\(Int(now.timeIntervalSince1970))" : id
        }
    }

    // MARK: (travel S2a) the start gate

    /// What a look's `startRide` starts with: the look's matches (the vehicle and its rivals about as good), the way it
    /// watched, your fixes, and the words for how it knew (`how(key)`).
    private struct GateLook {
        let matches: [Match]
        let close: Double
        let watched: DoorTrip?
        let fixes: [Fix]
        let how: (String) -> String
        /// Whether a start on that key looks where you got on (`boardedFrom`); the confirm's guess does not (its way is
        /// planned from where it found you, as before S2a).
        var repoint: (String) -> Bool = { _ in true }
    }

    /// (travel S2a fix) Whether a look goes to the start gate: while the first look confirms its guess
    /// (`lookingOnBoard`), only a ready one. The confirm's looks and the board look's share one start memory, so a
    /// not-ready look of the one set the other's looks in a row back to 0 and closed its "Which one?".
    private func sendsLook(_ look: TC.LookIn) -> Bool {
        look.ready || !lookingOnBoard
    }

    /// (travel S2b, SPEC 4.6 rule 7) m: you from the stop you board at (the watched ride's first stop); nil: not known.
    /// A candidate is "near the stop" (`GatePick.nearStop`, as Android's `StartLook.nearStop`) by its own GPS moving with
    /// you, or while you are within `BoardAsk.gateNearStop` (300 m) of it; the best of those at E2 or higher is the one
    /// "boarding" names.
    private func toItsStop(_ r: Ride?) -> Double? {
        guard let r, let a = r.fromLat, let o = r.fromLon, let h = trip?.lastFix ?? here else { return nil }
        return h.distance(from: CLLocation(latitude: a, longitude: o))
    }

    /// (travel S2b, SPEC 4.6 rule 7, dock-11) The vehicle "boarding" names after a board look: the gate's
    /// `boardingVehicle` for it (the best candidate at E2 or higher near the stop), as the frame has it when the look was
    /// sent, else by the same rule on this look (`TC.Start.boardingVehicle`); nil: none.
    private func boardingSeen(_ look: TC.LookIn, sent: Bool, _ ms: [Match]) -> Vehicle? {
        let f: TC.StartFrame? = TravelHost.shared.frame.start
        let key: String? = sent && f?.place == look.place ? f?.boardingVehicle?.key : TC.Start.boardingVehicle(look)?.key
        guard let k = key else { return nil }
        return StartLook.vehicle(k, in: ms) ?? gateSeen[k]
    }

    /// (travel S2a fix) The ride the dock holds now (`DockHold.hold` on the docked ride as the watch has it,
    /// `GoWatch.current`: you wait at its stop as it is due, or go at vehicle speed by its stop around its time), as a
    /// vehicle; nil: none held, or its line not known.
    private func dockHeld(now: Date) -> Vehicle? {
        guard let id = dockedTrip else { return nil }
        let b: GoWatch.Ride? = best.map { Self.watchRide($0.first) }
        let d = GoWatch.Docked(trip: id, departure: dockedDeparture?.timeIntervalSince1970)
        guard let r = GoWatch.current(docked: d, best: b, seen: watchSeen) else { return nil }
        let loc: CLLocation? = trip?.lastFix ?? here
        let i: DockHold.Input = GoWatch.hold(r, metres: Self.watchMetres(loc, to: r), speed: trip?.currentSpeed ?? 0,
                                             now: now.timeIntervalSince1970)
        guard DockHold.hold(i) != .none else { return nil }
        let ways: [DoorTrip] = [heldPlan, lastWatched, chosen, best].compactMap { $0 } + others + sameWays
        if let w = ways.first(where: { $0.first.tripId == id }) {
            return Vehicle(tripId: id, line: w.first.line, isTrain: w.first.isTrain)
        }
        return dockedSeen?.tripId == id ? dockedSeen : nil
    }

    /// (travel S2a fix; 0.54.29, the line 2 against the docked 370) A look the place's rule said yes to, while the dock
    /// holds its ride (`dockHeld`) and the gate's best is another line without its own GPS moving with you: the docked
    /// ride is its pick (`GatePick.held`), a row by its timetable when the matcher left it out. The gate asks "Which
    /// one?" and starts the docked one at the 3rd unanswered look (U4), never the other line by itself. The match to
    /// start it on when it was added; nil: added none (the look as it was when it is not that case).
    private func holdDocked(_ look: inout TC.LookIn, planned: Ride?, cost: Double, now: Date) -> Match? {
        guard look.ready, let v = dockHeld(now: now) else { return nil }
        var l: TC.LookIn = look
        let added: Bool = !l.candidates.contains { $0.key == v.tripId }
        if added {
            l.candidates.append(GatePick.dockedRow(key: v.tripId, line: v.line, isTrain: v.isTrain, planned: planned?.tripId == v.tripId))
        }
        guard let p = GatePick.held(l, docked: v.tripId, held: true) else { return nil }
        l.pick = p
        look = l
        if heldLogged != v.tripId {
            heldLogged = v.tripId
            FieldLog.shared.add(.match, "wait · the dock holds \(TripManager.logLabel(v)) · asks before another line")
        }
        return added ? Match(vehicle: v, meters: 0, score: cost, cost: cost) : nil
    }

    /// `WaitStart`'s candidates for the gate, each with its own evidence from its own match (match-15: never the shared
    /// last look's GPS age) and whether it takes you on (`callsAtTarget`; one that neither goes there nor heads your
    /// way does not fit: "not your way"; nor one of another kind than planned without a sure fix of its own).
    /// (travel S2b, rule 7) `toStop`: m, you from the stop you board at (`toItsStop`): a candidate is "near the stop" by
    /// its own GPS moving with you, or within 300 m of it (`GatePick.nearStop`).
    private func gateCandidates(_ cands: [WaitStart.Candidate], matches: [Match], planned: Ride?, toStop: Double?) -> [TC.LookIn.Candidate] {
        var out: [TC.LookIn.Candidate] = []
        for c in cands {
            guard let m = matches.first(where: { $0.vehicle.tripId == c.id }) else { continue }
            // why it does not fit you, as `WaitStart` judges it (another kind than planned starts only by its own sure
            // GPS, 0.54.29: never by the gate's tie or liveness either); Android's `StartLook.fail`
            let fail: String? = c.reaches == false && c.toward != true ? "not your way"
                : (!c.mayStart ? "another kind than planned, no sure GPS of its own" : nil)
            var g = StartLook.candidate(m, planned: planned?.tripId, docked: dockedTrip, fail: fail, calls: StartLook.calls(c.reaches))
            if c.byRoute { g.evidence = .timetable; g.planned = true }
            g.nearStop = GatePick.nearStop(g, toStop: toStop)
            out.append(g)
        }
        return out
    }

    /// A look for the gate (SPEC 4.6): its candidates, the planned and docked ride, the rides just ended, the watched
    /// ride with its verdict, how you move, and whether the planned ride may start by its timetable now.
    private func gateLook(place: String, _ cs: [TC.LookIn.Candidate], planned: Ride?, watched: DoorTrip?, ended: Set<String>,
                          moving: WaitStart.Moving, ready: Bool, now: Date) -> TC.LookIn {
        let allowed: Bool = planned.map { TimetableStart.allowed(now: now, departure: $0.departure) } ?? false
        return TC.LookIn(t: now.timeIntervalSince1970, tz: TravelHost.tz(now), place: place, movingMps: moving.speed,
                         movingS: moving.seconds, roughAcc: StartLook.roughAcc(trip?.lastFix?.horizontalAccuracy), ready: ready,
                         watched: StartLook.watched(line: watched?.first.line), justEnded: StartLook.ended(ended),
                         timetableAllowed: allowed, target: planned?.toStop, candidates: cs)
    }

    /// The bus or train you stood with and left with (`StandingWith`), by its own GPS: that fix's own age (an NS train's
    /// position has none of its own, stamped when fetched: no GPS age for the gate, live-14, `Match.noOwnAge`).
    private func standMatch(_ v: Vehicle, now: Date) -> Match {
        var m = Match(vehicle: v, meters: 0, score: 0, cost: 0)
        let g: VehicleGPS? = RealPositionsStore.shared.gps(for: v.tripId, isTrain: v.isTrain, now: now)
        m.byGPS = g != nil
        m.gpsAge = g.map { max(0, now.timeIntervalSince($0.fix.at)) }
        m.noOwnAge = m.byGPS && StartLook.noOwnAge(v.tripId, isTrain: v.isTrain)
        return m
    }

    /// (travel S2a, SPEC 3.7, A.3) The gate's effects for a look, run through the existing paths: `startRide` starts on
    /// that one through `startOn` (refusing "a long way round" only with the effect's flag) and tells the gate how it
    /// went (`startResult`); `ask` puts "Which one?" in the dock and, loud, tells you once a minute; no ask: none open.
    /// The key started on; nil: none. One of the two callers of `startOn` (`TravelHost.effectRunners`).
    private func runGate(_ fx: [TC.Effect], _ ctx: GateLook) async -> String? {
        for m in ctx.matches { gateSeen[m.vehicle.tripId] = m.vehicle }
        var asked: [Vehicle]?
        var started: String?
        for e in fx {
            switch e {
            case .startRide(let key, _, let flag):
                guard started == nil, watching, trip?.phase == .idle, let v = StartLook.vehicle(key, in: ctx.matches) else { continue }
                let cost: Double? = ctx.matches.first { $0.vehicle.tripId == key }?.cost
                let couldBe: [Vehicle] = cost.map { c in
                    ctx.matches.filter { $0.vehicle.tripId != key && $0.cost < c + ctx.close }.map(\.vehicle)
                } ?? []
                let why: String? = await startOn(v, couldBe: couldBe, watched: ctx.watched, fixes: ctx.fixes, how: ctx.how(key), allowLongWayRefusal: flag, repoint: ctx.repoint(key)) // TC: effect S2a
                TravelHost.shared.send(.startResult(TC.StartResultIn(t: Date().timeIntervalSince1970, key: key, refused: why)))
                if let why { FieldLog.shared.add(.match, "wait · \(TripManager.logLabel(v)) · not started: \(why)") } else { started = key }
            case .ask(let a):
                asked = a.rows.compactMap { gateSeen[$0] }
                if a.loud { tellGateAsk(asked ?? []) }
            default:
                break
            }
        }
        let rows: [Vehicle] = started == nil ? (asked ?? []) : []
        if gateAsk != rows { gateAsk = rows }
        return started
    }

    /// A row of the gate's "Which one?" picked: the gate's answer (`user`), started through `startOn` as a look's start
    /// is (a pick is never refused as a long way round).
    func pickGate(_ key: String) {
        guard let trip, trip.phase == .idle, gateSeen[key] != nil else { return }
        gateAsk = []
        Task { @MainActor [weak self] in
            await self?.runPicked(TravelHost.shared.send(.user(TC.UserIn(t: Date().timeIntervalSince1970, pick: key))))
        }
    }

    /// (travel S2a, SPEC 3.7, A.3) The gate's effects for a pick: its `startRide` through `startOn`, its result back to
    /// the gate. The other caller of `startOn` (`TravelHost.effectRunners`).
    private func runPicked(_ fx: [TC.Effect]) async {
        for e in fx {
            guard case .startRide(let key, _, let flag) = e, let v = gateSeen[key], let trip, trip.phase == .idle else { continue }
            let why: String? = await startOn(v, couldBe: [], watched: watchedWay, fixes: trip.recentFixes, how: ItinStart.pickedHow, allowLongWayRefusal: flag) // TC: effect S2a
            TravelHost.shared.send(.startResult(TC.StartResultIn(t: Date().timeIntervalSince1970, key: key, refused: why)))
            if let why { FieldLog.shared.add(.match, "wait · \(TripManager.logLabel(v)) · not started: \(why)") }
        }
    }

    /// The way it watches now (as `checkBoarding` has it), for a pick's start.
    private var watchedWay: DoorTrip? {
        asOf == nil ? (heldPlan ?? best ?? lastWatched) : nil
    }

    /// (travel S7, SPEC 4.13, INV-30, match-5) The trip you planned, for a start by itself (`board`): the one you chose,
    /// else the one it watched before its first look put its guess on screen, else the docked one, else the one it
    /// watches. Nil: none (looking back in time, or nothing on screen).
    private var plannedWay: DoorTrip? {
        guard asOf == nil else { return nil }
        if let c = chosen { return c }
        if let h = heldPlan { return h }
        if let id = dockedTrip, let w = ([lastWatched, best].compactMap { $0 } + others + sameWays).first(where: { $0.first.tripId == id }) {
            return w
        }
        return best ?? lastWatched
    }

    /// A loud "Which one?" (rule 5.3): a heads-up through `tell`, at most once a minute, never the alarm.
    private func tellGateAsk(_ rows: [Vehicle]) {
        let now = Date()
        if let at = gateToldAt, now.timeIntervalSince(at) < TC.Start.loudEvery { return }
        gateToldAt = now
        let names: [String] = rows.map { BoardAsk.name(line: $0.isTrain ? Transit.trainLabel($0.line) : $0.line, isTrain: $0.isTrain) }
        tell(BoardAsk.pickTitle, StartLook.askWords(names), kind: "info", sound: true)
    }

    /// The matcher's best (4 at most) as `WaitStart` judges them: by their own GPS or their times, how long that GPS has
    /// been with you, the ride it watches or its line, and (for those about as good as the best) whether they take you on.
    private func candidates(_ ranked: [Match], planned: Ride?, close: Double, now: Date) async -> [WaitStart.Candidate] {
        guard let trip, let top = ranked.first else { return [] }
        var out: [WaitStart.Candidate] = []
        for m in ranked.prefix(4) {
            let v: Vehicle = m.vehicle
            var c = WaitStart.Candidate(id: v.tripId, label: TripManager.logLabel(v), line: v.line, cost: m.cost)
            c.gpsAge = m.gpsAge                 // (travel S2a, match-15) its own judgement's, never the last shared look's
            c.gpsFor = trip.gpsWithYou(v.tripId, now: now)
            if let p = planned {
                c.planned = p.tripId == v.tripId
                c.plannedLine = p.isTrain == v.isTrain && WaitStart.sameLine(p.line, v.line)
                c.otherKind = p.isTrain != v.isTrain          // (0.54.29) only by its own fresh GPS (`WaitStart.mayStart`)
            }
            if m.cost <= top.cost + close {
                let r = await takesYouOn(v.tripId)
                c.reaches = r?.goes
                c.toward = r?.toward
            }
            out.append(c)
        }
        return out
    }

    /// The trip takes you on from here (`WaitStart.reaches`): to the stop the watched ride gets you to, where a later
    /// ride of a way on screen leaves, or the destination. Kept 2 minutes per trip; nil: its stops couldn't be had.
    private func takesYouOn(_ tripId: String) async -> (goes: Bool, toward: Bool)? {
        if let k = reachKnown[tripId], Date().timeIntervalSince(k.at) < 120 { return (k.goes, k.toward) }
        let stops: [TripStop] = await Transit.$urgent.withValue(true) { await Transit.tripStops(tripId) }
        guard !stops.isEmpty else { return nil }
        let list: [WaitStart.Stop] = stops.map { WaitStart.Stop(name: $0.name, point: GeoPoint($0.coordinate), time: $0.arrival) }
        let here: GeoPoint? = trip?.lastFix.map { GeoPoint($0.coordinate) }
        let goes: Bool = WaitStart.reaches(list, here: here, targets: reachTargets(), now: Date())
        // (0.42.21) or heads your way, nearer the destination (`VehicleSpeed.heading`)
        let toward: Bool = here.map { VehicleSpeed.heading(list, here: $0, goal: GeoPoint(dest.coordinate), now: Date()) } ?? false
        reachKnown[tripId] = (goes: goes, toward: toward, at: Date())
        return (goes, toward)
    }

    /// (0.43.2) Whether you move along the planned bus's stops from its stop at about its time (`BoardStart.onRoute`).
    /// Its stops are kept 2 minutes. Nil: its stops couldn't be had.
    private func onItsRoute(_ p: Ride, fixes: [Fix], now: Date) async -> BoardStart.Route? {
        let stops: [TripStop]
        if let k = routeStops[p.tripId], now.timeIntervalSince(k.at) < 120 { stops = k.stops } else {
            stops = await Transit.$urgent.withValue(true) { await Transit.tripStops(p.tripId) }
            if !stops.isEmpty { routeStops[p.tripId] = (stops, Date()) }
        }
        guard !stops.isEmpty else { return nil }
        let points: [GeoPoint] = stops.map { GeoPoint($0.coordinate) }
        let from: GeoPoint? = {
            if let a = p.fromLat, let o = p.fromLon { return GeoPoint(lat: a, lon: o) }
            return stops.first { $0.name == p.fromStop }.map { GeoPoint($0.coordinate) }
        }()
        guard let f = from else { return nil }
        return BoardStart.onRoute(stops: points, from: f, departure: p.scheduledDeparture, started: WaitStart.startedMoving(fixes, now: now),
                                  fixes: fixes, now: now)
    }

    /// Where a ride may take you on to: the destination, and of each way on screen (or the one it watched) the stop its
    /// first ride gets you to and where each later ride leaves.
    private func reachTargets() -> [GeoPoint] {
        var out: [GeoPoint] = [GeoPoint(dest.coordinate)]
        let ways: [DoorTrip] = [best ?? lastWatched].compactMap { $0 } + others
        for t in ways {
            // (0.42.21) where its first ride leaves too: a train to the station you'd walk to (Den Bosch to Boxtel)
            if let a = t.first.fromLat, let o = t.first.fromLon { out.append(GeoPoint(lat: a, lon: o)) }
            if let a = t.first.toLat, let o = t.first.toLon { out.append(GeoPoint(lat: a, lon: o)) }
            for r in t.rides.dropFirst() {
                if let a = r.fromLat, let o = r.fromLon { out.append(GeoPoint(lat: a, lon: o)) }
            }
        }
        return out
    }

    /// Start the trip on `v` (0.42.4): the way on screen that rides it (the one it watches, or another it found), else the
    /// ways on from it, planned now from its next stop (an earlier bus: maybe an earlier train). The leg starts where you
    /// got on (`boardedFrom`). Nil: started; else why not.
    /// (travel S2a) Run only for the start gate's `startRide` (`runGate`, `runPicked`): "a long way round" is refused
    /// only with its `allowLongWayRefusal` (the watched ride still to come and the start not on E3, SPEC 4.6 rule 6).
    private func startOn(_ v: Vehicle, couldBe: [Vehicle], watched: DoorTrip?, fixes: [Fix], how: String = "Go board",
                         allowLongWayRefusal: Bool, repoint: Bool = true) async -> String? {
        starting += 1                                   // (power P2 review) a start on its way: the look stays (`LookEnd`)
        defer { starting -= 1 }
        guard let trip, let loc = trip.lastFix else { return "no fix" }
        // (0.54.29) not again on the one you just ended a ride on (`WaitStart.ended`)
        if WaitStart.ended(trip.endedRides, now: Date()).contains(v.tripId) { return "you just ended a ride on it" }
        let d = dest
        let live: Bool = asOf == nil
        let onScreen: [DoorTrip] = live ? [best].compactMap { $0 } + others : []
        // (0.43.2) or the way it watched, when that rides it (the screen's best can be gone a moment: a refresh)
        var way: DoorTrip? = BoardStart.way(v.tripId, onScreen: onScreen, watched: live ? watched : nil) { $0.first.tripId }
        var alternatives: [DoorTrip] = onScreen
        // (0.54.3, Android 0.21.3 `WayOn`) a planned leg's own line going its way: on it at once, off where its trip comes
        // nearest the planned stop; else the planner from here; else any planned stop, or where you're going
        let planned: [DoorTrip] = live ? ([watched].compactMap { $0 } + onScreen) : []
        if way == nil {
            way = await wayOnIt(v, ways: planned, here: GeoPoint(loc.coordinate), sameLineOnly: true)
            guard watching, dest == d, trip.phase == .idle else { return "stopped watching" }
        }
        if way == nil {
            let history: @MainActor @Sendable () -> [Fix] = { trip.recentFixes }
            let ob = await Transit.$urgent.withValue(true, operation: {
                await LiveStore.onBoardTrips(loc, to: d, tripId: v.tripId, reuse: true, history: history)
            })
            guard watching, dest == d, trip.phase == .idle else { return "stopped watching" }
            if let ob, let first = ob.1.first {
                // another line a long way round is probably not one you're on (a car or bike next to it)
                if allowLongWayRefusal, let w = watched, !WaitStart.sameLine(w.first.line, v.line), first.end > w.end.addingTimeInterval(30 * 60) {
                    return "a long way round"
                }
                way = first
                alternatives = ob.1
            }
        }
        if way == nil {
            way = await wayOnIt(v, ways: planned, here: GeoPoint(loc.coordinate), sameLineOnly: false)
            guard watching, dest == d, trip.phase == .idle else { return "stopped watching" }
            if way == nil { return "no way on from it" }
        }
        guard let t = way else { return "no way" }
        let boarded: DoorTrip = repoint ? await boardedFrom(t, vehicle: v, fixes: fixes) : t
        guard watching, dest == d, trip.phase == .idle else { return "stopped watching" }
        return board(boarded, v, alternatives: alternatives, couldBe: couldBe, how: how) ? nil : "its stop is where you are"
    }

    /// (0.54.3, Android 0.21.3) The way on `v` from the planned ways themselves (`WayOn.pick`): its own ride from the stop
    /// of its trip nearest you to the stop nearest the planned exit (or where you're going), then the planned legs after
    /// it when it gets you to their stop. `sameLineOnly`: only as a planned leg's own line. Nil: not that (logged).
    private func wayOnIt(_ v: Vehicle, ways: [DoorTrip], here: GeoPoint, sameLineOnly: Bool) async -> DoorTrip? {
        let got: [BoardAt.Stop]? = await Transit.$urgent.withValue(true) { await Transit.boardStops(v.tripId, maxAge: 60) }
        guard let stops = got, stops.count >= 2 else { return nil }
        let calls: [RideStops.Call] = stops.map { RideStops.Call(name: $0.name, point: $0.point, arrival: ($0.arrival ?? $0.departure)?.timeIntervalSince1970) }
        let legs: [[WayOn.Leg]] = ways.map { w in
            w.rides.map { r in
                var to: GeoPoint? = nil
                if let a = r.toLat, let o = r.toLon { to = GeoPoint(lat: a, lon: o) }
                return WayOn.Leg(line: r.line, isTrain: r.isTrain, to: to)
            }
        }
        let goal = GeoPoint(dest.coordinate)
        let speed: Double = HabitStore.pedestrianSpeed() ?? WalkFirst.plannerSpeed
        let what: String = TripManager.logLabel(v)
        guard let p = WayOn.pick(ways: legs, line: v.line, isTrain: v.isTrain, calls: calls, here: here, dest: goal, speed: speed) else {
            if !sameLineOnly { FieldLog.shared.add(.match, "wait · \(what) · way on: none, it doesn't get you nearer \(dest.short)") }
            return nil
        }
        if sameLineOnly && p.kind != .sameLine { return nil }
        let way: DoorTrip? = p.way >= 0 && p.way < ways.count ? ways[p.way] : nil
        let leg: Ride? = way.flatMap { p.leg >= 0 && p.leg < $0.rides.count ? $0.rides[p.leg] : nil }
        let s0: BoardAt.Stop = stops[p.from]
        let s1: BoardAt.Stop = stops[p.exit]
        let now = Date()
        let dep: Date = s0.departure ?? s0.arrival ?? now
        let arr: Date = s1.arrival ?? s1.departure ?? dep
        let name: String = leg.map { WaitStart.sameLine($0.line, v.line) ? $0.name : v.line } ?? v.line
        let ride = Ride(tripId: v.tripId, line: v.line, name: name, isTrain: v.isTrain, departure: dep,
                        scheduledDeparture: s0.scheduledDeparture ?? dep, arrival: arr, scheduledArrival: arr,
                        fromStop: s0.name, fromId: "onboard", toStop: s1.name, platform: nil, live: true, cancelled: false,
                        walkBefore: 0, fromLat: s0.point.lat, fromLon: s0.point.lon, toLat: s1.point.lat, toLon: s1.point.lon)
        let rest: [Ride] = p.keepsRest ? (way.map { Array($0.rides.dropFirst(p.leg + 1)) } ?? []) : []
        let walkEnd: Date = arr.addingTimeInterval(Double(RideStops.walkMinutes(s1.point, goal, speed: speed)) * 60)
        let end: Date = rest.isEmpty ? walkEnd : (way?.end ?? walkEnd)
        let more: String = rest.isEmpty ? "" : " · then \(rest.count) more"
        FieldLog.shared.add(.match, "wait · \(what) · way on: " + WayOn.logWords(p, plannedLine: leg?.line, exitName: s1.name) + more)
        return DoorTrip(rides: [ride] + rest, start: min(dep, now), end: end)
    }

    /// The way `t` on `v`, got on where you got on (0.42.4, `WaitStart.repoint`): its first ride from the stop of its
    /// trip nearest to where you started moving at bus speed, at its time there, when that's another stop than the way
    /// had (one before the planned stop, or "On board" where it found you). Else `t` as it is.
    private func boardedFrom(_ t: DoorTrip, vehicle v: Vehicle, fixes: [Fix]) async -> DoorTrip {
        guard let here = fixes.last?.p, let start = WaitStart.startedMoving(fixes, now: Date()) else { return t }
        let stops: [TripStop] = await Transit.$urgent.withValue(true) { await Transit.tripStops(v.tripId) }
        let list: [WaitStart.Stop] = stops.map { WaitStart.Stop(name: $0.name, point: GeoPoint($0.coordinate), time: $0.arrival) }
        let r: Ride = t.first
        var had: GeoPoint?
        if let a = r.fromLat, let o = r.fromLon { had = GeoPoint(lat: a, lon: o) }
        guard let i = WaitStart.repoint(list, startedAt: start, here: here, planned: had) else { return t }
        let s: TripStop = stops[i]
        let at: Date = s.arrival ?? r.departure
        let late: TimeInterval = r.departure.timeIntervalSince(r.scheduledDeparture)
        let stop = BoardAt.Stop(id: "onboard", name: s.name, point: GeoPoint(s.coordinate), departure: at,
                                scheduledDeparture: at.addingTimeInterval(-late))
        let f: Ride = r.boarding(at: stop, walk: 0)
        let off: Int = had.map { Int((Geo.metres($0, GeoPoint(s.coordinate)) / 10).rounded()) * 10 } ?? 0
        FieldLog.shared.add(.match, "wait · \(TripManager.logLabel(v)) · got on at its stop \(i + 1) of \(stops.count), \(off) m from where the way had it")
        return DoorTrip(rides: [f] + Array(t.rides.dropFirst()), start: t.start, end: t.end)
    }

    /// Sure you're on one that doesn't take you on (0.42.4): say so (the 0.39.1 wrong-bus alert), not silence. Once for
    /// that one while it watches (`WaitStart.State.told`).
    private func tellWrongBus(_ v: Vehicle, planned: Ride?) async {
        let lt: LiveTrip? = await Transit.$urgent.withValue(true) { await Transit.liveTrip(v.tripId) }
        let to: String = lt.map { Fmt.place($0.headsign) } ?? ""
        let mine: String = planned?.line ?? ""
        let toWords: String = to.isEmpty ? "" : " to \(to)"
        let title: String = mine.isEmpty ? "You’re on the \(v.line)\(toWords)" : WrongBus.title(line: v.line, to: to, planned: mine)
        let body: String = "It doesn’t go to \(dest.short). \(WrongBus.noFix)."
        FieldLog.shared.add(.match, "wait · " + WrongBus.logLine(label: TripManager.logLabel(v), to: to, planned: mine, fix: WrongBus.noFix))
        guard watching, trip?.phase == .idle else { return }
        tell(title, body, kind: "info")
    }

    /// (0.42.4) Every train of the way it watches (not only a first ride that's a train) is watched for a platform change
    /// or a cancellation while you wait for it (`WatchStore.rideWatches`); again when it watches another way.
    private func watchTrains() {
        guard watching, !demo, trip?.phase == .idle, asOf == nil, let b = best, b.id != trainsWatched else { return }
        trainsWatched = b.id
        WatchStore.shared.setRideWatches(WatchStore.rideWatches(b))
    }

    /// A look's line in the field log (`WaitStart.logDue`).
    private func logLook(_ line: String, key: String, busy: Bool, now: Date) {
        guard WaitStart.logDue(key: key, last: waitLogged, busy: busy, now: now) else { return }
        waitLogged = (key: key, at: now)
        FieldLog.shared.add(.match, line)
    }

    /// On board: the trip starts by itself (the ride screen takes over) and the watching stops.
    /// `alternatives`: the ways it was choosing between, so the ride can still switch if it turns out you're on another one.
    /// `couldBe`: other buses that fit about as well; the ride decides between them once they're clearly apart.
    /// Not when its first stop is where you are already (a bus standing at the bus station you're at): it would ring and
    /// say "You're at …" at once. False then.
    @discardableResult private func board(_ t: DoorTrip, _ v: Vehicle, alternatives: [DoorTrip] = [], couldBe: [Vehicle] = [],
                                          how: String = "Go board") -> Bool {
        // (0.43.2) moving now on a leg with more after it: not refused (`BoardStart.refuses`)
        guard let r = RoutePlan.from(t), let trip, !trip.refusesAtItsStop(r, what: "Go board onto", vehicle: v, onTheWay: true) else { return false }
        // (travel S7, match-5) with the trip you planned: the itinerary keeps that as what you meant, not the one it found
        trip.start(r, vehicle: v, auto: true, alternatives: alternatives, couldBe: couldBe, how: how, dest: dest,
                   yours: plannedWay.flatMap(RoutePlan.from))
        closeOnStart()                                  // (power P2: the trip engine closed it already, `closeOnStart`)
        let c = UNMutableNotificationContent()
        c.title = "You’re on the \(v.title)"
        let first = r.legs(trip.direction).first?.to.short ?? "your stop"
        // (a leg that started inside its wake distance has no alarm: it tells you at the stop)
        c.body = "Your trip to \(r.station.short) started by itself. "
            + (trip.phase == .awake ? "It tells you when you’re at \(first)." : "It rings before \(first).")
        // (0.42.25) one identifier: a new one replaces the one before, and it goes after 2 minutes while the Live Activity
        // shows the ride (`NoticeExpiry`); kept in the bell's list meanwhile
        NoticeLog.shared.add(key: NoticeExpiry.goBoardId, title: c.title, body: c.body, kind: "info")
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: NoticeExpiry.goBoardId, content: c, trigger: nil)) { _ in }
        return true
    }

    /// "I'm on it" on `t`, the card you tapped (not whatever the screen shows by the time the tap comes in): start the
    /// trip by hand. Without one it knows you're on, it still looks for which one, and the one this card rides holds
    /// against another it sees on its road (an Intercity to Den Bosch on the track the one to Breda shares). While it
    /// had another one in mind (the one it saw you with), you said it's this one: the ride takes it as picked, as
    /// "I'm on this one" in the list.
    /// (0.54.3 `FarStart`) `seen`: a bus or train it knows you're with (its bus near you, standing with it at its stop);
    /// `sure`: "Start anyway" said. Else, with none it knows you're on and its stop more than a km away, it asks first
    /// (`farAsk`).
    /// (travel S2b, SPEC 4.6 rule 8, dock-12) Every start by hand goes through the start gate (`.user` with the row:
    /// `TC.Start.byHand`): it starts only on the gate's `startRide` for this trip's first ride; the gate's ask is
    /// "Start anyway?" (`farAsk`). A ride you're on already (`onBoard`) is near.
    func startByHand(_ t: DoorTrip, seen: Bool = false, sure: Bool = false) {
        if demo, let a = t.first.fromLat, let o = t.first.fromLon {
            trip?.startDemo(from: .init(latitude: a, longitude: o), line: t.first.line)
            close()
            return
        }
        guard let r = RoutePlan.from(t), let trip else { return }
        let m: Double? = farMetres(t)
        let f0: Ride = t.first
        let hand = TC.UserIn.Hand(key: f0.tripId, line: f0.line, kind: f0.isTrain ? .train : .bus, near: seen || onBoard != nil,
                                  metresToStop: m, sure: sure)
        let fx: [TC.Effect] = TravelHost.shared.send(.user(TC.UserIn(t: Date().timeIntervalSince1970, hand: hand)))
        guard StartLook.starts(fx, f0.tripId) else {
            if StartLook.ask(fx) != nil {
                FieldLog.shared.add(.ride, "start · asked first · no vehicle · its stop \(FieldFormat.metres(m)) from you")
                farAsk = t
            }
            return
        }
        let rest = others.filter { $0.id != t.id } + (best.map { $0.id == t.id ? [] : [$0] } ?? [])
        if let v = onBoard, t.first.tripId == v.tripId {
            trip.start(r, vehicle: v, alternatives: [t] + rest, how: "Go hand", dest: dest)
        } else if onBoard != nil {
            let f = t.first
            trip.start(r, vehicle: Vehicle(tripId: f.tripId, line: f.line, isTrain: f.isTrain), alternatives: [t] + rest, picked: true,
                       how: "Go hand, picked", dest: dest)
        } else {
            trip.start(r, onIt: true, how: "Go hand", dest: dest)
        }
        closeOnStart()
    }

    /// (0.54.3) "I'm on it" far from the stop with no vehicle: the trip it asks "Start anyway" for.
    @Published var farAsk: DoorTrip?

    /// You from `t`'s first stop now (nil: not known).
    func farMetres(_ t: DoorTrip) -> Double? {
        guard let a = t.first.fromLat, let o = t.first.fromLon, let h = trip?.lastFix ?? here else { return nil }
        return h.distance(from: CLLocation(latitude: a, longitude: o))
    }

    // MARK: the demo

    /// The screen with pretend buses from the stop nearest to you: what to take, the walk, the bus coming on the map, the
    /// notifications (time to go, late, something faster), then it "sees" you get on and the pretend ride starts.
    func startDemo(near loc: CLLocation?) {
        close()
        demo = true
        isOpen = true
        dest = RoleSnapshot.corridor != nil ? .breda : .school     // (off the corridor: your school, 0.24)
        asOf = nil
        best = nil; others = []; sameWays = []; error = nil; updated = nil; notes = []; arrived = false; seen = nil; onBoard = nil; movingUnknown = false; slow = false
        here = loc ?? trip?.lastFix
        watching = true
        demoTask = Task { [weak self] in await self?.runDemo() }
    }

    private func runDemo() async {
        let c = here?.coordinate ?? trip?.here ?? Place.home.coordinate
        var name = "Your nearest stop"
        var s = CLLocationCoordinate2D(latitude: c.latitude + 0.0016, longitude: c.longitude + 0.0022)
        if let n = await Transit.nearStops(c).first(where: { !$0.rail }) { name = n.name; s = .init(latitude: n.lat, longitude: n.lon) }
        guard demo, isOpen else { return }
        let metres = CLLocation(latitude: c.latitude, longitude: c.longitude).distance(from: CLLocation(latitude: s.latitude, longitude: s.longitude))
        let walk = max(1, Int((metres / 80).rounded()))
        let t0 = Date()
        // the corridor's Den Bosch and Breda; off it a made-up station a few km on and your school (0.24)
        let corridor = RoleSnapshot.corridor != nil, dn = RoleWords.current.demoNames
        let ht = corridor ? Place.denBosch.coordinate : CLLocationCoordinate2D(latitude: c.latitude + 0.012, longitude: c.longitude + 0.038)
        let bd = corridor ? Place.breda.coordinate : Place.school.coordinate
        func bus(_ id: String, _ line: String, _ dep: TimeInterval, planned: TimeInterval? = nil, ride: TimeInterval = 20 * 60) -> Ride {
            let d = t0.addingTimeInterval(dep), p = t0.addingTimeInterval(planned ?? dep)
            return Ride(tripId: id, line: line, name: line, isTrain: false, departure: d, scheduledDeparture: p,
                        arrival: d.addingTimeInterval(ride), scheduledArrival: p.addingTimeInterval(ride), fromStop: name, fromId: "demo-stop",
                        toStop: dn.busTo, platform: nil, live: true, cancelled: false, walkBefore: walk,
                        headsign: dn.busHeadsign, fromLat: s.latitude, fromLon: s.longitude, toLat: ht.latitude, toLon: ht.longitude)
        }
        func intercity(_ dep: TimeInterval) -> Ride {
            let d = t0.addingTimeInterval(dep)
            return Ride(tripId: "demo-ic-\(Int(dep))", line: "IC", name: "Intercity", isTrain: true, departure: d, scheduledDeparture: d,
                        arrival: d.addingTimeInterval(30 * 60), scheduledArrival: d.addingTimeInterval(30 * 60), fromStop: dn.trainFrom,
                        fromId: "demo-ht", toStop: dn.trainTo, platform: "3", live: true, cancelled: false, walkBefore: 0,
                        headsign: dn.trainHeadsign, fromLat: ht.latitude, fromLon: ht.longitude, toLat: bd.latitude, toLon: bd.longitude)
        }
        func door(_ b: Ride, _ t: Ride) -> DoorTrip { DoorTrip(rides: [b, t], start: b.departure.addingTimeInterval(Double(-walk * 60)), end: t.arrival) }
        func show(_ b: Ride) { Demo.buses[b.tripId] = Demo.Bus(line: b.line, stopName: name, stop: s, departure: b.departure, planned: b.scheduledDeparture) }
        func at(_ t: TimeInterval) async -> Bool {
            let left = t0.addingTimeInterval(t).timeIntervalSinceNow
            if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
            return !Task.isCancelled && demo && isOpen
        }
        let stop = Fmt.place(name)
        // the 306 in two and a half minutes, then the Intercity from Den Bosch
        let b306 = bus("demo-306", "306", 150), ic2 = intercity(150 + 28 * 60)
        let later = [door(bus("demo-306-later", "306", 150 + 15 * 60), intercity(150 + 43 * 60)),
                     door(bus("demo-305", "305", 150 + 26 * 60, ride: 24 * 60), intercity(150 + 58 * 60))]
        show(b306)
        best = door(b306, ic2); others = later; updated = Date()
        guard await at(10) else { return }
        tell("Time to go", "\(walk) min walk to \(stop) · bus 306 leaves \(Fmt.hhmm(b306.departure))", kind: "go")
        // it runs late (still your fastest)
        guard await at(25) else { return }
        let late = bus("demo-306", "306", 150 + 180, planned: 150)
        show(late)
        best = door(late, ic2); updated = Date()
        tell("Bus 306 is 3 min late", "Leaves \(Fmt.hhmm(late.departure)) instead of \(Fmt.hhmm(late.scheduledDeparture)) · still your fastest, \(dn.trainTo) \(Fmt.hhmm(ic2.arrival))", kind: "late")
        // then something faster: it switches by itself
        guard await at(42) else { return }
        let b300 = bus("demo-300", "300", 105, ride: 16 * 60), ic1 = intercity(105 + 22 * 60)
        show(b300)
        let fast = door(b300, ic1)
        best = fast; others = [door(late, ic2)] + later; updated = Date()
        tell("Faster: Bus 300 at \(Fmt.hhmm(b300.departure))", "\(dn.trainTo) \(Fmt.hhmm(fast.end)), \(Fmt.mins(ic2.arrival.timeIntervalSince(fast.end))) min sooner · leave by \(Fmt.hhmm(fast.start)) · from \(stop)", kind: "faster")
        // the bus is at your stop: it sees you get on, and the ride starts
        guard await at(106) else { return }
        seen = Vehicle(tripId: "demo-300", line: "300", isTrain: false)
        guard await at(113) else { return }
        trip?.startDemo(from: s, line: "300")
        close()
        let n = UNMutableNotificationContent()
        n.title = "You’re on the bus 300"
        n.body = "Your trip started by itself (demo)."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "goboard-demo", content: n, trigger: nil)) { _ in }
    }

    // MARK: telling you

    private func tell(_ title: String, _ body: String, kind: String = "info", sound: Bool = true) {
        notes.insert(Note(at: Date(), text: "\(title) · \(body)"), at: 0)
        if notes.count > 5 { notes.removeLast(notes.count - 5) }
        clearPosted()                                     // only the newest stays on your lock screen
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body
        c.threadIdentifier = "go"
        c.userInfo = ["kind": kind]
        if sound { c.sound = .default; c.interruptionLevel = .timeSensitive }
        let id = "go-\(Int(Date().timeIntervalSince1970))-\(notes.count)"
        posted.append(id)
        NoticeLog.shared.add(key: id, title: title, body: body, kind: kind)       // kept, even when a newer one replaces it
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil)) { _ in }
    }

    /// (travel S6b, SPEC 4.12) One of the dock's notices (Time to go, has left, cancelled, too late, late, early, on time
    /// again, the arrival moved, …): the core decides when and says it once per id (its `told` set, kept in the Memo, so
    /// never twice after a relaunch); this only posts it, the way every Go notice is posted. The quiet kinds come without
    /// a sound, as before. Not in the demo.
    func notice(_ e: TC.Effect) {
        guard !demo, case .notice(_, let kind, let title, let body) = e else { return }
        tell(title, body, kind: Self.noticeKind(kind), sound: !TC.DockRules.quietKinds.contains(kind))
    }

    /// The Go notices' own kinds for the core's (the chosen page shows "go" and "ok" ones apart, `ChosenTrip`).
    nonisolated static func noticeKind(_ k: String) -> String {
        switch k {
        case "timeToGo": return "go"
        case "onTimeAgain": return "ok"
        case "cancelled": return "cancelled"
        default: return "late"
        }
    }

    /// (travel S6b review) The dock machine has `t` docked with its leave clock (an S6b look): its own notices tell what
    /// happens to it (has left, held at the stop while a bus with no live time may only be late), not this store's.
    static func coreOwns(_ t: DoorTrip) -> Bool {
        guard let d = TravelHost.shared.frame.dock else { return false }
        return d.tripKey == t.key && d.leaveAt != nil
    }

    /// (travel S6b) The core told one of the dock's notices `kinds` ("left", "tooLate", "cancelled") for the ride `r`
    /// (its `told` set on the frame, kept over a relaunch): the switch's own words would say it twice.
    static func coreTold(_ kinds: [String], _ r: Ride) -> Bool {
        let told: [String] = TravelHost.shared.frame.dock?.told ?? []
        return kinds.contains { told.contains("dock." + $0 + "|" + r.key) }
    }

    /// A note on the screen only (no notification).
    private func remark(_ text: String) {
        notes.insert(Note(at: Date(), text: text), at: 0)
        if notes.count > 5 { notes.removeLast(notes.count - 5) }
    }

    /// Your choice is gone: back to the fastest, as without one, with a short note on the screen. (What it switches to
    /// is told as it always is.)
    private func dropChosen(_ why: ChosenRide.Gone) {
        guard chosen != nil else { return }
        dockWhy = "chosen " + why.rawValue      // (travel S5) the switch that follows, as the core logs it
        chosen = nil; chosenByHand = false
        remark(ChosenRide.goneNote(why))
    }

    // MARK: the docked trip by its key (travel S5, SPEC 4.11)

    /// The core's docked TripKey follows the trip this store watches (the ride you chose, else its pick), with one
    /// record per change: the handoff that caused it (`dockVerb`: Take, By train, a choice, Take next, Watch again), else
    /// a switch by this store's own rule (`dockWhy`); closed, the docked trip is cleared. While it waits for a first
    /// answer (nothing to watch yet) the key stays. The core logs each as one `ride plan ·` line (INV-24). `closing`:
    /// the screen just closed (only then is the core's docked trip let go).
    private func syncDock(closing: Bool = false) {
        guard !demo else { return }
        let now = Date()
        let t: Double = now.timeIntervalSince1970, tz: Int = TravelHost.tz(now)
        let held: String? = TravelHost.shared.frame.dock?.tripKey
        guard isOpen else {
            guard closing, held != nil else { return }
            TravelHost.shared.send(.user(TC.UserIn(t: t, clear: dockWhy, tz: tz)))
            dockWhy = "dock follows"
            return
        }
        guard watching, let w = chosen ?? best else { return }
        guard w.key != held else { return }
        let tr: TC.DoorTripIn = w.tripIn
        var u = TC.UserIn(t: t, tz: tz)
        switch dockVerb {
        case .take: u.take = tr
        case .byTrain: u.byTrain = tr
        case .choose: u.choose = tr
        case .takeNext: u.takeNext = tr
        case .watchAgain: u.watchAgain = tr
        case .switchTo: u.switchTo = TC.UserIn.Switch(to: tr, why: dockWhy)
        }
        dockVerb = .switchTo; dockWhy = "dock follows"
        TravelHost.shared.send(.user(u))
        sendLook(now: now)          // (travel S6a) the dock machine looks at the new key at once (no gone before it has)
    }

    /// (travel S5, SPEC 3.4) One live answer to the core: its trips and its pick. A handoff not used by this answer is
    /// over (a later change of the docked trip is this store's own switch).
    private func sendDock(_ found: [DoorTrip], now: Date) {
        guard !demo, isOpen, watching else { return }
        dockVerb = .switchTo
        let best: Int? = self.best.flatMap { b in found.firstIndex { $0.key == b.key } }
        TravelHost.shared.send(.dock(TC.DockIn(t: now.timeIntervalSince1970, tz: TravelHost.tz(now), trips: found.map(\.tripIn),
                                               best: best, source: "dock", look: lookIn(now: now))))
    }

    /// (travel S6a, SPEC 4.12) The dock machine's look at the docked trip, from the loops that run anyway (SPEC 3.5: no
    /// new timer, nothing fetched): a look only, never an answer (the core keeps the last answer's best and want).
    private func sendLook(now: Date) {
        guard let l = lookIn(now: now) else { return }
        TravelHost.shared.send(.dock(TC.DockIn(t: now.timeIntervalSince1970, tz: TravelHost.tz(now), source: "dock", answer: false,
                                               look: l)))
    }

    /// (travel S6a, SPEC 4.12) The trip the core has docked (the ride you chose, else this store's pick, as `syncDock`
    /// hands it over) as the dock machine looks at it: your fixes against its first stop (`Reach.best` picks), moving
    /// toward it, speed alone, the buses and trains around you, its first ride's departure at its stop with its source
    /// and age (dock-6: a fed OVapi time ages from the feed's own time, a Transitous one from the answer's; a saved
    /// answer's is the timetable's), your walk, the location permission, whether the watch runs, whether a walk can be
    /// shown and the trip Take next docks; (travel S6b) the planner's walk, the stop and the ride's words for the core's
    /// leave clock (never a leave time of its own, INV-27). Nil while the core holds another trip. The watch's anchor
    /// (`GoWatch`, the departure it watched first) is not touched by it.
    private func lookIn(now: Date) -> TC.DockLookIn? {
        guard !demo, isOpen, let w = chosen ?? best, TravelHost.shared.frame.dock?.tripKey == w.key else { return nil }
        let f: Ride = w.first
        let answered: Date? = asOf == nil ? updated : nil
        let fed: Bool = fedIds.contains(f.tripId)
        let at: Date? = f.live ? (fed ? fedAt[f.tripId] ?? answered : answered) : nil
        let dep: TC.TimeIn = TripManager.changeTime(f.tripId, stop: f.fromId, at: f.departure.timeIntervalSince1970,
                                                    sched: f.scheduledDeparture.timeIntervalSince1970, kind: .dep,
                                                    source: fed ? .ovapi : .transitous, asOf: at)
        var look = TC.DockLookIn(times: [dep], cancelled: f.cancelled, walk: TripManager.walkIn())
        if f.fromId != "onboard", let a = f.fromLat, let o = f.fromLon {
            let stop = CLLocation(latitude: a, longitude: o)
            var seen = Set<Date>()
            look.fixes = [here, trip?.lastFix].compactMap { $0 }.compactMap { l in
                guard l.horizontalAccuracy >= 0, seen.insert(l.timestamp).inserted else { return nil }
                return TC.DockLookIn.Fix(metres: l.distance(from: stop), acc: l.horizontalAccuracy,
                                         age: max(0, now.timeIntervalSince(l.timestamp)))
            }
            // (S6a fix) standing still gives no new fix through the GPS's distance filter: the newest fix the GPS gave
            // is where you are now, its accuracy wider by the filter (`DockLook.held`), so the machine's best fix does
            // not age out at the stop (at-stop kept, a late bus with no live time "may be late", not gone)
            if let g = trip?.lastFix, g.horizontalAccuracy >= 0, g.timestamp >= (here?.timestamp ?? .distantPast),
               let h = DockLook.held(metres: g.distance(from: stop), acc: g.horizontalAccuracy,
                                     age: now.timeIntervalSince(g.timestamp), filter: trip?.gpsFilter(since: g.timestamp)) {
                look.fixes.append(h)
            }
            if let m = look.fixes.min(by: { $0.age < $1.age })?.metres {
                // in steps of `towardMetres`: the last step's way, for `towardFor` seconds (standing still is not toward)
                if let last = liveLast, last.key == w.key {
                    if m < last.metres - Self.towardMetres {
                        look.movingToward = true; liveLast = (w.key, m, now, true)
                    } else if m > last.metres + Self.towardMetres {
                        liveLast = (w.key, m, now, false)
                    } else {
                        look.movingToward = last.toward && now.timeIntervalSince(last.at) <= Self.towardFor
                    }
                } else {
                    liveLast = (w.key, m, now, false)
                }
            }
        }
        look.fast = movingUnknown
        look.standing = standing != nil
        look.moving = DockNearby.shared.freshMoving(now: now)
        look.near = DockNearby.shared.freshVehicles(now: now).map {
            TC.DockLookIn.Near(trip: $0.tripId, line: $0.line, train: $0.isTrain, headsign: $0.headsign, metres: $0.metres)
        }
        look.permission = trip?.locationDenied == true ? "denied" : trip?.always == true ? "always" : "inUse"
        look.watching = watching && !arrived
        // (travel S6b, SPEC 4.7) the one leave clock's inputs: the planner's walk to the first stop (whole minutes), the
        // stop's name and the ride's words for the notices. (S6b review) Not for a trip from on board (you are on its
        // first ride already: no walk, no leave clock and no late notices for it), as Android's DockFeed
        look.walkBefore = f.fromId != "onboard" ? f.walkBefore : nil
        look.stop = Fmt.place(f.fromStop)
        look.what = Self.what(f)
        look.canWalk = standing == nil && f.walkBefore > 0 && f.fromId != "onboard" && f.fromLat != nil && f.fromLon != nil
        // Take next: the trip this store follows now when it leaves later than the docked one, else the next later one
        let later: [DoorTrip] = ([best].compactMap { $0 } + others).filter { $0.key != w.key && $0.first.departure > f.departure }
        look.next = later.first?.tripIn
        return look
    }

    /// (travel S6a) Closer to the docked trip's stop by this much since the last look: moving toward it (`Reach`).
    nonisolated static let towardMetres: Double = 15
    nonisolated static let towardFor: TimeInterval = 90

    /// (travel S5, SPEC 4.11) The core wants the docked trip's own trip answer (a via trip `tripsFrom` never asks): its
    /// first ride's stops, through the trip cache and the planner's limiter (`Transit.boardStops`), bring its live time
    /// at your stop; the docked trip is kept and refreshed by it (never swapped for another). (travel S5 fix) The docked
    /// trip is the ride you chose, else the one it follows (`best`: the home's dock, a chip, no Take), as `syncDock`
    /// hands it to the core; the time is taken whenever it differs, also back to the timetable's when the delay is gone
    /// (`ChosenRide.ownDeparture`; it was only a time later than the timetable's).
    func want(_ w: TC.WantIn) {
        guard w.what == "tripAnswer", isOpen, watching, !demo, let c = chosen ?? best, c.first.key == w.rideKey else { return }
        let id: String = c.first.tripId, key: String = c.key
        Task { [weak self] in
            guard let stops = await Transit.boardStops(id, maxAge: RideTick.tripCache) else { return }
            guard let self, let cur = self.chosen ?? self.best, cur.key == key else { return }
            guard let at = stops.first(where: { $0.id == cur.first.fromId }),
                  let dep = ChosenRide.ownDeparture(shown: cur.first.departure, shownLive: cur.first.live, stopLive: at.live,
                                                    stopDeparture: at.departure) else { return }
            let fresh: DoorTrip = cur.fedFirst(dep)
            if self.chosen?.key == key { self.chosen = fresh }
            if self.best?.key == key { self.best = fresh }
        }
    }

    private func clearPosted() {
        guard !posted.isEmpty else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: posted)
        posted = []
    }

    /// "bus 306", "Sprinter"
    static func what(_ r: Ride) -> String { r.isTrain ? (r.name.isEmpty ? "train" : r.name) : "bus \(r.line)" }
    /// "Bus 306", "Sprinter"
    static func title(_ r: Ride) -> String { r.isTrain ? (r.name.isEmpty ? "Train" : r.name) : "Bus \(r.line)" }
}

// MARK: the map behind it

/// The big map behind the Go screen: you, the walk to your stop (dotted), the stop, and the bus or train on its way to it,
/// moving every second. It keeps all of that in view by itself, in the part of the screen above the cards, so you can just
/// follow it.
struct GoMap: View {
    let ride: Ride?
    let here: CLLocation?
    let top: CGFloat            // the screen's top part that the buttons cover
    let bottom: CGFloat         // where the cards start
    var saved = false           // the ride is from the saved answer: its pin without the time
    /// The Go to card's On the map (0.20.4): each new value stops keeping you in view by itself and shows the stop and
    /// your walk to it.
    var focus = 0
    /// The walk to the stop's length on foot (nil: none, you're there), each time it's found again.
    var onWalk: ((Double?) -> Void)? = nil
    /// 0.24.5: the time its GPS says it can be at your stop at the soonest, while that's clearly later than the ride's
    /// own (`Approach.Steady`; show the later of the two); nil: the ride's own. Each time it changes, with the ride's
    /// trip id.
    var onLater: ((String, Date?) -> Void)? = nil
    @State private var trip: LiveTrip?
    @State private var mine: Int?
    @State private var walk: MKRoute?
    @State private var walkFrom: CLLocation?
    @State private var hereNow: CLLocation?
    @State private var camera: MapCameraPosition = .automatic
    @State private var size: CGSize = .zero
    @State private var tick = 0
    /// The new look (0.20.1): the map moves by hand too. `auto`: it keeps you and your way in view by itself (the
    /// button filled); a pan or zoom by hand makes it free (outline) until the button is tapped again.
    @State private var auto = true
    @State private var lastFit: Date?
    @State private var hold = GPSHold()     // real positions (0.20.2)
    @State private var later = Approach.Steady()    // its GPS's soonest time at your stop (0.24.5)
    @State private var fuser = BusFuser()   // (0.40.1) its GPS and its live times together, gliding
    @State private var tripAt: Date?        // when its live times were fetched
    @Environment(\.scenePhase) private var scenePhase                 // (power P3, 2.8) drawn only while seen
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // (power P3, 2.8, ios-ui-L4) the map is built again every 2 s (it was every second), the bus sliding linearly
        // over each step; Low Power Mode or Reduce Motion: every 3 s, no slide; not in front: not at all (`MapPace`).
        // Display only: its own loop (`run`) fetches and notes as before.
        let active: Bool = scenePhase == .active
        let lowPower: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
        let step: TimeInterval = MapPace.every(active: active, lowPower: lowPower, reduceMotion: reduceMotion)
        let slide: Bool = MapPace.slides(active: active, lowPower: lowPower, reduceMotion: reduceMotion)
        TimelineView(.periodic(from: .now, by: step)) { tl in
            Map(position: $camera, interactionModes: .all) { content(tl.date) }
                .animation(slide ? .linear(duration: step) : nil, value: tl.date)   // (0.40.1) the bus slides from step to step
                .mapStyle(.standard(pointsOfInterest: .excludingAll))
                .onMapCameraChange(frequency: .onEnd) { _ in
                    // a move that isn't its own fit settling is a hand's
                    if auto, MapFollow.handMovedSinceFit(lastFit: lastFit, now: Date()) { auto = false }
                }
                .accessibilityHidden(true)
        }
        .overlay(alignment: .topTrailing) {
                Button {
                    auto.toggle()
                    if auto { fit(Date(), animated: true) } else { lastFit = nil }
                } label: {
                    Image(systemName: auto ? "location.fill" : "location")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(auto ? DS.accentText : DS.secondary)
                        .frame(width: 48, height: 48)
                        .background(DS.surface, in: Circle())
                        .dsFloat()
                }
                .buttonStyle(DSPressStyle())
                .padding(.trailing, DS.edge)
                .padding(.top, max(top + 8, bottom - 70))
                .accessibilityLabel(auto ? "Keeping you and your way in view" : "Show me and my way")
                .accessibilityHint(auto ? "Tap to stop, so you can move the map" : "Tap to keep you and your way in view")
                .accessibilityAddTraits(auto ? .isSelected : [])
        }
        .background { GeometryReader { g in Color.clear.onAppear { size = g.size }.onChange(of: g.size) { _, s in size = s } } }
        .onAppear { hereNow = here }
        .onChange(of: here?.timestamp) { _, _ in hereNow = here }
        // (the new look: only while it keeps you in view by itself, never under a hand moving the map)
        .onChange(of: tick) { _, t in if auto && (t <= 2 || t % 4 == 0) { fit(Date(), animated: t > 2) } }
        .onChange(of: size) { _, _ in if auto { fit(Date(), animated: false) } }
        .onChange(of: camera) { _, c in if auto && c.positionedByUser { auto = false } }
        .onChange(of: focus) { _, _ in
            auto = false
            fit(Date(), animated: true, toStop: true)
            lastFit = nil
        }
        .realPositions((ride.map { RealPositions.key($0.tripId) != nil || $0.isTrain } ?? false) && !rideFeedsSkip,
                       trains: (ride?.isTrain ?? false) && !rideFeedsSkip)
        .task(id: ride?.tripId ?? "") { await run() }
    }

    /// (0.57.0) A German ride (`LiveNeed.skipFeeds`): OVapi's and NS's feeds have nothing of it.
    private var rideFeedsSkip: Bool {
        guard let r = ride else { return false }
        return LiveNeed.skipFeeds(place: nil, trips: [LiveNeed.Trip(tripId: r.tripId, stops: r.liveStops)])
    }

    private var stop: CLLocationCoordinate2D? {
        guard let r = ride, let a = r.fromLat, let o = r.fromLon else { return nil }
        return .init(latitude: a, longitude: o)
    }

    /// A line's colour: its mode's.
    private func lineColor(_ r: Ride) -> Color { DS.mode(train: r.isTrain, line: r.line) }

    @MapContentBuilder private func content(_ now: Date) -> some MapContent {
        UserAnnotation()
        if let walk {
            MapPolyline(walk.polyline).stroke(DS.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round, dash: [0.5, 10]))
        }
        if let t = trip, let m = mine, let r = ride {
            // (0.40.3) where it really is: its own GPS (a little moved on at most), else by its times; its estimate as a
            // faint ghost ahead of it
            let mk = marker(t, mine: m, ride: r, now: now)
            let me: Double = t.metres(ofStop: m)
            // the road it still has to take to you, and on from there (fainter)
            let rest = t.road(from: me, to: t.metres(ofStop: t.stops.count - 1))
            if rest.count > 1 {
                MapPolyline(coordinates: rest)
                    .stroke(lineColor(r).opacity(0.35), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
            if let at = mk.shown.metres, at < me - 5 {
                MapPolyline(coordinates: t.road(from: at, to: me))
                    .stroke(lineColor(r), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            }
            if let g = mk.shown.ghost, !mk.done, g < me + 30 {
                Annotation("", coordinate: t.coordinate(atMetres: g), anchor: .center) { GhostDot(color: lineColor(r)) }
            }
            if let c = mk.shown.coordinate(on: t), mk.shown.drawn, !mk.done, (mk.shown.metres ?? 0) <= me + 30 {
                Annotation("", coordinate: c, anchor: .center) { vehicle(mk.shown, ride: r) }
            }
        }
        if let s = stop, let r = ride {
            Annotation("", coordinate: s, anchor: .bottom) {
                VStack(spacing: 0) {
                    // (0.40.3) your stop, not the vehicle: a person waiting, light, "no live position" when there's none
                    let ink: Color = DS.mode(train: r.isTrain, line: r.line)
                    VStack(spacing: 1) {
                        HStack(spacing: 5) {
                            Image(systemName: "figure.stand").font(.system(size: 11, weight: .bold))
                            Text(saved ? r.line : "\(r.line) · \(Fmt.hhmm(r.departure))").font(DS.footnoteStrong).monospacedDigit()
                        }
                        if let why = liveReason(now) {
                            Text(why).font(DS.footnote).lineLimit(1)
                        }
                    }
                    .foregroundStyle(ink).padding(.horizontal, 8).padding(.vertical, 5)
                    .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.pillRadius))
                    .overlay(RoundedRectangle(cornerRadius: DS.pillRadius).stroke(ink, lineWidth: 2))
                    Image(systemName: "triangle.fill").font(.system(size: 9)).foregroundStyle(DS.mode(train: r.isTrain, line: r.line)).rotationEffect(.degrees(180)).offset(y: -2)
                    Circle().fill(Color.white).frame(width: 14, height: 14).overlay(Circle().stroke(DS.mode(train: r.isTrain, line: r.line), lineWidth: 3.5))
                }
                .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
            }
        }
    }

    /// The vehicle on the map: its line, how its place is known ("GPS 40 s", "by times", fainter), "Waiting · leaves
    /// 17:42" by its own fresh fix at your stop.
    @ViewBuilder private func vehicle(_ shown: BusFuser.Shown, ride r: Ride) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: r.isTrain ? "tram.fill" : "bus.fill").font(.system(size: 12, weight: .bold))
                Text(r.line).font(DS.footnoteStrong)
                if !shown.tag.isEmpty {
                    Text("· \(shown.tag)").font(DS.footnote).monospacedDigit()
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(lineColor(r), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white, lineWidth: 2))
            .shadow(color: .black.opacity(0.45), radius: 4, y: 2)
            .opacity(shown.dim ? 0.6 : 1)
            if let leaves = shown.waiting {
                Text(BusFusion.waitingText(leaves: leaves, clock: Fmt.hhmm)).font(DS.footnoteStrong).monospacedDigit()
                    .foregroundStyle(DS.text)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(DS.surface, in: Capsule())
            }
        }
    }

    /// (0.54.16) Why it has no live position (`LiveReason`), while its trip is in and it isn't drawn by its own GPS (by
    /// its times, or not at all); logged when it changes. Nil: drawn by its GPS (or you're on it).
    private func liveReason(_ now: Date) -> String? {
        guard let t = trip, let m = mine, let r = ride else { return nil }
        let src: RealFirst.Source = marker(t, mine: m, ride: r, now: now).shown.source
        let store: RealPositionsStore = RealPositionsStore.shared
        var why: LiveReason? = nil
        if src != .gps && src != .onBoard {
            // (travel S8b, known-K8) a train or bus whose run begins at your stop has nothing to be live about yet:
            // "Starts here", as the home map says, never "Not on the road yet". This map has the run's whole trip, so
            // only your stop being its first counts (as the home map's whole-trip check), never a first departure
            // within a minute of yours: on a busy line the stop before yours leaves in the same minute.
            let first: Date? = t.departure(0)
            let here: Bool = m == 0
            why = store.liveReason(for: r.tripId, isTrain: r.isTrain, firstDeparture: first, startsHere: here, stops: r.liveStops, now: now)
        }
        store.noteReason(why, tripId: r.tripId, line: r.line, isTrain: r.isTrain)
        return why?.text(train: r.isTrain)
    }

    /// (0.40.3) Where to draw the one you're waiting for: where it really is (`RealFirst`, its own GPS, a little moved
    /// on at most, else by its times), gliding; its estimate as a ghost ahead; "Waiting · leaves 17:42" when its own
    /// fresh fix has it standing at your stop before it leaves.
    private func marker(_ t: LiveTrip, mine m: Int, ride r: Ride, now: Date) -> (shown: BusFuser.Shown, done: Bool) {
        let eta: Date = later.shown.map { max($0, r.departure) } ?? r.departure
        let s: BusFuser.Shown = fuser.place(t, tripId: r.tripId, line: r.line, isTrain: r.isTrain, mine: m, mineLeaves: eta,
                                            timesAt: tripAt, now: now)
        let done: Bool = s.metres.map { t.position(metres: $0).done } ?? false
        return (s, done)
    }

    /// Its live times every 30 seconds; the walk again every minute (or when you've moved).
    private func run() async {
        trip = nil; mine = nil; walk = nil; walkFrom = nil; tripAt = nil
        onWalk?(nil)
        later = Approach.Steady(); onLater?(ride?.tripId ?? "", nil)
        var lastTrip = Date.distantPast
        while !Task.isCancelled {
            // (not in front: no live times, no walking route, nothing to draw: 0.20.7)
            if UIApplication.shared.applicationState != .active {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                continue
            }
            let now = Date()
            if let r = ride, now.timeIntervalSince(lastTrip) >= 30 {
                lastTrip = now
                if let t = await Transit.liveTrip(r.tripId), !Task.isCancelled {
                    trip = t.noCatchUp(asOf: Date(), isTrain: r.isTrain)        // a late bus without catching up
                    tripAt = Date()
                    if mine == nil { mine = Self.findMine(t, r) }
                }
            }
            if let r = ride, let t = trip { noteGPS(t, r, now); noteLater(t, r, now) }
            if let s = stop, let h = hereNow, walkFrom.map({ h.distance(from: $0) > 40 || now.timeIntervalSince($0.timestamp) > 60 }) ?? true {
                walkFrom = h
                let d = h.distance(from: CLLocation(latitude: s.latitude, longitude: s.longitude))
                if d > 60 { walk = await Self.walkRoute(to: s) } else { walk = nil }
                onWalk?(walk?.distance)
            }
            tick += 1
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    /// The field log: how far its GPS put the bus you're catching from where its times have it (once per fix).
    private func noteGPS(_ t: LiveTrip, _ r: Ride, _ now: Date) {
        let p = TripPlacement(t, tripId: r.tripId, now: now, hold: hold, mine: mine)
        guard let f = p.fix, !p.w.done else { return }
        RealPositionsStore.shared.noteUsed(f, tripId: r.tripId, line: r.line, isTrain: r.isTrain, timeMetres: p.timeMetres,
                                           gpsMetres: p.w.metres, now: now)
    }

    /// Its GPS against the ride's time (0.24.5): the later one it can be at your stop by, told when it changes.
    private func noteLater(_ t: LiveTrip, _ r: Ride, _ now: Date) {
        let before = later.shown
        var estimate: Date?, age: TimeInterval?
        if let m = mine, !r.isTrain, let f = RealPositionsStore.shared.fix(for: r.tripId, now: now) {
            estimate = t.gpsArrival(f, atStop: m, now: now)
            age = now.timeIntervalSince(f.at)
        }
        _ = later.update(given: r.departure, estimate: estimate, fixAge: age)
        if later.shown != before { onLater?(r.tripId, later.shown) }
    }

    private static func walkRoute(to s: CLLocationCoordinate2D) async -> MKRoute? {
        let req = MKDirections.Request()
        req.source = MKMapItem.forCurrentLocation()
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: s))
        req.transportType = .walking
        BatteryLog.shared.request(.directions, body: 0)             // (MapKit's own: its bytes aren't known)
        return try? await MKDirections(request: req).calculate().routes.first
    }

    /// Your stop on its route: the one nearest where you get on, at about the time you catch it.
    private static func findMine(_ t: LiveTrip, _ r: Ride) -> Int? {
        let c = CLLocation(latitude: r.fromLat ?? 0, longitude: r.fromLon ?? 0)
        let near = t.stops.indices.filter { CLLocation(latitude: t.stops[$0].coordinate.latitude, longitude: t.stops[$0].coordinate.longitude).distance(from: c) < 250 }
        let pool = near.isEmpty ? t.stops.indices.filter { Fmt.place(t.stops[$0].name) == Fmt.place(r.fromStop) } : near
        return pool.min { abs((t.departure($0) ?? .distantPast).timeIntervalSince(r.departure)) < abs((t.departure($1) ?? .distantPast).timeIntervalSince(r.departure)) }
    }

    /// Keep you, your stop and the bus (when it's on its way, not too far) in the window above the cards. `toStop`
    /// (On the map): you, the stop and the walk between, without the bus.
    private func fit(_ now: Date, animated: Bool, toStop: Bool = false) {
        guard size.width > 0, size.height > 0 else { return }
        var pts: [CLLocationCoordinate2D] = []
        if let h = hereNow { pts.append(h.coordinate) }
        if let s = stop {
            pts.append(s)
            if !toStop, let t = trip, let m = mine, let r = ride {
                let mk = marker(t, mine: m, ride: r, now: now)
                if let bus = mk.shown.coordinate(on: t), mk.shown.drawn {
                    let at: Double = mk.shown.metres ?? 0
                    let far = CLLocation(latitude: bus.latitude, longitude: bus.longitude).distance(from: CLLocation(latitude: s.latitude, longitude: s.longitude))
                    if !mk.done && at <= t.metres(ofStop: m) + 30 && far < 6000 { pts.append(bus) }
                }
            }
        }
        guard let p0 = pts.first else { return }
        var box = MKMapRect(origin: MKMapPoint(p0), size: MKMapSize(width: 1, height: 1))
        for p in pts.dropFirst() { box = box.union(MKMapRect(origin: MKMapPoint(p), size: MKMapSize(width: 1, height: 1))) }
        if toStop, let walk { box = box.union(walk.polyline.boundingMapRect) }
        let ppm = MKMapPointsPerMeterAtLatitude(p0.latitude)
        var w = max(box.size.width * 1.35, ppm * 420), h = max(box.size.height * 1.35, ppm * 420)
        let winH = max(120, bottom - top)
        let aspect = size.width / winH
        if w / h > aspect { h = w / aspect } else { w = h * aspect }
        let scale = h / winH                                       // map points per screen point
        let rect = MKMapRect(x: box.midX - w / 2, y: box.midY - h / 2 - top * scale, width: w, height: size.height * scale)
        lastFit = Date()
        if animated { withAnimation(.easeInOut(duration: 1.2)) { camera = .rect(rect) } } else { camera = .rect(rect) }
    }
}

// MARK: the trip as a metro line

/// Your trip drawn as a metro line, top to bottom: you, the walk (dotted), each ride in its line's colour with its bullet,
/// a white station at every stop where you get on or change, and your destination in yellow. Another bus or train that
/// leaves at another time but still gets you onto the same train after it branches off beside the line and joins it there.
struct TripLine: View {
    let trip: DoorTrip
    let others: [DoorTrip]
    let dest: String
    /// (travel S3a review, INV-36) When you're there, at the door: the caller's `TripManager.doorEnd(of:)` (the frame's
    /// door end while it is the trip running, else the trip's own).
    let end: Date
    /// NS's word on its trains (their platform now) by ride id, for the platform chips.
    var rails: [String: RailInfo] = [:]
    /// (travel S6b review, INV-27) When to leave, as the caller's hero says it: the Go page passes the one leave clock
    /// (`DockRead.leave`, the dock's `leaveAt` for the docked trip), so "You · leave by" is the minute the dock, the hero
    /// and Time to go say; nil (a plan): the trip's own start.
    var leave: Date? = nil
    var tap: (Ride) -> Void = { _ in }

    /// "You · leave by": the caller's leave time, else the trip's own start.
    private var youLeave: Date { leave ?? trip.start }

    private var ink: Color { DS.text }
    private var muted: Color { DS.secondary }
    private func color(_ r: Ride) -> Color { DS.mode(train: r.isTrain, line: r.line) }

    private struct Stop { let name: String; let time: Date; let sub: String; var end = false; var chip: String? = nil; var changed = false }
    private struct Seg { let ride: Ride?; let height: CGFloat; var label: String? = nil }
    private struct Branch { let from: Int; let to: Int; let color: Color; let label: String }

    private let lineX: CGFloat = 34, stopH: CGFloat = 46

    /// The stations and the pieces of line between them (seg i joins stop i and stop i + 1).
    private var layout: (stops: [Stop], segs: [Seg], boardAt: [String: Int]) {
        var stops: [Stop] = [], segs: [Seg] = [], boardAt: [String: Int] = [:]
        let f = trip.first
        if f.walkBefore > 0 {
            stops.append(Stop(name: "You", time: youLeave, sub: "leave by · \(f.walkBefore) min walk"))
            segs.append(Seg(ride: nil, height: 26))
        }
        for (i, r) in trip.rides.enumerated() {
            boardAt[r.tripId] = stops.count
            // (0.20.4) where you get on as a chip by the stop ("Platform 5", "Stop U"), which one on the ride's row
            // ("Bus 5 to BUas"): not in the line under the stop
            let kind = StopLabel.kind(isTrain: r.isTrain, line: r.line)
            let info = r.isTrain ? rails[r.id] : nil
            let w = StopLabel.make(kind: kind, stop: r.fromStop, track: StopLabel.clean(info?.track) ?? r.platform,
                                   planned: StopLabel.clean(info?.plannedTrack) ?? r.plannedPlatform)
            let ride = StopLabel.ride(StopLabel.vehicle(kind: kind, line: r.line, name: r.name),
                                      toward: Fmt.place(r.headsign.isEmpty ? r.toStop : r.headsign))
            var under = "get on here"
            if i > 0 {
                let p = trip.rides[i - 1]
                let ch = Fmt.mins(r.departure.timeIntervalSince(p.arrival))
                under = "arrive \(Fmt.hhmm(p.arrival)) · \(ch) min to change\(r.walkBefore > 0 ? ", \(r.walkBefore) min walk" : "")"
            }
            stops.append(Stop(name: Fmt.place(r.fromStop), time: r.departure, sub: under, chip: w.chip, changed: w.changed))
            segs.append(Seg(ride: r, height: 62, label: ride))
        }
        if trip.walkAfter > 0 {
            stops.append(Stop(name: Fmt.place(trip.last.toStop), time: trip.last.arrival, sub: "then \(trip.walkAfter) min walk"))
            segs.append(Seg(ride: nil, height: 24))
        }
        stops.append(Stop(name: dest, time: end, sub: "you’re there", end: true))
        return (stops, segs, boardAt)
    }

    /// "Eindhoven 15:46, Platform 5, Intercity to Den Haag Centraal, then Breda 16:27": where you get on and which one.
    private func spoken(_ stops: [Stop], _ segs: [Seg]) -> String {
        var out: [String] = []
        for (i, s) in stops.enumerated() {
            var parts: [String] = ["\(s.name) \(Fmt.hhmm(s.time))"]
            if let c = s.chip { parts.append(c) }
            if i < segs.count, let r = segs[i].label { parts.append(r) }
            out.append(parts.joined(separator: ", "))
        }
        return out.joined(separator: ", then ")
    }

    /// Other ways that join this trip on one of its later rides: they branch off at the top and join at that station.
    private func branches(_ boardAt: [String: Int], last: Int) -> [Branch] {
        var out: [Branch] = []
        func name(_ r: Ride) -> String { r.isTrain ? (r.name.isEmpty ? "train" : r.name) : "bus \(r.line)" }
        for o in others {
            // where it parts from your trip (the first stop, or a change), and where it joins it again: a later ride you
            // both take, or the end at the same time
            guard let d = o.rides.indices.first(where: { $0 >= trip.rides.count || o.rides[$0].tripId != trip.rides[$0].tripId }),
                  d < trip.rides.count else { continue }
            let from = d == 0 ? 0 : (boardAt[trip.rides[d].tripId] ?? -1)
            guard from >= 0 else { continue }
            var k = o.rides.count
            var join: Int?
            if let j = o.rides.indices.dropFirst(d + 1).first(where: { (boardAt[o.rides[$0].tripId] ?? 0) > from }) {
                k = j; join = boardAt[o.rides[j].tripId]
            } else if d > 0, Int(o.end.timeIntervalSince1970 / 60) == Int(trip.end.timeIntervalSince1970 / 60) {
                join = last
            }
            guard let join, join > from else { continue }
            let lines = o.rides[d..<k].map { $0.isTrain ? ($0.name.isEmpty ? $0.line : $0.name) : $0.line }.joined(separator: " + ")
            let label: String
            if d == 0 {
                let shift = Int((o.start.timeIntervalSince(trip.start) / 60).rounded())
                let when = shift == 0 ? "leave at the same time" : shift > 0 ? "leave \(shift) min later" : "leave \(-shift) min earlier"
                label = "or \(lines) at \(Fmt.hhmm(o.first.departure)) · same \(k < o.rides.count ? name(o.rides[k]) : "arrival") · \(when)"
            } else {
                let sooner = Int((trip.rides[d].departure.timeIntervalSince(o.rides[d].departure) / 60).rounded())
                let onto = k < o.rides.count ? "same \(name(o.rides[k]))" : "there at the same time"
                label = "or \(lines) at \(Fmt.hhmm(o.rides[d].departure)) · \(onto)" + (sooner > 0 ? " · on board \(sooner) min sooner" : "")
            }
            out.append(Branch(from: from, to: join, color: color(o.rides[d]), label: label))
            if out.count == 2 { break }
        }
        return out
    }

    var body: some View {
        let l = layout
        let bs = branches(l.boardAt, last: l.stops.count - 1)
        // the centre of each station, top to bottom
        var ys: [CGFloat] = [stopH / 2]
        for (i, s) in l.segs.enumerated() where i < l.stops.count - 1 { ys.append(ys[i] + stopH / 2 + s.height + stopH / 2) }
        let height = (ys.last ?? 0) + stopH / 2
        return ZStack(alignment: .topLeading) {
            Canvas { ctx, size in
                // the branches first, beside the line on the left, fainter
                for (n, b) in bs.enumerated() where b.to < ys.count {
                    let x = lineX - 20 - CGFloat(n) * 9, y0 = ys[b.from], y1 = ys[b.to]
                    var p = Path()
                    p.move(to: CGPoint(x: lineX, y: y0))
                    p.addQuadCurve(to: CGPoint(x: x, y: y0 + 26), control: CGPoint(x: x, y: y0))
                    p.addLine(to: CGPoint(x: x, y: y1 - 26))
                    p.addQuadCurve(to: CGPoint(x: lineX, y: y1), control: CGPoint(x: x, y: y1))
                    ctx.stroke(p, with: .color(b.color.opacity(0.55)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                }
                // the line itself
                for (i, s) in l.segs.enumerated() where i + 1 < ys.count {
                    var p = Path(); p.move(to: CGPoint(x: lineX, y: ys[i])); p.addLine(to: CGPoint(x: lineX, y: ys[i + 1]))
                    if let r = s.ride {
                        ctx.stroke(p, with: .color(color(r)), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    } else {
                        ctx.stroke(p, with: .color(DS.legQuiet), style: StrokeStyle(lineWidth: 6, lineCap: .round, dash: [0.5, 9]))
                    }
                }
                // the stations
                for (i, s) in l.stops.enumerated() where i < ys.count {
                    let r: CGFloat = s.end ? 11 : 9
                    let c = CGRect(x: lineX - r, y: ys[i] - r, width: 2 * r, height: 2 * r)
                    ctx.fill(Path(ellipseIn: c), with: .color(s.end ? DS.accent : .white))
                    ctx.stroke(Path(ellipseIn: c), with: .color(s.end ? DS.accent : DS.text), lineWidth: 4)
                }
            }
            .frame(height: height)
            // names, times and what you take
            ForEach(Array(l.stops.enumerated()), id: \.offset) { i, s in
                if i < ys.count {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(s.name).font(.system(size: s.end ? 17 : 15.5, weight: .bold)).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.7)
                                if let c = s.chip {
                                    Text(c).font(.system(size: 11.5, weight: .bold)).monospacedDigit()
                                        .foregroundStyle(s.changed ? DS.onAccent : DS.text)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(s.changed ? AnyShapeStyle(DS.warning) : AnyShapeStyle(DS.surface3), in: Capsule())
                                        .fixedSize()
                                }
                            }
                            Text(s.sub).font(.system(size: 12)).foregroundStyle(muted).lineLimit(2).minimumScaleFactor(0.8)
                        }
                        Spacer(minLength: 4)
                        Text(Fmt.hhmm(s.time)).font(.system(size: s.end ? 17 : 15.5, weight: .bold)).foregroundStyle(ink).monospacedDigit()
                    }
                    .frame(height: stopH, alignment: .center)
                    .padding(.leading, lineX + 22)
                    .offset(y: ys[i] - stopH / 2)
                }
            }
            // which one each ride is, beside its bullet: above the branches' words when they're there too
            let busy = Set(bs.filter { $0.to < ys.count && $0.to >= 1 }.map { $0.to - 1 })
            ForEach(Array(l.segs.enumerated()), id: \.offset) { i, s in
                if let t = s.label, i + 1 < ys.count {
                    let mid = (ys[i] + ys[i + 1]) / 2
                    Text(t).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(ink)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.leading, lineX + 28).padding(.trailing, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .offset(y: busy.contains(i) ? mid - 24 : mid - 8)
                        .allowsHitTesting(false)
                }
            }
            // each ride's bullet on its piece of line; tap it for where that bus or train is
            ForEach(Array(l.segs.enumerated()), id: \.offset) { i, s in
                if let r = s.ride, i + 1 < ys.count {
                    Button { tap(r) } label: {
                        DSLinePill(line: r.isTrain ? Transit.trainLabel(r.line) : r.line, train: r.isTrain).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                        .buttonStyle(.plain)
                        .position(x: lineX, y: (ys[i] + ys[i + 1]) / 2)
                }
            }
            // what the branches mean, in the space beside the line where they run
            ForEach(Array(bs.enumerated()), id: \.offset) { n, b in
                if b.to < ys.count, b.to >= 1 {
                    let mid = (ys[b.to - 1] + ys[b.to]) / 2 + CGFloat(n) * 16
                    Text(b.label).font(.system(size: 10.5, weight: .bold)).foregroundStyle(b.color)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.leading, lineX + 26).padding(.trailing, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .offset(y: mid - 8)
                }
            }
        }
        .frame(height: height, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(l.stops, l.segs))
    }
}
