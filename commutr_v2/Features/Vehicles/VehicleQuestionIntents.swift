import AppIntents
import CoreSpotlight
import SwiftData
import SwiftUI

struct QuestionVehicleEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Vehicle")
    static let defaultQuery = QuestionVehicleQuery()
    let id: UUID
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init?(_ vehicle: Vehicle) {
        guard let key = vehicle.backupID else { return nil }
        id = key
        name = vehicle.getName().trimmingCharacters(in: .whitespaces)
    }
}

struct QuestionVehicleQuery: EntityStringQuery {
    @MainActor static func vehicles() throws -> [Vehicle] {
        try commutr_v2App.sharedModelContainer.mainContext.fetch(FetchDescriptor<Vehicle>(sortBy: [SortDescriptor(\.make), SortDescriptor(\.model)]))
    }

    @MainActor static func current(in cars: [Vehicle]) -> Vehicle? {
        let active = cars.filter { $0.archivedAt == nil }
        let saved = UserDefaults.standard.data(forKey: "currentVehicleID").flatMap { try? JSONDecoder().decode(Vehicle.ID.self, from: $0) }
        return active.first { $0.id == saved } ?? active.first { $0.isPrimary == true } ?? active.first
    }

    @MainActor func entities(for identifiers: [UUID]) async throws -> [QuestionVehicleEntity] {
        try Self.vehicles().compactMap(QuestionVehicleEntity.init).filter { identifiers.contains($0.id) }
    }

    @MainActor func suggestedEntities() async throws -> [QuestionVehicleEntity] {
        try Self.vehicles().filter { $0.archivedAt == nil }.compactMap(QuestionVehicleEntity.init)
    }

    func entities(matching string: String) async throws -> [QuestionVehicleEntity] {
        try await suggestedEntities().filter { $0.name.localizedStandardContains(string) }
    }
}

struct AskVehicleIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask about a vehicle"
    static let description = IntentDescription("Look up service work, fill-ups, and spending in Daily Commutr.")
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(title: "Vehicle") var vehicle: QuestionVehicleEntity?
    @Parameter(title: "Question", requestValueDialog: "What would you like to know about this vehicle?") var question: String

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let cars = try QuestionVehicleQuery.vehicles()
        let selected: Vehicle?
        if let vehicle {
            guard let car = cars.first(where: { $0.backupID == vehicle.id }) else {
                throw $vehicle.needsValueError("Choose a saved vehicle.")
            }
            selected = car
        } else {
            selected = QuestionVehicleQuery.current(in: cars)
        }
        let result = try await VehicleQuestions.ask(question, garage: cars, selection: selected.map { [$0] } ?? [])
        let reply = [result.scopeLabel, result.text].filter { !$0.isEmpty }.joined(separator: ". ")
        return .result(value: reply, dialog: "\(reply)")
    }
}

enum FuelSpendingMonth: String, AppEnum {
    case january, february, march, april, may, june, july, august, september, october, november, december

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Month")
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .january: "January", .february: "February", .march: "March", .april: "April",
        .may: "May", .june: "June", .july: "July", .august: "August",
        .september: "September", .october: "October", .november: "November", .december: "December"
    ]
}

struct MonthlyFuelSpendingIntent: AppIntent {
    static let title: LocalizedStringResource = "Look up monthly fuel spending"
    static let description = IntentDescription("Total the selected vehicle’s recorded fuel purchases for a month this year.")
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(title: "Month", requestValueDialog: "Which month?") var month: FuelSpendingMonth

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let cars = try QuestionVehicleQuery.vehicles()
        let reply: String
        if let car = QuestionVehicleQuery.current(in: cars) {
            let answer = VehicleQuestions.monthlyFuelSpending(month.rawValue, about: car)
            reply = car.getName().trimmingCharacters(in: .whitespaces) + ". " + answer.text
        } else {
            reply = "Choose a saved vehicle first."
        }
        return .result(value: reply, dialog: "\(reply)")
    }
}

struct VehicleQuestionShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskVehicleIntent(), phrases: ["Ask \(.applicationName)", "Ask about my car in \(.applicationName)"],
                    shortTitle: "Ask about a vehicle", systemImageName: "car")
        AppShortcut(intent: MonthlyFuelSpendingIntent(), phrases: [
            "Using \(.applicationName), how much did gas cost me in \(\.$month)",
            "How much did I spend on gas in \(\.$month) in \(.applicationName)",
            "Monthly fuel spending in \(.applicationName)"
        ], shortTitle: "Monthly fuel spending", systemImageName: "fuelpump")
    }
}

