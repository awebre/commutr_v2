import SwiftUI
import UniformTypeIdentifiers

struct FailedScan: Identifiable, Codable {
    let id: UUID
    let date: Date
    let scanner: String
    let readings: [String: String]
    let recognizedText: [String]?
    let version: String
    let system: String
    var correction: String

    static func directory() throws -> URL {
        var url = URL.applicationSupportDirectory.appending(path: "FailedScans", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try url.setResourceValues(flags)
        return url
    }

    var folder: URL {
        URL.applicationSupportDirectory.appending(path: "FailedScans").appending(path: id.uuidString)
    }
    var photoURL: URL { folder.appending(path: "photo.jpg") }

    func writeMetadata() throws {
        try JSONEncoder().encode(self).write(to: folder.appending(path: "scan.json"), options: .atomic)
    }

    @MainActor
    static func save(scanner: String, readings: [String: String], recognizedText: [String], image: UIImage) throws {
        let info = Bundle.main.infoDictionary ?? [:]
        let scan = Self(id: UUID(), date: .now, scanner: scanner, readings: readings, recognizedText: recognizedText,
                        version: "\(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?"))",
                        system: UIDevice.current.systemVersion, correction: "")
        let root = try directory()
        let staging = root.appending(path: ".\(scan.id.uuidString)")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: staging) }
        // Render pixels into a new JPEG so imported EXIF and GPS tags stay out of the collection.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let jpeg = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.95) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        try jpeg.write(to: staging.appending(path: "photo.jpg"))
        try JSONEncoder().encode(scan).write(to: staging.appending(path: "scan.json"))
        try FileManager.default.moveItem(at: staging, to: scan.folder)
    }
}

struct SaveFailedScan: View {
    let scanner: String
    let readings: [String: String]
    let photo: UIImage
    var crop: UIImage?
    var recognizedText: [String] = []
    @State private var fullPhoto = false
    @State private var saved = false
    @State private var problem: String?

    var body: some View {
        Section {
            if crop != nil && !saved {
                Picker("Image to keep", selection: $fullPhoto) {
                    Text("Display crop").tag(false)
                    Text("Full photo").tag(true)
                }
            }
            Button {
                problem = nil
                do {
                    try FailedScan.save(scanner: scanner, readings: readings, recognizedText: recognizedText, image: fullPhoto ? photo : crop ?? photo)
                    saved = true
                } catch { problem = error.localizedDescription }
            } label: {
                Label(saved ? "Saved to Failed Scans" : "Save failed scan", systemImage: saved ? "checkmark" : "tray.and.arrow.down")
            }
            .disabled(saved)
            if let problem { Text(problem).foregroundStyle(.red) }
        } footer: {
            Text("Keep this image and reading on this device. Add a correction later in Failed Scans.")
        }
    }
}

