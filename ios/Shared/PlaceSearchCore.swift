import Foundation

/// (0.54.4) The place search's own rules, pure (Android `PlaceSearchCore`, docs/place-search-vectors.json): which searches
/// to send (a school's short name also as its full name: "KW1C Veghel" → "Koning Willem I College Veghel"), a result's
/// town (the place, "Veghel", not the municipality, "Meierijstad"), results with the same name kept apart unless they're
/// within 75 m, a town or street in the search narrowing the results, nearest first and one per town first, and the line
/// under each result. Field case (4 Dec 2026): a student at KW1C in Veghel only saw the 's-Hertogenbosch campus.
enum PlaceSearchCore {
    struct Candidate: Equatable, Sendable {
        var id: String
        var name: String
        /// The place ("Veghel", "Rosmalen").
        var town: String
        /// The municipality ("Meierijstad"), for matching only.
        var area: String = ""
        var street: String = ""
        var lat: Double
        var lon: Double
        /// "stop", "address" or "place".
        var kind: String
        /// (0.54.7) "NL", "BE"… ("" when not known: counted as the Netherlands).
        var country: String = ""
    }

    /// (0.54.7) A result outside the Netherlands (only told apart when there's no spot to sort by).
    static func abroad(_ c: Candidate) -> Bool { !c.country.isEmpty && c.country != "NL" }

    struct Area: Equatable, Sendable {
        var name: String
        var level: Double
        var isDefault: Bool
    }

    /// How many results a list shows at most.
    static let limit: Int = 8
    /// Two results with the same name nearer than this are one place.
    static let sameSpot: Double = 75

    // MARK: words

    static func fold(_ s: String) -> String {
        let t: String = s.replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{2018}", with: "'")
        // (Berlin, 0.57.0) ß (and ẞ, lower-cased to it) as "ss": "Friedrichstrasse" finds Friedrichstraße; no Dutch name has
        // one. docs/germany-vectors.json `fold`
        return t.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\u{00DF}", with: "ss")
    }

    private static let roman: [String: String] = ["i": "1", "ii": "2", "iii": "3", "iv": "4"]

    /// Lower case, no accents, split at anything that isn't a letter or digit; "I" as a number is "1" ("Koning Willem I").
    static func words(_ s: String) -> [String] {
        let f: String = fold(s)
        var kept: String = ""
        for u in f.unicodeScalars { kept.unicodeScalars.append(CharacterSet.alphanumerics.contains(u) ? u : " ") }
        return kept.split(separator: " ").map { (w: Substring) -> String in
            let s: String = String(w)
            return roman[s] ?? s
        }
    }

    // MARK: what to ask

    /// The search as typed, and with a known short name written out (`aliases`: each group is the full name first, then
    /// its other names). At most three.
    static func queries(_ q: String, aliases: [[String]]) -> [String] {
        let t: String = q.trimmingCharacters(in: .whitespacesAndNewlines)
        var out: [String] = t.isEmpty ? [] : [t]
        let qw: [String] = words(t)
        for g in aliases {
            guard let full = g.first else { continue }
            let fw: [String] = words(full)
            for al in g.dropFirst() {
                let aw: [String] = words(al)
                if aw.isEmpty || aw == fw || aw.count > qw.count { continue }
                for s in 0...(qw.count - aw.count) where Array(qw[s..<(s + aw.count)]) == aw {
                    let e: String = (Array(qw[0..<s]) + [full] + Array(qw[(s + aw.count)...])).joined(separator: " ")
                    if !out.contains(e) && out.count < 3 { out.append(e) }
                    break
                }
            }
        }
        return out
    }

    /// A result's town: its place (admin level 10, else the nearest level from 7 up), else the default area. `area` is the
    /// default (the municipality).
    static func town(_ areas: [Area]) -> (town: String, area: String) {
        var best: Area?
        for a in areas where a.level >= 7 && a.level <= 10 {
            if best == nil || a.level > (best?.level ?? 0) { best = a }
        }
        let dflt: Area? = areas.first { $0.isDefault }
        let t: String = (best ?? dflt ?? areas.first)?.name ?? ""
        return (t, dflt?.name ?? "")
    }

    // MARK: the list

    static func metres(_ aLat: Double, _ aLon: Double, _ bLat: Double, _ bLon: Double) -> Double {
        let r: Double = .pi / 180
        let x: Double = (bLon - aLon) * r * cos((aLat + bLat) / 2 * r)
        let y: Double = (bLat - aLat) * r
        return (x * x + y * y).squareRoot() * 6_371_000
    }

    /// Each place once: the same id, or the same name within 75 m, is one (its street and town kept from either).
    /// Results with the same name further apart are different places (two campuses) and both stay.
    static func dedupe(_ list: [Candidate]) -> [Candidate] {
        var out: [Candidate] = []
        for c in list {
            let n: String = fold(c.name)
            let at: Int? = out.firstIndex { (o: Candidate) -> Bool in
                if !c.id.isEmpty && o.id == c.id { return true }
                return fold(o.name) == n && metres(o.lat, o.lon, c.lat, c.lon) < sameSpot
            }
            if let i = at {
                if out[i].street.isEmpty && !c.street.isEmpty { out[i].street = c.street }
                if out[i].town.isEmpty && !c.town.isEmpty { out[i].town = c.town }
                continue
            }
            out.append(c)
        }
        return out
    }

