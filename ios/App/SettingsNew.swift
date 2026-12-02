import SwiftUI

/// Settings › Your places › a place: rename it, change its stop, or remove it (Home and School stay).
struct PlaceEditView: View {
    let id: String
    @ObservedObject private var places = PlacesStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var changing = false
    private var place: SavedPlace? { places.list.first { $0.id == id } }
    var body: some View {
        Form {
            if let p = place {
                Section("Name") {
                    TextField("Name", text: $name)
                        .onSubmit { save(p) }
                }
                Section {
                    Button("Change the stop or station") { changing = true }
                } footer: { Text(p.stopIds.isEmpty ? "Planned to its spot on the map." : "Planned to \(p.stopIds.count == 1 ? "its stop" : "its \(p.stopIds.count) stops").") }
                if p.kind == .custom {
                    Section { Button("Remove this place", role: .destructive) { places.remove(p.id); dismiss() } }
                }
            }
        }
        .navigationTitle(place?.name ?? "Place")
        .onAppear { name = place?.name ?? "" }
        .onDisappear { if let p = place { save(p) } }
        .sheet(isPresented: $changing) {
            PlaceSearchSheet(title: "Change \(place?.name ?? "place")") { hit in
                guard var p = place else { return }
                p.lat = hit.lat; p.lon = hit.lon; p.stopIds = hit.stopIds
                places.update(p)
            }
        }
    }
    private func save(_ p: SavedPlace) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, n != p.name else { return }
        var q = p; q.name = n
        places.update(q)
    }
}

// MARK: Settings' own rows

/// The colours and text of Settings' rows (the DS tokens, in the phone's light or dark).
struct SettingsInk {
    var ink: Color { DS.text }
    var muted: Color { DS.secondary }
    /// A button or link in a row.
    var link: Color { DS.accentText }
    var late: Color { DS.warning }
    var ok: Color { DS.accentText }
    /// A row's small note (the size is the old look's, unused).
    func note(_ size: CGFloat = 12) -> Font { DS.footnote }
    /// A row's bold line.
    func strong(_ size: CGFloat = 13) -> Font { DS.subStrong }
    /// A small label, as on a tile.
    func caption(_ size: CGFloat, bold: Bool = false) -> Font { bold ? DS.footnoteStrong : DS.footnote }
}
