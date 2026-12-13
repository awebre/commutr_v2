import MapKit
import SwiftData
import SwiftUI

struct ServiceShopPicker: View {
    private struct ShopOption: Identifiable {
        let id: String
        let name: String
        let address: String?
    }

    private enum SearchState {
        case idle, loading, results([ShopOption]), message(String)
    }

    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \VehicleEvent.day, order: .reverse) private var history: [VehicleEvent]
    @StateObject private var locator = PlaceLocation()
    @State private var query: String
    @State private var searchState = SearchState.idle
    @State private var nearby = false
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
                Button("Find nearby shops", systemImage: "location") { findNearby() }
            }
            if !recent.isEmpty {
                Section("Recent shops") {
                    ForEach(recent, id: \.self) { shop in Button(shop) { choose(shop) } }
                }
            }
            if case .idle = searchState {
            } else {
                Section(nearby ? "Nearby shops" : "Apple Maps") {
                    switch searchState {
                    case .idle:
                        EmptyView()
                    case .loading:
                        ProgressView("Searching…")
                    case .message(let message):
                        Text(message).foregroundStyle(.secondary)
                    case .results(let options):
                        ForEach(options) { option in
                            Button { choose(option.name) } label: {
                                VStack(alignment: .leading) {
                                    Text(option.name)
                                    if let address = option.address {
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
        searchState = .idle
    }

    private func updateSearch() {
        cancelSearch()
        nearby = false
        if name.count >= 2 { find(name) }
    }

    private func findNearby() {
        cancelSearch()
        nearby = true
        searchState = .loading
        locator.request { result in
            switch result {
            case .success(let location): find("auto repair", around: location)
            case .failure(let error):
                searchState = .message(error.localizedDescription)
            }
        }
    }

    private func find(_ text: String, around origin: CLLocation? = nil) {
        searchState = .loading
        search = Task { @MainActor in
            do {
                if origin == nil { try await Task.sleep(for: .milliseconds(350)) }
                let request = MKLocalSearch.Request()
                request.resultTypes = .pointOfInterest
                request.naturalLanguageQuery = text
                if let origin {
                    request.region = MKCoordinateRegion(center: origin.coordinate, latitudinalMeters: 30_000, longitudinalMeters: 30_000)
                }
                let response = try await MapSearch.run(request)
                try Task.checkCancellation()
                var matches = response.mapItems.filter { $0.name?.isEmpty == false }
                if let origin {
                    func distance(_ item: MKMapItem) -> Double { item.placemark.location?.distance(from: origin) ?? .infinity }
                    matches = matches.filter { distance($0) <= 20_000 }.sorted { distance($0) < distance($1) }
                }
                var seen = Set<String>()
                let options = matches.compactMap { item -> ShopOption? in
                    guard let shop = item.name, !shop.isEmpty else { return nil }
                    let address = item.placemark.title
                    let key: String
                    if #available(iOS 18, *), let identifier = item.identifier?.rawValue {
                        key = identifier
                    } else {
                        let coord = item.placemark.location?.coordinate
                        key = "\(shop)|\(address ?? "")|\(coord?.latitude ?? 0)|\(coord?.longitude ?? 0)"
                    }
                    guard seen.insert(key).inserted else { return nil }
                    return ShopOption(id: key, name: shop, address: address)
                }
                searchState = options.isEmpty
                    ? .message("No shops found. Try a business name and city.")
                    : .results(options)
            } catch {
                guard !Task.isCancelled else { return }
                searchState = .message((error as? MKError)?.code == .placemarkNotFound
                    ? "No shops found. Try a business name and city."
                    : "Couldn’t search Apple Maps. You can still enter the shop name.")
            }
        }
    }
}
