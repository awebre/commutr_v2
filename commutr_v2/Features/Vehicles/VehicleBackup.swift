import Foundation
import SwiftData

struct BackupProblem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct VehicleBackup: Codable {
    let format: String
    private(set) var version: Int
    let created: Date
    let vehicles: [Car]
    private(set) var fillUps: [Tank]
    private var events: [Event]?
    var markers: [Event] { events ?? [] }
    let drafts: [Draft]

    struct Car: Codable, Equatable, Identifiable {
        let id: UUID
        let year, make, model: String?
        let isPrimary: Bool?
        let archivedAt: Date?

        var name: String {
            let text = [year, make, model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            return text.isEmpty ? "Unnamed vehicle" : text
        }
    }

    struct Tank: Codable, Equatable, Identifiable {
        let id, vehicle: UUID
        let values: FillUp.Values
    }

    struct Event: Codable, Equatable, Identifiable {
        let id, vehicle: UUID
        let day: Int
        let label: String
        var iconName: String?
        var service: ServiceVisit.Values?

        func serviceForRestore(version: Int, current: ServiceVisit.Values?) -> ServiceVisit.Values? {
            if version < 3 { return current }
            var details = service
            if version == 3 { details?.cardSurcharge = current?.cardSurcharge }
            return details
        }
    }

    func convertingLegacyMarkers() throws -> Self {
        try validate()
        guard version == 1 else { return self }
        var copy = self
        copy.version = 2
        var migrated: [Event] = []
        copy.fillUps = fillUps.map { tank in
            var values = tank.values
            if let label = values.markerLabel, let date = values.date {
                migrated.append(Event(id: tank.id, vehicle: tank.vehicle, day: VehicleEvent.day(for: date), label: label))
                values.markerLabel = nil
            }
            return Tank(id: tank.id, vehicle: tank.vehicle, values: values)
        }
        copy.events = migrated
        return copy
    }

    struct Draft: Codable, Equatable {
        let vehicle: UUID
        let updated: Date
        let values: FillUp.Values
    }

    fileprivate var vehiclesByID: [UUID: Car] { Dictionary(uniqueKeysWithValues: vehicles.map { ($0.id, $0) }) }
    fileprivate var tanksByID: [UUID: Tank] { Dictionary(uniqueKeysWithValues: fillUps.map { ($0.id, $0) }) }
    fileprivate var draftsByVehicle: [UUID: Draft] { Dictionary(uniqueKeysWithValues: drafts.map { ($0.vehicle, $0) }) }

    func validate() throws {
        guard format == "Daily Commutr", (1...4).contains(version), version == 1 || events != nil else {
            throw BackupProblem("This backup format is unsupported.")
        }
        for event in markers { try event.service?.validate() }
        let owners = Set(vehicles.map(\.id))
        guard owners.count == vehicles.count, Set(fillUps.map(\.id)).count == fillUps.count,
              Set(markers.map(\.id)).count == markers.count,
              markers.allSatisfy({ owners.contains($0.vehicle) && VehicleEvent.date(for: $0.day) != nil }),
              Set(drafts.map(\.vehicle)).count == drafts.count,
              fillUps.allSatisfy({ owners.contains($0.vehicle) }),
              drafts.allSatisfy({ owners.contains($0.vehicle) }) else {
            throw BackupProblem("The backup contains duplicate identifiers or a missing vehicle.")
        }
    }

