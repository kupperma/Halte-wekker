import CryptoKit
import Foundation

// Live link payload v2 (relay 2026-11-27), Android's `LiveTripV2.kt`: the whole trip for the live page, from plain values
// so it's tested without the trip or the UI, byte for byte against docs/live-link-vectors.json (the same vector the page's
// own script and Android check). Inside the same lock as v1 (`LiveCrypto`); every v1 field is still there for a page
// before it. Also here: the messages a link's viewers send the sharer, the sharer's answers, whose name a link carries,
// and the app's own address for a link. Foundation and CryptoKit only.

/// One leg of the trip: a ride ("bus", "train", "tram", "metro", "ferry") or a walk ("walk", with `mins`).
struct LiveLeg: Codable, Equatable {
    var mode: String
    var line: String? = nil
    var num: String? = nil
    /// The line's colour, "RRGGBB" (none for a walk).
    var color: String? = nil
    var from: String
    var to: String
    var dep: Int? = nil
    var arr: Int? = nil
    var depPlatform: String? = nil
    var arrPlatform: String? = nil
    /// The coach and deck you shared for this train (only then).
    var coach: Int? = nil
    var deck: String? = nil
    var late: Int? = nil
    var mins: Int? = nil
    /// (0.42.10) This leg's own road, encoded as the state's `shape`: the next two rides' (≤ 80 points), else where it goes
    /// from and to (two points); the current ride's only when the state has no road or stops of its own.
    var shape: String? = nil
    /// (relay 2026-12-07) A later ride's stops, where you get on to where you get off (the next `legStops` rides): the
    /// page lists them behind "Show N stops" and draws them on the map. An older page ignores them.
    var stops: [LiveStop]? = nil
    /// (relay 2026-12-07) What NS says about this train (`TrainNotice`): the page says it in the app's words.
    var notes: [LiveNote]? = nil
}

/// A stop of the leg you're on (from where you got on to where you get off).
struct LiveStop: Codable, Equatable {
    var name: String
    var lat: Double
    var lon: Double
    var t: Int? = nil
    /// (relay 2026-12-07) Its planned time, when the live one (`t`) is a minute or more off it: the page shows "+N".
    var p: Int? = nil
}

/// (relay 2026-12-07) One thing NS says about a train: "cancelled", "endsEarly" (at `st`, because of `r`; `cut`: "yes"
/// it ends before your stop, "may", "no"), "shorter", "busy". The page words it as `TrainNotice.line` does.
struct LiveNote: Codable, Equatable {
    var k: String
    var st: String? = nil
    var r: String? = nil
    var cut: String? = nil
}

/// "Listening now" (`MusicShare`): what you listen to, shown on the page while it’s under 10 minutes old.
struct LiveMusic: Codable, Equatable {
    var title: String
    var artist: String? = nil
    var app: String? = nil
    var url: String? = nil
    var coverUrl: String? = nil
    /// ISO 8601 ("2027-01-15T07:59:00Z").
    var at: String
    /// (0.42.21, live links only) The Last.fm username the song comes from, and "spotify" | "lastfm": the page then asks
    /// the relay what plays now itself, so the song is new while the phone is quiet.
    var fm: String? = nil
    var fmApp: String? = nil
}

enum LiveTripV2 {
    static let maxLegs = 12
    static let maxStops = 60
    static let maxShape = 200
    /// A later leg's road at most (points), for the next `legRoads` rides.
    static let maxLegShape = 80
    static let legRoads = 2
    /// The whole state's JSON at most (bytes): over it the road goes, then the stops.
    static let budget = 12_000

    struct LegIn: Equatable {
        var mode: String
        var line: String? = nil
        var num: String? = nil
        var from: String
        var to: String
        var dep: Double? = nil
        var arr: Double? = nil
        var depPlatform: String? = nil
        var arrPlatform: String? = nil
        var coach: Int? = nil
        var deck: String? = nil
        var late: Int? = nil
        var mins: Int? = nil
        /// (0.42.10) Where it starts and ends, and its vehicle's whole road when saved (cut here to this leg).
        var fromPt: GeoPoint? = nil
        var toPt: GeoPoint? = nil
        var road: [GeoPoint] = []
        /// (relay 2026-12-07) Its stops (a later ride's: sent for the next `legStops`), and what NS says about it.
        var stops: [StopIn] = []
        var notes: [LiveNote] = []
    }

