import MapKit
import SwiftUI

// "Where to?" for Fastest trip (0.21), in the phone’s light or dark.

/// Fastest trip › Change: where to, by name, or one you went to before.
struct DestinationSheetNew: View {
    @EnvironmentObject var live: LiveStore
    @Environment(\.dismiss) private var dismiss
    /// (0.49.0, overhaul 3.3) A page inside the open trip's navigation stack: no stack of its own, no Cancel (‹ goes back;
    /// a pick goes back too).
    var embedded = false
    let picked: (Destination) -> Void
    @State private var q = ""
    @State private var hits: [Transit.StopHit] = []
    @State private var searching = false

    var body: some View {
        Group {
            if embedded { page } else { NavigationStack { page } }
        }
        .tint(DS.accentText)
    }

    private var page: some View {
            List {
                if q.trimmingCharacters(in: .whitespaces).count >= 2 {
                    if !hits.isEmpty {
                        Section("Stops, stations and places") {
                            ForEach(hits) { h in
                                row(icon: h.icon, title: h.name, sub: h.sub) {
                                    pick(Destination(id: h.id, name: h.name, lat: h.lat, lon: h.lon))
                                }
                            }
                        }
                    } else if searching {
                        HStack(spacing: DS.s8) { ProgressView(); Text("Searching…").foregroundStyle(DS.secondary) }
                    } else {
                        Text("Nothing found for “\(q)”").foregroundStyle(DS.secondary)
                    }
                }
                if !live.recents.isEmpty {
                    Section("Recent") {
                        ForEach(live.recents) { d in
                            row(icon: "clock.arrow.circlepath", title: d.name, sub: nil) { pick(d) }
                        }
                    }
                }
            }
            .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always), prompt: "A stop, station or town")
            .textInputAutocapitalization(.words).autocorrectionDisabled()
            .navigationTitle("Where to?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { if !embedded { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } } }
            .task(id: q) {
                let t = q.trimmingCharacters(in: .whitespaces)
                guard t.count >= 2 else { hits = []; searching = false; return }
                searching = true
                try? await Task.sleep(nanoseconds: 350_000_000)             // wait until you stop typing
                guard !Task.isCancelled else { return }
                let r = await Transit.findStopsAndPlaces(t)          // (0.42.19) addresses and places too
                guard !Task.isCancelled else { return }
                hits = r; searching = false
                let streets = await Transit.withStreets(r)           // (0.54.4) then the places' streets
                guard !Task.isCancelled else { return }
                hits = streets
            }
    }

    private func pick(_ d: Destination) { picked(d); dismiss() }

    private func row(icon: String, title: String, sub: String?, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: DS.s12) {
                Image(systemName: icon).foregroundStyle(DS.accentText).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(DS.bodyStrong).foregroundStyle(DS.text)
                    if let sub { Text(sub).font(DS.footnote).foregroundStyle(DS.secondary) }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: DS.hit).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
