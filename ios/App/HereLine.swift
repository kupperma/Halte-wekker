import Foundation

/// (0.54.14, concept H3 "Trip line with you") The at-stop card's whole trip as one proportional line: a short stub where
/// you stand (the blue "you" dot), each ride a chip as wide as it is long (bus orange, NS trains blue), the wait at each
/// change dotted (orange when it is the tight one, by `Risk`'s rules), the walk at the end dotted white, a tick where you
/// arrive, the times under it. A tap on a part shows that part below the line: the ride (late, cancelled, short, ends
/// early, as NS says it, and how busy it is: NS's forecast for a train, your own answers for a bus, "Not known"
/// otherwise), the change or the walk. Plain values, Foundation only: the widths come from `DockLine.share`, the words
/// from `TrainNotice`, the busy words from `BusyBus` and `DSCrowd`, the next way from `SafePick`. Android's `HereLine`
/// is the same, both against docs/here-line-vectors.json. Times in seconds since 1970, sizes in points.
enum HereLine {
    /// What NS says about a train, one line (`NSStore.noticeLines`).
    struct Notice: Equatable, Sendable {
        let kind: TrainNotice.Kind
        let text: String
        let warn: Bool
        var cut: TrainNotice.Cut = .no
    }

    /// A ride of the trip and what is known about it.
    struct Leg: Equatable, Sendable {
        var departure: Double
        var arrival: Double
        var scheduledDeparture: Double
        var scheduledArrival: Double
        var line: String
        var isTrain: Bool
        var live: Bool = true
        var cancelled: Bool = false
        var tripId: String = ""
        /// The train's number ("3561"), for "Find another way" without it.
        var num: String = ""
        var fromStop: String = ""
        var toStop: String = ""
        var headsign: String = ""
        var platform: String? = nil
        var walkBefore: Int = 0
        var notices: [Notice] = []
        /// Its coaches (NS's drawing; nil: not known) and where on the platform it stops ("Stand by A–C").
        var cars: Int? = nil
        var standAt: String? = nil
        /// Trains: NS's forecast (1 quiet, 2 busy, 3 very busy; 0 not known). Buses: your own answers (nil: none).
        var crowd: Int = 0
        var bus: BusyBus.Level? = nil

        /// The chip's words: "305", "IC", "SPR".
        var label: String { isTrain ? LineLabel.trainLabel(line) : line }
    }

    // MARK: the line

    enum Kind: String, Equatable, Sendable { case lead, ride, change, walkEnd }

    /// A part of the line from `x` for `w` points. `leg`: the ride (a ride), the ride after it (a change).
    struct Part: Equatable, Sendable {
        let kind: Kind
        let x: Double
        let w: Double
        var leg: Int? = nil
        var end: Double { x + w }
    }

    /// The stub where you stand, the gap between parts, the tick, and the shortest ride, change and walk.
    static let lead = 8.0
    static let gap = 2.0
    static let tick = 3.0
    static let minRide = 36.0
    static let minChange = 14.0
    static let minWalkEnd = 14.0
    /// The smallest tap target (`DS.hit`).
    static let hit = 44.0

    private static func least(_ k: Kind) -> Double {
        switch k {
        case .lead: return lead
        case .ride: return minRide
        case .change: return minChange
        case .walkEnd: return minWalkEnd
        }
    }

    /// The parts across `width`: you, each ride with the wait before it from the second on, the walk at the end (a
    /// minute or more), a gap after each and the tick at the end. Each as wide as it is long, never under its shortest.
    static func parts(width: Double, legs: [Leg], end: Double) -> [Part] {
        guard let last = legs.last, width > 0 else { return [] }
        var kinds: [Kind] = [.lead]
        var secs: [Double] = [0]
        var index: [Int?] = [nil]
        for (k, r) in legs.enumerated() {
            if k > 0 {
                kinds.append(.change); secs.append(max(0, r.departure - legs[k - 1].arrival)); index.append(k)
            }
            kinds.append(.ride); secs.append(max(0, r.arrival - r.departure)); index.append(k)
        }
        let after: Double = end - last.arrival
        if after >= DockLine.minWalkSeconds { kinds.append(.walkEnd); secs.append(after); index.append(nil) }
        let avail: Double = max(0, width - tick - gap * Double(kinds.count))
        let lo: [Double] = kinds.map { least($0) }
        let hi: [Double] = kinds.map { $0 == .lead ? lead : .infinity }
        let widths: [Double] = DockLine.share(avail, seconds: secs, least: lo, most: hi)
        var out: [Part] = []
        var x: Double = 0
        for i in kinds.indices {
            out.append(Part(kind: kinds[i], x: x, w: widths[i], leg: index[i]))
            x += widths[i] + gap
        }
        return out
    }