    struct StopIn: Equatable {
        var name: String
        var lat: Double
        var lon: Double
        var t: Double? = nil
        /// (relay 2026-12-07) The planned time.
        var p: Double? = nil
    }

    /// (relay 2026-12-07) A later ride's stops at most, for the next this many rides.
    static let maxLegStops = 30
    static let legStops = 3
    static let noteKinds: [String] = ["cancelled", "endsEarly", "shorter", "busy"]

    /// A stop as sent: its planned time only when it's a minute or more off the live one.
    static func stop(_ x: StopIn) -> LiveStop {
        var o = LiveStop(name: clean(x.name, 40), lat: r5(x.lat), lon: r5(x.lon), t: whole(x.t))
        if let t = x.t, let p = x.p, abs(t - p) >= 60 { o.p = whole(p) }
        return o
    }

    /// The notes as sent: known kinds only, one of each, in `noteKinds`' order; an early end needs its station.
    static func notes(_ list: [LiveNote]) -> [LiveNote]? {
        var out: [LiveNote] = []
        for k in noteKinds {
            guard let n = list.first(where: { $0.k == k && (k != "endsEarly" || !clean($0.st, 40).isEmpty) }) else { continue }
            var o = LiveNote(k: k)
            if k == "endsEarly" {
                o.st = clean(n.st, 40)
                let r: String = clean(n.r, 60)
                o.r = r.isEmpty ? nil : r
                o.cut = ["yes", "may", "no"].contains(n.cut ?? "") ? n.cut : "may"
            }
            out.append(o)
        }
        return out.isEmpty ? nil : out
    }

    /// A later ride's stops: at most `maxLegStops` (the first ones and the last).
    static func legStopsOut(_ list: [StopIn]) -> [LiveStop]? {
        guard list.count >= 2 else { return nil }
        let src: [StopIn] = list.count > maxLegStops ? Array(list.prefix(maxLegStops - 1)) + [list[list.count - 1]] : list
        return src.map(stop)
    }

    struct Vehicle: Equatable {
        var lat: Double
        var lon: Double
        var at: Double
    }

    struct Trip: Equatable {
        var legs: [LegIn]
        var leg: Int
        /// The current leg's stops, where you got on to where you get off.
        var stops: [StopIn] = []
        /// The road its bus or train takes (all of it: cut here to your part).
        var shape: [GeoPoint] = []
        /// The vehicle's own GPS (the open feeds), when there's a fresh fix.
        var vehicle: Vehicle? = nil
        var face: String? = nil
        /// This app reads messages (the page shows its message box).
        var inbox: Bool = true
        var music: LiveMusic? = nil
        /// (0.42.10) The version of your picture the relay has (`LiveFace`), when it has one.
        var pic: Int? = nil
        /// (travel S4) The first of `stops` the vehicle hasn't passed, by where it is (the frame's rows); nil: by the
        /// clock, as before. (Not `next`: the live link's own code reads no `.next`, S3a A.2.)
        var aheadFrom: Int? = nil
    }

