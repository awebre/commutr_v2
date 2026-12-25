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
        ScanTriggerControls(
            isBusy: request != nil,
            progressTitle: "Reading Pump…",
            scanTitle: "Scan Pump",
            photoTitle: "Choose Pump Photo",
            onCamera: { showingCamera = true },
            onPhotoLibrary: { showingPhotoPicker = true }
        )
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
            PumpReviewSheet(
                photo: review.photo,
                text: review.text,
                initialReading: review.reading,
                existingStation: existingStation,
                nearbyState: nearby.state,
                chosen: $chosen,
                didChoose: $didChoose,
                onCancel: { self.review = nil },
                onApply: { updatedReading, station in
                    apply(updatedReading, station)
                    self.review = nil
                }
            )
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
                nearby.stop()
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
                nearby.stop()
                unreadText = text
                unreadPhoto = photo
            }
        } catch is CancellationError {
            nearby.stop()
            return
        } catch {
            nearby.stop()
            if let decodedPhoto { unreadPhoto = decodedPhoto } else { showReadError = true }
        }
    }
}

private struct PumpReviewSheet: View {
    private enum Field {
        case gallons, sale
    }

    let photo: UIImage
    let text: [String]
    let initialReading: PumpDisplayReading
    let existingStation: GasStation?
    let nearbyState: NearbyStations.State
    @Binding var chosen: GasStation?
    @Binding var didChoose: Bool
    let onCancel: () -> Void
    let onApply: (PumpDisplayReading, GasStation?) -> Void

    @State private var gallons: Decimal?
    @State private var sale: Decimal?
    @FocusState private var focusedField: Field?

    init(
        photo: UIImage,
        text: [String],
        initialReading: PumpDisplayReading,
        existingStation: GasStation?,
        nearbyState: NearbyStations.State,
        chosen: Binding<GasStation?>,
        didChoose: Binding<Bool>,
        onCancel: @escaping () -> Void,
        onApply: @escaping (PumpDisplayReading, GasStation?) -> Void
    ) {
        self.photo = photo
        self.text = text
        self.initialReading = initialReading
        self.existingStation = existingStation
        self.nearbyState = nearbyState
        self._chosen = chosen
        self._didChoose = didChoose
        self.onCancel = onCancel
        self.onApply = onApply
        self._gallons = State(initialValue: initialReading.gallons)
        self._sale = State(initialValue: initialReading.sale)
    }

    private var stationOptions: [StationMatch.Option] {
        guard case .results(let matches) = nearbyState else { return [] }
        return StationMatch.options(matches, text: text)
    }

    private var effectiveReading: PumpDisplayReading? {
        guard let gallons, gallons > 0, !gallons.isNaN else { return nil }
        if let sale, sale <= 0 || sale.isNaN { return nil }
        let cleanSale = sale

        if gallons == initialReading.gallons,
           cleanSale == initialReading.sale,
           !initialReading.isPriceEstimated,
           let exact = initialReading.pricePerGallon {
            return PumpDisplayReading(
                gallons: gallons,
                pricePerGallon: exact,
                sale: cleanSale,
                isPriceEstimated: false,
                requiresGallonConfirmation: initialReading.requiresGallonConfirmation
            )
        }

        if let cleanSale,
           let estimated = PumpDisplayReading.estimatedPricePerGallon(sale: cleanSale, gallons: gallons) {
            return PumpDisplayReading(
                gallons: gallons,
                pricePerGallon: estimated,
                sale: cleanSale,
                isPriceEstimated: true,
                requiresGallonConfirmation: initialReading.requiresGallonConfirmation
            )
        }

        return PumpDisplayReading(
            gallons: gallons,
            pricePerGallon: nil,
            sale: nil,
            isPriceEstimated: false,
            requiresGallonConfirmation: initialReading.requiresGallonConfirmation
        )
    }

    var body: some View {
        let options = stationOptions
        let selection = didChoose ? chosen : existingStation ?? StationMatch.suggested(options)
        let currentReading = effectiveReading

        NavigationStack {
            Form {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 260)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Pump display photo")

                Section {
                    LabeledContent(initialReading.requiresGallonConfirmation ? "Volume" : "Gallons") {
                        TextField("0.000", value: $gallons, format: .number)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .focused($focusedField, equals: .gallons)
                    }
                    LabeledContent(initialReading.requiresGallonConfirmation ? "Suggested Total ($)" : "Pump Total ($)") {
                        TextField("Optional", value: $sale, format: .number)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .focused($focusedField, equals: .sale)
                    }
                    LabeledContent(
                        initialReading.requiresGallonConfirmation ? "Estimated $/US gal" : "Price per Gallon",
                        value: currentReading?.pricePerGallon.map {
                            $0.formatted(.currency(code: "USD").precision(.fractionLength(3)))
                        } ?? "—"
                    )
                } footer: {
                    if initialReading.requiresGallonConfirmation {
                        Text("Was this in US gallons? Check the total and volume before applying them.")
                    } else if currentReading?.isPriceEstimated == true {
                        Text("Check these readings against the pump. Price per gallon is calculated from the pump total and gallons.")
                    } else if currentReading?.pricePerGallon == nil {
                        Text("Enter the pump total above to automatically calculate price per gallon, or enter it on the fill-up form.")
                    } else {
                        Text("Check these readings against the pump before using them.")
                    }
                }

                Section("Station") {
                    if case .loading = nearbyState {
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
                    } else if options.isEmpty, case .loading = nearbyState {
                        EmptyView()
                    } else if options.isEmpty {
                        Text("No station match").foregroundStyle(.secondary)
                    }
                }

                SaveFailedScan(
                    scanner: "Pump",
                    readings: reportedValues(currentReading ?? initialReading, station: StationMatch.suggested(options)),
                    photo: photo,
                    recognizedText: text
                )
            }
            .navigationTitle("Review Pump Scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(initialReading.requiresGallonConfirmation ? "Use US gallons" : "Use Readings") {
                        guard let currentReading else { return }
                        onApply(currentReading, selection)
                    }
                    .disabled(currentReading == nil)
                }
                ToolbarItem(placement: .keyboard) {
                    Button("Done") { focusedField = nil }
                }
            }
        }
    }

    private func reportedValues(_ reading: PumpDisplayReading, station: GasStation?) -> [String: String] {
        var values = [reading.requiresGallonConfirmation ? "Volume (unit unconfirmed)" : "Gallons": "\(reading.gallons)"]
        if let sale = reading.sale { values["Sale ($)"] = "\(sale)" }
        if let price = reading.pricePerGallon {
            values[reading.isPriceEstimated ? "Estimated $/gal" : "$/gal"] = "\(price)"
        }
        if let station { values["Station"] = station.name }
        return values
    }
}
