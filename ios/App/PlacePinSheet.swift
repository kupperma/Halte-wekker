import MapKit
import SwiftUI

/// (0.54.4) "Can't find it? Pick it on the map": move the map until the pin is on the place (a school the search doesn't
/// know, a home on a new street). The pin stays in the middle; "Use this spot" takes the map's centre. No location needed.
struct PlacePinSheet: View {
    let title: String
    /// What it's for, in the hint: "your school", "your home".
    let what: String
    let start: CLLocationCoordinate2D?
    let pick: (CLLocationCoordinate2D) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var camera: MapCameraPosition
    @State private var centre: CLLocationCoordinate2D

    init(title: String, what: String, start: CLLocationCoordinate2D?, pick: @escaping (CLLocationCoordinate2D) -> Void) {
        self.title = title
        self.what = what
        self.start = start
        self.pick = pick
        // (no spot known: the middle of the Netherlands, zoomed out to the country)
        let c: CLLocationCoordinate2D = start ?? CLLocationCoordinate2D(latitude: 52.1, longitude: 5.3)
        let span: CLLocationDistance = start == nil ? 300_000 : 1_500
        _camera = State(initialValue: .region(MKCoordinateRegion(center: c, latitudinalMeters: span, longitudinalMeters: span)))
        _centre = State(initialValue: c)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Map(position: $camera, interactionModes: [.pan, .zoom])
                    .onMapCameraChange(frequency: .continuous) { ctx in centre = ctx.region.center }
                    .accessibilityLabel("Map. Move it so the pin is on \(what).")
                Image(systemName: "mappin")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(DS.accent)
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .offset(y: -18)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: DS.s12) {
                    Text("Move the map until the pin is on \(what). Zoom in to put it on the entrance.")
                        .font(DS.sub).foregroundStyle(DS.text).fixedSize(horizontal: false, vertical: true)
                    DSPrimaryButton(title: "Use this spot", icon: "mappin.and.ellipse") { pick(centre); dismiss() }
                }
                .padding(DS.s16)
                .background(DS.page)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .tint(DS.accentText)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}
