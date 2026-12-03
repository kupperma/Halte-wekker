import Foundation

/// The home and its search, as the design council asked (iOS 0.53, Android 0.19.5 `HomeSearchCore.kt`): which place chips
/// come first, their ETA and spoken labels, when the last way home shows and how loud, when a departure's minutes are
/// green, and the order of what search finds. Plain values; tested in `HomeSearchCoreTests` against
/// docs/home-search-vectors.json (Android checks the same file).
enum HomeSearchCore {

    // MARK: the place chips

    /// A calendar event further than this (minutes) doesn't lead the chips.
    static let calendarWindow = 180

    struct ChipPlace: Equatable, Sendable {
        let id: String
        /// "home", "school" or "custom".
        let kind: String
    }

    /// The time-of-day habit: on a weekday from 05:00 to 12:00 you go to school, else home; at the weekend home.
    static func habitKind(minuteOfDay: Int, weekend: Bool) -> String {
        if weekend { return "home" }
        return (300..<720).contains(minuteOfDay) ? "school" : "home"
    }

    /// The chips in order: (a) the next calendar event within 3 h (sooner first), (b) the time-of-day habit, (c) how
    /// often you searched it (`recents`, newest first), then your own order. The place you're at (`at`) is left out.
    /// With `previous` (this session's order) the order stays: places still there keep their places, new ones go after.
    static func rank(_ places: [ChipPlace], at: String?, calendar: [String: Int], recents: [String], minuteOfDay: Int,
                     weekend: Bool, previous: [String]?) -> [String] {
        let shown: [ChipPlace] = places.filter { $0.id != at }
        let habit: String = habitKind(minuteOfDay: minuteOfDay, weekend: weekend)
        func key(_ i: Int, _ p: ChipPlace) -> (Int, Int, Int) {
            if let m = calendar[p.id], m >= 0, m <= calendarWindow { return (0, m, i) }
            if p.kind == habit { return (1, 0, i) }
            if let r = recents.firstIndex(of: p.id) { return (2, r, i) }
            return (3, 0, i)
        }
        let keyed: [(key: (Int, Int, Int), id: String)] = shown.enumerated().map { (key: key($0.offset, $0.element), id: $0.element.id) }
        let ranked: [String] = keyed.sorted { $0.key < $1.key }.map(\.id)
        guard let previous else { return ranked }
        let keep: [String] = previous.filter { ranked.contains($0) }
        return keep + ranked.filter { !keep.contains($0) }
    }

    /// "22 min", "1 h 28"; nil without a time.
    static func eta(_ minutes: Int?) -> String? {
        guard let m = minutes, m >= 0 else { return nil }
        if m >= 60 { return "\(m / 60) h \(String(format: "%02d", m % 60))" }
        return "\(m) min"
    }

    /// "Home · 1 h 28", or the name alone.
    static func chipLabel(_ name: String, minutes: Int?) -> String {
        guard let e = eta(minutes) else { return name }
        return "\(name) · \(e)"
    }

    /// "1 hour 28 minutes", "22 minutes", "less than a minute".
    static func spokenDuration(_ minutes: Int) -> String {
        if minutes < 1 { return "less than a minute" }
        let h: Int = minutes / 60, r: Int = minutes % 60
        var parts: [String] = []
        if h > 0 { parts.append("\(h) hour\(h == 1 ? "" : "s")") }
        if r > 0 { parts.append("\(r) minute\(r == 1 ? "" : "s")") }
        return parts.joined(separator: " ")
    }

    /// "Home, 1 hour 28 minutes, suggested" (a prediction); a chip you picked drops "suggested" (it has the selected
    /// trait instead).
    static func chipSpoken(_ name: String, minutes: Int?, selected: Bool) -> String {
        var parts: [String] = [name]
        if let m = minutes, m >= 0 { parts.append(spokenDuration(m)) }
        if !selected { parts.append("suggested") }
        return parts.joined(separator: ", ")
    }

    // MARK: the last way home

    enum LastHome: String, Sendable { case hidden, quiet, urgent }
    /// Shown from 2 h before you have to leave; urgent from 30 min.
    static let lastHomeShowFrom: Double = 7200
    static let lastHomeUrgentFrom: Double = 1800

    /// `leave`: when you have to leave for the last way home tonight (seconds, as `now`).
    static func lastHome(now: Double, leave: Double?) -> LastHome {
        guard let leave else { return .hidden }
        let d: Double = leave - now
        if d < 0 || d > lastHomeShowFrom { return .hidden }
        return d <= lastHomeUrgentFrom ? .urgent : .quiet
    }

    // MARK: departure minutes

    enum Tone: String, Sendable { case live, plain }
    /// Minutes up to this are green (go now); later ones are plain text.
    static let liveMax = 10

    static func minutesTone(_ minutes: Int?) -> Tone {
        guard let m = minutes, m >= 0, m <= liveMax else { return .plain }
        return .live
    }

    // MARK: what search finds

    static let minQuery = 2

    struct Saved: Equatable, Sendable { let id: String; let name: String }
    /// A stop or place found: `kind` "stop", "address" or "place".
    struct Hit: Equatable, Sendable { let id: String; let name: String; let kind: String }

    /// Lower case, without accents, trimmed.
    static func norm(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The words only: anything not a letter or digit is a space.
    static func words(_ s: String) -> String {
        let spaced: String = String(norm(s).map { ($0.isLetter || $0.isNumber) ? $0 : " " })
        return spaced.split(separator: " ").joined(separator: " ")
    }

    /// A stop that is a station: "Eindhoven Centraal", "Station Strijp-S", "Breda CS".
    static func isStation(_ name: String) -> Bool {
        let n: String = norm(name)
        let w: [String] = n.replacingOccurrences(of: ",", with: " ").split(separator: " ").map(String.init)
        return n.contains("station") || w.contains("centraal") || w.last == "cs"
    }

    static func wordPrefix(_ name: String, _ q: String) -> Bool {
        let n: String = words(name), k: String = words(q)
        return n.hasPrefix(k) || n.contains(" " + k)
    }

    /// What's typed, in order: your places first (a word starting with it, then anywhere in the name), then stations,
    /// stops, and the rest (addresses, named places), each in the order found. "saved:<id>" or "hit:<id>". Return
    /// takes the first.
    static func order(query: String, saved: [Saved], hits: [Hit]) -> [String] {
        let q: String = norm(query)
        guard q.count >= minQuery else { return [] }
        let s0: [Saved] = saved.filter { wordPrefix($0.name, q) }
        let s1: [Saved] = saved.filter { s in !s0.contains(s) && norm(s.name).contains(q) }
        let names: Set<String> = Set((s0 + s1).map { norm($0.name) })
        let hs: [Hit] = hits.filter { !names.contains(norm($0.name)) }
        let st: [Hit] = hs.filter { $0.kind == "stop" && isStation($0.name) }
        let sp: [Hit] = hs.filter { $0.kind == "stop" && !st.contains($0) }
        let ot: [Hit] = hs.filter { $0.kind != "stop" }
        return (s0 + s1).map { "saved:" + $0.id } + (st + sp + ot).map { "hit:" + $0.id }
    }
}
