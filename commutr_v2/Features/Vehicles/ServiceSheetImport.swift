import ImageIO
import PDFKit
import PhotosUI
import SwiftUI
import VisionKit

struct ServiceSheetImport: View {
    let vehicleName: String
    let apply: (ServiceSheetReader.Reading, Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var photos: [PhotosPickerItem] = []
    @State private var scanning = false
    @State private var usePaymentDifference = false
    @State private var busy = false
    @State private var error: String?
    @State private var packet: ServiceSheetPacket?
    @State private var work: Task<Void, Never>?
    @State private var loadID = UUID()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Vehicle", value: vehicleName)
                    if packet == nil && !busy {
                        PhotosPicker(selection: $photos, maxSelectionCount: 20, selectionBehavior: .ordered, matching: .images) {
                            Label("Choose page photos", systemImage: "photo.on.rectangle.angled")
                        }
                        if VNDocumentCameraViewController.isSupported {
                            Button("Scan paper pages", systemImage: "doc.viewfinder") { scanning = true }
                        }
                    }
                } footer: {
                    if packet == nil { Text("Choose the pages from one shop visit, including any checklist or payment receipt.") }
                }
                if busy { ProgressView("Reading pages…") }
                if let packet {
                    Section("Review sheets") {
                        if let shop = packet.reading.shop { LabeledContent("Shop", value: shop) }
                        if let date = packet.reading.date {
                            LabeledContent("Invoice date", value: date.formatted(date: .abbreviated, time: .omitted))
                        }
                        if let miles = packet.reading.miles { LabeledContent("Odometer", value: miles + " mi") }
                        ForEach(packet.reading.items, id: \.key) { item in
                            LabeledContent {
                                Text(item.price?.formatted(.currency(code: "USD")) ?? "Check price")
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(item.name)
                                    if item.status != .performed { Text(item.status.rawValue).font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                        }
                        if let tax = packet.reading.tax { LabeledContent("Tax", value: tax.formatted(.currency(code: "USD"))) }
                        if let total = packet.reading.total { LabeledContent("Invoice total", value: total.formatted(.currency(code: "USD"))) }
                        if let fee = packet.reading.cardSurcharge {
                            LabeledContent("Card surcharge", value: fee.formatted(.currency(code: "USD")))
                        }
                        ForEach(packet.reading.notes, id: \.self) { Text($0) }
                        ForEach(packet.reading.warnings, id: \.self) { Label($0, systemImage: "exclamationmark.circle").font(.subheadline) }
                        if let difference = packet.reading.unverifiedPaymentDifference {
                            Toggle("Use \(difference.formatted(.currency(code: "USD"))) as card surcharge", isOn: $usePaymentDifference)
                        }
                        NavigationLink("View original pages (\(packet.count))") { ServicePagesPreview(data: packet.pdf) }
                    }
                    Section {
                        Button("Use in visit") {
                            var reading = packet.reading
                            if usePaymentDifference { reading.cardSurcharge = reading.unverifiedPaymentDifference }
                            apply(reading, packet.pdf)
                            dismiss()
                        }
                    } footer: { Text("All pages will be attached to this visit. You can edit the items and amounts before saving.") }
                }
                if let error { Text(error).foregroundStyle(.secondary) }
            }
            .navigationTitle("Import service sheets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .sheet(isPresented: $scanning) {
                ServiceDocumentCamera { result in
                    scanning = false
                    switch result {
                    case .success(let images): if !images.isEmpty { load(count: images.count) { images[$0] } }
                    case .failure(let failure): error = failure.localizedDescription
                    }
                }.ignoresSafeArea()
            }
            .onChange(of: photos) { _, selection in
                guard !selection.isEmpty else { return }
                load(count: selection.count) { index in
                    guard let data = try await selection[index].loadTransferable(type: Data.self) else {
                        throw BackupProblem("Couldn’t load page \(index + 1). Choose the photos again.")
                    }
                    return data
                }
            }
            .onDisappear { if busy { work?.cancel() } }
        }
    }

    private func load(count: Int, page: @escaping (Int) async throws -> Data) {
        work?.cancel()
        let current = UUID()
        loadID = current
        busy = true
        error = nil
        work = Task {
            do {
                let built = try await ServiceSheetPacket.make(count: count, page: page)
                guard !Task.isCancelled, loadID == current else { return }
                packet = built
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, loadID == current else { return }
                self.error = error.localizedDescription
                photos = []
            }
            if loadID == current { busy = false }
        }
    }
}

struct ServiceSheetPacket {
    let reading: ServiceSheetReader.Reading
    let pdf: Data
    let count: Int

    static func make(count: Int, page: (Int) async throws -> Data) async throws -> Self {
        let document = PDFDocument()
        var observations: [[ServiceSheetReader.Cell]] = []
        for index in 0..<count {
            try Task.checkCancellation()
            let data = try await page(index)
            try autoreleasepool {
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                          kCGImageSourceCreateThumbnailFromImageAlways: true,
                          kCGImageSourceCreateThumbnailWithTransform: true,
                          kCGImageSourceThumbnailMaxPixelSize: 2600
                      ] as CFDictionary),
                      let pdfPage = PDFPage(image: UIImage(cgImage: image),
                                            options: [.compressionQuality: 0.8]) else {
                    throw BackupProblem("Couldn’t open page \(index + 1).")
                }
                observations.append(try ServiceSheetReader.recognize(image))
                document.insert(pdfPage, at: document.pageCount)
            }
        }
        try Task.checkCancellation()
        let reading = try ServiceSheetReader.read(observations)
        guard let pdf = document.dataRepresentation() else { throw BackupProblem("Couldn’t assemble the pages.") }
        return Self(reading: reading, pdf: pdf, count: count)
    }
}

private struct ServicePagesPreview: UIViewRepresentable {
    let data: Data
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = PDFDocument(data: data)
        view.autoScales = true
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {}
}

private struct ServiceDocumentCamera: UIViewControllerRepresentable {
    let finish: (Result<[Data], Error>) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController()
        camera.delegate = context.coordinator
        return camera
    }
    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}
    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let finish: (Result<[Data], Error>) -> Void
        init(finish: @escaping (Result<[Data], Error>) -> Void) { self.finish = finish }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { finish(.success([])) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { finish(.failure(error)) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            guard scan.pageCount <= 20 else { finish(.failure(BackupProblem("Scan up to 20 pages per visit."))); return }
            do {
                let pages = try (0..<scan.pageCount).map { index in
                    try autoreleasepool {
                        guard let data = scan.imageOfPage(at: index).jpegData(compressionQuality: 0.9) else {
                            throw BackupProblem("Couldn’t read scanned page \(index + 1).")
                        }
                        return data
                    }
                }
                finish(.success(pages))
            } catch { finish(.failure(error)) }
        }
    }
}
