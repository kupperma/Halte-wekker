import Foundation

/// (0.50.0, overhaul 3.4) Where you are in the Friends tab. Its top is one list (friends, groups, their chats as rows);
/// a person's page is always the first level: a friend's has Chat · Trips · Timetable, a group's Chat · Timetable
/// (`part`). Under it one detail at most (a day of the timetable, the group's info, Take this trip), so the tab never
/// goes deeper than `top › page › detail`. Meet halfway and Send a trip are one sheet each, never pages. Asks from
/// anywhere (a chat link, "Message", Compare, a face on the Trips map) land on the person's page with the right part
/// instead of stacking a chat on a page on a chat. Plain values, Foundation only (tested; the same rules on Android,
/// docs/friends-nav-vectors.json). Nothing here touches the relay, the trips or the alarm.
///
/// Pages are short codes: `person:<chat key>` (a friend's account, or `g.<group id>`), `day:<chat key>|<day>`,
/// `info:<group id>`, `take`, and the list's own pages (`add`, `account`, `mytrips`, `mytimetable`, `extras`,
/// `waiting`, `leaderboard`, `code`, `scan`, `newgroup`). Pushed asks: `friend:<id>` (their page on Trips),
/// `chat:<key>` (on Chat), `compare:<key>` (on Timetable), `person:<key>` (on its first part).
enum FriendsNav {
    static let maxDepth = 2

    /// The parts of a person's page, in order.
    static let friendParts: [String] = ["chat", "trips", "timetable"]
    static let groupParts: [String] = ["chat", "timetable"]

    struct State: Equatable, Sendable {
        var pages: [String] = []
        /// The part of the person's page at the first level (nil: the first level is no person's page).
        var part: String? = nil
    }

    enum Action: Equatable, Sendable {
        case push(String)        // a row, a button, a link
        case back                // back, swipe back, Android back
        case part(String)        // a part of the person's page picked
        case top                 // the tab tapped again
        case gone(String)        // a friend removed, a group left: their pages go
        case path([String])      // the navigation stack's own path changed (iOS: a swipe back of one or more)
    }

    static func isGroup(_ key: String) -> Bool { key.hasPrefix("g.") }
    static func person(_ key: String) -> String { "person:" + key }
    static func parts(_ key: String) -> [String] { isGroup(key) ? groupParts : friendParts }
    /// A friend's page opens on Trips (where they are, Ride along, Wait for me); a group's on its chat.
    static func firstPart(_ key: String) -> String { isGroup(key) ? "chat" : "trips" }

    /// The page's kind and what follows the first ":" (`"day:a|2026-12-02"` → `("day", "a|2026-12-02")`).
    static func split(_ page: String) -> (kind: String, rest: String?) {
        guard let i = page.firstIndex(of: ":") else { return (page, nil) }
        return (String(page[..<i]), String(page[page.index(after: i)...]))
    }

    /// The chat key a page belongs to (a person's page, a day of theirs, a group's info), if any.
    static func key(_ page: String) -> String? {
        let (k, rest) = split(page)
        guard let rest, !rest.isEmpty else { return nil }
        switch k {
        case "person": return rest
        case "day": return rest.split(separator: "|", maxSplits: 1).first.map(String.init)
        case "info": return "g." + rest
        default: return nil
        }
    }

    /// The person whose page is at the first level.
    static func personKey(_ s: State) -> String? {
        guard let first = s.pages.first, split(first).kind == "person" else { return nil }
        return key(first)
    }

    static func reduce(_ s: State, _ a: Action) -> (state: State, handled: Bool) {
        switch a {
        case .push(let p): return (push(s, p), true)
        case .back:
            guard !s.pages.isEmpty else { return (s, false) }
            return (fix(State(pages: Array(s.pages.dropLast()), part: s.part)), true)
        case .part(let p):
            guard let k = personKey(s), parts(k).contains(p) else { return (s, false) }
            return (State(pages: [person(k)], part: p), true)
        case .top:
            return (State(), true)
        case .gone(let key):
            guard let i = s.pages.firstIndex(where: { FriendsNav.key($0) == key }) else { return (s, true) }
            return (fix(State(pages: Array(s.pages.prefix(i)), part: s.part)), true)
        case .path(let path):
            if path.count < s.pages.count, Array(s.pages.prefix(path.count)) == path {
                return (fix(State(pages: path, part: s.part)), true)
            }
            if path.count == s.pages.count + 1, Array(path.prefix(s.pages.count)) == s.pages, let last = path.last {
                return (push(s, last), true)
            }
            if path == s.pages { return (s, true) }
            var n = State()
            for p in path { n = push(n, p) }
            return (n, true)
        }
    }

