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

    /// Runs one event: the frame is published, `.log` lines go to the field log, the other effects come back.
    @discardableResult
    func send(_ e: TC.Event) -> [TC.Effect] {
        let r: TC.Step = TC.step(&state, e)
        if frame != r.frame { frame = r.frame }     // (no screen reads it yet in S1a: S1b moves the first ones onto it)
        if let v = r.violations.first {
            assertionFailure("travel core: \(v.inv) \(v.key) · \(v.detail)")
        }
        var out: [TC.Effect] = []
        for x in r.effects {
            switch x {
            case .log(let kind, let line):
                FieldLog.shared.add(kind == .match ? .match : .ride, line)
            default:
                out.append(x)
            }
        }
        return out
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
