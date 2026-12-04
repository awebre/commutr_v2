import PhotosUI
import SwiftUI
import UIKit

struct PumpScanButton: View {
    let existingStation: GasStation?
    let apply: (PumpDisplayReading, GasStation?) -> Void
    @StateObject private var nearby = NearbyStations()
    @State private var chosen: GasStation?
    @State private var didChoose = false

    private struct ScanRequest {
        enum Source {
            case camera(Data)
            case photoLibrary(PhotosPickerItem)
        }

        let id = UUID()
        let source: Source
    }

    private struct Review: Identifiable {
        let id = UUID()
        let photo: UIImage
        let text: [String]
        let reading: PumpDisplayReading
    }

    @State private var showingCamera = false
    @State private var capturedPhoto: Data?
    @State private var showingPhotoPicker = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var request: ScanRequest?
    @State private var review: Review?
    @State private var unreadText: [String] = []
    @State private var unreadPhoto: UIImage?
    @State private var showReadError = false

    var body: some View {
        let hasCamera = UIImagePickerController.isSourceTypeAvailable(.camera)
        HStack {
            if request != nil {
                ProgressView("Reading Pump…")
            } else {
                Button("Scan Pump", systemImage: "viewfinder") {
                    if hasCamera {
                        showingCamera = true
                    } else {
                        showingPhotoPicker = true
                    }
                }
                if hasCamera {
                    Spacer()
                    Button("Choose Pump Photo", systemImage: "photo") { showingPhotoPicker = true }
                        .labelStyle(.iconOnly)
                }
            }
        }
        .buttonStyle(.borderless)
        .photosPicker(isPresented: $showingPhotoPicker, selection: $selectedPhoto, matching: .images)
        .fullScreenCover(isPresented: $showingCamera, onDismiss: scanCapturedPhoto) {
            LiveScanCamera(mode: .pump) { photo in
                nearby.stop()
                if photo != nil { nearby.findForCapture() }
                capturedPhoto = photo
                showingCamera = false
            }
        }
        .onChange(of: selectedPhoto) {
            guard let selectedPhoto else { return }
            nearby.stop()
            request = ScanRequest(source: .photoLibrary(selectedPhoto))
            self.selectedPhoto = nil
        }
        .task(id: request?.id) {
            if let request {
                await scan(request)
            }
        }
        .onDisappear { nearby.stop() }
        .sheet(item: $review, onDismiss: { nearby.stop() }) { review in
            let options = stationOptions(for: review)
            let selection = didChoose ? chosen : existingStation ?? StationMatch.suggested(options)
            NavigationStack {
                Form {
                    Image(uiImage: review.photo)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 260)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Pump display photo")

                    Section {
                        LabeledContent(review.reading.requiresGallonConfirmation ? "Volume" : "Gallons", value: review.reading.gallons.formatted())
                        if let sale = review.reading.sale {
                            LabeledContent(review.reading.requiresGallonConfirmation ? "Suggested total" : "Pump Total", value: sale.formatted(.currency(code: "USD")))
                        }
                        if !review.reading.requiresGallonConfirmation, let price = review.reading.pricePerGallon {
                            LabeledContent("Price per Gallon", value: price.formatted(
                                .currency(code: "USD").precision(.fractionLength(3))
                            ))
                        }
                    } footer: {
                        if review.reading.requiresGallonConfirmation {
                            Text("Was this in US gallons? Check the total and volume before applying them.")
                        } else if review.reading.isPriceEstimated {
                            Text("Check these readings against the pump. Price per gallon is estimated from the total and gallons.")
                        } else if review.reading.pricePerGallon == nil {
                            Text("Check gallons against the pump. Enter the price per gallon on the fill-up form.")
                        } else {
                            Text("Check these readings against the pump before using them.")
                        }
                    }
                    Section("Station") {
                        if case .loading = nearby.state {
                            ProgressView("Looking for nearby stations…")
                        }
                        if let selection, !options.prefix(3).contains(where: { $0.candidate.station.id == selection.id }) {
                            Label(selection.name, systemImage: "checkmark")
                        }
                        ForEach(options.prefix(3), id: \.candidate.station.id) { option in
                            let station = option.candidate.station
                            Button {
                                chosen = station
                                didChoose = true
                            } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(station.name)
                                        Text(station.address).font(.caption)
                                        if let evidence = option.evidence {
                                            Text("“\(evidence)” visible on pump").font(.caption)
                                        } else {
                                            Text("\(Int(option.candidate.distance.rounded())) m from capture location").font(.caption)
                                        }
                                    }
                                    Spacer()
                                    if selection?.id == station.id { Image(systemName: "checkmark") }
                                }
                            }
                        }
                        if selection != nil {
                            Button("Use readings without a station") {
                                chosen = nil
                                didChoose = true
                            }
                        } else if options.isEmpty, case .loading = nearby.state {
                            EmptyView()
                        } else if options.isEmpty {
                            Text("No station match").foregroundStyle(.secondary)
                        }
                    }
                    SaveFailedScan(scanner: "Pump", readings: reportedValues(review.reading, station: StationMatch.suggested(options)), photo: review.photo, recognizedText: review.text)
                }
                .navigationTitle("Review Pump Scan")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { self.review = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(review.reading.requiresGallonConfirmation ? "Use US gallons" : "Use Readings") {
                            apply(review.reading, selection)
                            self.review = nil
                        }
                    }
                }
            }
        }
        .sheet(isPresented: Binding(get: { unreadPhoto != nil }, set: { if !$0 { unreadPhoto = nil } })) {
            if let unreadPhoto {
                NavigationStack {
                    Form {
                        Image(uiImage: unreadPhoto).resizable().scaledToFit()
                        if unreadText.contains(where: { ["87", "89", "91", "93", "regular", "unleaded", "diesel"].contains($0.lowercased()) }) {
                            Text("Fuel grades detected. Move closer and fill the frame with the sale and gallons display.")
                        } else {
                            Text("No pump reading found. Try a closer, straight-on photo or enter the readings manually.")
                        }
                        SaveFailedScan(scanner: "Pump", readings: [:], photo: unreadPhoto, recognizedText: unreadText)
                    }
                    .navigationTitle("Review pump scan")
                    .toolbar { Button("Done") { self.unreadPhoto = nil } }
                }
            }
        }
        .alert("Couldn’t read the pump", isPresented: $showReadError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try a closer, straight-on photo of the sale and gallons, or enter the readings manually.")
        }
    }

    private func reportedValues(_ reading: PumpDisplayReading, station: GasStation?) -> [String: String] {
        var values = [reading.requiresGallonConfirmation ? "Volume (unit unconfirmed)" : "Gallons": "\(reading.gallons)"]
        if let sale = reading.sale { values["Sale ($)"] = "\(sale)" }
        if !reading.requiresGallonConfirmation, let price = reading.pricePerGallon {
            values[reading.isPriceEstimated ? "Estimated $/gal" : "$/gal"] = "\(price)"
        }
        if let station { values["Station"] = station.name }
        return values
    }

    private func stationOptions(for review: Review) -> [StationMatch.Option] {
        guard case .results(let matches) = nearby.state else { return [] }
        return StationMatch.options(matches, text: review.text)
    }

    private func scanCapturedPhoto() {
        guard let capturedPhoto else { return }
        request = ScanRequest(source: .camera(capturedPhoto))
        self.capturedPhoto = nil
    }

    @MainActor
    private func scan(_ request: ScanRequest) async {
        defer {
            if self.request?.id == request.id { self.request = nil }
        }
        unreadText = []
        var decodedPhoto: UIImage?
        do {
            let data: Data?
            switch request.source {
            case .camera(let photo): data = photo
            case .photoLibrary(let item): data = try await item.loadTransferable(type: Data.self)
            }
            try Task.checkCancellation()
            guard let data, let photo = UIImage(data: data) else {
                showReadError = true
                return
            }
            decodedPhoto = photo
            if case .photoLibrary = request.source, let origin = StationMatch.location(in: data) {
                nearby.find(around: origin, radius: 250)
            }
            let (reading, text) = try await Task.detached(priority: .userInitiated) {
                var text: [String] = []
                let reading = try PumpDisplayReader.read(data) { text = $0 }
                return (reading, text)
            }.value
            try Task.checkCancellation()
            if let reading {
                didChoose = false
                chosen = nil
                review = Review(photo: photo, text: text, reading: reading)
            } else {
                unreadText = text
                unreadPhoto = photo
            }
        } catch is CancellationError {
            return
        } catch {
            if let decodedPhoto { unreadPhoto = decodedPhoto } else { showReadError = true }
        }
    }
}
