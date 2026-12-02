import Foundation

/// (0.49.0, overhaul 3.3) The pages inside one sheet. A sheet never opens a sheet: it pushes inside itself with ‹, at most
/// two deep (`page › detail`). The open trip's are the stops around you and a stop in them, its route, How steady and
/// Somewhere else. A page can live inside another one's page (`parents`: a stop is drawn in the stops' page, under their
/// map, so the map stays); it opens on its parent. Back pops one page; at the sheet's own top, back is the sheet's
/// (it closes, the trip goes to the dock). Plain values, Foundation only (tested; the same rules on Android,
/// docs/sheet-pages-vectors.json). Nothing here decides the watching, GPS or the alarm.
enum SheetPages {
    static let maxDepth = 2

    /// A page drawn inside another page: a stop inside the stops around you.
    static let parents: [String: String] = ["stop": "stops"]

    static func inline(_ p: String) -> Bool { parents[p] != nil }

    /// The pages with a screen of their own (a navigation stack's path): the inline ones are drawn in their parent.
    static func screens(_ s: [String]) -> [String] { s.filter { !inline($0) } }

    /// Open `p`. Open already: back to it (what's over it goes). A page with a parent opens on it: the parent first
    /// when it isn't open. At the deepest, the top page makes way.
    static func push(_ s: [String], _ p: String) -> [String] {
        if let i = s.firstIndex(of: p) { return Array(s.prefix(i + 1)) }
        var n: [String] = s
        if let parent = parents[p] {
            if let i = n.firstIndex(of: parent) {
                n = Array(n.prefix(i + 1))
            } else {
                n = push(n, parent)
            }
            // (the parent stays under it: what's below the parent makes way)
            if n.count >= maxDepth { n = Array(n.suffix(maxDepth - 1)) }
        } else if n.count >= maxDepth {
            n.removeLast()
        }
        n.append(p)
        return n
    }

    /// Back, swipe back, Android back: one page off. False: none is open (it's the sheet's own back: it closes).
    static func back(_ s: [String]) -> (pages: [String], handled: Bool) {
        guard !s.isEmpty else { return (s, false) }
        return (Array(s.dropLast()), true)
    }

    /// A page that can't stay (the stops around you at bus speed): it goes, and the pages over it.
    static func drop(_ s: [String], _ p: String) -> [String] {
        guard let i = s.firstIndex(of: p) else { return s }
        return Array(s.prefix(i))
    }
}
