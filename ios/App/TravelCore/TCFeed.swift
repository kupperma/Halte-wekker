import Foundation

extension TC {
    /// (S8b, SPEC 4.14) TCFeed: the feeds keep their own ages and their delays reach every later time. Delay
    /// propagation (live-2), the fed first ride that moves the trip end (live-4, INV-34), NS's board time with NS's own
    /// age (live-13, INV-35), flags per answer (live-19, INV-35) and the positions keep (live-16). Plain rules, the
    /// host's stores call them. Vectors: docs/travel/tc-feed-vectors.json. Android's twin is travelcore/Feed.kt.
    enum Feed {
        // MARK: propagate (live-2)

        /// One StopTimeEvent of a GTFS-Realtime trip update: its delay (s, negative early) and its time (epoch s).
        struct Event: Equatable, Sendable {
            var delay: Double?
            var time: Double?

            init(delay: Double? = nil, time: Double? = nil) {
                self.delay = delay
                self.time = time
            }
        }

        /// One StopTimeUpdate: its stop sequence, its stop id, its arrival and departure and whether the stop is
        /// skipped.
        struct StopUpdate: Equatable, Sendable {
            var seq: Int?
            var stopId: String
            var arr: Event?
            var dep: Event?
            var skipped: Bool

            init(seq: Int? = nil, stopId: String = "", arr: Event? = nil, dep: Event? = nil, skipped: Bool = false) {
                self.seq = seq
                self.stopId = stopId
                self.arr = arr
                self.dep = dep
                self.skipped = skipped
            }

            /// Its events in the order a time of `kind` reads them: a departure reads the departure first, an
            /// arrival the arrival first.
            func events(_ kind: TimeIn.Kind) -> [Event] {
                let both: [Event?] = kind == .dep ? [dep, arr] : [arr, dep]
                return both.compactMap { $0 }
            }

            /// The delay it carries forward to the stops after it without an update of their own: its departure's,
            /// else its arrival's (GTFS-Realtime). A time without a delay carries nothing (its own timetable time is
            /// not known here).
            var carried: Double? {
                if let d = dep?.delay { return d }
                return arr?.delay
            }
        }

        /// The predicted time (`kind`) at the asked stop, `scheduled` its timetable time: its own update when the trip
        /// has one for it (a skipped stop gives nil; its time, else the timetable plus its delay); else the delay of the
        /// nearest earlier update laid on `scheduled` (live-2: GTFS-Realtime carries a delay forward to the stops
        /// without one). Earlier in `order` (the trip's own stop ids, in order) when the asked stop is in it, else by
        /// `seq` (the asked stop's sequence) when known. Nil when neither says where the stop is on the trip, no update
        /// comes before it (a delay never carries back) or the one before carries none.
        static func propagate(_ ups: [StopUpdate], stopId: String, scheduled: Double, kind: TimeIn.Kind,
                              order: [String]? = nil, seq: Int? = nil) -> Double? {
            if let mine = ups.first(where: { u in isOwn(u, stopId: stopId, seq: seq) }) {
                if mine.skipped { return nil }
                for e in mine.events(kind) {
                    if let t = e.time { return t }
                    if let d = e.delay { return scheduled + d }
                }
                return nil
            }
            guard let prev = earlier(ups, stopId: stopId, order: order, seq: seq), let d = prev.carried else { return nil }
            return scheduled + d
        }

        /// The update is the asked stop's own: the same stop id, or (no id asked) the same sequence.
        static func isOwn(_ u: StopUpdate, stopId: String, seq: Int?) -> Bool {
            if !stopId.isEmpty { return u.stopId == stopId }
            if let s = seq, let us = u.seq { return s == us }
            return false
        }

