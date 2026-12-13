import XCTest

/// (travel S5, live-3, SPEC 4.11) One failed OVapi trip-updates fetch no longer drops the whole feed: the last good one
/// is kept with its own time (`TripUpdatesKeep`), live while that time is within OVapi's limit, read at most 900 s.
final class TripUpdatesKeepTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_797_000_000)
    private let feed = Data([1, 2, 3])

    /// VECTORS-PLAN 5.1 row 39: the feed ok at t0, fails at t0+60: the times are kept with asOf t0; live until t0+300,
    /// then not live; nothing after t0+900.
    func test_failureKeepsLastGood() {
        let good = TripUpdatesKeep.keep(.init(), fetched: feed, now: t0)
        XCTAssertEqual(good, TripUpdatesKeep.Kept(data: feed, asOf: t0, fresh: true))
        let failed = TripUpdatesKeep.keep(good, fetched: nil, now: t0.addingTimeInterval(60))
        XCTAssertEqual(failed.data, feed, "a failed fetch keeps the last good feed")
        XCTAssertEqual(failed.asOf, t0, "with its own time: it ages, it is not made new")
        XCTAssertFalse(failed.fresh)
        XCTAssertEqual(TripUpdatesKeep.usable(failed, now: t0.addingTimeInterval(60)), feed)
        XCTAssertTrue(TripUpdatesKeep.live(asOf: t0, now: t0.addingTimeInterval(300)), "live up to OVapi's 300 s")
        XCTAssertFalse(TripUpdatesKeep.live(asOf: t0, now: t0.addingTimeInterval(301)))
        let twice = TripUpdatesKeep.keep(failed, fetched: nil, now: t0.addingTimeInterval(180))
        XCTAssertEqual(twice.asOf, t0, "a second failure keeps the same time")
        XCTAssertEqual(TripUpdatesKeep.usable(twice, now: t0.addingTimeInterval(900)), feed)
        XCTAssertNil(TripUpdatesKeep.usable(twice, now: t0.addingTimeInterval(901)), "older than 900 s: gone")
    }

    /// A good fetch after a failure replaces the kept feed and its time.
    func test_goodAfterFailureReplaces() {
        let failed = TripUpdatesKeep.keep(TripUpdatesKeep.keep(.init(), fetched: feed, now: t0), fetched: nil,
                                          now: t0.addingTimeInterval(60))
        let newer = Data([9])
        let back = TripUpdatesKeep.keep(failed, fetched: newer, now: t0.addingTimeInterval(120))
        XCTAssertEqual(back, TripUpdatesKeep.Kept(data: newer, asOf: t0.addingTimeInterval(120), fresh: true))
    }

    /// Nothing kept before the first good fetch: a failure keeps nothing.
    func test_nothingBeforeTheFirstGood() {
        let failed = TripUpdatesKeep.keep(.init(), fetched: nil, now: t0)
        XCTAssertNil(failed.data)
        XCTAssertNil(TripUpdatesKeep.usable(failed, now: t0))
    }
}
