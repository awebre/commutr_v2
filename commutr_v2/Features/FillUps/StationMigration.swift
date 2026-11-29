import SwiftData
import Foundation

enum VehicleSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [Vehicle.self, FillUp.self] }

    @Model final class Vehicle {
        var make: String?
        var model: String?
        var year: String?
        var isPrimary: Bool?
        @Relationship(deleteRule: .cascade) var fillUps: [FillUp]?
        init() {}
    }
    @Model final class FillUp {
        var date: Date?
        var distance: Decimal?
        var distanceUnit: DistanceUnit?
        var fuelAmount: Decimal?
        var fuelUnit: FuelUnit?
        var pricePerFuelAmount: Decimal?
        var priceUnit: PriceUnit?
        var notes: String?

        @Relationship(inverse: \Vehicle.fillUps)
        var vehicle: Vehicle?
        init() {}
    }
}

enum VehicleSchemaV2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)
    static var models: [any PersistentModel.Type] { [Vehicle.self, FillUp.self] }

    @Model final class Vehicle {
        var make: String?
        var model: String?
        var year: String?
        var isPrimary: Bool?
        var archivedAt: Date?
        @Relationship(deleteRule: .cascade) var fillUps: [FillUp]?
        init() {}
    }
    @Model final class FillUp {
        var date: Date?
        var distance: Decimal?
        var distanceUnit: DistanceUnit?
        var fuelAmount: Decimal?
        var fuelUnit: FuelUnit?
        var pricePerFuelAmount: Decimal?
        var priceUnit: PriceUnit?
        var notes: String?

        @Relationship(inverse: \Vehicle.fillUps)
        var vehicle: Vehicle?
        init() {}
    }
}

enum VehicleSchemaV3: VersionedSchema {
    static let versionIdentifier = Schema.Version(3, 0, 0)
    static var models: [any PersistentModel.Type] { [Vehicle.self, FillUp.self] }

    @Model final class Vehicle {
        var make: String?
        var model: String?
        var year: String?
        var isPrimary: Bool?
        var archivedAt: Date?
        @Relationship(deleteRule: .cascade) var fillUps: [FillUp]?
        init() {}
    }
    @Model final class FillUp {
        var date: Date?
        var distance: Decimal?
        var distanceUnit: DistanceUnit?
        var fuelAmount: Decimal?
        var fuelUnit: FuelUnit?
        var pricePerFuelAmount: Decimal?
        var priceUnit: PriceUnit?
        var notes: String?
        var station: GasStation?

        @Relationship(inverse: \Vehicle.fillUps)
        var vehicle: Vehicle?
        init() {}
    }
}

enum VehicleSchemaV4: VersionedSchema {
    static let versionIdentifier = Schema.Version(4, 0, 0)
    static var models: [any PersistentModel.Type] { [Vehicle.self, FillUp.self, Station.self] }

    @Model final class Vehicle {
        var make: String?
        var model: String?
        var year: String?
        var isPrimary: Bool?
        var archivedAt: Date?
        @Relationship(deleteRule: .cascade) var fillUps: [FillUp]?
        init() {}
    }
    @Model final class FillUp {
        var date: Date?
        var distance: Decimal?
        var distanceUnit: DistanceUnit?
        var fuelAmount: Decimal?
        var fuelUnit: FuelUnit?
        var pricePerFuelAmount: Decimal?
        var priceUnit: PriceUnit?
        var notes: String?
        var station: GasStation?

        @Relationship(inverse: \Vehicle.fillUps)
        var vehicle: Vehicle?
        var linkedStation: Station?
        init() {}
    }
    @Model final class Station {
        var placeID: String = ""
        var name: String = ""
        var address: String = ""
        @Relationship(deleteRule: .nullify, inverse: \FillUp.linkedStation)
        var fillUps: [FillUp]?

        init(_ value: GasStation) {
            placeID = value.id
            name = value.name
            address = value.address
        }
    }
}

enum VehicleSchemaV5: VersionedSchema {
    static let versionIdentifier = Schema.Version(5, 0, 0)
    static var models: [any PersistentModel.Type] { [Vehicle.self, FillUp.self, Station.self] }

    @Model final class Vehicle {
        var make: String?
        var model: String?
        var year: String?
        var isPrimary: Bool?
        var archivedAt: Date?
        @Relationship(deleteRule: .cascade) var fillUps: [FillUp]?
        init() {}
    }
    @Model final class FillUp {
        var date: Date?
        var distance: Decimal?
        var distanceUnit: DistanceUnit?
        var fuelAmount: Decimal?
        var fuelUnit: FuelUnit?
        var pricePerFuelAmount: Decimal?
        var priceUnit: PriceUnit?
        var notes: String?

