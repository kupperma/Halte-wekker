import Foundation
import UserNotifications

/// (travel S2a, SPEC 4.6) The host's side of the start gate: the matcher's `Match` as one of the gate's candidates, each
/// on its own evidence (its own GPS and that fix's own age from this look's judgement, its live times, or its
/// timetable: match-15), the rides just ended and the ride watched for you. The gate (`TC.Start`) decides; the places
/// that used to start a ride by themselves (Go's board look, the home's on-board look, the region look) send it a look
/// and start only on its `startRide` effect. Each look carries the place's own yes (`ready`) and the one its rule would
/// start (`pick`): the gate takes the yes only for a pick that fits, and runs a pick it ranks apart as a tie with its best.
@MainActor
enum StartLook {
    /// How a match fits you: its own GPS in this look, else its live times, else its timetable.
    static func evidence(_ m: Match) -> TC.LookIn.Evidence {
        m.byGPS ? .gps : (m.live ? .live : .timetable)
    }

    static func kind(_ v: Vehicle) -> TC.Kind {
        v.isTrain ? .train : .bus
    }

    /// Where its evidence came from: NS's train positions, OVapi's bus positions, or the planner's times.
    static func source(_ m: Match) -> String {
        guard m.byGPS else { return "transitous" }
        return m.vehicle.isTrain ? RealPositionsStore.shared.feed(for: m.vehicle.tripId) : "ovapi"
    }

    /// Whether its own calls get you to the leg's stop: yes, no, or not known (its stops not had).
    static func calls(_ reaches: Bool?) -> TC.RideFrame.Calls {
        reaches.map { $0 ? .yes : .no } ?? .unknown
    }

    /// A match as the gate's candidate. Every match passed its judgement against your fixes (on its path, going its
    /// way), so it is on your road; it moves with you by its own GPS only when it was judged by that GPS. `gpsAgeS` is
    /// that judgement's own age, nil for a position with no age of its own (an NS train's: live-14, `Match.noOwnAge`),
    /// never the last shared look's.
    static func candidate(_ m: Match, planned: String?, docked: String?, fail: String? = nil,
                          calls: TC.RideFrame.Calls = .unknown) -> TC.LookIn.Candidate {
        let v: Vehicle = m.vehicle
        return TC.LookIn.Candidate(key: v.tripId, line: v.line, kind: kind(v), evidence: evidence(m), costS: m.cost,
                                   fail: fail, gpsAgeS: GatePick.gateAge(byGPS: m.byGPS, gpsAge: m.gpsAge, noOwnAge: m.noOwnAge),
                                   movesWithYou: m.byGPS, onYourRoad: true,
                                   planned: planned == v.tripId, docked: docked == v.tripId, nearStop: false,
                                   callsAtTarget: calls, source: source(m))
    }

    /// The watched ride for the long-way flag (rule 6): the one docked in the core's watch frame with its verdict.
    static func watched(line: String?) -> TC.LookIn.Watched? {
        guard let w = TravelHost.shared.frame.watch, let key = w.dockedKey, !key.isEmpty else { return nil }
        return TC.LookIn.Watched(rideKey: key, line: line ?? "", verdict: w.verdict.rawValue)
    }

    /// m: your fixes' accuracy when only rough ones come (worse than the matcher's 150 m), else nil.
    static func roughAcc(_ accuracy: Double?) -> Double? {
        guard let a = accuracy, a.isFinite, a > 150 else { return nil }
        return a
    }

    /// The keys of the rides just ended (`WaitStart.ended`), in byte order.
    static func ended(_ s: Set<String>) -> [String] {
        s.sorted { TC.Num.bytesLess($0, $1) }
    }

    /// The loud "Which one?" (rule 5.3): "The 157 and the 305 both fit where you are. Pick yours so your trip starts
    /// on the right one." (Android's `StartLook.askWords`, word for word.)
    static func askWords(_ names: [String]) -> String {
        let the: [String] = names.map { "the " + $0 }
        var list: String = the.count > 1 ? the.dropLast().joined(separator: ", ") + " and " + (the.last ?? "") : (the.first ?? "two")
        list = list.prefix(1).uppercased() + list.dropFirst()
        return list + (the.count > 2 ? " all" : " both") + " fit where you are. Pick yours so your trip starts on the right one."
    }

