import Foundation

/// (0.51.0, overhaul 3.5) Where you are in the You tab. Its top is one page of rows: your days (What to wear, Your day,
/// Your week), your rides (Your year in travel, Leaderboard, Before you nap: the last two moved here out of Trips &
/// alarm, the first out of Advanced), then the settings topics. A row opens its page as the tab's first level; a page
/// opens at most one more under it (`top › page › detail`), never a sheet over a sheet. A search hit opens its topic's
/// page at its row, or, for the ones that moved, their own page. Back pops one page; at the top it is the tab's
/// (Trips). The same rules on Android, docs/you-nav-vectors.json. Plain values, Foundation only; it stores nothing (every
/// setting keeps its key and value).
enum YouNav {
    static let maxDepth = 2

    /// A settings topic's page ("topic:trips").
    static func topic(_ name: String) -> String { "topic:" + name }

    /// The topic a page is, if it is one.
    static func topicName(_ page: String) -> String? {
        page.hasPrefix("topic:") ? String(page.dropFirst("topic:".count)) : nil
    }

    /// The You tab's top page, in its groups, in order (the topics' names as `SettingsTopic` has them).
    static let sections: [[String]] = [
        ["wear", "day", "week"],
        ["year", "leaderboard", "tips"],
        ["trips", "places", "school", "friends", "map", "notifications"].map(topic),
        ["battery", "share", "advanced"].map(topic),
    ]

    /// The group headers over `sections` (nil: none).
    static let headers: [String?] = [nil, "Your rides", "Settings", nil]

    /// The words of the rows that aren't topics: title, and the line under it.
    static let rows: [String: (title: String, sub: String)] = [
        "wear": ("What to wear", "The weather on your rides today"),
        "day": ("Your day", "Today’s trips, alarms and classes"),
        "week": ("Your week", "Your classes, alarms and school dates for seven days"),
        "year": ("Your year in travel", "Your rides, minutes and places this year"),
        "leaderboard": ("Leaderboard", "Your fastest trips between home and school"),
        "tips": ("Before you nap", "What makes the alarm sure to wake you"),
    ]

    /// Settings that the search finds which have a page of their own on the You tab (they moved out of a topic).
    static let ownPage: [String: String] = [
        "more.tips": "tips",
        "more.leaderboard": "leaderboard",
        "adv.year": "year",
    ]

    /// The page a search hit opens: its own, or its topic's (scrolled to the row).
    static func hit(_ id: String, topic: String) -> String { ownPage[id] ?? self.topic(topic) }

    /// Where a search hit says it is ("in You", or its topic's title as the platform gives it).
    static func movedToYou(_ id: String) -> Bool { ownPage[id] != nil }

    /// Open `p` over the pages `s`. Open already: back to it. At the deepest, the top page makes way.
    static func push(_ s: [String], _ p: String) -> [String] {
        if let i = s.firstIndex(of: p) { return Array(s.prefix(i + 1)) }
        var n: [String] = s
        if n.count >= maxDepth { n.removeLast() }
        return n + [p]
    }

    /// A row of the top page (or a search hit): its page alone, whatever was open.
    static func open(_ p: String) -> [String] { [p] }

    /// Back: one page off. False: at the top (the tab's own back: to Trips).
    static func back(_ s: [String]) -> (pages: [String], handled: Bool) {
        s.isEmpty ? (s, false) : (Array(s.dropLast()), true)
    }
}
