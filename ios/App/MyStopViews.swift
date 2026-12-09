import SwiftUI
import UIKit

// (0.54.27) Settings › School & mornings › My stop: the stop trips to School get off at (`MyStop`). One row with what
// it is set to, and a page with the planner's own choice and the stops near School, nearest first, with the walk.
// Rules used: Hick and Miller (at most 7 stops, one per name), Fitts (whole rows of at least 44 pt), hierarchy by
// weight (the stop's name bold, the walk in the secondary colour), no colour that needs a reason it hasn't got: the
// tick is the text colour, not the accent (green is for the main action, live times and the best trip only).

struct MyStopSection: View {
    @ObservedObject private var places = PlacesStore.shared

    private var value: String {
        guard let s = places.school?.myStop else { return "Planner’s choice" }
        return MyStop.short(s.name)
    }

    var body: some View {
        Section {
            NavigationLink { MyStopPage() } label: {
                SettingsValueRow(title: "My stop", value: value)
            }
            .settingsAnchor("school.myStop")
        } header: { Text("Getting off") } footer: {
            Text("Trips to \(RoleWords.current.school) get off at your stop when its bus calls there and that’s at most 2 min later.")
        }
    }
}

struct MyStopPage: View {
    @ObservedObject private var places = PlacesStore.shared
    @State private var offers: [MyStop.Offer]?
    @State private var failed = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var name: String { RoleWords.current.school }
    private var chosen: MyStop.Stop? { places.school?.myStop }

    var body: some View {
        List {
            Section {
                row(title: "Planner’s choice", sub: "The stop the trip planner picks each time", on: chosen == nil) { set(nil) }
            }
            Section {
                if let offers {
                    // a stop you picked before that isn't in the list now (the stops didn't load, or it's farther)
                    if let c = chosen, !offers.contains(where: { $0.stop.name == c.name }) {
                        row(title: MyStop.short(c.name), sub: "Your stop", on: true) { set(c) }
                    }
                    ForEach(Array(offers.enumerated()), id: \.element.id) { i, o in
                        row(title: MyStop.short(o.stop.name), sub: sub(o, nearest: i == 0), on: chosen?.name == o.stop.name) { set(o.stop) }
                    }
                    if offers.isEmpty {
                        Text("No bus stops within \(Int(MyStop.near)) m of \(name).").font(DS.body).foregroundStyle(DS.secondary)
                    }
                } else if failed {
                    Button { Task { await load() } } label: {
                        Label("The stops didn’t load. Try again", systemImage: "arrow.clockwise")
                            .font(DS.body).foregroundStyle(DS.text)
                            .frame(maxWidth: .infinity, minHeight: DS.hit, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    HStack(spacing: DS.s12) {
                        ProgressView()
                        Text("Finding the stops near \(name)…").font(DS.body).foregroundStyle(DS.secondary)
                    }
                    .frame(minHeight: DS.hit)
                    .accessibilityElement(children: .combine)
                }
            } header: { Text("Stops near \(name)") } footer: {
                Text("Only where you get off changes: the same buses. When your stop would get you there more than 2 min later, the trip keeps the planner’s stop.")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(DS.page.ignoresSafeArea())
        .navigationTitle("My stop")
        .navigationBarTitleDisplayMode(.inline)
        .task { if offers == nil { await load() } }
    }

    private func sub(_ o: MyStop.Offer, nearest: Bool) -> String {
        "\(o.walk) min walk · about \(o.metres) m" + (nearest ? " · nearest" : "")
    }

    private func row(title: String, sub: String, on: Bool, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: DS.s12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(DS.bodyStrong).foregroundStyle(DS.text)
                    Text(sub).font(DS.footnote).foregroundStyle(DS.secondary).monospacedDigit()
                }
                Spacer(minLength: DS.s8)
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(DS.text)
                    .opacity(on ? 1 : 0)
                    .scaleEffect(on ? 1 : 0.6)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: DS.hit, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func set(_ s: MyStop.Stop?) {
        guard s != chosen else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(reduce ? nil : DS.quick) { places.setSchoolStop(s) }
    }

    private func load() async {
        failed = false
        let c = Place.school.coordinate
        guard let got = await Transit.nearStopsAnswer(c) else { failed = true; return }
        let near: [MyStop.Near] = got.filter { !$0.rail }.map { MyStop.Near(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon) }
        let speed: Double = HabitStore.pedestrianSpeed() ?? WalkFirst.plannerSpeed
        offers = MyStop.offers(near, place: Place.school.point, speed: speed)
    }
}
