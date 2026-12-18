import Foundation

/// (0.57.0, Berlin) German station ids and which stops are rail, in one pure place (Foundation only: the app, the widget
/// and the tests use it). The same rule on Android (`StopRail.kt`), checked on docs/germany-vectors.json.
enum StopRail {
    /// The German station (DHID, `de:<5-digit area>:<station>`) in a stop id, without its platform parts:
    /// `de-VBB_de:11000:900100003::5`, `de-DELFI_de:11000:900100003:1:50` → `de:11000:900100003`. Only at the start of
    /// the id or after a "_" (the feed's prefix). Nil: none (a UIC id, an OpenOV id, a Belgian one).
    static func germanStation(_ id: String) -> String? {
        let u: [UInt8] = Array(id.utf8)
        let colon: UInt8 = 58, under: UInt8 = 95
        var i = 0
        while i + 9 < u.count {
            if (i == 0 || u[i - 1] == under) && u[i] == 100 && u[i + 1] == 101 && u[i + 2] == colon
                && (3...7).allSatisfy({ u[i + $0] >= 48 && u[i + $0] <= 57 }) && u[i + 8] == colon {
                var j: Int = i + 9
                while j < u.count && u[j] != colon && u[j] != under { j += 1 }
                if j > i + 9 { return String(decoding: u[i..<j], as: UTF8.self) }
            }
            i += 1
        }
        return nil
    }

    /// Today's rail rule (any mode with "RAIL" in it, or LONG_DISTANCE, or HIGHSPEED), as Nearby, the boards and the
    /// widget had it inline.
    static func railToday(_ modes: [String]) -> Bool {
        modes.contains { $0.contains("RAIL") || $0 == "LONG_DISTANCE" || $0 == "HIGHSPEED" }
    }

    /// A rail stop: today's rule, or a German station's (DHID) U-Bahn / S-Bahn platform (SUBURBAN, SUBWAY, METRO). Dutch
    /// metro stops (SUBWAY too, but no DHID) stay as they were.
    static func isRail(modes: [String], id: String) -> Bool {
        if railToday(modes) { return true }
        guard germanStation(id) != nil else { return false }
        return modes.contains { $0 == "SUBURBAN" || $0 == "SUBWAY" || $0 == "METRO" }
    }

    /// The key Nearby and the stop lists group a stop's platforms by: a rail stop by its station (`parentId`, else its
    /// own id), and a German station by its DHID, so the VBB, DELFI and other copies of one station are one; any other
    /// stop by its own id. Dutch stops get exactly the key they had.
    static func nearKey(id: String, parentId: String?, modes: [String]) -> String {
        guard isRail(modes: modes, id: id) else { return id }
        let st: String = (parentId?.isEmpty == false ? parentId : nil) ?? id
        return germanStation(st) ?? st
    }

    /// The setup's stop choices (`SetupLogic.stopChoices`): one per stop area, a German station's VBB and DELFI copies by
    /// its DHID; with no stop area, one per name (both sides of the road), as before. The choice keeps its real id.
    /// The same rule on Android (`StopRail.choiceKey`), docs/germany-vectors.json `choiceKey`.
    static func choiceKey(parentId: String?, name: String) -> String {
        guard let p = parentId else { return "n:\(name.lowercased())" }
        return "p:" + (germanStation(p) ?? p)
    }

    /// One `/v1/map/stops` row as Nearby and the stops around you list it: whether it's rail, the id its board is asked
    /// with (a rail stop's station, `parentId`, else its own id: as before) and the key its platforms are grouped by
    /// (`nearKey` for a stop with a German station in its id, so a Berlin station's VBB, DELFI and other copies are one
    /// row; any other stop's key is its board id, exactly as before).
    static func nearRow(id: String, parentId: String?, modes: [String]) -> (rail: Bool, board: String, key: String) {
        let rail: Bool = isRail(modes: modes, id: id)
        let board: String = rail ? (parentId ?? id) : id
        let key: String = germanStation(id) != nil ? nearKey(id: id, parentId: parentId, modes: modes) : board
        return (rail, board, key)
    }
}
