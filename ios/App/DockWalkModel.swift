import Combine
import Foundation

/// (0.54.9) The dock's walker as a view model. Field, 7 Dec: the walker didn't move. The dock was redrawn by its 15 s
/// clock and whenever the watching happened to refresh, and the position it read wasn't published, so a new position
/// didn't redraw it. Every fix the app already gets (the watching's, Near me's, the plan's) is handed to `seen`, which
/// publishes it once it says something new; the dock observes this and redraws, and the walker glides to its new place.
/// It asks for no position of its own (the GPS stays `GPSPolicy`'s). It also keeps where the walk started, per trip
/// (`DockLine.walkStart`), so every dock and every way into it (the home's, a sheet's, Take on the results, the chosen
/// trip page, after a restart) agree. Plain values (Foundation, Combine): tested in `DockWalkModelTests`.
@MainActor
final class DockWalkModel: ObservableObject {
    static let shared = DockWalkModel()

    /// A position: where, and when (seconds since 1970).
    struct Fix: Equatable, Sendable {
        let point: GeoPoint
        let time: Double
    }

    /// A new fix counts once it is this far from the last one…
    static let moved = 3.0
    /// …or this much newer (so a fix that stays put still keeps the walk "fresh").
    static let newer = 20.0

    @Published private(set) var fix: Fix?
    private var starts: [String: Double] = [:]

    /// A fix the app got. Published (the dock redraws) when it is newer and has moved, or is a good while newer.
    func seen(_ f: Fix) {
        guard let old = fix else { fix = f; return }
        guard f.time > old.time else { return }
        if Geo.metres(old.point, f.point) >= Self.moved || f.time - old.time >= Self.newer { fix = f }
    }

    /// Where the walker is for a trip whose first ride leaves `departure` from `stop` (nil: not known), leaving `leave`.
    /// `DockLine.walk` with the newest fix: by the distance covered, else the clock; waiting at the stop you board at.
    func walk(trip id: String, stop: GeoPoint?, now: Double, leave: Double, departure: Double) -> DockLine.Walk {
        var metres: Double? = nil
        var age: Double? = nil
        if let s = stop, let f = fix {
            metres = Geo.metres(f.point, s)
            age = max(0, now - f.time)
        }
        let fresh: Double? = (age ?? .infinity) <= DockLine.freshFix ? metres : nil
        let timeWalked: Double = now < leave ? 0 : DockLine.walked(now: now, leave: leave, departure: departure)
        let start: Double? = DockLine.walkStart(previous: starts[id], metres: fresh, timeWalked: timeWalked)
        if let s = start, starts[id] != s {
            if starts.count > 8 { starts.removeAll() }
            starts[id] = s
        }
        return DockLine.walk(now: now, leave: leave, departure: departure, start: start, metres: metres, fixAge: age)
    }

    /// A fresh fix within `DockLine.atStopMetres` of `stop` (for `BoardAsk`'s "at its stop").
    func near(_ stop: GeoPoint?, now: Double) -> Bool {
        guard let s = stop, let f = fix, now - f.time <= DockLine.freshFix else { return false }
        return Geo.metres(f.point, s) <= DockLine.atStopMetres
    }

    /// Tests only: back to nothing seen.
    func reset() { fix = nil; starts = [:] }
}
