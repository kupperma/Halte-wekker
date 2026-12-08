import Foundation

/// (0.54.23, Android 0.21.25) Who may move the home map's camera, and when. Field, 8 Dec 2026 (Breda, 0.54.22): the
/// Home chip opened its results over the street map, then the map jumped to the route, jumped again as the cards came
/// in, and back on the home it stayed zoomed out over all of Brabant and Belgium: leaving put follow-me back at the
/// plan's zoom (MapKit's follow keeps the zoom it finds), and a second chip tapped during the way back saved the plan's
/// framing as "the camera before". One rule for every automatic move, plain values, tested on both platforms against
/// docs/map-camera-vectors.json. Foundation only.
///
/// - Entering results or a plan saves the home camera (or that it followed you) once; a way back still under way is
///   what is saved, never the plan's own framing.
/// - The route is framed once, when it is known, with one animation; later inset changes, its road arriving
///   (0.54.20) or the cards growing never move it again. Another option picked by hand frames that one.
/// - A hand on the map stops every automatic move until recenter (follow-me) or another pick.
/// - Inset changes move the camera only while it follows you.
/// - Leaving: follow-me at street zoom if it followed you, else the camera you had.
enum MapCameraPolicy {
    enum Mode: String, Equatable, Sendable { case home, following, results, plan }
    enum Event: String, Equatable, Sendable { case enter, leave, gesture, insetChanged, routeArrived, pickChanged, recenter, fix }
    /// `save`: remember the home camera and stop following; `frame`: fit the route (animated, once);
    /// `restore`: the camera you had; `followStreet`: follow you again at street zoom; `follow`: keep following (the
    /// map's own recentre); `stopFollowing`: a hand moved it.
    enum Action: String, Equatable, Sendable { case none, save, frame, restore, followStreet, follow, stopFollowing }

    struct Input: Equatable, Sendable {
        var mode: Mode
        var event: Event
        /// A hand moved the map since this mode began (or since the last recenter).
        var gestured = false
        /// The route of this mode has been framed already.
        var framed = false
        /// A home camera was saved on entering.
        var hadPrevious = false
        /// The home followed you when it was saved.
        var previousFollowing = false
    }

    struct Output: Equatable, Sendable {
        let action: Action
        let gestured: Bool
        let framed: Bool
    }

    static func decide(_ i: Input) -> Output {
        let away: Bool = i.mode == .results || i.mode == .plan
        switch i.event {
        case .enter:
            return Output(action: .save, gestured: false, framed: false)
        case .routeArrived:
            guard away, !i.framed, !i.gestured else { return Output(action: .none, gestured: i.gestured, framed: i.framed) }
            return Output(action: .frame, gestured: false, framed: true)
        case .pickChanged:
            guard away else { return Output(action: .none, gestured: i.gestured, framed: i.framed) }
            return Output(action: .frame, gestured: false, framed: true)
        case .gesture:
            return Output(action: i.mode == .following ? .stopFollowing : .none, gestured: true, framed: i.framed)
        case .insetChanged, .fix:
            return Output(action: i.mode == .following ? .follow : .none, gestured: i.gestured, framed: i.framed)
        case .recenter:
            return Output(action: .followStreet, gestured: false, framed: i.framed)
        case .leave:
            let a: Action = i.previousFollowing ? .followStreet : (i.hadPrevious ? .restore : .none)
            return Output(action: a, gestured: false, framed: false)
        }
    }

    // MARK: street zoom

    /// Follow-me's camera distance in metres (iOS): the one it had, within a street's range; else the home's own.
    static let streetMin: Double = 250
    static let streetMax: Double = 4000
    static let streetDefault: Double = 1400
    static func streetDistance(_ previous: Double?) -> Double {
        guard let p = previous, p.isFinite, p > 0 else { return streetDefault }
        return min(streetMax, max(streetMin, p))
    }

    /// The same as a MapLibre zoom level (Android).
    static let streetZoomMin: Double = 13
    static let streetZoomMax: Double = 17.5
    static let streetZoomDefault: Double = 14.5
    static func streetZoom(_ previous: Double?) -> Double {
        guard let p = previous, p.isFinite, p > 0 else { return streetZoomDefault }
        return min(streetZoomMax, max(streetZoomMin, p))
    }

    // MARK: timing and the log

    /// Inset changes settle this long before they count (the cards, the dock and the chips come and go in steps).
    static let insetDebounce: Double = 0.3
    /// After the way back's fly, follow-me takes over (MapKit then keeps that zoom).
    static let handOver: Double = 0.7
    /// The same camera line at most this often in the field log; a different one at once.
    static let logEvery: Double = 10

    static func logDue(key: String, lastKey: String?, lastAt: Double?, now: Double) -> Bool {
        guard let k = lastKey, let a = lastAt, k == key else { return true }
        return now - a >= logEvery
    }

    /// "map camera · plan · route arrived · frame".
    static func logLine(who: String, why: String, action: Action) -> String {
        "map camera · \(who) · \(why) · \(action.rawValue)"
    }
}
