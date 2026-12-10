import Foundation

extension TC {
    /// The core's field-log lines (SPEC Appendix B). The `ride` kind, so they are in the shared export as today. No
    /// coordinates: distances in metres, only public stops, lines and short trip ids.
    enum Log {
        /// The watch's clock moved: `ride dock · clock 18:38 (was 18:08) · 306·0002` (the line of the ride docked now).
        static func clock(anchor: Double, was: Double, tz: Int, line: String) -> String {
            "ride dock · clock " + TC.Num.hhmm(anchor, tz) + " (was " + TC.Num.hhmm(was, tz) + ") · " + line
        }

        /// Kept watching where the old rule (first anchor + 20 min) would have stopped:
        /// `ride dock · keeps watching · 305·0001 may be late`.
        static func keeps(line: String) -> String {
            "ride dock · keeps watching · " + line + " may be late"
        }

        /// A repaired violation, once per key and invariant: `ride guard · INV-05 305·0001 · verdict toCome · keeps
        /// watching` (`label`: the ride's short form, never a full trip id).
        static func guardLine(_ v: Violation, label: String) -> String {
            "ride guard · " + v.inv + " " + label + " · " + v.detail + " · " + Inv.repairWords(v.inv)
        }
    }
}
