import Combine
import CoreLocation
import Foundation

/// Friends (0.26): your trip, to the friends you show your trips to. It only watches the trip (`TripManager`'s
/// published state, and the ride's own network tick, which comes every 30 s while a trip runs): it never changes the
/// trip, the alarm or the Live Activity, and it has no loop of its own.
///
/// Shared while a trip runs and you're confirmed on board (the app matched your bus or train, you picked it, said
/// "I'm on it", or started the trip yourself), and only once the one-time screen is answered: every minute, and when
/// the leg changes. Taken back from the relay when the trip ends (`TravelShareRules`).
@MainActor
final class FriendTravelShare: ObservableObject {
    static let shared = FriendTravelShare()

    /// Confirmed on board with friends to share with, but the one-time screen isn't answered yet: the ride screen asks.
    @Published private(set) var needsAnswer = false
    /// The coach you marked, for the train you're on now.
    @Published private(set) var coach: TravelState.Coach?
    /// The train it's for (its trip id).
    @Published private(set) var coachTrip: String?
    /// A train's number by its trip id, once known (for NS's drawing and for friends).
    @Published private(set) var numbers: [String: String] = [:]

    /// This trip's state went out (so the trip's end takes it back).
    private(set) var sharing = false {
        didSet { if sharing != oldValue { trip?.sharingChanged() } }      // (power P2, 1.5) the ride's beat follows
    }
    private weak var trip: TripManager?
    private var subs: Set<AnyCancellable> = []
    private var confirmed = false
    private var lastSent: Date?
    private var lastFetch: Date?
    private var lastKey = ""
    private var sending = false
    /// A leg changed while the last one was still going out: the next goes right after it.
    private var again = false
    /// The trip ended while a state was still going out: taken back right after it lands.
    private var clearAfter = false
    private var asking: Set<String> = []

    private init() {}

