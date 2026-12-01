import Foundation

/// (0.46.0, overhaul 3.0) The app's three tabs, Trips, Friends and You, and where you are in them: each tab keeps its
/// own pages (at most two deep: top › page › detail), one sheet at a time over them. Back closes the sheet, then the page,
/// then goes to Trips; it never touches the trip dock. Tapping the tab you are on goes back to its top. Plain values,
/// Foundation only (tested; the same rules on Android, docs/nav-vectors.json).
enum NavCore {
    enum Tab: String, CaseIterable, Equatable, Sendable {
        case trips, friends, you
    }

    /// A tab can push this many pages over its top (`top › page › detail`).
    static let maxDepth = 2

    struct State: Equatable, Sendable {
        var tab: Tab = .trips
        var stacks: [Tab: [String]] = [:]
        var sheet: String? = nil

        func stack(_ t: Tab) -> [String] { stacks[t] ?? [] }
        /// The pages open in the tab in front.
        var pages: [String] { stack(tab) }
    }

    enum Action: Equatable, Sendable {
        case select(Tab)                     // a tab tapped (again: back to its top)
        case push(String)                    // a page in the tab in front
        case open(Tab, String?)              // a link to a tab (and one page in it): widget, notification, Siri
        case sheet(String)                   // a sheet over it (it replaces one that is open)
        case close                           // the sheet swiped down
        case back                            // system back (Android), swipe back
    }

    /// The new state, and whether the action did something (false: back at the top of Trips leaves the app).
    static func reduce(_ s: State, _ a: Action) -> (state: State, handled: Bool) {
        var n = s
        switch a {
        case .select(let t):
            n.sheet = nil
            if t == s.tab { n.stacks[t] = [] } else { n.tab = t }
        case .push(let p):
            n.sheet = nil
            var st = n.stack(n.tab)
            if st.last == p { return (n, true) }
            if st.count >= maxDepth { st.removeLast() }
            st.append(p)
            n.stacks[n.tab] = st
        case .open(let t, let p):
            n.sheet = nil
            n.tab = t
            n.stacks[t] = p.map { [$0] } ?? []
        case .sheet(let k):
            n.sheet = k
        case .close:
            n.sheet = nil
        case .back:
            if s.sheet != nil {
                n.sheet = nil
            } else if !s.pages.isEmpty {
                n.stacks[s.tab] = Array(s.pages.dropLast())
            } else if s.tab != .trips {
                n.tab = .trips
            } else {
                return (s, false)
            }
        }
        return (n, true)
    }
}
