import XCTest

/// (0.52.5) "I'm on this bus", one tap: what the dock asks and the short list, against docs/board-ask-vectors.json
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
    /// (travel S3a, the S2b review's dock-11 parity with Android `BoardAskTest.boardingAnotherLineAsksWhichOne`, the F18
    /// shape) Docked to the 305; a live bus 2 (no position near you) is the gate's boarding vehicle while the status reads
    /// "On the 2? Checking…": the dock asks which one with the 2 first, never "On the 305 now? Yes, I'm on it", also with the
    /// 305 itself next to you. The boarding vehicle that is your own trip: the question.
    func test_boardingAnotherLineAsksWhichOne() {
        let own = BoardAsk.Vehicle(tripId: "T305-0001", line: "305", isTrain: false, headsign: "Uden")
        let two = BoardAsk.Vehicle(tripId: "T2-0002", line: "2", isTrain: false)
        var base = BoardAsk.Input(own: own, departure: 1000, now: 900)
        base.docked = true
        base.stopMetres = 120
        base.atStop = true
        base.seen = true
        base.boarding = two
        XCTAssertEqual(BoardAsk.prompt(base), .pick)
        let rows: [BoardAsk.Row] = BoardAsk.rows(base)
        XCTAssertEqual(rows.map(\.id), ["T2-0002", "T305-0001"])
        XCTAssertEqual(rows.map(\.yours), [false, true])
        XCTAssertEqual(BoardAsk.rowTitle(line: rows[0].vehicle.line, isTrain: rows[0].vehicle.isTrain, headsign: rows[0].vehicle.headsign), "Bus 2")
        // the 305 next to you as well: still which one, the 2 first
        var near = base
        var own60 = own
        own60.metres = 60
        var two250 = two
        two250.metres = 250
        near.vehicles = [own60, two250]
        XCTAssertEqual(BoardAsk.prompt(near), .pick)
        XCTAssertEqual(BoardAsk.rows(near).map(\.id), ["T2-0002", "T305-0001"])
        XCTAssertEqual(BoardAsk.rows(near)[0].vehicle.metres, 250)
        // never more than three rows, the 2 and your own among them
        var crowd = base
        crowd.vehicles = (3...6).map { BoardAsk.Vehicle(tripId: "T\($0)", line: "\($0)", isTrain: false, metres: 50.0 * Double($0)) }
        XCTAssertEqual(BoardAsk.rows(crowd).map(\.id), ["T2-0002", "T3", "T305-0001"])
        // the gate boards your own trip: the question, as before
        var mine = base
        mine.boarding = own
        XCTAssertEqual(BoardAsk.prompt(mine), .confirm)
        // no boarding vehicle given (the chosen page): as before
        var none = base
        none.boarding = nil
        XCTAssertEqual(BoardAsk.prompt(none), .confirm)
        // not seen (the gate dropped it): the vehicle alone changes nothing
        var unseen = base
        unseen.seen = false
        unseen.vehicles = [own60]
        XCTAssertEqual(BoardAsk.prompt(unseen), .confirm)
    }
}
