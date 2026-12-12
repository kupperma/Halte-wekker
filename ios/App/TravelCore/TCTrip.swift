import Foundation

extension TC {
    /// (S3a, SPEC 4.9) `RideIn.trip`: the planned trip's last arrival and the walk after it (the planned trip's end minus
    /// the last leg's arrival). Vectors: docs/travel/tc-trip-vectors.json.
    struct TripIn: Equatable, Sendable {
        var lastArr: Double?
        var walkAfterS: Double?

        init(lastArr: Double? = nil, walkAfterS: Double? = nil) {
            self.lastArr = lastArr
            self.walkAfterS = walkAfterS
        }
    }

    /// (S3a) `frame.trip`: the one trip end, `end` (station kind) and `doorEnd` (door kind), whole seconds.
    struct TripFrame: Equatable, Sendable {
        var end: TimeView?
        var doorEnd: Int?
        var walkAfterS: Int
        var legsLeft: Int
    }

    /// (S3a) The trip end's memory: the frame last made.
    struct TripMemory: Equatable {
        var frame: TripFrame?
    }

    /// (S3a) The one trip end (SPEC 4.9; ride-5, ride-6, change-14). As Android's `Trip`.
    enum Trip {
        /// `frame.trip` from the ride frame's 1-based `legNo`, `legCount` and `arrival`, the snapshot's trip input and
        /// the change frame of this step. A missed next ride gives no end (never an end from a ride you will not make).
        static func frame(_ t: Double, legNo: Int, legCount: Int, arrival: TimeView?, trip: TripIn,
                          change: ChangeFrame?) -> TripFrame {
            let c: ChangeFrame? = change.flatMap { $0.toLeg >= legNo ? $0 : nil }
            var end: TimeView?
            if let c = c, c.missed {
                end = nil
            } else if legNo == legCount {
                end = arrival
            } else if let c = c, c.toLeg == legCount {
                end = c.ride.arr
            } else if let last = trip.lastArr {
                let plan = TimeIn(owner: "trip", at: last, scheduled: last, kind: .arr, source: .plan, asOf: nil,
                                  origin: .planned)
                end = Time.view([plan], t: t, isTrain: false)
            }
            let walk: Int = Num.whole(max(0, trip.walkAfterS ?? 0))
            return TripFrame(end: end, doorEnd: end.map { $0.at + walk }, walkAfterS: walk, legsLeft: legCount - legNo)
        }
    }
}
