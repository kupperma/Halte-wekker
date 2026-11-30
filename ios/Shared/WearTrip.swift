import Foundation

/// (0.43.2) What to wear, the "Answer first" screen (design D1): which ride, one line of what to wear built from the
/// same item list as its icons, the temperature when you leave, one reason from the real trip (its walks and waits
/// outside), the trip step by step with the outdoor parts marked, the way back in one line and the hours from leaving
/// until home. A layer change only when the feels moves 3° or more and holds for at least an hour, until you are home.
/// Pure (Foundation only): shared by the app, the widgets and the tests (docs/wear-trip-vectors.json, as Android's
/// `WearTrip`). Times are minutes after the ride day's midnight; temperatures °C.
enum WearTrip {
    /// One thing to wear or take, in the order the line names them.
    enum Item: String, CaseIterable, Codable, Sendable {
        case winterCoat, coat, sweater, tshirt, scarf, gloves, umbrella, water, sunglasses

        var word: String {
            switch self {
            case .winterCoat: return "Winter coat"
            case .coat: return "Coat"
            case .sweater: return "Sweater"
            case .tshirt: return "T-shirt"
            case .scarf: return "Scarf"
            case .gloves: return "Gloves"
            case .umbrella: return "Umbrella"
            case .water: return "Water"
            case .sunglasses: return "Sunglasses"
            }
        }
        /// The word inside a sentence ("scarf"; "T-shirt" keeps its capital).
        var inner: String { self == .tshirt ? word : word.lowercased() }
        /// The layer it is: 0 a coat, 1 a sweater, 2 a T-shirt (nil: not a layer).
        var layer: Int? {
            switch self {
            case .winterCoat, .coat: return 0
            case .sweater: return 1
            case .tshirt: return 2
            default: return nil
            }
        }
    }

    enum Tone: String, Sendable { case cold, rain, heat, mild }
    enum Kind: String, Sendable { case walk, wait, ride }

    /// One bus or train of the trip.
    struct Leg: Equatable, Sendable {
        var line: String
        var train: Bool
        var from: String
        var to: String
        var dep: Int
        var arr: Int
        var walkBefore: Int
    }

    /// One part of the trip. `place`: whose weather it gets (0 where you set off, k the k-th leg's stop, legs.count
    /// where you're going); `target`: the stop or place it's to or at.
    struct Step: Equatable, Sendable {
        let kind: Kind
        let at: Int
        let minutes: Int
        let title: String
        let detail: String
        var line: String = ""
        var train: Bool = false
        var place: Int = 0
        var target: String = ""
        var outdoor: Bool { kind != .ride }
    }

    /// The weather at a step (or an hour): `day` daylight, `rainUntil` when its wet stretch ends (minutes).
    struct Wx: Equatable, Sendable {
        var temp: Double
        var feels: Double
        var wet: Bool = false
        var rain: Double = 0
        var wind: Double = 0
        var code: Int = 3
        var uv: Double = 0
        var day: Bool = true
        var rainUntil: Int? = nil
        var sunny: Bool { code <= 1 && day }
    }

    struct Hour: Equatable, Sendable {
        let minute: Int
        let feels: Double
    }

    /// A layer change: off (warmer) or on (colder) after `at`, and the feels it stays at or beyond until home.
    struct Change: Equatable, Sendable {
        let at: Int
        let warmer: Bool
        let items: [Item]
        let bound: Int
    }

    struct Reason: Equatable, Sendable {
        let icon: String            // rain, sun, wind, thermo
        let text: String
        let tone: Tone
    }

    struct Label: Equatable, Sendable {
        let minute: Int
        let text: String
    }

    // MARK: numbers

    /// "−3°" (a real minus), "0°", "12°".
    static func deg(_ v: Double) -> String {
        let r = Int(v.rounded())
        return r < 0 ? "\u{2212}\(-r)°" : "\(r)°"
    }

    static func clock(_ m: Int) -> String { WearDay.clock(m) }

