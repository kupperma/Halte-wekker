import CoreLocation
import SwiftUI

// MARK: words for a ride

enum RideText {
    /// "On time, platform 5" · "3 min late, planned 08:02, now platform 7 (was 5)" · "Cancelled". `saved`: from a saved
    /// answer, which doesn't say it's on time now ("Platform 5", or nothing).
    static func status(_ r: Ride, _ i: RailInfo?, saved: Bool = false) -> (text: String, warn: Bool, ok: Bool) {
        if r.cancelled || i?.cancelled == true { return ("Cancelled", true, false) }
        var parts: [String] = [], warn = false, ok = false
        if !r.live { parts.append("Timetable time") }
        else if r.delay >= 1 { parts.append("\(r.delay) min late"); warn = true }
        else if r.delay <= -1 { parts.append("\(-r.delay) min early"); warn = true }
        else if !saved { parts.append("On time"); ok = true }
        if r.live && abs(r.delay) >= 1 { parts.append("planned \(Fmt.hhmm(r.scheduledDeparture))") }
        if let i, i.trackChanged, let t = i.track, let p = i.plannedTrack { parts.append("now platform \(t) (was \(p))"); warn = true; ok = false }
        else if let t = i?.track ?? r.platform, !t.isEmpty { parts.append("platform \(t)") }
        let st = parts.joined(separator: ", ")
        return (st.prefix(1).uppercased() + st.dropFirst(), warn, ok)
    }

    /// The live line on a boarding pass section.
    static func passLine(_ r: Ride, _ i: RailInfo?) -> PassLine? {
        if r.cancelled || i?.cancelled == true { return PassLine(text: "Cancelled", warn: true) }
        let changed = i?.trackChanged == true
        let track = i?.track ?? r.platform
        let plat: String? = changed ? "now platform \(track ?? "") (was \(i?.plannedTrack ?? ""))" : track.flatMap { $0.isEmpty ? nil : "platform \($0)" }
        if r.live && r.departure.timeIntervalSinceNow < 4 * 3600 {
            let st = r.delay >= 1 ? "\(r.delay) min late" : r.delay <= -1 ? "\(-r.delay) min early" : "On time"
            return PassLine(text: [st, plat].compactMap { $0 }.joined(separator: " · "), warn: changed || abs(r.delay) >= 1)
        }
        guard let plat else { return nil }
        return PassLine(text: plat.prefix(1).uppercased() + plat.dropFirst(), warn: changed)
    }

    static func change(_ mins: Int, _ what: String) -> PassLine { PassLine(text: "\(mins) min to \(what)", warn: mins < 3) }

    /// "under a minute", "4 min"
    static func roughly(km: Double, mode: Mode) -> String {
        let s = km / (mode == .bus ? 40 : 90) * 3600
        return s < 60 ? "under a minute" : "\(Int((s / 60).rounded())) min"
    }
}

// MARK: how busy, how long, where 1st class is

/// The train along the platform: each unit, its 1st class part (yellow), the platform letters and which way it leaves.
struct ConsistView: View {
    let layout: TrainLayout
    private var mutedInk: Color { DS.secondary }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { g in
                let w = max(40, g.size.width - 16)
                let x0: CGFloat = layout.dir == "left" ? 14 : 2
                ZStack(alignment: .topLeading) {
                    ForEach(Array(layout.units.enumerated()), id: \.offset) { _, u in
                        unit(u, w).offset(x: x0 + u.x * w)
                    }
                    if let d = layout.dir {
                        Text(d == "right" ? "▶" : "◀").font(.system(size: 9)).foregroundStyle(DS.text)
                            .offset(x: d == "right" ? x0 + w + 3 : 0, y: 3)
                    }
                    ForEach(layout.letters, id: \.self) { l in
                        Text(l.letter).font(.system(size: 9, weight: .bold)).foregroundStyle(mutedInk)
                            .position(x: x0 + l.x * w, y: 27)
                    }
                }
            }
            .frame(height: layout.letters.isEmpty ? 18 : 33)
            if let t = layout.firstClassText { Text(t).font(DS.footnote).foregroundStyle(DS.secondary) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(layout.firstClassText ?? "Train layout")
    }