    /// Starts watching the trip (once, as the app starts).
    func attach(_ t: TripManager) {
        guard trip == nil else { return }
        trip = t
        t.onNetTick = { [weak self] in self?.tick() }
        let changes: [AnyPublisher<Void, Never>] = [
            t.$phase.map { _ in () }.eraseToAnyPublisher(),
            t.$index.map { _ in () }.eraseToAnyPublisher(),
            t.$vehicle.map { _ in () }.eraseToAnyPublisher(),
            t.$choosing.map { _ in () }.eraseToAnyPublisher(),
            t.$pickedByHand.map { _ in () }.eraseToAnyPublisher(),
            t.$handLock.map { _ in () }.eraseToAnyPublisher(),
        ]
        // (published before the change lands: a moment later it reads the trip as it is)
        Publishers.MergeMany(changes)
            .debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.changed() }
            .store(in: &subs)
        // a trip that ended while the app was gone: its state is taken back (nothing happens if none went out)
        if !Self.running(t) { Task { await FriendStore.shared.clearTravel() } }
    }

    // MARK: what the trip says

    static func running(_ t: TripManager) -> Bool {
        switch t.phase {
        case .sleeping, .awake, .alarm, .transfer: return true
        case .idle, .finished: return false
        }
    }

    private func signals(_ t: TripManager) -> TravelShareRules.Signals {
        var s = TravelShareRules.Signals()
        s.running = Self.running(t)
        s.demo = t.demo
        s.startedByHand = !t.autoStarted
        // (travel S1c review) found by the matcher as on main, or confirmed by its own GPS or live times at your stop
        // (the frame's `vehicle.how`): never later than on main (`TravelSnap.shareMatched`)
        let how: String? = t.legRide.flatMap { $0.known ? $0.vehicle.how : nil }
        s.vehicleMatched = TravelSnap.shareMatched(hasVehicle: t.vehicle != nil, choosing: t.choosing.count,
                                                   matcherPick: t.foundByMatcher, how: how)
        s.pickedByHand = t.pickedByHand || t.handLock != nil
        return s
    }

    private func stage(_ t: TripManager) -> TravelState.Stage {
        if t.phase == .transfer { return .change }
        return t.waitingToBoard ? .waiting : .riding
    }

    private func key(_ t: TripManager) -> String {
        "\(t.index)|\(t.vehicle?.tripId ?? "-")|\(stage(t).rawValue)|\(coach?.n ?? 0)"
    }

    // MARK: when

    /// The phase, the leg or the vehicle changed (or how sure it is): send now if the leg is another, or take it back.
    private func changed() {
        guard let t = trip else { return }
        // (0.30) the live link: at once on a new leg, stage or vehicle (it has its own rules)
        LiveLinkStore.shared.tick()
        let s = signals(t)
        confirmed = s.running ? TravelShareRules.confirmed(before: confirmed, s) : false
        // (listening now) the trip ended: the song is forgotten
        if !s.running { MusicShareStore.shared.stop() }
        if coachTrip != nil, coachTrip != t.vehicle?.tripId { coach = nil; coachTrip = nil }
        evaluate(force: key(t) != lastKey)
    }

    /// The ride's network tick (every 30 s on a trip): the next state when a minute has gone by, and friends' states.
    private func tick() {
        // (listening now) a look at what you listen to, when sharing it is on and one is due (every 30 s at most)
        if let t = trip { MusicShareStore.shared.tick(travelling: Self.running(t) && !t.demo) }
        evaluate(force: false)
        // (0.30) the live link's next state, and the ride history (friends on this bus or train with you)
        LiveLinkStore.shared.tick()
        if let t = trip { FriendTogetherStore.shared.rideTick(t) }
        let store = FriendStore.shared
        // (power P3 review, D19) the whole check stays at 55 s with the screen off too (`RideClock.inboxEvery`): it is the
        // inbox (chat, buddy alerts, delays on shared rides) and your friends' trips; only your own put waits longer
        guard store.hasFriends, !sending, TravelAge.due(last: lastFetch, now: Date(), every: RideClock.inboxEvery) else { return }
        lastFetch = Date()
        // (0.27) the whole check (the mailbox too, so messages come in on a trip), at most once a minute
        Task { await store.sync(.tick) }
    }

    /// The switches changed (the one-time screen, the pause, a friend's switch).
    func settingsChanged() { evaluate(force: true) }

    /// (power P3, 2.9, ios-net-L6; DECISIONS D2, D19) The next put of your trip on the ride's clock
    /// (`RideClock.travelEvery`): every 55 s as before with the screen on (as far as the app can tell: `ScreenState`) or
    /// near the stop, every 80 s with the phone locked far from it, so the card as a friend sees it (the put, the ride's
    /// 30 s tick, their 30 s Friends read) stays under the 150 s it counts as now. A new leg, vehicle, stage or coach
    /// still goes at once. The whole Friends check on the tick (the inbox, your friends' trips) stays at 55 s.
    private func travelGap() -> TimeInterval {
        guard let t = trip else { return TravelAge.every }
        return RideClock.travelEvery(screenOn: ScreenState.on, near: t.rideClockNear)
    }

    private func evaluate(force: Bool) {
        guard let t = trip else { return }
        let store = FriendStore.shared
        let d = TravelShareRules.decide(consent: store.travelConsent, paused: store.travelPaused, confirmed: confirmed,
                                        friends: store.travelFriends, sentBefore: sharing)
        needsAnswer = d == .ask
        switch d {
        case .share(let ids):
            if force || TravelAge.due(last: lastSent, now: Date(), every: travelGap()) { send(ids, t) }
        case .clear:
            clear()
        case .ask, .none:
            break
        }
    }

    // MARK: sending

    private func send(_ ids: [String], _ t: TripManager) {
        if sending { again = true; return }
        guard let base = build(t) else { return }
        sending = true
        sharing = true
        lastSent = Date()
        lastKey = key(t)
        Task {
            var s = base
            if s.isTrain, s.num == nil, let id = s.trip { s.num = await self.number(id) }
            await FriendStore.shared.putTravel(s, to: ids)
            await FriendStore.shared.fetchTravel()
            self.lastFetch = Date()
            if self.clearAfter {
                self.clearAfter = false
                await FriendStore.shared.clearTravel()
            }
            self.sending = false
            if self.again {
                self.again = false
                self.evaluate(force: true)
            }
        }
    }

    private func clear() {
        again = false
        sharing = false
        lastSent = nil
        lastKey = ""
        if sending { clearAfter = true; return }
        Task { await FriendStore.shared.clearTravel() }
    }

    // MARK: the state

    /// (0.30) The trip as friends get it right now (nil: no leg), for the live link.
    func currentState() -> TravelState? { trip.flatMap { build($0) } }

    /// A place as friends see it: a stop's name and where it is; never where Home is.
    private static func spot(_ p: Place) -> TravelState.Spot {
        if p.key == RoleLogic.homeKey || p.key == "here" { return TravelState.Spot(name: p.key == "here" ? "Here" : "Home") }
        return TravelState.Spot(name: p.short, lat: p.coordinate.latitude, lon: p.coordinate.longitude)
    }

    private static func rounded(_ x: Double) -> Double { (x * 100_000).rounded() / 100_000 }

    private func build(_ t: TripManager) -> TravelState? {
        guard let leg = t.leg else { return nil }
        let st = stage(t)
        var s = TravelState(state: st.rawValue, mode: leg.mode == .train ? "train" : "bus", from: Self.spot(leg.from), to: Self.spot(leg.to))
        s.leg = t.index + 1
        s.legs = t.legs.count
        s.end = t.frameDoorEnd          // (travel S3a, INV-36) the trip's end at the door, the frame's
        if let last = t.legs.last, last.to != leg.to { s.dest = Self.spot(last.to) }
        if st == .change {
            // between two legs: where you change, and the next ride
            if let nl = t.legs[safe: t.index + 1] {
                s.from = Self.spot(nl.from)
                s.to = Self.spot(nl.to)
                s.mode = nl.mode == .train ? "train" : "bus"
                s.leg = t.index + 2
            }
            // (travel S3a, INV-13) the frame's next ride (a missed one: the first offered instead), its own times
            if let n = t.frameNextRide {
                s.mode = n.isTrain ? "train" : "bus"
                s.line = n.isTrain ? Transit.trainLabel(n.name.isEmpty ? n.line : n.name) : n.line
                s.num = n.num.isEmpty ? nil : n.num
                s.trip = n.tripId
                s.eta = t.frameNextArr
            }
        } else {
            // (travel S1c, K12, INV-01) the leg's one arrival (`TC.Project.friends`): none when the one you're on doesn't
            // stop at your stop, and then where it goes instead of your stop
            let share: TC.Project.Share? = t.legFrame.flatMap { TC.Project.friends($0) }
            s.eta = share?.eta.map { Date(timeIntervalSince1970: Double($0)) }
            if share != nil, share?.to == nil, let e = t.ownEnd { s.to = TravelState.Spot(name: Fmt.place(e.name)) }
            if let v = t.vehicle {
                s.mode = v.isTrain ? "train" : "bus"
                s.line = v.isTrain ? Transit.trainLabel(v.line) : v.line
                s.trip = v.tripId
                s.num = numbers[v.tripId]
                if v.isTrain, coachTrip == v.tripId { s.coach = coach }
            }
        }
        if let f = t.lastFix, f.horizontalAccuracy >= 0, f.horizontalAccuracy < 500, -f.timestamp.timeIntervalSinceNow < 300 {
            s.pos = TravelState.Position(lat: Self.rounded(f.coordinate.latitude), lon: Self.rounded(f.coordinate.longitude),
                                         acc: f.horizontalAccuracy.rounded(), at: f.timestamp)
        }
        // (listening now) the song, when you share it with friends
        s.music = MusicShareStore.shared.forFriends(travelling: Self.running(t) && !t.demo)
        return s
    }

    /// A train's number by its trip id: from the list of what leaves, else its live trip (one look per train).
    func number(_ tripId: String) async -> String? {
        if let n = numbers[tripId] { return n }
        if let n = trip?.upcoming.first(where: { $0.trip.first.tripId == tripId })?.trip.first.num, !n.isEmpty {
            numbers[tripId] = n
            return n
        }
        guard !asking.contains(tripId) else { return nil }
        asking.insert(tripId)
        defer { asking.remove(tripId) }
        if let n = await Transit.liveTrip(tripId, maxAge: RideTick.tripCache)?.num, !n.isEmpty {
            numbers[tripId] = n
            return n
        }
        return nil
    }

    /// The NS station where your trip boards this train (you're on it, or a leg still to come takes it); nil: it isn't
    /// on your trip.
    func boarding(tripId: String) -> String? {
        guard let t = trip, Self.running(t) else { return nil }
        if t.vehicle?.tripId == tripId, let l = t.leg { return NSStore.code(l.from) }
        if t.phase == .transfer, t.frameNextRide?.tripId == tripId, let l = t.legs[safe: t.index + 1] { return NSStore.code(l.from) }
        let planned: [PlannedRide] = t.route?.planned ?? []
        for (k, p) in planned.enumerated() where k > t.index && p.tripId == tripId {
            if let l = t.legs[safe: k] { return NSStore.code(l.from) }
        }
        return nil
    }

    // MARK: the coach

    /// You marked your coach (nil: took it away): friends get it with the next state, which goes now.
    func setCoach(_ c: TravelState.Coach?, trip tripId: String) {
        coach = c
        coachTrip = c == nil ? nil : tripId
        evaluate(force: true)
    }
}
