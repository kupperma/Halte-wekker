import Foundation

/// (0.48.0, overhaul 3.2) Fastest trip is the trip dock, open: a large sheet over the tabs (the dock and the tab bar stay
/// under it), no longer a screen of its own. Swipe it down, or its chevron, and the trip goes back to the dock, still
/// watched; once you're there it closes. A sheet never opens over another sheet: the sheets that keep the dock in sight
/// close first. × in the dock clears the trip with Undo for a few seconds. Plain values, Foundation only (tested; the
/// same rules on Android, docs/open-trip-vectors.json). Nothing here decides the watching, GPS or the alarm.
enum OpenTrip {
    /// Where the trip you picked is on screen.
    enum Shown: String, Equatable, Sendable {
        case none       // nothing picked, a ride running, or the first-run setup
        case dock       // in the dock at the bottom
        case sheet      // open: the large sheet over the tabs
        case full       // the old look: its own whole screen (it has no dock)
    }

    struct Input: Equatable, Sendable {
        var newLook: Bool
        var open: Bool          // `GoStore.isOpen`
        var docked: Bool        // `GoStore.docked`
        var idle: Bool          // no ride running
        var firstRun: Bool
    }

    static func shown(_ i: Input) -> Shown {
        guard i.open, i.idle, !i.firstRun else { return .none }
        if !i.newLook { return .full }
        return i.docked ? .dock : .sheet
    }

    /// Closing the open trip (a swipe down, its chevron, Android back): it goes back to the dock, still watched. Only once
    /// you're there, with nothing left to watch, it closes.
    enum Close: String, Equatable, Sendable { case dock, close }

    /// (0.49.0, overhaul 3.3) `browsing`: it was opened from the Trips tab's "Stops around you" just to look, and nothing
    /// was taken: it closes, no trip you didn't pick is left in the dock.
    static func onClose(arrived: Bool, browsing: Bool = false) -> Close { arrived || browsing ? .close : .dock }

    /// A sheet the root puts up (the open trip, the planned trip) and the sheets already up that keep the dock in sight:
    /// those close first, then it shows (a sheet never over a sheet).
    enum Step: String, Equatable, Sendable {
        case none           // nothing to do
        case closeOthers    // ask the open sheets to close; show once they have
        case show
        case hide
    }

    static func step(wanted: Bool, shown: Bool, others: Int) -> Step {
        if !wanted { return shown ? .hide : .none }
        if shown { return .none }
        return others > 0 ? .closeOthers : .show
    }

    /// The open trip's heading: "Fastest way to Breda", "Fastest way home", "For your 09:00 class", "The one you chose ·
    /// to Eindhoven", "The one you chose · for your 09:00 class".
    static func heading(dest: String, home: Bool, chosen: Bool, label: String?) -> String {
        let to: String = home ? "home" : "to \(dest)"
        if chosen { return "The one you chose · " + (label.map { "for \($0)" } ?? to) }
        if let l = label { return "For \(l)" }
        return "Fastest way \(to)"
    }

    /// × in the dock offers Undo (for `undoSeconds`) while there is still a trip to watch: not once you're there or it
    /// stopped by itself, and never for a ride (the ride is stopped on its own screen).
    static func undoOnClear(_ s: TripDock.State) -> Bool {
        switch s {
        case .picked, .watching, .leaveSoon, .atStop, .boarding, .gone: return true
        case .empty, .ended, .riding, .change: return false
        }
    }

    static let undoSeconds: Double = 5

    /// The toast after ×: "Trip cleared", "07:12 trip cleared".
    static func clearedWords(time: String?) -> String {
        guard let t = time, !t.isEmpty else { return "Trip cleared" }
        return "\(t) trip cleared"
    }

    /// The line under the open trip's watching card: when it last checked, and that closing keeps it watching.
    static func checkedWords(time: String) -> String {
        "Checked at \(time). Swipe this down and it keeps watching, in the dock."
    }
}