    private func unit(_ u: TrainUnit, _ total: CGFloat) -> some View {
        let w = max(4, u.w * total - 3)
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(Color(hex: 0x1A1D29))
            if let zones = u.zones {
                Rectangle().fill(Color.black.opacity(0.55)).frame(width: w * NSStore.cab, height: 18)
                Rectangle().fill(Color.black.opacity(0.55)).frame(width: w * NSStore.cab, height: 18).offset(x: w - w * NSStore.cab)
                ForEach(zones, id: \.self) { z in
                    ZStack {
                        Rectangle().fill(Color(hex: 0xF4C542))
                        Text("1").font(HWFont.body(10, bold: true)).foregroundStyle(Color(hex: 0x3B2A00))
                    }
                    .frame(width: max(2, (z.b - z.a) / u.w * w), height: 18)
                    .offset(x: (z.a - u.x) / u.w * w)
                }
                if let g = gap(u), (g.1 - g.0) / u.w > 0.12 {
                    Text("2").font(HWFont.body(10, bold: true)).foregroundStyle(Color(hex: 0x1D1D1B).opacity(0.85))
                        .position(x: ((g.0 + g.1) / 2 - u.x) / u.w * w, y: 9)
                }
            } else {
                Text("?").font(HWFont.body(10, bold: true)).foregroundStyle(mutedInk).frame(width: w, height: 18)
            }
        }
        .frame(width: w, height: 18, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        // (in the new look's dark the dark coaches need a lighter edge to show)
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(DS.secondary, lineWidth: 1))
    }

    /// The longest 2nd class stretch, so the "2" isn't hidden behind the yellow.
    private func gap(_ u: TrainUnit) -> (Double, Double)? {
        var gaps: [(Double, Double)] = [(u.x, u.x + u.w)]
        for z in u.zones ?? [] {
            gaps = gaps.flatMap { g in [(g.0, min(g.1, z.a)), (max(g.0, z.b), g.1)].filter { $0.1 - $0.0 > 0.001 } }
        }
        return gaps.max { ($0.1 - $0.0) < ($1.1 - $1.0) }
    }
}

// MARK: plan by train time