@available(iOS 18.4, *)
struct ServiceRecordEntity: IndexedEntity, URLRepresentableEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Service visit")
    static let defaultQuery = ServiceRecordQuery()
    static var urlRepresentation: URLRepresentation { "dailycommutr://service/\(.id)" }
    let id: UUID
    @Property(title: "Vehicle") var vehicle: String
    @Property(title: "Service record", indexingKey: \.textContent) var summary: String
    let title: String
    let date: Date?

    init(fact: ServiceFact) {
        id = fact.id
        title = fact.title
        date = VehicleEvent.date(for: fact.day)
        vehicle = fact.vehicle
        summary = ([fact.heading] + fact.items.map(\.description) + [fact.visitTotal]).joined(separator: "\n")
    }
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(vehicle) · \(date?.formatted(date: .abbreviated, time: .omitted) ?? "")")
    }
    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = defaultAttributeSet
        attributes.title = "\(vehicle) · \(title)"
        attributes.contentDescription = summary
        attributes.textContent = summary
        attributes.contentCreationDate = date
        attributes.contentURL = URL(string: "dailycommutr://service/\(id.uuidString)")
        return attributes
    }
}

@available(iOS 18.4, *)
struct ServiceRecordQuery: EntityStringQuery {
    @MainActor static func records() throws -> [ServiceRecordEntity] {
        try commutr_v2App.sharedModelContainer.mainContext.fetch(FetchDescriptor<VehicleEvent>())
            .compactMap(ServiceFact.init).map(ServiceRecordEntity.init)
    }
    @MainActor func entities(for identifiers: [UUID]) async throws -> [ServiceRecordEntity] {
        try Self.records().filter { identifiers.contains($0.id) }
    }
    @MainActor func entities(matching string: String) async throws -> [ServiceRecordEntity] {
        try Self.records().filter { [$0.vehicle, $0.title, $0.summary].contains { $0.localizedStandardContains(string) } }
    }
}

@available(iOS 27.0, *)
extension ServiceRecordQuery: IndexedEntityQuery {
    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        try await CSSearchableIndex.default().indexAppEntities(Self.records())
    }
    func reindexEntities(for identifiers: [UUID], indexDescription: CSSearchableIndexDescription) async throws {
        let records = try await entities(for: identifiers)
        let index = CSSearchableIndex.default()
        try await index.indexAppEntities(records)
        try await index.deleteAppEntities(identifiedBy: identifiers.filter { id in !records.contains { $0.id == id } }, ofType: ServiceRecordEntity.self)
    }
}

@available(iOS 18.4, *)
struct OpenServiceRecordIntent: OpenIntent, URLRepresentableIntent {
    static let title: LocalizedStringResource = "Open service visit"
    @Parameter(title: "Service visit") var target: ServiceRecordEntity
}

@available(iOS 18.4, *)
@MainActor
private final class ServiceIndexWriter {
    static let shared = ServiceIndexWriter()
    private var pending: [ServiceFact]?
    private var running = false
    private let key = "indexedServiceRecordIDs"

    func update(_ facts: [ServiceFact]) async {
        pending = facts
        guard !running else { return }
        running = true
        defer { running = false }
        let index = CSSearchableIndex.default()
        while let snapshot = pending {
            pending = nil
            let ids = Set(snapshot.map { $0.id.uuidString })
            let old = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
            do {
                // Remember in-flight additions so interrupted writes can be reconciled on launch.
                UserDefaults.standard.set(Array(old.union(ids)), forKey: key)
                let removed = old.subtracting(ids).compactMap(UUID.init(uuidString:))
                if !removed.isEmpty { try await index.deleteAppEntities(identifiedBy: removed, ofType: ServiceRecordEntity.self) }
                if !snapshot.isEmpty { try await index.indexAppEntities(snapshot.map(ServiceRecordEntity.init)) }
                UserDefaults.standard.set(Array(ids), forKey: key)
            } catch { NSLog("Service indexing failed: %@", error.localizedDescription) }
        }
    }
}

@available(iOS 18.4, *)
struct ServiceIndexObserver: View {
    @Query(sort: \VehicleEvent.eventID) private var events: [VehicleEvent]
    @Environment(\.scenePhase) private var phase
    var body: some View {
        let facts = events.compactMap(ServiceFact.init)
        Color.clear.frame(width: 0, height: 0)
            .onChange(of: facts, initial: true) { _, value in
                Task { await ServiceIndexWriter.shared.update(value) }
            }
            .onChange(of: phase) { _, value in
                if value == .active { Task { await ServiceIndexWriter.shared.update(facts) } }
            }
    }
}
