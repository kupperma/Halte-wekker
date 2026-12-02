import Foundation

/// (0.52.3, Android 0.19.3 `LineLabel`) What a ride's line chip says: never "?". Transitous sends "?" in every name
/// field of a train NS added in its live feed (the IC 's-Hertogenbosch 20:24 to Venlo, 2 Dec 2026): the chip said "?".
/// The label falls back from the route's short name to a train category (in the display name, the long name or the
/// trip's short name, then in an NS trip id ":IFF:IC:"), the operator, and the mode word. Foundation only;
/// docs/line-label-vectors.json.
enum LineLabel {
    /// Labels that are whole already: `trainLabel` keeps them.
    private static let whole: Set<String> = ["IC", "ICD", "ICE", "EC", "SPR", "ST", "NS bus", "NS", "Arriva", "Keolis", "Qbuzz",
                                             "Connexxion", "Hermes", "Breng", "EBS", "RET", "GVB", "HTM", "NMBS", "DB", "Blauwnet",
                                             "Train", "Bus", "Tram", "Metro", "Ferry"]

    /// Trimmed; nil when empty or only "?" / "-".
    static func clean(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        if t.allSatisfy({ $0 == "?" || $0 == "-" || $0 == "–" }) { return nil }
        return t
    }

    /// A train category in a name: "IC", "ICD", "ICE", "EC", "SPR", "ST", "NS bus"; nil: none.
    static func category(_ s: String?) -> String? {
        guard let t = clean(s)?.lowercased() else { return nil }
        let seps: Set<Character> = [" ", "-", "_", "/", ":", ".", ",", "(", ")"]
        let words: [String] = t.split(whereSeparator: { seps.contains($0) }).map(String.init)
        func has(_ w: String) -> Bool { words.contains(w) }
        if t.contains("treinvervangend") || t.contains("ns bus") || t.contains("nsbus") || has("nsb") { return "NS bus" }
        if t.contains("intercity direct") || t.contains("ic direct") || has("icd") { return "ICD" }
        if has("ice") { return "ICE" }
        if t.contains("intercity") || has("ic") { return "IC" }
        if t.contains("eurocity") || has("ec") { return "EC" }
        if t.contains("sprinter") || has("spr") { return "SPR" }
        if t.contains("stoptrein") || has("st") { return "ST" }
        return nil
    }

    /// The category in an NS trip id ("…:IFF:IC:303571" → "IC").
    static func idCategory(_ tripId: String?) -> String? {
        guard let id = tripId, let r = id.range(of: ":IFF:") else { return nil }
        let rest = id[r.upperBound...]
        guard let end = rest.firstIndex(of: ":") else { return nil }
        let cat = String(rest[..<end])
        guard (1...4).contains(cat.count), cat.allSatisfy({ $0.isLetter }) else { return nil }
        return category(cat)
    }

    /// The operator, short: "Bravo (Arriva)" → "Arriva", "Nederlandse Spoorwegen" → "NS"; nil: none or too long.
    static func agencyShort(_ a: String?) -> String? {
        guard let t = clean(a) else { return nil }
        let l = t.lowercased()
        let known: [(String, String)] = [("arriva", "Arriva"), ("nederlandse spoorwegen", "NS"), ("keolis", "Keolis"), ("qbuzz", "Qbuzz"),
                                         ("connexxion", "Connexxion"), ("hermes", "Hermes"), ("breng", "Breng"), ("blauwnet", "Blauwnet"),
                                         ("nmbs", "NMBS"), ("sncb", "NMBS"), ("deutsche bahn", "DB")]
        if let k = known.first(where: { l.contains($0.0) }) { return k.1 }
        if l == "ns" { return "NS" }
        if l.split(separator: " ").first == "db" { return "DB" }
        return t.count <= 8 ? t : nil
    }

    /// "Train", "Bus", "Tram", "Metro", "Ferry".
    static func modeWord(_ mode: String, train: Bool) -> String {
        if mode.contains("TRAM") { return "Tram" }
        if mode.contains("SUBWAY") || mode.contains("METRO") { return "Metro" }
        if mode.contains("FERRY") { return "Ferry" }
        if mode.contains("BUS") || mode.contains("COACH") { return "Bus" }
        return train ? "Train" : "Bus"
    }

