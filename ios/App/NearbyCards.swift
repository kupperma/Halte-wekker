import Foundation

// 0.42.15: the stops on "Fastest trip, zoomed out" as mini cards (design M4b): a small dot at the stop and a card by
// it with its line, "leave 10:41 · 9 min walk", "arrive 12:07", how sure, and the tags: FASTEST (gold) and SUREST
// (green), both on one card when one way is both. The rules here are plain values, tested in `NearbyCardsTests`
// against docs/nearby-cards-vectors.json (Android has the same: `travel/NearbyCards.kt`, `NearbyCardsTest`).
// Foundation only.

enum NearbyCards {
    // MARK: the tags

    /// A stop's tags on the map and in the list: Fastest, Surest, or both.
    struct Badge: Equatable, Sendable {
        var fastest = false
        var surest = false
        var tagged: Bool { fastest || surest }
        var tags: [Nearby.Tag] { (fastest ? [Nearby.Tag.fastest] : []) + (surest ? [Nearby.Tag.surest] : []) }
    }

    /// The tags of the ranked ways (`Nearby.tags`: Fastest the earliest there by live times, Surest the most on time
    /// at `Nearby.surestAt` % at least, the fastest itself when it's as sure). "Slower" isn't shown any more.
    static func badges(_ options: [Nearby.Option]) -> [String: Badge] {
        var out: [String: Badge] = [:]
        for (id, tags) in Nearby.tags(options) {
            let b = Badge(fastest: tags.contains(.fastest), surest: tags.contains(.surest))
            if b.tagged { out[id] = b }
        }
        return out
    }

    /// A card's edge and its walk line: green when it's the surest, gold when only the fastest, grey else.
    enum Edge: String, Equatable, Sendable { case surest, fastest, plain }

    static func edge(_ b: Badge?) -> Edge {
        guard let b else { return .plain }
        if b.surest { return .surest }
        return b.fastest ? .fastest : .plain
    }

    /// The edge's colour (0xRRGGBB): green, gold, grey.
    static func color(_ e: Edge) -> UInt32 {
        switch e {
        case .surest: return 0x3DD598
        case .fastest: return 0xE8A33D
        case .plain: return 0x8A9099
        }
    }

    /// The edge's width (points): thicker for a tagged one.
    static func edgeWidth(_ e: Edge) -> Double { e == .plain ? 1.5 : 2.5 }

    /// The walk line from you to the stop: solid in its colour when tagged, dashed grey else.
    static func walkDashed(_ e: Edge) -> Bool { e == .plain }

    /// In a stop's sheet, the departure tagged Surest: the most on time (the earlier on a tie) at `Nearby.surestAt`
    /// % at least; the one there first (`fastest`) itself when it's as sure, so one departure can be both.
    static func surestBoth(_ percents: [Int], fastest: Int) -> Int? {
        guard percents.indices.contains(fastest), let top = percents.indices.max(by: { a, b in
            percents[a] != percents[b] ? percents[a] < percents[b] : a > b
        }) else { return nil }
        let p: Int = percents[top]
        guard p >= Nearby.surestAt else { return nil }
        return percents[fastest] >= p ? fastest : top
    }

    // MARK: the words (never the walking emoji)

    /// "leave 10:41 · 9 min walk".
    static func leaveWords(_ time: String, walk: Int) -> String { "leave \(time) · " + walkWords(walk) }

    /// "9 min walk".
    static func walkWords(_ walk: Int) -> String { "\(max(0, walk)) min walk" }

    /// "92% on time".
    static func onTimeWords(_ s: Nearby.Sure) -> String { "\(s.percent)% on time" }

    /// "estimate" when the % isn't from your own rides.
    static func estimateWord(_ s: Nearby.Sure) -> String? {
        if case .yours = s.source { return nil }
        return "estimate"
    }

    // MARK: the cards on the map, never on top of anything

    /// A point or a box on the screen (points, y down).
    struct Point: Equatable, Sendable {
        var x: Double
        var y: Double
    }

    struct Rect: Equatable, Sendable {
        var x: Double
        var y: Double
        var w: Double
        var h: Double
        var maxX: Double { x + w }
        var maxY: Double { y + h }

        /// Closer than `pad` to `o` (or on it).
        func touches(_ o: Rect, pad: Double) -> Bool {
            x < o.maxX + pad && o.x < maxX + pad && y < o.maxY + pad && o.y < maxY + pad
        }

