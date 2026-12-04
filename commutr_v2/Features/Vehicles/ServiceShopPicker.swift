import MapKit
import SwiftData
import SwiftUI

struct ServiceShopPicker: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \VehicleEvent.day, order: .reverse) private var history: [VehicleEvent]
    @StateObject private var locator = PlaceLocation()
    @State private var query: String
    @State private var results: [MKMapItem] = []
    @State private var loading = false
    @State private var nearby = false
    @State private var message: String?
    @State private var search: Task<Void, Never>?

    init(selection: Binding<String>) {
        _selection = selection
        _query = State(initialValue: selection.wrappedValue)
    }

    private var name: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var recent: [String] {
        var names: [String] = []
        var seen = Set<String>()
        for event in history {
            guard let shop = event.serviceVisit?.shop.trimmingCharacters(in: .whitespacesAndNewlines),
                  !shop.isEmpty, name.isEmpty || shop.localizedStandardContains(name),
                  seen.insert(shop.lowercased()).inserted else { continue }
            names.append(shop)
            if names.count == 5 { break }
        }
        return names
    }

    var body: some View {
        List {
            Section {
                TextField("Shop name or city", text: $query)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.search)
                    .onSubmit { updateSearch() }
                if name.isEmpty {
                    Button("Find nearby shops", systemImage: "location") { findNearby() }
                }
            }
            if !recent.isEmpty {
                Section("Recent shops") {
                    ForEach(recent, id: \.self) { shop in Button(shop) { choose(shop) } }
                }
            }
            if loading || message != nil || !results.isEmpty {
                Section(nearby ? "Nearby shops" : "Apple Maps") {
                    if loading { ProgressView("Searching…") }
                    if let message { Text(message).foregroundStyle(.secondary) }
                    ForEach(results, id: \.self) { item in
                        if let shop = item.name {
                            Button { choose(shop) } label: {
                                VStack(alignment: .leading) {
                                    Text(shop)
                                    if let address = item.placemark.title {
                                        Text(address).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            if !name.isEmpty {
                Button("Use “\(name)”") { choose(name) }
            }
            if !selection.isEmpty {
                Button("Remove shop") { choose("") }
            }
        }
        .navigationTitle("Choose shop")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { updateSearch() }
        .onChange(of: query) { _, _ in updateSearch() }
        .onDisappear { cancelSearch() }
    }

    private func choose(_ shop: String) {
        selection = shop
        dismiss()
    }

    private func cancelSearch() {
        locator.stop()
        search?.cancel()
        results = []
        loading = false
        message = nil
    }

    private func updateSearch() {
        cancelSearch()
        nearby = false
        if name.count >= 2 { find(name) }
    }

    private func findNearby() {
        cancelSearch()
        nearby = true
        loading = true
        locator.request { result in
            switch result {
            case .success(let location): find("auto repair", around: location)
            case .failure(let error):
                loading = false
                message = error.localizedDescription
            }
        }
    }

    private func find(_ text: String, around origin: CLLocation? = nil) {
        loading = true
        search = Task { @MainActor in
            do {
                if origin == nil { try await Task.sleep(for: .milliseconds(350)) }
                let request = MKLocalSearch.Request()
                request.resultTypes = .pointOfInterest
                request.naturalLanguageQuery = text
                if let origin {
                    request.region = MKCoordinateRegion(center: origin.coordinate, latitudinalMeters: 30_000, longitudinalMeters: 30_000)
                }
                let response = try await MKLocalSearch(request: request).start()
                try Task.checkCancellation()
                var matches = response.mapItems.filter { $0.name?.isEmpty == false }
                if let origin {
                    func distance(_ item: MKMapItem) -> Double { item.placemark.location?.distance(from: origin) ?? .infinity }
                    matches = matches.filter { distance($0) <= 20_000 }.sorted { distance($0) < distance($1) }
                }
                results = matches
                if matches.isEmpty { message = "No shops found. Try a business name and city." }
            } catch {
                guard !Task.isCancelled else { return }
                message = (error as? MKError)?.code == .placemarkNotFound
                    ? "No shops found. Try a business name and city."
                    : "Couldn’t search Apple Maps. You can still enter the shop name."
            }
            loading = false
        }
    }
}
