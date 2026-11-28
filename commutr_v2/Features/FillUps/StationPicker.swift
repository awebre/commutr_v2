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
        var seen = Set<String>()
        return Array(history.lazy.compactMap(\.linkedStation?.value).filter { seen.insert($0.id).inserted }.prefix(5))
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
final class NearbyStations: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    typealias Match = StationMatch.Candidate

    enum State {
        case idle, loading, results([Match]), message(String)
    }

    @Published private(set) var state = State.idle
    private let manager = CLLocationManager()
    private var waitingForPermission = false
    private var search: Task<Void, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    private var captureTime: Date?

    func findForCapture() {
        captureTime = .now
        findIfAuthorized()
    }

    func findIfAuthorized() {
        if [.authorizedAlways, .authorizedWhenInUse].contains(manager.authorizationStatus) { find() }
    }

    func find() {
        switch manager.authorizationStatus {
        case .notDetermined:
            state = .loading
            waitingForPermission = true
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            state = .loading
            manager.requestLocation()
        default:
            state = .message("Location access is off. Enable it in Settings to find nearby stations.")
        }
    }

    func stop() {
        waitingForPermission = false
        manager.stopUpdatingLocation()
        search?.cancel()
        captureTime = nil
        state = .idle
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard waitingForPermission, manager.authorizationStatus != .notDetermined else { return }
        waitingForPermission = false
        find()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard case .loading = state else { return }
        state = .message("Couldn’t get your location.")
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard case .loading = state, let origin = locations.last else { return }
        if let captureTime, (abs(origin.timestamp.timeIntervalSince(captureTime)) > 30 ||
            !(0...100).contains(origin.horizontalAccuracy)) {
            state = .message("No reliable capture location.")
            return
        }
        find(around: origin, radius: captureTime == nil ? 10_000 : 250)
    }

    func find(around origin: CLLocation, radius: CLLocationDistance) {
        state = .loading
        search?.cancel()
        search = Task {
            let request = MKLocalPointsOfInterestRequest(center: origin.coordinate, radius: radius)
            request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.gasStation])
            do {
                let response = try await MKLocalSearch(request: request).start()
                guard !Task.isCancelled else { return }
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
                }.sorted { $0.distance < $1.distance }
                state = matches.isEmpty ? .message("No gas stations found nearby.") : .results(matches)
            } catch {
                guard !Task.isCancelled else { return }
                state = .message("Couldn’t load nearby stations. Check your connection and try again.")
            }
        }
    }
}