struct PlanSheet: View {
    @EnvironmentObject var planner: Planner
    @EnvironmentObject var trip: TripManager
    @Environment(\.dismiss) private var dismiss
    var byArrival = true                    // be there by a time (or else: your friend's train)
    /// (0.43.5) Called once a plan is made (before the sheet goes): Plan opens the planned trip next, with its Go.
    var done: (() -> Void)? = nil
    @State private var mode = 0             // 0 be there by, 1 leave at, 2 your friend's train
    private var arriveMode: Bool { mode != 2 }
    private var leaveMode: Bool { mode == 1 }
    @State private var out = true
    @State private var time = Date()
    @State private var tomorrow = false
    @State private var error: String?
    private var w: RoleWords { RoleWords.current }
    /// The friend's train is the corridor's (Breda and the two hubs); off it, a train's time between the stations nearest
    /// Home and School, when both have one (0.24).
    private var corridor: Bool { TrainTime.available }
    private var tw: TrainTimeWords { TrainTime.words }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Plan by", selection: $mode) {
                        Text("Be there by").tag(0); Text("Leave at").tag(1)
                        if corridor { Text(tw.title).tag(2) }
                    }.pickerStyle(.segmented)
                }
                Section {
                    Picker("Direction", selection: $out) { Text(arriveMode ? "To school" : tw.toStation).tag(true); Text("Home").tag(false) }.pickerStyle(.segmented)
                    DatePicker(leaveMode ? (out ? "Leave \(w.homeTown) at" : "Head home at") : arriveMode ? (out ? "Be at \(w.school) by" : "Be home by") : tw.timeLabel(out: out),
                               selection: $time, displayedComponents: .hourAndMinute)
                    Picker("Day", selection: $tomorrow) { Text("Today").tag(false); Text("Tomorrow").tag(true) }.pickerStyle(.segmented)
                } footer: {
                    if leaveMode {
                        Text("The app finds the trip that gets you \(out ? "to \(w.school)" : w.homeToTown) the soonest when you head off at that time from \(out ? w.homeStops : w.school), with changes you’ll make and live times. You get a reminder ten minutes before you have to leave, and Fastest trip opens by itself around then.")
                    } else if arriveMode {
                        Text("The app finds the trip that leaves the latest and still gets you \(out ? "to \(w.school)" : w.homeToTown) in time, from \(out ? w.homeStops : w.school), with live times. You get a reminder ten minutes before you have to leave.")
                    } else {
                        Text(tw.footer(out: out))
                    }
                }
                if let error { Section { Text(error).foregroundStyle(DS.warning) } }
                Section {
                    Button(arriveMode ? "Find the best trip" : "Find this trip") {
                        let e = arriveMode ? planner.setArrive(out: out, time: time, tomorrow: tomorrow, leave: leaveMode) : planner.set(out: out, time: time, tomorrow: tomorrow)
                        if let e { error = e } else { done?(); dismiss() }
                    }
                    .foregroundStyle(DS.accentText)
                    if arriveMode && planner.arrive != nil { Button("Remove this plan", role: .destructive) { planner.clearArrive(); dismiss() } }
                    if !arriveMode && planner.trip != nil { Button("Remove the trip", role: .destructive) { planner.clear(); dismiss() } }
                }
            }
            .font(DS.body).tint(DS.accentText)
            .navigationTitle(leaveMode ? "Leave at" : arriveMode ? "Be there by" : tw.onCorridor ? "Plan by train time" : tw.title)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .onChange(of: mode) { _, m in
            // a leave-at time to start from: heading home at three (or now, if that's passed), or to school at eight
            guard m == 1, planner.arrive?.leaving != true else { return }
            let now = Date(), cal = Calendar.current
            if out {
                tomorrow = cal.component(.hour, from: now) >= 8
                time = cal.date(bySettingHour: 8, minute: 0, second: 0, of: now) ?? now
            } else {
                let three = cal.date(bySettingHour: 15, minute: 0, second: 0, of: now) ?? now
                tomorrow = false
                time = three > now ? three : Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 900).rounded(.up) * 900)
            }
        }
        .onAppear {
            mode = byArrival || !corridor ? (planner.arrive?.leaving == true ? 1 : 0) : 2
            if byArrival {
                if let a = planner.arrive, let w = a.when {
                    out = a.out; time = w; tomorrow = !Calendar.current.isDateInToday(w)
                } else {
                    out = trip.direction == .toSchool
                    tomorrow = Calendar.current.component(.hour, from: Date()) >= (out ? 9 : 17)
                    time = Calendar.current.date(bySettingHour: out ? 9 : 18, minute: 0, second: 0, of: Date()) ?? Date()
                }
            } else if let t = planner.trip, let w = t.when {
                out = t.out; time = w; tomorrow = !Calendar.current.isDateInToday(w)
            } else {
                out = trip.direction == .toSchool
                tomorrow = Calendar.current.component(.hour, from: Date()) >= 12
                time = Calendar.current.date(bySettingHour: out ? 8 : 16, minute: out ? 21 : 30, second: 0, of: Date()) ?? Date()
            }
        }
    }
}

/// One ride of a planned pass: its row in `PlannedPassNew`.
struct PassLeg: Identifiable {
    let id = UUID()
    let time: String
    let badge: String
    let to: String
    let grade: String?
    let lines: [PassLine?]
    var tag: String? = nil
    var gone = false
    var extra: AnyView? = nil
}