        /// The nearest update before the asked stop that is not skipped: by the trip's stop order when the asked stop
        /// is in it (updates of stops not in it are passed over), else by sequence. Nil: neither is known.
        static func earlier(_ ups: [StopUpdate], stopId: String, order: [String]?, seq: Int?) -> StopUpdate? {
            var best: StopUpdate?
            if let o = order, let mine = o.firstIndex(of: stopId) {
                var at: Int = -1
                for u in ups where !u.skipped {
                    guard let i = o.firstIndex(of: u.stopId), i < mine, i > at else { continue }
                    best = u
                    at = i
                }
                return best
            }
            guard let s = seq else { return nil }
            var at: Int = Int.min
            for u in ups where !u.skipped {
                guard let us = u.seq, us < s, us > at else { continue }
                best = u
                at = us
            }
            return best
        }

        // MARK: fedEnd (live-4, INV-34)

        /// A door trip with its first ride's departure fed at `fed` (a live time; `dep` the timetable's, `at` the time
        /// it had): the ride moves by `fed − at`, its door start with it; the door end moves by as much only when that
        /// ride is the last one (the same vehicle all the way). With rides after it their own times stay (each runs on
        /// its own; whether the change still works is Reach's), so the end stays theirs (INV-34: moved by the same
        /// lateness, or the timetable's).
        static func fedEnd(_ t: DoorTripIn, fed: Double) -> DoorTripIn {
            guard let f = t.rides.first else { return t }
            let shift: Double = fed - f.current
            var out: DoorTripIn = t
            out.rides[0].at = fed
            out.start = t.start.map { $0 + shift }
            if t.rides.count == 1 { out.end = t.end.map { $0 + shift } }
            return out
        }

        // MARK: nsMerge (live-13, INV-35)

        /// NS's board time for a train as a time input: NS's own actual time as it is (never its delay laid on another
        /// feed's timetable time), its planned time as the timetable, and the board's own `asOf` (when NS gave it,
        /// never the time of the merge). Nil without an actual time.
        static func nsTime(owner: String, actual: Double?, planned: Double?, asOf: Double?, kind: TimeIn.Kind = .dep,
                           stopKey: String? = nil) -> TimeIn? {
            guard let a = actual else { return nil }
            return TimeIn(owner: owner, stopKey: stopKey, at: a, scheduled: planned, kind: kind, source: .ns, asOf: asOf)
        }

        /// NS's board is laid over a way's own time: the board is live at `t` (its own age within NS's limit) and, when
        /// the way's own time is live, newer than the answer that gave it (`answered`).
        static func nsLays(boardAsOf: Double?, wayLive: Bool, answered: Double?, t: Double) -> Bool {
            guard let b = boardAsOf, let lim = Time.limit(.ns), t - b <= lim else { return false }
            if wayLive, let a = answered, b <= a { return false }
            return true
        }

        // MARK: flags (live-19, INV-35)

        /// A train's cancelled and platform-changed flags.
        struct Flags: Equatable, Sendable {
            var cancelled: Bool
            var changed: Bool

            init(cancelled: Bool = false, changed: Bool = false) {
                self.cancelled = cancelled
                self.changed = changed
            }
        }

        /// The flags of this answer, never kept from an earlier one: the board's when it lists the train (cancelled
        /// also when the planner says so), else the planner's cancelled and no platform change.
        static func flags(board: Flags?, planner: Bool) -> Flags {
            guard let b = board else { return Flags(cancelled: planner, changed: false) }
            return Flags(cancelled: b.cancelled || planner, changed: b.changed)
        }

        // MARK: positionsKeep (live-16)

        /// s: non-empty fixes this young are never replaced by an empty or unreadable positions answer.
        static let keepFixesS: Double = 120

        /// The old fixes stay: the new answer is empty or unreadable (`newCount` nil) while the old ones are not empty
        /// and at most `keepFixesS` old at `t`.
        static func positionsKeep(oldCount: Int, oldAsOf: Double?, newCount: Int?, t: Double) -> Bool {
            guard (newCount ?? 0) == 0, oldCount > 0, let a = oldAsOf else { return false }
            return t - a <= keepFixesS
        }
    }
}
