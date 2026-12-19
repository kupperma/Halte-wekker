import XCTest

/// (improve C3) `SingleFlight`, the NS board's one request per station: shared work, and no caller waiting longer than
/// its own bound (the flaw power D14 took the earlier shared task out for).
final class SingleFlightTests: XCTestCase {
    /// A thread-safe note of what the work saw.
    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        func cancel() { lock.lock(); cancelled = true; lock.unlock() }
        var wasCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    }

    private static func slow(_ seconds: Double, _ value: Int, seen: Seen? = nil) -> @Sendable () async -> Int {
        { () async -> Int in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if Task.isCancelled { seen?.cancel(); return -1 }
            return value
        }
    }

    func test_twoJoinsRunTheWorkOnce() async throws {
        let f = SingleFlight<Int>()
        async let a = f.run("k", work: Self.slow(0.3, 7))
        async let b = f.run("k", work: Self.slow(0.3, 8))
        let (x, y) = try await (a, b)
        XCTAssertEqual(x, y, "one answer for both")
        XCTAssertTrue(x == 7 || x == 8)
        XCTAssertEqual(f.started, 1)
        XCTAssertEqual(f.inFlight, 0)
    }

    func test_otherKeysRunApart() async throws {
        let f = SingleFlight<Int>()
        async let a = f.run("a", work: Self.slow(0.1, 1))
        async let b = f.run("b", work: Self.slow(0.1, 2))
        let (x, y) = try await (a, b)
        XCTAssertEqual(x, 1)
        XCTAssertEqual(y, 2)
        XCTAssertEqual(f.started, 2)
    }

    /// A caller under its own bound stops waiting at its bound, not at the work's end.
    func test_boundedCallerStopsAtItsBound() async {
        let f = SingleFlight<Int>()
        let t0 = Date()
        let r: Int? = await Net.within(0.2) { (try? await f.run("k", work: Self.slow(5, 1))) ?? -2 }
        XCTAssertNil(r)
        XCTAssertLessThan(Date().timeIntervalSince(t0), 2, "it did not wait the 5 s")
    }

    func test_allCallersGoneStopsTheWork() async throws {
        let f = SingleFlight<Int>()
        let seen = Seen()
        let t = Task { try await f.run("k", work: Self.slow(5, 1, seen: seen)) }
        try await Task.sleep(nanoseconds: 100_000_000)
        t.cancel()
        let r = await t.result
        if case .success = r { XCTFail("a cancelled caller gets CancellationError") }
        for _ in 0..<40 where !seen.wasCancelled { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(seen.wasCancelled, "the work stopped with nobody waiting")
        XCTAssertEqual(f.inFlight, 0)
    }

    func test_oneCancelledOtherStillGetsTheAnswer() async throws {
        let f = SingleFlight<Int>()
        let seen = Seen()
        let first = Task { try await f.run("k", work: Self.slow(2, 9, seen: seen)) }
        try await Task.sleep(nanoseconds: 50_000_000)
        let second = Task { try await f.run("k", work: Self.slow(2, 10)) }
        try await Task.sleep(nanoseconds: 50_000_000)
        let t0 = Date()
        first.cancel()
        let r1 = await first.result
        XCTAssertLessThan(Date().timeIntervalSince(t0), 1, "the cancelled one stopped at once")
        if case .success = r1 { XCTFail("the cancelled caller gets CancellationError") }
        let v = try await second.value
        XCTAssertEqual(v, 9, "the other one gets the shared answer")
        XCTAssertFalse(seen.wasCancelled)
        XCTAssertEqual(f.started, 1)
    }

    func test_joinAfterTheEndStartsNewWork() async throws {
        let f = SingleFlight<Int>()
        let a = try await f.run("k", work: Self.slow(0.05, 1))
        let b = try await f.run("k", work: Self.slow(0.05, 2))
        XCTAssertEqual(a, 1)
        XCTAssertEqual(b, 2)
        XCTAssertEqual(f.started, 2)
    }

    /// The NS pause as before: no answer in time or a cancelled caller (-1) 2 minutes, not down; anything else 10, down.
    func test_nsPause() {
        XCTAssertEqual(NSBoardPause.after(status: -1).pause, 120)
        XCTAssertFalse(NSBoardPause.after(status: -1).down)
        XCTAssertEqual(NSBoardPause.after(status: 500).pause, 600)
        XCTAssertTrue(NSBoardPause.after(status: 500).down)
        XCTAssertTrue(NSBoardPause.after(status: 200).down, "an answer that isn't a board")
        XCTAssertTrue(NSBoardPause.after(status: 0).down)
    }
}