    private static func has(_ w: String, _ hay: [String]) -> Bool { hay.contains { $0.hasPrefix(w) } }

    /// 0: every word in the name; 1: some in the name, the rest in its town or street; 2: all in its town or street;
    /// 3: a word it hasn't got.
    static func tier(_ qset: [String], _ c: Candidate) -> Int {
        let n: [String] = words(c.name)
        let p: [String] = words([c.town, c.area, c.street].joined(separator: " "))
        var inName: Int = 0
        for w in qset {
            if has(w, n) { inName += 1 } else if !has(w, p) { return 3 }
        }
        if inName == qset.count { return 0 }
        return inName > 0 ? 1 : 2
    }

    /// The results to show: each place once; when some have every word of the search (in the name, town or street), only
    /// those ("KW1C Veghel" leaves the Veghel campus); the best match first, then nearest to `near` (else as answered),
    /// one per name and town before a second one in the same town (so every campus shows); at most `limit`.
    static func rank(_ q: String, _ list: [Candidate], near: (lat: Double, lon: Double)?, aliases: [[String]],
                     limit: Int = PlaceSearchCore.limit) -> [Candidate] {
        let d: [Candidate] = dedupe(list)
        let qsets: [[String]] = queries(q, aliases: aliases).map(words).filter { !$0.isEmpty }
        if qsets.isEmpty { return Array(d.prefix(limit)) }
        let tiers: [Int] = d.map { (c: Candidate) -> Int in qsets.map { tier($0, c) }.min() ?? 3 }
        var keep: [Int] = d.indices.filter { tiers[$0] < 3 }
        if keep.isEmpty { keep = Array(d.indices) }
        func key(_ i: Int) -> Double {
            // (0.54.7) no spot (no location, no home yet): the Netherlands first, then as answered ("Sint Lucas": six
            // Belgian hospitals and stops came before Sint Lucas Eindhoven)
            guard let n = near else { return (abroad(d[i]) ? 1e9 : 0) + Double(i) }
            return metres(n.lat, n.lon, d[i].lat, d[i].lon)
        }
        func before(_ a: Int, _ b: Int) -> Bool {
            let ka: Double = key(a), kb: Double = key(b)
            return ka != kb ? ka < kb : a < b
        }
        var out: [Int] = []
        for t in Set(keep.map { tiers[$0] }).sorted() {
            var groups: [String: [Int]] = [:]
            var order: [String] = []
            for i in keep where tiers[i] == t {
                let g: String = fold(d[i].name) + "|" + fold(d[i].town)
                if groups[g] == nil { groups[g] = []; order.append(g) }
                groups[g]?.append(i)
            }
            for g in order { groups[g] = (groups[g] ?? []).sorted(by: before) }
            order.sort { before(groups[$0]?.first ?? 0, groups[$1]?.first ?? 0) }
            var r: Int = 0
            while true {
                var any: Bool = false
                for g in order {
                    if let m = groups[g], r < m.count { out.append(m[r]); any = true }
                }
                if !any { break }
                r += 1
            }
        }
        return Array(out.prefix(limit).map { d[$0] })
    }

    /// The best tier any of `list` has for the search (3: none has every word).
    static func bestTier(_ q: String, _ list: [Candidate], aliases: [[String]]) -> Int {
        let qsets: [[String]] = queries(q, aliases: aliases).map(words).filter { !$0.isEmpty }
        var best: Int = 3
        for c in list { for s in qsets { best = min(best, tier(s, c)) } }
        return best
    }

    /// A list with stops and places shows the places first when one matches the search better than every stop
    /// ("KW1C Veghel": the school, not Veghel's bus stops); else the stops first, as always.
    static func placesFirst(_ q: String, stops: [Candidate], places: [Candidate], aliases: [[String]]) -> Bool {
        let p: Int = bestTier(q, places, aliases: aliases)
        return p < 3 && p < bestTier(q, stops, aliases: aliases)
    }

    /// The line under a result: "Veghel · Muntelaar", "Stop · Veghel" (the street left out when the name has it).
    static func sub(_ c: Candidate) -> String {
        var parts: [String] = []
        if c.kind == "stop" { parts.append("Stop") }
        if !c.town.isEmpty { parts.append(c.town) }
        if !c.street.isEmpty && !fold(c.name).contains(fold(c.street)) { parts.append(c.street) }
        return parts.joined(separator: " · ")
    }

    /// The places among `list` that still need a street (from a reverse search), the first `max`.
    static func needStreet(_ list: [Candidate], max: Int = 6) -> [Int] {
        Array(list.indices.filter { list[$0].kind == "place" && list[$0].street.isEmpty }.prefix(max))
    }

    /// The street of the nearest result with one within `within` m of a spot (a reverse search's answer), else nil.
    static func streetNear(_ list: [Candidate], lat: Double, lon: Double, within: Double = 150) -> String? {
        var best: (Double, String)?
        for c in list where !c.street.isEmpty {
            let m: Double = metres(lat, lon, c.lat, c.lon)
            if m <= within && (best == nil || m < (best?.0 ?? .infinity)) { best = (m, c.street) }
        }
        return best?.1
    }
}
