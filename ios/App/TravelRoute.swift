import Foundation

/// (travel S5, SPEC 3.2) Where `TravelHost` sends each of the core's effects: log lines to the field log (their kind as
/// exported today), the Memo to `TravelMemoStore`, a `want` to `GoStore`'s own limiter; the rest back to the store that
/// sent the event. Plain values (tested: `TravelHostTests`).
enum TravelRoute {
    struct Out {
        var logs: [(kind: TC.LogKind, line: String)] = []
        var memo: TC.Memo?
        var wants: [TC.WantIn] = []
        var rest: [TC.Effect] = []
    }

    /// The effects of one step, by where they go (in order; the last Memo of the step wins).
    static func split(_ fx: [TC.Effect]) -> Out {
        var o = Out()
        for x in fx {
            switch x {
            case .log(let kind, let line): o.logs.append((kind, line))
            case .memo(let m): o.memo = m
            case .want(let w): o.wants.append(w)
            default: o.rest.append(x)
            }
        }
        return o
    }
}
