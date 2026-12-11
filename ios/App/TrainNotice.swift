import Foundation

/// (0.52.1) What NS says about one train on its departure board, read into notices: it ends early somewhere ("Rijdt niet
/// verder dan Tilburg door een defecte trein", "Ends at Tilburg due to a broken down train"), it's cancelled, it's
/// shorter or busy, or a plain warning or info line. And whether a train that ends early cuts your trip short: it ends
/// before the stop you get off at. Pure; Android's `TrainNotice` is the same, both against docs/train-notice-vectors.json.
/// (Field, 2 December: the 09:13 IC from Eindhoven to Den Haag ended at Tilburg and the app said nothing.)
enum TrainNotice {
    struct Message: Equatable, Sendable {
        let text: String
        let style: String           // NS: "WARNING", "INFO"
        init(text: String, style: String) { self.text = text; self.style = style }
    }

    enum Kind: String, Sendable { case cancelled, endsEarly, shorter, busy, warning, info }

    struct Notice: Equatable, Sendable {
        let kind: Kind
        var station: String? = nil  // endsEarly: where it ends
        var reason: String? = nil   // endsEarly: why, as NS said it ("defecte trein", "broken down train")
        var text: String = ""       // NS's own words
    }

    /// Does an early end cut your ride short: yes, no, or may (the train's stops aren't known, or the station isn't on them).
    enum Cut: String, Sendable { case no, yes, may }

    // MARK: reading NS's messages

    private static let endsLead: [String] = [
        "rijdt niet verder dan ", "rijdt alleen tot ", "rijdt slechts tot ", "rijdt tot ", "eindigt in ", "eindigt te ",
        "does not run further than ", "doesn't run further than ", "does not run beyond ", "will not run beyond ",
        "terminates at ", "terminates in ", "ends at ", "ends in ", "only runs to ", "runs only to ",
    ]
    private static let reasonLead: [String] = [" door ", " vanwege ", " wegens ", " due to ", " because of ", " owing to "]

