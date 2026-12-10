import Foundation

extension TC {
    /// One look of the watching (SPEC 4.4), as the host's pure helper builds it (`GoWatch.input`; Android
    /// `WatchedRide.input`). Everything is about the ride docked NOW: a switch, Take next, choose or Watch again moves it.
    struct WatchIn: Equatable, Sendable {
        var t: Double
        var tz: Int
        var watching: Bool
        /// The trip phase is idle and nothing is on board.
        var idle: Bool
        /// `tripId|scheduledDeparture` of the current docked first ride; nil: nothing docked or watched yet.
        var dockedKey: String?
        /// Its line and short run for the log ("305·0001").
        var line: String
        /// Its expected departure (`DueLeft.departure`: the live time within an hour of the timetable, else the
        /// timetable); nil: nothing docked.
        var anchor: Double?
        /// `DockHold.verdict` for you.
        var verdict: DueLeft.Verdict
        /// `DockHold.hold` for you.
        var hold: DockHold.Why
        /// The furthest you have been from where the watching began, metres.
        var movedMax: Double
        /// Something else is wanted until then (a planned trip's be-there-by); nil: nothing.
        var deadline: Double?

        init(t: Double, tz: Int, watching: Bool, idle: Bool, dockedKey: String?, line: String, anchor: Double?,
             verdict: DueLeft.Verdict, hold: DockHold.Why, movedMax: Double, deadline: Double?) {
            self.t = t
            self.tz = tz
            self.watching = watching
            self.idle = idle
            self.dockedKey = dockedKey
            self.line = line
            self.anchor = anchor
            self.verdict = verdict
            self.hold = hold
            self.movedMax = movedMax
            self.deadline = deadline
        }
    }

    /// The watch part of the frame (SPEC 3.3), whole seconds: the ride docked now, its anchor, verdict and hold, and
    /// `mayStop`. `watching`, `idle`, `moved` (you moved `GoPace.movedEnough` or more since it began) and `deadline` are
    /// here too, so INV-05 is checked on the frame alone (VECTORS-PLAN 3.5), as on Android.
    struct WatchFrame: Equatable, Sendable {
        var watching: Bool
        var idle: Bool
        var dockedKey: String?
        var anchor: Int?
        var verdict: DueLeft.Verdict
        var hold: DockHold.Why
        var moved: Bool
        var deadline: Int?
        var mayStop: Bool
    }

    /// What the watch remembers between looks.
    struct WatchMemory: Equatable {
        /// The anchor of the first look since the watching began: the old rule's clock (`watchedFirst`), kept only to
        /// tell when that rule would have stopped (the "keeps watching" line).
        var first: Double?
        /// The anchor last written in a `ride dock · clock` line.
        var logged: Double?
        /// Docked keys `stopWatching` was sent for (once each within one watching; a look with the watching off
        /// forgets them, so Watch again on a run that has gone stops again at its first look).
        var stopped: Set<String> = []
        /// Docked keys the "keeps watching" line was written for (once each within one watching).
        var kept: Set<String> = []
        /// The last look; a clock event's frame is still that look's.
        var last: WatchIn?
    }

    /// Watch life (SPEC 4.4; dock-6, dock-7, dock-8): watching stops only when the ride docked now has gone.
    enum Watch {
        /// The words of the effect and of the host's notice.
        static let goneWhy = "the trip you waited for has gone"

        /// True only when the ride docked now has left (verdict left, nothing holds it), 20 minutes have passed since
        /// its own expected departure, you haven't moved 300 m, and nothing else is wanted. The time, moved and deadline
        /// part is GoPace.autoStop itself.
        static func mayStop(_ w: WatchIn) -> Bool {
            guard w.watching, w.idle, w.verdict == .left, w.hold == .none, let a = w.anchor else { return false }
            return autoStop(since: a, w)
        }

        /// The frame of a look.
        static func frame(_ w: WatchIn) -> WatchFrame {
            WatchFrame(watching: w.watching, idle: w.idle, dockedKey: w.dockedKey, anchor: w.anchor.map { TC.Num.whole($0) },
                       verdict: w.verdict, hold: w.hold, moved: !(w.movedMax < GoPace.movedEnough),
                       deadline: w.deadline.map { TC.Num.whole($0) }, mayStop: mayStop(w))
        }

        /// The anchor: `DueLeft.departure` (the live time when within `DueLeft.maxLate` of the timetable).
        static func anchor(scheduled: Double, live: Double?) -> Double {
            DueLeft.departure(DueLeft.Input(scheduled: scheduled, live: live, now: scheduled))
        }

        /// The rule on main (`watchedFirst`): the first anchor + 20 min, moved < 300 m, no deadline ahead, whatever
        /// the ride docked now does.
        static func oldRuleStops(_ w: WatchIn, first: Double?) -> Bool {
            guard w.watching, w.idle, let f = first else { return false }
            return autoStop(since: f, w)
        }

        private static func autoStop(since anchor: Double, _ w: WatchIn) -> Bool {
            GoPace.autoStop(watched: Date(timeIntervalSince1970: anchor),
                            deadline: w.deadline.map { Date(timeIntervalSince1970: $0) },
                            movedMetres: w.movedMax, now: Date(timeIntervalSince1970: w.t))
        }

        /// One look: the frame, `stopWatching` once per docked key within one watching, and the log lines (an anchor
        /// moved 60 s or more from the one last logged; once per docked key, kept watching where the old rule would
        /// have stopped). A look with the watching off ends the watching: its memory starts again (as Android's).
        static func look(_ m: inout WatchMemory, _ w: WatchIn) -> [Effect] {
            let may: Bool = mayStop(w)
            m.last = w
            guard w.watching else {
                m.first = nil
                m.logged = nil
                m.stopped = []
                m.kept = []
                return []
            }
            var out: [Effect] = []
            if m.first == nil {
                m.first = w.anchor
                m.logged = w.anchor
            } else if let a = w.anchor, let was = m.logged, abs(a - was) >= 60 {
                out.append(.log(kind: .ride, line: Log.clock(anchor: a, was: was, tz: w.tz, line: w.line)))
                m.logged = a
            }
            let key: String = w.dockedKey ?? ""
            if may {
                if m.stopped.insert(key).inserted { out.append(.stopWatching(why: goneWhy)) }
            } else if oldRuleStops(w, first: m.first), m.kept.insert(key).inserted {
                out.append(.log(kind: .ride, line: Log.keeps(line: w.line)))
            }
            return out
        }
    }
}
