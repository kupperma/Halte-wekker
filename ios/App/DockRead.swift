import Foundation

/// (travel S6a, SPEC 4.12) The one dock machine as the screens read it: the dock (`TripDockBar`), the chosen trip page
/// (`ChosenTripView.dockStep`) and the Go card (`GoNew`: its at-stop button, may-be-late and hurry notes) read the state,
/// the at-stop bit, the verdict, the ring and the ask of `frame.dock`, so they agree on whether you are at the stop and
/// whether the bus has gone (dock-14, dock-20; INV-26). Only for the trip the core has docked, once the dock has sent it
/// a look, and while it watches; before that (or for another trip) a screen shows its trip without an at-stop, without
/// "may be late" and never gone (`DockLook.beforeLook`).
@MainActor
enum DockRead {
    /// The dock machine's frame for `t` (its key docked and the machine's part made) while the watch runs, else nil (the
    /// watch stopped by itself or you arrived: the screens show ended, `TripDock.state`, never the machine's last state).
    static func frame(_ t: DoorTrip?) -> TC.DockFrame? {
        let go: GoStore = GoStore.shared
        guard go.watching, !go.arrived else { return nil }
        return part(t, TravelHost.shared.frame.dock)
    }

    /// The dock frame `d` when it is `t`'s and has the machine's part, else nil.
    static func part(_ t: DoorTrip?, _ d: TC.DockFrame?) -> TC.DockFrame? {
        guard let t, let d, d.tripKey == t.key, d.verdict != nil else { return nil }
        return d
    }

    /// The screens' dock state for the machine's (`DockLook.shown`: may be late is At the stop only with the at-stop bit).
    nonisolated static func shown(_ d: TC.DockFrame) -> TripDock.State {
        DockLook.shown(state: d.state, atStop: d.atStop ?? false)
    }

    /// The machine's board ask (`BoardAsk.prompt` on its inputs).
    nonisolated static func ask(_ d: TC.DockFrame) -> BoardAsk.Prompt {
        BoardAsk.Prompt(rawValue: d.ask ?? "") ?? .nothing
    }

    /// "Allow location": the machine has no location to work with (permission denied, INV-28).
    nonisolated static let allowLocation = "Allow location"
}
