import Foundation

/// (0.54.12, concept V2 "A tab per leg") The ride screen's legs as tabs: Bus 305 | IC | Bus 4, each with its live state
/// under it (live / on time / +2 / timetable, or what NS says: Cancelled, Ends early, Short train), the selected one's
/// panel with that leg's notices (`TrainNotice` words), the change after it (minutes, platform A → B, orange when tight
/// by `ChangeRoom`'s rule, passed in as `tightAfter`) and the trip's final arrival. The current leg's tab is selected
/// unless you picked another on this leg; the selection moves on with the trip. Pure; Android's `RideTabs` is the same,
/// both against docs/ride-tabs-vectors.json.
enum RideTabs {
    /// What NS says about a leg's train, already in words (`TrainNotice.line`) with its warning flag (`TrainNotice.warns`).
    struct Notice: Equatable, Sendable {
        var kind: String            // TrainNotice.Kind's raw value: cancelled, endsEarly, shorter, busy, warning, info
        var text: String
        var warn: Bool
        init(kind: String, text: String, warn: Bool) { self.kind = kind; self.text = text; self.warn = warn }
    }

    /// One leg as the tabs take it. Times in seconds since 1970.
    struct LegIn: Equatable, Sendable {
        var train: Bool
        var line: String            // "305", "IC"
        var name: String            // "Bus 305", "Intercity"
        var from: String
        var to: String
        var dep: Double? = nil      // when it leaves (live when `live`)
        var schedDep: Double? = nil
        var arr: Double? = nil      // when it gets to where you get off
        var schedArr: Double? = nil
        var live = false            // its times are live ones
        var tracked = false         // the current leg: the vehicle is followed live
        var cancelled = false
        var depPlatform: String? = nil
        var arrPlatform: String? = nil
        var walkBefore = 0          // minutes of walking to it (after the leg before)
        var notices: [Notice] = []
        var sizeText: String? = nil // NS's length: "Short train · 4 carriages · 302 seats"
        var sizeWarn = false
        var stand: String? = nil    // where to stand for a short train, when the data says ("Stand at B–C")
        var alternative: String? = nil  // the next way the app already has, for a cancelled one
        var tightAfter = false      // the change after it is tight (`ChangeRoom`), set by the app
        /// (0.57.0) Every stop of the leg plainly German (`Country.onlyGermany`): its live times aren't NS's.
        var german = false
        /// (travel S1c, ride-8) The leg you're on: the frame's delay and label (`TC.Project.tab`) instead of its own live
        /// flag; nil: its own times as before.
        var shown: Shown? = nil

        init(train: Bool, line: String, name: String, from: String, to: String) {
            self.train = train; self.line = line; self.name = name; self.from = from; self.to = to
        }
    }

    /// (travel S1c) The current leg's delay and label as the frame has them: minutes late only from a live, last live
    /// or late time; the label of SPEC 4.2 ("on time" only for a live one); `stale`: a last live time.
    struct Shown: Equatable, Sendable {
        var delay: Int?
        var label: String
        var stale: Bool
        /// It calls at your stop (false: "Doesn’t stop", no time and no lateness).
        var calling: Bool
        init(delay: Int?, label: String, stale: Bool = false, calling: Bool = true) {
            self.delay = delay; self.label = label; self.stale = stale; self.calling = calling
        }
    }

    enum Tone: String, Sendable { case live, ok, late, muted, warn, done }

    struct Tab: Equatable, Sendable {
        let chip: String
        let train: Bool
        let at: String              // "now", "07:43"
        let state: String           // "live", "on time", "+2", "timetable", "Cancelled", "Ends early", "Short train", "done"
        let tone: Tone
        let struck: Bool            // cancelled: the tab is struck through
        let selected: Bool
        let aria: String
    }

    struct Banner: Equatable, Sendable {
        let kind: String            // cancelled, endsEarly, late, short, busy, warning, info
        let title: String
        let detail: String?
        let warn: Bool
    }

    struct Change: Equatable, Sendable {
        let minutes: Int
        let text: String            // "Change 16 min · K → 5 · 4 min walk"
        let warn: Bool
    }

    // MARK: selection

    /// The tab to show: the one you picked while on this leg (`pickedOn` the leg index then), else the current leg's.
    static func selected(current: Int, count: Int, picked: Int?, pickedOn: Int?) -> Int {
        guard count > 0 else { return 0 }
        let cur: Int = min(max(0, current), count - 1)
        guard let p = picked, let on = pickedOn, on == current, p >= 0, p < count else { return cur }
        return p
    }

    // MARK: the live state

