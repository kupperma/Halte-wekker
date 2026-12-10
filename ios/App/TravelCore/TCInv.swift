import Foundation

extension TC {
    /// The invariants (SPEC 5), checked at the end of every step on the frame and the effects. Tests fail on any
    /// violation a scenario does not list; the app repairs it (a removal or downgrade, SPEC 2.5) and logs it once per
    /// key. S1a: INV-05. Android's twin is travelcore/Inv.kt.
    enum Inv {
        /// The invariants this core checks, in order.
        static let all: [String] = ["INV-05"]

        static func check(frame: Frame, effects: [Effect]) -> [Violation] {
            var out: [Violation] = []
            if effects.contains(where: isStop), let v = inv05(frame) { out.append(v) }
            return out
        }

        /// The effects with every violation's repair applied (the frame keeps what the rules said).
        static func repair(effects: [Effect], violations: [Violation]) -> [Effect] {
            var out: [Effect] = effects
            for v in violations where v.inv == "INV-05" {
                out = out.filter { !isStop($0) }
            }
            return out
        }

        /// INV-05 Watch life, for a frame with a `stopWatching`: the ride docked now has left (verdict left), nothing
        /// holds it (hold none), its own anchor is at least 20 minutes ago, you moved under 300 m and no deadline is
        /// ahead. Nil: the stop is allowed. Repair: the effect is dropped and the watching goes on.
        static func inv05(_ frame: Frame) -> Violation? {
            guard let w = frame.watch else { return Violation(inv: "INV-05", key: "", detail: "no watch") }
            let why: String
            if w.verdict != .left {
                why = "verdict " + w.verdict.rawValue
            } else if w.hold != .none {
                why = "hold " + w.hold.rawValue
            } else if let a = w.anchor {
                if frame.t - a < TC.Num.whole(GoPace.missedAfter) {
                    why = "anchor +" + String(frame.t - a) + " s"
                } else if w.moved {
                    why = "moved " + String(TC.Num.whole(GoPace.movedEnough)) + " m"
                } else if let dl = w.deadline, frame.t < dl {
                    why = "deadline ahead"
                } else {
                    return nil
                }
            } else {
                why = "no anchor"
            }
            return Violation(inv: "INV-05", key: w.dockedKey ?? "", detail: why)
        }

        /// What the release repair did, for the `ride guard ·` line.
        static func repairWords(_ inv: String) -> String {
            inv == "INV-05" ? "keeps watching" : "repaired"
        }

        static func isStop(_ e: Effect) -> Bool {
            if case .stopWatching = e { return true }
            return false
        }
    }
}