        func contains(_ p: Point) -> Bool { p.x >= x && p.x <= maxX && p.y >= y && p.y <= maxY }

        /// Whether the line from `a` to `b` goes through the box (Liang–Barsky).
        func crossed(_ a: Point, _ b: Point) -> Bool {
            let dx: Double = b.x - a.x, dy: Double = b.y - a.y
            var t0: Double = 0, t1: Double = 1
            let ps: [Double] = [-dx, dx, -dy, dy]
            let qs: [Double] = [a.x - x, maxX - a.x, a.y - y, maxY - a.y]
            for k in 0..<4 {
                if ps[k] == 0 {
                    if qs[k] < 0 { return false }
                    continue
                }
                let t: Double = qs[k] / ps[k]
                if ps[k] < 0 { t0 = max(t0, t) } else { t1 = min(t1, t) }
                if t0 > t1 { return false }
            }
            return true
        }

        /// The point of the box nearest to `p`.
        func nearest(_ p: Point) -> Point { Point(x: min(max(p.x, x), maxX), y: min(max(p.y, y), maxY)) }
    }

    /// A stop to show: where its dot is, and whether its card has the tags row.
    struct Item: Equatable, Sendable {
        let id: String
        let at: Point
        let tagged: Bool
    }

    enum Kind: String, Equatable, Sendable { case card, pill, hidden }

    /// Where a stop's card (or pill, "12:31") goes; `leader`: the point of it a line is drawn from to the dot, when it
    /// isn't right by it.
    struct Placed: Equatable, Sendable {
        let id: String
        let kind: Kind
        let rect: Rect
        let leader: Point?
    }

    static let cardWidth = 196.0
    static let cardHeight = 58.0            // line, leave, arrive and the %
    static let taggedHeight = 76.0          // and the tags row
    static let pillWidth = 56.0
    static let pillHeight = 26.0
    /// Between a card and its dot (its dot, and the room around it, stay clear).
    static let gap = 12.0
    /// The room kept between a card and anything else.
    static let pad = 4.0
    /// A stop's dot, and you (with the halo), as round as they're drawn.
    static let dotRadius = 7.0
    static let youRadius = 20.0
    /// From this many on, a stop gets a pill straight away (the map stays readable: Miller, Hick).
    static let maxCards = 4
    /// A leader line is never longer than this (a card that far off isn't clearly its stop's).
    static let maxLeader = 120.0

    /// The spots tried for a box `w` x `h` by a dot, as its top-left corner from the dot: above, below, the four
    /// diagonals, the sides, then one to three steps further up and down.
    static func offsets(w: Double, h: Double) -> [Point] {
        let g: Double = gap
        var out: [Point] = [Point(x: -w / 2, y: -g - h), Point(x: -w / 2, y: g),
                            Point(x: g, y: -g - h), Point(x: -w - g, y: -g - h),
                            Point(x: g, y: g), Point(x: -w - g, y: g),
                            Point(x: g, y: -h / 2), Point(x: -w - g, y: -h / 2)]
        for k in 1...3 {
            let s: Double = Double(k) * (h + g)
            out += [Point(x: -w / 2, y: -g - h - s), Point(x: -w / 2, y: g + s),
                    Point(x: g, y: -g - h - s), Point(x: -w - g, y: -g - h - s),
                    Point(x: g, y: g + s), Point(x: -w - g, y: g + s)]
        }
        return out
    }

    /// `r` moved inside `b` (to its left/top edge when it's wider).
    static func clamp(_ r: Rect, in b: Rect) -> Rect {
        let x: Double = r.w >= b.w ? b.x : min(max(r.x, b.x), b.maxX - r.w)
        let y: Double = r.h >= b.h ? b.y : min(max(r.y, b.y), b.maxY - r.h)
        return Rect(x: x, y: y, w: r.w, h: r.h)
    }

    private static func box(_ p: Point, _ r: Double) -> Rect { Rect(x: p.x - r, y: p.y - r, w: 2 * r, h: 2 * r) }

