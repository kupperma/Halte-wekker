import CoreLocation
import SwiftUI

/// Search on the home map (0.40). "When you click search it opens a whole new map screen instead of staying on the
/// normal map." (0.53.0) The search itself is `SearchStartView` over the dimmed map; once you pick a place the ways
/// there are in this sheet with Go, the route on the same map, the search's From/To card above. The whole Plan (from
/// elsewhere, another time, trains or buses only, More ways) is one tap away.
struct HomeSearchSheet: View {
    @ObservedObject var model: PlanTripModel
    /// The stops found, drawn on the home map while you look.
    @Binding var hits: [Transit.StopHit]
    /// The whole Plan over the map, as before (with what's picked so far).
    let morePlan: () -> Void
    let close: () -> Void
    @EnvironmentObject var trip: TripManager
    @EnvironmentObject var near: NearMe
    @EnvironmentObject var goStore: GoStore
    @EnvironmentObject var live: LiveStore

    var body: some View {
        VStack(spacing: 0) {
            if model.to != nil { waysPart }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(DS.page.ignoresSafeArea())
        .task(id: runKey) {
            guard model.to != nil else { return }
            await model.run(here: near.position)
        }
        .onChange(of: model.to) { _, e in if let e { makeHome(e) } }
        .onAppear { if let e = model.to { makeHome(e) } }       // (0.53.0) picked before this sheet came up
    }

    private var runKey: String {
        guard case .place(let p, _)? = model.to else { return "" }
        return "\(near.position == nil)|\(p.key)|\(p.ids.joined(separator: ","))"
    }

    // MARK: the ways there

    private var destLabel: String { model.to?.label ?? "" }

    private var waysPart: some View {
        VStack(spacing: 0) {
            HStack(spacing: DS.s8) {
                Button {
                    model.clear(); model.to = nil
                } label: {
                    Image(systemName: "chevron.left").font(.body.weight(.bold)).foregroundStyle(DS.text)
                        .frame(width: DS.hit, height: DS.hit)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to the search")
                VStack(alignment: .leading, spacing: 1) {
                    Text("To \(destLabel)").font(DS.headline).foregroundStyle(DS.text).lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    Text(model.options.isEmpty ? "From your location · leave now"
                         : "\(model.options.count) trip\(model.options.count == 1 ? "" : "s") · from your location · leave now")
                        .font(DS.footnote).monospacedDigit().foregroundStyle(DS.secondary)
                }
                Spacer(minLength: 4)
                Button("Done") { close() }
                    .font(DS.bodyStrong).foregroundStyle(DS.accentText)
                    .frame(minHeight: DS.hit)
            }
            .padding(.horizontal, DS.edge).padding(.top, DS.s12).padding(.bottom, DS.s8)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ways
                    goButton
                    Button { morePlan() } label: {
                        Label("Another time or more options", systemImage: "slider.horizontal.3")
                            .font(DS.subStrong).foregroundStyle(DS.accentText)
                            .frame(maxWidth: .infinity, minHeight: DS.hit)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, DS.edge).padding(.bottom, DS.s24)
            }
        }
    }

    @ViewBuilder private var ways: some View {
        if model.loading && model.options.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Finding the ways there…").font(DS.headline).foregroundStyle(DS.text)
                DSSkeletonRow(); DSSkeletonRow()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard(radius: DS.cardRadiusSmall, padding: 14)
        } else if let e = model.error, model.options.isEmpty {
            Text(e).font(DS.sub).foregroundStyle(DS.text).frame(maxWidth: .infinity, alignment: .leading)
                .dsCard(radius: DS.cardRadiusSmall, padding: 14)
        } else {
            ForEach(model.options) { t in option(t) }
        }
    }

    private func option(_ t: DoorTrip) -> some View {
        let on: Bool = t.id == model.pickedId
        return OptionCard(trip: t, label: model.labels[t.id], selected: on, legBar: true,
                          mayNotRun: LiveStore.mayNotRun(t, among: model.options))
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(DS.quick) { model.pick(t.id) } }
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            .accessibilityHint("Shows it on the map; Go takes this one")
    }


    @ViewBuilder private var goButton: some View {
        if case .place(let dest, _)? = model.to, trip.phase == .idle, !model.options.isEmpty {
            let t: DoorTrip? = model.pickedTrip
            let stop: String = t.map { Fmt.place($0.last.toStop) } ?? dest.short
            DSPrimaryButton(title: PlanPick.goTitle(time: t.map { Fmt.hhmm($0.first.departure) }, stop: stop),
                            icon: t?.first.isTrain == true ? "tram.fill" : "bus.fill", lines: 2) { go(dest) }
                .accessibilityHint(PlanPick.goHint(stop: stop))
        }
    }

    /// Go: the hands-free Fastest trip, on the option you looked at (as Plan's Go).
    private func go(_ dest: Place) {
        guard trip.phase == .idle else { return }
        if dest.key == Place.school.key, trip.direction != .toSchool { trip.pick(.toSchool) }
        if dest.key == Place.home.key, trip.direction != .home { trip.pick(.home) }
        let chosen: DoorTrip? = ChosenRide.pinned(focused: model.pickedId, suggested: model.suggested).flatMap { id in model.trip(id) }
        let seed: [DoorTrip] = chosen == nil ? [] : model.options
        let from: CLLocation? = near.position
        close()
        withAnimation(.easeInOut(duration: 0.35)) { goStore.open(to: dest, from: from, seed: seed, chosen: chosen, docked: true) }
    }

    /// A place you searched becomes the home's destination, as in Plan (`PlanTripOverlay.makeHome`).
    private func makeHome(_ e: PlanTripModel.End) {
        guard trip.phase == .idle, case .place(let p, let name) = e else { return }
        if p.key == Place.home.key || p.key == Place.school.key {
            guard live.custom != nil, p.key == (trip.direction == .toSchool ? Place.school.key : Place.home.key) else { return }
            live.go(to: nil)
        } else {
            let d = Destination(id: p.ids.first ?? "\(p.coordinate.latitude),\(p.coordinate.longitude)", name: name ?? p.name,
                                lat: p.coordinate.latitude, lon: p.coordinate.longitude)
            guard live.custom != d else { return }
            live.go(to: d)
        }
        Task { await live.refresh(trip.direction, at: near.position) }
    }
}

/// A stop found by the search, on the home map: tap it to see the ways there.
struct SearchHitMark: View {
    let hit: Transit.StopHit
    let tap: () -> Void
    var body: some View {
        Button(action: tap) {
            VStack(spacing: 0) {
                Image(systemName: "mappin.circle.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(DS.onAccent, DS.accent)
                Text(Fmt.place(hit.name)).font(DS.caption).foregroundStyle(DS.text).lineLimit(1)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(DS.surface.opacity(0.9), in: Capsule())
            }
            .frame(minWidth: DS.hit, minHeight: DS.hit)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle())
        .accessibilityLabel("\(hit.name), found")
        .accessibilityHint("Shows the ways there")
    }
}
