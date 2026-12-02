import XCTest

/// (0.52.2) "I'm on this bus", one tap: what the dock asks and the short list, against docs/board-ask-vectors.json
/// (Android checks the same), with 2 December at 's-Hertogenbosch CS (the 306 to Veghel).
final class BoardAskVectorTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "board-ask-vectors", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/board-ask-vectors.json")
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any])
    }

    private func num(_ c: [String: Any], _ k: String) -> Double? { (c[k] as? NSNumber)?.doubleValue }
    private func flag(_ c: [String: Any], _ k: String) -> Bool { c[k] as? Bool ?? false }

    private func vehicle(_ c: [String: Any]) -> BoardAsk.Vehicle {
        BoardAsk.Vehicle(tripId: c["tripId"] as? String ?? "", line: c["line"] as? String ?? "", isTrain: flag(c, "isTrain"),
                         headsign: c["headsign"] as? String ?? "", metres: num(c, "metres"))
    }

    private func input(_ c: [String: Any]) -> BoardAsk.Input {
        let own: BoardAsk.Vehicle = vehicle(c["own"] as? [String: Any] ?? [:])
        var i = BoardAsk.Input(own: own, departure: num(c, "departure") ?? 0, now: num(c, "now") ?? 0)
        i.riding = flag(c, "riding")
        i.docked = flag(c, "docked")
        i.standing = flag(c, "standing")
        i.stopMetres = num(c, "stopMetres")
        i.atStop = flag(c, "atStop")
        i.seen = flag(c, "seen")
        i.moving = flag(c, "moving")
        i.sameKind = flag(c, "sameKind")
        i.vehicles = (c["vehicles"] as? [[String: Any]] ?? []).map(vehicle)
        return i
    }

    func test_constants() {
        XCTAssertEqual(num(v, "ownNearBus"), BoardAsk.ownNearBus)
        XCTAssertEqual(num(v, "ownNearTrain"), BoardAsk.ownNearTrain)
        XCTAssertEqual(num(v, "around"), BoardAsk.around)
        XCTAssertEqual(num(v, "stopNear"), BoardAsk.stopNear)
        XCTAssertEqual(num(v, "dueBefore"), BoardAsk.dueBefore)
        XCTAssertEqual(num(v, "dueAfter"), BoardAsk.dueAfter)
        XCTAssertEqual(num(v, "maxRows").map(Int.init), BoardAsk.maxRows)
        XCTAssertEqual(num(v, "cardNear"), BoardAsk.cardNear)
    }

    private func checkRows(_ got: [BoardAsk.Row], _ want: [[String: Any]], _ name: String) {
        XCTAssertEqual(got.map(\.id), want.map { $0["tripId"] as? String ?? "" }, name)
        XCTAssertEqual(got.map(\.yours), want.map { flag($0, "yours") }, name)
        for (g, w) in zip(got, want) where w["metres"] != nil {
            XCTAssertEqual(g.vehicle.metres, num(w, "metres"), name)
        }
    }

    func test_prompt() throws {
        for c in try XCTUnwrap(v["prompt"] as? [[String: Any]]) {
            let name = c["name"] as? String ?? ""
            let i = input(c)
            XCTAssertEqual(BoardAsk.prompt(i).rawValue, c["want"] as? String, name)
            if let r = c["rows"] as? [[String: Any]] { checkRows(BoardAsk.rows(i), r, name) }
        }
    }

    func test_rows() throws {
        for c in try XCTUnwrap(v["rows"] as? [[String: Any]]) {
            checkRows(BoardAsk.rows(input(c)), c["rows"] as? [[String: Any]] ?? [], c["name"] as? String ?? "")
        }
    }

    func test_words() throws {
        let w = try XCTUnwrap(v["words"] as? [String: Any])
        for c in try XCTUnwrap(w["question"] as? [[String: Any]]) {
            XCTAssertEqual(BoardAsk.question(line: c["line"] as? String ?? "", isTrain: flag(c, "isTrain")), c["want"] as? String)
        }
        for c in try XCTUnwrap(w["another"] as? [[String: Any]]) {
            XCTAssertEqual(BoardAsk.another(isTrain: flag(c, "isTrain")), c["want"] as? String)
        }
        XCTAssertEqual(BoardAsk.yes, w["yes"] as? String)
        XCTAssertEqual(BoardAsk.pickTitle, w["pickTitle"] as? String)
        XCTAssertEqual(BoardAsk.onThisOne, w["onThisOne"] as? String)
        XCTAssertEqual(BoardAsk.back, w["back"] as? String)
        for c in try XCTUnwrap(w["rowTitle"] as? [[String: Any]]) {
            XCTAssertEqual(BoardAsk.rowTitle(line: c["line"] as? String ?? "", isTrain: flag(c, "isTrain"), headsign: c["headsign"] as? String ?? ""),
                           c["want"] as? String)
        }
        for c in try XCTUnwrap(w["rowDetail"] as? [[String: Any]]) {
            XCTAssertEqual(BoardAsk.rowDetail(metres: num(c, "metres"), yours: flag(c, "yours")), c["want"] as? String)
        }
        for c in try XCTUnwrap(w["cardDetail"] as? [[String: Any]]) {
            XCTAssertEqual(BoardAsk.cardDetail(metres: num(c, "metres"), nextStop: c["nextStop"] as? String ?? ""), c["want"] as? String)
        }
    }

    private func key(_ s: BoardAsk.CardStart) -> String {
        switch s {
        case .docked: return "docked"
        case .next(let k): return "next:\(k)"
        case .onBoard: return "onBoard"
        case .dockedPick: return "dockedPick"
        case .none: return "none"
        }
    }

    func test_card() throws {
        for c in try XCTUnwrap(v["card"] as? [[String: Any]]) {
            let s = BoardAsk.cardStart(tripId: c["tripId"] as? String ?? "", isTrain: flag(c, "isTrain"), idle: flag(c, "idle"),
                                       metres: num(c, "metres"), dockedTrip: c["dockedTrip"] as? String, dockedTrain: flag(c, "dockedTrain"),
                                       next: c["next"] as? [String] ?? [], canPlanOnBoard: flag(c, "canPlanOnBoard"))
            XCTAssertEqual(key(s), c["want"] as? String, c["name"] as? String ?? "")
        }
    }
}
