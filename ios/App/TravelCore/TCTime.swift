import Foundation

extension TC {
    /// One time value as a source gave it (SPEC 4.2), with its owner, its age and where it came from. Every time is
    /// absolute epoch seconds: the host builds it from the service date plus the feed's seconds past midnight (which can
    /// pass 24 h for a night trip), so a time of day without a date never enters the core.
    struct TimeIn: Equatable, Sendable {
        enum Kind: String, Sendable { case arr, dep }
        /// Who gave the value.
        enum Feed: String, Sendable { case transitous, ovapi, ns, irail, plan }
        /// Fetched now, kept from an earlier answer, or the planner's.
        enum Origin: String, Sendable { case fetched, saved, planned }

        /// The trip the value belongs to.
        var owner: String
        /// Index into the owner's calls; nil: bound by `stopKey` only.
        var callIndex: Int?
        var stopKey: String?
        var at: Double?
        var scheduled: Double?
        var kind: Kind = .arr
        var source: Feed
        /// The source's own time for this value; nil: its age is unknown (never live).
        var asOf: Double?
        var origin: Origin = .fetched
        /// A fetched value without an age of its own (NS positions stamped with the fetch time, live-14): when the host
        /// fetched it. It may lend its delay as last live for `lastLiveMax` from then; it is never live.
        var fetchedAt: Double?

        init(owner: String, callIndex: Int? = nil, stopKey: String? = nil, at: Double?, scheduled: Double?,
             kind: Kind = .arr, source: Feed, asOf: Double?, origin: Origin = .fetched, fetchedAt: Double? = nil) {
            self.owner = owner
            self.callIndex = callIndex
            self.stopKey = stopKey
            self.at = at
            self.scheduled = scheduled
            self.kind = kind
            self.source = source
            self.asOf = asOf
            self.origin = origin
            self.fetchedAt = fetchedAt
        }
    }

    /// The one shape of every time the screens show (SPEC 3.3): whole seconds, where it came from, how old, the delay
    /// and its words.
    struct TimeView: Equatable, Sendable {
        enum Source: String, Sendable { case live, lastLive, late, timetable, plan, physics }

        var at: Int
        var scheduled: Int?
        var source: Source
        /// The feed that gave the value (the winner's source); nil when none did.
        var feed: TimeIn.Feed?
        var asOf: Int?
        var ageS: Int?
        var live: Bool
        var stale: Bool
        var delayMin: Int?
        var label: String
    }

    /// One time truth (SPEC 4.2): freshness, the choice among live, last live, timetable and plan, the delay and its
    /// label.
    enum Time {
        /// s: a fetched value is live while its age is at most this (inclusive). transitous: twice RideNet's far trip
        /// look; ovapi: `RideEta.ovFresh`. The planner's times have no limit: they are never live.
        static func limit(_ f: TimeIn.Feed) -> Double? {
            switch f {
            case .transitous: return 240
            case .ovapi: return 300
            case .ns: return 180
            case .irail: return 180
            case .plan: return nil
            }
        }

        /// s: a live value older than its limit (or a saved one) lends its delay this long as last live, then nothing.
        static let lastLiveMax: Double = 900

        /// Live: fetched, with an age of its own within the source's limit, and a time.
        static func isLive(_ x: TimeIn, t: Double) -> Bool {
            guard x.origin == .fetched, x.at != nil else { return false }
            guard let lim = limit(x.source), let asOf = x.asOf else { return false }
            return t - asOf <= lim
        }

        static func delayMin(at: Double, scheduled: Double) -> Int {
            TC.Num.whole((at - scheduled) / 60)
        }

        /// The words beside a time: "+N", "N early", "on time" (only live), "timetable", "planned".
        static func label(_ source: TimeView.Source, _ delayMin: Int?) -> String {
            switch source {
            case .timetable: return "timetable"
            case .plan: return "planned"
            case .physics: return ""
            case .live, .lastLive, .late:
                guard let d = delayMin else { return "" }
                if d >= 1 { return "+" + String(d) }
                if d <= -1 { return String(-d) + " early" }
                return source == .live ? "on time" : ""
            }
        }

        /// The one view of a set of bound inputs at `t`: the freshest live value; else the newest last live (a fetched
        /// value past its limit up to 900 s, or a saved one up to 900 s); else the owner trip's timetable; else the
        /// plan. Nil when there is nothing.
        static func view(_ inputs: [TimeIn], t: Double, isTrain: Bool) -> TimeView? {
            let live: [TimeIn] = inputs.filter { isLive($0, t: t) }
            if let x = first(live, isTrain: isTrain) {
                return made(.live, x, at: x.at ?? 0, scheduled: x.scheduled, asOf: x.asOf, t: t)
            }
            let last: [TimeIn] = inputs.compactMap { lastLive($0, t: t) }
            if let x = first(last, isTrain: isTrain) {
                return made(.lastLive, x, at: x.at ?? 0, scheduled: x.scheduled, asOf: x.asOf, t: t)
            }
            let timed: [TimeIn] = inputs.filter { $0.source != .plan && $0.origin != .planned && $0.scheduled != nil }
            if let x = firstTimetable(timed) {
                let s: Double = x.scheduled ?? 0
                return made(.timetable, x, at: s, scheduled: s, asOf: nil, t: t)
            }
            let planned: [TimeIn] = inputs.filter { $0.source == .plan && $0.at != nil }
            if let x = firstPlan(planned) {
                let a: Double = x.at ?? 0
                return made(.plan, x, at: a, scheduled: x.scheduled ?? a, asOf: nil, t: t)
            }
            return nil
        }