    /// (0.54.26) The leg you're on: `tracked` (followed by its own live position) and `live` (its times are live). A train
    /// has no live position, so it goes by its timetable's way (`byTimetable`), but its time at your stop can still be
    /// NS's live one (`liveTimes`): 9 December the IC said "NS live times · on time" at 08:50 and "now · timetable" once
    /// on board. Live when either is.
    static func onBoard(tracked: Bool, liveTimes: Bool) -> (tracked: Bool, live: Bool) {
        (tracked, tracked || liveTimes)
    }

    /// Minutes late (negative: early; 0 when not live). The current leg by its arrival, one still to come by its departure.
    static func late(_ l: LegIn, current: Bool) -> Int {
        if current, let s = l.shown { return s.calling ? (s.delay ?? 0) : 0 }
        guard l.live else { return 0 }
        let byArr: Int? = mins(l.arr, l.schedArr)
        let byDep: Int? = mins(l.dep, l.schedDep)
        return (current ? (byArr ?? byDep) : (byDep ?? byArr)) ?? 0
    }

    private static func mins(_ a: Double?, _ b: Double?) -> Int? {
        guard let a, let b else { return nil }
        return Int(((a - b) / 60).rounded())
    }

    private static func has(_ l: LegIn, _ kind: String, warnOnly: Bool = false) -> Notice? {
        l.notices.first { $0.kind == kind && (!warnOnly || $0.warn) }
    }

    static func isCancelled(_ l: LegIn) -> Bool { l.cancelled || has(l, "cancelled") != nil }
    static func isShort(_ l: LegIn) -> Bool { l.sizeWarn || has(l, "shorter") != nil }

    /// The words under a tab and their tone. Done legs "done"; then cancelled, an early end that matters, late, short;
    /// else "live" (the one you're on, followed live), "on time" (live times) or "timetable".
    /// (0.54.28) `now`: a leg before the current one whose ride still leaves later is "skipped", never "done" (field,
    /// 9 December 17:40: "141 17:53 done" at 17:40, `OwnCalls.legDone`).
    static func state(_ l: LegIn, index k: Int, current: Int, now: Double? = nil) -> (text: String, tone: Tone) {
        if k < current { return OwnCalls.legDone(index: k, current: current, departure: l.dep, now: now) ? ("done", .done) : ("skipped", .muted) }
        if isCancelled(l) { return ("Cancelled", .warn) }
        if has(l, "endsEarly", warnOnly: true) != nil { return ("Ends early", .warn) }
        if k == current, let s = l.shown, !s.calling { return ("Doesn’t stop", .warn) }
        let m: Int = late(l, current: k == current)
        if m >= 1 { return ("+\(m)", .late) }
        if isShort(l) { return ("Short train", .warn) }
        if k == current && l.tracked { return ("live", .live) }
        if k == current, let s = l.shown { return shownState(s) }
        // (travel S3b, parity with Android) the next ride's tab from the frame: missed, may have left, look out (warn), on
        // it, or its label (or "last known") as the current one's; nothing said: as before
        if k == current + 1, let s = l.shown {
            if [missedWord, maybeWord, lookOutWord].contains(s.label) { return (s.label, .warn) }
            if s.label == madeWord { return (madeWord, .ok) }
            if s.calling, !s.label.isEmpty || s.stale { return shownState(s) }
        }
        if l.live { return ("on time", .ok) }
        return ("timetable", .muted)
    }

    /// (travel S3b) The next ride's tab when the frame calls it missed, maybe missed, look out, or made.
    static let missedWord: String = "missed"
    static let maybeWord: String = "may have left"
    static let lookOutWord: String = "look out"
    static let madeWord: String = "on it"

    /// (travel S1c) The current leg's words from the frame's label: "on time" (a live time), "2 early", "timetable",
    /// "planned"; a last live time with no lateness "last known"; else "estimate". Never "on time" from a time that isn't
    /// live.
    static func shownState(_ s: Shown) -> (text: String, tone: Tone) {
        if s.label == "on time" { return ("on time", .ok) }
        if s.label.hasSuffix(" early") { return (s.label, .ok) }
        if !s.label.isEmpty && !s.label.hasPrefix("+") { return (s.label, .muted) }
        return (s.stale ? "last known" : "estimate", .muted)
    }

    /// The chip's words: a train by its kind ("IC", "SPR"), a bus by its number.
    static func chip(_ l: LegIn) -> String { l.line.isEmpty ? (l.train ? "Train" : "Bus") : l.line }

    /// (travel S1c review) The current leg's footer while the one you're on doesn't call at your stop: the frame's
    /// words when NS says it ends early today ("This train ends at Tilburg today", `cutWords`), else "No change at X:
    /// this train doesn't stop there".
    static func offFooter(isTrain: Bool, stop: String, cutWords: String?) -> String {
        cutWords ?? OwnCalls.footer(isTrain: isTrain, stop: stop)
    }