    /// The feels at which a layer is enough: under 10° a coat, under 17° a sweater, else a T-shirt.
    static func layer(feels: Double) -> Int {
        if feels < 10 { return 0 }
        if feels < 17 { return 1 }
        return 2
    }

    static func tone(_ w: Wx) -> Tone {
        if w.wet { return .rain }
        if w.feels >= 25 { return .heat }
        if w.feels < 5 { return .cold }
        return .mild
    }

    // MARK: the trip, step by step

    /// The walks, rides and waits: the walk to the first stop, each ride (inside), a wait at each change, the walk at
    /// the end. `dest` names where you're going.
    static func steps(start: Int, end: Int, legs: [Leg], dest: String) -> [Step] {
        guard let f = legs.first, let last = legs.last else { return [] }
        var out: [Step] = []
        let w0: Int = f.walkBefore > 0 ? f.walkBefore : max(0, f.dep - start)
        if w0 > 0 {
            let title: String = f.train ? "Walk to the train" : "Walk to the bus"
            out.append(Step(kind: .walk, at: start, minutes: w0, title: title, detail: "\(w0) min to \(f.from)",
                            place: 0, target: f.from))
        }
        for (i, l) in legs.enumerated() {
            out.append(Step(kind: .ride, at: l.dep, minutes: max(0, l.arr - l.dep), title: "to \(l.to)", detail: "inside",
                            line: l.line, train: l.train, place: i, target: l.to))
            guard i + 1 < legs.count else { continue }
            let n: Leg = legs[i + 1]
            let gap: Int = n.dep - l.arr
            if gap >= 1 {
                let where_: String = n.train ? "on the platform" : "at the stop"
                out.append(Step(kind: .wait, at: l.arr, minutes: gap, title: "Wait at \(n.from)", detail: "\(gap) min \(where_)",
                                place: i + 1, target: n.from))
            }
        }
        let wEnd: Int = end - last.arr
        if wEnd >= 1 {
            let to: String = dest.isEmpty ? last.to : dest
            let home: Bool = to.lowercased() == "home"
            out.append(Step(kind: .walk, at: last.arr, minutes: wEnd, title: home ? "Walk home" : "Walk to \(to)",
                            detail: home ? "\(wEnd) min home" : "\(wEnd) min to \(to)", place: legs.count, target: home ? "home" : to))
        }
        return out
    }

    /// The step's line under its title, with the weather when it matters: "12 min to BUas · rain, 1.4 mm/h".
    static func detail(_ s: Step, _ w: Wx?) -> String {
        guard s.outdoor, let w, let n = note(w) else { return s.detail }
        return s.detail + " · " + n
    }

    /// Rain, strong wind or full sun, in a few words (nil: nothing to say).
    static func note(_ w: Wx) -> String? {
        if w.wet { return w.rain >= 0.05 ? "rain, " + String(format: "%.1f", w.rain) + " mm/h" : "rain likely" }
        if w.wind >= 25 { return "wind \(Int(w.wind.rounded())) km/h" }
        if w.feels >= 25 && w.sunny { return "full sun" }
        return nil
    }

    // MARK: what to wear

    /// The items for the trip's outdoor parts (`outdoor`; none: the weather when you leave, `start`), with the hours
    /// from leaving until home (`hours`) for a layer change, and an umbrella when the way back is wet (`backWet`).
    static func outfit(outdoor: [Wx], start: Wx, hours: [Hour], backWet: Bool) -> (items: [Item], change: Change?) {
        let feels: [Double] = outdoor.isEmpty ? [start.feels] : outdoor.map(\.feels)
        let coldest: Double = feels.min() ?? start.feels
        let warmest: Double = feels.max() ?? start.feels
        let main: Item
        if coldest < -3 { main = .winterCoat }
        else if coldest < 10 { main = .coat }
        else if coldest < 17 { main = .sweater }
        else { main = .tshirt }
        var items: [Item] = [main]
        if coldest < 2 { items.append(.scarf) }
        if coldest < -3 { items.append(.gloves) }
        let c: Change? = change(hours: hours, from: coldest, items: items)
        if let c, c.warmer, main.layer == 0, layer(feels: Double(c.bound)) == 1 { items.append(.sweater) }
        let wet: Bool = (outdoor.isEmpty ? start.wet : outdoor.contains { $0.wet }) || backWet
        if wet { items.append(.umbrella) }
        if warmest >= 25 { items.append(.water) }
        let all: [Wx] = outdoor.isEmpty ? [start] : outdoor
        if all.contains(where: { $0.sunny && $0.uv >= 3 }) { items.append(.sunglasses) }
        return (Array(items.prefix(4)), c)
    }