    /// A part's key: "ride:0", "change:1", "walk" (the stub has none: it isn't a part you can pick).
    static func key(_ p: Part) -> String? {
        switch p.kind {
        case .lead: return nil
        case .ride: return "ride:\(p.leg ?? 0)"
        case .change: return "change:\(p.leg ?? 0)"
        case .walkEnd: return "walk"
        }
    }

    static func keys(_ parts: [Part]) -> [String] { parts.compactMap(key) }

    /// Where a tap picks a part: the whole width shared at the middle of each gap (the first from the left edge, the
    /// last to the right one), a narrow one grown to `hit` around its part's middle (its neighbours give way; two narrow
    /// ones side by side share what there is).
    struct Hit: Equatable, Sendable {
        let key: String
        let x: Double
        let w: Double
    }

    static func hits(_ parts: [Part], width: Double) -> [Hit] {
        let sel: [Part] = parts.filter { key($0) != nil }
        guard !sel.isEmpty else { return [] }
        let n: Int = sel.count
        var lo: [Double] = []
        var hi: [Double] = []
        for i in 0..<n {
            lo.append(i == 0 ? 0 : (sel[i - 1].end + sel[i].x) / 2)
            hi.append(i == n - 1 ? width : (sel[i].end + sel[i + 1].x) / 2)
        }
        for i in 0..<n where hi[i] - lo[i] < hit {
            let c: Double = (sel[i].x + sel[i].end) / 2
            let a: Double = DockLine.clamp(c - hit / 2, 0, max(0, width - hit))
            let b: Double = min(width, a + hit)
            lo[i] = min(lo[i], a)
            hi[i] = max(hi[i], b)
            if i > 0 { hi[i - 1] = min(hi[i - 1], lo[i]) }
            if i < n - 1 { lo[i + 1] = max(lo[i + 1], hi[i]) }
        }
        return (0..<n).map { i in Hit(key: key(sel[i]) ?? "", x: lo[i], w: max(0, hi[i] - lo[i])) }
    }

    // MARK: which part is shown

    /// The part shown first: a cancelled ride, a train that ends before your stop (or may), the tight change, a short
    /// train, in that order; else the first ride. `tight`: the ride after the tight change (`Risk.weakest`), if any.
    static func attention(_ legs: [Leg], tight: Int?) -> String {
        if let k = legs.firstIndex(where: { $0.cancelled }) { return "ride:\(k)" }
        if let k = legs.firstIndex(where: { l in l.notices.contains { $0.kind == .endsEarly && $0.cut != .no } }) { return "ride:\(k)" }
        if let t = tight, t > 0, t < legs.count { return "change:\(t)" }
        if let k = legs.firstIndex(where: { short($0) }) { return "ride:\(k)" }
        return "ride:0"
    }

    /// The part to show: the one picked before while it is still on the line, else `attention`.
    static func selected(previous: String?, keys: [String], attention: String) -> String {
        if let p = previous, keys.contains(p) { return p }
        if keys.contains(attention) { return attention }
        return keys.first ?? attention
    }

    // MARK: a ride's chip

    /// Minutes late (negative: early); 0 without live times, or cancelled.
    static func delay(_ l: Leg) -> Int {
        guard l.live, !l.cancelled else { return 0 }
        return Int(((l.departure - l.scheduledDeparture) / 60).rounded())
    }

    /// A short train: NS says it's shorter, or 4 coaches or fewer.
    static func short(_ l: Leg) -> Bool {
        guard l.isTrain else { return false }
        if l.notices.contains(where: { $0.kind == .shorter }) { return true }
        if let c = l.cars, c > 0, c <= 4 { return true }
        return false
    }

    static func endsEarly(_ l: Leg) -> Notice? { l.notices.first { $0.kind == .endsEarly && $0.cut != .no } }

