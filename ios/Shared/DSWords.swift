import Foundation

/// (0.44.0, overhaul phase 1) What the DS components say to VoiceOver (TalkBack says the same: Android `DSWords`),
/// from one set of words: docs/ds-label-vectors.json holds the cases both platforms check.
enum DSWords {
    /// A line chip's mode, as the token file names it.
    enum Mode: String, CaseIterable {
        case bus, intercity, sprinter, tram, ferry
        var name: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        var isTrain: Bool { self == .intercity || self == .sprinter }
    }

    /// (0.52.3) What a chip shows: its line, or (empty, "?") its mode: "Train", "Bus", "Tram", "Ferry". Never "?".
    static func chipText(_ line: String, mode: Mode) -> String {
        let t: String = line.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty, t.contains(where: { $0 != "?" }) { return t }
        return mode.isTrain ? "Train" : mode.name
    }

    /// One part of a trip: a walk, or a ride on a line.
    struct Leg: Equatable {
        let line: String
        let mode: Mode
        let walk: Bool
        static func ride(_ line: String, _ mode: Mode) -> Leg { Leg(line: line, mode: mode, walk: false) }
        static let walking = Leg(line: "", mode: .bus, walk: true)
    }

    private static func hasDigit(_ s: String) -> Bool { s.contains(where: \.isNumber) }
    private static func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A chip: "Bus 306", "Intercity" (its line "IC" says nothing more), "Sprinter 3500, planned", "Intercity, cancelled".
    static func chip(line: String, mode: Mode, state: String = "live") -> String {
        let l = clean(line)
        let base = l.isEmpty || (mode.isTrain && !hasDigit(l)) ? mode.name : "\(mode.name) \(l)"
        switch state {
        case "cancelled": return base + ", cancelled"
        case "planned": return base + ", planned"
        default: return base
        }
    }

    /// A line inside a sentence: "bus 306", "IC", "sprinter", "intercity 3500".
    static func lineWord(line: String, mode: Mode) -> String {
        let l = clean(line)
        if l.isEmpty { return mode.rawValue }
        if mode.isTrain && !hasDigit(l) { return mode == .sprinter ? "sprinter" : l }
        return "\(mode.rawValue) \(l)"
    }

    /// "a", "a and b", "a, b and c".
    static func list(_ items: [String]) -> String {
        let i = items.filter { !$0.isEmpty }
        guard i.count > 1 else { return i.first ?? "" }
        return i.dropLast().joined(separator: ", ") + " and " + i[i.count - 1]
    }

    /// A trip card or row, in one go: "Leave 07:12, there 08:58, bus 306 then IC, change at Den Bosch 6 min".
    static func trip(leave: String, arrive: String, legs: [Leg], change: String? = nil, changeMinutes: Int? = nil, tag: String? = nil) -> String {
        var parts: [String] = ["Leave \(leave)", "there \(arrive)"]
        let rides: [String] = legs.filter { !$0.walk }.map { lineWord(line: $0.line, mode: $0.mode) }
        if !rides.isEmpty { parts.append(rides.joined(separator: " then ")) }
        if let c = change.map(clean), !c.isEmpty {
            parts.append(changeMinutes.map { "change at \(c) \($0) min" } ?? "change at \(c)")
        }
        if let t = tag.map(clean), !t.isEmpty { parts.append(t.lowercased()) }
        return parts.joined(separator: ", ")
    }

    /// A stop row: "Bolkenplein, 5 min walk, 306 and 305, leave 07:12".
    static func stop(name: String, walk: String? = nil, lines: [String] = [], leave: String? = nil, tag: String? = nil) -> String {
        var parts: [String] = [clean(name)]
        if let w = walk.map(clean), !w.isEmpty { parts.append(w) }
        let l = list(lines.map(clean))
        if !l.isEmpty { parts.append(l) }
        if let t = leave.map(clean), !t.isEmpty { parts.append("leave \(t)") }
        if let t = tag.map(clean), !t.isEmpty { parts.append(t.lowercased()) }
        return parts.joined(separator: ", ")
    }

    /// The dock: "Your trip: 07:12 to 08:58. Leave in 9 min · watching for the 306".
    static func dock(title: String, status: String) -> String {
        let t = clean(title).replacingOccurrences(of: " → ", with: " to ")
        let s = clean(status)
        return s.isEmpty ? "Your trip: \(t)" : "Your trip: \(t). \(s)"
    }

    /// A banner, read once when it shows: info as is, a warning or danger said first.
    static func banner(kind: String, text: String) -> String {
        switch kind {
        case "warning": return "Warning: \(clean(text))"
        case "danger": return "Important: \(clean(text))"
        default: return clean(text)
        }
    }

    /// An error with the age of what's still shown: "No connection. Times from 07:01".
    static func error(text: String, age: String? = nil) -> String {
        let t = clean(text)
        guard let a = age.map(clean), !a.isEmpty else { return t }
        return "\(t). Times from \(a)"
    }

    /// A hold-to button's label: "Stop the alarm" → "Hold to stop the alarm".
    static func hold(title: String) -> String {
        let t = clean(title)
        if t.lowercased().hasPrefix("hold") { return t }
        return "Hold to " + t.prefix(1).lowercased() + t.dropFirst()
    }

    /// One option of a segmented control: "Leave now, 1 of 4".
    static func segment(option: String, index: Int, count: Int) -> String { "\(clean(option)), \(index + 1) of \(count)" }

    /// How long a toast stays: its seconds, twice that (at least 10) with VoiceOver or TalkBack on.
    static func toastSeconds(_ seconds: Double, screenReader: Bool) -> Double { screenReader ? max(10, seconds * 2) : seconds }
}