        @Relationship(inverse: \Vehicle.fillUps)
        var vehicle: Vehicle?
        var linkedStation: Station?
        init() {}
    }
    @Model final class Station {
        var placeID: String = ""
        var name: String = ""
        var address: String = ""
        @Relationship(deleteRule: .nullify, inverse: \FillUp.linkedStation)
        var fillUps: [FillUp]?

        init(_ value: GasStation) {
            placeID = value.id
            name = value.name
            address = value.address
        }
    }
}

enum VehicleSchemaV6: VersionedSchema {
    static let versionIdentifier = Schema.Version(6, 0, 0)
    static var models: [any PersistentModel.Type] { [Vehicle.self, FillUp.self, Station.self] }

    @Model final class Vehicle {
        var backupID: UUID?
        var make: String?
        var model: String?
        var year: String?
        var isPrimary: Bool?
        var archivedAt: Date?
        @Relationship(deleteRule: .cascade) var fillUps: [FillUp]?
        init() {}
    }
    @Model final class FillUp {
        var backupID: UUID?
        var date: Date?
        var distance: Decimal?
        var distanceUnit: DistanceUnit?
        var fuelAmount: Decimal?
        var fuelUnit: FuelUnit?
        var pricePerFuelAmount: Decimal?
        var priceUnit: PriceUnit?
        var notes: String?

        @Relationship(inverse: \Vehicle.fillUps)
        var vehicle: Vehicle?
        var linkedStation: Station?
        init() {}
    }
    @Model final class Station {
        var placeID: String = ""
        var name: String = ""
        var address: String = ""
        @Relationship(deleteRule: .nullify, inverse: \FillUp.linkedStation)
        var fillUps: [FillUp]?

        init(_ value: GasStation) {
            placeID = value.id
            name = value.name
            address = value.address
        }
    }
}

enum VehicleSchemaV7: VersionedSchema {
    static let versionIdentifier = Schema.Version(7, 0, 0)
    static var models: [any PersistentModel.Type] { [Vehicle.self, FillUp.self, Station.self] }

    @Model final class Vehicle {
        var backupID: UUID?
        var make: String?
        var model: String?
        var year: String?
        var isPrimary: Bool?
        var archivedAt: Date?
        @Relationship(deleteRule: .cascade) var fillUps: [FillUp]?
        init() {}
    }
    @Model final class FillUp {
        var backupID: UUID?
        var date: Date?
        var distance: Decimal?
        var distanceUnit: DistanceUnit?
        var fuelAmount: Decimal?
        var fuelUnit: FuelUnit?
        var pricePerFuelAmount: Decimal?
        var priceUnit: PriceUnit?
        var notes: String?
        var markerLabel: String?

        @Relationship(inverse: \Vehicle.fillUps)
        var vehicle: Vehicle?
        var linkedStation: Station?
        init() {}
    }
    @Model final class Station {
        var placeID: String = ""
        var name: String = ""
        var address: String = ""
        @Relationship(deleteRule: .nullify, inverse: \FillUp.linkedStation)
        var fillUps: [FillUp]?

        init(_ value: GasStation) {
            placeID = value.id
            name = value.name
            address = value.address
        }
    }
}

enum VehicleSchemaV8: VersionedSchema {
    static let versionIdentifier = Schema.Version(8, 0, 0)
    static var models: [any PersistentModel.Type] { [Vehicle.self, FillUp.self, Station.self, VehicleEvent.self] }

    @Model final class Vehicle {
        var backupID: UUID?
        var make: String?
        var model: String?
        var year: String?
        var isPrimary: Bool?
        var archivedAt: Date?
        @Relationship(deleteRule: .cascade, inverse: \VehicleEvent.vehicle) var events: [VehicleEvent]?
        @Relationship(deleteRule: .cascade) var fillUps: [FillUp]?
        init() {}
    }
    @Model final class FillUp {
        var backupID: UUID?
        var date: Date?
        var distance: Decimal?
        var distanceUnit: DistanceUnit?
        var fuelAmount: Decimal?
        var fuelUnit: FuelUnit?
        var pricePerFuelAmount: Decimal?
        var priceUnit: PriceUnit?
        var notes: String?
        var markerLabel: String?

        @Relationship(inverse: \Vehicle.fillUps)
        var vehicle: Vehicle?
        var linkedStation: Station?
        init() {}
    }
    @Model final class Station {
        var placeID: String = ""
        var name: String = ""
        var address: String = ""
        @Relationship(deleteRule: .nullify, inverse: \FillUp.linkedStation)
        var fillUps: [FillUp]?

        init(_ value: GasStation) {
            placeID = value.id
            name = value.name
            address = value.address
        }
    }
    @Model final class VehicleEvent {
        var eventID: UUID = UUID()
        var day: Int = 0
        var label: String = ""
        var vehicle: Vehicle?
        init() {}
    }

}

