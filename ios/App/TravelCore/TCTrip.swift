import Foundation

extension TC {
    /// (S3a, SPEC 4.9) The trip part of the frame: one trip end for every surface.
    struct TripFrame: Equatable, Sendable {
        /// The trip's end at the last stop (station kind); nil: not known (the last vehicle doesn't call there).
        var end: TimeView?
        /// `end.at + walkAfterS`: the end at the door (door kind); nil with `end`.
        var doorEnd: Int?
        /// The legs after the one you're on.
        var legsLeft: Int
        /// The walk after the last leg, whole seconds (INV-36 checks `doorEnd` against it).
        var walkAfterS: Int
        var tz: Int
    }

    /// (S3a) The one trip end (SPEC 4.9; ride-5, change-14). Never from `refreshEta`.
    enum Trip {
        /// The trip part at `t`, from the ride part of the same frame and the last change snapshot; nil with neither.
        /// `walkAfterS`: the host's (the planned trip's `end − last.arrival`), from the change snapshot.
        static func frame(ride: RideFrame?, change: ChangeIn?, changeFrame: ChangeFrame?, t: Double) -> TripFrame? {
            guard ride != nil || change != nil else { return nil }
            let walk: Int = walkAfter(change)
            let end: TimeView? = self.end(ride: ride, change: change, changeFrame: changeFrame)
            let door: Int? = end.map { $0.at + walk }
            let tz: Int = ride?.tz ?? change?.tz ?? 0
            return TripFrame(end: end, doorEnd: door, legsLeft: legsLeft(ride: ride, change: change), walkAfterS: walk,
                             tz: tz)
        }

        /// The walk after, whole seconds, never below 0.
        static func walkAfter(_ c: ChangeIn?) -> Int {
            guard let w = c?.walkAfterS, w.isFinite else { return 0 }
            return max(0, TC.Num.whole(w))
        }

        /// The first that applies: on the last leg the ride's own arrival (nil when it doesn't call there); at or before
        /// the boundary to the last leg the next ride's own arrival; else the last leg's planned arrival (source `plan`).
        static func end(ride: RideFrame?, change: ChangeIn?, changeFrame: ChangeFrame?) -> TimeView? {
            if let r = ride, onLastLeg(r, change: change) { return r.arrival }
            if let c = change, !c.isLastLeg, c.laterLegs.isEmpty {
                return changeFrame?.ride.arr
            }
            guard let c = change, let a = c.laterLegs.last?.plannedArr, a.isFinite else { return nil }
            let x = TimeIn(owner: "", at: a, scheduled: a, kind: .arr, source: .plan, asOf: nil, origin: .planned)
            return Time.view([x], t: c.t, isTrain: c.laterLegs.last?.kind == .train)
        }

        /// The ride is on the trip's last leg: by its leg number, or the change snapshot says so for its leg.
        static func onLastLeg(_ r: RideFrame, change: ChangeIn?) -> Bool {
            if r.legNo >= r.legCount { return true }
            guard let c = change else { return false }
            return c.isLastLeg && c.k == r.legNo - 1
        }

        /// `legCount − legNo − 1` (0-based leg): from the ride part, else the change snapshot.
        static func legsLeft(ride: RideFrame?, change: ChangeIn?) -> Int {
            if let r = ride { return max(0, r.legCount - r.legNo) }
            guard let c = change else { return 0 }
            return c.isLastLeg ? 0 : 1 + c.laterLegs.count
        }
    }
}
