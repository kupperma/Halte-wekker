import Foundation

/// (travel S6a, SPEC 4.12) The one dock machine as the screens read it: the dock (`TripDockBar`), the chosen trip page
/// (`ChosenTripView.dockStep`) and the Go card read the state, the at-stop bit, the ring and the ask of `frame.dock`, so
/// they agree on whether you are at the stop and whether the bus has gone (dock-14, dock-20; INV-26). Only for the trip
/// the core has docked and only once the dock has sent it a look; before that (or for another trip) a screen shows its
/// trip without an at-stop and without "may be late".
@MainActor
enum DockRead {
    /// The dock machine's frame for `t` (its key docked and the machine's part made), else nil.
    static func frame(_ t: DoorTrip?) -> TC.DockFrame? {
        guard let t, let d = TravelHost.shared.frame.dock, d.tripKey == t.key, d.verdict != nil else { return nil }
        return d
    }

    /// The screens' dock state for the machine's: planned (more than 15 min before you leave) is Picked; moving and no
    /// location keep Watching (the ask, or the button asking for location, says the rest); may be late is At the stop
    /// (its words say may be late).
    nonisolated static func shown(_ state: String) -> TripDock.State {
        switch state {
        case "planned": return .picked
        case "watching", "moving", "needsLocation": return .watching
        case "leaveSoon": return .leaveSoon
        case "atStop", "mayBeLate": return .atStop
        case "boarding": return .boarding
        case "gone": return .gone
        case "ended": return .ended
        default: return .empty
        }
    }

    /// The machine's board ask (`BoardAsk.prompt` on its inputs).
    nonisolated static func ask(_ d: TC.DockFrame) -> BoardAsk.Prompt {
        BoardAsk.Prompt(rawValue: d.ask ?? "") ?? .nothing
    }

    /// "Allow location": the machine has no location to work with (permission denied, INV-28).
    nonisolated static let allowLocation = "Allow location"
}
