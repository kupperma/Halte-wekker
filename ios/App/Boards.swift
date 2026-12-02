import SwiftUI

// MARK: speed ranks

/// The speed rank of a ride: how it compares with the fastest ride seen on the same stretch (delays count).
struct RankInfo {
    let grade: String?
    let minutes: Double
    let best: Double?
    let stretch: String
    static func of(_ r: Ride) -> RankInfo {
        let g = r.grade                 // (grading also remembers a new fastest time, so ask for it first)
        return RankInfo(grade: g, minutes: r.arrival.timeIntervalSince(r.departure) / 60, best: Ratings.shared.best("\(r.fromId)>\(r.toStop)"),
                        stretch: "\(Fmt.place(r.fromStop)) → \(Fmt.place(r.toStop))")
    }
    /// A trip is ranked on the ride that gets you there: the only one, or the last.
    static func of(_ t: DoorTrip) -> RankInfo { of(t.rides.count == 1 ? t.first : t.last) }
}