/// Your planned trip with your friend, as its three rides: bus, the train, bus (drawn by `PlannedPassNew`).
enum PlannedPass {
    /// The pass's three rides (bus, your friend's train, bus), the stops along it and the line on the right; `info`:
    /// NS's word on the train, `extra`: what goes under the train's section. `w`: the corridor's words, to the letter, or
    /// off it a train between the stations nearest Home and School (0.24).
    static func build(_ op: PlanOption, out: Bool, info: RailInfo?, extra: AnyView?, w: TrainTimeWords = TrainTime.words) -> (legs: [PassLeg], stops: [(name: String, time: String)], right: String) {
        let o = op.train, arr = o.last.arrival
        let corridor = w.onCorridor
        let train: PassLeg = PassLeg(time: Fmt.hhmm(o.first.departure), badge: o.first.line, to: out ? "to \(w.station)" : "to \(op.to.short)",
                            grade: o.rides.count == 1 ? o.first.grade : o.last.grade,
                            lines: [RideText.passLine(o.first, info), o.changes.isEmpty ? nil : PassLine(text: "Change at \(o.changes.joined(separator: ", "))"),
                                    PassLine(text: "\(o.rideLabel) · arrives \(Fmt.hhmm(arr))")],
                            tag: "FRIEND", gone: o.first.cancelled || info?.cancelled == true, extra: extra)
        let bi = op.busIn, bo = op.busOut
        func mins(_ a: Date, _ b: Date) -> Int { Int((b.timeIntervalSince(a) / 60).rounded()) }
        /// "BUS 306"; off the corridor a tram or metro is just its line (the pill shows it as a bus).
        func badge(_ b: DoorTrip) -> String { "BUS \(b.first.line)" }
        if out {
            let a: PassLeg = bi.map { b -> PassLeg in
                PassLeg(time: Fmt.hhmm(b.first.departure), badge: badge(b), to: "to \(op.from.short)", grade: b.first.grade,
                        lines: [RideText.passLine(b.first, nil), PassLine(text: "\(b.rideLabel) · arrives \(Fmt.hhmm(b.last.arrival))"),
                                RideText.change(mins(b.end, o.first.departure), "change")], gone: b.first.cancelled)
            } ?? PassLeg(time: "–", badge: "BUS", to: corridor ? "No bus in time" : "Walk to the station", grade: nil,
                         lines: [PassLine(text: corridor ? "Take an earlier bus to \(op.from.short)." : "No bus or tram in time to \(op.from.short): walk there, or leave earlier.", warn: true)])
            let c: PassLeg = bo.map { b -> PassLeg in
                PassLeg(time: Fmt.hhmm(b.first.departure), badge: badge(b), to: "to \(Fmt.place(b.last.toStop))", grade: b.first.grade,
                        lines: [RideText.passLine(b.first, nil), PassLine(text: "\(b.rideLabel)\(b.walkAfter > 0 ? " · \(b.walkAfter) min walk" : "")"),
                                RideText.change(mins(arr, b.first.departure) - b.first.walkBefore, "get to the bus")], gone: b.first.cancelled)
            } ?? PassLeg(time: "–", badge: "BUS", to: "No bus to \(w.school)", grade: nil,
                         lines: [PassLine(text: corridor ? "Walking takes about 17 min." : "Walk from the station.")])
            let stops: [(name: String, time: String)] = [(name: w.homeTown, time: bi.map { Fmt.hhmm($0.first.departure) } ?? ""), (name: op.from.short, time: Fmt.hhmm(o.first.departure)),
                         (name: w.station, time: bo.map { Fmt.hhmm($0.first.departure) } ?? Fmt.hhmm(arr)), (name: w.school, time: bo.map { Fmt.hhmm($0.end) } ?? "")]
            return ([a, train, c], stops, bo.map { "At \(w.school) \(Fmt.hhmm($0.end))" } ?? "\(w.station) \(Fmt.hhmm(arr))")
        } else {
            let a: PassLeg = bi.map { b -> PassLeg in
                PassLeg(time: Fmt.hhmm(b.first.departure), badge: badge(b), to: corridor ? "to Breda station" : "to \(w.station)", grade: b.first.grade,
                        lines: [RideText.passLine(b.first, nil), b.first.walkBefore > 0 ? PassLine(text: "Leave \(w.school) \(Fmt.hhmm(b.start)), \(b.first.walkBefore) min walk") : nil,
                                RideText.change(mins(b.end, o.first.departure), "change")], gone: b.first.cancelled)
            } ?? PassLeg(time: "–", badge: "BUS", to: "No bus in time", grade: nil,
                         lines: [PassLine(text: corridor ? "Walk to the station, about 17 min." : "Walk to the station, or leave earlier.", warn: true)])
            let c: PassLeg = bo.map { b -> PassLeg in
                PassLeg(time: Fmt.hhmm(b.first.departure), badge: badge(b), to: "to \(Fmt.place(b.last.toStop))", grade: b.first.grade,
                        lines: [RideText.passLine(b.first, nil), PassLine(text: "\(b.rideLabel) to \(Fmt.place(b.last.toStop))"),
                                RideText.change(mins(arr, b.first.departure) - b.first.walkBefore, "get to the bus")], gone: b.first.cancelled)
            } ?? PassLeg(time: "–", badge: "BUS", to: corridor ? "No bus to \(w.homeTown)" : "No bus home", grade: nil, lines: [])
            let stops: [(name: String, time: String)] = [(name: w.school, time: bi.map { Fmt.hhmm($0.start) } ?? ""), (name: w.station, time: Fmt.hhmm(o.first.departure)),
                         (name: op.to.short, time: bo.map { Fmt.hhmm($0.first.departure) } ?? Fmt.hhmm(arr)), (name: w.homeTown, time: bo.map { Fmt.hhmm($0.last.arrival) } ?? "")]
            return ([a, train, c], stops, bo.map { "Home around \(Fmt.hhmm($0.last.arrival))" } ?? "")
        }
    }
}

