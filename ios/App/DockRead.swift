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

    // MARK: the one leave clock (travel S6b, SPEC 4.7, INV-27)

    /// When to leave for `t`: the dock machine's `leaveAt` for the docked trip (whatever the watch does); for another trip,
    /// or before the machine's first look, the same rule (`TC.Reach.leaveAt`) on the trip's first departure and planner
    /// walk with your walk inputs (no fix yet). The dock, the chosen page, the Go card and the home card all read this, so
    /// they say the same leave minute as Time to go (dock-15, plan-14).
    static func leave(_ t: DoorTrip) -> Date {
        if let d = part(t, TravelHost.shared.frame.dock), let la = d.leaveAt { return Date(timeIntervalSince1970: Double(la)) }
        return leaveOf(t, walk: TripManager.walkIn())
    }

    /// The core's leave rule on `t` itself: its first departure less the planner's walk, later only by what your learned
    /// walk saves beyond the spare.
    nonisolated static func leaveOf(_ t: DoorTrip, walk: TC.WalkIn?) -> Date {
        let dep: Int = TC.Num.whole(t.first.departure.timeIntervalSince1970)
        return Date(timeIntervalSince1970: Double(TC.Reach.leaveAt(depAt: dep, walkBefore: t.first.walkBefore, metres: nil,
                                                                   walk: walk)))
    }

    /// Is `t` the trip the dock machine has docked and looked at (its leave time is the frame's)?
    static func docked(_ t: DoorTrip) -> Bool { part(t, TravelHost.shared.frame.dock) != nil }

    /// Your walk to `t`'s first stop for its words ("6 min walk · leave in 4 min (2 min spare)"): the core's
    /// `TC.Reach.shown` on exactly the inputs `leave(t)` takes, so the walk, its spare and the leave time on one line come
    /// from one reading (INV-27): for the docked trip the machine's best fix (straight metres, which the core walks as
    /// streets, x 1.3), else none (the planner's walk at its own speed, as `leaveOf`). (travel S6b review) Never the map's
    /// walking route beside the core's straight line: the walk would then not add up to the leave time it is shown with.
    static func walkShown(_ t: DoorTrip) -> WalkPlan.Shown {
        let d: TC.DockFrame? = part(t, TravelHost.shared.frame.dock)
        let m: Int? = d?.leaveAt != nil ? d?.metres : nil
        return TC.Reach.shown(walkBefore: t.first.walkBefore, metres: m, walk: TripManager.walkIn())
    }

    /// "Leave now", "Leave in 4 min", "Leave at HH:MM" for `t` at `now`: `TripDock.leaveWords` on `leave`, the rule the
    /// frame's own `leaveWords` comes from (INV-27), at the screen's clock.
    static func leaveWords(_ t: DoorTrip, now: Date) -> String {
        let l: Date = leave(t)
        return TripDock.leaveWords(leave: l.timeIntervalSince1970, now: now.timeIntervalSince1970, time: Fmt.hhmm(l))
    }
}
