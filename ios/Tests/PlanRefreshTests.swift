import XCTest

/// (travel S8a, plan-5, SPEC 4.14) Plan refreshes while it is open: the stores are re-read on the screen's existing
/// 15 s clock (a plan event with the metres moved), and the planner is asked again when the frame says it is due (2 min
/// since the last answer, or a move of 150 m: `PlanRefresh.due`, tc-plan-vectors.json refreshDue), never sooner than a
/// minute after the host's last ask (`PlanRefresh.ask`). The host test of plan-5 in tc-claims.json.
final class PlanRefreshTests: XCTestCase {
    private let t0: Double = 1_797_000_000

    func test_reaskEvery2minOr150m() {
        // never asked: ask
        XCTAssertTrue(PlanRefresh.due(lastAsk: nil, now: t0, moved: nil))
        // by time: not before 2 min without a move, then yes
        XCTAssertFalse(PlanRefresh.due(lastAsk: t0, now: t0 + 15, moved: 0))
        XCTAssertFalse(PlanRefresh.due(lastAsk: t0, now: t0 + 119, moved: 20))
        XCTAssertTrue(PlanRefresh.due(lastAsk: t0, now: t0 + 120, moved: 20))
        XCTAssertTrue(PlanRefresh.due(lastAsk: t0, now: t0 + 135, moved: nil))
        // by a move: 150 m or more
        XCTAssertTrue(PlanRefresh.due(lastAsk: t0, now: t0 + 30, moved: 150))
        XCTAssertFalse(PlanRefresh.due(lastAsk: t0, now: t0 + 75, moved: 149))
        // no position now: only time counts
        XCTAssertFalse(PlanRefresh.due(lastAsk: t0, now: t0 + 90, moved: nil))
        // the host: a due move waits a minute after the last ask
        XCTAssertFalse(PlanRefresh.ask(due: PlanRefresh.due(lastAsk: t0, now: t0 + 45, moved: 400), lastAsk: t0, now: t0 + 45))
        XCTAssertTrue(PlanRefresh.ask(due: PlanRefresh.due(lastAsk: t0, now: t0 + 60, moved: 400), lastAsk: t0, now: t0 + 60))
    }

