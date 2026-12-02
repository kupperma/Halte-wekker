import Foundation

// (0.52.3) The trip dock, opened in place: a sheet over the same home map (no second map, no screen over the tabs) with
// three heights: the dock as it is, medium (the stop card: the wait and its options) and large (the whole trip). What
// the home map shows for the trip at each height. Plain values, tested in `DockSheetTests` against
// docs/dock-sheet-vectors.json (Android has the same: `core/DockSheet.kt`, `DockSheetTest`). Foundation only.

enum DockSheet {
    enum Detent: String, CaseIterable, Equatable { case dock, medium, large }

    /// The height now, and the one a tap on the grabber (or on the dock) brings back.
    struct State: Equatable {
        var detent: Detent
        var restore: Detent
        init(detent: Detent = .dock, restore: Detent = .medium) { self.detent = detent; self.restore = restore }
    }

    /// The dock tapped or swiped up: open in place (at the height it had, medium at first). Open already: as it is.
    static func open(_ s: State) -> State {
        guard s.detent == .dock else { return s }
        return State(detent: s.restore, restore: s.restore)
    }

    /// The grabber tapped: back to the dock, or open again (as the home's departures card).
    static func tap(_ s: State) -> State { from(AroundSheet.tap(around(s))) }

    /// The grabber dragged and let go (down is positive; `predicted`: where it would end): a step past 50 pt, two past
    /// 300 (as the home's departures card). Down from medium: the dock.
    static func drag(_ s: State, translation: Double, predicted: Double) -> State {
        from(AroundSheet.drag(around(s), translation: translation, predicted: predicted))
    }

    /// The trip left the dock (cleared, the ride started, or it's open as the whole sheet): the dock again, the next one
    /// opens at medium.
    static func reset() -> State { State() }

    /// The part of the screen it takes (nil: the dock's own height).
    static func fraction(_ d: Detent) -> Double? {
        switch d {
        case .dock: return nil
        case .medium: return 0.382         // (the golden ratio: the map above it 1.618 to its 1)
        case .large: return 0.88
        }
    }

    /// What the home map draws of the trip under the sheet, and whether it frames them in the part left free.
    struct Shows: Equatable {
        let stop: Bool
        let walk: Bool
        let vehicle: Bool
        let frame: Bool
    }

    static func map(_ d: Detent) -> Shows {
        switch d {
        case .dock: return Shows(stop: true, walk: false, vehicle: true, frame: false)
        case .medium: return Shows(stop: true, walk: true, vehicle: true, frame: true)
        case .large: return Shows(stop: true, walk: true, vehicle: true, frame: false)
        }
    }

    /// The stop's pin says "No live position" while the trip's vehicle isn't drawn on the map.
    static func noPosition(vehicleDrawn: Bool, tripKnown: Bool) -> Bool { tripKnown && !vehicleDrawn }

    private static func around(_ s: State) -> AroundSheet.State {
        AroundSheet.State(detent: a(s.detent), restore: a(s.restore))
    }

    private static func from(_ s: AroundSheet.State) -> State { State(detent: d(s.detent), restore: d(s.restore)) }

    private static func a(_ d: Detent) -> AroundSheet.Detent {
        switch d {
        case .dock: return .collapsed
        case .medium: return .medium
        case .large: return .large
        }
    }

    private static func d(_ a: AroundSheet.Detent) -> Detent {
        switch a {
        case .collapsed: return .dock
        case .medium: return .medium
        case .large: return .large
        }
    }
}