    private static func push(_ s: State, _ p: String) -> State {
        let (kind, rest) = split(p)
        let r: String = rest ?? ""
        switch kind {
        case "friend" where !r.isEmpty: return onPerson(s, r, part: "trips")
        case "chat" where !r.isEmpty: return onPerson(s, r, part: "chat")
        case "compare" where !r.isEmpty: return onPerson(s, r, part: "timetable")
        case "person" where !r.isEmpty: return onPerson(s, r, part: firstPart(r))
        case "day" where !r.isEmpty:
            guard let k = key(p) else { return s }
            var n = onPerson(s, k, part: "timetable")
            n.pages.append(p)
            return n
        case "info" where !r.isEmpty:
            let k = "g." + r
            var n = personKey(s) == k ? State(pages: [person(k)], part: s.part) : onPerson(s, k, part: "chat")
            n.pages.append(p)
            return n
        default:
            if let i = s.pages.firstIndex(of: p) { return fix(State(pages: Array(s.pages.prefix(i + 1)), part: s.part)) }
            var pages: [String] = s.pages
            if pages.count >= maxDepth { pages.removeLast() }
            pages.append(p)
            return fix(State(pages: pages, part: s.part))
        }
    }

    /// A person's page at the first level, on `part` (what was over it goes).
    private static func onPerson(_ s: State, _ key: String, part: String) -> State {
        let p: String = parts(key).contains(part) ? part : firstPart(key)
        return State(pages: [person(key)], part: p)
    }

    /// The part only while a person's page is at the first level.
    private static func fix(_ s: State) -> State {
        var n = s
        if let k = personKey(s) {
            if n.part == nil || !parts(k).contains(n.part ?? "") { n.part = firstPart(k) }
        } else {
            n.part = nil
        }
        return n
    }
}

/// (0.50.0, overhaul 3.4) The order of the Friends tab's one list. "Now": friends travelling (the newest word first),
/// then friends on campus. Then everyone else, friends and groups together: the latest chat line first, then the ones
/// without a line in the order given (the friend list's, then the groups). Plain values (tested;
/// docs/friends-nav-vectors.json `list`).
enum FriendsList {
    struct Row: Equatable, Sendable {
        var key: String
        /// When their trip was last heard of (nil: not travelling).
        var moving: Double? = nil
        var campus: Bool = false
        /// When the chat's last line was written (nil: no lines).
        var last: Double? = nil
    }

    struct Sections: Equatable, Sendable {
        var now: [String] = []
        var rest: [String] = []
    }

    static func sections(_ rows: [Row]) -> Sections {
        let indexed: [(offset: Int, element: Row)] = Array(rows.enumerated())
        let moving = indexed.filter { $0.element.moving != nil }
            .sorted { a, b in
                let ta: Double = a.element.moving ?? 0
                let tb: Double = b.element.moving ?? 0
                return ta != tb ? ta > tb : a.offset < b.offset
            }
        let campus = indexed.filter { $0.element.moving == nil && $0.element.campus }
        let others = indexed.filter { $0.element.moving == nil && !$0.element.campus }
        let talked = others.filter { $0.element.last != nil }
            .sorted { a, b in
                let ta: Double = a.element.last ?? 0
                let tb: Double = b.element.last ?? 0
                return ta != tb ? ta > tb : a.offset < b.offset
            }
        let quiet = others.filter { $0.element.last == nil }
        return Sections(now: (moving + campus).map(\.element.key), rest: (talked + quiet).map(\.element.key))
    }
}