    /// The first hour the layer you need changes, the feels has moved 3° or more from `from` (the coldest part of the
    /// way out) and it stays on that side until home, for an hour at least. Nil: no change.
    static func change(hours: [Hour], from ref: Double, items: [Item]) -> Change? {
        guard let main = items.first?.layer, let lastMinute = hours.last?.minute else { return nil }
        for i in hours.indices {
            let f: Double = hours[i].feels
            let c: Int = layer(feels: f)
            guard c != main, abs(f - ref) >= WearDay.hysteresis, lastMinute - hours[i].minute >= 60 else { continue }
            let rest: [Double] = hours[i...].map(\.feels)
            let warmer: Bool = c > main
            let holds: Bool = warmer ? rest.allSatisfy { layer(feels: $0) >= c } : rest.allSatisfy { layer(feels: $0) <= c }
            guard holds else { continue }
            let list: [Item]
            if warmer {
                list = items.filter { ($0.layer ?? 0) < c && $0 != .umbrella && $0 != .water && $0 != .sunglasses }
            } else {
                list = c == 0 ? [.coat] : [.sweater]
            }
            guard !list.isEmpty else { return nil }
            let bound: Int = warmer ? Int((rest.min() ?? f).rounded(.down)) : Int((rest.max() ?? f).rounded(.up))
            return Change(at: hours[i].minute, warmer: warmer, items: list, bound: bound)
        }
        return nil
    }

    /// "Winter coat, scarf, gloves": the items, the first as a word, the rest inside the sentence.
    static func sentence(_ items: [Item]) -> String {
        items.enumerated().map { $0.offset == 0 ? $0.element.word : $0.element.inner }.joined(separator: ", ")
    }

    /// "Coat and scarf": a short list with "and".
    static func list(_ items: [Item]) -> String {
        let w: [String] = items.enumerated().map { $0.offset == 0 ? $0.element.word : $0.element.inner }
        guard w.count > 1, let last = w.last else { return w.first ?? "" }
        return w.dropLast().joined(separator: ", ") + " and " + last
    }

    static func changeTitle(_ c: Change) -> String {
        "\(list(c.items)) \(c.warmer ? "off" : "on") after \(clock(c.at))"
    }

    static func changeDetail(_ c: Change) -> String {
        "Feels \(c.bound)° or \(c.warmer ? "more" : "less") from then until you are home"
    }

    // MARK: the reason

