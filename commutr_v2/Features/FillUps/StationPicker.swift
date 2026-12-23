import CoreLocation
import MapKit
import SwiftData
import SwiftUI

struct StationPicker: View {
    @Binding var selection: GasStation?
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \FillUp.date, order: .reverse) private var history: [FillUp]
    @StateObject private var nearby = NearbyStations()

    private var recent: [GasStation] {
        Self.recentStations(from: history)
    }

    static func recentStations(from history: [FillUp], limit: Int = 5) -> [GasStation] {
        guard limit > 0 else { return [] }
        var stations: [GasStation] = []
        var seen = Set<String>()
        for fill in history {
            guard let station = fill.linkedStation?.value,
                  seen.insert(station.id).inserted else { continue }
            stations.append(station)
            if stations.count == limit { break }
        }
        return stations
    }

    var body: some View {
        List {
            Section("Nearby stations") {
                switch nearby.state {
                case .idle:
                    Button("Find nearby stations", systemImage: "location", action: nearby.find)
                case .loading:
                    ProgressView("Finding nearby stations…")
                case .results(let matches):
                    ForEach(matches.prefix(3), id: \.station.id) { match in
                        row(match.station, distance: match.distance)
                    }
                case .message(let message):
                    Text(message).foregroundStyle(.secondary)
                    Button("Try again", action: nearby.find)
                }
            }
            if !recent.isEmpty {
                Section("Recent stations") {
                    ForEach(recent) { station in row(station) }
                }
            }
            if selection != nil {
                Button("Remove station") {
                    selection = nil
                    dismiss()
                }
            }
        }
        .navigationTitle("Choose station")
        .onAppear { nearby.findIfAuthorized() }
        .onDisappear { nearby.stop() }
    }

    private func row(_ station: GasStation, distance: CLLocationDistance? = nil) -> some View {
        Button {
            selection = station
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(station.name)
                    Text(station.address).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let distance {
                    Text(Measurement(value: distance, unit: UnitLength.meters),
                         format: .measurement(width: .abbreviated, usage: .road))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if station.id == selection?.id { Image(systemName: "checkmark") }
            }
        }
    }
}

@MainActor
final class NearbyStations: ObservableObject {
    typealias Match = StationMatch.Candidate

    enum State {
        case idle, loading, results([Match]), message(String)
    }

    @Published private(set) var state = State.idle
    private let locator = PlaceLocation()
    private var search: Task<Void, Never>?

    private var captureTime: Date?

    func findForCapture() {
        captureTime = .now
        findIfAuthorized()
    }

    func findIfAuthorized() {
        if locator.isAuthorized { find() }
    }

    func find() {
        search?.cancel()
        state = .loading
        locator.request(accurate: captureTime != nil) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                state = .message(error.localizedDescription)
            case .success(let origin):
                if let captureTime, (abs(origin.timestamp.timeIntervalSince(captureTime)) > 30 ||
                    !(0...100).contains(origin.horizontalAccuracy)) {
                    state = .message("No reliable capture location.")
                    return
                }
                find(around: origin, radius: captureTime == nil ? 10_000 : 250)
            }
        }
    }

    func stop() {
        locator.stop()
        search?.cancel()
        captureTime = nil
        state = .idle
    }

    func find(around origin: CLLocation, radius: CLLocationDistance) {
        state = .loading
        search?.cancel()
        search = Task {
            let request = MKLocalPointsOfInterestRequest(center: origin.coordinate, radius: radius)
            request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.gasStation])
            do {
                let response = try await MapSearch.run(request)
                guard !Task.isCancelled else { return }
                var seen = Set<String>()
                let matches = response.mapItems.compactMap { item -> Match? in
                    guard let name = item.name, let location = item.placemark.location else { return nil }
                    let address = [item.placemark.subThoroughfare, item.placemark.thoroughfare]
                        .compactMap { $0 }.joined(separator: " ")
                    let fallbackID = "\(name)|\(location.coordinate.latitude)|\(location.coordinate.longitude)"
                    let id: String
                    if #available(iOS 18, *) {
                        id = item.identifier?.rawValue ?? fallbackID
                    } else {
                        id = fallbackID
                    }
                    let station = GasStation(id: id, name: name, address: address.isEmpty ? item.placemark.locality ?? "" : address)
                    return Match(station: station, distance: location.distance(from: origin))
                }
                .sorted { $0.distance < $1.distance }
                .filter { seen.insert($0.station.id).inserted }
                state = matches.isEmpty ? .message("No gas stations found nearby.") : .results(matches)
            } catch {
                guard !Task.isCancelled else { return }
                state = .message((error as? MKError)?.code == .placemarkNotFound
                    ? "No gas stations found nearby."
                    : "Couldn’t load nearby stations. Check your connection and try again.")
            }
        }
    }
}

enum MapSearch {
    @MainActor
    static func run(_ request: MKLocalSearch.Request) async throws -> MKLocalSearch.Response {
        let search = MKLocalSearch(request: request)
        return try await withTaskCancellationHandler {
            try await search.start()
        } onCancel: {
            Task { @MainActor in search.cancel() }
        }
    }

    @MainActor
    static func run(_ request: MKLocalPointsOfInterestRequest) async throws -> MKLocalSearch.Response {
        let search = MKLocalSearch(request: request)
        return try await withTaskCancellationHandler {
            try await search.start()
        } onCancel: {
            Task { @MainActor in search.cancel() }
        }
    }
}

/// Requests one location only when a picker or capture flow needs it.
@MainActor
final class PlaceLocation: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    enum Failure: LocalizedError {
        case permission, unavailable

        var errorDescription: String? {
            switch self {
            case .permission: "Location access is off. Enable it in Settings to search nearby."
            case .unavailable: "Couldn’t get your location. Try again."
            }
        }
    }

    private let manager = CLLocationManager()
    private var completion: ((Result<CLLocation, Failure>) -> Void)?
    private var waitingForPermission = false

    override init() {
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.delegate = self
    }

    var isAuthorized: Bool {
        [.authorizedAlways, .authorizedWhenInUse].contains(manager.authorizationStatus)
    }

    func request(accurate: Bool = false, _ completion: @escaping (Result<CLLocation, Failure>) -> Void) {
        manager.desiredAccuracy = accurate ? kCLLocationAccuracyNearestTenMeters : kCLLocationAccuracyHundredMeters
        self.completion = completion
        switch manager.authorizationStatus {
        case .notDetermined:
            waitingForPermission = true
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            manager.requestLocation()
        default:
            finish(.failure(.permission))
        }
    }

    func stop() {
        completion = nil
        waitingForPermission = false
        manager.stopUpdatingLocation()
    }

    private func finish(_ result: Result<CLLocation, Failure>) {
        let callback = completion
        stop()
        callback?(result)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard waitingForPermission, manager.authorizationStatus != .notDetermined, let completion else { return }
        waitingForPermission = false
        request(completion)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(.failure(.unavailable))
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { finish(.failure(.unavailable)); return }
        finish(.success(location))
    }
}
