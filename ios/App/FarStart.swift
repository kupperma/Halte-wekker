import Foundation

/// (0.54.3, Android 0.21.3 `FarStart`) Field: "I'm on it" with no bus or train found, far from the stop (f925c2b0 on
/// Android 0.19.1; our own install on 0.54.0, "Go hand · no vehicle yet · its stop 19480 m from you"), started a ride
/// that woke you for nothing. A start by hand with no vehicle it knows you're on, more than `far` from the ride's first
/// stop, asks first: "Start anyway" or "Not now". The BoardAsk flow (its bus near you, one you picked from the list) and
/// the ride's own "I'm on it" don't ask. Plain values, tested in `FarStartTests`.
enum FarStart {
    static let far = 1000.0
    static let yes = "Start anyway"
    static let no = "Not now"

    /// Ask first: no vehicle known, not said already, its stop known to be more than `far` from you.
    static func asks(stopMetres: Double?, vehicleKnown: Bool, sure: Bool) -> Bool {
        guard !sure, !vehicleKnown, let m = stopMetres, m.isFinite else { return false }
        return m > far
    }

    /// "19 km", "9.5 km": tenths below 10 km, whole km above.
    static func km(_ m: Double) -> String {
        let k: Double = m / 1000
        if k < 10 { return "\((k * 10).rounded() / 10) km" }
        return "\(Int(k.rounded())) km"
    }

    static func title(_ m: Double) -> String { "You’re \(km(m)) from the stop" }

    static func body(what: String, stop: String) -> String {
        "It hasn’t seen you on \(what) yet. Start the ride from \(stop) anyway? It wakes you for your stop by your location."
    }
}
