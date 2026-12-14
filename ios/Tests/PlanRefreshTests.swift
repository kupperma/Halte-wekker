import XCTest

/// (travel S8a, plan-5, SPEC 4.14) Plan refreshes while it is open: the stores are re-read on the screen's existing
/// 15 s clock, and the planner is asked again at most every 2 min, or on a move of 150 m (never sooner than a minute
/// after the last ask). `PlanRefresh.due` is the extracted pure rule; the host test of plan-5 in tc-claims.json.
final class PlanRefreshTests: XCTestCase {
    private let t0: Double = 1_797_000_000

    func test_reaskEvery2minOr150m() {
        // never asked: ask
        XCTAssertTrue(PlanRefresh.due(lastAsk: nil, lastPlace: false, now: t0, metresMoved: nil))
        // by time: not before 2 min without a move, then yes
        XCTAssertFalse(PlanRefresh.due(lastAsk: t0, lastPlace: true, now: t0 + 15, metresMoved: 0))
        XCTAssertFalse(PlanRefresh.due(lastAsk: t0, lastPlace: true, now: t0 + 119, metresMoved: 20))
        XCTAssertTrue(PlanRefresh.due(lastAsk: t0, lastPlace: true, now: t0 + 120, metresMoved: 20))
        XCTAssertTrue(PlanRefresh.due(lastAsk: t0, lastPlace: false, now: t0 + 135, metresMoved: nil))
        // by a move: 150 m or more, a minute after the last ask at the soonest
        XCTAssertFalse(PlanRefresh.due(lastAsk: t0, lastPlace: true, now: t0 + 45, metresMoved: 400))
        XCTAssertTrue(PlanRefresh.due(lastAsk: t0, lastPlace: true, now: t0 + 60, metresMoved: 150))
        XCTAssertFalse(PlanRefresh.due(lastAsk: t0, lastPlace: true, now: t0 + 75, metresMoved: 149))
        XCTAssertFalse(PlanRefresh.due(lastAsk: t0, lastPlace: true, now: t0 + 75, metresMoved: .nan))
        // no position now: only time counts
        XCTAssertFalse(PlanRefresh.due(lastAsk: t0, lastPlace: true, now: t0 + 90, metresMoved: nil))
    }

    /// The scenario of plan-5: Plan in front for 5 min, re-read every 15 s, a 200 m move after 50 s: one ask on the
    /// move (at the first tick a minute after the first ask), then by time only, so at most one ask per 2 min after it.
    func test_fiveMinutesOpen() {
        var last: Double = t0
        var asks: [Double] = []
        var tick: Double = t0 + 15
        while tick <= t0 + 300 {
            let moved: Double = tick >= t0 + 50 && asks.isEmpty ? 200 : 0
            if PlanRefresh.due(lastAsk: last, lastPlace: true, now: tick, metresMoved: moved) {
                asks.append(tick)
                last = tick
            }
            tick += PlanRefresh.reread
        }
        XCTAssertEqual(asks.first, t0 + 60, "the move asks at the first tick a minute after the first ask")
        for (a, b) in zip(asks, asks.dropFirst()) { XCTAssertGreaterThanOrEqual(b - a, 120, "at most every 2 min by time") }
        XCTAssertEqual(asks.count, 3)
    }

    /// The host runs it on the screen's existing 15 s clock (no new timer) through `PlanTripModel.refresh`, which asks
    /// the same question quietly (`run(here:quiet:)`: the urgent lane through the Transitous limiter and `PlanMemo`).
    func test_hostPaths() throws {
        let view = SourceScan.code(try TravelFiles.source("ios/App/PlanResultsView.swift"))
        XCTAssertTrue(view.contains("await model.refresh(here: near.position)"))
        XCTAssertEqual(view.components(separatedBy: "Task.sleep(nanoseconds: 15_000_000_000)").count - 1, 1, "one clock")
        let model = SourceScan.code(try TravelFiles.source("ios/App/PlanTrip.swift"))
        XCTAssertTrue(model.contains("guard PlanRefresh.due(lastAsk: lastAsk?.timeIntervalSince1970"))
        XCTAssertTrue(model.contains("await run(here: here, quiet: true)"))
        XCTAssertTrue(model.contains("Transit.planChecked(from: a, to: b, modes: m, at: at, count: n, maxTransfers: 4, arriveBy: arriveBy)"))
    }
}
