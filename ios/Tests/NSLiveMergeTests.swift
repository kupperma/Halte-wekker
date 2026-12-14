import XCTest

/// 0.42.8: NS's live board merged into a station's ways (`Transit.nsLive` → `NSLiveMerge`), against
/// docs/ns-live-vectors.json (the same as Android's `NSLiveMergeTest`). Minutes after a fixed now.
final class NSLiveMergeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ m: Double) -> Date { now.addingTimeInterval(m * 60) }

    private func cases() throws -> [[String: Any]] {
        let url = Bundle(for: Self.self).url(forResource: "ns-live-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/ns-live-vectors.json")
        let o = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        return (o?["cases"] as? [[String: Any]]) ?? []
    }

    private func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }

    private func leg(_ l: [String: Any]) -> NSLiveMerge.Leg {
        NSLiveMerge.Leg(tripId: l["tripId"] as? String ?? "", num: l["num"] as? String ?? "", train: l["train"] as? Bool ?? false,
                        departure: at(num(l["dep"]) ?? 0), scheduledDeparture: at(num(l["schedDep"]) ?? 0),
                        arrival: at(num(l["arr"]) ?? 0), scheduledArrival: at(num(l["schedArr"]) ?? 0),
                        live: l["live"] as? Bool ?? false, toStop: l["to"] as? String ?? "", walkBefore: Int(num(l["walk"]) ?? 0))
    }

    func test_vectors() throws {
        let all = try cases()
        XCTAssertFalse(all.isEmpty)
        for c in all {
            let name = c["name"] as? String ?? ""
            let board: [NSLiveMerge.Dep] = ((c["board"] as? [[String: Any]]) ?? []).map { b in
                NSLiveMerge.Dep(num: b["num"] as? String ?? "", planned: num(b["planned"]).map(at), actual: num(b["actual"]).map(at))
            }
            let ways: [NSLiveMerge.Way] = ((c["ways"] as? [[String: Any]]) ?? []).map { w in
                let legs: [NSLiveMerge.Leg] = ((w["legs"] as? [[String: Any]]) ?? []).map(leg)
                return NSLiveMerge.Way(start: at(num(w["start"]) ?? 0), end: at(num(w["end"]) ?? 0), legs: legs)
            }
            let got: [NSLiveMerge.Way?] = NSLiveMerge.apply(ways, board: board, asOf: now, answered: nil, now: now)
            let want: [[String: Any]] = (c["out"] as? [[String: Any]]) ?? []
            XCTAssertEqual(got.count, want.count, name)
            for (w, g) in zip(want, got) {
                guard (w["kept"] as? Bool) == true else { XCTAssertNil(g, name); continue }
                guard let g else { XCTFail(name); continue }
                XCTAssertEqual(g.start, at(num(w["start"]) ?? -1), name)
                XCTAssertEqual(g.end, at(num(w["end"]) ?? -1), name)
                let deps: [Date] = ((w["deps"] as? [NSNumber]) ?? []).map { at($0.doubleValue) }
                let arrs: [Date] = ((w["arrs"] as? [NSNumber]) ?? []).map { at($0.doubleValue) }
                XCTAssertEqual(g.legs.map(\.departure), deps, name)
                XCTAssertEqual(g.legs.map(\.arrival), arrs, name)
                XCTAssertEqual(g.legs.map(\.live), (w["live"] as? [Bool]) ?? [], name)
            }
        }
    }
}
