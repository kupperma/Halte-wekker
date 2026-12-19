import Foundation

/// (improve B17) The mode Transitous named a German feed's trip with ("SUBWAY", "TRAM", "SUBURBAN"…), learned where its
/// rides are read (the planner's legs, the live map's pieces), so the ride's kind in the Live Activity can be drawn from
/// it (`VehicleKind.rideMode`): a U-Bahn a metro, a MetroTram a tram. Only `de-` trips are kept (Dutch and Belgian kinds
/// stay "RAIL"/"BUS" as before); not kept over a restart (then as before too). Display only: nothing reads it to match,
/// board or ring.
final class RideModes: @unchecked Sendable {
    static let shared = RideModes()
    static let cap = 2000

    private let lock = NSLock()
    private var modes: [String: String] = [:]
    private var order: [String] = []

    /// From one Transitous object: its `tripId` and `mode` (a piece of the live map passes its own mode).
    func learn(_ o: [String: Any], mode: String? = nil) {
        note(tripId: o["tripId"] as? String, mode: mode ?? (o["mode"] as? String))
    }

    func note(tripId: String?, mode: String?) {
        guard let t = tripId, LineLabel.deFeed(t), let m = mode, !m.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        if modes[t] == m { return }
        if modes[t] == nil { order.append(t) }
        modes[t] = m
        if order.count > Self.cap {
            let drop = order.prefix(order.count - Self.cap * 3 / 4)
            for d in drop { modes[d] = nil }
            order.removeFirst(drop.count)
        }
    }

    /// The mode learned with this trip; nil: none (or not a German feed's trip).
    func of(_ tripId: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return modes[tripId]
    }
}