    /// The chip's label for a ride (never empty, never "?").
    static func label(mode: String, train: Bool, short: String?, display: String?, long: String?, tripShort: String?,
                      agency: String?, tripId: String?) -> String {
        if let s = clean(short) { return train ? trainLabel(s) : s }
        // (a bus: only "NS bus"; "St. Jacobsdijk" in a bus's long name is no stoptrein)
        for x in [display, long, tripShort] {
            if let c = category(x), train || c == "NS bus" { return c }
        }
        if let c = idCategory(tripId) { return c }
        if let d = clean(display), d.count <= 6 { return train ? trainLabel(d) : d }
        if let a = agencyShort(agency) { return a }
        return modeWord(mode, train: train)
    }

    /// A leg's or a departure's label straight from Transitous's JSON.
    static func label(_ o: [String: Any], mode: String, train: Bool) -> String {
        label(mode: mode, train: train, short: o["routeShortName"] as? String, display: o["displayName"] as? String,
              long: o["routeLongName"] as? String, tripShort: text(o["tripShortName"]), agency: o["agencyName"] as? String,
              tripId: o["tripId"] as? String)
    }

    /// A string or a number as text ("" when neither).
    static func text(_ any: Any?) -> String {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    /// A train's line as shown: its category, a whole label as it is, else its first four letters ("Train": nothing).
    static func trainLabel(_ n: String) -> String {
        guard let t = clean(n) else { return "Train" }
        if whole.contains(t) { return t }
        if let c = category(t) { return c }
        return String(t.prefix(4))
    }

    /// Not a ride: a walk, a bike, a transfer, a leg from a stop to itself, one that ends before it starts.
    static func isRide(mode: String, start: Double, end: Double, fromId: String?, toId: String?) -> Bool {
        let notRides: Set<String> = ["WALK", "BIKE", "CAR", "CAR_PARKING", "CAR_DROPOFF", "RENTAL", "TRANSFER", "BIKE_RENTAL", "SCOOTER_RENTAL"]
        if notRides.contains(mode) { return false }
        if end < start { return false }
        if let f = fromId, !f.isEmpty, f == toId { return false }
        return true
    }

    /// One ride for `via`: its label, its kind ("bus", "train", "tram", "metro", "ferry"), where it takes you.
    struct Leg: Equatable {
        let label: String
        let kind: String
        let to: String
    }

    static func kind(mode: String, train: Bool) -> String { modeWord(mode, train: train).lowercased() }

    /// "IC to Eindhoven, then bus 305": where you change, under a way's chips (nil: direct).
    static func via(_ rides: [Leg]) -> String? {
        guard rides.count > 1, let last = rides.last else { return nil }
        func piece(_ r: Leg, first: Bool) -> String {
            let word: String = r.kind.prefix(1).uppercased() + r.kind.dropFirst()
            let s: String
            if r.label.lowercased() == r.kind.lowercased() { s = word }
            else if r.kind == "train" { s = r.label }
            else { s = "\(word) \(r.label)" }
            if first || (r.kind == "train" && s != word) { return s }
            return s.prefix(1).lowercased() + s.dropFirst()
        }
        var parts: [String] = []
        for (i, r) in rides.dropLast().enumerated() {
            let p: String = piece(r, first: i == 0)
            parts.append(r.to.isEmpty ? p : "\(p) to \(r.to)")
        }
        return parts.joined(separator: ", ") + ", then " + piece(last, first: false)
    }
}

/// (0.52.3, Android 0.19.3 `SafePick`) Plan's default pick: the fastest way, unless its change is tight and a way
/// without a tight change gets you there at most 10 minutes later (the IC to Eindhoven with 2 min to the 305 beat the
/// direct 306 by 5 min, and was the pick). That one is then the pick (Surest); the fastest stays, as "Fastest · tight
/// change". docs/safe-pick-vectors.json.
enum SafePick {
    static let within: Double = 10 * 60
    static let surest = "Surest"

    struct Way: Equatable {
        let id: String
        let arrive: Double
        let tight: Bool
    }

    private static func fastestOf(_ ways: [Way], _ fastest: String?) -> Way? {
        ways.first(where: { $0.id == fastest }) ?? ways.min(by: { $0.arrive < $1.arrive })
    }

    /// The way to pick first (nil: none).
    static func suggested(_ ways: [Way], fastest: String?) -> String? {
        guard let f = fastestOf(ways, fastest) else { return nil }
        guard f.tight else { return f.id }
        let safe: [Way] = ways.filter { !$0.tight && $0.arrive <= f.arrive + within }
        return safe.min(by: { $0.arrive < $1.arrive })?.id ?? f.id
    }

    /// The fastest's change is tight.
    static func fastestTight(_ ways: [Way], fastest: String?) -> Bool { fastestOf(ways, fastest)?.tight ?? false }

    static func fastestWord(tight: Bool) -> String { tight ? "Fastest · tight change" : "Fastest" }
}
