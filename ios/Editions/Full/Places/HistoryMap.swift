import MapKit
import SwiftUI

extension Edition {
    /// Saved scans on a map, for the history grouped by place.
    struct HistoryMap: View {
        var entries: [HistoryEntry]
        /// The session to open, shared with the history's own list.
        @Binding var opened: UUID?

        @State private var selectedPin: HistoryPin?
        @State private var showUnlocated = false
        @State private var camera: MapCameraPosition = .automatic

        /// Saved scans that carry a fix, one point per place (~55 m).
        private var pins: [HistoryPin] {
            let located = entries.filter { $0.latitude != nil && $0.longitude != nil }
            let buckets = Dictionary(grouping: located) { entry -> String in
                let scale = 2000.0
                let lat = Int(((entry.latitude ?? 0) * scale).rounded())
                let lon = Int(((entry.longitude ?? 0) * scale).rounded())
                return "\(lat)_\(lon)"
            }
            return buckets.map { key, entries in
                let newest = entries.max { $0.savedAt < $1.savedAt } ?? entries[0]
                let latitude = entries.compactMap(\.latitude).reduce(0, +) / Double(entries.count)
                let longitude = entries.compactMap(\.longitude).reduce(0, +) / Double(entries.count)
                return HistoryPin(
                    id: key,
                    coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                    label: newest.placeLabel ?? String(format: "%.4f, %.4f", latitude, longitude),
                    entries: entries.sorted { $0.savedAt > $1.savedAt }
                )
            }
            .sorted { $0.id < $1.id }
        }

        private var unlocated: [HistoryEntry] {
            entries.filter { $0.latitude == nil || $0.longitude == nil }.sorted { $0.savedAt > $1.savedAt }
        }

        var body: some View {
            Map(position: $camera) {
                ForEach(pins) { pin in
                    Annotation("", coordinate: pin.coordinate, anchor: .center) {
                        HistoryMapPin(pin: pin) { open(pin) }
                    }
                }
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            .onAppear { camera = .automatic }
            .onChange(of: pins.map(\.id)) { _, _ in camera = .automatic }
            .overlay(alignment: .bottom) {
                if !unlocated.isEmpty {
                    Button {
                        showUnlocated = true
                    } label: {
                        Text("\(unlocated.count) without a location")
                    }
                    .buttonStyle(.bordered)
                    .padding(.bottom, 12)
                }
            }
            .sheet(item: $selectedPin) { pin in
                pinSheet(title: pin.label, entries: pin.entries)
            }
            .sheet(isPresented: $showUnlocated) {
                pinSheet(title: String(localized: "No location"), entries: unlocated)
            }
        }

        private func open(_ pin: HistoryPin) {
            if pin.entries.count == 1, let entry = pin.entries.first {
                opened = entry.id
            } else {
                selectedPin = pin
            }
        }

        private func pinSheet(title: String, entries: [HistoryEntry]) -> some View {
            NavigationStack {
                List(entries) { entry in
                    Button {
                        selectedPin = nil
                        showUnlocated = false
                        opened = entry.id
                    } label: {
                        EntryRow(entry: entry)
                    }
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.medium, .large])
        }
    }

    /// Where the phone was when it saved, for phone-side captures that carry a fix.
    struct HistoryPlace: View {
        var entry: HistoryEntry

        var body: some View {
            if let lat = entry.latitude, let lon = entry.longitude {
                let coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
                Section("Where") {
                    Map(initialPosition: .region(MKCoordinateRegion(
                        center: coordinate,
                        span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
                    ))) {
                        Marker(entry.source, coordinate: coordinate)
                    }
                    .frame(height: 150)
                    .allowsHitTesting(false)
                    .listRowInsets(EdgeInsets())

                    Button {
                        let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
                        item.name = entry.source
                        item.openInMaps()
                    } label: {
                        Label(String(format: "%.5f, %.5f", lat, lon), systemImage: "location.fill")
                            .monospacedDigit()
                    }
                }
            }
        }
    }
}

/// Scans that share a place, drawn as one point.
private struct HistoryPin: Identifiable {
    var id: String
    var coordinate: CLLocationCoordinate2D
    var label: String
    var entries: [HistoryEntry]

    var symbol: String {
        let symbols = Set(entries.map(\.rowSystemImage))
        return symbols.count == 1 ? symbols.first ?? "mappin" : "mappin.and.ellipse"
    }
}

private struct HistoryMapPin: View {
    var pin: HistoryPin
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: pin.symbol)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(.tint, in: Circle())
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                    if pin.entries.count > 1 {
                        Text("\(pin.entries.count)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.white, in: Capsule())
                            .offset(x: 8, y: -6)
                    }
                }
                Text(pin.label)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: 140)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.ultraThinMaterial, in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(pin.label)
    }
}

/// One session of a place, as the map's sheet lists them.
private struct EntryRow: View {
    var entry: HistoryEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(entry.dayName) · \(entry.itemCount)")
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
            Text(entry.savedLine)
                .font(.caption)
                .foregroundStyle(SpectraStyle.secondaryText)
                .lineLimit(1)
        }
    }
}
