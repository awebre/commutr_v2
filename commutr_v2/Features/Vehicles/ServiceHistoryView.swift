import QuickLook
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct ServiceHistoryView: View {
    let vehicle: Vehicle
    @State private var adding = false

    private var visits: [VehicleEvent] {
        (vehicle.events ?? []).filter { $0.serviceVisit != nil }.sorted {
            ($0.day, $0.eventID.uuidString) > ($1.day, $1.eventID.uuidString)
        }
    }

    var body: some View {
        List {
            Section { OwnershipCostView(vehicle: vehicle, summary: true) }
            Section("Service history") {
                if visits.isEmpty { Text("No service visits yet").foregroundStyle(.secondary) }
                ForEach(visits) { event in
                    NavigationLink {
                        ServiceVisitDetail(vehicle: vehicle, event: event)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: event.icon.symbol).foregroundStyle(.teal)
                                .frame(width: 34, height: 34)
                                .background(.teal.opacity(0.1), in: .rect(cornerRadius: 9))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(event.label).font(.headline)
                                if let date = VehicleEvent.date(for: event.day) {
                                    Text(date, format: .dateTime.month().day().year()).font(.subheadline).foregroundStyle(.secondary)
                                }
                                if let shop = event.serviceVisit?.shop, !shop.isEmpty {
                                    Text(shop).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if let total = event.serviceVisit?.invoiceTotal {
                                Text(total, format: .currency(code: "USD")).monospacedDigit()
                            }
                        }
                    }
                }
                if vehicle.archivedAt == nil {
                    Button("Add service visit", systemImage: "plus") { adding = true }
                }
            }
        }
        .navigationTitle(vehicle.getName())
        .sheet(isPresented: $adding) {
            ChartMarkerView(vehicle: vehicle, event: nil, date: .now, history: [], newVisit: true)
        }
    }
}

