import Foundation

// (0.52.3) Trips home, Live around you: when the map follows you, which stops' cards come first, and the height of the
// departures card. Plain values, tested in `HomeAroundTests` against docs/home-around-vectors.json (Android has the
// follow and pick rules: `ui/HomeAround.kt`, `HomeAroundTest`). Foundation only.

/// Does the home map follow you when it starts?
enum HomeFollow {
    /// Away this long (the app in the background), the map follows you again when you're back.
    static let longGap: TimeInterval = 10 * 60
    /// Right after following begins: the camera's moves are its own fly to you, not a hand.
    static let settle: TimeInterval = 1.5
    /// A slow first fix (or a map that started somewhere old): its moves stay its own until it has been on you once,
    /// at most this long.
    static let reachCap: TimeInterval = 10

    /// `cold`: the app launched; `awayFor`: back in front after this long (nil: not a return); `riding`: a ride or a
    /// docked trip is under way or starting. Without location permission the map stays as it was.
    static func atStart(allowed: Bool, cold: Bool, awayFor: TimeInterval?, wasFollowing: Bool, riding: Bool) -> Bool {
        guard allowed else { return wasFollowing }
        if cold || riding { return true }
        if let a = awayFor, a >= longGap { return true }
        return wasFollowing
    }

    /// Is a camera move still the map's own first fly to you? `since`: seconds since following began; `reached`: the
    /// map has been on you since.
    static func settling(since: TimeInterval, reached: Bool) -> Bool {
        if since < settle { return true }
        return !reached && since < reachCap
    }
}

/// Which stops around you get the cards.
enum NearCardPick {
    /// A stop with a departure within this time is one to show first.
    static let soonWindow: TimeInterval = 90 * 60
    /// The stops come from a box about 1.3 km around where they were asked for: the nearest further than this was
    /// asked for somewhere else (an old position).
    static let staleMetres: Double = 2000

    /// One stop: its id, and its first departure in seconds from now (nil: none).
    struct Stop: Equatable {
        let id: String
        let first: TimeInterval?
        init(id: String, first: TimeInterval?) { self.id = id; self.first = first }
    }

    /// The stops in the home's order (nearest first), the ones with a departure soon first; at most `max`.
    static func order(_ stops: [Stop], max: Int) -> [String] {
        let soon = stops.filter { isSoon($0.first) }
        let later = stops.filter { !isSoon($0.first) }
        return Array((soon + later).prefix(Swift.max(0, max)).map(\.id))
    }

    static func isSoon(_ first: TimeInterval?) -> Bool {
        guard let f = first else { return false }
        return f <= soonWindow
    }

    /// The stops were asked for somewhere else: ask again from here.
    static func stale(nearestMetres: Double?) -> Bool {
        guard let m = nearestMetres, m.isFinite else { return false }
        return m > staleMetres
    }
}

/// The departures card over the map: collapsed (its grabber only), medium (three departures a stop) or large (six).
enum AroundSheet {
    enum Detent: String, CaseIterable, Equatable { case collapsed, medium, large }

    /// The height now, and the one a tap on the grabber brings back.
    struct State: Equatable {
        var detent: Detent
        var restore: Detent
        init(detent: Detent = .medium, restore: Detent = .medium) { self.detent = detent; self.restore = restore }
    }

    /// A drag moves one step past this (where it would end, in points), two past `far`.
    static let threshold: Double = 50
    static let far: Double = 300

    static func rows(_ d: Detent) -> Int {
        switch d {
        case .collapsed: return 0
        case .medium: return 3
        case .large: return 6
        }
    }

    /// The weather and follow-me buttons ride on the card's top edge; at large they make way (no room above it).
    static func showsControls(_ d: Detent) -> Bool { d != .large }

    /// The grabber tapped: out of the way, or back to the height it had.
    static func tap(_ s: State) -> State {
        if s.detent == .collapsed { return State(detent: s.restore, restore: s.restore) }
        return State(detent: .collapsed, restore: s.detent)
    }

    /// The grabber dragged (`translation`: down is positive) and let go (`predicted`: where it would end).
    static func drag(_ s: State, translation: Double, predicted: Double) -> State {
        let t = abs(predicted) > abs(translation) ? predicted : translation
        let steps = abs(t) > far ? 2 : abs(t) > threshold ? 1 : 0
        guard steps > 0 else { return s }
        let all = Detent.allCases
        let i = all.firstIndex(of: s.detent) ?? 1
        let j = min(all.count - 1, max(0, t < 0 ? i + steps : i - steps))
        let d = all[j]
        return State(detent: d, restore: d == .collapsed ? (s.detent == .collapsed ? s.restore : s.detent) : d)
    }

    /// While the finger is down: the card follows it down, and stretches a little up (it resists past large).
    static func rubber(_ translation: Double, detent: Detent) -> Double {
        if translation >= 0 { return detent == .collapsed ? translation * 0.3 : translation }
        return detent == .large ? translation * 0.15 : translation * 0.5
    }
}

/// (0.52.3) The song in the ride dock (in place of its chevron, which did nothing the dock's own tap didn't): what the
/// ride's player reading has (`NowPlaying`), else what Listening now saw (`MusicShareStore`), only while it plays and
/// is fresh. Nothing playing, or no permission (neither has a song): nothing, and the dock's words take the full width.
enum DockSong {
    struct Seen: Equatable {
        let title: String
        let artist: String
        let playing: Bool
        /// Seconds since a look saw it (nil: the player's own reading, always now).
        let age: TimeInterval?
        init(title: String, artist: String, playing: Bool, age: TimeInterval?) {
            self.title = title; self.artist = artist; self.playing = playing; self.age = age
        }
    }

    struct Shown: Equatable {
        let title: String
        let artist: String
        /// "player" or "shared": which one it came from (its cover comes from there too).
        let from: String
        /// One line: "Title · Artist".
        var line: String { artist.isEmpty ? title : "\(title) · \(artist)" }
    }

    /// Older than this (s) and Listening now's song isn't shown (`MusicShare.maxAge`).
    static let maxAge: TimeInterval = 600

    static func pick(player: Seen?, shared: Seen?) -> Shown? {
        if let p = player, let s = shown(p, from: "player") { return s }
        if let s = shared, let a = s.age, a >= 0, a < maxAge, let out = shown(s, from: "shared") { return out }
        return nil
    }

    private static func shown(_ s: Seen, from: String) -> Shown? {
        let t = s.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.playing, !t.isEmpty else { return nil }
        return Shown(title: t, artist: s.artist.trimmingCharacters(in: .whitespacesAndNewlines), from: from)
    }
}