    /// The scenario of plan-5 through the core: Plan in front for 5 min, a re-read every 15 s, a 200 m move after 50 s:
    /// one ask on the move (at the first tick a minute after the first ask), then by time only, at most one ask per 2 min.
    func test_fiveMinutesOpen() {
        var s = TC.State()
        let rows: [TC.PlanIn.Row] = [TC.PlanIn.Row(id: "A", start: t0 + 600, arrive: t0 + 3000, dep: t0 + 900, live: true,
                                                   metres: 100)]
        _ = TC.step(&s, .plan(TC.PlanIn(t: t0, rows: rows, moved: 0, tz: 3600)))
        var last: Double = t0
        var asks: [Double] = []
        var tick: Double = t0 + 15
        while tick <= t0 + 300 {
            let moved: Double = tick >= t0 + 50 && asks.isEmpty ? 200 : 0
            let f = TC.step(&s, .plan(TC.PlanIn(t: tick, moved: moved, tz: 3600)))
            if PlanRefresh.ask(due: f.frame.plan?.askDue ?? false, lastAsk: last, now: tick) {
                asks.append(tick)
                last = tick
                _ = TC.step(&s, .plan(TC.PlanIn(t: tick, rows: rows, moved: 0, tz: 3600)))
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
        XCTAssertTrue(view.contains("await model.refresh(here: near.position, ask: ask)"))
        XCTAssertEqual(view.components(separatedBy: "Task.sleep(nanoseconds: 15_000_000_000)").count - 1, 1, "one clock")
        let model = SourceScan.code(try TravelFiles.source("ios/App/PlanTrip.swift"))
        XCTAssertTrue(model.contains("guard PlanRefresh.ask(due: due, lastAsk: lastAsk?.timeIntervalSince1970"))
        XCTAssertTrue(model.contains("await run(here: here, quiet: true)"))
        XCTAssertTrue(model.contains("Transit.planChecked(from: a, to: b, modes: m, at: at, count: n, maxTransfers: 4, arriveBy: arriveBy)"))
    }

    /// (S8a review) The review's case: the user drags the chart to later times (a later page on its way, a few seconds on
    /// weak 5G) and the 15 s clock's quiet re-ask is due. The quiet ask keeps the question: the page still counts when it
    /// comes, so its loading mark is cleared by the page itself (no skeleton rows and a disabled Later for the rest of the
    /// question). A new question or Clear drops it, and then its loading mark goes back unless a newer page is on its way.
    func test_rounds() {
        var r = PlanRounds()
        let first: PlanRounds.Main = r.ask(quiet: false)
        XCTAssertTrue(r.current(first))
        let page: PlanRounds.Page = r.askPage()
        let quiet: PlanRounds.Main = r.ask(quiet: true)
        XCTAssertTrue(r.current(question: page.question), "a quiet re-ask keeps the page")
        XCTAssertFalse(r.current(first), "the older main answer goes unused")
        XCTAssertTrue(r.current(quiet))
        // another way asked for the same question (askVias) counts as well
        XCTAssertTrue(r.current(question: first.question))
        // a new question drops the page and the quiet answer; the page puts its loading mark back (no newer page)
        let second: PlanRounds.Main = r.ask(quiet: false)
        XCTAssertFalse(r.current(question: page.question))
        XCTAssertTrue(r.ownsLoading(page))
        XCTAssertFalse(r.current(quiet))
        XCTAssertTrue(r.current(second))
        // a newer page asked since: the old one leaves the loading mark to it
        let newer: PlanRounds.Page = r.askPage()
        XCTAssertFalse(r.ownsLoading(page))
        XCTAssertTrue(r.ownsLoading(newer))
        // Clear (or a refresh that found no trips) drops every answer on its way
        r.drop()
        XCTAssertFalse(r.current(second))
        XCTAssertFalse(r.current(question: newer.question))
        XCTAssertTrue(r.ownsLoading(newer))
    }

    /// (S8a review) The clock runs only while the app is in front, and while a ride runs it re-reads without asking: Plan
    /// left open under a locked phone on a bus asks the planner nothing.
    func test_gate() throws {
        XCTAssertTrue(PlanRefresh.ticks(active: true))
        XCTAssertFalse(PlanRefresh.ticks(active: false))
        XCTAssertTrue(PlanRefresh.asks(riding: false))
        XCTAssertFalse(PlanRefresh.asks(riding: true))
        let view = SourceScan.code(try TravelFiles.source("ios/App/PlanResultsView.swift"))
        XCTAssertTrue(view.contains("@Environment(\\.scenePhase) private var scene"))
        XCTAssertTrue(view.contains(".task(id: refreshKey)"))
        XCTAssertTrue(view.contains("guard PlanRefresh.ticks(active: scene == .active) else { return }"))
        XCTAssertTrue(view.contains("let ask: Bool = PlanRefresh.asks(riding: riding)"))
        let refresh: Range<String.Index> = try XCTUnwrap(view.range(of: "await model.refresh("))
        let gate: Range<String.Index> = try XCTUnwrap(view.range(of: "guard PlanRefresh.ticks(active: scene == .active)"))
        XCTAssertLessThan(gate.lowerBound, refresh.lowerBound, "the refresh sits behind the scenePhase check")
        let model = SourceScan.code(try TravelFiles.source("ios/App/PlanTrip.swift"))
        XCTAssertTrue(model.contains("riding: trip.phase != .idle"))
        XCTAssertTrue(model.contains("guard ask else { return }"))
        // the answers that still count, by `PlanRounds` (no bare round counter)
        XCTAssertTrue(model.contains("rounds.ask(quiet: quiet)"))
        XCTAssertTrue(model.contains("rounds.askPage()"))
        XCTAssertTrue(model.contains("if rounds.ownsLoading(ticket) { moreAsked = nil; moreLoading = false }"))
        XCTAssertFalse(model.contains("round += 1") || model.contains("mine == round"))
    }
}