    enum ChipState: String, Equatable, Sendable { case normal, cancelled, endsEarly, late, short }

    /// The chip's state (the worst first) and the badge over it: "Cancelled", "Ends early", "+6", "4 coaches", "Short".
    struct Chip: Equatable, Sendable {
        let state: ChipState
        let badge: String?
    }

    static func chip(_ l: Leg) -> Chip {
        if l.cancelled { return Chip(state: .cancelled, badge: "Cancelled") }
        if endsEarly(l) != nil { return Chip(state: .endsEarly, badge: "Ends early") }
        let d: Int = delay(l)
        if d >= 1 { return Chip(state: .late, badge: "+\(d)") }
        if short(l) { return Chip(state: .short, badge: l.cars.map { "\($0) coaches" } ?? "Short") }
        return Chip(state: .normal, badge: nil)
    }

    // MARK: words over and under the line

    /// Text widths on the line (fixed sizes, as the design: 11 pt bold badges, 12 pt times): characters × this, plus padding.
    static let badgeChar = 6.6
    static let badgePad = 12.0
    static let timeChar = 7.0
    static let labelGap = 4.0
    /// "you" over the dot, at the left edge.
    static let you = "you"

    static func badgeWidth(_ s: String) -> Double { Double(s.count) * badgeChar + badgePad }
    static func timeWidth(_ s: String) -> Double { Double(s.count) * timeChar }

    /// A badge over the line: the tight change ("7 min") or a ride's chip state.
    struct Badge: Equatable, Sendable {
        let key: String
        let text: String
        let x: Double
        let w: Double
        let warn: Bool
    }

    /// The badges that fit: the most important first (cancelled, ends early, the tight change, late, short), each over
    /// its part's middle, kept inside the line, clear of "you" and of each other (else left out). Left to right.
    static func badges(_ parts: [Part], legs: [Leg], tight: Int?, width: Double) -> [Badge] {
        var want: [(rank: Int, b: Badge)] = []
        for p in parts {
            guard let i = p.leg, i < legs.count, let k = key(p) else { continue }
            var text: String? = nil
            var rank: Int = 0
            if p.kind == .change, tight == i {
                text = "\(max(0, Int(((legs[i].departure - legs[i - 1].arrival) / 60).rounded()))) min"
                rank = 3
            } else if p.kind == .ride {
                let c: Chip = chip(legs[i])
                text = c.badge
                switch c.state {
                case .cancelled: rank = 5
                case .endsEarly: rank = 4
                case .late: rank = 2
                case .short: rank = 1
                case .normal: rank = 0
                }
            }
            guard let t = text else { continue }
            let w: Double = badgeWidth(t)
            let x: Double = DockLine.clamp((p.x + p.end) / 2 - w / 2, 0, max(0, width - w))
            want.append((rank, Badge(key: k, text: t, x: x, w: w, warn: true)))
        }
        var placed: [Badge] = []
        let youEnd: Double = timeWidth(you)
        let order: [Int] = want.indices.sorted { a, b in want[a].rank != want[b].rank ? want[a].rank > want[b].rank : a < b }
        for j in order {
            let b: Badge = want[j].b
            if b.x < youEnd + labelGap { continue }
            let hits: Bool = placed.contains { o in b.x < o.x + o.w + labelGap && o.x < b.x + b.w + labelGap }
            if !hits { placed.append(b) }
        }
        return placed.sorted { $0.x < $1.x }
    }

    /// A time under the line. `late`: a new time (orange); `cancelled`: struck; `arrive`: the last one, bold.
    struct Time: Equatable, Sendable {
        let text: String
        let x: Double
        let w: Double
        var late: Bool = false
        var cancelled: Bool = false
        var arrive: Bool = false
    }