struct ServiceVisitDetail: View {
    let vehicle: Vehicle
    let event: VehicleEvent
    @State private var editing = false
    @State private var preview: URL?
    @State private var previewFile: URL?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    var body: some View {
        List {
            if let visit = event.serviceVisit {
                Section {
                    if let date = VehicleEvent.date(for: event.day) {
                        LabeledContent("Date", value: date.formatted(date: .abbreviated, time: .omitted))
                    }
                    if !visit.shop.isEmpty { LabeledContent("Shop", value: visit.shop) }
                    if let miles = visit.odometerMiles { LabeledContent("Odometer", value: "\(miles.formatted()) mi") }
                }
                Section("Service items") {
                    ForEach(visit.values.items) { item in
                        LabeledContent {
                            if let price = item.price {
                                Text(price == 0 && item.status == .performed ? "Included" : price.formatted(.currency(code: "USD")))
                            } else { Text("Unpriced") }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(item.name)
                                if item.status != .performed { Text(item.status.rawValue).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                    }
                    if let tax = visit.tax { LabeledContent("Tax", value: tax.formatted(.currency(code: "USD"))) }
                    if let total = visit.invoiceTotal {
                        LabeledContent("Invoice total", value: total.formatted(.currency(code: "USD"))).bold()
                    }
                    if let fee = visit.cardSurcharge {
                        LabeledContent("Card surcharge", value: fee.formatted(.currency(code: "USD")))
                        if let invoice = visit.invoiceTotal {
                            LabeledContent("Total with surcharge", value: (invoice + fee).formatted(.currency(code: "USD"))).bold()
                        }
                    }
                    if visit.items?.isEmpty != false && visit.tax == nil && visit.invoiceTotal == nil && visit.cardSurcharge == nil {
                        Text("No items recorded").foregroundStyle(.secondary)
                    }
                }
                if !visit.notes.isEmpty { Section("Visit notes") { Text(visit.notes) } }
                if let data = visit.invoiceData, let name = visit.invoiceName {
                    Button("View invoice", systemImage: "doc") {
                        do {
                            if let old = previewFile {
                                try? FileManager.default.removeItem(at: old)
                                previewFile = nil
                            }
                            let ext = (name as NSString).pathExtension
                            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
                            try data.write(to: url, options: [.atomic, .completeFileProtection])
                            previewFile = url
                            preview = url
                        } catch { self.error = error.localizedDescription }
                    }
                }
                Toggle("Show on charts", isOn: Binding(get: { visit.showOnCharts }, set: { value in
                    do { try context.save() } catch { self.error = error.localizedDescription; return }
                    visit.showOnCharts = value
                    do { try context.save() } catch { context.rollback(); self.error = error.localizedDescription }
                })).disabled(vehicle.archivedAt != nil)
                if let date = VehicleEvent.date(for: event.day), let history = vehicle.fillUps, !history.isEmpty {
                    DisclosureGroup("Before and after") { MarkerComparisonRows(history: history, date: date) }
                }
            }
        }
        .navigationTitle(event.label)
        .toolbar {
            if vehicle.archivedAt == nil { Button("Edit") { editing = true } }
        }
        .sheet(isPresented: $editing) {
            ChartMarkerView(vehicle: vehicle, event: event, date: VehicleEvent.date(for: event.day) ?? .now,
                            history: vehicle.fillUps ?? [])
        }
        .onChange(of: event.isDeleted || event.serviceVisit == nil) { _, gone in
            if gone {
                if let file = previewFile {
                    try? FileManager.default.removeItem(at: file)
                    previewFile = nil
                }
                preview = nil
                dismiss()
            }
        }
        .quickLookPreview($preview)
        .onChange(of: preview) { _, url in
            if url == nil, let file = previewFile {
                try? FileManager.default.removeItem(at: file)
                previewFile = nil
            }
        }
        .alert("Couldn’t open or update visit", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }
}

struct ServiceVisitDraft: Equatable {
    struct Row: Identifiable, Equatable {
        let id: UUID
        var name: String
        var price: String
        var status: ServiceItem.Status = .performed
    }
    var shop, notes, odometer, total, tax, cardSurcharge: String
    var shown: Bool
    var rows: [Row]
    var invoiceName: String?
    var invoiceData: Data?

    private static func format(_ value: Decimal?) -> String {
        value.map { NSDecimalNumber(decimal: $0).description(withLocale: Locale.current) } ?? ""
    }

    init(_ values: ServiceVisit.Values) {
        shop = values.shop
        notes = values.notes
        odometer = Self.format(values.odometerMiles)
        total = Self.format(values.invoiceTotal)
        tax = Self.format(values.tax)
        cardSurcharge = Self.format(values.cardSurcharge)
        shown = values.showOnCharts
        rows = values.items.map { Row(id: $0.id, name: $0.name, price: Self.format($0.price), status: $0.status) }
        invoiceName = values.invoiceName
        invoiceData = values.invoiceData
    }

    mutating func include(_ reading: ServiceSheetReader.Reading, pages: Data) {
        if shop.isEmpty { shop = reading.shop ?? "" }
        if total.isEmpty { total = Self.format(reading.total) }
        if cardSurcharge.isEmpty { cardSurcharge = Self.format(reading.cardSurcharge) }
        if tax.isEmpty { tax = Self.format(reading.tax) }
        if odometer.isEmpty { odometer = reading.miles ?? "" }
        var existing = rows
        for item in reading.items {
            let price = Self.format(item.price)
            if let index = existing.firstIndex(where: { $0.name == item.name && $0.price == price && $0.status == item.status }) {
                existing.remove(at: index)
            } else {
                rows.append(Row(id: UUID(), name: item.name, price: price, status: item.status))
            }
        }
        var lines = notes.components(separatedBy: "\n").filter { !$0.isEmpty }
        for note in reading.notes where !lines.contains(note) { lines.append(note) }
        notes = lines.joined(separator: "\n")
        invoiceName = "Service sheets.pdf"
        invoiceData = pages
    }

    func values() throws -> ServiceVisit.Values {
        func number(_ input: String, _ field: String) throws -> Decimal? {
            let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
            if value.isEmpty { return nil }
            guard value.range(of: #"^-?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)$"#, options: .regularExpression) != nil,
                  let result = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")) else {
                throw BackupProblem("Enter a valid number for \(field).")
            }
            return result
        }
        let values = try ServiceVisit.Values(shop: shop, notes: notes, odometerMiles: number(odometer, "odometer"),
            invoiceTotal: number(total, "invoice total"), tax: number(tax, "tax"),
            cardSurcharge: number(cardSurcharge, "card surcharge"), showOnCharts: shown,
            invoiceName: invoiceName, invoiceData: invoiceData, items: rows.map {
                try .init(id: $0.id, name: $0.name.trimmingCharacters(in: .whitespacesAndNewlines), price: number($0.price, "item price"), status: $0.status)
            })
        try values.validate()
        return values
    }
}

struct ServiceVisitFields: View {
    @Binding var draft: ServiceVisitDraft
    @Binding var error: String?
    @State private var importing = false

    var body: some View {
        Section("Visit details") {
            NavigationLink {
                ServiceShopPicker(selection: $draft.shop)
            } label: {
                LabeledContent("Shop", value: draft.shop.isEmpty ? "Choose shop" : draft.shop)
            }
            .accessibilityIdentifier("choose-service-shop")
            TextField("Odometer (mi)", text: $draft.odometer).keyboardType(.decimalPad)
            TextField("Visit notes", text: $draft.notes, axis: .vertical)
            Toggle("Show on charts", isOn: $draft.shown)
        }
        Section("Service items") {
            ForEach($draft.rows) { $row in
                VStack(alignment: .leading) {
                    TextField("Service description", text: $row.name)
                    TextField("Item price ($)", text: $row.price).keyboardType(.decimalPad)
                    Picker("Work status", selection: $row.status) {
                        ForEach(ServiceItem.Status.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.menu)
                }
            }.onDelete { draft.rows.remove(atOffsets: $0) }
            Button("Add service item", systemImage: "plus") {
                draft.rows.append(.init(id: UUID(), name: "", price: ""))
            }
        }
        Section("Invoice") {
            TextField("Tax ($)", text: $draft.tax).keyboardType(.decimalPad)
            TextField("Invoice total ($)", text: $draft.total).keyboardType(.decimalPad)
            LabeledContent("Card surcharge ($)") {
                TextField("Optional", text: $draft.cardSurcharge)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.decimalPad)
                    .accessibilityLabel("Card surcharge")
            }
            Button(draft.invoiceName ?? "Attach invoice", systemImage: "paperclip") { importing = true }
            if draft.invoiceName != nil {
                Button("Remove attachment", role: .destructive) { draft.invoiceName = nil; draft.invoiceData = nil }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .image]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url)
                draft.invoiceData = data
                draft.invoiceName = url.lastPathComponent
            } catch let failure as CocoaError where failure.code == .userCancelled { }
            catch { self.error = error.localizedDescription }
        }
    }
}
