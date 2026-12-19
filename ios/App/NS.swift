import Foundation

// What NS knows about a train, through your Cloudflare relay (which holds the NS key):
// the real platform, cancellations, how busy it is, how long it is and where 1st class stops.

struct TrainZone: Hashable { let a: Double; let b: Double }                  // 0…1 along the whole train
struct TrainUnit: Hashable {
    let x: Double; let w: Double; let zones: [TrainZone]?
    /// Its coaches ("bakken"), 0 when NS didn't list them (0.26, the coach picker).
    var cars: Int = 0
    /// (0.31) Its type as NS names it ("VIRM-6", "SNG-3"; else its drawing's name, "virm_6"), for the seat picker's
    /// decks ("" not known).
    var kind: String = ""
    /// (0.31.1) Its drawing's name ("virmm1_6"), for where 1st class is in each coach (`SeatClass`).
    var drawing: String = ""
    /// (0.31.1) Its 1st-class seats as NS counts them (nil: not said).
    var firstSeats: Int? = nil
}
struct PlatformLetter: Hashable { let letter: String; let x: Double }

struct TrainLayout: Hashable {
    let units: [TrainUnit]
    let letters: [PlatformLetter]
    let dir: String?                    // "left" / "right": which way it leaves

    /// "1st class near A, D · 2nd class everywhere else" (only where the platform has letters).
    var firstClassText: String? {
        let zones = units.flatMap { $0.zones ?? [] }
        guard !zones.isEmpty, !letters.isEmpty else { return nil }
        var near: [String] = []
        for z in zones {
            let inside = letters.filter { $0.x >= z.a - 0.03 && $0.x <= z.b + 0.03 }
            let mid = (z.a + z.b) / 2
            let pick = inside.isEmpty ? [letters.min { abs($0.x - mid) < abs($1.x - mid) }!] : inside
            for l in pick where !near.contains(l.letter) { near.append(l.letter) }
        }
        near.sort()
        return "1st class near \(near.joined(separator: ", ")) · 2nd class everywhere else"
    }
}

struct TrainSize: Hashable {
    let cars: Int
    let seats: Int
    let cut: Bool                       // NS shortened it
    let layout: TrainLayout?
    var text: String {
        let base = "\(cars) carriage\(cars == 1 ? "" : "s")\(seats > 0 ? " · \(seats) seats" : "")"
        if cut { return "Shortened · \(base)" }
        if cars <= 4 { return "Short train · \(base)" }
        return base
    }
    var warn: Bool { cut || cars <= 4 }
}

struct RailInfo: Hashable {
    var track: String?
    var plannedTrack: String?
    var cancelled = false
    var crowd = 0                       // 1 quiet, 2 busy, 3 very busy
    var size: TrainSize?
    /// (0.42.17) The board said the platform changed without saying the planned one (iRail, in Belgium).
    var changed = false
    var trackChanged: Bool {
        if changed, let t = track, !t.isEmpty { return true }
        guard let t = track, let p = plannedTrack, !t.isEmpty, !p.isEmpty else { return false }
        return t != p
    }
}

struct NSDeparture {
    let num: String
    let planned: Date?
    let plannedTrack: String
    let actualTrack: String
    let cancelled: Bool
    var actual: Date? = nil
    /// (0.42.17) iRail: the platform changed (it gives no planned one); how busy it is (1…3, 0 not known).
    var changed = false
    var crowd = 0
    /// (0.52.1) What NS says about it ("Rijdt niet verder dan Tilburg door een defecte trein"), for `TrainNotice`.
    var messages: [TrainNotice.Message] = []
    var direction = ""
    /// Minutes late (negative: early).
    var delay: Int { guard let a = actual, let p = planned else { return 0 }; return Int((a.timeIntervalSince(p) / 60).rounded()) }
}

