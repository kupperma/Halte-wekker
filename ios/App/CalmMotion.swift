import Foundation

/// (power P3, 2.8, DECISIONS D3; ios-ui-L5) The lively bits calm down: an animation that looped for as long as its
/// screen was up (the ring breathing out from you on the dock while you get ready or wait at the stop, the walker's
/// step bob, the bobbing dot on "Here", a song's waveform, the music bars, the watching icon's pulse) now runs a few
/// seconds each time what it shows starts or changes, then stays still in its resting state, which says the same thing
/// (a still ring: ready or waiting; the walking figure: walking; a song card: playing). With Reduce Motion nothing moves
/// (as before). A screen that sits still lets the display drop to a low refresh rate and the main thread rest.
/// Display only: nothing here feeds a ride, a wake-up, an alarm or the Live Activity. Plain values, Foundation only
/// (tested: PowerWave2PhoneTests).
enum CalmMotion {
    /// s a looping animation runs after it starts (or after what it shows changed), then stays still.
    static let loopFor: TimeInterval = 6
    /// s the bobbing dot on "Here" moves.
    static let bobFor: TimeInterval = 3
    /// s a song's waveform and the music bars move after the song changed.
    static let songFor: TimeInterval = 10
    /// s between two frames of the music bars (they drew every 0.05 s).
    static let barsInterval: TimeInterval = 0.15

    /// It may move: never with Reduce Motion.
    static func moves(reduceMotion: Bool) -> Bool { !reduceMotion }

    /// It moves now: not with Reduce Motion, and only for `limit` seconds after it started (`startedAgo`; nil: it
    /// hasn't, or it is over).
    static func moving(reduceMotion: Bool, startedAgo: TimeInterval?, limit: TimeInterval = loopFor) -> Bool {
        guard moves(reduceMotion: reduceMotion), let a = startedAgo, a.isFinite else { return false }
        return a >= 0 && a < limit
    }

    /// Nanoseconds for a `Task.sleep` of `seconds` (never negative).
    static func nanos(_ seconds: TimeInterval) -> UInt64 { UInt64(max(0, seconds) * 1_000_000_000) }
}

/// (power P3, 2.8, ios-ui-L4 / ios-ui-L9) How often the maps with a moving bus or train draw it again. Fastest trip's
/// map and the live bus sheet rebuilt their whole map (its stops, its line, the info under it) every second; now every
/// `step` with the same linear slide over it, so the bus still glides; in Low Power Mode or with Reduce Motion every
/// `stillStep` without a slide (a step, then still); not in front: not at all (it draws again at once when shown).
/// The home map's vehicles: every `homeStep`, `homeStill` in Low Power Mode. Display only: the map's own loop that
/// fetches its times and notes its GPS (`GoMap.run`, `LiveBusView.run`) is as before, and nothing here feeds a ride, a
/// wake-up or an alarm. Plain values, Foundation only (tested: PowerWave2PhoneTests).
enum MapPace {
    static let step: TimeInterval = 2
    static let stillStep: TimeInterval = 3
    static let homeStep: TimeInterval = 2
    static let homeStill: TimeInterval = 4
    /// Not in front: the timeline waits this long (it is drawn again as soon as the screen is back).
    static let paused: TimeInterval = 3600

    /// The step of Fastest trip's map and the live bus sheet.
    static func every(active: Bool, lowPower: Bool, reduceMotion: Bool) -> TimeInterval {
        guard active else { return paused }
        return lowPower || reduceMotion ? stillStep : step
    }

    /// The bus slides from one step to the next (a linear slide as long as the step): in front, not in Low Power Mode,
    /// not with Reduce Motion.
    static func slides(active: Bool, lowPower: Bool, reduceMotion: Bool) -> Bool {
        active && !lowPower && !reduceMotion
    }

    /// The home map's step while vehicles move on it (`moving`); with nothing moving it waits (`paused`), as before.
    static func home(moving: Bool, lowPower: Bool) -> TimeInterval {
        guard moving else { return paused }
        return lowPower ? homeStill : homeStep
    }
}
