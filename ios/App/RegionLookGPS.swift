import Foundation

/// (power P3, 2.3, ios-gps-L4) The look after you leave one of your stations (home, a home stop, school), which starts
/// your trip by itself once it sees you on a bus or train: 10 looks, 35 s apart, on the best GPS (about 6 minutes), also
/// when you only walk out of the door. The matcher asks nothing below bus speed (`busSpeed`), so on foot those minutes
/// bought nothing. Now the rest of the look runs on rough GPS (100 m, a fix every 50 m) once Motion & Fitness has said,
/// sure of it (medium or high), that you walk, run or cycle on `afootLooks` looks in a row, with nothing found and nothing
/// like a bus or train; it stays rough only while Motion still says so.
///
/// (P3 review) The best again at once, on each fix or Motion's word, when Motion says anything else (standing still,
/// which may be you waiting at a stop; "automotive"; unknown or unsure; off), on a fix at bus speed (`fast`: its own
/// speed, the least speed two fixes allow, or the matcher's own floor over its fixes, which is what rough fixes with no
/// speed of their own still show on a bus), a bus or train's speed suspected (`VehicleSpeed.suspect`), or a bus the look
/// found; a look that woke up so gets `extraLooks` more looks, so a bus boarded late in the look is still seen twice and
/// started. Motion off, not allowed, unknown or unsure from the start: the best all along, as before. As Android's
/// `RegionSlim` (DECISIONS D17), keyed on Motion. Nothing here reads or writes a wake or alarm input: the trip, once
/// started, has its own GPS as before. Plain values, Foundation only (tested: PowerWave2PhoneTests).
enum RegionLookGPS {
    /// m/s: the matcher's own floor (`matchByJudging` asks nothing below it): a fix this fast means maybe on board.
    static let busSpeed = 2.5
    /// s of fixes looked at for their own speed and the least speed between two.
    static let window: TimeInterval = 60
    /// s of fixes the matcher's floor looks at (`matchByJudging`: its fixes of the last 2 minutes).
    static let matcherWindow: TimeInterval = 120
    /// m: a fix better than this counts for the speed between two fixes (the matcher's own limit).
    static let goodAccuracy = 150.0
    /// m: a fix better than this counts for its own speed.
    static let usableAccuracy = 200.0
    /// s: two fixes at least this far apart give a speed between them.
    static let pairGap: TimeInterval = 5
    /// Looks in a row on foot (by Motion) before the rest of the look goes rough.
    static let afootLooks = 3
    /// The look's looks, as before.
    static let looks = 10
    /// More looks once the look woke from rough: at least this many after it woke, too.
    static let extraLooks = 2
    /// The most looks a look runs, however often it woke.
    static let mostLooks = 14
    /// s: the look is over by then if it went without saying so (`TripManager.handle`), as before.
    static let cutoff: TimeInterval = 10 * 60
    /// s more for each look over the 10 in that cutoff (a look is 35 s apart and its own ask).
    static let extraCutoff: TimeInterval = 60

    /// `run`: looks on foot in a row; `rough`: the rest of the look on rough GPS; `woke`: it went back to the best;
    /// `done`: looks done; `wokeAt`: looks done when it last went back to the best.
    struct State: Equatable {
        var run = 0
        var rough = false
        var woke = false
        var done = 0
        var wokeAt: Int?
    }

    /// Back to the best (from rough: woke, now).
    private static func best(_ s: State, done: Int) -> State {
        State(run: 0, rough: false, woke: s.woke || s.rough, done: done, wokeAt: s.rough ? done : s.wokeAt)
    }

    /// The best now, whatever Motion says: a bus or train's speed suspected, Motion's "automotive", or a fix at bus speed.
    static func wakes(motion: MotionNow?, fixes: [Fix], now: Date, suspect: Bool) -> Bool {
        suspect || MotionRules.inVehicle(motion) || fast(fixes, now: now)
    }

    /// One look (of the 10, 35 s apart). `afoot`: Motion says, sure of it, walking, running or cycling
    /// (`MotionRules.afoot`); `wakes`: `wakes(...)`, or the look found a bus or train.
    static func step(_ s: State, afoot: Bool, wakes: Bool) -> State {
        let done = s.done + 1
        if wakes || !afoot { return best(s, done: done) }
        var n = s
        n.done = done
        if s.rough { return n }
        n.run = s.run + 1
        n.rough = n.run >= afootLooks
        return n
    }

    /// Between looks (each fix, each word from Motion): rough only while Motion still says on foot and nothing wakes it;
    /// else the best at once, with the extra looks.
    static func hold(_ s: State, afoot: Bool, wakes: Bool) -> State {
        guard s.rough, !afoot || wakes else { return s }
        return best(s, done: s.done)
    }

    /// How many looks the look runs: 10 as before; once it woke from rough 2 more, and never fewer than 2 after it woke
    /// (a bus boarded late in the look is seen twice on the best GPS); `mostLooks` at most.
    static func lookCount(_ s: State) -> Int {
        guard s.woke else { return looks }
        return min(mostLooks, max(looks + extraLooks, (s.wokeAt ?? 0) + extraLooks))
    }

    /// When the look is over at the latest (`TripManager.handle`): 10 minutes as before; once it woke, a minute more for
    /// each look it may run over the 10.
    static func endAfter(_ s: State) -> TimeInterval { cutoff + (s.woke ? Double(mostLooks - looks) * extraCutoff : 0) }

    /// A fix at bus speed: a fix of the last `window` better than `usableAccuracy` with its own speed `busSpeed` or more;
    /// or two fixes of the last `window` better than `goodAccuracy`, at least `pairGap` apart, whose distance less both
    /// accuracies says `busSpeed` or more; or the matcher's own floor (`matchByJudging`): over the fixes of the last
    /// `matcherWindow` better than `goodAccuracy`, the newest's own speed or the distance from the oldest over the time
    /// between, more than `busSpeed`. An unknown speed (-1) is no speed.
    static func fast(_ fixes: [Fix], now: Date) -> Bool {
        func age(_ f: Fix) -> TimeInterval { now.timeIntervalSince(f.t) }
        let known: [Fix] = fixes.filter { $0.accuracy.isFinite && $0.accuracy >= 0 && age($0) >= -5 }.sorted { $0.t < $1.t }
        let recent: [Fix] = known.filter { age($0) <= window }
        if recent.contains(where: { $0.accuracy < usableAccuracy && $0.speed.isFinite && $0.speed >= busSpeed }) { return true }
        let good: [Fix] = recent.filter { $0.accuracy < goodAccuracy }
        if good.count >= 2 {
            for i in 0..<(good.count - 1) {
                for j in (i + 1)..<good.count {
                    let dt: TimeInterval = good[j].t.timeIntervalSince(good[i].t)
                    guard dt >= pairGap else { continue }
                    let least: Double = (Geo.metres(good[i].p, good[j].p) - good[i].accuracy - good[j].accuracy) / dt
                    if least >= busSpeed { return true }
                }
            }
        }
        let floor: [Fix] = known.filter { age($0) <= matcherWindow && $0.accuracy < goodAccuracy }
        if floor.count >= 2, let a = floor.first, let b = floor.last {
            let own: Double = b.speed.isFinite && b.speed >= 0 ? b.speed : 0
            let track: Double = Geo.metres(a.p, b.p) / max(1, b.t.timeIntervalSince(a.t))
            if max(own, track) > busSpeed { return true }
        }
        return false
    }
}
