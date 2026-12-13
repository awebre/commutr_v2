import SwiftUI
import SwiftData
import UniformTypeIdentifiers

private extension UTType {
    static let commutrBackup = UTType(exportedAs: "com.austinwebre.commutr.backup", conformingTo: .json)
}

private struct BackupDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.commutrBackup]
    let data: Data

    init(_ backup: VehicleBackup) throws { data = try JSONEncoder().encode(backup) }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct VehicleBackupView: View {
    @Environment(\.modelContext) private var context
    @State private var document: BackupDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var preview: RestorePreview?
    @State private var error: String?
    @State private var status: String?
    @State private var exportSummary = ""

    var body: some View {
        List {
            Section {
                Button("Save Backup to Files", systemImage: "square.and.arrow.up", action: export)
                Button("Restore from File", systemImage: "arrow.counterclockwise") { importing = true }
            } footer: {
                Text("Includes vehicles, archived vehicles, fill-ups, station links, chart markers, service visits with invoices, and drafts on this device.")
            }
            if let status { Text(status).foregroundStyle(.secondary) }
        }
        .navigationTitle("Back Up & Restore")
        .fileExporter(isPresented: $exporting, document: document, contentType: .commutrBackup,
                      defaultFilename: "Daily Commutr " + Date.now.ISO8601Format(.iso8601(timeZone: .current).year().month().day())) { result in
            switch result {
            case .success: status = "Backup saved. " + exportSummary
            case .failure(let failure): report(failure)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commutrBackup]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let backup = try JSONDecoder().decode(VehicleBackup.self, from: Data(contentsOf: url))
                preview = try RestorePreview(backup: backup, local: VehicleBackup(context: context))
            } catch { report(error) }
        }
        .navigationDestination(isPresented: Binding(get: { preview != nil }, set: { if !$0 { preview = nil } })) {
            if let preview {
                BackupReview(preview: preview) { count in
                    self.preview = nil
                    status = "Restored \(count) " + (count == 1 ? "item." : "items.")
                }
            }
        }
        .alert("Backup unavailable", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    private func report(_ failure: Error) {
        if let cocoa = failure as? CocoaError, cocoa.code == .userCancelled { return }
        error = failure.localizedDescription
    }

    private func export() {
        do {
            let backup = try VehicleBackup(context: context)
            document = try BackupDocument(backup)
            exportSummary = "\(backup.vehicles.count) vehicles, \(backup.fillUps.count) fill-ups, \(backup.markers.filter { $0.service == nil }.count) markers, \(backup.markers.filter { $0.service != nil }.count) service visits, \(backup.drafts.count) drafts."
            exporting = true
        } catch { report(error) }
    }
}

private struct BackupReview: View {
    @Environment(\.modelContext) private var context
    let preview: RestorePreview
    let finished: (Int) -> Void
    @State private var selection: Set<RestorePreview.Key>
    @State private var error: String?

    init(preview: RestorePreview, finished: @escaping (Int) -> Void) {
        self.preview = preview
        self.finished = finished
        _selection = State(initialValue: preview.defaultSelection)
    }

    var body: some View {
        List {
            Section("Backup from " + preview.backup.created.formatted(date: .abbreviated, time: .shortened)) {
                ForEach([RestorePreview.Status.missing, .conflict, .possible, .identical], id: \.self) { status in
                    LabeledContent(status.rawValue, value: String(preview.rows.filter { $0.status == status }.count))
                }
            }
            ForEach(preview.backup.vehicles) { car in
                let rows = preview.rows.filter { $0.vehicle == car.id && $0.status != .identical }
                if !rows.isEmpty {
                    Section(car.name) {
                        ForEach(rows) { row in
                            Toggle(isOn: Binding(get: { selection.contains(row.id) }, set: { include in
                                if include {
                                    selection.insert(row.id)
                                } else {
                                    selection.remove(row.id)
                                    if row.id == .car(row.vehicle), !preview.existingVehicles.contains(row.vehicle) {
                                        for child in rows { selection.remove(child.id) }
                                    }
                                }
                            })) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(row.title)
                                    if let current = row.current {
                                        Text(row.status == .possible ? "Possible match · " + current : "Current · " + current)
                                        Text(row.status == .possible ? "Add separately · " + row.incoming : "Use backup · " + row.incoming)
                                            .foregroundStyle(.secondary)
                                    } else { Text(row.incoming).foregroundStyle(.secondary) }
                                }
                                .font(.subheadline)
                            }
                            .disabled(!preview.canSelect(row, selection: selection))
                        }
                    }
                }
            }
            if !preview.rows.allSatisfy({ $0.status == .identical }) {
                Button("Restore selected (\(selection.count))") {
                    do {
                        let count = try preview.restore(selection: selection, container: context.container)
                        finished(count)
                    } catch { self.error = error.localizedDescription }
                }
                .disabled(selection.isEmpty)
            } else { Text("Everything in this backup is already here.") }
        }
        .navigationTitle("Review Restore")
        .alert("Couldn’t restore backup", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }
}
