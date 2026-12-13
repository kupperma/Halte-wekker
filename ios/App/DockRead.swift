import Foundation

/// (travel S6a, SPEC 4.12) The one dock machine as the screens read it: the dock (`TripDockBar`), the chosen trip page
/// (`ChosenTripView.dockStep`) and the Go card read the state, the at-stop bit, the ring and the ask of `frame.dock`, so
/// they agree on whether you are at the stop and whether the bus has gone (dock-14, dock-20; INV-26). Only for the trip
/// the core has docked; before its first S6a look (or for another trip) a screen shows its trip without an at-stop and
/// without "may be late".
@MainActor
enum DockRead {
    /// The dock machine's look at `t` (its key docked and a look made), else nil.
    static func look(_ t: DoorTrip?) -> (state: String, look: TC.DockLook)? {
        guard let t, let d = TravelHost.shared.frame.dock, d.tripKey == t.key, let l = d.look else { return nil }
        return (d.state, l)
    }

    /// The screens' dock state for the machine's: planned and far watching are Picked, walking is Watching, may be late
    /// is At the stop (its words say may be late), moving is Boarding (the pick ask), no location keeps the waiting
    /// states (its button asks for location).
    nonisolated static func shown(_ state: String, leave: Double, now: Double) -> TripDock.State {
        switch state {
        case "planned": return .picked
        case "watching", "needsLocation":
            return leave - now <= TripDock.watchWindow ? .watching : .picked
        case "leaveSoon": return .leaveSoon
        case "walking": return .watching
        case "atStop", "mayBeLate": return .atStop
        case "boarding", "moving": return .boarding
        case "gone": return .gone
        case "ended": return .ended
        default: return .empty
        }
    }

    /// The machine's board ask (`BoardAsk.prompt` on its inputs).
    nonisolated static func ask(_ l: TC.DockLook) -> BoardAsk.Prompt {
        BoardAsk.Prompt(rawValue: l.ask) ?? .nothing
    }

    /// "Allow location": the machine has no location to work with (permission denied, INV-28).
    nonisolated static let allowLocation = "Allow location"
}