@MainActor
final class NSStore: ObservableObject {
    static let shared = NSStore()
    nonisolated static let relay = "https://haltewekker-relay.tsfaw1.workers.dev"
    /// The NS station a place is: the corridor's three by their keys (as before 0.24), a station picked for "A train's
    /// time" by its key ("ns:UT"), else any station by its stop ids or name (`NSCodes`). Nil: not an NS station.
    nonisolated static func code(_ p: Place) -> String? {
        if let c = ["ehv": "EHV", "ht": "HT", "bd": "BD"][p.key] { return c }
        if p.key.hasPrefix("ns:") { return String(p.key.dropFirst(3)) }
        // (Home and School are places, not stations: a school called "Utrecht" isn't Utrecht's platforms)
        if p.key == RoleLogic.homeKey || p.key == RoleLogic.schoolKey || p.key == "here" { return nil }
        return NSCodes.code(forStopIds: p.ids, name: p.name)
    }

    /// The station a train leaves from or arrives at, by its stop (any NS station, 0.24).
    nonisolated static func code(stopId: String, name: String) -> String? { NSCodes.code(forStopId: stopId, name: name) }

    /// (0.42.17) Where a station's boards come from: its NS code in the Netherlands (as `code`), "be:<UIC>" or
    /// "be:<name>" in Belgium (iRail through the relay, `Country.railSource`). For the boards, platforms, live times and
    /// sizes only; NS's other services (price, OV-fiets, works) keep asking `code`, which is nil in Belgium.
    nonisolated static func railCode(_ p: Place) -> String? {
        if let c = code(p) { return c }
        if p.key == RoleLogic.homeKey || p.key == RoleLogic.schoolKey || p.key == "here" { return nil }
        for id in p.ids {
            if let c = Country.railSource(id: id, name: p.name, lat: p.coordinate.latitude, lon: p.coordinate.longitude, ns: { _, _ in nil }) { return c }
        }
        if p.ids.isEmpty { return Country.railSource(id: "", name: p.name, lat: p.coordinate.latitude, lon: p.coordinate.longitude, ns: { _, _ in nil }) }
        return nil
    }

    /// (0.42.17) The station the exit side is asked about: its NS code, or a Belgian station's name (the relay's
    /// `/rail/v1/side` takes either; Belgium isn't in its seed, so OpenStreetMap is asked).
    nonisolated static func sideStation(_ p: Place) -> String? {
        if let c = code(p) { return c }
        guard railCode(p)?.hasPrefix("be:") == true else { return nil }
        let n: String = p.name.trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? nil : n
    }

    nonisolated static func railCode(stopId: String, name: String, lat: Double?, lon: Double?) -> String? {
        Country.railSource(id: stopId, name: name, lat: lat, lon: lon) { i, n in NSCodes.code(forStopId: i, name: n) }
    }

    /// Where NS is asked about a trip in a list: its first train, the station it leaves from and the one its last train
    /// gets to. The places it was planned between when they're stations (the corridor's lists: as before 0.24), else
    /// the trains' own stops.
    nonisolated static func railEnds(_ t: DoorTrip, from: Place, to: Place) -> (ride: Ride, from: String, to: String?)? {
        guard let f = t.rides.first(where: \.isTrain) else { return nil }
        let a = (f.id == t.first.id ? railCode(from) : nil) ?? railCode(stopId: f.fromId, name: f.fromStop, lat: f.fromLat, lon: f.fromLon)
        guard let a else { return nil }
        let last = t.rides.last(where: \.isTrain) ?? f
        let b = (last.id == t.last.id ? code(to) : nil) ?? code(stopId: "", name: last.toStop)
        return (f, a, b)
    }

    @Published private(set) var info: [String: RailInfo] = [:]      // by the first ride's id
    @Published private(set) var available: Bool?                     // false: the relay has no NS key

    private var boards: [String: (at: Date, list: [NSDeparture])] = [:]
    private var tripsAsked: [String: Date] = [:]
    private var crowd: [String: Int] = [:]
    private var sizes: [String: (at: Date, v: TrainSize?)] = [:]
    private var offUntil = Date.distantPast

    func rail(_ r: Ride) -> RailInfo? { info[r.id] }