struct ScanExport: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let data: Data
    let scanIDs: Set<UUID>
    struct Example: Encodable {
        let scan: FailedScan
        let jpeg: Data
    }
    init(scans: [FailedScan]) throws {
        var ids = Set<UUID>()
        var examples: [Example] = []
        for scan in scans {
            if let jpeg = try? Data(contentsOf: scan.photoURL) {
                ids.insert(scan.id)
                examples.append(Example(scan: scan, jpeg: jpeg))
            }
        }
        guard !examples.isEmpty else { throw BackupProblem("No failed scan photos are available to export.") }
        scanIDs = ids
        data = try JSONEncoder().encode(examples)
    }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
        scanIDs = []
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct FailedScansView: View {
    @State private var scans: [FailedScan] = []
    @State private var export: ScanExport?
    @State private var pendingExportIDs = Set<UUID>()
    @State private var exportedIDs = Set<UUID>()
    @State private var preparingExport = false
    @State private var exporting = false
    @State private var problem: String?

    var body: some View {
        List(scans) { scan in
            NavigationLink {
                FailedScanDetail(scan: scan)
            } label: {
                VStack(alignment: .leading) {
                    Text(scan.scanner).font(.headline)
                    Text(scan.date.formatted()).font(.subheadline)
                    Text(scan.correction.isEmpty ? "Needs review" : scan.correction)
                        .lineLimit(1).foregroundStyle(.secondary)
                }
            }
        }
        .overlay {
            if scans.isEmpty && problem == nil {
                ContentUnavailableView("No failed scans", systemImage: "viewfinder",
                                       description: Text("Save an example when a pump or trip-meter scan goes wrong."))
            }
        }
        .onAppear {
            do {
                let urls = try FileManager.default.contentsOfDirectory(at: FailedScan.directory(),
                    includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
                var loaded: [FailedScan] = []
                var skipped = 0
                for url in urls {
                    if let data = try? Data(contentsOf: url.appending(path: "scan.json")),
                       let scan = try? JSONDecoder().decode(FailedScan.self, from: data) {
                        loaded.append(scan)
                    } else {
                        skipped += 1
                    }
                }
                scans = loaded.sorted { $0.date > $1.date }
                if skipped > 0 {
                    problem = "Skipped \(skipped) unreadable failed \(skipped == 1 ? "scan" : "scans")."
                }
            } catch { problem = error.localizedDescription }
        }
        .navigationTitle("Failed Scans")
        .toolbar {
            Button("Export all", systemImage: "square.and.arrow.up") {
                let snapshot = scans
                preparingExport = true
                Task {
                    defer { preparingExport = false }
                    do {
                        let built = try await Task.detached(priority: .userInitiated) {
                            try ScanExport(scans: snapshot)
                        }.value
                        pendingExportIDs = built.scanIDs
                        export = built
                        exporting = true
                    } catch { problem = error.localizedDescription }
                }
            }.disabled(scans.isEmpty || preparingExport)
        }
        .fileExporter(isPresented: $exporting, document: export, contentType: .json, defaultFilename: "Failed Scans") { result in
            switch result {
            case .success:
                exportedIDs = pendingExportIDs
            case .failure(let error):
                if !(error is CocoaError && (error as? CocoaError)?.code == .userCancelled) {
                    problem = error.localizedDescription
                }
            }
            pendingExportIDs.removeAll()
            export = nil
        }
        .onChange(of: exporting) { _, active in
            if !active {
                export = nil
            }
        }
        .alert("Export complete", isPresented: Binding(
            get: { !exportedIDs.isEmpty },
            set: { if !$0 { exportedIDs.removeAll() } }
        ), presenting: exportedIDs) { ids in
            Button("Keep on device", role: .cancel) {}
            Button("Delete exported scans", role: .destructive) { deleteExported(ids) }
        } message: { ids in
            Text("Remove the \(ids.count == 1 ? "exported scan" : "\(ids.count) exported scans") from this device? Your saved export will still be available in Files.")
        }
        .alert("Failed Scans", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: { Text(problem ?? "") }
    }

    private func deleteExported(_ ids: Set<UUID>) {
        for scan in scans.filter({ ids.contains($0.id) }) {
            do {
                try FileManager.default.removeItem(at: scan.folder)
                scans.removeAll { $0.id == scan.id }
            } catch {
                problem = error.localizedDescription
                return
            }
        }
    }
}

private struct FailedScanDetail: View {
    @State var scan: FailedScan
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var problem: String?

    var body: some View {
        Form {
            if let image = UIImage(contentsOfFile: scan.photoURL.path) {
                Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("Saved scan")
            }
            Section("Scanner reading") {
                if scan.readings.isEmpty { Text("No reading") }
                ForEach(scan.readings.keys.sorted(), id: \.self) { key in
                    LabeledContent(key, value: scan.readings[key] ?? "")
                }
            }
            if let lines = scan.recognizedText, !lines.isEmpty {
                DisclosureGroup("Recognized text") { Text(lines.joined(separator: "\n")) }
            }
            Section("What was wrong?") {
                TextField("Correct reading or notes", text: $scan.correction, axis: .vertical)
                    .onChange(of: scan.correction) {
                        do { try scan.writeMetadata() } catch { problem = error.localizedDescription }
                    }
            }
            LabeledContent("App build", value: scan.version)
            LabeledContent("iOS", value: scan.system)
            Button("Delete example", role: .destructive) { confirmDelete = true }
                .confirmationDialog("Delete this saved scan?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete example", role: .destructive) {
                        do { try FileManager.default.removeItem(at: scan.folder); dismiss() }
                        catch { problem = error.localizedDescription }
                    }
                }
            if let problem { Text(problem).foregroundStyle(.red) }
        }
        .navigationTitle(scan.scanner)
    }
}
