import Foundation

/// (0.54.15, Android 0.21.17) The T2 chosen trip page at each height of the dock (field: half open, it still showed the
/// old "Go to Stop C" card). Medium is the same page made small: the ring scaled down by the golden ratio (170 / 1.618)
/// beside the times and the lines, and the one button. The rest comes in as the room allows (dragged up, a tall phone):
/// keep looking with the screen off by the button, then the other times, then the steps. At the stop the trip line with
/// you (H3) is always on the page (it scrolls when there's no room for it); the train notices, Its route and the student
/// fare always are. The heights are the page's own estimates in points (dp on Android): plain values, tested on both
/// platforms against docs/dock-detent-vectors.json. Foundation only.
enum DockDetent {
    /// What the page's one button is: green (Take, the walk, "Yes, I'm on it", …), the grey wait ("Waiting for the 305",
    /// with "I'm on the 305" under it), or none.
    enum Button: String, Equatable, Sendable { case green, wait, none }

    struct Input: Equatable, Sendable {
        /// "medium" or "large" (anything else: medium).
        var detent: String
        /// The page's height now (the sheet less its grabber), dragged or not.
        var height: Double
        var largeText = false
        /// At the stop you board at, with the trip you watch shown: the trip line with you (H3).
        var here = false
        /// More than one time to swap between.
        var times = false
        var button: Button = .green
        /// A plain button for the look with the screen off ("Keep looking …", "Stop looking …").
        var look = false
        /// The bus standing with you: its question, "Yes, start" and "No" (all three stay by the button).
        var standing = false
    }

    struct Fit: Equatable, Sendable {
        /// The close chevron and "To Sint Lucas ⌄" (large only: medium has the grabber).
        let header: Bool
        /// The ring beside the times (medium), or above them (large).
        let row: Bool
        let ring: Double
        /// No room for the grey wait slab: "Waiting for the 305" moves into the hero, "I'm on the 305" stays by itself.
        let waitInline: Bool
        /// The look with the screen off by the button (else at the end of the page, a scroll away).
        let lookPinned: Bool
        let here: Bool
        let times: Bool
        let steps: Bool
        /// Train notices, Its route, the student fare.
        let details: Bool
    }

    static let ringCompact: Double = 105          // 170 / 1.618
    static let ringCompactLarge: Double = 88
    static let largeTextScale: Double = 1.3
    static let header: Double = 48
    static let heroRowPad: Double = 20
    /// The words beside the small ring ("Waiting for …", the times, the lines) at their tallest.
    static let heroRowWords: Double = 86
    static let times: Double = 56
    static let steps: Double = 64
    static let hereLine: Double = 132
    static let cta: Double = 54
    static let plain: Double = 44
    static let gap: Double = 6
    static let bottomPad: Double = 14
    static let question: Double = 24

    static func fit(_ i: Input) -> Fit {
        if i.detent == "large" {
            return Fit(header: true, row: false, ring: ChosenTrip.ringSize(largeText: i.largeText), waitInline: false,
                       lookPinned: i.look, here: i.here, times: i.times, steps: true, details: true)
        }
        let s: Double = i.largeText ? largeTextScale : 1
        let ring: Double = i.largeText ? ringCompactLarge : ringCompact
        let hero: Double = max(ring, heroRowWords * s) + heroRowPad
        var base: Double = bottomPad
        let wait: Bool = !i.standing && i.button == .wait
        if i.standing {
            base += question * s + cta + gap + plain
        } else if i.button == .green {
            base += cta
        } else if wait {
            base += cta + gap + plain
        }
        var rest: Double = i.height - hero - base
        var inline = false
        if wait && rest < 0 {
            inline = true
            rest += cta + gap
        }
        let look: Bool = i.look && rest >= gap + plain * s
        if look { rest -= gap + plain * s }
        if i.here { rest -= hereLine * s }
        let times: Bool = i.times && rest >= DockDetent.times * s
        if times { rest -= DockDetent.times * s }
        let steps: Bool = rest >= DockDetent.steps * s
        return Fit(header: false, row: true, ring: ring, waitInline: inline, lookPinned: look, here: i.here, times: times,
                   steps: steps, details: true)
    }
}