    /// A loud "Which one?" from a look with no screen to ask on (the home, the region): a heads-up notification, one at
    /// a time (the gate emits a loud ask at most once a minute), never the alarm.
    /// (travel S2b fix) `inRide`: an in-ride look's ask (`detect`, `nextLeg`): no map tap answers it there, so it points
    /// at the ride's own list ("Tap the one you're on.").
    static func tellLoud(_ a: TC.AskIn, _ ms: [Match], inRide: Bool = false) {
        guard a.loud else { return }
        let names: [String] = a.rows.compactMap { k in
            ms.first { $0.vehicle.tripId == k }.map { m in
                BoardAsk.name(line: m.vehicle.isTrain ? Transit.trainLabel(m.vehicle.line) : m.vehicle.line, isTrain: m.vehicle.isTrain)
            }
        }
        let c = UNMutableNotificationContent()
        c.title = BoardAsk.pickTitle
        c.body = askWords(names) + " " + loudTap(inRide: inRide)
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "gate-ask", content: c, trigger: nil)) { _ in }
    }

    /// (travel S2b fix) Where the loud ask's answer is: the map's card before you ride (the home, the region); in a ride
    /// the ride's own list (no map tap answers an in-ride ask).
    static func loudTap(inRide: Bool) -> String {
        inRide ? "Tap the one you’re on." : "Tap the one you’re on on the map."
    }

    /// (live-14) A vehicle whose GPS fix has no age of its own: an NS train's position, stamped with the time it was
    /// fetched (`RealPositionsStore.parseTrains`).
    static func noOwnAge(_ tripId: String, isTrain: Bool) -> Bool {
        isTrain && RealPositionsStore.shared.feed(for: tripId) == "ns"
    }

    /// A judged vehicle as a match on its own evidence (as `TripManager.matchByJudging` gives them).
    static func match(_ j: Judgement, line: String, isTrain: Bool, cost: Double) -> Match {
        var m = Match(vehicle: Vehicle(tripId: j.id, line: line, isTrain: isTrain), meters: abs(j.evidence?.offset ?? 0),
                      score: cost, cost: cost)
        m.byGPS = j.evidence?.gps == true
        m.gpsAge = m.byGPS ? j.evidence?.gpsAge.map { max(0, $0) } : nil
        m.noOwnAge = m.byGPS && noOwnAge(j.id, isTrain: isTrain)
        m.live = j.realTime
        return m
    }

    /// The vehicle a `startRide` names, among the look's.
    static func vehicle(_ key: String, in ms: [Match]) -> Vehicle? {
        ms.first { $0.vehicle.tripId == key }?.vehicle
    }

    /// (travel S2b, SPEC 4.6 rule 10) The ride the gate starts on the in-ride `look` it just took: its `startRide` among
    /// `fx` (one without a vehicle key, "", is the next leg's planned ride by its timetable: the frame's start key), else
    /// (S2b fix) the start the gate holds for this look: a key it started before (a start by hand, rule 10's start with
    /// no vehicle) is decided "start" again with no second effect (one start per decision), and counts here, as on
    /// Android (`RideService.runRide`). Nil: no start. `GatePick.rideStart`.
    static func startedRide(_ fx: [TC.Effect], look: TC.LookIn) -> String? {
        GatePick.rideStart(fx, frame: TravelHost.shared.frame.start, look: look)
    }

    /// (travel S2b) Whether the gate's effects start `key` (a `startRide` for it).
    static func starts(_ fx: [TC.Effect], _ key: String) -> Bool {
        fx.contains { e in
            guard case .startRide(let k, _, _) = e else { return false }
            return k == key
        }
    }

    /// (travel S2b) The gate's ask among `fx` ("Which one?", or "Start anyway?" before a start by hand far from the
    /// stop); nil: none.
    static func ask(_ fx: [TC.Effect]) -> TC.AskIn? {
        for e in fx {
            if case .ask(let a) = e { return a }
        }
        return nil
    }

    /// (travel S2b, SPEC 4.6 rule 8) A start by hand from a row through the gate (`TC.Start.byHand`): true when the gate
    /// starts it (`startRide` for `key`). `near`: the row's vehicle near you, or a ride runs already (never asked first).
    static func byHand(key: String, line: String, isTrain: Bool = false, near: Bool, metresToStop: Double? = nil) -> Bool {
        let h = TC.UserIn.Hand(key: key, line: line, kind: isTrain ? .train : .bus, near: near, metresToStop: metresToStop)
        return starts(TravelHost.shared.send(.user(TC.UserIn(t: Date().timeIntervalSince1970, hand: h))), key)
    }
}
