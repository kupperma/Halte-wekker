import XCTest

/// (0.52.x) What to wear's Now (`WearNow`): the current trip, the options Now | Out | Back, the picker, the header and
/// the part of a trip still ahead, against docs/wear-now-vectors.json (as Android's `WearNowTest`).
final class WearNowTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "wear-now-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/wear-now-vectors.json")
        let d = try Data(contentsOf: url)
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    private func int(_ x: Any?) -> Int { (x as? NSNumber)?.intValue ?? 0 }
    private func list(_ k: String) -> [[String: Any]] { (v[k] as? [[String: Any]]) ?? [] }
    private func ref(_ x: Any?) -> WearNow.Ref? {
        guard let o = x as? [String: Any] else { return nil }
        return WearNow.Ref(id: o["id"] as? String ?? "", toHome: o["toHome"] as? Bool ?? false, leave: int(o["leave"]))
    }

    func test_current() {
        XCTAssertFalse(list("current").isEmpty)
        for c in list("current") {
            let trips: [WearNow.Candidate] = ((c["trips"] as? [[String: Any]]) ?? []).map {
                WearNow.Candidate(id: $0["id"] as? String ?? "", source: WearNow.Source(rawValue: $0["source"] as? String ?? "") ?? .planned,
                                  leave: int($0["leave"]), end: int($0["end"]), toHome: $0["toHome"] as? Bool ?? false)
            }
            let got: String? = WearNow.current(trips, now: int(c["now"]))?.id
            XCTAssertEqual(got, c["want"] as? String, c["name"] as? String ?? "")
        }
    }

    func test_options() {
        XCTAssertFalse(list("options").isEmpty)
        for c in list("options") {
            let got: [String] = WearNow.options(now: ref(c["now"]), out: ref(c["out"]), back: ref(c["back"])).map(\.rawValue)
            XCTAssertEqual(got, c["want"] as? [String] ?? [], c["name"] as? String ?? "")
        }
    }

    func test_picker() {
        for c in list("picker") { XCTAssertEqual(WearNow.picker(int(c["count"])), c["want"] as? Bool) }
    }

    func test_lead() {
        for c in list("lead") {
            let got: String = WearNow.lead(toHome: c["toHome"] as? Bool ?? false, dest: c["dest"] as? String ?? "", leave: int(c["leave"]),
                                           arrive: int(c["arrive"]), now: int(c["now"]))
            XCTAssertEqual(got, c["want"] as? String)
        }
    }

    func test_trim() {
        for c in list("trim") {
            let legs: [(dep: Int, arr: Int)] = ((c["legs"] as? [[Any]]) ?? []).map { (dep: int($0[0]), arr: int($0[1])) }
            let got = WearNow.trim(legs: legs, start: int(c["start"]), now: int(c["now"]))
            let w = c["want"] as? [String: Any] ?? [:]
            let name: String = c["name"] as? String ?? ""
            XCTAssertEqual(got.from, int(w["from"]), name)
            XCTAssertEqual(got.start, int(w["start"]), name)
            XCTAssertEqual(got.walk, w["walk"] as? Bool, name)
        }
    }
}