// MARK: starting a trip

struct StartRequest: Identifiable {
    let id = UUID()
    var route: RoutePlan? = nil
    var stop: Place? = nil
}

struct StartSheet: View {
    let req: StartRequest
    @EnvironmentObject var trip: TripManager
    @EnvironmentObject var goStore: GoStore
    @Environment(\.dismiss) private var dismiss
    @State private var kms: [Double] = []
    @State private var mode: Mode = .train
    /// (0.47.0, overhaul) My route in the new look, not on a bus or train yet: Take this trip docks it (watched till you're
    /// on board, the alarm from there); on board it starts the alarm at once, as before. Read once, when it opens.
    @State private var docks = false

    private var legs: [Leg] {
        if let r = req.route { return r.legs(trip.direction) }
        if let p = req.stop { return [Leg(mode: mode, from: .here(trip.here ?? p.coordinate), to: p)] }
        return []
    }
    private var title: String { req.stop?.name ?? (trip.direction == .toSchool ? "To school" : "Home") }

    var body: some View {
        NavigationStack {
            Form {
                if req.stop != nil {
                    Section("You’re riding the") {
                        Picker("Riding", selection: $mode) { Text("Bus").tag(Mode.bus); Text("Train").tag(Mode.train) }.pickerStyle(.segmented)
                    }
                }
                if docks {
                    Section {
                        Text("It watches for your bus and train from where you are, and starts the alarm by itself once you’re on.")
                            .font(DS.footnote).foregroundStyle(DS.secondary)
                    }
                }
                ForEach(Array((docks ? [] : legs).enumerated()), id: \.offset) { i, l in
                    Section(req.stop == nil ? "\(l.mode.title) to \(l.to.name)" : "Wake me") {
                        let k = kms[safe: i] ?? trip.km(for: l)
                        Stepper("Ring \(Fmt.km(k)) before the stop", value: km(i, l), in: 0.5...(l.mode == .bus ? 10 : 15), step: 0.5)
                        Text("That’s roughly \(RideText.roughly(km: k, mode: l.mode)) before you arrive.")
                            .font(DS.footnote).foregroundStyle(DS.secondary)
                    }
                }
                Section {
                    if docks {
                        Button("Take this trip") { dock() }.font(DS.bodyStrong).foregroundStyle(DS.accentText)
                            .accessibilityHint("Docks it at the bottom. Once you’re on, the alarm starts by itself.")
                    } else {
                        Button("Start the alarm now") { go() }
                            .font(DS.bodyStrong).foregroundStyle(DS.accentText)
                    }
                    Button("Cancel", role: .cancel) { dismiss() }
                }
            }
            .font(DS.body).tint(DS.accentText)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        }
        .onAppear {
            if let p = req.stop { mode = StopsStore.shared.mode(for: p) }
            kms = legs.map(trip.km(for:))
            docks = req.route != nil && trip.phase == .idle && !trip.movingLikeVehicle
        }
        .onChange(of: mode) { _, _ in kms = legs.map(trip.km(for:)) }
    }

    private func km(_ i: Int, _ l: Leg) -> Binding<Double> {
        Binding(get: { kms[safe: i] ?? trip.km(for: l) }, set: { v in
            while kms.count <= i { kms.append(trip.km(for: legs[kms.count])) }
            kms[i] = v
        })
    }

    /// (0.47.0) My route, not on board yet: docked to where it goes, watched as every trip is (no ride starts at home).
    private func dock() {
        guard trip.phase == .idle else { dismiss(); return }
        withAnimation(.easeInOut(duration: 0.35)) {
            goStore.open(to: trip.direction == .toSchool ? .school : .home, from: trip.lastFix, docked: true)
        }
        dismiss()
    }

