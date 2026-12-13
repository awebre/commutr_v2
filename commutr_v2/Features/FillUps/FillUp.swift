//
//  FillUps.swift
//  commutr_v2
//
//  Created by Austin Webre on 11/18/23.
//

import Foundation
import SwiftData

struct GasStation: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let address: String
}

@Model final class Station {
    var placeID: String = ""
    var name: String = ""
    var address: String = ""
    @Relationship(deleteRule: .nullify, inverse: \FillUp.linkedStation)
    var fillUps: [FillUp]?

    var value: GasStation { GasStation(id: placeID, name: name, address: address) }

    static func resolve(_ value: GasStation?, in context: ModelContext) throws -> (station: Station?, inserted: Bool) {
        guard let value else { return (nil, false) }
        let key = value.id
        var descriptor = FetchDescriptor<Station>(predicate: #Predicate { $0.placeID == key })
        descriptor.fetchLimit = 1
        if let existing = try context.fetch(descriptor).first { return (existing, false) }
        let station = Station(value)
        context.insert(station)
        return (station, true)
    }

    init(_ value: GasStation) {
        placeID = value.id
        name = value.name
        address = value.address
    }
}

@Model
final class FillUp {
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
    var linkedStation: Station?
    
    @Relationship(inverse: \Vehicle.fillUps)
    var vehicle: Vehicle?

    // SwiftData replaces a new model's persistent ID on its first save.
    var viewID: ObjectIdentifier { ObjectIdentifier(self) }
    
    init(
        date: Date?,
        distance: Decimal?,
        distanceUnit: DistanceUnit?,
        fuelAmount: Decimal?,
        fuelUnit: FuelUnit?,
        pricePerFuelAmount: Decimal?,
        priceUnit: PriceUnit?,
        notes: String?
    ){
        self.backupID = UUID()
        self.date = date
        self.distance = distance
        self.distanceUnit = distanceUnit
        self.fuelAmount = fuelAmount
        self.fuelUnit = fuelUnit
        self.pricePerFuelAmount = pricePerFuelAmount
        self.priceUnit = priceUnit
        self.notes = notes
    }
    
    var miles: Decimal? {
        distance.map { distanceUnit == .kilometers ? $0 / MathUtils.kilometersPerMile : $0 }
    }

    var gallons: Decimal? {
        fuelAmount.map { fuelUnit == .liters ? $0 / MathUtils.litersPerGallon : $0 }
    }

    var pricePerGallon: Decimal? {
        pricePerFuelAmount.map { fuelUnit == .liters ? $0 * MathUtils.litersPerGallon : $0 }
    }

    var total: Decimal {
        return MathUtils.totalCost(fuelAmount: self.fuelAmount, pricePerFuelAmount: self.pricePerFuelAmount)
    }

    var fuelEconomy: Decimal {
        return MathUtils.fuelEconomy(fuelAmount: gallons, distance: miles)
    }
}

extension FillUp {
    struct Values: Equatable, Codable {
        var date: Date?
        var distance: Decimal?
        var distanceUnit: DistanceUnit?
        var fuelAmount: Decimal?
        var fuelUnit: FuelUnit?
        var pricePerFuelAmount: Decimal?
        var priceUnit: PriceUnit?
        var notes: String?
        var markerLabel: String?
        var station: GasStation?

        func makeFillUp(for vehicle: Vehicle, in context: ModelContext) throws -> FillUp {
            let resolved = try Station.resolve(station, in: context)
            return insertFillUp(for: vehicle, linkedStation: resolved.station, in: context)
        }

        func saveNewFillUp(for vehicle: Vehicle, in context: ModelContext,
                           save: (ModelContext) throws -> Void = { try $0.save() }) throws {
            let resolved = try Station.resolve(station, in: context)
            let entry = insertFillUp(for: vehicle, linkedStation: resolved.station, in: context)
            do {
                try save(context)
            } catch {
                context.delete(entry)
                if resolved.inserted, let newStation = resolved.station {
                    context.delete(newStation)
                }
                throw error
            }
        }

        private func insertFillUp(for vehicle: Vehicle, linkedStation: Station?, in context: ModelContext) -> FillUp {
            let fillUp = FillUp(
                date: date,
                distance: distance,
                distanceUnit: distanceUnit,
                fuelAmount: fuelAmount,
                fuelUnit: fuelUnit,
                pricePerFuelAmount: pricePerFuelAmount,
                priceUnit: priceUnit,
                notes: notes
            )
            fillUp.markerLabel = markerLabel
            context.insert(fillUp)
            fillUp.linkedStation = linkedStation
            fillUp.vehicle = vehicle
            return fillUp
        }
    }

    var values: Values {
        get {
            Values(
                date: date,
                distance: distance,
                distanceUnit: distanceUnit,
                fuelAmount: fuelAmount,
                fuelUnit: fuelUnit,
                pricePerFuelAmount: pricePerFuelAmount,
                priceUnit: priceUnit,
                notes: notes,
                markerLabel: markerLabel,
                station: linkedStation?.value
            )
        }
    }

    func apply(_ newValue: Values, in context: ModelContext) throws {
        let resolved = try Station.resolve(newValue.station, in: context)
        date = newValue.date
        distance = newValue.distance
        distanceUnit = newValue.distanceUnit
        fuelAmount = newValue.fuelAmount
        fuelUnit = newValue.fuelUnit
        pricePerFuelAmount = newValue.pricePerFuelAmount
        priceUnit = newValue.priceUnit
        linkedStation = resolved.station
        markerLabel = newValue.markerLabel
        notes = newValue.notes
    }
}

extension FillUp.Values {
    var miles: Decimal? { distance.map { distanceUnit == .kilometers ? $0 / MathUtils.kilometersPerMile : $0 } }
    var gallons: Decimal? { fuelAmount.map { fuelUnit == .liters ? $0 / MathUtils.litersPerGallon : $0 } }
}

enum DistanceUnit : Codable {
    case miles
    case kilometers
}

enum FuelUnit : Codable {
    case gallons
    case liters
}

enum PriceUnit : Codable {
    case dollars
}

// Drafts stay local to this device and outside the saved fill-up history.
struct FillUpDraft: Codable {
    let vehicleID: Vehicle.ID
    let values: FillUp.Values
    let updated: Date

    static let key = "fillUpDrafts.v1"

    static func load(from defaults: UserDefaults = .standard) throws -> [Self] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return try JSONDecoder().decode([Self].self, from: data)
    }

    static func decode(from data: Data) -> [Self] {
        (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }

    static var stored: [Self] {
        (try? load(from: .standard)) ?? []
    }

    static func write(_ values: FillUp.Values?, for vehicleID: Vehicle.ID) {
        var drafts = stored.filter { $0.vehicleID != vehicleID }
        if let values {
            drafts.insert(Self(vehicleID: vehicleID, values: values, updated: .now), at: 0)
        }
        if let data = try? JSONEncoder().encode(drafts) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