    /// A name or place as sent: no control characters, single spaces, at most `max` characters.
    static func clean(_ s: String?, _ max: Int) -> String {
        guard let s else { return "" }
        let words: [Substring] = s.split(whereSeparator: { $0.isWhitespace })
        let kept: [String] = words.map { w in
            String(String.UnicodeScalarView(w.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
        }
        let one: String = kept.filter { !$0.isEmpty }.joined(separator: " ")
        return String(one.prefix(max)).trimmingCharacters(in: .whitespaces)
    }

    /// In 1e-5 degrees, half away from zero (the same on every platform).
    static func q(_ x: Double) -> Int64 {
        let a: Double = (abs(x) * 1e5 + 0.5).rounded(.down)
        return Int64(x < 0 ? -a : a)
    }

    static func r5(_ x: Double) -> Double { Double(q(x)) / 1e5 }

    /// A line's colour by kind (the app's own: bus orange, every NS train NS blue (0.54.22: `HWTokens.train`), tram purple).
    static func color(_ mode: String, _ line: String?) -> String? {
        switch mode {
        case "walk": return nil
        case "train": return String(format: "%06X", HWTokens.train.fill)
        case "tram", "metro": return "7A55B0"
        case "ferry": return "2A7898"
        default: return "E0632E"
        }
    }

    // MARK: the road

    static func encode(_ pts: [(Int64, Int64)]) -> String {
        var out: String = ""
        var pa: Int64 = 0
        var po: Int64 = 0
        func e(_ v0: Int64) {
            var v: Int64 = v0 < 0 ? ~(v0 << 1) : v0 << 1
            while v >= 32 {
                out.unicodeScalars.append(Unicode.Scalar(UInt8((32 | (v & 31)) + 63)))
                v >>= 5
            }
            out.unicodeScalars.append(Unicode.Scalar(UInt8(v + 63)))
        }
        for p in pts {
            e(p.0 - pa)
            e(p.1 - po)
            pa = p.0
            po = p.1
        }
        return out
    }

    private static func nearest(_ pts: [(Int64, Int64)], _ p: (Int64, Int64), from: Int) -> Int {
        var best: Int = from
        var bd: Int64 = .max
        for i in from..<pts.count {
            let dy: Int64 = pts[i].0 - p.0
            let dx: Int64 = pts[i].1 - p.1
            let d: Int64 = dy * dy + dx * dx
            if d < bd { bd = d; best = i }
        }
        return best
    }

    /// Douglas–Peucker in 1e-5 degrees, `tol` of them.
    static func simplify(_ pts: [(Int64, Int64)], tol: Int64) -> [(Int64, Int64)] {
        guard pts.count >= 3 else { return pts }
        var keep: [Bool] = Array(repeating: false, count: pts.count)
        keep[0] = true
        keep[pts.count - 1] = true
        var stack: [(Int, Int)] = [(0, pts.count - 1)]
        let t2: Double = Double(tol * tol)
        while let pair = stack.popLast() {
            let (a, b) = pair
            if b - a < 2 { continue }
            let ay: Int64 = pts[a].0
            let ax: Int64 = pts[a].1
            let dy: Int64 = pts[b].0 - ay
            let dx: Int64 = pts[b].1 - ax
            let len2: Int64 = dx * dx + dy * dy
            var mi: Int = -1
            var md: Double = -1
            for i in (a + 1)..<b {
                let py: Int64 = pts[i].0
                let px: Int64 = pts[i].1
                let d: Double
                if len2 == 0 {
                    d = Double((py - ay) * (py - ay) + (px - ax) * (px - ax))
                } else {
                    let c: Double = Double(dx * (py - ay) - dy * (px - ax))
                    d = c * c / Double(len2)
                }
                if d > md { md = d; mi = i }
            }
            if md > t2 {
                keep[mi] = true
                stack.append((a, mi))
                stack.append((mi, b))
            }
        }
        return pts.enumerated().filter { keep[$0.offset] }.map(\.element)
    }

    /// Your part of the road (nearest the first and the last stop), at most `max` points, encoded; nil: none.
    static func road(_ shape: [GeoPoint], _ stops: [StopIn], max: Int = maxShape) -> String? {
        var pts: [(Int64, Int64)] = shape.map { (q($0.lat), q($0.lon)) }
        let qs: [(Int64, Int64)] = stops.map { (q($0.lat), q($0.lon)) }
        if pts.count < 2 || qs.count < 2 {
            pts = qs
        } else {
            let i0: Int = nearest(pts, qs[0], from: 0)
            let i1: Int = nearest(pts, qs[qs.count - 1], from: i0)
            pts = i1 > i0 ? Array(pts[i0...i1]) : qs
        }
        var d: [(Int64, Int64)] = []
        for p in pts where d.last.map({ $0.0 != p.0 || $0.1 != p.1 }) ?? true { d.append(p) }
        guard d.count >= 2 else { return nil }
        var tol: Int64 = 1
        var r: [(Int64, Int64)] = simplify(d, tol: tol)
        while r.count > max {
            tol *= 2
            r = simplify(d, tol: tol)
        }
        return encode(r)
    }

    private static func https(_ u: String?) -> String? {
        guard let u, u.hasPrefix("https://"), u.count <= 500 else { return nil }
        return u
    }

    private static func whole(_ x: Double?) -> Int? { x.map { Int($0.rounded(.down)) } }

    // MARK: the state

    /// v1's state (`LiveRules.state`) with the whole trip added: v 2.
    static func build(_ base: LiveState, _ t: Trip, now: Date) -> LiveState {
        let legs: [LiveLeg] = t.legs.prefix(maxLegs).map { l in
            let m0: String = clean(l.mode, 12)
            let mode: String = m0.isEmpty ? "bus" : m0
            let line0: String = clean(l.line, 20)
            let line: String? = line0.isEmpty || mode == "walk" ? nil : line0
            let num0: String = clean(l.num, 12)
            var o = LiveLeg(mode: mode, line: line, num: num0.isEmpty || mode != "train" ? nil : num0, color: color(mode, line),
                            from: clean(l.from, 40), to: clean(l.to, 40), dep: whole(l.dep), arr: whole(l.arr))
            let dp: String = clean(l.depPlatform, 8)
            let ap: String = clean(l.arrPlatform, 8)
            o.depPlatform = dp.isEmpty ? nil : dp
            o.arrPlatform = ap.isEmpty ? nil : ap
            if let c = l.coach, (1...30).contains(c) { o.coach = c }
            if l.deck == "upper" || l.deck == "lower" { o.deck = l.deck }
            if mode != "walk", let late = l.late { o.late = max(0, min(600, late)) }
            if mode == "walk", let m = l.mins { o.mins = max(0, min(120, m)) }
            if mode != "walk" { o.notes = notes(l.notes) }
            return o
        }
        let src: [StopIn] = t.stops.count > maxStops ? Array(t.stops.prefix(maxStops - 1)) + [t.stops[t.stops.count - 1]] : t.stops
        let stops: [LiveStop] = src.map(stop)
        let n: Double = now.timeIntervalSince1970
        var s: LiveState = base
        s.v = 2
        s.legs = legs
        s.leg = legs.isEmpty ? nil : max(0, min(legs.count - 1, t.leg))
        s.stops = stops.isEmpty ? nil : stops
        if stops.isEmpty {
            s.next = nil
        } else if base.state == "waiting" {
            s.next = 0
        } else if let k = t.aheadFrom {
            // (travel S4) the frame's first row not passed, kept on the list as sent (the first ones and the last)
            s.next = max(0, min(src.count - 1, k < maxStops - 1 ? k : src.count - 1))
        } else {
            s.next = stops.firstIndex { x in x.t.map { Double($0) > n } ?? false } ?? (stops.count - 1)
        }
        s.shape = road(t.shape, src)
        if let v = t.vehicle {
            s.pos = LiveState.Position(lat: r5(v.lat), lon: r5(v.lon), at: Date(timeIntervalSince1970: v.at.rounded(.down)), src: "gps")
        } else if s.pos != nil {
            s.pos?.src = "phone"
        }
        if let f = t.face, f.range(of: "^[0-9A-Fa-f]{6}$", options: .regularExpression) != nil { s.face = f.uppercased() }
        s.inbox = t.inbox ? true : nil
        if let m = t.music {
            let title: String = clean(m.title, 80)
            if !title.isEmpty {
                let ar: String = clean(m.artist, 60)
                let ap: String = clean(m.app, 20)
                var o = LiveMusic(title: title, artist: ar.isEmpty ? nil : ar, app: ap.isEmpty ? nil : ap, url: https(m.url), coverUrl: https(m.coverUrl), at: m.at)
                if let u = m.fm, MusicShare.validUser(u) {
                    o.fm = u.trimmingCharacters(in: .whitespacesAndNewlines)
                    o.fmApp = m.fmApp == "lastfm" ? "lastfm" : "spotify"
                }
                s.music = o
            }
        }
        if let p = t.pic, p >= 1 { s.pic = p }
        // (0.42.10) each leg's own road from the one before the current (a walk) on: the next two rides' in full
        let cur: Int = s.leg ?? 0
        let own: Bool = s.shape != nil || s.stops != nil
        var straight: [String?] = Array(repeating: nil, count: legs.count)
        var full: [String?] = Array(repeating: nil, count: legs.count)
        // (relay 2026-12-07) the next rides' stops (after the one you're on)
        var lstops: [[LiveStop]?] = Array(repeating: nil, count: legs.count)
        var withStops: Int = 0
        for i in legs.indices where i > cur && legs[i].mode != "walk" && withStops < legStops {
            lstops[i] = legStopsOut(t.legs[i].stops)
            withStops += 1
        }
        var rides: Int = 0
        for i in legs.indices {
            let l: LegIn = t.legs[i]
            let walk: Bool = legs[i].mode == "walk"
            if i < cur - 1 || (i == cur - 1 && !walk) || (i == cur && own) { continue }
            guard let a = l.fromPt, let b = l.toPt else { continue }
            let ends: [StopIn] = [StopIn(name: "", lat: a.lat, lon: a.lon), StopIn(name: "", lat: b.lat, lon: b.lon)]
            straight[i] = road([], ends, max: 2)
            if !walk && i >= cur {
                if rides < legRoads + (own ? 0 : 1) && l.road.count >= 2 { full[i] = road(l.road, ends, max: maxLegShape) }
                rides += 1
            }
        }
        func withShapes() -> LiveState {
            var x: LiveState = s
            x.legs = legs.indices.map { (i: Int) -> LiveLeg in
                var g: LiveLeg = legs[i]
                g.shape = full[i] ?? straight[i]
                g.stops = lstops[i]
                return g
            }
            return x
        }
        if !legs.isEmpty { s = withShapes() }
        // over the budget: the farthest ride's stops first, then the farthest leg's road, the rest of the legs' roads, the road, the stops
        for i in legs.indices.reversed() {
            if bytes(s) <= budget { break }
            if lstops[i] != nil { lstops[i] = nil; s = withShapes() }
        }
        for i in legs.indices.reversed() {
            if bytes(s) <= budget { break }
            if full[i] != nil { full[i] = nil; s = withShapes() }
        }
        if bytes(s) > budget && !legs.isEmpty { s.legs = legs }
        if bytes(s) > budget { s.shape = nil }
        if bytes(s) > budget { s.stops = nil; s.next = nil }
        return s
    }

    static func bytes(_ s: LiveState) -> Int { (try? LiveCrypto.encoder.encode(s))?.count ?? 0 }

    /// A friends account's colour for its initial (the app's own six, picked by the account, as `FriendAvatar`).
    static func face(_ account: String?) -> String {
        let colours: [String] = ["0E7A55", "3B44B0", "0A93B5", "E0632E", "6B3FA0", "1C6E8C"]
        guard let account, !account.isEmpty else { return colours[0] }
        let n: Int = account.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return colours[n % colours.count]
    }
}

/// Whose name a live link carries: your Friends name, else the one you typed for live links; never anyone else's.
enum LiveNames {
    static func sender(friends: String?, typed: String?) -> String {
        let f: String = FriendNames.clean(friends ?? "")
        return f.isEmpty ? FriendNames.clean(typed ?? "") : f
    }
}

/// A message to the sharer from someone with the link: the page sends `fromKind` "web" with the name they typed (or
/// none), an app "app" with its own name and, with a friends account, its account (`friendId`) so the sharer's app shows
/// that friend. Locked with the link's key, AAD "hw-live-msg-v1\n" + token.
struct LiveMessage: Codable, Equatable {
    var from: String = ""
    var fromKind: String = "web"
    var friendId: String? = nil
    var text: String
    var at: Double
}

/// The sharer's answer, which every page of the link shows; AAD "hw-live-reply-v1\n" + token. `re`: the message it answers.
struct LiveReply: Codable, Equatable {
    var text: String
    var at: Double
    var re: Int? = nil
}

enum LiveMessages {
    static let msg = "hw-live-msg-v1"
    static let reply = "hw-live-reply-v1"
    static let maxText = 280
    static let chips: [String] = ["👋 On my way", "I’m at the station", "Running late", "Call me"]

    /// A message as read: text 1–280 characters (cleaned), a name ≤ 40, an account id of 32 hex characters or none.
    static func valid(_ m: LiveMessage) -> LiveMessage? {
        let text: String = LiveTripV2.clean(m.text, maxText)
        guard !text.isEmpty else { return nil }
        let kind: String = m.fromKind == "app" ? "app" : "web"
        var id: String? = nil
        if kind == "app", let f = m.friendId, f.range(of: "^[0-9a-f]{32}$", options: .regularExpression) != nil { id = f }
        return LiveMessage(from: LiveTripV2.clean(m.from, 40), fromKind: kind, friendId: id, text: text, at: m.at.rounded(.down))
    }

    static func seal(_ m: LiveMessage, key: Data, token: String, nonce: AES.GCM.Nonce = AES.GCM.Nonce()) throws -> Data {
        try LiveCrypto.seal(try LiveCrypto.encoder.encode(m), key: key, token: token, kind: msg, nonce: nonce)
    }

    static func open(_ data: Data, key: Data, token: String) -> LiveMessage? {
        guard let p = try? LiveCrypto.open(data, key: key, token: token, kind: msg),
              let m = try? JSONDecoder().decode(LiveMessage.self, from: p) else { return nil }
        return valid(m)
    }

    static func sealReply(_ r: LiveReply, key: Data, token: String, nonce: AES.GCM.Nonce = AES.GCM.Nonce()) throws -> Data {
        try LiveCrypto.seal(try LiveCrypto.encoder.encode(r), key: key, token: token, kind: reply, nonce: nonce)
    }

    static func openReply(_ data: Data, key: Data, token: String) -> LiveReply? {
        guard let p = try? LiveCrypto.open(data, key: key, token: token, kind: reply),
              let r = try? JSONDecoder().decode(LiveReply.self, from: p) else { return nil }
        let t: String = LiveTripV2.clean(r.text, maxText)
        return t.isEmpty ? nil : LiveReply(text: t, at: r.at.rounded(.down), re: r.re)
    }

    /// Who it's from as the sharer's app shows it: the friend (by account), the name they gave, or "Someone with your link".
    static func sender(_ m: LiveMessage, friendName: (String) -> String?) -> String {
        if let id = m.friendId, let n = friendName(id) { return n }
        return m.from.isEmpty ? "Someone with your link" : m.from
    }

    /// "💬 Kim: On my way"
    static func notice(_ m: LiveMessage, friendName: (String) -> String?) -> String { "💬 " + sender(m, friendName: friendName) + ": " + m.text }

    /// The first live link (either form) in a shared or pasted text.
    static func find(_ text: String) -> String? {
        let p = "(https://haltewekker-relay\\.tsfaw1\\.workers\\.dev/live/|haltewekker://live/)[A-Za-z0-9_-]{22}/?#[^\\s]+"
        guard let r = text.range(of: p, options: .regularExpression) else { return nil }
        return String(text[r])
    }
}

/// (0.42.10) Your Friends picture on a live link's page: 128 px, a JPEG of at most 12 KB, locked with the link's key under
/// its own AAD ("hw-live-face-v1\n" + token) and put once at `/live/v1/face` (again when the picture changes); the state's
/// `pic` says which one the relay has, so the page fetches it once. No picture: nothing is put.
enum LiveFace {
    static let kind = "hw-live-face-v1"
    static let side = 128
    static let maxBytes = 12 * 1024
    /// A put that failed is tried again after this long.
    static let retry: TimeInterval = 60

    static func seal(_ jpeg: Data, key: Data, token: String, nonce: AES.GCM.Nonce = AES.GCM.Nonce()) throws -> Data {
        try LiveCrypto.seal(jpeg, key: key, token: token, kind: kind, nonce: nonce)
    }

    static func open(_ data: Data, key: Data, token: String) throws -> Data {
        try LiveCrypto.open(data, key: key, token: token, kind: kind)
    }

    /// Which picture it is (the first 16 bytes of its SHA-256, hex); "" for none.
    static func stamp(_ picture: Data?) -> String {
        guard let picture, !picture.isEmpty else { return "" }
        return SHA256.hash(data: picture).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// Put it now: there is one, the relay doesn't have this one, and the last try isn't too recent.
    static func due(_ stamp: String, sent: String, lastTry: Date?, now: Date) -> Bool {
        !stamp.isEmpty && stamp != sent && (lastTry.map { now.timeIntervalSince($0) >= retry } ?? true)
    }
}
