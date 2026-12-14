import XCTest

/// (travel S8b, live-15) After a long gap in the background the app holds its feed's last answer from before the gap: its
/// time and its last good fetch look half an hour old. "Live feed down" is judged only from a fetch that came back since
/// the app came back to the front. And the pin drawn by the vehicle's own GPS switches at 180 s on the way out and at
/// 150 s on the way back, so a feed whose fixes come about three minutes apart no longer flips it at the edge.
final class LiveReasonResumeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 7_000_000)

    private func input(failures: Int, lastOKAge: TimeInterval?, feedAge: TimeInterval?, asked: Bool) -> LiveReason.Input {
        var x = LiveReason.Input(on: true, inFeed: true, failures: failures, lastOKAge: lastOKAge, feedAge: feedAge,
                                 firstDeparture: now.addingTimeInterval(-300), now: now)
        x.askedSinceResume = asked
        return x
    }

    func test_resumeNotFeedDown() {
        // back after 30 minutes: the feed's time and its last good fetch are from before the gap
        let stale = input(failures: 0, lastOKAge: 1800, feedAge: 1800, asked: false)
        XCTAssertEqual(LiveReason.pick(stale), .noGPS, "pre-resume feed time is not judged")
        let failed = input(failures: 2, lastOKAge: 1800, feedAge: 1800, asked: false)
        XCTAssertEqual(LiveReason.pick(failed), .noGPS, "pre-resume failures are not judged")
        // once a fetch came back since the resume, the feed is judged as before
        let staleNow = input(failures: 0, lastOKAge: 5, feedAge: 1800, asked: true)
        XCTAssertEqual(LiveReason.pick(staleNow), .feedDown)
        let failedNow = input(failures: 2, lastOKAge: 1800, feedAge: nil, asked: true)
        XCTAssertEqual(LiveReason.pick(failedNow), .feedDown)
        let goodNow = input(failures: 0, lastOKAge: 5, feedAge: 30, asked: true)
        XCTAssertEqual(LiveReason.pick(goodNow), .noGPS)
        // the default keeps the shared vectors' meaning (docs/live-reason-vectors.json)
        let plain = LiveReason.Input(on: true, inFeed: true, failures: 0, lastOKAge: 5, feedAge: 1800,
                                     firstDeparture: nil, now: now)
        XCTAssertTrue(plain.askedSinceResume)
        XCTAssertEqual(LiveReason.pick(plain), .feedDown)
    }

    // MARK: the pin's edge

    private let t0 = Date(timeIntervalSince1970: 7_000_000)
    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    /// Stops every 1000 m, 2 minutes apart; your stop the last (3000 m, at 360 s).
    private var plain: [BusFusion.Stop] {
        var out: [BusFusion.Stop] = []
        for i in 0..<4 {
            let s: Double = Double(i) * 120
            let st = StopTimes(arrival: i == 0 ? nil : at(s), departure: at(s),
                               scheduledArrival: i == 0 ? nil : at(s), scheduledDeparture: at(s))
            out.append(BusFusion.Stop(metres: Double(i) * 1000, times: st))
        }
        return out
    }

    private func shown(age: Double, wasGPS: Bool) -> RealFirst.Shown {
        let fix = RealFirst.Fix(metres: 1000, at: at(120), speed: 8)
        var x = RealFirst.Input(stops: plain, fix: fix, live: true, timesAt: at(120 + age), mine: 3, now: at(120 + age))
        x.wasGPS = wasGPS
        return RealFirst.show(x)
    }

    func test_pinHysteresis() {
        XCTAssertEqual(RealFirst.fresh, 180)
        XCTAssertEqual(RealFirst.freshBack, 150)
        // drawn by its GPS: it stays so up to 180 s
        XCTAssertEqual(shown(age: 165, wasGPS: true).source, .gps)
        XCTAssertEqual(shown(age: 185, wasGPS: true).source, .byTimes)
        // not drawn by it on the last look: back only with a fix of 150 s at most
        let edge = shown(age: 165, wasGPS: false)
        XCTAssertEqual(edge.source, .byTimes)
        XCTAssertEqual(edge.why, "fix 165 s old")
        XCTAssertEqual(shown(age: 140, wasGPS: false).source, .gps)
    }
}
