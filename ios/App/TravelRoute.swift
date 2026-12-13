import Foundation

/// (travel S5, SPEC 3.2) Where `TravelHost` sends each of the core's effects: log lines to the field log (their kind as
/// exported today), the Memo to `TravelMemoStore`, a `want` to `GoStore`'s own limiter, (S6b) the dock's notices (Time to
/// go and the rest, ids `dock.…`) to `GoStore`'s own notice path, whichever store sent the event; the rest back to the
/// store that sent the event. Plain values (tested: `TravelHostTests`).
enum TravelRoute {
    struct Out {
        var logs: [(kind: TC.LogKind, line: String)] = []
        var memo: TC.Memo?
        var wants: [TC.WantIn] = []
        /// (S6b) The dock's notices, in order.
        var notices: [TC.Effect] = []
        var rest: [TC.Effect] = []
    }

    /// (S6b, SPEC 4.12) A dock notice: its id starts with this.
    static let dockPrefix = "dock."

    /// The effects of one step, by where they go (in order; the last Memo of the step wins).
    static func split(_ fx: [TC.Effect]) -> Out {
        var o = Out()
        for x in fx {
            switch x {
            case .log(let kind, let line): o.logs.append((kind, line))
            case .memo(let m): o.memo = m
            case .want(let w): o.wants.append(w)
            case .notice(let id, _, _, _) where id.hasPrefix(dockPrefix): o.notices.append(x)
            default: o.rest.append(x)
            }
        }
        return o
    }
}