    /// The times under the line: each ride's departure from its chip's start (its new time when late), where the walk
    /// at the end starts (centred), and the arrival at the right edge. The arrival and the first departure always;
    /// another one only where it keeps clear of those already there.
    static func times(_ parts: [Part], legs: [Leg], end: Double, width: Double, fmt: (Double) -> String) -> [Time] {
        var want: [Time] = []
        let arriveText: String = fmt(end)
        let aw: Double = timeWidth(arriveText)
        want.append(Time(text: arriveText, x: max(0, width - aw), w: aw, arrive: true))
        for p in parts where p.kind == .ride {
            guard let i = p.leg, i < legs.count else { continue }
            let l: Leg = legs[i]
            let t: String = fmt(l.cancelled ? l.scheduledDeparture : l.departure)
            let w: Double = timeWidth(t)
            want.append(Time(text: t, x: DockLine.clamp(p.x, 0, max(0, width - w)), w: w, late: delay(l) >= 1, cancelled: l.cancelled))
        }
        if let walk = parts.first(where: { $0.kind == .walkEnd }), let last = legs.last {
            let t: String = fmt(last.arrival)
            let w: Double = timeWidth(t)
            want.append(Time(text: t, x: DockLine.clamp(walk.x - w / 2, 0, max(0, width - w)), w: w))
        }
        var placed: [Time] = []
        for t in want {
            let hits: Bool = placed.contains { o in t.x < o.x + o.w + labelGap && o.x < t.x + t.w + labelGap }
            if !hits { placed.append(t) }
        }
        return placed.sorted { $0.x < $1.x }
    }

    // MARK: the part shown below the line

    /// How busy: the icons' level (0 none … 3), the word, and where it comes from.
    struct Load: Equatable, Sendable {
        let level: Int
        let word: String
        let source: String
    }

    /// `DSCrowd`'s words, by NS's level.
    static let crowdWords: [String] = ["Not known", "Quiet", "Busy", "Very busy"]

    /// A train: NS's forecast ("Busy · NS forecast"); a bus: your own answers ("Full · By your answers"); else honestly
    /// not known.
    static func load(_ l: Leg) -> Load {
        if l.isTrain {
            let c: Int = min(3, max(0, l.crowd))
            if c > 0 { return Load(level: c, word: crowdWords[c], source: "NS forecast") }
            return Load(level: 0, word: crowdWords[0], source: "No forecast for this train yet")
        }
        if let b = l.bus { return Load(level: b.rawValue + 1, word: b.word, source: "By your answers") }
        return Load(level: 0, word: crowdWords[0], source: "There\u{2019}s no busyness forecast for buses")
    }

    enum Tone: String, Equatable, Sendable { case bus, train, change, tight, walk }

    /// One line in the part's details: its words and whether it warns (orange).
    struct Line: Equatable, Sendable {
        let text: String
        let warn: Bool
    }

    struct Detail: Equatable, Sendable {
        let tone: Tone
        let title: String
        let titleWarn: Bool
        let sub: String
        /// "Cancelled" over the rest.
        var banner: String? = nil
        var lines: [Line] = []
        var load: Load? = nil
        /// Cancelled: the next way, when the app has one ("Next: Bus 306 at 07:12, there 08:40").
        var next: String? = nil
    }

    /// "Bus 305", "Intercity", "Sprinter".
    static func name(_ l: Leg) -> String { DockLine.name(line: l.isTrain ? l.label : l.line, isTrain: l.isTrain) }

    /// The part `key` below the line. `place`: where you arrive; `tight`: the ride after the tight change; `next`: the
    /// next way's words for a cancelled ride.
    static func detail(_ key: String, legs: [Leg], end: Double, place: String, tight: Int?, next: String?,
                       fmt: (Double) -> String) -> Detail? {
        if key == "walk" {
            guard let last = legs.last else { return nil }
            let m: Int = max(1, Int(((end - last.arrival) / 60).rounded()))
            return Detail(tone: .walk, title: "Walk \(m) min to \(place)", titleWarn: false,
                          sub: "From \(last.toStop) \u{00B7} arrive \(fmt(end))")
        }
        let bits: [Substring] = key.split(separator: ":")
        guard bits.count == 2, let i = Int(bits[1]), i >= 0, i < legs.count else { return nil }
        if bits[0] == "change" { return change(i, legs: legs, tight: tight) }
        return ride(legs[i], next: next, fmt: fmt)
    }