    static func assignMissingIDs(in context: ModelContext) throws {
        let vehicles = try context.fetch(FetchDescriptor<Vehicle>(predicate: #Predicate { $0.backupID == nil }))
        let tanks = try context.fetch(FetchDescriptor<FillUp>(predicate: #Predicate { $0.backupID == nil }))
        for vehicle in vehicles { vehicle.backupID = UUID() }
        for tank in tanks { tank.backupID = UUID() }
        try VehicleEvent.migrateLegacyMarkers(in: context)
    }

    init(context: ModelContext, defaults: UserDefaults = .standard) throws {
        try Self.assignMissingIDs(in: context)
        let cars = try context.fetch(FetchDescriptor<Vehicle>())
        let entries = try context.fetch(FetchDescriptor<FillUp>())
        format = "Daily Commutr"
        version = 3
        events = try context.fetch(FetchDescriptor<VehicleEvent>()).map { event in
            guard let owner = event.vehicle?.backupID else { throw BackupProblem("A marker is missing its vehicle. Try again after sync.") }
            return Event(id: event.eventID, vehicle: owner, day: event.day, label: event.label, iconName: event.iconName, service: event.serviceVisit?.values)
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        if events?.contains(where: { $0.service != nil }) == true { version = 4 }
        created = .now
        vehicles = try cars.map { car in
            guard let id = car.backupID else { throw BackupProblem("Missing vehicle identifier.") }
            return Car(id: id, year: car.year, make: car.make, model: car.model,
                       isPrimary: car.isPrimary, archivedAt: car.archivedAt)
        }.sorted { $0.name == $1.name ? $0.id.uuidString < $1.id.uuidString : $0.name < $1.name }
        fillUps = try entries.map { tank in
            guard let id = tank.backupID, let owner = tank.vehicle?.backupID else {
                throw BackupProblem("A fill-up is missing its vehicle or identifier. Try again after sync.")
            }
            return Tank(id: id, vehicle: owner, values: tank.values)
        }.sorted { ($0.values.date ?? .distantPast) > ($1.values.date ?? .distantPast) }
        drafts = try FillUpDraft.load(from: defaults).compactMap { draft in
            // Decoded persistent IDs can compare equal yet hash differently on iOS 26.
            cars.first { $0.id == draft.vehicleID }?.backupID.map {
                Draft(vehicle: $0, updated: draft.updated, values: draft.values)
            }
        }
        try validate()
    }
}

extension FillUpDraft {
    static func load(from defaults: UserDefaults) throws -> [Self] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return try JSONDecoder().decode([Self].self, from: data)
    }
}

struct RestorePreview {
    enum Key: Hashable { case car(UUID), tank(UUID), draft(UUID), marker(UUID) }
    enum Status: String { case missing = "Missing", identical = "Identical", conflict = "Different", possible = "Possible match" }
    struct Row: Identifiable, Equatable {
        let id: Key
        let vehicle: UUID
        let title: String
        let status: Status
        let incoming: String
        let current: String?
    }

    let backup: VehicleBackup
    let local: VehicleBackup
    let rows: [Row]
    let existingVehicles: Set<UUID>

    init(backup: VehicleBackup, local: VehicleBackup) throws {
        let backup = try backup.convertingLegacyMarkers()
        try local.validate()
        self.backup = backup
        self.local = local
        let cars = local.vehiclesByID
        let tanks = local.tanksByID
        let drafts = local.draftsByVehicle
        existingVehicles = Set(cars.keys)
        let incomingCars = Set(backup.vehicles.map(\.id))
        let incomingTanks = Set(backup.fillUps.map(\.id))
        var result: [Row] = []
        let primary = local.vehicles.first { $0.isPrimary == true && $0.archivedAt == nil }
        for car in backup.vehicles {
            let existing = cars[car.id]
            let candidate = existing == nil ? local.vehicles.first {
                !incomingCars.contains($0.id) && $0.name.localizedCaseInsensitiveCompare(car.name) == .orderedSame
            } : nil
            let changesPrimary = car.isPrimary == true && primary != nil && primary?.id != car.id
            let current = (existing ?? candidate).map(Self.detail)
            let details = [current, changesPrimary ? primary.map { "Primary vehicle: " + $0.name } : nil]
                .compactMap { $0 }.joined(separator: " · ")
            let status = Self.status(existing, car, candidate: candidate != nil)
            result.append(Row(id: .car(car.id), vehicle: car.id, title: car.name,
                              status: changesPrimary && status == .missing ? .conflict : status,
                              incoming: Self.detail(car), current: details.isEmpty ? nil : details))
        }
        for tank in backup.fillUps {
            let existing = tanks[tank.id]
            let candidate = existing == nil ? local.fillUps.first { other in
                guard !incomingTanks.contains(other.id), other.vehicle == tank.vehicle else { return false }
                if let date = other.values.date, let incoming = tank.values.date {
                    return Calendar.current.isDate(date, inSameDayAs: incoming)
                }
                return other.values == tank.values
            } : nil
            let current = existing ?? candidate
            var incoming = tank.values
            // Station links use place identity. A renamed listing is still the same station.
            if let existing, existing.values.station?.id == incoming.station?.id {
                incoming.station = existing.values.station
            }
            let comparable = VehicleBackup.Tank(id: tank.id, vehicle: tank.vehicle, values: incoming)
            result.append(Row(id: .tank(tank.id), vehicle: tank.vehicle,
                              title: tank.values.date?.formatted(date: .abbreviated, time: .omitted) ?? "Undated fill-up",
                              status: Self.status(existing, comparable, candidate: candidate != nil),
                              incoming: Self.detail(tank.values), current: current.map { other in
                                  let owner = other.vehicle != tank.vehicle ? cars[other.vehicle]?.name : nil
                                  return [owner, Self.detail(other.values)].compactMap { $0 }.joined(separator: " · ")
                              }))
        }
        let markers = Dictionary(uniqueKeysWithValues: local.markers.map { ($0.id, $0) })
        for var event in backup.markers {
            let existing = markers[event.id]
            event.service = event.serviceForRestore(version: backup.version, current: existing?.service)
            func detail(_ item: VehicleBackup.Event) -> String {
                [VehicleEvent.date(for: item.day)?.formatted(date: .abbreviated, time: .omitted), item.label, item.iconName.map { MarkerIcon(stored: $0).title }, item.service?.shop, item.service?.invoiceTotal?.formatted(.currency(code: "USD")), item.service?.cardSurcharge.map { "Card surcharge " + $0.formatted(.currency(code: "USD")) }, item.service.map { "\($0.items.count) items" }]
                    .compactMap { $0 }.joined(separator: " · ")
            }
            result.append(Row(id: .marker(event.id), vehicle: event.vehicle, title: event.service == nil && existing?.service == nil ? "Chart marker" : "Service visit",
                              status: Self.status(existing, event, candidate: false),
                              incoming: detail(event), current: existing.map(detail)))
        }
        for draft in backup.drafts {
            let existing = drafts[draft.vehicle]
            result.append(Row(id: .draft(draft.vehicle), vehicle: draft.vehicle, title: "Fill-up draft",
                              status: Self.status(existing, draft, candidate: false),
                              incoming: Self.detail(draft.values), current: existing.map { Self.detail($0.values) }))
        }
        rows = result
    }

    private static func status<T: Equatable>(_ existing: T?, _ incoming: T, candidate: Bool) -> Status {
        if let existing { return existing == incoming ? .identical : .conflict }
        return candidate ? .possible : .missing
    }

    private static func detail(_ car: VehicleBackup.Car) -> String {
        [car.name, car.isPrimary == true ? "Primary" : nil,
         car.archivedAt.map { "Archived " + $0.formatted(date: .abbreviated, time: .omitted) }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private static func detail(_ values: FillUp.Values) -> String {
        [values.date?.formatted(date: .abbreviated, time: .omitted),
         values.distance.map { $0.formatted() + (values.distanceUnit == .kilometers ? " km" : " mi") },
         values.fuelAmount.map { $0.formatted() + (values.fuelUnit == .liters ? " L" : " gal") },
         values.pricePerFuelAmount.map { "$" + $0.formatted() + (values.fuelUnit == .liters ? "/L" : "/gal") },
         values.station?.name, values.station?.address, values.notes,
         values.markerLabel.map { "Marker: " + $0 }].compactMap { $0 }.joined(separator: " · ")
    }

    func canSelect(_ row: Row, selection: Set<Key>) -> Bool {
        row.status != .identical && (row.id == .car(row.vehicle) || existingVehicles.contains(row.vehicle) || selection.contains(.car(row.vehicle)))
    }

    var defaultSelection: Set<Key> {
        let missing = rows.filter { $0.status == .missing }
        let parents = Set(missing.filter { $0.id == .car($0.vehicle) }.map(\.id))
        return Set(missing.filter { canSelect($0, selection: parents) }.map(\.id))
    }

    @MainActor
    func restore(selection: Set<Key>, container: ModelContainer, defaults: UserDefaults = .standard) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let now = try VehicleBackup(context: context, defaults: defaults)
        // Compare complete records, including fields omitted from formatted summaries.
        guard local.vehiclesByID == now.vehiclesByID, local.tanksByID == now.tanksByID,
              local.markers == now.markers, local.draftsByVehicle == now.draftsByVehicle else {
            throw BackupProblem("Local data changed. Reopen the backup to review the latest values.")
        }
        let chosen = Set(rows.filter { selection.contains($0.id) && canSelect($0, selection: selection) }.map(\.id))
        var cars = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<Vehicle>()).compactMap { row in row.backupID.map { ($0, row) } })
        let tanks = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<FillUp>()).compactMap { row in row.backupID.map { ($0, row) } })
        for item in backup.vehicles where chosen.contains(.car(item.id)) {
            let car = cars[item.id] ?? Vehicle(make: nil, model: nil, year: nil, isPrimary: nil)
            if cars[item.id] == nil { context.insert(car) }
            car.backupID = item.id
            car.make = item.make
            car.model = item.model
            car.year = item.year
            if item.isPrimary == true {
                for other in cars.values where other !== car && other.isPrimary == true { other.isPrimary = false }
            }
            car.isPrimary = item.isPrimary
            car.archivedAt = item.archivedAt
            cars[item.id] = car
        }
        for item in backup.fillUps where chosen.contains(.tank(item.id)) {
            guard let vehicle = cars[item.vehicle] else { throw BackupProblem("Select the vehicle first.") }
            if let tank = tanks[item.id] {
                try tank.apply(item.values, in: context)
                tank.vehicle = vehicle
            } else {
                let tank = try item.values.makeFillUp(for: vehicle, in: context)
                tank.backupID = item.id
                context.insert(tank)
            }
        }
        let events = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<VehicleEvent>()).map { ($0.eventID, $0) })
        for item in backup.markers where chosen.contains(.marker(item.id)) {
            guard let vehicle = cars[item.vehicle], let date = VehicleEvent.date(for: item.day) else {
                throw BackupProblem("Missing marker date or vehicle.")
            }
            let target: VehicleEvent
            if let event = events[item.id] {
                target = event
                event.iconName = item.iconName
                event.day = item.day
                event.label = item.label
                event.vehicle = vehicle
            } else {
                target = VehicleEvent(vehicle: vehicle, date: date, label: item.label, id: item.id, iconName: item.iconName)
                context.insert(target)
            }
            if backup.version >= 3 {
                let details = item.serviceForRestore(version: backup.version, current: target.serviceVisit?.values)
                try target.applyService(details, in: context)
            }
        }
        try context.save()
        // Save the models first: new vehicles receive their permanent local IDs on save.
        let selectedDrafts = backup.drafts.filter { chosen.contains(.draft($0.vehicle)) }
        if !selectedDrafts.isEmpty {
            var drafts = try FillUpDraft.load(from: defaults)
            for draft in selectedDrafts {
                guard let vehicle = cars[draft.vehicle] else { throw BackupProblem("Missing draft vehicle.") }
                drafts.removeAll { $0.vehicleID == vehicle.id }
                drafts.append(FillUpDraft(vehicleID: vehicle.id, values: draft.values, updated: draft.updated))
            }
            drafts.sort { $0.updated > $1.updated }
            defaults.set(try JSONEncoder().encode(drafts), forKey: FillUpDraft.key)
        }
    }
}