enum VehicleSchemaV9: VersionedSchema {
    static let versionIdentifier = Schema.Version(9, 0, 0)
    static var models: [any PersistentModel.Type] { [Vehicle.self, FillUp.self, Station.self, VehicleEvent.self] }

    @Model final class Vehicle {
        var backupID: UUID?
        var make: String?
        var model: String?
        var year: String?
        var isPrimary: Bool?
        var archivedAt: Date?
        @Relationship(deleteRule: .cascade, inverse: \VehicleEvent.vehicle) var events: [VehicleEvent]?
        @Relationship(deleteRule: .cascade) var fillUps: [FillUp]?
        init() {}
    }
    @Model final class FillUp {
        var backupID: UUID?
        var date: Date?
        var distance: Decimal?
        var distanceUnit: DistanceUnit?
        var fuelAmount: Decimal?
        var fuelUnit: FuelUnit?
        var pricePerFuelAmount: Decimal?
        var priceUnit: PriceUnit?
        var notes: String?
        var markerLabel: String?

        @Relationship(inverse: \Vehicle.fillUps)
        var vehicle: Vehicle?
        var linkedStation: Station?
        init() {}
    }
    @Model final class Station {
        var placeID: String = ""
        var name: String = ""
        var address: String = ""
        @Relationship(deleteRule: .nullify, inverse: \FillUp.linkedStation)
        var fillUps: [FillUp]?

        init(_ value: GasStation) {
            placeID = value.id
            name = value.name
            address = value.address
        }
    }
    @Model final class VehicleEvent {
        var iconName: String?
        var eventID: UUID = UUID()
        var day: Int = 0
        var label: String = ""
        var vehicle: Vehicle?
        init() {}
    }

}

enum VehicleSchemaV10: VersionedSchema {
    static let versionIdentifier = Schema.Version(10, 0, 0)
    static var models: [any PersistentModel.Type] { [Vehicle.self, FillUp.self, Station.self, VehicleEvent.self, ServiceVisit.self, ServiceItem.self] }

    @Model final class Vehicle {
        var backupID: UUID?
        var make: String?
        var model: String?
        var year: String?
        var isPrimary: Bool?
        var archivedAt: Date?
        @Relationship(deleteRule: .cascade, inverse: \VehicleEvent.vehicle) var events: [VehicleEvent]?
        @Relationship(deleteRule: .cascade) var fillUps: [FillUp]?
        init() {}
    }
    @Model final class FillUp {
        var backupID: UUID?
        var date: Date?
        var distance: Decimal?
        var distanceUnit: DistanceUnit?
        var fuelAmount: Decimal?
        var fuelUnit: FuelUnit?
        var pricePerFuelAmount: Decimal?
        var priceUnit: PriceUnit?
        var notes: String?
        var markerLabel: String?

        @Relationship(inverse: \Vehicle.fillUps)
        var vehicle: Vehicle?
        var linkedStation: Station?
        init() {}
    }
    @Model final class Station {
        var placeID: String = ""
        var name: String = ""
        var address: String = ""
        @Relationship(deleteRule: .nullify, inverse: \FillUp.linkedStation)
        var fillUps: [FillUp]?

        init(_ value: GasStation) {
            placeID = value.id
            name = value.name
            address = value.address
        }
    }
    @Model final class VehicleEvent {
        @Relationship(deleteRule: .cascade, inverse: \ServiceVisit.event)
        var serviceVisit: ServiceVisit?
        var iconName: String?
        var eventID: UUID = UUID()
        var day: Int = 0
        var label: String = ""
        var vehicle: Vehicle?
        init() {}
    }

    @Model final class ServiceVisit {
        var event: VehicleEvent?
        var shop = ""
        var notes = ""
        var odometerMiles: Decimal?
        var invoiceTotal: Decimal?
        var tax: Decimal?
        var showOnCharts = false
        var invoiceName: String?
        @Attribute(.externalStorage) var invoiceData: Data?
        @Relationship(deleteRule: .cascade, inverse: \ServiceItem.visit) var items: [ServiceItem]?
        init() {}
    }

    @Model final class ServiceItem {
        var itemID: UUID = UUID()
        var position = 0
        var name = ""
        var price: Decimal?
        var visit: ServiceVisit?
        init() {}
    }
}

// The invoice-import builds added disposition while still writing version 10.0.0.
// Keep both model layouts so Core Data can identify existing stores by checksum.
enum VehicleSchemaV10WithDisposition: VersionedSchema {
    static let versionIdentifier = Schema.Version(10, 1, 0)
    static var models: [any PersistentModel.Type] { [Vehicle.self, FillUp.self, Station.self, VehicleEvent.self, ServiceVisit.self, ServiceItem.self] }