    static func ride(_ l: Leg, next: String?, fmt: (Double) -> String) -> Detail {
        let toward: String = l.headsign.isEmpty ? l.toStop : l.headsign
        var title: String = "\(name(l)) \u{2192} \(toward)"
        if l.isTrain, let p = l.platform, !p.isEmpty { title += " \u{00B7} platform \(p)" }
        let d: Int = delay(l)
        let sub: String
        if l.cancelled {
            sub = "Was \(fmt(l.scheduledDeparture)) \u{2192} \(fmt(l.scheduledArrival))"
        } else if !l.live {
            sub = "\(fmt(l.departure)) \u{2192} \(fmt(l.arrival)) \u{00B7} timetable"
        } else if d >= 1 {
            sub = "\(fmt(l.departure)) \u{00B7} \(d) min late \u{00B7} gets in about \(fmt(l.arrival))"
        } else if d <= -1 {
            sub = "\(fmt(l.departure)) \u{00B7} \(-d) min early \u{00B7} gets in about \(fmt(l.arrival))"
        } else {
            sub = "\(fmt(l.departure)) \u{2192} \(fmt(l.arrival)) \u{00B7} on time"
        }
        var lines: [Line] = []
        if d >= 1 { lines.append(Line(text: "+\(d) min: leaves \(fmt(l.departure)), not \(fmt(l.scheduledDeparture))", warn: true)) }
        var coaches: String? = nil
        if l.isTrain, let c = l.cars, c > 0, short(l) {
            coaches = "\(c) coach\(c == 1 ? "" : "es")" + (l.standAt.map { " \u{00B7} \($0)" } ?? "")
        }
        // NS's own lines (the early end first, as `TrainNotice` orders them), the coaches by the shorter train's line
        var saidShort = false
        for n in l.notices where n.kind != .cancelled {
            lines.append(Line(text: n.text, warn: n.warn))
            if n.kind == .shorter, let c = coaches { lines.append(Line(text: c, warn: true)); saidShort = true }
        }
        if !saidShort, let c = coaches { lines.append(Line(text: "Short train \u{00B7} " + c, warn: true)) }
        return Detail(tone: l.isTrain ? .train : .bus, title: title, titleWarn: false, sub: sub,
                      banner: l.cancelled ? "Cancelled" : nil, lines: lines, load: l.cancelled ? nil : load(l),
                      next: l.cancelled ? next : nil)
    }

    /// The change before ride `i`: "Tight change at Eindhoven Centraal · 7 min", "Was 13 min, the bus is 6 min late ·
    /// platform 4".
    static func change(_ i: Int, legs: [Leg], tight: Int?) -> Detail? {
        guard i > 0, i < legs.count else { return nil }
        let a: Leg = legs[i - 1]
        let b: Leg = legs[i]
        let m: Int = max(0, Int(((b.departure - a.arrival) / 60).rounded()))
        let planned: Int = max(0, Int(((b.scheduledDeparture - a.scheduledArrival) / 60).rounded()))
        let isTight: Bool = tight == i
        let stop: String = b.fromStop.isEmpty ? a.toStop : b.fromStop
        let title: String = (isTight ? "Tight change at " : "Change at ") + "\(stop) \u{00B7} \(m) min"
        var parts: [String] = []
        let late: Int = a.live ? Int(((a.arrival - a.scheduledArrival) / 60).rounded()) : 0
        if planned > m, late >= 1 {
            parts.append("Was \(planned) min, the \(name(a).lowercased().hasPrefix("bus") ? "bus" : "train") is \(late) min late")
        }
        if b.walkBefore > 0 { parts.append("\(b.walkBefore) min walk") }
        if b.isTrain, let p = b.platform, !p.isEmpty { parts.append("platform \(p)") }
        var sub: String = parts.joined(separator: " \u{00B7} ")
        if sub.isEmpty { sub = "From the \(name(a)) to the \(name(b))" }
        if sub.hasPrefix("platform") { sub = "P" + String(sub.dropFirst()) }
        return Detail(tone: isTight ? .tight : .change, title: title, titleWarn: isTight, sub: sub)
    }

    // MARK: a cancelled ride's next way

    /// A way the app already has (`GoStore.others`): its id, when it gets there, whether its change is tight, its rides.
    struct Way: Equatable, Sendable {
        let id: String
        let arrive: Double
        let tight: Bool
        let rides: [String]
    }

    /// The way to take instead of one with the cancelled ride `avoid` (a trip id): `SafePick`'s pick among the ways
    /// without it. Nil: none.
    static func next(_ ways: [Way], avoid: String) -> String? {
        let ok: [SafePick.Way] = ways.filter { !$0.rides.contains(avoid) }.map { SafePick.Way(id: $0.id, arrive: $0.arrive, tight: $0.tight) }
        return SafePick.suggested(ok, fastest: nil)
    }

