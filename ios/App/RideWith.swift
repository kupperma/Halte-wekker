import SwiftUI
import UIKit

// Planned trips (0.43): "Ride with" at the top. Your friends, the ones who sent you a trip first, each with their
// train under their name. Tap one and the trip is planned around their train in one go (the bus legs fitted around
// it); "By time" plans by a train's time as before. The logic is in `RideWithLogic.swift`.

struct RideWithRow: View {
    @EnvironmentObject var planner: Planner
    @EnvironmentObject var trip: TripManager
    @EnvironmentObject var goStore: GoStore
    @EnvironmentObject var near: NearMe
    @ObservedObject private var friends = FriendStore.shared
    @ObservedObject private var chats = FriendChats.shared
    @Binding var choice: RideWithChoice?
    /// Plan by a train's time (the planner, as before).
    let byTime: () -> Void
    /// Take this trip went to Fastest trip or Plan: the sheet closes.
    let close: () -> Void
    @State private var note: String?
    @State private var busy: String?

    private var cards: [String: TripCard] {
        let ids = Set((friends.book?.friends ?? []).map(\.id))
        let sent: [RideWithPick.Sent] = chats.book.chats.values.flatMap { c in
            c.messages.compactMap { m in m.trip.map { RideWithPick.Sent(from: m.from, at: m.at, card: $0) } }
        }
        return RideWithPick.latest(sent, friends: ids, now: Date())
    }

    var body: some View {
        let list = friends.book?.friends ?? []
        let cs = cards
        // friends with a trip first, then the rest by name
        let sorted = list.sorted { a, b in
            let x = cs[a.id] != nil, y = cs[b.id] != nil
            if x != y { return x }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
        VStack(alignment: .leading, spacing: DS.s8) {
            Text("Ride with").font(DS.footnoteStrong).foregroundStyle(DS.secondary).textCase(.uppercase)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: DS.s16) {
                    ForEach(sorted) { f in person(f, card: cs[f.id]) }
                    circle(icon: "clock", title: "By time", hint: "Plan by a train’s time", action: byTime)
                    if list.isEmpty {
                        circle(icon: "person.badge.plus", title: "Friends", hint: "Add friends to ride with") { friends.showing = true; close() }
                    }
                }
                .padding(6)
            }
            .padding(.horizontal, -6)
            if let note {
                Text(note).font(DS.footnote).foregroundStyle(DS.secondary).fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
    }

    private var chosenAccount: String? { planner.trip == nil ? nil : choice?.account }

    private func person(_ f: Friend, card: TripCard?) -> some View {
        let on = chosenAccount == f.id
        let cap = RideWithPick.caption(card)
        return Button { tap(f, card) } label: {
            VStack(spacing: 6) {
                ZStack {
                    FriendAvatar(name: f.name, id: f.id, picture: friends.pictures[f.id], size: 52)
                        .opacity(card == nil ? 0.55 : 1)
                    if busy == f.id { ProgressView().tint(.white) }
                }
                .overlay(Circle().stroke(DS.accentText, lineWidth: on ? 2.5 : 0).padding(-4))
                Text(f.name).font(on ? DS.footnoteStrong : DS.footnote).foregroundStyle(DS.text).lineLimit(1)
                Text(cap ?? "No trip").font(.caption2.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(card == nil ? DS.secondary : DS.accentText).lineLimit(1)
            }
            .frame(width: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle())
        .accessibilityLabel(cap.map { "\(f.name), \($0)" } ?? "\(f.name), no trip shared")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func circle(icon: String, title: String, hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(DS.accentText)
                    .frame(width: 52, height: 52)
                    .overlay(Circle().strokeBorder(DS.divider, style: StrokeStyle(lineWidth: 2, dash: [4, 3])))
                Text(title).font(DS.footnote).foregroundStyle(DS.text).lineLimit(1)
                Text(" ").font(.caption2)
            }
            .frame(width: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle())
        .accessibilityHint(hint)
    }

    private func tap(_ f: Friend, _ card: TripCard?) {
        guard busy == nil else { return }
        guard let c = card, let shared = TripTake.shared(c) else {
            withAnimation(DS.quick) {
                note = "\(f.name) hasn’t sent you a trip yet. They can tap Send on theirs, or you can plan by time."
            }
            return
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Amsterdam") ?? .current
        let home = GeoPoint(lat: Place.home.coordinate.latitude, lon: Place.home.coordinate.longitude)
        let school = GeoPoint(lat: Place.school.coordinate.latitude, lon: Place.school.coordinate.longitude)
        let pick = RideWithChoice(account: f.id, name: f.name, trip: shared.trip, line: shared.line, dep: shared.dep)
        // Their train, today or tomorrow: plan by its time (the bus legs fitted around it)
        if TrainTime.available, let p = RideWithPick.plan(c, home: home, school: school, now: Date(), calendar: cal) {
            if let e = planner.set(out: p.out, time: p.time, tomorrow: p.tomorrow) {
                withAnimation(DS.quick) { note = e }
                return
            }
            choice = pick
            RideWithChoice.save(pick)
            withAnimation(DS.quick) { note = nil }
            return
        }
        // Anything else (a bus, or a later day): what "Take this trip" does in their chat
        busy = f.id
        Task { @MainActor in
            let o = await TripTaker.take(c, trip: trip, near: near, planner: planner, go: goStore)
            busy = nil
            switch o {
            case .planned(let words):
                choice = pick
                RideWithChoice.save(pick)
                withAnimation(DS.quick) { note = words }
            case .cant(let words):
                withAnimation(DS.quick) { note = words }
            case .watching, .plan:
                choice = pick
                RideWithChoice.save(pick)
                close()
            }
        }
    }
}

/// The share sheet, for a link (a trip for someone without the app).
struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