    /// The one reason, from the trip's own outdoor parts: rain on one of them first, then heat (the hottest), else the
    /// coldest (the longest of equals): "9 min wait at Eindhoven in wind, feels −4°".
    static func reason(_ steps: [Step], _ wx: [Wx?]) -> Reason? {
        var outside: [(Step, Wx)] = []
        for (i, s) in steps.enumerated() where s.outdoor {
            if i < wx.count, let w = wx[i] { outside.append((s, w)) }
        }
        guard !outside.isEmpty else { return nil }
        if let hit = outside.first(where: { $0.1.wet }) {
            let s: Step = hit.0, w: Wx = hit.1
            let until: String = w.rainUntil.map { "\u{2013}" + clock($0) } ?? ""
            let part: String = s.kind == .wait ? "wait at \(s.target)" : walkTo(s.target)
            return Reason(icon: "rain", text: "Rain \(clock(s.at))\(until) on your \(part)", tone: .rain)
        }
        let hot = outside.max { a, b in a.1.feels != b.1.feels ? a.1.feels < b.1.feels : a.0.minutes < b.0.minutes }
        if let h = hot, h.1.feels >= 25 {
            let s: Step = h.0, w: Wx = h.1
            let sun: String = w.sunny ? " in full sun" : ""
            return Reason(icon: w.sunny ? "sun" : "thermo", text: "\(phrase(s))\(sun), feels \(deg(w.feels))", tone: .heat)
        }
        let cold = outside.min { a, b in a.1.feels != b.1.feels ? a.1.feels < b.1.feels : a.0.minutes > b.0.minutes }
        guard let k = cold else { return nil }
        let s: Step = k.0, w: Wx = k.1
        let windy: Bool = w.wind >= 20
        return Reason(icon: windy ? "wind" : "thermo", text: "\(phrase(s))\(windy ? " in wind" : ""), feels \(deg(w.feels))", tone: tone(w))
    }

    /// "9 min wait at Eindhoven", "12 min walk to BUas".
    static func phrase(_ s: Step) -> String {
        s.kind == .wait ? "\(s.minutes) min wait at \(s.target)" : "\(s.minutes) min " + walkTo(s.target)
    }

    static func walkTo(_ target: String) -> String { target == "home" ? "walk home" : "walk to \(target)" }

    /// When the wet stretch that `at` falls in ends (whole hours, `hours` as hour starts), nil when it's dry then.
    static func wetUntil(hours: [(minute: Int, wet: Bool)], at: Int) -> Int? {
        guard var i = hours.firstIndex(where: { $0.minute <= at && at < $0.minute + 60 }), hours[i].wet else { return nil }
        while i + 1 < hours.count, hours[i + 1].wet, hours[i + 1].minute == hours[i].minute + 60 { i += 1 }
        return hours[i].minute + 60
    }

    // MARK: the hours

    /// The hours shown: from leaving until home (`home`); not known, a morning ride until 19:00, a later one 3 hours.
    static func span(leave: Int, home: Int?) -> (start: Int, end: Int) {
        let guess: Int = leave < 12 * 60 ? 19 * 60 : leave + 180
        let end: Int = min(24 * 60 - 1, max(home ?? guess, leave + 60))
        return (leave, end)
    }

    /// The labels under the hours: up to 4 hours, the ends and each whole hour between; longer, every even hour.
    static func labels(start: Int, end: Int) -> [Label] {
        func hourText(_ m: Int) -> String { m % 60 == 0 ? String(format: "%02d", (m / 60) % 24) : clock(m) }
        var out: [Label] = []
        if end - start <= 240 {
            out.append(Label(minute: start, text: hourText(start)))
            var h: Int = (start / 60 + 1) * 60
            while h < end {
                if h - start >= 15 && end - h >= 15 { out.append(Label(minute: h, text: hourText(h))) }
                h += 60
            }
            out.append(Label(minute: end, text: hourText(end)))
            return out
        }
        var h: Int = (start / 60 + 1) * 60
        while h < end {
            if (h / 60) % 2 == 0 && h - start >= 30 && end - h >= 30 { out.append(Label(minute: h, text: hourText(h))) }
            h += 60
        }
        return out
    }

    // MARK: the words around it

    /// The sky in a few words: "Cloudy, dry", "Cloudy, dry when you leave", "Sunny, dry · UV 6", "Rain".
    static func sky(_ w: Wx, wetLater: Bool) -> String {
        let rainy: Bool = (51...67).contains(w.code) || (80...82).contains(w.code) || w.code >= 95
        let snowy: Bool = (71...77).contains(w.code) || w.code == 85 || w.code == 86
        var s: String
        switch w.code {
        case 0: s = w.day ? "Sunny" : "Clear"
        case 1, 2: s = "Partly cloudy"
        case 45, 48: s = "Fog"
        case 51...57: s = "Drizzle"
        case 61...67, 80...82: s = "Rain"
        case 71...77, 85, 86: s = "Snow"
        case 95...99: s = "Thunderstorms"
        default: s = "Cloudy"
        }
        if w.wet {
            if !rainy && !snowy { s += ", rain likely" }
        } else {
            s += ", dry" + (wetLater ? " when you leave" : "")
        }
        if w.day && w.uv >= 3 { s += " · UV \(Int(w.uv.rounded()))" }
        return s
    }

