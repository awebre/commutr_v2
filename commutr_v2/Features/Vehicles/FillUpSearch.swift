import AppIntents
import CoreSpotlight
import SwiftData
import SwiftUI

struct IndexedFillUp: Equatable {
    let id: UUID
    let vehicle: String
    let date: Date?
    let station: String?
    let address: String?
    let distance: Decimal?
    let distanceUnit: String
    let amount: Decimal?
    let volumeUnit: String
    let price: Decimal?
    let total: Decimal?
    let mpg: Decimal?

    init?(_ fill: FillUp) {
        guard let id = fill.backupID, let car = fill.vehicle else { return nil }
        self.id = id
        vehicle = car.getName().trimmingCharacters(in: .whitespaces)
        date = fill.date
        station = fill.linkedStation?.name
        address = fill.linkedStation?.address
        distance = fill.distance
        distanceUnit = fill.distanceUnit == .kilometers ? "km" : "mi"
        amount = fill.fuelAmount
        volumeUnit = fill.fuelUnit == .liters ? "L" : "US gal"
        price = fill.pricePerFuelAmount
        total = amount != nil && price != nil ? fill.total : nil
        mpg = distance != nil && (amount ?? 0) > 0 ? fill.fuelEconomy : nil
    }

    var title: String { "\(vehicle) fuel fill-up" }
    var summary: String {
        [title, date?.formatted(date: .long, time: .omitted), station, address,
         distance.map { "Trip distance \($0.formatted()) \(distanceUnit)" },
         amount.map { "Fuel purchased \($0.formatted()) \(volumeUnit)" },
         price.map { "Pump price \($0.formatted(.currency(code: "USD").precision(.fractionLength(2...3))))/\(volumeUnit)" },
         total.map { "Total paid \($0.formatted(.currency(code: "USD")))" },
         mpg.map { "Fuel economy \($0.formatted()) MPG" }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

@available(iOS 18.4, *)
struct FillUpRecordEntity: IndexedEntity, URLRepresentableEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Fuel fill-up")
    static let defaultQuery = FillUpRecordQuery()
    static var urlRepresentation: URLRepresentation { "dailycommutr://fill-up/\(.id)" }
    let id: UUID
    @Property(title: "Vehicle") var vehicle: String
    @Property(title: "Purchase date") var date: Date?
    @Property(title: "Gas station") var station: String?
    @Property(title: "Trip distance") var distance: Double?
    @Property(title: "Distance unit") var distanceUnit: String
    @Property(title: "Fuel purchased") var amount: Double?
    @Property(title: "Fuel unit") var volumeUnit: String
    @Property(title: "Pump price in USD per fuel unit") var price: Double?
    @Property(title: "Total paid in USD") var total: Double?
    @Property(title: "Fuel economy in MPG") var mpg: Double?
    @Property(title: "Fill-up details", indexingKey: \.textContent) var summary: String

    init(_ record: IndexedFillUp) {
        id = record.id
        vehicle = record.vehicle
        date = record.date
        station = record.station
        distance = record.distance.map { NSDecimalNumber(decimal: $0).doubleValue }
        distanceUnit = record.distanceUnit
        amount = record.amount.map { NSDecimalNumber(decimal: $0).doubleValue }
        volumeUnit = record.volumeUnit
        price = record.price.map { NSDecimalNumber(decimal: $0).doubleValue }
        total = record.total.map { NSDecimalNumber(decimal: $0).doubleValue }
        mpg = record.mpg.map { NSDecimalNumber(decimal: $0).doubleValue }
        summary = record.summary
    }

    var displayRepresentation: DisplayRepresentation {
        let subtitle = [date?.formatted(date: .abbreviated, time: .omitted), station].compactMap { $0 }.joined(separator: " · ")
        return DisplayRepresentation(title: "\(vehicle) fuel fill-up", subtitle: "\(subtitle)")
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = defaultAttributeSet
        attributes.title = "\(vehicle) fuel fill-up"
        attributes.contentDescription = summary
        attributes.textContent = summary
        attributes.contentCreationDate = date
        attributes.keywords = ["fuel", "gas", "gasoline", "fill-up"]
        attributes.contentURL = URL(string: "dailycommutr://fill-up/\(id.uuidString)")
        return attributes
    }
}

@available(iOS 18.4, *)
struct FillUpRecordQuery: EntityStringQuery {
    @MainActor static func records(in context: ModelContext) throws -> [IndexedFillUp] {
        try context.fetch(FetchDescriptor<FillUp>(sortBy: [SortDescriptor(\.date, order: .reverse)]))
            .compactMap(IndexedFillUp.init)
    }

    @MainActor func entities(for identifiers: [UUID]) async throws -> [FillUpRecordEntity] {
        let ids = Set(identifiers)
        return try Self.records(in: commutr_v2App.sharedModelContainer.mainContext)
            .filter { ids.contains($0.id) }.map(FillUpRecordEntity.init)
    }

    @MainActor func entities(matching string: String) async throws -> [FillUpRecordEntity] {
        let records = try Self.records(in: commutr_v2App.sharedModelContainer.mainContext)
        return Self.matching(string, in: records).map(FillUpRecordEntity.init)
    }

    static func matching(_ query: String, in records: [IndexedFillUp]) -> [IndexedFillUp] {
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return [] }
        // A spoken record description can name the date and vehicle in either order.
        // Keep each identifying phrase intact so “September 1” cannot match “September 13”.
        let separators = #"(?i)\b(?:show me|show|find|open|look up|daily commutr|fill[\s-]?ups?|the|my|for|on|in|from|at|please)\b"#
        func words(_ value: String) -> String {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        }
        let phrases = input.replacingOccurrences(of: separators, with: "|", options: .regularExpression)
            .split(separator: "|").map { words(String($0)) }.filter { !$0.isEmpty }
        return records.filter { record in
            let summary = record.summary
            if input.last?.isNumber != true, summary.localizedStandardContains(input) { return true }
            let searchable = " " + words(summary) + " "
            return !phrases.isEmpty && phrases.allSatisfy { searchable.contains(" " + $0 + " ") }
        }
    }
}

@available(iOS 27, *)
extension FillUpRecordQuery: IndexedEntityQuery {
    @MainActor func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        try await FillUpIndex.shared.refresh(in: commutr_v2App.sharedModelContainer, forceAll: true)
    }

