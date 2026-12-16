import CryptoKit
import Foundation

/// (0.42.23) Live links stay fresh while you stand still. In the background the ride's network tick came only with a
/// location fix, and waiting on a platform brings few (a 50 m filter, rough GPS): the page went from "12 s" to "2 min".
/// Now, while a live link or friends sharing is on, the trip's own timer brings the tick when no fix did (`tick`), and
/// what goes out is the whole state when the trip changed, else a small heartbeat (`decide`; relay `/live/v1/beat`).
/// Android's `LiveBeat.kt`; both check docs/live-heartbeat-vectors.json. Pure: plain values only.
enum LiveBeat {
    /// Something goes out at least this often while a trip runs and a link is shared.
    static let every: TimeInterval = 45
    /// Never within this of the last put or heartbeat (the relay takes one every 5 s).
    static let minGap: TimeInterval = 6
    /// The ride's network tick (`RideTick.every`).
    static let tickEvery: TimeInterval = 30
    /// How often the trip's timer looks (it only ticks when `tick` says so).
    static let look: TimeInterval = 15

    enum Send: String { case none, put, beat }

    /// (power P2, 1.5) The trip's timer for the tick runs only while it can tick: the trip's GPS on, no demo, a trip
    /// running (not idle, not finished) and something shared (`tick` never ticks without it). It used to wake every
    /// `look` s for every ride and return at once when nothing was shared; a share that starts or stops arms it again
    /// (`TripManager.sharingChanged`).
    static func timer(gpsOn: Bool, demo: Bool, active: Bool, sharing: Bool) -> Bool {
        gpsOn && !demo && active && sharing
    }

    /// The ride's network tick without a fix: a trip runs, something is shared, and the last tick is `tickEvery` old.
    static func tick(running: Bool, sharing: Bool, lastTick: Date?, now: Date) -> Bool {
        guard running, sharing else { return false }
        guard let lastTick else { return true }
        let gap: TimeInterval = now.timeIntervalSince(lastTick)
        return gap < 0 || gap >= tickEvery
    }

    /// What goes to the relay: the whole state at once when `key` changed (the stage, the leg, the platform, the
    /// delay, the vehicle), and every `every` seconds: the whole state if anything in it changed (`body`), else a
    /// heartbeat. `lastSent`: the last put or heartbeat; `lastBody`: the last put's (empty: not known, put again).
    static func decide(sharing: Bool, lastSent: Date?, lastKey: String, key: String, lastBody: String, body: String, now: Date) -> Send {
        guard sharing else { return .none }
        guard let lastSent else { return .put }
        let gap: TimeInterval = now.timeIntervalSince(lastSent)
        if gap < 0 { return .put }
        if gap < minGap { return .none }
        if key != lastKey { return .put }
        if gap < every { return .none }
        return !lastBody.isEmpty && body == lastBody ? .beat : .put
    }

    /// What changes the page at once: `LiveRules.key`, and the leg, when it leaves (to the minute), how late, and the
    /// platforms of the leg you're on.
    static func key(_ s: LiveState) -> String {
        let i: Int = s.leg ?? 0
        let l: LiveLeg? = s.legs.flatMap { i >= 0 && i < $0.count ? $0[i] : nil }
        let dep: Int = s.dep.map { Int(($0.timeIntervalSince1970 / 60).rounded(.down)) } ?? -1
        let late: Int = s.late ?? -1
        let a: String = LiveRules.key(s)
        let b: String = "|\(s.leg ?? -1)|\(dep)|\(late)|\(l?.depPlatform ?? "")|\(l?.arrPlatform ?? "")|\(l?.late ?? -1)"
        return a + b
    }

    /// A fingerprint of the state without when it was written (SHA-256 of its JSON, 32 hex): two states with the same
    /// body show the same page. Empty when it can't be written.
    static func body(_ s: LiveState) -> String {
        var c: LiveState = s
        c.t = Date(timeIntervalSince1970: 0)
        guard let d = try? FriendJSON.encoder.encode(c) else { return "" }
        let h: [UInt8] = Array(SHA256.hash(data: d)).prefix(16).map { $0 }
        return h.map { String(format: "%02x", $0) }.joined()
    }
}