    /// The cards of `items` (most important first: `Nearby.ordered`) inside `bounds` (the map less its buttons and
    /// the sheet over it), each at the first spot (`offsets`, kept inside) that's clear of every card and pill placed
    /// before, of you (`you`) and of every dot (the stops', and `dots`, the others drawn), by `pad`. Once `maxCards`
    /// cards are placed (stops off the map and pills don't count), or when no card fits, a pill; when no pill fits
    /// either (or the dot is off the map), none: its dot stays,
    /// and it's in the list. A spot not right by its dot gets a leader line, at most `maxLeader` long, through no
    /// other card or pill; and no card goes over a leader line drawn before.
    /// (0.42.16) Nor on `avoid`: the map's credits (Apple's logo and Legal), which must stay readable.
    /// (0.42.27) `walks`: the walk lines from `you` to each stop are kept clear too (every one when it can, else
    /// another's may pass under it), so a card never covers its own walk line; each card is tried on the side of its dot away from you first (its walk line comes
    /// from you); `bounds` keeps them `edgeMargin` off the edges (`room`), and a card that fits nowhere folds to a pill
    /// (its line and arrival, `compactPillWidth` wide); every card or pill gets a short leader line to its dot.
    static func layout(_ items: [Item], bounds: Rect, you: Point?, dots: [Point] = [], avoid: [Rect] = [],
                       walks: Bool = false) -> [Placed] {
        var blocks: [Rect] = avoid
        var walkLines: [(Point, Point)] = []
        if walks, let you {
            for i in items { walkLines.append((you, i.at)) }
        }
        if let you { blocks.append(box(you, youRadius)) }
        for p in dots { blocks.append(box(p, dotRadius)) }
        for i in items { blocks.append(box(i.at, dotRadius)) }
        var placed: [Rect] = []
        var leaders: [(Point, Point)] = []
        var out: [Placed] = []
        var cards = 0  // 0.42.16: only cards actually placed use a slot (not a stop off the map, a pill or none)
        for item in items {
            guard bounds.contains(item.at) else {
                out.append(Placed(id: item.id, kind: .hidden, rect: Rect(x: item.at.x, y: item.at.y, w: 0, h: 0), leader: nil))
                continue
            }
            // (with `walks`: clear of every walk line first, else of its own at least; never on its own)
            var tries: [(Kind, Double, Double, Bool)] = []
            let card: Double = item.tagged ? taggedHeight : cardHeight
            if cards < maxCards { tries.append((.card, cardWidth, card, true)) }
            if walks && cards < maxCards { tries.append((.card, cardWidth, card, false)) }
            tries.append((.pill, walks ? compactPillWidth : pillWidth, pillHeight, true))
            if walks { tries.append((.pill, compactPillWidth, pillHeight, false)) }
            var done = false
            for (kind, w, h, every) in tries where !done {
                let spots: [Point] = walks ? away(offsets(w: w, h: h), w: w, h: h, dot: item.at, from: you) : offsets(w: w, h: h)
                for o in spots {
                    let r: Rect = clamp(Rect(x: item.at.x + o.x, y: item.at.y + o.y, w: w, h: h), in: bounds)
                    if blocks.contains(where: { r.touches($0, pad: pad) }) { continue }
                    if placed.contains(where: { r.touches($0, pad: pad) }) { continue }
                    if leaders.contains(where: { r.crossed($0.0, $0.1) }) { continue }
                    if walks {
                        let wide = Rect(x: r.x - pad, y: r.y - pad, w: r.w + 2 * pad, h: r.h + 2 * pad)
                        if every ? walkLines.contains(where: { wide.crossed($0.0, $0.1) }) : you.map({ wide.crossed($0, item.at) }) ?? false { continue }
                    }
                    let near: Point = r.nearest(item.at)
                    let dx: Double = near.x - item.at.x, dy: Double = near.y - item.at.y
                    let length: Double = (dx * dx + dy * dy).squareRoot()
                    let far: Bool = length > gap + 0.5
                    if far && length > maxLeader { continue }
                    if far && placed.contains(where: { $0.crossed(near, item.at) }) { continue }
                    if far || walks { leaders.append((near, item.at)) }
                    placed.append(r)
                    out.append(Placed(id: item.id, kind: kind, rect: r, leader: far || walks ? near : nil))
                    if kind == .card { cards += 1 }
                    done = true
                    break
                }
            }
            if !done {
                out.append(Placed(id: item.id, kind: .hidden, rect: Rect(x: item.at.x, y: item.at.y, w: 0, h: 0), leader: nil))
            }
        }
        return out
    }
    // MARK: (0.42.27) the cards off their walk lines, off the edges, clear of the credits

    /// Cards and pills stay this far in from the map's edges.
    static let edgeMargin = 12.0
    /// A pill with its line and arrival ("158 19:47").
    static let compactPillWidth = 92.0

