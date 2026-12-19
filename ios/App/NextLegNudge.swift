import Foundation

/// (improve A3) An underground change in Germany (U-Bahn to U-Bahn): no GPS, so nothing starts the next leg by itself, and
/// a start by time would write the leg the engine is on (a guarded wake input, Berlin D16). Instead, once the first leg is
/// over and the next ride should have left, a notification asks "On your next ride?" with one action, Start next leg,
/// that does exactly what the in-app buttons do ("I'm off, end this leg", then "Start next leg" through the start gate).
/// Pure, the same rule as Android's `NextLegNudge`, docs/improve1-vectors.json `nextLegNudge`, `nextLegAct`,
/// `nextLegSince` and `nextLegWords`. Times in seconds.
enum NextLegNudge {
    /// Not before this long after the later of the leg's arrival (or its end) and the next ride's departure.
    static let wait: Double = 120
    /// …and not while a fix better than 100 m came within this.
    static let noFix: Double = 120

    /// The states it can come in: "awake" (the alarm rang and was stopped, or a quiet leg; the leg not ended), "transfer"
    /// (the leg ended, the next not started); anything else "other".
    static let awake = "awake"
    static let transfer = "transfer"
    static let other = "other"

    /// The nudge is due: a plainly German change stop (`german`), a next leg, not told on this leg yet, no by-time ring of
    /// this leg still to come (`ringPending`), awake or at the change, `wait` past `since`, and no fix better than 100 m
    /// for `noFix` (`lastFix`: its time; nil: none on this leg). Dutch and Belgian changes: never.
    static func due(german: Bool, hasNext: Bool, state: String, since: Double?, lastFix: Double?, now: Double,
                    told: Bool, ringPending: Bool) -> Bool {
        guard german, hasNext, !told, !ringPending, state == awake || state == transfer, let s = since, s.isFinite else { return false }
        guard now - s >= wait else { return false }
        guard let f = lastFix, f.isFinite else { return true }
        return now - f >= noFix
    }

    /// When the wait starts: awake, the leg's arrival (the one its backup and time ring use, so it never comes before
    /// them); at the change, when the leg ended; then the next ride's departure when that is later. Nil: not known.
    static func since(state: String, arrival: Double?, ended: Double?, nextDeparture: Double?) -> Double? {
        let first: Double?
        switch state {
        case awake: first = arrival
        case transfer: first = ended
        default: first = nil
        }
        guard let f = first, f.isFinite else { return nil }
        guard let d = nextDeparture, d.isFinite else { return f }
        return max(f, d)
    }

    /// The action does something: the notification is for this leg (`nudgeLeg`) of this trip (`nudgeTrip`, its start),
    /// awake or at the change, a next leg, and no by-time ring of this leg still to come. A stale tap does nothing.
    static func acts(nudgeLeg: Int, nudgeTrip: Double, currentLeg: Int, currentTrip: Double, state: String, hasNext: Bool,
                     ringPending: Bool) -> Bool {
        nudgeLeg == currentLeg && nudgeTrip.isFinite && currentTrip.isFinite && abs(nudgeTrip - currentTrip) < 1
            && (state == awake || state == transfer) && hasNext && !ringPending
    }

    struct Words: Equatable, Sendable {
        let title: String
        let body: String
        let action: String
    }

    /// The notification's words: `line` the next ride's line ("U8"; empty: "the next ride").
    static func words(line: String) -> Words {
        let l: String = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let ride: String = l.isEmpty ? "the next ride" : "the \(l)"
        return Words(title: "On your next ride?", body: "No GPS here. Once you're on \(ride), tap Start next leg.",
                     action: action)
    }

    // MARK: iOS only (review): "no GPS" is not "standing still"

    /// m: a good fix this close to the change stop was AT the change.
    static let atChange: Double = 300

    /// (iOS) There is no GPS where you are, as far as the phone can tell. iOS sends no fix while you stand still (the
    /// distance filter), so at a change above ground the last good fix ages past `noFix` too, though GPS works there. Its
    /// place tells them apart: a last good fix at the change stop (`fixMetres` within `atChange`) says GPS works here
    /// (you stand there, waiting for a late one), unless Motion & Fitness says you're in a vehicle now (`inVehicle`: gone
    /// underground from there, on the U-Bahn); then it's no GPS. No good fix on this leg (nil), or one further away (the
    /// signal lost before the change, on the way underground): no GPS. Without Motion & Fitness an above-ground arrival
    /// followed by an underground ride gets no nudge (as before this wave). On top of the shared `due`, never instead.
    static func noGPS(fixMetres: Double?, inVehicle: Bool) -> Bool {
        guard let m = fixMetres, m.isFinite, m >= 0 else { return true }
        return m > atChange || inVehicle
    }

    /// The action's title, the same words as the in-app button.
    static let action = "Start next leg"
    /// The reason the leg ends with (the field log; never the wake learning, which `legDone(why:)` keeps out).
    static let why = "next leg from the notification"
}