    /// "Next: Bus 306 at 07:12, there 08:40".
    static func nextWords(name: String, leaves: String, arrive: String) -> String { "Next: \(name) at \(leaves), there \(arrive)" }

    // MARK: where a short train stops

    /// "Stand by A–C": the platform letters along the train (0…1 along the drawing, a little either side), when the
    /// train covers only part of them. Nil: no letters, or all of them.
    static func standAt(start: Double, end: Double, letters: [(letter: String, x: Double)]) -> String? {
        guard !letters.isEmpty, end > start else { return nil }
        let sorted = letters.sorted { $0.x < $1.x }
        let on = sorted.filter { $0.x >= start - 0.03 && $0.x <= end + 0.03 }
        guard let f = on.first, let l = on.last, on.count < sorted.count else { return nil }
        return on.count == 1 ? "Stand by \(f.letter)" : "Stand by \(f.letter)\u{2013}\(l.letter)"
    }

    // MARK: demo and test states

    /// The states the gallery and the tests show: the design's trip (a late bus, the tight change, a busy IC, the walk),
    /// a late train, a short train, a cancelled train (with the next way), a train that ends early, nothing known about
    /// how busy.
    enum Demo: String, CaseIterable, Sendable { case design, late, short, cancelled, endsEarly, unknownBusy }

    struct DemoTrip: Equatable, Sendable {
        let legs: [Leg]
        let end: Double
        let place: String
        let tight: Int?
        let next: String?
    }

    static func demo(_ s: Demo, now: Double, fmt: (Double) -> String = { _ in "" }) -> DemoTrip {
        let m: Double = 60
        var bus = Leg(departure: now + 2 * m, arrival: now + 35 * m, scheduledDeparture: now - 4 * m, scheduledArrival: now + 29 * m,
                      line: "305", isTrain: false)
        bus.tripId = "demo-305"; bus.fromStop = "Veghel, Busstation"; bus.toStop = "Eindhoven Centraal"; bus.headsign = "Eindhoven Centraal"
        bus.bus = .busy
        var ic = Leg(departure: now + 42 * m, arrival: now + 70 * m, scheduledDeparture: now + 42 * m, scheduledArrival: now + 70 * m,
                     line: "IC", isTrain: true)
        ic.tripId = "demo-ic"; ic.fromStop = "Eindhoven Centraal"; ic.toStop = "Breda"; ic.headsign = "Breda"; ic.platform = "4"
        ic.walkBefore = 3; ic.crowd = 2; ic.cars = 8
        var tight: Int? = 1
        var nextWay: String? = nil
        switch s {
        case .design:
            break
        case .late:
            ic.departure += 5 * m; ic.arrival += 5 * m
            tight = nil
        case .short:
            ic.cars = 3; ic.standAt = "Stand by A\u{2013}C"
            ic.notices = [Notice(kind: .shorter, text: "Shorter train, extra busy and may be full", warn: true)]
        case .cancelled:
            ic.cancelled = true
            tight = nil
            let ways: [Way] = [Way(id: "a", arrive: now + 86 * m, tight: false, rides: ["demo-305", "demo-ic"]),
                               Way(id: "b", arrive: now + 101 * m, tight: false, rides: ["demo-306", "demo-ic2"])]
            if HereLine.next(ways, avoid: ic.tripId) == "b" {
                nextWay = nextWords(name: "Bus 306", leaves: fmt(now + 14 * m), arrive: fmt(now + 101 * m))
            }
        case .endsEarly:
            ic.notices = [Notice(kind: .endsEarly, text: "Ends at Tilburg (broken-down train) \u{2014} you need another train to Breda",
                                 warn: true, cut: .yes)]
        case .unknownBusy:
            bus.bus = nil; ic.crowd = 0; ic.live = false
        }
        return DemoTrip(legs: [bus, ic], end: now + 86 * m, place: "BUas", tight: tight, next: nextWay)
    }

    // MARK: the time words

    /// The wait's minutes in green from 10 minutes (live only), as the ring's `DockLine.tone`.
    static func waitGreen(minutes: Int, live: Bool) -> Bool { live && minutes <= 10 }
}