    static func tabs(_ legs: [LegIn], current: Int, selected sel: Int, clock: (Double) -> String, now: Double? = nil) -> [Tab] {
        legs.enumerated().map { k, l in
            let s = state(l, index: k, current: current, now: now)
            let at: String = k == current ? "now" : (l.dep.map(clock) ?? "–")
            let when: String = k == current ? "riding now" : (l.dep.map { "at \(clock($0))" } ?? "time not known")
            let aria: String = "\(l.name), \(when), \(s.text)"
            return Tab(chip: chip(l), train: l.train, at: at, state: s.text, tone: s.tone, struck: isCancelled(l), selected: k == sel, aria: aria)
        }
    }

    // MARK: the panel

    /// The panel's title: "Bus 305 to Eindhoven Centraal", "Intercity to Breda".
    static func title(_ l: LegIn) -> String { "\(l.name) to \(l.to)" }

    /// Under it: "Uden → Eindhoven Centraal · GPS ±8 m", "leaves in 37 min · NS live times", "times from the timetable".
    static func sub(_ l: LegIn, index k: Int, current: Int, now: Double, gps: Int?) -> String {
        let way: String = "\(l.from) → \(l.to)"
        if k == current { return gps.map { "\(way) · GPS ±\($0) m" } ?? way }
        if k < current { return way }
        if isCancelled(l) { return way }
        guard let d = l.dep else { return way }
        let m = Int(((d - now) / 60).rounded(.down))
        let src: String = l.live ? liveWords(train: l.train, german: l.german) : "times from the timetable"
        if m >= 1 { return "leaves in \(m) min · \(src)" }
        return "\(way) · \(src)"
    }

    /// (0.57.0) Whose live times: "NS live times" for a train, unless the leg is German (a Belgian live train says it
    /// as before); "live times" for anything else. docs/germany-vectors.json `liveWords`.
    static func liveWords(train: Bool, german: Bool) -> String { train && !german ? "NS live times" : "live times" }

    /// What the panel says about the leg, most urgent first: cancelled (with the next way when the app has one), an early
    /// end, late ("+3 min", the new time and the old), a short train (with where to stand when known), then NS's other lines.
    static func banners(_ l: LegIn, current: Bool, clock: (Double) -> String) -> [Banner] {
        var out: [Banner] = []
        if isCancelled(l) {
            let detail: String = l.alternative ?? "This \(l.train ? "train" : "bus") doesn’t run. Find another way on the trip page."
            out.append(Banner(kind: "cancelled", title: "Cancelled", detail: detail, warn: true))
            return out
        }
        if let e = has(l, "endsEarly") {
            out.append(Banner(kind: "endsEarly", title: e.text, detail: nil, warn: e.warn))
        }
        let m: Int = late(l, current: current)
        if m >= 1 {
            out.append(Banner(kind: "late", title: "+\(m) min", detail: lateDetail(l, current: current, clock: clock), warn: true))
        }
        if isShort(l) {
            let n: Notice? = has(l, "shorter")
            let title: String = l.sizeWarn ? (l.sizeText ?? "Short train") : (n?.text ?? "Short train")
            var detail: String? = l.stand
            if l.sizeWarn, let t = n?.text { detail = [t, l.stand].compactMap { $0 }.joined(separator: " · ") }
            out.append(Banner(kind: "short", title: title, detail: detail, warn: true))
        }
        for n in l.notices where ["busy", "warning", "info"].contains(n.kind) {
            out.append(Banner(kind: n.kind, title: n.text, detail: nil, warn: n.warn))
        }
        return out
    }

    private static func lateDetail(_ l: LegIn, current: Bool, clock: (Double) -> String) -> String? {
        if current, let a = l.arr {
            let was: String = l.schedArr.map { " (was \(clock($0)))" } ?? ""
            return "There at \(clock(a))\(was)"
        }
        guard let d = l.dep else { return nil }
        let was: String = l.schedDep.map { " (was \(clock($0)))" } ?? ""
        return "Leaves at \(clock(d))\(was)"
    }

    // MARK: the change, the end

    /// The change from `a` onto `b`: "Change 16 min · K → 5 · 4 min walk"; orange when tight, it leaves before you're
    /// there, or `b` is cancelled.
    static func change(_ a: LegIn, _ b: LegIn) -> Change? {
        guard let arr = a.arr, let dep = b.dep else { return nil }
        let m = Int(((dep - arr) / 60).rounded(.down))
        var parts: [String] = [m < 0 ? "It leaves before you’re there" : "Change \(m) min"]
        if let p = platforms(a.arrPlatform, b.depPlatform) { parts.append(p) }
        if b.walkBefore > 0 { parts.append("\(b.walkBefore) min walk") }
        let warn: Bool = a.tightAfter || m < 0 || isCancelled(b)
        return Change(minutes: m, text: parts.joined(separator: " · "), warn: warn)
    }

