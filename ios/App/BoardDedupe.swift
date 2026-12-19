import Foundation

/// (improve B16) A German board lists some trains twice: the same RE comes from the VBB feed and from DELFI, with the
/// train number written "3739" and "003739". Shown once: a DELFI row goes when a row of another German feed has the same
/// German station (`StopRail.germanStation`, both known), the same line, the same planned time and the same train number
/// (as a number, both known); the row with live times stays, and with both or neither live the other feed's row stays. A
/// field missing, a Dutch or Belgian row: always shown. Display only: never in parsing, the change list, the matchers or
/// Plan. The same rule as Android's `BoardDedupe`, docs/improve1-vectors.json `boardDedupe`.
enum BoardDedupe {
    struct Row: Equatable, Sendable {
        let tripId: String
        let stationId: String
        let line: String
        let scheduled: Double
        let tripShort: String?
        let realTime: Bool
    }

    private static let delfi = "de-DELFI"

    private static func number(_ s: String?) -> Int64? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, t.count <= 12,
              t.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int64(t)
    }

    private static func same(_ a: Row, _ b: Row) -> Bool {
        guard let sa = StopRail.germanStation(a.stationId), let sb = StopRail.germanStation(b.stationId), sa == sb else { return false }
        let la: String = a.line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let lb: String = b.line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !la.isEmpty, la == lb else { return false }
        guard a.scheduled.isFinite, a.scheduled == b.scheduled else { return false }
        guard let na = number(a.tripShort) else { return false }
        return na == number(b.tripShort)
    }

    /// The rows to show, as their indices in `rows`, in order.
    static func keep(_ rows: [Row]) -> [Int] {
        var gone = [Bool](repeating: false, count: rows.count)
        for (i, d) in rows.enumerated() {
            if gone[i] || LineLabel.feed(d.tripId) != delfi { continue }
            guard let j = rows.indices.first(where: { j in
                let f: String? = LineLabel.feed(rows[j].tripId)
                return j != i && !gone[j] && f != nil && f!.hasPrefix("de-") && f != delfi && same(d, rows[j])
            }) else { continue }
            if d.realTime && !rows[j].realTime { gone[j] = true } else { gone[i] = true }
        }
        return rows.indices.filter { !gone[$0] }
    }

    /// The items to show, deduplicated by `keep` through `row` (nil: never dropped).
    static func shown<T>(_ items: [T], row: (T) -> Row?) -> [T] {
        let rows: [Row?] = items.map(row)
        guard rows.contains(where: { $0.map { LineLabel.feed($0.tripId) == delfi } ?? false }) else { return items }
        let idx: [(index: Int, row: Row)] = rows.enumerated().compactMap { e in e.element.map { (index: e.offset, row: $0) } }
        let kept: Set<Int> = Set(keep(idx.map(\.row)).map { idx[$0].index })
        return items.enumerated().filter { rows[$0.offset] == nil || kept.contains($0.offset) }.map(\.element)
    }
}