    /// (0.54.14) NS's crowd forecast for this one train (1 quiet, 2 busy, 3 very busy; 0 not known), as `enrich` fetched
    /// it (`rail` holds the trip's fullest train, on its first): the H3 line's "How busy" for each leg.
    func crowdLevel(_ r: Ride) -> Int {
        guard r.isTrain, !r.num.isEmpty else { return 0 }
        return crowd[r.num] ?? crowd["be:" + r.num] ?? 0
    }

    // MARK: talking to the relay

    private func fetch(_ path: String) async -> (json: Any?, status: Int) {
        let a = await Self.fetchParsed(path)
        return (a.json, a.status)
    }

    /// The relay's answer, parsed off the main thread (/ns/trips alone is some 60 KB).
    private struct Parsed: @unchecked Sendable { let json: Any?; let status: Int }
    /// (improve C3) The boards' requests on their way, one per station.
    private let boardFlight = SingleFlight<Parsed>()

    private nonisolated static func fetchParsed(_ path: String) async -> Parsed {
        guard let url = URL(string: relay + path) else { return Parsed(json: nil, status: 0) }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        r.setValue(Transit.userAgent, forHTTPHeaderField: "User-Agent")
        guard let a = try? await Net.response(r, lane: .background, label: String(path.prefix { $0 != "?" })) else { return Parsed(json: nil, status: -1) }
        let json = (a.contentType ?? "").contains("json")
        return Parsed(json: a.status == 200 && json ? try? JSONSerialization.jsonObject(with: a.data) : nil, status: a.status)
    }