    /// `spots` (top-left corners from a dot) in order of how far their box's centre points away from `from` (you):
    /// the side of the dot away from its walk line first; the order kept among equals, and with no `from`.
    static func away(_ spots: [Point], w: Double, h: Double, dot: Point, from: Point?) -> [Point] {
        guard let y = from else { return spots }
        let dx: Double = dot.x - y.x, dy: Double = dot.y - y.y
        let d: Double = (dx * dx + dy * dy).squareRoot()
        guard d > 0.5 else { return spots }
        func score(_ o: Point) -> Double {
            let cx: Double = o.x + w / 2, cy: Double = o.y + h / 2
            let c: Double = (cx * cx + cy * cy).squareRoot()
            guard c > 0 else { return 0 }
            return ((cx * dx + cy * dy) / (c * d) * 4).rounded() / 4        // in quarter steps: near ties keep their order
        }
        return spots.enumerated().sorted { a, b in
            let sa: Double = score(a.element), sb: Double = score(b.element)
            return sa != sb ? sa > sb : a.offset < b.offset
        }.map(\.element)
    }

    /// The part of a map `width` x `height` the cards may use: `edgeMargin` in from its sides, under `top` (the top
    /// bar's bottom) and above `bottom` (the list's or sheet's top), with `edgeMargin` from both.
    static func room(width: Double, height: Double, top: Double, bottom: Double) -> Rect {
        let y: Double = top + edgeMargin
        let maxY: Double = min(height, bottom) - edgeMargin
        return Rect(x: edgeMargin, y: y, w: max(0, width - 2 * edgeMargin), h: max(0, maxY - y))
    }

    /// The map's credits just above `bottom` (Apple's logo bottom left, Legal bottom right), with room around them.
    static func credits(width: Double, bottom: Double) -> [Rect] {
        let h: Double = 44
        return [Rect(x: 0, y: bottom - h, w: 112, h: h), Rect(x: max(0, width - 88), y: bottom - h, w: 88, h: h)]
    }

    /// The lines a card shows: the way's own (`first`) and "+1" for the others its row shows (`all`): the same set.
    static func cardLines(first: String?, all: [String], room: Int = 1) -> (shown: [String], more: Int) {
        var seen = Set<String>()
        var order: [String] = []
        for l in [first].compactMap({ $0 }) + all where !l.isEmpty && seen.insert(l).inserted { order.append(l) }
        let shown: [String] = Array(order.prefix(max(1, room)))
        return (shown, order.count - shown.count)
    }

    // MARK: (0.42.27) why the fastest is the fastest

    /// Minutes `arrival` is after the fastest one's.
    static func behind(_ arrival: Date, fastest: Date) -> Int { max(0, Int((arrival.timeIntervalSince(fastest) / 60).rounded())) }

    /// "+84 min" on a row or card that gets you there later than the fastest; nil when it's no later.
    static func behindWords(_ minutes: Int) -> String? { minutes > 0 ? "+\(minutes) min" : nil }

    /// "24 min", "1 h", "1 h 24 min".
    static func spanWords(_ minutes: Int) -> String {
        let m: Int = max(0, minutes)
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    /// Under Fastest: "home 1 h 24 min sooner" (`dest`: "home", "there"); nil when it's no sooner.
    static func soonerWords(_ minutes: Int, dest: String) -> String? {
        minutes > 0 ? "\(dest) \(spanWords(minutes)) sooner" : nil
    }

    /// The fastest way's lead: its id, and how many minutes sooner it gets you there than the next one (any other
    /// row, later ones too). Nil: no fastest, or nothing to compare with.
    static func lead(_ options: [Nearby.Option], badges: [String: Badge]) -> (id: String, minutes: Int)? {
        guard let f = options.first(where: { badges[$0.id]?.fastest == true }) else { return nil }
        guard let next = options.filter({ $0.id != f.id }).map(\.arrival).min() else { return nil }
        return (f.id, behind(next, fastest: f.arrival))
    }

    /// In a stop's "where this comes from": why the fastest is the fastest, in one line. `here`: this stop is it.
    static func whyFastest(here: Bool, fastestStop: String, arrive: String, minutes: Int, otherStop: String, otherArrive: String,
                           dest: String) -> String? {
        guard minutes > 0 else { return nil }
        if here {
            return "Fastest: \(dest) at \(arrive), \(spanWords(minutes)) sooner than the next way (\(otherStop), \(otherArrive))."
        }
        return "From \(fastestStop) you’re \(dest) at \(arrive), \(spanWords(minutes)) sooner than from here (\(otherArrive))."
    }
}