    /// "K → 5", "to 5", "from K"; nil: neither known.
    static func platforms(_ a: String?, _ b: String?) -> String? {
        let x: String? = clean(a), y: String? = clean(b)
        switch (x, y) {
        case let (x?, y?): return x == y ? "same platform \(x)" : "\(x) → \(y)"
        case let (nil, y?): return "to \(y)"
        case let (x?, nil): return "from \(x)"
        default: return nil
        }
    }

    private static func clean(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        return t
    }

    /// The last leg's line: "Walk 3 min to BUas · there at 08:33", "There at 08:33".
    static func end(walk: Int, place: String, at: Double?, clock: (Double) -> String) -> String {
        let there: String = at.map { "there at \(clock($0))" } ?? ""
        if walk > 0 { return there.isEmpty ? "Walk \(walk) min to \(place)" : "Walk \(walk) min to \(place) · \(there)" }
        return there.isEmpty ? place : "T" + there.dropFirst()
    }

    /// The next leg's stop rows: green "next · in 2 min" only when the minutes are live and 10 or fewer.
    static func nextTag(minutes: Int, live: Bool) -> (text: String, green: Bool) {
        if minutes <= 0 { return ("now", live) }
        return ("next · in \(minutes) min", live && minutes <= 10)
    }

    /// The big countdown is green only when its minutes are live and 10 or fewer.
    static func greenMinutes(_ minutes: Int?, live: Bool) -> Bool {
        guard let m = minutes else { return false }
        return live && m <= 10
    }

    /// Where to stand for a train along the platform: the platform letters its length covers (`start`, `end` and the
    /// letters' `x` on the same 0…1 scale as NS's drawing). "Stand at B–C"; nil when NS gives no letters there.
    static func stand(start: Double, end: Double, letters: [(letter: String, x: Double)]) -> String? {
        let inside: [(letter: String, x: Double)] = letters.filter { $0.x >= start - 0.03 && $0.x <= end + 0.03 }.sorted { $0.x < $1.x }
        guard let a = inside.first, let b = inside.last else { return nil }
        return a.letter == b.letter ? "Stand at \(a.letter)" : "Stand at \(a.letter)–\(b.letter)"
    }

    // MARK: a demo, to see each state

    enum Demo: String, CaseIterable, Sendable { case normal, late, short, cancelled, endsEarly }

    /// The demo ride's legs: your pretend bus, then an Intercity and a bus, the Intercity in the state to check.
    static func demoLegs(first: LegIn, state: Demo, now: Double, clock: (Double) -> String) -> [LegIn] {
        let arr: Double = first.arr ?? (now + 150)
        var ic = LegIn(train: true, line: "IC", name: "Intercity", from: first.to, to: "Breda")
        ic.dep = arr + 16 * 60
        ic.schedDep = ic.dep
        ic.arr = arr + 47 * 60
        ic.schedArr = ic.arr
        ic.live = true
        ic.depPlatform = "5"
        ic.arrPlatform = "7"
        ic.walkBefore = 4
        var bus = LegIn(train: false, line: "4", name: "Bus 4", from: "Breda Station", to: "Nassausingel")
        bus.dep = arr + 55 * 60
        bus.schedDep = bus.dep
        bus.arr = arr + 63 * 60
        bus.depPlatform = "D"
        bus.walkBefore = 3
        switch state {
        case .normal: break
        case .late:
            ic.dep = (ic.schedDep ?? 0) + 3 * 60
            ic.arr = (ic.schedArr ?? 0) + 3 * 60
            ic.tightAfter = true
        case .short:
            ic.sizeText = "Short train · 4 carriages · 302 seats"
            ic.sizeWarn = true
            ic.stand = "Stand at B–C"
            ic.notices = [Notice(kind: "shorter", text: "Shorter train, extra busy and may be full", warn: true)]
        case .cancelled:
            ic.cancelled = true
            ic.alternative = "Next: Intercity at \(clock((ic.dep ?? 0) + 30 * 60)) from platform 5"
        case .endsEarly:
            ic.notices = [Notice(kind: "endsEarly", text: "Ends at Tilburg (broken-down train) — you need another train to Breda", warn: true)]
        }
        var f = first
        f.tightAfter = false
        return [f, ic, bus]
    }
}