        // MARK: - the parts of `view`

        /// A last-live candidate with the time its age counts from (its `asOf`, or for a fetched value without one its
        /// `fetchedAt`); nil when it is not one.
        private static func lastLive(_ x: TimeIn, t: Double) -> TimeIn? {
            guard x.at != nil else { return nil }
            switch x.origin {
            case .fetched:
                if let asOf = x.asOf {
                    guard let lim = limit(x.source) else { return nil }
                    let age: Double = t - asOf
                    return age > lim && age <= lastLiveMax ? x : nil
                }
                guard let fetched = x.fetchedAt, limit(x.source) != nil, t - fetched <= lastLiveMax else { return nil }
                var y: TimeIn = x
                y.asOf = fetched
                return y
            case .saved:
                guard let asOf = x.asOf, t - asOf <= lastLiveMax else { return nil }
                return x
            case .planned:
                return nil
            }
        }

        /// Trains: ns and irail before ovapi before transitous; buses: ovapi before transitous.
        private static func rank(_ f: TimeIn.Feed, isTrain: Bool) -> Int {
            switch f {
            case .ns, .irail: return isTrain ? 0 : 2
            case .ovapi: return isTrain ? 1 : 0
            case .transitous: return isTrain ? 2 : 1
            case .plan: return 9
            }
        }

        /// The newest `asOf`; on a tie the better source, then the lower `at`, then the stop key bytewise. The first in
        /// input order on a full tie.
        private static func first(_ xs: [TimeIn], isTrain: Bool) -> TimeIn? {
            var best: TimeIn?
            for x in xs {
                guard let b = best else { best = x; continue }
                if before(x, b, isTrain: isTrain) { best = x }
            }
            return best
        }

        private static func before(_ a: TimeIn, _ b: TimeIn, isTrain: Bool) -> Bool {
            let aAsOf: Double = a.asOf ?? 0, bAsOf: Double = b.asOf ?? 0
            if aAsOf != bAsOf { return aAsOf > bAsOf }
            let ra: Int = rank(a.source, isTrain: isTrain), rb: Int = rank(b.source, isTrain: isTrain)
            if ra != rb { return ra < rb }
            let aAt: Double = a.at ?? 0, bAt: Double = b.at ?? 0
            if aAt != bAt { return aAt < bAt }
            return TC.Num.bytesLess(a.stopKey ?? "", b.stopKey ?? "")
        }

        /// The timetable: the newest answer's scheduled time, then the earlier one, then the stop key bytewise.
        private static func firstTimetable(_ xs: [TimeIn]) -> TimeIn? {
            var best: TimeIn?
            for x in xs {
                guard let b = best else { best = x; continue }
                let xa: Double = x.asOf ?? 0, ba: Double = b.asOf ?? 0
                let xSched: Double = x.scheduled ?? 0, bSched: Double = b.scheduled ?? 0
                if xa != ba {
                    if xa > ba { best = x }
                } else if xSched != bSched {
                    if xSched < bSched { best = x }
                } else if TC.Num.bytesLess(x.stopKey ?? "", b.stopKey ?? "") {
                    best = x
                }
            }
            return best
        }

        /// The plan: the earliest planned time, then the stop key bytewise.
        private static func firstPlan(_ xs: [TimeIn]) -> TimeIn? {
            var best: TimeIn?
            for x in xs {
                guard let b = best else { best = x; continue }
                let xa: Double = x.at ?? 0, ba: Double = b.at ?? 0
                if xa != ba {
                    if xa < ba { best = x }
                } else if TC.Num.bytesLess(x.stopKey ?? "", b.stopKey ?? "") {
                    best = x
                }
            }
            return best
        }

        private static func made(_ source: TimeView.Source, _ x: TimeIn, at: Double, scheduled: Double?, asOf: Double?,
                                 t: Double) -> TimeView {
            var d: Int?
            if source == .timetable || source == .plan {
                d = 0
            } else if let s = scheduled {
                d = delayMin(at: at, scheduled: s)
            }
            let age: Int? = asOf.map { TC.Num.whole(t - $0) }
            return TimeView(at: TC.Num.whole(at), scheduled: scheduled.map { TC.Num.whole($0) }, source: source,
                            feed: x.source, asOf: asOf.map { TC.Num.whole($0) }, ageS: age,
                            live: source == .live, stale: source == .lastLive, delayMin: d, label: label(source, d))
        }
    }
}
