import Foundation

extension TC {
    /// The core's field-log lines (SPEC Appendix B). The `ride` kind, so they are in the shared export as today. No
    /// coordinates: distances in metres, only public stops, lines and short trip ids.
    enum Log {
        /// The watch's clock moved: `ride dock · clock 16:05 (was 15:40) · 305·0001` (the line of the ride docked now).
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

        /// A ride's short form for the log: its line and the last 4 characters of its trip ("IC·0002", "305·0001").
        static func label(line: String, key: String) -> String {
            (line.isEmpty ? "?" : line) + "·" + short(key)
        }

        /// The last 4 characters of a trip id (never the whole id in the log).
        static func short(_ id: String) -> String {
            String(id.suffix(4))
        }

        /// (S1b, INV-02) A time or calls of another trip left out, once per key and kind:
        /// `ride guard · INV-02 owner owner 0517 ≠ 2044`.
        static func ownerDrop(kind: String, owner: String, vehicleKey: String) -> String {
            "ride guard · INV-02 " + kind + " owner " + short(owner) + " ≠ " + short(vehicleKey)
        }

        /// (S1b, INV-03) The vehicle's own calls never reach your stop, once per key:
        /// `ride guard · INV-03 IC·0002 doesn’t call at Eindhoven · no countdown`.
        static func notCalling(label: String, stop: String) -> String {
            "ride guard · INV-03 " + label + " doesn’t call at " + stop + " · no countdown"
        }

        /// (S1u, U3) The way on taken by itself, once per leg, vehicle and stop:
        /// `ride edit · v2 wayOn → 's-Hertogenbosch · IC·0002 doesn’t call at Eindhoven · by engine`.
        static func adopt(stop: String, label: String, planned: String, routeVersion: Int) -> String {
            "ride edit · v" + String(routeVersion) + " wayOn → " + stop + " · " + label + " doesn’t call at " + planned
                + " · by engine"
        }

        /// (S1b) The frame's arrival against the legacy one: `ride truth · leg 2/3 IC·0002 → Breda HH:MM live 40 s ·
        /// was HH:MM`; with no arrival `… → Eindhoven no time · was HH:MM`.
        static func truth(_ f: RideFrame, was: Double?, label: String) -> String {
            var s: String = "ride truth · leg " + String(f.legNo) + "/" + String(f.legCount) + " " + label + " → " + f.to.short
            if let a = f.arrival {
                s += " " + TC.Num.hhmm(Double(a.at), f.tz) + " " + a.source.rawValue
                if let age = a.ageS, a.source == .live || a.source == .lastLive { s += " " + String(age) + " s" }
            } else {
                s += " no time"
            }
            if let w = was { s += " · was " + TC.Num.hhmm(w, f.tz) }
            return s
        }
    }
}
