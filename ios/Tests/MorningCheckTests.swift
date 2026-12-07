import XCTest

/// (0.54.11, Android 0.21.13 `MorningCheckTest`) the morning trip check against docs/morning-check-vectors.json.
final class MorningCheckTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "morning-check-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/morning-check-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any])
    }

    private func num(_ c: [String: Any], _ k: String) -> Double? { (c[k] as? NSNumber)?.doubleValue }

    /// Seconds after midnight as "07:43" (UTC).
    private func hhmm(_ t: TimeInterval) -> String {
        let m = Int(t) / 60
        return String(format: "%02d:%02d", (m / 60) % 24, m % 60)
    }

    private func ride(_ o: [String: Any]) -> MorningCheck.Ride {
        var r = MorningCheck.Ride(label: o["label"] as? String ?? "", train: o["train"] as? Bool ?? false,
                                  from: o["from"] as? String ?? "", to: o["to"] as? String ?? "",
                                  plannedDep: num(o, "plannedDep") ?? 0, dep: num(o, "dep"), plannedArr: num(o, "plannedArr") ?? 0)
        r.need = num(o, "need") ?? 0
        r.cancelled = o["cancelled"] as? Bool ?? false
        r.endsAt = o["endsAt"] as? String
        r.cut = o["cut"] as? String ?? "no"
        r.shorter = o["shorter"] as? Bool ?? false
        return r
    }

    func test_constants() {
        XCTAssertEqual(num(v, "windowStart"), MorningCheck.windowStart)
        XCTAssertEqual(num(v, "windowEnd"), MorningCheck.windowEnd)
        XCTAssertEqual(v["lateMinutes"] as? Int, MorningCheck.lateMinutes)
    }

    func test_due() throws {
        for c in try XCTUnwrap(v["due"] as? [[String: Any]]) {
            let got: Bool = MorningCheck.due(now: num(c, "now") ?? 0, leave: num(c, "leave") ?? 0, done: c["done"] as? Bool ?? false)
            XCTAssertEqual(got, c["want"] as? Bool, c["name"] as? String ?? "")
        }
    }

    func test_decide() throws {
        for c in try XCTUnwrap(v["decide"] as? [[String: Any]]) {
            let name: String = c["name"] as? String ?? ""
            let rides: [MorningCheck.Ride] = (c["rides"] as? [[String: Any]] ?? []).map(ride)
            let instead: MorningCheck.Instead? = (c["instead"] as? [String: Any]).map {
                MorningCheck.Instead(label: $0["label"] as? String ?? "", train: $0["train"] as? Bool ?? false, dep: num($0, "dep") ?? 0)
            }
            let got: MorningCheck.Warning? = MorningCheck.decide(rides, instead: instead, hhmm: hhmm)
            guard let want = c["want"] as? [String: Any] else {
                XCTAssertNil(got, name)
                continue
            }
            let w = try XCTUnwrap(got, name)
            XCTAssertEqual(w.kind.rawValue, want["kind"] as? String, name)
            XCTAssertEqual(w.title, want["title"] as? String, name)
            XCTAssertEqual(w.also, want["also"] as? [String] ?? [], name)
        }
    }

    func test_place() {
        XCTAssertEqual(MorningCheck.place("Eindhoven Centraal"), "Eindhoven")
        XCTAssertEqual(MorningCheck.place("Veghel, Busstation"), "Veghel")
        XCTAssertEqual(MorningCheck.place("Breda"), "Breda")
    }

    func test_body() {
        XCTAssertEqual(MorningCheck.body(.init(kind: .late, title: "x", also: [])), "Morning check of your trip to school.")
        XCTAssertEqual(MorningCheck.body(.init(kind: .late, title: "x", also: ["a", "b"])), "Also: a. b.")
    }
}
