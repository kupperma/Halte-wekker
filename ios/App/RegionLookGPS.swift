import Foundation

/// (power P3, 2.3, ios-gps-L4) The look after you leave one of your stations (home, a home stop, school), which starts
/// your trip by itself once it sees you on a bus or train: 10 looks, 35 s apart, on the best GPS (about 6 minutes), also
/// when you only walk out of the door. The matcher asks nothing below bus speed (`busSpeed`), so on foot those minutes
/// bought nothing. Now the look runs on rough GPS (100 m, a fix every 50 m) while Motion & Fitness says, sure of it
/// (medium or high), that you walk, run, cycle or stand, and no fix of the last `window` says bus speed; the best again
/// at once on a fix at bus speed, a bus or train's speed suspected by the fixes (`VehicleSpeed.suspect`, rough fixes far
/// apart included) or Motion's "automotive". Motion off, not allowed, unknown or unsure: the best, as before.
/// The look keeps its 10 looks and their pace (it never ends sooner), so a bus you get on a few minutes after leaving
/// still starts the trip: one rough fix later at most. Nothing here reads or writes a wake or alarm input: the trip, once
/// started, has its own GPS as before. Plain values, Foundation only (tested: PowerWave3Tests).
enum RegionLookGPS {
    /// m/s: the matcher's own floor (`matchByJudging` asks nothing below it): a fix this fast means maybe on board.
    static let busSpeed = 2.5
    /// s of fixes looked at.
    static let window: TimeInterval = 60

    /// Rough GPS for the look now. `motion`: what Motion & Fitness says (nil: off, not allowed or nothing to go by);
    /// `fixes`: your recent fixes, rough ones too; `suspect`: `VehicleSpeed.suspect` on them.
    static func rough(motion: MotionNow?, fixes: [Fix], now: Date, suspect: Bool) -> Bool {
        guard !suspect, !MotionRules.inVehicle(motion) else { return false }
        // sure of it (medium or high): walking, running or cycling, or standing
        guard MotionRules.afoot(motion) || MotionRules.still(motion) else { return false }
        return !fast(fixes, now: now)
    }

    /// A fix of the last `window` with a known speed of `busSpeed` or more.
    static func fast(_ fixes: [Fix], now: Date) -> Bool {
        fixes.contains { f in
            let age: TimeInterval = now.timeIntervalSince(f.t)
            return age <= window && age >= -5 && f.speed.isFinite && f.speed >= busSpeed
        }
    }
}