    private func go() {
        if let r = req.route { trip.start(r, kms: kms) }
        else if let p = req.stop {
            StopsStore.shared.setMode(mode, for: p)
            trip.start(.stop(p, mode: mode, from: .here(trip.here ?? p.coordinate)), kms: kms)
        }
        dismiss()
    }
}

// MARK: the live board's stops and lines

struct LiveSettingsSheet: View {
    @EnvironmentObject var stops: StopsStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hits: [Transit.StopHit] = []
    @State private var lines = ""
    @State private var searching = false
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(stops.boardStops) { s in Text(s.name) }
                        .onDelete { stops.boardStops.remove(atOffsets: $0) }
                } header: { Text("Stops (up to \(StopsStore.maxBoardStops))") } footer: { Text("Swipe left on a stop to remove it.") }
                if stops.boardStops.count < StopsStore.maxBoardStops {
                    Section("Add a stop") {
                        HStack {
                            TextField(RoleSnapshot.corridor != nil ? "Search, like Veghel Bolkenplein" : "Search a stop near home", text: $query).onSubmit { search() }.autocorrectionDisabled()
                            Button(searching ? "…" : "Search") { search() }.disabled(query.count < 2 || searching)
                        }
                        ForEach(hits) { h in
                            Button {
                                if !stops.boardStops.contains(where: { $0.id == h.id }) { stops.boardStops.append(BoardStop(id: h.id, name: h.name)) }
                                hits = []; query = ""
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(h.name).foregroundStyle(DS.text)
                                    if !h.town.isEmpty { Text(h.town).font(DS.footnote).foregroundStyle(DS.secondary) }
                                }
                            }
                        }
                    }
                }
                Section {
                    TextField(RoleSnapshot.corridor != nil ? "305, 306, 158" : "Line numbers, like 1, 2", text: $lines).keyboardType(.numbersAndPunctuation).autocorrectionDisabled()
                } header: { Text("Your lines") } footer: { Text("“My lines” shows only these. Leave it empty to show every bus.") }
                if RoleSnapshot.corridor != nil {           // (today's defaults are the corridor's)
                    Section {
                        Button("Back to Veghel Busstation and Bolkenplein") {
                            stops.boardStops = StopsStore.defaultBoard; stops.lines = StopsStore.defaultLines; lines = StopsStore.defaultLines.joined(separator: ", ")
                        }
                    }
                }
            }
            .navigationTitle("Home bus stops and lines")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(DS.accentText)
        .onAppear { lines = stops.lines.joined(separator: ", ") }
        .onDisappear {
            stops.lines = lines.split(whereSeparator: { $0 == "," || $0 == " " }).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
    }
    private func search() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return }
        searching = true
        Task { hits = await Transit.findStops(q); searching = false }
    }
}

// MARK: a departure on a stop's board

/// A departure on a stop's board, in words (the ride screen draws it).
enum BoardRow {
    /// "On time, platform 3"; `saved`: from a saved answer, which doesn't say it's on time now ("Platform 3", or nothing).
    static func status(_ d: BoardDeparture, saved: Bool = false) -> String {
        var parts: [String] = []
        if d.cancelled { parts.append("cancelled") }
        else if !d.live { parts.append("timetable time") }
        else if d.delay >= 1 { parts.append("\(d.delay) min late, planned \(Fmt.hhmm(d.scheduled))") }
        else if d.delay <= -1 { parts.append("\(-d.delay) min early, planned \(Fmt.hhmm(d.scheduled))") }
        else if !saved { parts.append("on time") }
        if let p = d.platform, !p.isEmpty, !d.cancelled { parts.append("platform \(p)") }
        let st = parts.joined(separator: ", ")
        return st.prefix(1).uppercased() + st.dropFirst()
    }
    static func when(_ d: BoardDeparture) -> String {
        let m = Int((d.time.timeIntervalSinceNow / 60).rounded())
        if d.cancelled { return m < 0 ? "was due" : "" }
        if m <= -1 { return "left \(-m) min ago" }
        return m == 0 ? "now" : "in \(m) min"
    }
}
