import PhotosUI
import SwiftUI

struct TripScanButton: View {
    let apply: (TripReading) -> Void
    @State private var camera = false
    @State private var picker = false
    @State private var item: PhotosPickerItem?
    @State private var capture: Data?
    @State private var requestID: UUID?
    @State private var recognizedText: [String] = []
    @State private var photo: UIImage?
    @State private var reading: TripReading?
    @State private var reviewing = false
    @State private var failed = false

    var body: some View {
        HStack {
            if requestID != nil {
                ProgressView("Reading trip meter…")
            } else {
                Button("Scan trip meter", systemImage: "viewfinder") {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) { camera = true }
                    else { picker = true }
                }
                Spacer()
                Button("Choose dashboard photo", systemImage: "photo") { picker = true }
                    .labelStyle(.iconOnly)
            }
        }
        .buttonStyle(.borderless)
        .photosPicker(isPresented: $picker, selection: $item, matching: .images)
        .onChange(of: item) { if item != nil { requestID = UUID() } }
        .fullScreenCover(isPresented: $camera, onDismiss: {
            if capture != nil { requestID = UUID() }
        }) {
            LiveScanCamera(mode: .trip) { capture = $0; camera = false }
        }
        .task(id: requestID) {
            guard requestID != nil else { return }
            defer { capture = nil; item = nil; requestID = nil }
            recognizedText = []
            photo = nil
            reading = nil
            do {
                let data: Data?
                if let capture { data = capture } else { data = try await item?.loadTransferable(type: Data.self) }
                guard let data else { failed = true; return }
                photo = UIImage(data: data)
                let (result, lines) = try await Task.detached(priority: .userInitiated) {
                    var lines: [String] = []
                    let result = try TripDisplayReader.read(data) { lines = $0 }
                    return (result, lines)
                }.value
                try Task.checkCancellation()
                recognizedText = lines
                reading = result
                reviewing = photo != nil
                failed = photo == nil
            } catch { if !Task.isCancelled { reviewing = photo != nil; failed = photo == nil } }
        }
        .sheet(isPresented: $reviewing, onDismiss: { reading = nil; photo = nil }) {
            if let photo {
                NavigationStack {
                    Form {
                        if let reading {
                            Image(decorative: reading.crop, scale: 1).resizable().scaledToFit()
                            LabeledContent(reading.label, value: "\(reading.distance.formatted()) \(reading.unit)")
                            Text("Check the digits and unit. Use the trip you reset at your last fill-up.")
                            SaveFailedScan(scanner: "Trip meter", readings: [reading.label: "\(reading.distance) \(reading.unit)"],
                                           photo: photo, crop: UIImage(cgImage: reading.crop), recognizedText: recognizedText)
                        } else {
                            Image(uiImage: photo).resizable().scaledToFit()
                            if recognizedText.contains(where: { $0.localizedCaseInsensitiveContains("range") || $0.localizedCaseInsensitiveContains("mpg") }) {
                                Text("Frame the trip label, distance, and mi or km unit together. Move closer and hold still until the digits are sharp.")
                            } else {
                                Text("No trip reading found. Include the label, distance, and unit in the photo.")
                            }
                            SaveFailedScan(scanner: "Trip meter", readings: [:], photo: photo, recognizedText: recognizedText)
                        }
                    }
                    .navigationTitle("Review trip meter")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { reviewing = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            if let reading { Button("Use distance") { apply(reading); reviewing = false } }
                        }
                    }
                }
            }
        }
        .alert("Couldn’t identify one trip distance", isPresented: $failed) {
            Button("OK") {}
        } message: {
            Text("Photograph one trip reading with its label, decimal point and mi or km unit visible, or enter the distance manually.")
        }
    }
}