    @MainActor func reindexEntities(for identifiers: [UUID], indexDescription: CSSearchableIndexDescription) async throws {
        try await FillUpIndex.shared.refresh(in: commutr_v2App.sharedModelContainer, requested: Set(identifiers))
    }
}

@available(iOS 18.4, *)
struct OpenFillUpRecordIntent: OpenIntent, URLRepresentableIntent {
    static let title: LocalizedStringResource = "Open recorded fill-up"
    @Parameter(title: "Fill-up") var target: FillUpRecordEntity
}

@available(iOS 18.4, *)
@MainActor final class FillUpIndex {
    static let shared = FillUpIndex(index: .default(), defaults: .standard)
    private static let key = "indexedFillUpRecordIDs"
    private let index: CSSearchableIndex
    private let defaults: UserDefaults
    private var indexed: [UUID: IndexedFillUp] = [:]
    private var tail: Task<Void, Error>?
    private var revision = 0

    init(index: CSSearchableIndex, defaults: UserDefaults) {
        self.index = index
        self.defaults = defaults
    }

    // Serialize Spotlight mutations. Fetch committed records when each job starts so
    // a slow system reindex cannot restore a record already deleted by the user.
    func refresh(in container: ModelContainer, forceAll: Bool = false, requested: Set<UUID> = []) async throws {
        let previous = tail
        revision += 1
        let current = revision
        let task = Task {
            _ = await previous?.result
            let records = try FillUpRecordQuery.records(in: ModelContext(container))
            let snapshot = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let ids = Set(snapshot.keys)
            let known = Set((defaults.stringArray(forKey: Self.key) ?? []).compactMap(UUID.init(uuidString:)))
            let removed = known.union(requested).subtracting(ids)
            let changed = snapshot.values.filter { forceAll || requested.contains($0.id) || indexed[$0.id] != $0 }
            guard !changed.isEmpty || !removed.isEmpty else { return }
            // Include attempted writes so retries after a crash can remove stale records.
            defaults.set(known.union(ids).map(\.uuidString), forKey: Self.key)
            do {
                if !removed.isEmpty { try await index.deleteAppEntities(identifiedBy: Array(removed), ofType: FillUpRecordEntity.self) }
                if !changed.isEmpty { try await index.indexAppEntities(changed.map(FillUpRecordEntity.init)) }
                defaults.set(ids.map(\.uuidString), forKey: Self.key)
                indexed = snapshot
            } catch {
                indexed.removeAll()
                throw error
            }
        }
        tail = task
        defer { if revision == current { tail = nil } }
        try await task.value
    }
}

@available(iOS 18.4, *)
struct FillUpIndexObserver: View {
    @Query(sort: \FillUp.backupID) private var fills: [FillUp]
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onChange(of: fills.compactMap(IndexedFillUp.init), initial: true) { _, _ in refresh() }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave, object: context)) { _ in refresh() }
            .onChange(of: phase) { _, new in if new == .active { refresh() } }
    }

    private func refresh() {
        Task {
            do { try await FillUpIndex.shared.refresh(in: context.container) }
            catch { NSLog("Fill-up indexing failed: %@", error.localizedDescription) }
        }
    }
}
