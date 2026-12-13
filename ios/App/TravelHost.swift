import Foundation

/// (travel S1a, SPEC 3.2) The one owner of the travel core's state on the phone. The app's existing objects send it
/// what they already know (`send`); it runs the pure reducer (`TC.step`), keeps the frame the screens will read, writes
/// the core's log lines to the field log and hands back the effects the sender runs through its own existing code
/// (S1a: `stopWatching`, run by `GoStore` with its own stop and notice). It never decides anything itself. A violated
/// invariant is already repaired by the core (SPEC 2.5) and logged once; a debug build stops on it.
@MainActor
final class TravelHost: ObservableObject {
    static let shared = TravelHost()

    @Published private(set) var frame = TC.Frame()
    private var state = TC.State()

    /// (travel S5, SPEC 3.8) Before any other event (the first use of `shared` is the first send, from whichever store),
    /// the Memo kept from the last run goes back into the core: the docked trip's key and snapshot, the itinerary's
    /// version, the notices told. None kept (a first launch on this version): nothing to restore, the core starts empty.
    private init() {
        if let m = TravelMemoStore.load() {
            let now = Date()
            send(.restore(TC.RestoreIn(t: now.timeIntervalSince1970, memo: m, tz: Self.tz(now))))
        }
    }

    /// Runs one event: the frame is published, `.log` lines go to the field log, (S5) the Memo to `TravelMemoStore` and
    /// a `want` to `GoStore`'s own limiter, (S6b) the dock's notices to `GoStore`'s notice path; the other effects come
    /// back.
    @discardableResult
    func send(_ e: TC.Event) -> [TC.Effect] {
        let r: TC.Step = TC.step(&state, e)
        if frame != r.frame { frame = r.frame }     // (no screen reads it yet in S1a: S1b moves the first ones onto it)
        if let v = r.violations.first {
            assertionFailure("travel core: \(v.inv) \(v.key) · \(v.detail)")
        }
        let o: TravelRoute.Out = TravelRoute.split(r.effects)
        for l in o.logs { FieldLog.shared.add(l.kind == .match ? .match : .ride, l.line) }
        if let m = o.memo { TravelMemoStore.save(m) }
        for w in o.wants { GoStore.shared.want(w) }
        for n in o.notices { GoStore.shared.notice(n) }
        return o.rest
    }

    /// (travel S2a, SPEC 3.7, A.3 point 4) The host functions that run the core's start effects, by file: every start
    /// call tagged `// TC: effect …` lies inside one of them, and each is called only with what `send` hands back
    /// (`LegacyDeciderTests.test_startsOnlyFromEffects` reads this list from the source).
    static let effectRunners: [String: [String]] = ["ios/App/Go.swift": ["runGate", "runPicked"]]

    /// The phone's offset from UTC at `t`, for the core's clock text.
    static func tz(_ t: Date) -> Int {
        TimeZone.current.secondsFromGMT(for: t)
    }
}