    /// "Rijdt niet verder dan Tilburg door een defecte trein" → ("Tilburg", "defecte trein"). Nil: not an early end.
    static func endsAt(_ text: String) -> (station: String, reason: String?)? {
        let lower = text.lowercased()
        for lead in endsLead {
            guard let r = lower.range(of: lead) else { continue }
            // (at the start, or after a sentence's start: "Let op: rijdt niet verder dan…")
            let before = lower[lower.startIndex..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            if !before.isEmpty && !before.hasSuffix(":") && !before.hasSuffix(".") && !before.hasSuffix("trein") && !before.hasSuffix("train") { continue }
            let startOffset = lower.distance(from: lower.startIndex, to: r.upperBound)
            let rest = String(text.dropFirst(startOffset))
            let restLower = rest.lowercased()
            var cut = rest.endIndex
            var reason: String? = nil
            for rl in reasonLead {
                if let rr = restLower.range(of: rl) {
                    let off = restLower.distance(from: restLower.startIndex, to: rr.lowerBound)
                    let idx = rest.index(rest.startIndex, offsetBy: off)
                    if idx < cut {
                        cut = idx
                        let after = rest.index(rest.startIndex, offsetBy: off + rl.count)
                        reason = String(rest[after...])
                    }
                }
            }
            for stop in [",", ";", " (", ". "] {
                var from = rest.startIndex
                while let sr = rest.range(of: stop, range: from..<rest.endIndex), sr.lowerBound < cut {
                    // ("Rotterdam C. door…": a short word's dot is part of the name)
                    let word = rest[rest.startIndex..<sr.lowerBound].split(separator: " ").last ?? ""
                    if stop == ". " && word.count <= 2 { from = sr.upperBound; continue }
                    cut = sr.lowerBound; reason = nil
                    break
                }
            }
            var station = rest[rest.startIndex..<cut].trimmingCharacters(in: .whitespacesAndNewlines)
            if station.hasSuffix("."), (station.split(separator: " ").last?.count ?? 0) > 2 { station.removeLast() }
            guard !station.isEmpty, station.count <= 40 else { continue }
            return (station, reason.map(cleanReason).flatMap { $0.isEmpty ? nil : $0 })
        }
        return nil
    }

    private static func cleanReason(_ s: String) -> String {
        var r = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while let l = r.last, ".,;!".contains(l) { r.removeLast() }
        for a in ["een ", "a ", "an ", "the ", "de ", "het "] where r.lowercased().hasPrefix(a) { r = String(r.dropFirst(a.count)); break }
        return r.trimmingCharacters(in: .whitespaces)
    }

    /// The notices of one departure: cancelled first, then where it ends, shorter, busy, then the rest as NS said them.
    static func notices(_ messages: [Message], cancelled: Bool) -> [Notice] {
        var out: [Notice] = []
        if cancelled { out.append(Notice(kind: .cancelled)) }
        for m in messages {
            let t = m.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { continue }
            let l = t.lowercased()
            if let e = endsAt(t) {
                out.append(Notice(kind: .endsEarly, station: e.station, reason: e.reason, text: t))
            } else if l.contains("kortere trein") || l.contains("shorter train") {
                out.append(Notice(kind: .shorter, text: t))
            } else if l.contains("extra druk") || l.contains("erg druk") || l.contains("extra busy") || l.contains("very busy") || l.contains("very crowded") {
                out.append(Notice(kind: .busy, text: t))
            } else if l == "rijdt niet" || l == "valt uit" || l == "cancelled" || l == "canceled" || l.hasPrefix("rijdt niet door") || l.hasPrefix("valt uit ") {
                out.append(Notice(kind: .cancelled, text: t))
            } else {
                out.append(Notice(kind: m.style.uppercased() == "INFO" ? .info : .warning, text: t))
            }
        }
        // one of each kind (a plain line: one per text), in this order
        let order: [Kind] = [.cancelled, .endsEarly, .shorter, .busy, .warning, .info]
        var seen = Set<String>()
        var kept: [Notice] = []
        for k in order {
            for n in out where n.kind == k {
                let key = k == .warning || k == .info ? "\(k.rawValue)|\(n.text)" : k.rawValue
                if seen.insert(key).inserted { kept.append(n) }
            }
        }
        return kept
    }

    // MARK: does it cut your trip

    /// A station's name as NS and the planner both may write it: "Eindhoven Centraal", "Rotterdam C.", "'s-Hertogenbosch".
    static func norm(_ s: String) -> String {
        var t = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
        for ch in ["'", "’", ".", ",", "-", "(", ")", "/"] { t = t.replacingOccurrences(of: ch, with: " ") }
        var words = t.split(separator: " ").map(String.init)
        if words.first == "station" { words.removeFirst() }
        while let w = words.last, words.count > 1, ["centraal", "cs", "c", "hbf", "centrum"].contains(w) { words.removeLast() }
        var out = words.joined(separator: " ")
        if out == "s hertogenbosch" || out == "hertogenbosch" { out = "den bosch" }
        if out == "s gravenhage" { out = "den haag" }
        return out
    }

    static func same(_ a: String, _ b: String) -> Bool {
        let x = norm(a), y = norm(b)
        return !x.isEmpty && x == y
    }

    /// The train ends at `endsAt`; you get off at `exit`. `stops`: the train's stops in order (nil or empty: not known);
    /// `from`: where you get on (nil: the first stop). Yes when it ends before your stop; may when that can't be told.
    static func cut(endsAt: String, exit: String, stops: [String]?, from: String?) -> Cut {
        if same(endsAt, exit) { return .no }
        guard let stops, !stops.isEmpty else { return .may }
        let start: Int = from.flatMap { f in stops.firstIndex { same($0, f) } } ?? 0
        let after = Array(stops[start...])
        let ei = after.firstIndex { same($0, exit) }
        let xi = after.firstIndex { same($0, endsAt) }
        guard let e = ei, let x = xi else { return .may }
        return x < e ? .yes : .no
    }

    /// The early end that matters among these notices (nil: none).
    static func early(_ list: [Notice]) -> Notice? { list.first { $0.kind == .endsEarly } }

    /// (travel S1c review) s: a board row with the train's number is that run only when its planned departure is this
    /// close to the one asked for. A number runs once a day, so notes kept from an earlier day's board are another run;
    /// wide enough that a run asked by its live time (no timetable time known) still finds its row.
    static let sameRunWithin: Double = 3 * 3600

    /// A departure board's row (`rowNum`, `rowPlanned`) is the run asked for (`num`, `planned`): by its number, with its
    /// planned time within `sameRunWithin` when the row has one; with no number, by its planned time alone (within a
    /// minute, as before).
    static func sameRun(num: String, rowNum: String, rowPlanned: Date?, planned: Date) -> Bool {
        guard !num.isEmpty else { return rowPlanned.map { abs($0.timeIntervalSince(planned)) < 60 } ?? false }
        guard rowNum == num else { return false }
        guard let p = rowPlanned else { return true }
        return abs(p.timeIntervalSince(planned)) < sameRunWithin
    }

    // MARK: the words

    private static let reasons: [(nl: String, en: String)] = [
        ("defecte trein", "broken-down train"), ("defect materieel", "broken-down train"),
        ("seinstoring", "signal failure"), ("wisselstoring", "points failure"), ("stroomstoring", "power failure"),
        ("storing", "a fault"), ("aanrijding met een persoon", "a person hit by a train"), ("aanrijding", "a collision"),
        ("werkzaamheden", "engineering works"), ("spoorwerkzaamheden", "engineering works"), ("defect spoor", "track damage"),
        ("weersomstandigheden", "the weather"), ("personeelstekort", "staff shortage"), ("koperdiefstal", "cable theft"),
        ("inzet van hulpdiensten", "emergency services at work"), ("een eerdere verstoring", "an earlier disruption"),
        ("eerdere verstoring", "an earlier disruption"), ("brand", "a fire"), ("persoon op het spoor", "a person on the track"),
    ]

    /// NS's reason in your language, when it's one it knows ("defecte trein" → "broken-down train"); else as NS said it.
    static func reasonWords(_ r: String, dutch: Bool) -> String {
        let l = r.lowercased().replacingOccurrences(of: "broken down", with: "broken-down")
        for p in reasons {
            if l == p.nl { return dutch ? p.nl : p.en }
            if l == p.en.lowercased() { return dutch ? p.nl : p.en }
        }
        return r
    }

    /// One line for the screen, in your language: "Ends at Tilburg (broken-down train) — you need another train to Breda".
    /// `exit`: where you get off (nil: not your trip, a board's row).
    static func line(_ n: Notice, exit: String?, cut: Cut, dutch: Bool) -> String {
        switch n.kind {
        case .cancelled:
            return dutch ? "Rijdt niet" : "Cancelled"
        case .endsEarly:
            let st = n.station ?? ""
            let why = n.reason.map { " (\(reasonWords($0, dutch: dutch)))" } ?? ""
            let head = dutch ? "Rijdt niet verder dan \(st)\(why)" : "Ends at \(st)\(why)"
            guard let e = exit, !e.isEmpty else { return head }
            switch cut {
            case .yes: return head + (dutch ? " — je hebt een andere trein naar \(e) nodig" : " — you need another train to \(e)")
            case .may: return head + (dutch ? " — komt mogelijk niet in \(e)" : " — it may not get you to \(e)")
            case .no: return head
            }
        case .shorter:
            return dutch ? "Kortere trein, extra druk en mogelijk vol" : "Shorter train, extra busy and may be full"
        case .busy:
            return dutch ? "Extra druk" : "Extra busy"
        case .warning, .info:
            return n.text
        }
    }

    /// Is this line a warning (the warning colour): cancelled, a cut ride, shorter, busy, or NS's own warning.
    static func warns(_ n: Notice, cut: Cut) -> Bool {
        switch n.kind {
        case .info: return false
        case .endsEarly: return cut != .no
        default: return true
        }
    }

    /// Dutch words when your first language is Dutch.
    static func dutch(_ languages: [String]) -> Bool { languages.first?.lowercased().hasPrefix("nl") ?? false }

    /// The notification's words when a docked or active trip's train is cut short (once per train per day).
    static func alert(_ n: Notice, train: String, exit: String, cut: Cut, dutch: Bool) -> (title: String, body: String) {
        let st = n.station ?? ""
        let why = n.reason.map { " (\(reasonWords($0, dutch: dutch)))" } ?? ""
        if dutch {
            return ("\(train) rijdt niet verder dan \(st)",
                    cut == .yes ? "Hij komt niet in \(exit)\(why). Zoek een andere weg in Haltewekker."
                                : "Hij komt mogelijk niet in \(exit)\(why). Kijk in Haltewekker.")
        }
        return ("\(train) ends at \(st)",
                cut == .yes ? "It won’t get you to \(exit)\(why). Find another way in Haltewekker."
                            : "It may not get you to \(exit)\(why). Check Haltewekker.")
    }

    /// The key that tells it once per train per day.
    static func toldKey(num: String, day: String) -> String { "\(day)|\(num)" }
}
