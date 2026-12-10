import Foundation

/// The travel core (SPEC "one travel core", the navigation rebuild): pure rules that decide what every travel screen
/// shows, the same on iOS and Android, tested against the shared vectors in docs/travel. Files in TravelCore import
/// Foundation only and read no clock, store, network or location of their own: every time comes from the caller.
/// Later steps add their parts as extensions (the reducer, the frame, the rides, the dock).
enum TC {}

extension TC {
    /// Numbers (SPEC 4.1): one rounding, the local clock text, clamps and a bytewise order, so both platforms give the
    /// same whole seconds, minutes and strings for the same input.
    enum Num {
        /// The one rounding of the core: floor(x + 0.5), so +30 s is 1 min and −30 s is 0 (never the platform's own
        /// round-half-away-from-zero).
        static func round(_ x: Double) -> Double {
            floor(x + 0.5)
        }

        /// `round` as a whole number (frame seconds, metres, minutes).
        static func whole(_ x: Double) -> Int {
            int(floor(x + 0.5))
        }

        /// A whole `x` as an Int the way Kotlin's `toLong()` makes it, so a bad value never traps and both platforms
        /// agree: NaN gives 0, a value past either end of Int gives Int.max or Int.min (`Int(x)` would crash).
        static func int(_ x: Double) -> Int {
            if x.isNaN { return 0 }
            if x >= Double(Int.max) { return Int.max }
            if x <= Double(Int.min) { return Int.min }
            return Int(x)
        }

        /// "HH:MM" of the local time `t + tz` (epoch seconds, offset in seconds); minutes cut, not rounded.
        static func hhmm(_ t: Double, _ tz: Int) -> String {
            let local: Int = int(floor(t + Double(tz)))
            let day: Int = ((local % 86_400) + 86_400) % 86_400
            let h: Int = day / 3600
            let m: Int = (day % 3600) / 60
            return two(h) + ":" + two(m)
        }

        /// Whole minutes from `now` to `at`, rounded, never below 0: the minute value of `RideAhead.countdown` and
        /// `RideBar.countdown` (they keep their own words; this exists to check them in vectors).
        static func minutesRound(at: Double, now: Double) -> Int {
            max(0, whole((at - now) / 60))
        }

        static func clamp(_ x: Double, _ lo: Double, _ hi: Double) -> Double {
            min(max(x, lo), hi)
        }

        static func clamp(_ x: Int, _ lo: Int, _ hi: Int) -> Int {
            min(max(x, lo), hi)
        }

        /// The last tie-break of every sort in the core: `a` before `b` comparing their UTF-8 bytes.
        static func bytesLess(_ a: String, _ b: String) -> Bool {
            a.utf8.lexicographicallyPrecedes(b.utf8)
        }

        private static func two(_ n: Int) -> String {
            n < 10 ? "0" + String(n) : String(n)
        }
    }
}