    private static let nsTime: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"; return f
    }()
    private static func time(_ a: Any?) -> Date? {
        guard let s = a as? String else { return nil }
        return nsTime.date(from: s) ?? Transit.date(s)
    }
    private static func num(_ a: Any?) -> Double { (a as? NSNumber)?.doubleValue ?? 0 }
    /// (0.52.1) A departure's `messages` ([{message, style}]); a plain string list is read too.
    private static func messages(_ a: Any?) -> [TrainNotice.Message] {
        guard let list = a as? [Any] else { return [] }
        return list.compactMap { m -> TrainNotice.Message? in
            if let t = m as? String { return TrainNotice.Message(text: t, style: "WARNING") }
            guard let o = m as? [String: Any] else { return nil }
            let t: String = (o["message"] as? String) ?? (o["text"] as? String) ?? ""
            return t.isEmpty ? nil : TrainNotice.Message(text: t, style: (o["style"] as? String) ?? "WARNING")
        }
    }

    /// The departure board of a station (kept 45 s).
    @discardableResult
    func board(_ code: String) async -> [NSDeparture]? {
        if let b = boards[code], Date().timeIntervalSince(b.at) < 45 { return b.list }
        if let path = Country.liveboardPath(code) { return await beBoard(code, path: path) }
        if Date() < offUntil { return boards[code]?.list }
        // (improve C3) one request per station while one is on its way (`SingleFlight`): a caller that is cut off at its
        // own bound, or cancelled, stops waiting at once and is told as a cancelled fetch is (-1: the 2-minute pause, as
        // before); the request stops when nobody waits for it
        let asked = Date()
        let path = "/ns/departures?station=\(code)"
        let a: Parsed
        do { a = try await boardFlight.run("board|\(code)") { await NSStore.fetchParsed(path) } } catch { a = Parsed(json: nil, status: -1) }
        // another caller of the same request already read this answer
        if let b = boards[code], b.at >= asked, a.status != -1 { return b.list }
        let (j, st) = (a.json, a.status)
        guard let d = j as? [String: Any] else {
            let p = NSBoardPause.after(status: st)
            offUntil = Date().addingTimeInterval(p.pause)
            if p.down { available = false }
            return boards[code]?.list
        }
        let deps = ((d["payload"] as? [String: Any])?["departures"] as? [[String: Any]]) ?? []
        let list = deps.map { x in
            NSDeparture(num: Transit.text((x["product"] as? [String: Any])?["number"]), planned: Self.time(x["plannedDateTime"]),
                        plannedTrack: Transit.text(x["plannedTrack"]),
                        actualTrack: Transit.text(x["actualTrack"]).isEmpty ? Transit.text(x["plannedTrack"]) : Transit.text(x["actualTrack"]),
                        cancelled: (x["cancelled"] as? Bool) ?? false, actual: Self.time(x["actualDateTime"]),
                        messages: Self.messages(x["messages"]), direction: Transit.text(x["direction"]))
        }
        boards[code] = (Date(), list)
        keepNotes(code, list)
        if Date() >= offUntil { available = true }
        return list
    }

    /// (0.42.17) A Belgian station's board from iRail (the relay's `/be/liveboard`): its own pause when it doesn't
    /// answer, so NS's `available` never hears of it.
    private var beOffUntil = Date.distantPast
    private func beBoard(_ code: String, path: String) async -> [NSDeparture]? {
        if Date() < beOffUntil { return boards[code]?.list }
        let a = await Self.fetchData(path)
        guard let list = IRail.departures(a.data) else {
            beOffUntil = Date().addingTimeInterval(a.status == 404 || a.status == 400 ? 600 : 60)
            return boards[code]?.list
        }
        let rows: [NSDeparture] = list.map { d in
            NSDeparture(num: d.num, planned: d.planned, plannedTrack: d.plannedTrack, actualTrack: d.track, cancelled: d.cancelled,
                        actual: d.actual, changed: d.changed, crowd: d.crowd)
        }
        for d in rows where !d.num.isEmpty && d.crowd > 0 { crowd["be:" + d.num] = d.crowd }
        boards[code] = (Date(), rows)
        return rows
    }

    /// The relay's answer as it came (for iRail's, read by `IRail`).
    private struct Raw: @unchecked Sendable { let data: Data?; let status: Int }
    private nonisolated static func fetchData(_ path: String) async -> Raw {
        guard let url = URL(string: relay + path) else { return Raw(data: nil, status: 0) }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        r.setValue(Transit.userAgent, forHTTPHeaderField: "User-Agent")
        guard let a = try? await Net.response(r, lane: .background, label: String(path.prefix { $0 != "?" })) else { return Raw(data: nil, status: -1) }
        return Raw(data: a.status == 200 ? a.data : nil, status: a.status)
    }

    /// (0.42.17) A Belgian train's stops from iRail (the relay's `/be/vehicle`), for `IRail.overlay`. Nil: no answer.
    nonisolated static func beVehicle(_ path: String) async -> Data? { await fetchData(path).data }

    /// (travel S3a) When the board of `code` that `match` reads was had (the age of its live times); nil: none yet.
    func boardAt(_ code: String) -> Date? { boards[code]?.at }

    func match(_ code: String, num: String, planned: Date) -> NSDeparture? {
        guard let list = boards[code]?.list else { return nil }
        if !num.isEmpty { return list.first { $0.num == num } }
        return list.first { d in d.planned.map { abs($0.timeIntervalSince(planned)) < 60 } ?? false }
    }

    /// NS's crowd forecast for the trains between two stations around a time (kept 5 min per half hour).
    private func loadCrowd(from: String, to: String, at: Date) async {
        if from.hasPrefix("be:") || to.hasPrefix("be:") { return }      // (0.42.17: NS's planner is NS's stations only)
        let k = "\(from)>\(to)@\(Int(at.timeIntervalSince1970 / 1800))"
        if let c = tripsAsked[k], Date().timeIntervalSince(c) < 300 { return }
        guard Date() >= offUntil else { return }
        tripsAsked[k] = Date()
        let when = ISO8601DateFormatter().string(from: max(at, Date()).addingTimeInterval(-300))
        let (j, st) = await fetch("/ns/trips?from=\(from)&to=\(to)&dateTime=\(when.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? when)")
        guard let d = j as? [String: Any] else {
            if st != 400 && st != -1 { offUntil = Date().addingTimeInterval(600); available = false }
            return
        }
        for tr in (d["trips"] as? [[String: Any]]) ?? [] {
            for l in (tr["legs"] as? [[String: Any]]) ?? [] {
                let n = Transit.text((l["product"] as? [String: Any])?["number"])
                if !n.isEmpty, let lv = ["LOW": 1, "MEDIUM": 2, "HIGH": 3][((l["crowdForecast"] as? String) ?? "").uppercased()] { crowd[n] = lv }
            }
        }
        if Date() >= offUntil { available = true }
    }

    /// Carriages, seats and the layout along the platform (kept 15 min).
    func trainSize(num: String, code: String) async -> TrainSize? {
        let k = "\(num)@\(code)"
        if let c = sizes[k], Date().timeIntervalSince(c.at) < 900 { return c.v }
        if code.hasPrefix("be:") {
            // (0.42.17) iRail's composition: carriages and seats, no drawing
            guard num.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            let a = await Self.fetchData("/be/composition?id=\(num)")
            if a.status == -1 { return sizes[k]?.v }
            let v: TrainSize? = IRail.composition(a.data).map { TrainSize(cars: $0.cars, seats: $0.seats, cut: false, layout: nil) }
            sizes[k] = (Date(), v)
            return v
        }
        guard Date() >= offUntil else { return sizes[k]?.v }
        let (j, st) = await fetch("/ns/train?num=\(num)&station=\(code)&features=zitplaats")
        guard let d = j as? [String: Any] else {
            if st == 501 { offUntil = Date().addingTimeInterval(600) }
            if st != -1 { sizes[k] = (Date(), nil) }
            return sizes[k]?.v
        }
        let parts = (d["materieeldelen"] as? [[String: Any]]) ?? []
        var seats = 0
        for m in parts {
            let z = (m["zitplaatsen"] as? [String: Any]) ?? [:]
            seats += Int(Self.num(z["zitplaatsEersteKlas"]) + Self.num(z["zitplaatsTweedeKlas"]))
        }
        let length = Int(Self.num(d["lengte"]))
        let cars = length > 0 ? length : parts.reduce(0) { $0 + ((($1["bakken"] as? [Any]) ?? []).count) }
        let v = cars > 0 ? TrainSize(cars: cars, seats: seats, cut: (d["ingekort"] as? Bool) ?? false, layout: Self.layout(d)) : nil
        sizes[k] = (Date(), v)
        return v
    }

    /// Where 1st class is in each kind of NS train, from NS's own drawings (share of the unit's length). (0.31.1) From
    /// `SeatClass`'s per-coach table (read off the drawings); the Eurocity's drawing isn't served, so its old zone stays.
    private static func class1(_ key: String) -> [[Double]]? {
        if let z = SeatClass.unitZones(key) { return z.isEmpty ? nil : z.map { [$0.a, $0.b] } }
        return ["i11_eurocity": [[0.708, 0.851]]][key]
    }
    nonisolated static let cab = 0.045

    private static func layout(_ d: [String: Any]) -> TrainLayout? {
        let parts = (d["materieeldelen"] as? [[String: Any]]) ?? []
        let sum = parts.reduce(0.0) { $0 + num($1["breedte"]) }
        let total = num(d["lengteInPixels"]) > 0 ? num(d["lengteInPixels"]) : sum
        guard total > 0, !parts.isEmpty else { return nil }
        var x = 0.0
        var units: [TrainUnit] = []
        for m in parts {
            let w = num(m["breedte"])
            var key = ((m["afbeelding"] as? String) ?? "").split(separator: "/").last.map(String.init) ?? ""
            if key.hasSuffix(".png") { key = String(key.dropLast(4)) }
            // Every unit has a driver's cab at both ends; 1st class near an end starts right behind it.
            let zones = class1(key.lowercased()).map { list in
                list.map { z -> TrainZone in
                    let a = z[0] < 0.08 ? cab : z[0], b = z[1] > 0.92 ? 1 - cab : z[1]
                    return TrainZone(a: (x + a * w) / total, b: (x + b * w) / total)
                }
            }
            let type: String = (m["type"] as? String) ?? (m["materieelType"] as? String) ?? ""
            let seats: Int? = ((m["zitplaatsen"] as? [String: Any])?["zitplaatsEersteKlas"] as? NSNumber)?.intValue
            units.append(TrainUnit(x: x / total, w: w / total, zones: zones, cars: ((m["bakken"] as? [Any]) ?? []).count,
                                   kind: type.isEmpty ? key : type, drawing: key.lowercased(), firstSeats: seats))
            x += w
        }
        let letters = ((d["perronVoorzieningen"] as? [[String: Any]]) ?? []).compactMap { p -> PlatformLetter? in
            guard (p["type"] as? String) == "PERRONLETTER", let l = p["description"] as? String, !l.isEmpty, p["paddingLeft"] != nil else { return nil }
            let pl = num(p["paddingLeft"])
            guard pl >= -0.03 * total, pl <= 1.03 * total else { return nil }
            return PlatformLetter(letter: l, x: pl / total)
        }
        let rr = d["rijrichting"] as? String
        return TrainLayout(units: units, letters: letters, dir: rr == "LINKS" ? "left" : rr == "RECHTS" ? "right" : nil)
    }

    // MARK: (0.52.1) what NS says about a train: it ends early, it's shorter, a warning

    /// One board row that NS says something about.
    struct NoteRow: Equatable {
        let num: String
        let planned: Date?
        let notices: [TrainNotice.Notice]
        var direction = ""
    }
    /// One line on screen for a train (`TrainNoticeLines`).
    struct NoticeLine: Identifiable, Equatable {
        var id: String { "\(num)|\(kind.rawValue)|\(text)" }
        let num: String
        let kind: TrainNotice.Kind
        let text: String
        let warn: Bool
        let cut: TrainNotice.Cut
        let notice: TrainNotice.Notice
    }
    /// By station code: the rows of its board that carry a notice.
    @Published private(set) var notes: [String: [NoteRow]] = [:]
    /// By trip id: its stops' names in order (for whether an early end cuts your ride).
    @Published private(set) var stopNames: [String: [String]] = [:]
    private var stopsAsked: Set<String> = []
    private var boardsAsked: [String: Date] = [:]

    private func keepNotes(_ code: String, _ list: [NSDeparture]) {
        let rows: [NoteRow] = list.compactMap { d in
            let n = TrainNotice.notices(d.messages, cancelled: false)
            return n.isEmpty ? nil : NoteRow(num: d.num, planned: d.planned, notices: n, direction: d.direction)
        }
        if notes[code] != rows { notes[code] = rows }
    }

    /// The notices of a train leaving `code` (by its number, else its planned time; (travel S1c review) a row with its
    /// number but another day's planned time is another run, `TrainNotice.sameRun`).
    func notices(code: String, num: String, planned: Date) -> [TrainNotice.Notice] {
        guard let rows = notes[code] else { return [] }
        let row: NoteRow? = rows.first { TrainNotice.sameRun(num: num, rowNum: $0.num, rowPlanned: $0.planned, planned: planned) }
        return row?.notices ?? []
    }

    /// (travel S1c review) The station's board as last read still lists that run (NS's board stops listing a train
    /// once it has left). False with no board read.
    func lists(code: String, num: String, planned: Date) -> Bool {
        boards[code]?.list.contains { TrainNotice.sameRun(num: num, rowNum: $0.num, rowPlanned: $0.planned, planned: planned) } ?? false
    }

    /// The lines to show for a train ride. `exit`: where you get off it (nil: not your ride, a board's row). Asks for
    /// the station's board when it hasn't been looked at lately, and for the train's stops when it ends early.
    func noticeLines(_ r: Ride, exit: String?) -> [NoticeLine] {
        guard r.isTrain, let code = Self.railCode(stopId: r.fromId, name: r.fromStop, lat: r.fromLat, lon: r.fromLon) else { return [] }
        if boards[code] == nil, Date().timeIntervalSince(boardsAsked[code] ?? .distantPast) > 120 {
            boardsAsked[code] = Date()
            Task { @MainActor in _ = await self.board(code) }
        }
        let list = notices(code: code, num: r.num, planned: r.scheduledDeparture).filter { $0.kind != .cancelled }
        guard !list.isEmpty else { return [] }
        let dutch = TrainNotice.dutch(Locale.preferredLanguages)
        return list.map { n in
            var cut: TrainNotice.Cut = .no
            if n.kind == .endsEarly, let st = n.station {
                if let e = exit, !e.isEmpty {
                    let stops = stopNames[r.tripId]
                    if stops == nil { wantStops(r.tripId) }
                    cut = TrainNotice.cut(endsAt: st, exit: e, stops: stops, from: r.fromStop)
                } else {
                    cut = .may
                }
            }
            return NoticeLine(num: r.num, kind: n.kind, text: TrainNotice.line(n, exit: exit, cut: cut, dutch: dutch),
                              warn: TrainNotice.warns(n, cut: cut), cut: cut, notice: n)
        }
    }

    /// A board's row (no train number, no exit): by its planned time and where it goes.
    func boardLines(code: String, planned: Date, headsign: String) -> [NoticeLine] {
        if boards[code] == nil, Date().timeIntervalSince(boardsAsked[code] ?? .distantPast) > 120 {
            boardsAsked[code] = Date()
            Task { @MainActor in _ = await self.board(code) }
        }
        guard let rows = notes[code] else { return [] }
        let row: NoteRow? = rows.first { r in
            guard let p = r.planned, abs(p.timeIntervalSince(planned)) < 60 else { return false }
            return headsign.isEmpty || r.direction.isEmpty || TrainNotice.same(r.direction, headsign)
        }
        guard let row else { return [] }
        let dutch = TrainNotice.dutch(Locale.preferredLanguages)
        return row.notices.filter { $0.kind != .cancelled }.map { n in
            let cut: TrainNotice.Cut = n.kind == .endsEarly ? .may : .no
            return NoticeLine(num: row.num, kind: n.kind, text: TrainNotice.line(n, exit: nil, cut: cut, dutch: dutch),
                              warn: TrainNotice.warns(n, cut: cut), cut: cut, notice: n)
        }
    }

    /// The train's stops, once per trip (for `TrainNotice.cut`).
    func wantStops(_ tripId: String) {
        guard !tripId.isEmpty, stopNames[tripId] == nil, stopsAsked.insert(tripId).inserted else { return }
        Task { @MainActor in
            let s: [TripStop] = await Transit.tripStops(tripId)
            if !s.isEmpty { self.stopNames[tripId] = s.map(\.name) } else { self.stopsAsked.remove(tripId) }
        }
    }

    /// The stops of a train trip, asked for and awaited (the cut-short notification).
    func stopsNow(_ tripId: String) async -> [String]? {
        if let s = stopNames[tripId] { return s }
        guard !tripId.isEmpty else { return nil }
        let s: [TripStop] = await Transit.tripStops(tripId)
        guard !s.isEmpty else { return nil }
        stopNames[tripId] = s.map(\.name)
        return stopNames[tripId]
    }

    // MARK: filling in the trains on screen

    /// Platform, cancellations, crowding and size for the trains in these trips. `from`/`to`: the places they were planned between.
    /// (0.24: at any NS station, and for a trip whose train isn't its first ride: the first train's.)
    func enrich(_ items: [(trip: DoorTrip, from: Place, to: Place)]) async {
        var rail: [(trip: DoorTrip, ride: Ride, code: String, to: String?)] = []
        for i in items {
            if let e = Self.railEnds(i.trip, from: i.from, to: i.to) { rail.append((trip: i.trip, ride: e.ride, code: e.from, to: e.to)) }
        }
        guard !rail.isEmpty else { return }
        let codes = Array(Set(rail.map(\.code)))
        let boardJobs: [@Sendable () async -> Void] = codes.map { c in { @Sendable in _ = await self.board(c) } }
        _ = await Progressive.all(boardJobs)
        var got: [String: TrainSize?] = [:]
        // Platform and cancellations first: they're in once the boards are. Crowding and size follow.
        func fill() {
            for r in rail {
                let f = r.ride, code = r.code
                var i = info[f.id] ?? RailInfo(track: f.platform, plannedTrack: f.plannedPlatform ?? f.platform, cancelled: f.cancelled)
                let m: NSDeparture? = match(code, num: f.num, planned: f.scheduledDeparture)
                if let m {
                    if !m.plannedTrack.isEmpty { i.plannedTrack = m.plannedTrack }
                    if !m.actualTrack.isEmpty { i.track = m.actualTrack }
                }
                // (travel S8b, live-19, INV-35) the flags are this answer's (`TC.Feed.flags`: the newest answer's), never
                // kept from an earlier one: a train the board said was cancelled and now runs again is no longer drawn
                // cancelled (cancelled when the board or the planner says so now)
                let heard = TC.Feed.FeedFlags(t: 0, cancelled: (m?.cancelled ?? false) || f.cancelled,
                                              platformChanged: m?.changed ?? false)
                let flags: TC.Feed.FeedFlags = TC.Feed.flags([heard]) ?? heard
                i.cancelled = flags.cancelled
                i.changed = flags.platformChanged
                let belgian: Bool = code.hasPrefix("be:")
                i.crowd = r.trip.rides.filter(\.isTrain).map { crowd[(belgian ? "be:" : "") + $0.num] ?? 0 }.max() ?? 0
                if let s = got[f.id] { i.size = s }
                info[f.id] = i
            }
        }
        fill()
        var groups: [String: Date] = [:]
        for r in rail {
            guard let b = r.to, b != r.code else { continue }
            let k = "\(r.code)>\(b)", t = r.ride.scheduledDeparture
            if groups[k].map({ t < $0 }) ?? true { groups[k] = t }
        }
        let crowdJobs: [@Sendable () async -> Void] = groups.map { k, at in
            { @Sendable in
                let p = k.split(separator: ">").map(String.init)
                await self.loadCrowd(from: p[0], to: p[1], at: at)
            }
        }
        _ = await Progressive.all(crowdJobs)
        // The sizes of the rides that will be shown, all at once.
        let sized = rail.filter { r in
            let f = r.ride
            return !f.num.isEmpty && f.scheduledDeparture > Date().addingTimeInterval(-600) && f.scheduledDeparture.timeIntervalSinceNow < 6 * 3600
        }
        // One request per ride, however many rows share it.
        var unique: [String: (num: String, code: String)] = [:]
        for r in sized { unique["\(r.ride.num)@\(r.code)"] = (r.ride.num, r.code) }
        let keys = Array(unique.keys)
        let sizeJobs: [@Sendable () async -> (String, TrainSize?)] = keys.map { k in
            let u = unique[k]!
            return { @Sendable in (k, await self.trainSize(num: u.num, code: u.code)) }
        }
        var byKey: [String: TrainSize?] = [:]
        for (k, s) in await Progressive.all(sizeJobs) { byKey[k] = .some(s) }
        for r in sized {
            if let v = byKey["\(r.ride.num)@\(r.code)"] { got[r.ride.id] = .some(v) }
        }
        fill()
    }
}

extension Place {
    /// (0.42.17) In Belgium (`Country`): NS's and the OV-chipkaart's rules don't apply there.
    var inBelgium: Bool {
        let id: String = ids.first { !$0.contains(",") } ?? ""
        return Country.of(id: id, lat: coordinate.latitude, lon: coordinate.longitude) == .be
    }

    /// (0.57.0) As the live-feed rules take a stop (`LiveNeed`): its first real stop id and where it is.
    var liveStop: LiveNeed.Stop {
        LiveNeed.at(id: ids.first { !$0.contains(",") } ?? "", lat: coordinate.latitude, lon: coordinate.longitude)
    }

    /// (0.57.0) Plainly German (`Country.german`): NS's and the OV-chipkaart's rules don't apply there either.
    var inGermany: Bool {
        let id: String = ids.first { !$0.contains(",") } ?? ""
        return Country.german(id: id, lat: coordinate.latitude, lon: coordinate.longitude)
    }
}