    @Model final class Vehicle {
        var backupID: UUID?
        var make: String?
        var model: String?
        var year: String?
        var isPrimary: Bool?
        var archivedAt: Date?
        @Relationship(deleteRule: .cascade, inverse: \VehicleEvent.vehicle) var events: [VehicleEvent]?
        @Relationship(deleteRule: .cascade) var fillUps: [FillUp]?
        init() {}
    }
    @Model final class FillUp {
        var backupID: UUID?
        var date: Date?
        var distance: Decimal?
        var distanceUnit: DistanceUnit?
        var fuelAmount: Decimal?
        var fuelUnit: FuelUnit?
        var pricePerFuelAmount: Decimal?
        var priceUnit: PriceUnit?
        var notes: String?
        var markerLabel: String?

        @Relationship(inverse: \Vehicle.fillUps)
        var vehicle: Vehicle?
        var linkedStation: Station?
        init() {}
    }
    @Model final class Station {
        var placeID: String = ""
        var name: String = ""
        var address: String = ""
        @Relationship(deleteRule: .nullify, inverse: \FillUp.linkedStation)
        var fillUps: [FillUp]?

        init(_ value: GasStation) {
            placeID = value.id
            name = value.name
            address = value.address
        }
    }
    @Model final class VehicleEvent {
        @Relationship(deleteRule: .cascade, inverse: \ServiceVisit.event)
        var serviceVisit: ServiceVisit?
        var iconName: String?
        var eventID: UUID = UUID()
        var day: Int = 0
        var label: String = ""
        var vehicle: Vehicle?
        init() {}
    }

    @Model final class ServiceVisit {
        var event: VehicleEvent?
        var shop = ""
        var notes = ""
        var odometerMiles: Decimal?
        var invoiceTotal: Decimal?
        var tax: Decimal?
        var showOnCharts = false
        var invoiceName: String?
        @Attribute(.externalStorage) var invoiceData: Data?
        @Relationship(deleteRule: .cascade, inverse: \ServiceItem.visit) var items: [ServiceItem]?
        init() {}
    }

    @Model final class ServiceItem {
        var itemID: UUID = UUID()
        var position = 0
        var name = ""
        var price: Decimal?
        var disposition = "Performed"
        var visit: ServiceVisit?
        init() {}
    }
}

enum CurrentVehicleSchema: VersionedSchema {
    static let versionIdentifier = Schema.Version(11, 0, 0)
    static var models: [any PersistentModel.Type] { [Vehicle.self, FillUp.self, Station.self, VehicleEvent.self, ServiceVisit.self, ServiceItem.self] }
}

enum StationMigration: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [VehicleSchemaV1.self, VehicleSchemaV2.self, VehicleSchemaV3.self, VehicleSchemaV4.self, VehicleSchemaV5.self, VehicleSchemaV6.self, VehicleSchemaV7.self, VehicleSchemaV8.self, VehicleSchemaV9.self, VehicleSchemaV10.self, VehicleSchemaV10WithDisposition.self, CurrentVehicleSchema.self]
    }

    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: VehicleSchemaV1.self, toVersion: VehicleSchemaV2.self),
            .lightweight(fromVersion: VehicleSchemaV2.self, toVersion: VehicleSchemaV3.self),
            .custom(fromVersion: VehicleSchemaV3.self, toVersion: VehicleSchemaV4.self, willMigrate: nil) { context in
                var stations = [String: VehicleSchemaV4.Station]()
                for entry in try context.fetch(FetchDescriptor<VehicleSchemaV4.FillUp>()) {
                    guard let value = entry.station else { continue }
                    let station = stations[value.id] ?? VehicleSchemaV4.Station(value)
                    if stations[value.id] == nil {
                        context.insert(station)
                        stations[value.id] = station
                    }
                    entry.linkedStation = station
                }
                try context.save()
            },
            .lightweight(fromVersion: VehicleSchemaV4.self, toVersion: VehicleSchemaV5.self),
            .lightweight(fromVersion: VehicleSchemaV5.self, toVersion: VehicleSchemaV6.self),
            .lightweight(fromVersion: VehicleSchemaV6.self, toVersion: VehicleSchemaV7.self),
            .lightweight(fromVersion: VehicleSchemaV7.self, toVersion: VehicleSchemaV8.self),
            .lightweight(fromVersion: VehicleSchemaV8.self, toVersion: VehicleSchemaV9.self),
            .lightweight(fromVersion: VehicleSchemaV9.self, toVersion: VehicleSchemaV10.self),
            .lightweight(fromVersion: VehicleSchemaV10.self, toVersion: VehicleSchemaV10WithDisposition.self),
            .lightweight(fromVersion: VehicleSchemaV10WithDisposition.self, toVersion: CurrentVehicleSchema.self)
        ]
    }
}