    /// The top line: "This morning · leave 07:12", "Today · leave BUas 17:40", "Today · usual school day, leave 08:00".
    static func lead(day: Int, leave: Int, back: Bool, place: String, usual: Bool) -> String {
        let d: String = day >= 1 ? "Tomorrow" : "Today"
        if usual { return "\(d) · usual school day, leave \(clock(leave))" }
        if back { return "\(d) · leave \(place.isEmpty ? "" : place + " ")\(clock(leave))" }
        return "\(WearDay.title(day: day, leave: leave)) · leave \(clock(leave))"
    }

    /// Next to it, today within the hour: "in 20 min", "now".
    static func soon(day: Int, leave: Int, now: Int) -> String? {
        guard day == 0 else { return nil }
        let d: Int = leave - now
        if d >= 1 && d < 60 { return "in \(d) min" }
        if d > -5 && d < 1 { return "now" }
        return nil
    }

    /// Which ride the screen opens on: (day, back). Out until it's gone, then Back; after the last ride (or with no
    /// ride left today in the evening) tomorrow's Out.
    static func pick(now: Int, out: Int?, back: Int?) -> (day: Int, back: Bool) {
        if let b = back, now > b + 5 { return (1, false) }
        if let o = out, now > o + 5 { return back != nil ? (0, true) : (1, false) }
        if out == nil && now >= WearDay.evening { return (1, false) }
        return (0, false)
    }

    /// The way back in one line: "6°, dry · coat open is fine", "11°, dry · umbrella stays in your bag".
    static func backLine(_ w: Wx, items: [Item], outFeels: Double, outWet: Bool) -> String {
        let words: String = deg(w.temp) + ", " + (w.wet ? "rain" : (w.sunny ? "sunny, dry" : "dry"))
        return words + " · " + backAdvice(w, items: items, outFeels: outFeels, outWet: outWet)
    }

    static func backAdvice(_ w: Wx, items: [Item], outFeels: Double, outWet: Bool) -> String {
        if outWet && !w.wet && items.contains(.umbrella) { return "umbrella stays in your bag" }
        if w.wet { return "umbrella for the way back" }
        let main: Int = items.first?.layer ?? 0
        let back: Int = layer(feels: w.feels)
        if back > main { return back == 1 ? (items.contains(.sweater) ? "the sweater is enough" : "a sweater is enough") : "a T-shirt is enough" }
        if back < main { return "colder than this morning" }
        if w.feels - outFeels >= WearDay.hysteresis && main == 0 { return "coat open is fine" }
        if outFeels - w.feels >= WearDay.hysteresis { return "colder than this morning" }
        return "same as this morning"
    }

    /// The next ride in one line (on the way back: tomorrow's): "19°, sunny, dry · T-shirt again".
    static func nextLine(_ w: Wx, items: [Item], before: [Item]) -> String {
        let words: String = deg(w.temp) + ", " + (w.wet ? "rain" : (w.sunny ? "sunny, dry" : "dry"))
        let same: Bool = items.first != nil && items.first == before.first
        return words + " · " + (same ? "\(items[0].word) again" : sentence(items))
    }

    /// The Next leave card's and widget's line under the outfit: "1°, feels −3° · cloudy, dry".
    static func entryLine(_ w: Wx, wetLater: Bool) -> String {
        let s: String = sky(w, wetLater: wetLater)
        return "\(deg(w.temp)), feels \(deg(w.feels)) · " + s.prefix(1).lowercased() + s.dropFirst()
    }
}
