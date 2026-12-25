//
//  commutr_v2Tests.swift
//  commutr_v2Tests
//
//  Created by Austin Webre on 11/14/23.
//

import AppIntents
import CoreSpotlight
import FoundationModels
import PDFKit
import SwiftData
import XCTest
@testable import Daily_Commutr

final class PumpDisplayReaderTests: XCTestCase {
    func testRecoversPumpSaleWhenSecondReadConfirmsTheDigits() throws {
        // Observations from the Conoco pump photo used to verify the scanner.
        let sale = line("2864", x: 0.42, y: 0.70, width: 0.12, height: 0.05)
        let volume = line("7163", x: 0.44, y: 0.68, width: 0.09, height: 0.03)
        let original = [
            line("This Sale", x: 0.43, y: 0.74, width: 0.04, height: 0.02),
            sale, volume,
            line("Gallons", x: 0.43, y: 0.67, width: 0.04, height: 0.01)
        ]
        let supporting = [sale, PumpDisplayReader.Line(text: "7.163", bounds: volume.bounds)]

        let reading = try XCTUnwrap(PumpDisplayReader.interpret(original: original, supporting: supporting))
        XCTAssertEqual(reading.gallons, Decimal(string: "7.163"))
        XCTAssertEqual(reading.sale, Decimal(string: "28.64"))
        XCTAssertEqual(reading.pricePerGallon, Decimal(string: "3.998"))
        XCTAssertTrue(reading.isPriceEstimated)
    }

    func testLeavesPriceEmptyWhenTheTotalIsUncertain() throws {
        let gallons = line("19.186", x: 0.22, y: 0.28, width: 0.55, height: 0.15)
        let original = [
            line("This Sale", x: 0.27, y: 0.69, width: 0.28, height: 0.04),
            line("10 167", x: 0.16, y: 0.42, width: 0.75, height: 0.23),
            gallons,
            line("Gallons", x: 0.32, y: 0.16, width: 0.25, height: 0.05)
        ]

        let reading = try XCTUnwrap(PumpDisplayReader.interpret(original: original, supporting: [gallons]))
        XCTAssertEqual(reading.gallons, Decimal(string: "19.186"))
        XCTAssertNil(reading.pricePerGallon)
    }

    func testRejectsUnconfirmedVolumeEvenWhenVisionReadsItAsANumber() {
        // Glare caused Vision to read 16.849 as 15.849 in the original photo.
        let gallons = line("15.849", x: 0.09, y: 0.39, width: 0.62, height: 0.12)
        let original = [
            gallons,
            line("Gallons", x: 0.12, y: 0.27, width: 0.27, height: 0.05)
        ]
        let supporting = [PumpDisplayReader.Line(text: "15849", bounds: gallons.bounds)]

        XCTAssertNil(PumpDisplayReader.interpret(original: original, supporting: supporting))
        let conflictingRead = PumpDisplayReader.Line(text: "16.849", bounds: gallons.bounds)
        XCTAssertNil(PumpDisplayReader.interpret(original: original, supporting: [conflictingRead, conflictingRead]))
    }

    func testCroppedVolumeRequiresAgreementAcrossSeparateRenderings() {
        let correct = PumpDisplayReader.Line(text: "16.849", bounds: .zero)
        let misread = PumpDisplayReader.Line(text: "15.849", bounds: .zero)

        XCTAssertNil(PumpDisplayReader.agreedAmount(in: [[correct, correct], [correct]],
                                                    decimalPlaces: 3, minimumVotes: 3))
        XCTAssertNil(PumpDisplayReader.agreedAmount(in: [[correct], [correct], [correct], [misread], [misread]],
                                                    decimalPlaces: 3, minimumVotes: 3))
        XCTAssertEqual(PumpDisplayReader.agreedAmount(in: [[correct], [correct], [correct], [misread]],
                                                      decimalPlaces: 3, minimumVotes: 3), Decimal(string: "16.849"))
    }

    func testSplitFinalGallonDigitNeedsAgreementOnTheCompleteValue() {
        let split = PumpDisplayReader.Line(text: "22.15 1", bounds: .zero)
        let slash = PumpDisplayReader.Line(text: "22.15 /", bounds: .zero)
        XCTAssertEqual(PumpDisplayReader.agreedAmount(in: [[split], [split], [split], [slash]],
                                                      decimalPlaces: 3, minimumVotes: 3), Decimal(string: "22.151"))
        XCTAssertNil(PumpDisplayReader.agreedAmount(in: [[slash], [slash], [slash]],
                                                    decimalPlaces: 3, minimumVotes: 3))
    }

    func testCroppedSaleRestoresCentsWithFullImageOrExplicitDecimalEvidence() {
        let digits = PumpDisplayReader.Line(text: "10 167", bounds: .zero)
        let exact = PumpDisplayReader.Line(text: "101.67", bounds: .zero)
        let truncated = PumpDisplayReader.Line(text: "167", bounds: .zero)

        XCTAssertNil(PumpDisplayReader.agreedSale(in: [[digits], [digits], [digits]], original: truncated))
        XCTAssertEqual(PumpDisplayReader.agreedSale(in: [[digits], [digits]], original: digits),
                       Decimal(string: "101.67"))
        XCTAssertEqual(PumpDisplayReader.agreedSale(in: [[exact], [digits], [digits]], original: truncated),
                       Decimal(string: "101.67"))
    }

    func testStandaloneDollarAndGallonsLabelsEstimatePricePerGallon() throws {
        let sale = line("46.98", x: 0.42, y: 0.62, width: 0.24, height: 0.08)
        let volume = line("16.433", x: 0.42, y: 0.42, width: 0.24, height: 0.08)
        let original = [
            line("$", x: 0.25, y: 0.63, width: 0.04, height: 0.05),
            sale,
            line("Gallons", x: 0.20, y: 0.43, width: 0.14, height: 0.05),
            volume
        ]

        let reading = try XCTUnwrap(PumpDisplayReader.interpret(original: original, supporting: [sale, volume]))
        XCTAssertEqual(reading.gallons, Decimal(string: "16.433"))
        XCTAssertEqual(reading.sale, Decimal(string: "46.98"))
        XCTAssertEqual(reading.pricePerGallon, Decimal(string: "2.859"))
        XCTAssertTrue(reading.isPriceEstimated)
    }

    func testEstimatedPricePerGallonRoundsToThreeDecimalsAndRejectsInvalidInputs() {
        XCTAssertEqual(
            PumpDisplayReading.estimatedPricePerGallon(sale: Decimal(string: "46.98")!, gallons: Decimal(string: "16.433")!),
            Decimal(string: "2.859")
        )
        XCTAssertNil(PumpDisplayReading.estimatedPricePerGallon(sale: 0, gallons: 10))
        XCTAssertNil(PumpDisplayReading.estimatedPricePerGallon(sale: 35, gallons: 0))
        XCTAssertNil(PumpDisplayReading.estimatedPricePerGallon(sale: -10, gallons: 5))
    }

    private func line(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> PumpDisplayReader.Line {
        PumpDisplayReader.Line(text: text, bounds: CGRect(x: x, y: y, width: width, height: height))
    }
}

final class VehicleArchiveTests: XCTestCase {
    @MainActor
    func testArchiveRestoreAndDeleteOnlyAffectTheChosenVehicle() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: Vehicle.self, FillUp.self, configurations: config)
        let context = container.mainContext
        let chosen = Vehicle(make: "Honda", model: "Insight", year: "2019", isPrimary: true)
        let other = Vehicle(make: "Honda", model: "Insight", year: "2019", isPrimary: false)
        for (vehicle, miles) in [(chosen, 300), (other, 450)] {
            context.insert(vehicle)
            let entry = FillUp(date: .now, distance: Decimal(miles), distanceUnit: .miles,
                               fuelAmount: 10, fuelUnit: .gallons, pricePerFuelAmount: 3,
                               priceUnit: .dollars, notes: nil)
            entry.vehicle = vehicle
            context.insert(entry)
        }
        try context.save()
        let otherID = other.id
        try chosen.apply(.permanentlyDelete, in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Vehicle>()), 2)
        try chosen.apply(.archive, in: context)
        XCTAssertNotNil(chosen.archivedAt)
        XCTAssertNil(other.archivedAt)
        try chosen.apply(.restore, in: context)
        XCTAssertNil(chosen.archivedAt)
        XCTAssertEqual(chosen.fillUps?.first?.distance, 300)
        XCTAssertEqual(other.fillUps?.first?.distance, 450)
        try chosen.apply(.archive, in: context)
        try chosen.apply(.permanentlyDelete, in: context)
        let check = ModelContext(container)
        XCTAssertEqual(try check.fetch(FetchDescriptor<Vehicle>()).map(\.id), [otherID])
        let entries = try check.fetch(FetchDescriptor<FillUp>())
        XCTAssertEqual(entries.map(\.distance), [450])
        XCTAssertEqual(entries.first?.vehicle?.id, otherID)
    }
}

final class FillUpDistanceTests: XCTestCase {
    func testMetricDraftAndSavedFillUpUseMilesForUSStatistics() {
        let fillUp = FillUp(date: nil, distance: 160.9344, distanceUnit: .kilometers,
                            fuelAmount: 18.92705892, fuelUnit: .liters,
                            pricePerFuelAmount: nil, priceUnit: nil, notes: nil)
        XCTAssertEqual(fillUp.values.miles, 100)
        XCTAssertEqual(fillUp.values.gallons, 5)
        XCTAssertEqual(fillUp.fuelEconomy, 20)
        XCTAssertEqual(fillUp.distance, 160.9344)
    }

    func testLegacyDraftDefaultsToMilesAndUSGallons() {
        let draft = FillUp.Values(distance: 200, fuelAmount: 10)
        XCTAssertEqual(draft.miles, 200)
        XCTAssertEqual(draft.gallons, 10)
    }
}

final class FillUpSaveTests: XCTestCase {
    @MainActor
    func testFailedSaveOnlyDiscardsRecordsCreatedForThatFillUp() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let db = try ModelContainer(for: Vehicle.self, FillUp.self, configurations: config)
        let context = db.mainContext
        context.autosaveEnabled = false
        let car = Vehicle(make: "Honda", model: "Insight", year: "2019", isPrimary: true)
        context.insert(car)
        let savedStation = GasStation(id: "saved", name: "Saved", address: "")
        context.insert(Station(savedStation))
        try context.save()

        let pendingStation = GasStation(id: "pending", name: "Pending", address: "")
        context.insert(Station(pendingStation))
        car.model = "Updated"
        let newStation = GasStation(id: "new", name: "New", address: "")
        for station in [savedStation, pendingStation, newStation] {
            let values = FillUp.Values(distance: 300, station: station)
            XCTAssertThrowsError(try values.saveNewFillUp(for: car, in: context) { _ in
                throw CocoaError(.fileWriteOutOfSpace)
            })
        }

        try context.save()
        let reader = ModelContext(db)
        XCTAssertEqual(try reader.fetchCount(FetchDescriptor<FillUp>()), 0)
        XCTAssertEqual(Set(try reader.fetch(FetchDescriptor<Station>()).map(\.placeID)), ["saved", "pending"])
        XCTAssertEqual(try reader.fetch(FetchDescriptor<Vehicle>()).first?.model, "Updated")

        try FillUp.Values(distance: 300, station: newStation).saveNewFillUp(for: car, in: context)
        let retried = ModelContext(db)
        let entries = try retried.fetch(FetchDescriptor<FillUp>())
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.linkedStation?.placeID, "new")
        XCTAssertEqual(try retried.fetchCount(FetchDescriptor<Station>()), 3)
    }
}

final class StationTotalsTests: XCTestCase {
    func testStationIdentityBrandGroupingAndVolumeWeightedPrice() throws {
        func fill(_ id: String?, _ name: String, _ amount: Decimal, _ unit: FuelUnit, _ price: Decimal?) -> FillUp {
            let entry = FillUp(date: .now, distance: nil, distanceUnit: nil, fuelAmount: amount,
                               fuelUnit: unit, pricePerFuelAmount: price, priceUnit: .dollars, notes: nil)
            if let id { entry.linkedStation = Station(GasStation(id: id, name: name, address: id)) }
            return entry
        }
        let entries = [fill("a", "Shell", 2, .gallons, 3),
                       fill("b", "SHELL #2", 3.785411784, .liters, 1),
                       fill("a", "Shell", 4, .gallons, nil),
                       fill("c", "Shelley Market", 1, .gallons, 5),
                       fill(nil, "", 5, .gallons, 10)]
        let stations = StationTotals.group(entries, byBrand: false)
        XCTAssertEqual(stations.count, 3)
        XCTAssertEqual(stations.first?.visits, 2)
        let brands = StationTotals.group(entries, byBrand: true)
        let shell = try XCTUnwrap(brands.first)
        XCTAssertEqual(shell.name, "Shell")
        XCTAssertEqual(shell.visits, 3)
        XCTAssertEqual(NSDecimalNumber(decimal: shell.spend).doubleValue, 9.785411784, accuracy: 0.000001)
        let price = try XCTUnwrap(shell.averagePrice)
        XCTAssertEqual(NSDecimalNumber(decimal: price).doubleValue, 3.261803928, accuracy: 0.000001)
        XCTAssertEqual(brands.last?.name, "Unidentified brand")
    }
}

final class LiveScanTriggerTests: XCTestCase {
    func testJitterAndUnrelatedDetectionsKeepTheOriginalCaptureTimer() {
        var lock = DisplayScanLock()
        let digits = CGRect(x: 70, y: 60, width: 80, height: 30)
        let elsewhere = digits.offsetBy(dx: 120, dy: 110)
        lock.update(boxes: [digits], now: 0)
        lock.update(boxes: [elsewhere, digits.offsetBy(dx: 3, dy: 2)], now: 0.4)
        XCTAssertEqual(lock.anchor, digits)
        lock.update(boxes: [], now: 0.7)
        XCTAssertFalse(lock.visible)
        lock.update(boxes: [digits], now: 0.8)
        XCTAssertTrue(lock.visible)
        XCTAssertEqual(lock.anchor, digits)
        lock.update(boxes: [elsewhere], now: 1)
        XCTAssertEqual(lock.anchor, elsewhere)
    }
}

final class StationMigrationTests: XCTestCase {
    @MainActor
    func testUpgradePreservesLegacyVehicleAndFillUp() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("default.store")

        try autoreleasepool {
            let schema = Schema(VehicleSchemaV1.models)
            let configuration = ModelConfiguration(schema: schema, url: store, cloudKitDatabase: .none)
            let container = try ModelContainer(for: schema, configurations: [configuration])
            let vehicle = VehicleSchemaV1.Vehicle()
            vehicle.model = "Insight"
            let entry = VehicleSchemaV1.FillUp()
            entry.distance = 545
            entry.distanceUnit = .miles
            entry.fuelAmount = 9
            entry.notes = "Before upgrade"
            entry.vehicle = vehicle
            container.mainContext.insert(vehicle)
            container.mainContext.insert(entry)
            try container.mainContext.save()
        }

        let schema = Schema(versionedSchema: CurrentVehicleSchema.self)
        let configuration = ModelConfiguration(schema: schema, url: store, cloudKitDatabase: .none)
        let upgraded = try ModelContainer(for: schema, migrationPlan: StationMigration.self, configurations: [configuration])
        let vehicles = try upgraded.mainContext.fetch(FetchDescriptor<Vehicle>())
        let entries = try upgraded.mainContext.fetch(FetchDescriptor<FillUp>())
        XCTAssertEqual(vehicles.count, 1)
        XCTAssertEqual(entries.count, 1)
        let vehicle = try XCTUnwrap(vehicles.first)
        let entry = try XCTUnwrap(entries.first)
        XCTAssertEqual(vehicle.model, "Insight")
        XCTAssertNil(vehicle.archivedAt)
        XCTAssertEqual(entry.vehicle?.persistentModelID, vehicle.persistentModelID)
        XCTAssertEqual(vehicle.fillUps?.first?.persistentModelID, entry.persistentModelID)
        XCTAssertEqual(entry.distance, 545)
        XCTAssertEqual(entry.distanceUnit, .miles)
        XCTAssertEqual(entry.fuelAmount, 9)
        XCTAssertEqual(entry.notes, "Before upgrade")
        XCTAssertNil(entry.linkedStation)
    }
}

final class SeasonalComparisonTests: XCTestCase {
    func testMonthlyMetricsUseOnlyRelevantReadingsAndNormalizeUnits() throws {
        let calendar = Calendar(identifier: .gregorian)
        let date = calendar.date(from: DateComponents(year: 2025, month: 8, day: 4))
        func fill(_ distance: Decimal?, _ amount: Decimal?, _ price: Decimal?) -> FillUp {
            FillUp(date: date, distance: distance, distanceUnit: .miles, fuelAmount: amount,
                   fuelUnit: .gallons, pricePerFuelAmount: price, priceUnit: nil, notes: nil)
        }
        let metricFill = fill(16.09344, 3.785411784, 1)
        metricFill.distanceUnit = .kilometers
        metricFill.fuelUnit = .liters
        let entries = [metricFill, fill(90, 3, 3), fill(50, nil, nil), fill(nil, 2, 4), fill(nil, nil, 5)]
        let spending = 3.785411784 + 9 + 8
        let expected: [(VehicleChartsView.Metric, Int, Double)] = [
            (.range, 3, 50), (.tank, 3, spending / 3), (.price, 3, spending / 6),
            (.cost, 2, 12.785411784), (.economy, 2, 25)
        ]
        for (metric, count, value) in expected {
            let history = SeasonalComparison(entries, metric: metric, calendar: calendar)
            let total = try XCTUnwrap(history.totals[.init(year: 2025, number: 8)])
            XCTAssertEqual(total.count, count, metric.rawValue)
            XCTAssertEqual(total.value, value, accuracy: 0.00001, metric.rawValue)
        }
    }

    func testWeightsByFuelAndLeavesMissingMonthsAsGaps() throws {
        let calendar = Calendar(identifier: .gregorian)
        func fill(_ year: Int, _ month: Int, _ miles: Decimal, _ gallons: Decimal) -> FillUp {
            FillUp(date: calendar.date(from: DateComponents(year: year, month: month, day: 2)),
                   distance: miles, distanceUnit: .miles, fuelAmount: gallons, fuelUnit: .gallons,
                   pricePerFuelAmount: nil, priceUnit: nil, notes: nil)
        }
        let metric = fill(2025, 1, 16.09344, 3.785411784)
        metric.distanceUnit = .kilometers
        metric.fuelUnit = .liters
        let history = SeasonalComparison([metric, fill(2025, 1, 200, 5), fill(2025, 3, 225, 5),
                                   fill(2025, 4, 200, 5), fill(2025, 2, 50, 0),
                                   fill(2025, 2, 0, 5), fill(2024, 1, 150, 5)], metric: .economy, calendar: calendar)
        XCTAssertEqual(history.years, [2025, 2024])
        let january = try XCTUnwrap(history.totals[.init(year: 2025, number: 1)])
        XCTAssertEqual(january.count, 2)
        XCTAssertEqual(january.value, 35, accuracy: 0.00001)
        XCTAssertEqual(history.points(for: 2025).map(\.month), [1, 3, 4])
        XCTAssertEqual(history.points(for: 2025).map(\.segment), [1, 3, 3])
        XCTAssertEqual(history.points(for: 2024).first?.value, 30)
    }
}

@MainActor
final class BackupRestoreTests: XCTestCase {
    func testBuild11UpgradeAndRestore() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("test.store")
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let date = Date(timeIntervalSinceReferenceDate: 1_234_567)
        try autoreleasepool {
            let schema = Schema(versionedSchema: VehicleSchemaV5.self)
            let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            let db = try ModelContainer(for: schema, configurations: [config])
            let car = VehicleSchemaV5.Vehicle()
            car.model = "Insight"
            let station = VehicleSchemaV5.Station(GasStation(id: "test:station", name: "Test station", address: "123 Main"))
            db.mainContext.insert(car)
            db.mainContext.insert(station)
            for _ in 0..<2 {
                let entry = VehicleSchemaV5.FillUp()
                entry.distance = 545
                entry.distanceUnit = .miles
                entry.date = date
                entry.notes = "Same receipt details"
                entry.linkedStation = station
                entry.vehicle = car
                db.mainContext.insert(entry)
            }
            let archived = VehicleSchemaV5.Vehicle()
            archived.model = "Accord"
            archived.archivedAt = date
            db.mainContext.insert(archived)
            try db.mainContext.save()
            let values = FillUp.Values(date: nil, distance: 121, distanceUnit: .miles, fuelAmount: nil,
                                       fuelUnit: nil, pricePerFuelAmount: nil, priceUnit: nil)
            let draft = FillUpDraft(vehicleID: car.id, values: values, updated: date)
            defaults.set(try JSONEncoder().encode([draft]), forKey: FillUpDraft.key)
        }
        let schema = Schema(versionedSchema: CurrentVehicleSchema.self)
        let db = try ModelContainer(for: schema, migrationPlan: StationMigration.self, configurations: [
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        ])
        let source = db.mainContext
        try VehicleBackup.assignMissingIDs(in: source)
        let car = try XCTUnwrap(source.fetch(FetchDescriptor<Vehicle>()).first { $0.model == "Insight" })
        let tanks = try source.fetch(FetchDescriptor<FillUp>())
        XCTAssertEqual(tanks.count, 2)
        XCTAssertNotEqual(tanks[0].backupID, tanks[1].backupID)
        let original = try VehicleBackup(context: source, defaults: defaults)
        let backup = try JSONDecoder().decode(VehicleBackup.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(backup.fillUps.count, 2)
        XCTAssertEqual(backup.vehicles.filter { $0.archivedAt != nil }.count, 1)
        XCTAssertEqual(backup.drafts.first?.vehicle, car.backupID)
        func local() throws -> VehicleBackup { try VehicleBackup(context: ModelContext(db), defaults: defaults) }
        let editedID = try XCTUnwrap(tanks[0].backupID)
        let removedID = try XCTUnwrap(tanks[1].backupID)
        tanks[0].distance = 554
        source.delete(tanks[1])
        try source.save()
        let preview = try RestorePreview(backup: backup, local: local())
        XCTAssertEqual(preview.defaultSelection, [.tank(removedID)])
        XCTAssertEqual(preview.rows.first { $0.id == .tank(editedID) }?.status, .conflict)
        try preview.restore(selection: preview.defaultSelection, container: db, defaults: defaults)
        let after = try local()
        XCTAssertEqual(after.fillUps.count, 2)
        XCTAssertEqual(after.fillUps.first { $0.id == editedID }?.values.distance, 554)
        XCTAssertTrue(after.fillUps.allSatisfy { $0.vehicle == car.backupID && $0.values.station?.id == "test:station" })
        let again = try RestorePreview(backup: backup, local: after)
        XCTAssertTrue(again.defaultSelection.isEmpty)
        try again.restore(selection: [.tank(editedID)], container: db, defaults: defaults)
        XCTAssertTrue(try RestorePreview(backup: backup, local: local()).rows.allSatisfy { $0.status == .identical })

        let empty = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let freshSuite = UUID().uuidString
        let freshDefaults = try XCTUnwrap(UserDefaults(suiteName: freshSuite))
        defer { freshDefaults.removePersistentDomain(forName: freshSuite) }
        let fresh = try RestorePreview(backup: backup, local: VehicleBackup(context: empty.mainContext, defaults: freshDefaults))
        try fresh.restore(selection: fresh.defaultSelection, container: empty, defaults: freshDefaults)
        let restored = try VehicleBackup(context: ModelContext(empty), defaults: freshDefaults)
        XCTAssertEqual(restored.drafts, backup.drafts)
        XCTAssertTrue(try RestorePreview(backup: backup, local: restored).rows.allSatisfy { $0.status == .identical })
    }

    func testAmbiguousStaleAndInvalidBackups() throws {
        let schema = Schema(versionedSchema: CurrentVehicleSchema.self)
        let db = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
        let ctx = db.mainContext
        let car = Vehicle(make: "Honda", model: "Insight", year: "2019", isPrimary: true)
        let tank = FillUp(date: .now, distance: 545, distanceUnit: .miles, fuelAmount: 9, fuelUnit: .gallons,
                          pricePerFuelAmount: 3, priceUnit: .dollars, notes: nil)
        ctx.insert(car)
        ctx.insert(tank)
        tank.vehicle = car
        let backup = try VehicleBackup(context: ctx)
        let originalID = try XCTUnwrap(tank.backupID)
        tank.backupID = UUID()
        let review = try RestorePreview(backup: backup, local: VehicleBackup(context: ctx))
        XCTAssertEqual(review.rows.first { $0.id == .tank(originalID) }?.status, .possible)
        XCTAssertTrue(review.defaultSelection.isEmpty)
        tank.distance = 554
        try ctx.save()
        XCTAssertThrowsError(try review.restore(selection: [.tank(originalID)], container: db))
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<FillUp>()), 1)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(backup)) as? [String: Any])
        json["version"] = 99
        let unsupported = try JSONDecoder().decode(VehicleBackup.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertThrowsError(try unsupported.validate())
        json["version"] = 1
        json["vehicles"] = []
        let invalid = try JSONDecoder().decode(VehicleBackup.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertThrowsError(try invalid.validate())
    }
}

@MainActor
final class ChartMarkerTests: XCTestCase {
    func testComparisonUsesNearestTanksAndExcludesMarkedReading() {
        let date = Date(timeIntervalSince1970: 1_000)
        func tank(_ offset: Int, _ miles: Decimal?, _ gallons: Decimal) -> FillUp {
            FillUp(date: date.addingTimeInterval(Double(offset) * 86_400), distance: miles, distanceUnit: .miles,
                   fuelAmount: gallons, fuelUnit: .gallons, pricePerFuelAmount: 3, priceUnit: .dollars, notes: nil)
        }
        let history = [tank(-6, 999, 1), tank(-5, nil, 2), tank(-4, 30, 1), tank(-3, 60, 3),
                       tank(-2, 30, 2), tank(-1, nil, 1), tank(0, 999, 2), tank(1, 80, 2), tank(2, 50, 1)]
        let comparison = MarkerComparison(history: history.reversed(), date: date)
        XCTAssertEqual(comparison.before.count, 5)
        let mpg = MarkerComparison.Sample(comparison.before, metric: .economy)
        XCTAssertEqual(mpg.count, 3)
        XCTAssertEqual(mpg.value, 20)
        XCTAssertEqual(MarkerComparison.Sample(comparison.before, metric: .cost).value, 15)
        XCTAssertNil(MarkerComparison.Sample(comparison.after, metric: .economy).value)
    }

    func testMarkerPillsShareADayAndStaggerNearbyDates() throws {
        let vehicle = Vehicle(make: nil, model: nil, year: nil, isPrimary: nil)
        let groups = try [20261101, 20261102, 20261128].map { day in
            let date = try XCTUnwrap(VehicleEvent.date(for: day))
            let labels = day == 20261101 ? ["New tires", "Service"] : ["Route change"]
            let events = labels.map { VehicleEvent(vehicle: vehicle, date: date, label: $0) }
            return try XCTUnwrap(MarkerGroup(events, fontSize: 12))
        }
        XCTAssertEqual(groups.first?.title, "2 markers")
        let positions: [Int: CGFloat] = [20261101: 50, 20261102: 55, 20261128: 260]
        let placed = MarkerGroup.placements(groups) { positions[VehicleEvent.day(for: $0)] }
        XCTAssertEqual(placed.map(\.row), [0, 1, 0])
        XCTAssertEqual(placed.map(\.x), [50, 55, 260])
    }

    func testBuild14MarkerBecomesIndependentEventAndRestoresOnce() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("markers.store")
        let id = UUID()
        try autoreleasepool {
            let schema = Schema(versionedSchema: VehicleSchemaV7.self)
            let db = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let car = VehicleSchemaV7.Vehicle()
            car.backupID = UUID()
            let tank = VehicleSchemaV7.FillUp()
            tank.date = VehicleEvent.date(for: 20261015)
            tank.markerLabel = "New tires"
            tank.backupID = id
            tank.notes = "Original note"
            tank.vehicle = car
            db.mainContext.insert(car)
            db.mainContext.insert(tank)
            try db.mainContext.save()
        }
        let schema = Schema(versionedSchema: CurrentVehicleSchema.self)
        let db = try ModelContainer(for: schema, migrationPlan: StationMigration.self, configurations: [
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        ])
        let tank = try XCTUnwrap(db.mainContext.fetch(FetchDescriptor<FillUp>()).first)
        XCTAssertEqual(tank.backupID, id)
        try VehicleBackup.assignMissingIDs(in: db.mainContext)
        XCTAssertNil(tank.markerLabel)
        let event = try XCTUnwrap(db.mainContext.fetch(FetchDescriptor<VehicleEvent>()).first)
        XCTAssertEqual(event.eventID, id)
        XCTAssertEqual(event.day, 20261015)
        let current = try VehicleBackup(context: db.mainContext)
        var oldJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(current)) as? [String: Any])
        oldJSON["version"] = 1
        oldJSON.removeValue(forKey: "events")
        var tanks = try XCTUnwrap(oldJSON["fillUps"] as? [[String: Any]])
        var values = try XCTUnwrap(tanks[0]["values"] as? [String: Any])
        values["markerLabel"] = "New tires"
        tanks[0]["values"] = values
        oldJSON["fillUps"] = tanks
        let old = try JSONDecoder().decode(VehicleBackup.self, from: JSONSerialization.data(withJSONObject: oldJSON))
        let oldPreview = try RestorePreview(backup: old, local: current)
        XCTAssertTrue(oldPreview.rows.allSatisfy { $0.status == .identical })

        XCTAssertEqual(event.icon, .flag)
        event.iconName = MarkerIcon.wheel.rawValue
        event.day = 20261012
        let car = try XCTUnwrap(tank.vehicle)
        db.mainContext.delete(tank)
        db.mainContext.insert(VehicleEvent(vehicle: car, date: try XCTUnwrap(VehicleEvent.date(for: 20261012)), label: "Route change"))
        let backup = try JSONDecoder().decode(VehicleBackup.self, from: JSONEncoder().encode(VehicleBackup(context: db.mainContext)))
        XCTAssertEqual(backup.markers.count, 2)
        XCTAssertTrue(backup.fillUps.isEmpty)
        db.mainContext.delete(event)
        try db.mainContext.save()
        let preview = try RestorePreview(backup: backup, local: VehicleBackup(context: db.mainContext))
        XCTAssertEqual(preview.defaultSelection, [.marker(id)])
        try preview.restore(selection: preview.defaultSelection, container: db)
        let restored = try VehicleBackup(context: ModelContext(db))
        XCTAssertEqual(restored.markers, backup.markers)
        XCTAssertTrue(try RestorePreview(backup: backup, local: restored).defaultSelection.isEmpty)
        XCTAssertEqual(restored.markers.first { $0.id == id }?.day, 20261012)
        XCTAssertEqual(restored.markers.first { $0.id == id }?.iconName, "wheel")
    }
}

@MainActor
final class ServiceHistoryTests: XCTestCase {
    func testBuild22VisitMigratesWithItsServiceItemsAndInvoice() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("visits.store")
        try autoreleasepool {
            let schema = Schema(versionedSchema: VehicleSchemaV10WithDisposition.self)
            let db = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let event = VehicleSchemaV10WithDisposition.VehicleEvent()
            let visit = VehicleSchemaV10WithDisposition.ServiceVisit()
            let item = VehicleSchemaV10WithDisposition.ServiceItem()
            event.serviceVisit = visit
            visit.shop = "Test shop"
            visit.invoiceTotal = 20
            visit.invoiceName = "invoice.pdf"
            visit.invoiceData = Data([1, 2])
            item.visit = visit
            item.name = "Inspection"
            item.disposition = "Recommended"
            db.mainContext.insert(event)
            db.mainContext.insert(item)
            try db.mainContext.save()
        }
        let schema = Schema(versionedSchema: CurrentVehicleSchema.self)
        let db = try ModelContainer(for: schema, migrationPlan: StationMigration.self, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
        let visit = try XCTUnwrap(db.mainContext.fetch(FetchDescriptor<VehicleEvent>()).first?.serviceVisit)
        XCTAssertNil(visit.cardSurcharge)
        XCTAssertEqual(visit.invoiceTotal, 20)
        XCTAssertEqual(visit.invoiceData, Data([1, 2]))
        XCTAssertEqual(visit.items?.first?.name, "Inspection")
        XCTAssertEqual(visit.items?.first?.status, .recommended)
        var draft = ServiceVisitDraft(visit.values)
        draft.cardSurcharge = "1"
        try visit.apply(draft.values(), in: db.mainContext)
        try db.mainContext.save()
        XCTAssertEqual(try ModelContext(db).fetch(FetchDescriptor<ServiceVisit>()).first?.cardSurcharge, 1)
    }

    func testServiceItemCreatedBeforeInvoiceImportMigratesAsPerformed() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("original-visits.store")
        try autoreleasepool {
            let schema = Schema(versionedSchema: VehicleSchemaV10.self)
            let db = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let visit = VehicleSchemaV10.ServiceVisit()
            let item = VehicleSchemaV10.ServiceItem()
            item.name = "Oil change"
            item.price = 45
            item.visit = visit
            db.mainContext.insert(item)
            try db.mainContext.save()
        }
        let schema = Schema(versionedSchema: CurrentVehicleSchema.self)
        let db = try ModelContainer(for: schema, migrationPlan: StationMigration.self, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
        let visits = try db.mainContext.fetch(FetchDescriptor<ServiceVisit>())
        let item = try XCTUnwrap(visits.first?.items?.first)
        XCTAssertEqual(item.name, "Oil change")
        XCTAssertEqual(item.price, 45)
        XCTAssertEqual(item.status, .performed)
    }

    func testBuild19UpgradeVisitBackupAndCascade() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("visits.store")
        let id = UUID()
        try autoreleasepool {
            let schema = Schema(versionedSchema: VehicleSchemaV9.self)
            let db = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let car = VehicleSchemaV9.Vehicle()
            car.backupID = UUID()
            let marker = VehicleSchemaV9.VehicleEvent()
            marker.vehicle = car
            marker.eventID = id
            marker.day = 20261128
            marker.label = "Oil change"
            marker.iconName = "oilcan"
            db.mainContext.insert(car)
            db.mainContext.insert(marker)
            try db.mainContext.save()
        }
        let schema = Schema(versionedSchema: CurrentVehicleSchema.self)
        let db = try ModelContainer(for: schema, migrationPlan: StationMigration.self, configurations: [
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        ])
        let context = db.mainContext
        let event = try XCTUnwrap(context.fetch(FetchDescriptor<VehicleEvent>()).first)
        XCTAssertEqual(event.eventID, id)
        XCTAssertEqual(event.iconName, "oilcan")
        XCTAssertNil(event.serviceVisit)
        let details = ServiceVisit.Values(shop: "Shop", notes: "Winter service", odometerMiles: 64820,
            invoiceTotal: 89.12, tax: 5.12, cardSurcharge: 2.67, showOnCharts: true, invoiceName: "invoice.pdf", invoiceData: Data([1, 2, 3]),
            items: [.init(name: "Oil", price: 64), .init(name: "Rotation", price: 20), .init(name: "Inspection", price: 0), .init(name: "Check battery", status: .declined)])
        try event.applyService(details, in: context)
        try context.save()
        let visit = try XCTUnwrap(event.serviceVisit)
        XCTAssertEqual(visit.values, details)
        visit.showOnCharts = false
        try context.save()
        let saved = try VehicleBackup(context: context)
        let backup = try JSONDecoder().decode(VehicleBackup.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(backup.markers.first?.service?.cardSurcharge, 2.67)
        XCTAssertEqual(backup.markers.first?.service?.showOnCharts, false)
        XCTAssertEqual(event.vehicle?.events?.count, 1)
        context.delete(event)
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ServiceVisit>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ServiceItem>()), 0)
        let preview = try RestorePreview(backup: backup, local: VehicleBackup(context: context))
        try preview.restore(selection: preview.defaultSelection, container: db)
        let restored = try VehicleBackup(context: ModelContext(db))
        XCTAssertEqual(restored.markers, backup.markers)
        XCTAssertTrue(try RestorePreview(backup: backup, local: restored).defaultSelection.isEmpty)
    }
}


final class ServiceSheetReaderTests: XCTestCase {
    private func cell(_ text: String, _ x: CGFloat, _ y: CGFloat, slope: CGFloat = 0) -> ServiceSheetReader.Cell {
        .init(text: text, box: CGRect(x: x - 0.03, y: 1 - y - 0.005, width: 0.06, height: 0.01), slope: slope)
    }

    func testImportsLineTotalAndPreservesOrderedStatusAcrossRepeatedPages() throws {
        let line = [cell("F** Cabin filter", 0.12, 0.29), cell("SPECIAL ORDER PART", 0.22, 0.32),
                    cell("TOTAL LINE F:", 0.70, 0.40, slope: 0.04),
                    cell("29.00", 0.9, 0.39), cell("0.00", 0.9, 0.408)]
        let summary = [cell("THIS AMOUNT", 0.7, 0.88), cell("12.00", 0.9, 0.88)]
        let r = try ServiceSheetReader.read([summary, line, line])
        XCTAssertEqual(r.items.count, 1)
        XCTAssertEqual(r.items.first?.price, 0)
        XCTAssertEqual(r.items.first?.status, .ordered)
        XCTAssertEqual(r.total, 12)
    }

    func testMissingBatteryAndCoolantFootersRecoverFromOperationHeaders() throws {
        let cells = [cell("LINE OPCODE TECH TYPE HOURS", 0.2, 0.2),
                     cell("E Engine coolant replacement", 0.13, 0.3), cell("NWP No Work Performed", 0.19, 0.32),
                     cell("PARTS: 0.00", 0.2, 0.35), cell("LABOR: 0.00", 0.4, 0.35), cell("OTHER: 0.00", 0.6, 0.35),
                     cell("F** Spark plugs", 0.12, 0.41), cell("SPECIAL ORDER PART", 0.2, 0.43),
                     cell("TOTAL LINE F:", 0.7, 0.45), cell("0.00", 0.9, 0.45),
                     cell("G** Battery replacement", 0.13, 0.51), cell("PARTS: 363.27", 0.20, 0.55),
                     cell("LABOR: 50.00", 0.4, 0.55), cell("OTHER: 0.00", 0.6, 0.55)]
        let r = try ServiceSheetReader.read([cells, cells])
        XCTAssertEqual(r.items.map(\.key), ["E", "F", "G"])
        XCTAssertEqual(r.items.map(\.price), [0, 0, 413.27])
        XCTAssertEqual(r.items.map(\.status), [.notPerformed, .ordered, .performed])
    }

    func testVerifiedCardSurchargeIsSeparateFromInvoiceTotal() throws {
        let receipt = [cell("Base Amount:", 0.1, 0.3), cell("$100.00", 0.9, 0.31),
                       cell("Surcharge Amount:", 0.1, 0.35), cell("$3.00", 0.9, 0.36),
                       cell("Transaction Amount:", 0.1, 0.4), cell("$103.00", 0.9, 0.41)]
        let r = try ServiceSheetReader.read([receipt, [cell("INVOICE TOTAL $100.00", 0.4, 0.5)]])
        XCTAssertEqual(r.cardSurcharge, 3)
        XCTAssertEqual(r.total, 100)
        XCTAssertNil(r.unverifiedPaymentDifference)
    }

    func testReceiptCannotReplaceInvoiceTotalOrClaimUnverifiedSurcharge() throws {
        let invoice = [cell("THIS AMOUNT", 0.7, 0.88), cell("100.00", 0.9, 0.88)]
        let receipt = [cell("Base Amount:", 0.1, 0.3), cell("$180.00", 0.9, 0.31),
                       cell("Surcharge Amount:", 0.1, 0.35), cell("$1.00", 0.9, 0.36),
                       cell("Transaction Amount:", 0.1, 0.4), cell("$103.00", 0.9, 0.41)]
        let r = try ServiceSheetReader.read([receipt, invoice])
        XCTAssertEqual(r.total, 100)
        XCTAssertNil(r.cardSurcharge)
        XCTAssertEqual(r.unverifiedPaymentDifference, 3)
        XCTAssertTrue(r.warnings.contains { $0.contains("surcharge") })
        XCTAssertFalse(r.notes.contains { $0.contains("surcharge") })
    }

    func testPhotoPacketBecomesEditableFieldsAndOneMultipageAttachment() async throws {
        func sheet(_ line: String) -> Data {
            let size = CGSize(width: 800, height: 600)
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.jpegData(withCompressionQuality: 0.9) { canvas in
                UIColor.white.setFill()
                canvas.fill(CGRect(origin: .zero, size: size))
                line.draw(at: CGPoint(x: 50, y: 60), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 28), .foregroundColor: UIColor.black
                ])
            }
        }
        let pages = [sheet("INVOICE TOTAL $42.50"), sheet("Inspection Checklist")]
        let packet = try await ServiceSheetPacket.make(count: pages.count) { pages[$0] }
        XCTAssertEqual(packet.reading.total, Decimal(string: "42.50"))
        var draft = ServiceVisitDraft(.init(shop: "My shop", notes: "Existing note"))
        draft.include(packet.reading, pages: packet.pdf)
        let values = try draft.values()
        XCTAssertEqual(values.shop, "My shop")
        XCTAssertTrue(values.notes.contains("Existing note"))
        XCTAssertEqual(values.invoiceTotal, packet.reading.total)
        XCTAssertEqual(PDFDocument(data: try XCTUnwrap(values.invoiceData))?.pageCount, 2)
    }

    func testSplitTotalLabelRetainsTireRotationAndFlagsAbsentZeroCostLine() throws {
        let cells = [cell("LINE OPCODE", 0.15, 0.2),
                     cell("D MINDER SUBITEM1 (ROTATETIRES)", 0.14, 0.3),
                     cell("ROTATE Minder Sub Item 1 (Rotate Tires)", 0.2, 0.32),
                     cell("TOTAL LINE", 0.70, 0.45), cell("D:", 0.76, 0.45), cell("34.99", 0.90, 0.45),
                     cell("F** Spark plugs", 0.15, 0.5), cell("SPECIAL ORDER PART", 0.2, 0.52),
                     cell("TOTAL LINE F:", 0.7, 0.56), cell("0.00", 0.9, 0.56),
                     cell("SALES TAX 0.00", 0.7, 0.8), cell("THIS AMOUNT 34.99", 0.7, 0.9)]
        let r = try ServiceSheetReader.read([cells])
        XCTAssertEqual(r.items.map(\.name), ["Rotate Tires", "Spark plugs"])
        XCTAssertEqual(r.items.map(\.price), [Decimal(string: "34.99"), 0])
        XCTAssertTrue(r.warnings.contains { $0.contains("A, B, C, E") })
    }

    func testDifferentInvoiceNumbersCannotBeCombined() {
        func page(_ id: String) -> [ServiceSheetReader.Cell] {
            [cell(id, 0.51, 0.14), cell("*INVOICE*", 0.51, 0.16)]
        }
        XCTAssertThrowsError(try ServiceSheetReader.read([page("1234"), page("5678")]))
    }
}

final class OwnershipCostsTests: XCTestCase {
    func testRunningTotalIncludesHiddenServiceOnceAndCarriesBalanceIntoRange() throws {
        let vehicle = Vehicle(make: "Honda", model: "Insight", year: nil, isPrimary: true)
        let earlier = try XCTUnwrap(VehicleEvent.date(for: 20261001))
        let later = try XCTUnwrap(VehicleEvent.date(for: 20261128))
        func tank(_ date: Date, _ price: Decimal?) -> FillUp {
            FillUp(date: date, distance: nil, distanceUnit: nil, fuelAmount: 10, fuelUnit: .gallons,
                   pricePerFuelAmount: price, priceUnit: .dollars, notes: nil)
        }
        vehicle.fillUps = [tank(later, 4), tank(earlier, 3), tank(later, nil)]
        let event = VehicleEvent(vehicle: vehicle, date: later, label: "Maintenance")
        let visit = ServiceVisit()
        visit.invoiceTotal = Decimal(string: "885.40")!
        visit.cardSurcharge = Decimal(string: "26.56")!
        visit.tax = Decimal(string: "74.22")!
        event.serviceVisit = visit
        vehicle.events = [event]
        let costs = OwnershipCosts(vehicle: vehicle, trackingFrom: 0)
        XCTAssertEqual(costs.days.map(\.balance), [30, Decimal(string: "981.96")!])
        XCTAssertEqual(costs.days.last?.expenses.count, 2)
        XCTAssertEqual(costs.openingBalance(on: later), 30)
        XCTAssertEqual(costs.service, Decimal(string: "911.96")!)
        XCTAssertEqual(costs.unpriced, 1)
        let truncated = OwnershipCosts(vehicle: vehicle, trackingFrom: 20261128)
        XCTAssertEqual(truncated.total, Decimal(string: "951.96")!)
        XCTAssertEqual(truncated.openingBalance(on: later), 0)
    }
}

final class VehicleQuestionTests: XCTestCase {
    @MainActor func testServiceHistoryKeepsStatusVehicleAndInvoiceSource() throws {
        let car = Vehicle(make: "Honda", model: "Insight", year: "2019", isPrimary: true)
        let second = Vehicle(make: "Honda", model: "Accord", year: nil, isPrimary: false)
        func record(_ day: Int, status: ServiceItem.Status) throws -> VehicleEvent {
            let event = VehicleEvent(vehicle: car, date: try XCTUnwrap(VehicleEvent.date(for: day)), label: "Shop visit")
            let visit = ServiceVisit()
            visit.shop = "Test shop"
            visit.invoiceTotal = Decimal(string: "885.40")
            visit.cardSurcharge = Decimal(string: "26.56")
            let item = ServiceItem(id: UUID())
            item.name = "Spark plugs"
            item.status = status
            visit.items = [item]
            visit.notes = "Private customer details"
            event.serviceVisit = visit
            return event
        }
        let ordered = try record(20261128, status: .ordered)
        let done = try record(20241012, status: .performed)
        car.events = [ordered, done]
        let lookup = VehicleQuestionPlan(lookup: .service, topic: "spark plug")
        let answer = VehicleQuestions.answer(lookup, about: car)
        XCTAssertTrue(answer.text.contains("Parts ordered"))
        guard case .visit(let id) = answer.source else { return XCTFail("Missing visit link") }
        XCTAssertEqual(id, ordered.eventID)
        XCTAssertNil(VehicleQuestions.answer(lookup, about: second).source)
        let completed = VehicleQuestions.answer(.init(lookup: .lastPerformed, topic: "spark plugs"), about: car)
        guard case .visit(let lastID) = completed.source else { return XCTFail("Missing completed service") }
        XCTAssertEqual(lastID, done.eventID)
        let total = VehicleQuestions.answer(.init(lookup: .visitTotal, previousVisit: true), about: car, previous: id)
        XCTAssertTrue(total.text.contains("$911.96"))
        let spend = VehicleQuestions.answer(.init(lookup: .spending, start: 20261101, end: 20261130), about: car)
        XCTAssertTrue(spend.text.contains("$911.96"))
        XCTAssertFalse(spend.text.contains("1,823"))
        if #available(iOS 18.4, *) {
            let entry = ServiceRecordEntity(fact: try XCTUnwrap(ServiceFact(ordered)))
            XCTAssertEqual(entry.id, id)
            XCTAssertTrue(entry.attributeSet.textContent?.contains("Parts ordered") == true)
            XCTAssertFalse(entry.summary.contains("Private customer"))
        }
    }

    @MainActor func testSpotlightIndexesAndRemovesServiceEntity() async throws {
        guard #available(iOS 18.4, *) else { throw XCTSkip("Indexed entities require iOS 18.4") }
        let car = Vehicle(make: "Test", model: "Vehicle", year: nil, isPrimary: false)
        let event = VehicleEvent(vehicle: car, date: .now, label: "Test service")
        event.serviceVisit = ServiceVisit()
        let record = ServiceRecordEntity(fact: try XCTUnwrap(ServiceFact(event)))
        let url = await record.urlRepresentation
        XCTAssertEqual(url?.lastPathComponent.lowercased(), event.eventID.uuidString.lowercased())
        let index = CSSearchableIndex(name: "CommutrTestVisits")
        try await index.indexAppEntities([record])
        try await index.deleteAppEntities(identifiedBy: [record.id], ofType: ServiceRecordEntity.self)
    }

    @MainActor func testSpokenFillUpDescriptionMatchesDateAndVehicleTogether() throws {
        guard #available(iOS 18.4, *) else { throw XCTSkip("Requires fill-up entities") }
        let insight = Vehicle(make: "Honda", model: "Insight", year: "2019", isPrimary: true)
        let civic = Vehicle(make: "Honda", model: "Civic", year: "2019", isPrimary: false)
        func record(_ day: Int, _ car: Vehicle) throws -> IndexedFillUp {
            let fill = FillUp(date: try XCTUnwrap(VehicleEvent.date(for: day)), distance: 13, distanceUnit: .miles,
                              fuelAmount: 3, fuelUnit: .gallons, pricePerFuelAmount: 3, priceUnit: .dollars, notes: nil)
            fill.vehicle = car
            return try XCTUnwrap(IndexedFillUp(fill))
        }
        let wanted = try record(20260913, insight)
        let records = try [record(20260901, insight), record(20260913, civic), wanted]
        let query = "Show me the September 13 fill-up for my 2019 Honda Insight in Daily Commutr."
        XCTAssertEqual(FillUpRecordQuery.matching(query, in: records).map(\.id), [wanted.id])
        XCTAssertEqual(FillUpRecordQuery.matching("September 1", in: records).count, 1)
        XCTAssertTrue(FillUpRecordQuery.matching("Show me the September 13 fill-up for my Accord", in: records).isEmpty)
        XCTAssertTrue(FillUpRecordQuery.matching("show me", in: records).isEmpty)
    }

    @MainActor func testSpotlightFollowsFillUpEditsDeletionAndRestore() async throws {
        guard #available(iOS 18.4, *) else { throw XCTSkip("Indexed entities require iOS 18.4") }
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: Vehicle.self, FillUp.self, configurations: config)
        let context = container.mainContext
        let token = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: token))
        defer { defaults.removePersistentDomain(forName: token) }
        let index = CSSearchableIndex(name: "TestFillUps-" + token)
        let writer = FillUpIndex(index: index, defaults: defaults)
        let car = Vehicle(make: "Test", model: token, year: "2019", isPrimary: false)
        context.insert(car)
        let fill = FillUp(date: .now, distance: 150, distanceUnit: .kilometers, fuelAmount: 10,
                          fuelUnit: .liters, pricePerFuelAmount: Decimal(string: "1.234"), priceUnit: .dollars,
                          notes: "Private notes")
        fill.vehicle = car
        fill.linkedStation = try Station.resolve(.init(id: "station", name: "Test Station", address: "Oak Street"), in: context).station
        context.insert(fill)
        try context.save()
        let fact = try XCTUnwrap(IndexedFillUp(fill))
        let entity = FillUpRecordEntity(fact)
        let url = await entity.urlRepresentation
        XCTAssertEqual(url, entity.attributeSet.contentURL)
        XCTAssertEqual(url?.host, "fill-up")
        XCTAssertEqual(url?.lastPathComponent.lowercased(), fact.id.uuidString.lowercased())
        XCTAssertEqual(entity.volumeUnit, "L")
        XCTAssertEqual(entity.distanceUnit, "km")
        XCTAssertEqual(entity.total, 12.34)
        XCTAssertFalse(entity.summary.contains("Private notes"))

        // Wait for Spotlight's asynchronous query index rather than assuming a successful write is searchable.
        func waitForResult(_ matches: ([CSSearchableItem]) -> Bool) async throws {
            let end = Date.now.addingTimeInterval(12)
            repeat {
                let options = CSSearchQueryContext()
                options.fetchAttributes = ["title", "contentDescription", "contentURL"]
                let query = CSSearchQuery(queryString: "title == \"\(fact.title)\"", queryContext: options)
                var results: [CSSearchableItem] = []
                for try await result in query.results { results.append(result.item) }
                if matches(results) { return }
                try await Task.sleep(for: .milliseconds(200))
            } while Date.now < end
            XCTFail("Spotlight did not return the expected fill-up", file: #filePath, line: #line)
        }

        try await writer.refresh(in: container)
        try await waitForResult { $0.count == 1 && $0[0].attributeSet.contentDescription?.contains("$12.34") == true }
        fill.pricePerFuelAmount = nil
        try context.save()
        try await writer.refresh(in: container)
        try await waitForResult { $0.count == 1 && $0[0].attributeSet.contentDescription?.contains("Total paid") == false }
        let values = fill.values
        context.delete(fill)
        try context.save()
        let relaunched = FillUpIndex(index: index, defaults: defaults)
        try await relaunched.refresh(in: container)
        try await waitForResult { $0.isEmpty }

        let restored = try values.makeFillUp(for: car, in: context)
        restored.backupID = fact.id
        try context.save()
        try await relaunched.refresh(in: container, requested: [fact.id])
        try await waitForResult { $0.count == 1 && $0[0].attributeSet.contentURL == url }
        try await index.deleteAllSearchableItems()
    }

    func testRelativeSpendingPeriodsUseCalendarBoundaries() throws {
        let today = try XCTUnwrap(VehicleEvent.date(for: 20261128))
        for question in ["How much have a spent this year on fuel?", "How much have I spent on fuel this year?", "YTD fuel spending"] {
            XCTAssertEqual(VehicleQuestions.relativePeriod(in: question, today: today), 20260101...20261128)
        }
        let january = try XCTUnwrap(VehicleEvent.date(for: 20270101))
        XCTAssertEqual(VehicleQuestions.relativePeriod(in: "last month", today: january), 20261201...20261231)
        XCTAssertEqual(VehicleQuestions.relativePeriod(in: "this year", today: january), 20270101...20270101)
        let march = try XCTUnwrap(VehicleEvent.date(for: 20240301))
        XCTAssertEqual(VehicleQuestions.relativePeriod(in: "previous month", today: march), 20240201...20240229)
        for compound in ["March this year", "before last month", "this year vs last year", "this month compared with YTD"] {
            XCTAssertNil(VehicleQuestions.relativePeriod(in: compound, today: today))
        }
    }

    func testYearToDateFuelSpendingExcludesServiceAndOutOfRangeFillUps() throws {
        let today = try XCTUnwrap(VehicleEvent.date(for: 20261128))
        let period = try XCTUnwrap(VehicleQuestions.relativePeriod(in: "How much have a spent this year on fuel?", today: today))
        let car = Vehicle(make: "Honda", model: "Insight", year: "2019", isPrimary: true)
        car.fillUps = try [20251231, 20260101, 20261128, 20261129].map { day in
            FillUp(date: try XCTUnwrap(VehicleEvent.date(for: day)), distance: nil, distanceUnit: nil,
                   fuelAmount: 10, fuelUnit: .gallons, pricePerFuelAmount: 3, priceUnit: .dollars, notes: nil)
        }
        let event = VehicleEvent(vehicle: car, date: today, label: "Maintenance")
        let visit = ServiceVisit()
        visit.invoiceTotal = 150
        event.serviceVisit = visit
        car.events = [event]
        let plan = VehicleQuestionPlan(lookup: .spending, start: period.lowerBound, end: period.upperBound, category: "fuel")
        XCTAssertTrue(VehicleQuestions.answer(plan, about: car).text.contains("$60.00 recorded for fuel"))
    }

    @MainActor func testEverySuggestionUsesQuestionInterpreter() async throws {
        let vehicle = Vehicle(make: "Honda", model: "Insight", year: nil, isPrimary: true)
        let previous = UUID()
        var submitted: [String] = []
        for question in AskVehicleView.suggestions {
            _ = try await VehicleQuestions.ask(question, about: vehicle, previous: previous) { text, car, visit in
                submitted.append(text)
                XCTAssertTrue(car === vehicle)
                XCTAssertEqual(visit, previous)
                return VehicleQuestionPlan(lookup: .unsupported)
            }
        }
        XCTAssertEqual(submitted, AskVehicleView.suggestions)
    }

    @MainActor func testFillQuestionAggregatesConvertUnitsAndSkipMissingMeasurements() throws {
        let car = Vehicle(make: nil, model: nil, year: nil, isPrimary: false)
        let day = try XCTUnwrap(VehicleEvent.date(for: 20261101))
        let metric = FillUp(date: day, distance: 160.9344, distanceUnit: .kilometers, fuelAmount: 37.85411784,
                            fuelUnit: .liters, pricePerFuelAmount: 1, priceUnit: .dollars, notes: nil)
        let imperial = FillUp(date: day, distance: 150, distanceUnit: .miles, fuelAmount: 5,
                              fuelUnit: .gallons, pricePerFuelAmount: 3.50, priceUnit: .dollars, notes: nil)
        let incomplete = FillUp(date: day, distance: 50, distanceUnit: .miles, fuelAmount: nil,
                                fuelUnit: .gallons, pricePerFuelAmount: nil, priceUnit: nil, notes: nil)
        car.fillUps = [metric, imperial, incomplete]
        func reply(_ lookup: VehicleQuestionPlan.Lookup) -> VehicleAnswer {
            VehicleQuestions.answer(.init(lookup: lookup), about: car)
        }
        XCTAssertTrue(reply(.totalMiles).text.contains("300 mi across 3"))
        XCTAssertTrue(reply(.totalGallons).text.contains("15 gal across 2"))
        XCTAssertTrue(reply(.averageMPG).text.contains("16.67 MPG across 2"))
        guard case .fill(let id) = reply(.lowestPumpPrice).source else { return XCTFail("Missing tank") }
        XCTAssertEqual(id, imperial.backupID)
        XCTAssertTrue(reply(.fillCount).text.contains("3 recorded"))
        guard case .fill(let longest) = reply(.longestTank).source else { return XCTFail("Missing longest trip") }
        XCTAssertEqual(longest, imperial.backupID)
    }

    @MainActor func testWrittenDateSelectsExactlyOneDayAndYearToDateEndsToday() throws {
        let today = try XCTUnwrap(VehicleEvent.date(for: 20260703))
        for text in ["on June 30, 2026", "on 2026-06-30", "on 6/30/2026"] {
            XCTAssertEqual(VehicleQuestions.explicitPeriod(in: text, today: today), 20260630...20260630)
        }
        XCTAssertEqual(VehicleQuestions.explicitPeriod(in: "how much yesterday?", today: today), 20260702...20260702)
        XCTAssertEqual(VehicleQuestions.explicitPeriod(in: "in 2026 so far", today: today), 20260101...20260703)
        XCTAssertEqual(VehicleQuestions.explicitPeriod(in: "between June 30 and July 2, 2026", today: today), 20260630...20260702)
        XCTAssertNil(VehicleQuestions.explicitPeriod(in: "before June 30, 2026", today: today))
    }

    @MainActor func testStationScopesBothAnswerAndExpenseLink() async throws {
        let car = Vehicle(make: nil, model: nil, year: nil, isPrimary: false)
        func tank(_ name: String, day: Int, price: Decimal) -> FillUp {
            let fill = FillUp(date: VehicleEvent.date(for: day), distance: 100, distanceUnit: .miles, fuelAmount: 5,
                              fuelUnit: .gallons, pricePerFuelAmount: price, priceUnit: .dollars, notes: nil)
            fill.linkedStation = Station(.init(id: name, name: name, address: ""))
            return fill
        }
        let earlier = tank("North Market", day: 20260701, price: 4)
        car.fillUps = [earlier, tank("Central Fuel", day: 20260702, price: 5)]
        let receipt = try await VehicleQuestions.ask("Latest fill at North Market?", about: car) { _, _, _ in .init(lookup: .latestFill) }
        guard case .fill(let id) = receipt.source else { return XCTFail("Missing fill-up") }
        XCTAssertEqual(id, earlier.backupID)
        let spend = try await VehicleQuestions.ask("Gas spending at North Market?", about: car) { _, _, _ in .init(lookup: .spending, category: "fuel") }
        guard case .costs(let start, let end, let category, let place) = spend.source else { return XCTFail("Missing expenses") }
        XCTAssertEqual(place, "North Market")
        XCTAssertEqual(OwnershipCosts(vehicle: car, trackingFrom: start, through: end, category: category, place: place).total, 20)
        XCTAssertTrue(spend.text.contains("$20.00"))
    }

    @MainActor func testSiriMonthlyFuelSpendingUsesOnlyThatMonthsFuel() throws {
        let car = Vehicle(make: "Honda", model: "Insight", year: "2019", isPrimary: true)
        let today = try XCTUnwrap(VehicleEvent.date(for: 20261128))
        car.fillUps = try [20250813, 20260913, 20261001].map { day in
            FillUp(date: try XCTUnwrap(VehicleEvent.date(for: day)), distance: 100, distanceUnit: .miles,
                   fuelAmount: 10, fuelUnit: .gallons, pricePerFuelAmount: Decimal(string: "3.287"),
                   priceUnit: .dollars, notes: nil)
        }
        let september = VehicleQuestions.monthlyFuelSpending(FuelSpendingMonth.september.rawValue, about: car, today: today)
        XCTAssertTrue(september.text.contains("$32.87"))
        guard case .costs(let start, let end, let category, _) = september.source else { return XCTFail("Missing fuel expenses") }
        XCTAssertEqual(start, 20260901)
        XCTAssertEqual(end, 20260930)
        XCTAssertEqual(category, .fuel)
        let august = VehicleQuestions.monthlyFuelSpending(FuelSpendingMonth.august.rawValue, about: car, today: today)
        XCTAssertTrue(august.text.contains("No matching purchases"))
    }

    @MainActor func testVehicleScopeKeepsAmbiguousNamesAndArchivesOutOfActiveTotals() throws {
        let insight = Vehicle(make: "Honda", model: "Insight", year: "2019", isPrimary: true)
        let civic = Vehicle(make: "Honda", model: "Civic", year: "2020", isPrimary: false)
        let old = Vehicle(make: "Honda", model: "Insight", year: "2010", isPrimary: false)
        old.archivedAt = .now
        let garage = [insight, civic, old]
        func scope(_ text: String) -> VehicleQuestionScope { VehicleQuestionScope(text, garage: garage, selection: [civic]) }
        XCTAssertEqual(scope("all my vehicles").vehicles.map(\.id), [insight.id, civic.id])
        XCTAssertEqual(scope("2019 Insight and Civic").vehicles.map(\.id), [insight.id, civic.id])
        XCTAssertEqual(scope("the 2010 Honda Insight").vehicles.map(\.id), [old.id])
        XCTAssertNotNil(scope("my Insight").clarification)
        XCTAssertNotNil(scope("the 2023 Honda Insight").clarification)
        XCTAssertNotNil(scope("all my vehicles except the Civic").clarification)
        XCTAssertNotNil(scope("everything except the Civic").clarification)
        XCTAssertEqual(scope("both cars including the Civic").vehicles.map(\.id), [insight.id, civic.id])
        let fill = FillUp(date: .now, distance: 0, distanceUnit: .miles, fuelAmount: 3, fuelUnit: .gallons,
                          pricePerFuelAmount: 4, priceUnit: .dollars, notes: nil)
        fill.linkedStation = Station(.init(id: "station", name: "Royal Honda", address: ""))
        civic.fillUps = [fill]
        let business = scope("My last fill-up at Royal Honda")
        XCTAssertNil(business.clarification)
        XCTAssertEqual(business.vehicles.map(\.id), [civic.id])
        XCTAssertTrue(business.question.contains("Royal Honda"))
    }

    @MainActor func testCombinedMPGAndExpenseEvidenceUseOnlySelectedCars() async throws {
        let cars = ["Alpha", "Beta", "Gamma"].map { Vehicle(make: "Test", model: $0, year: nil, isPrimary: false) }
        for (offset, car) in cars.enumerated() {
            car.fillUps = [FillUp(date: .now, distance: 100, distanceUnit: .miles, fuelAmount: Decimal(offset + 1) * 5,
                                  fuelUnit: .gallons, pricePerFuelAmount: 3, priceUnit: .dollars, notes: nil)]
        }
        func ask(_ lookup: VehicleQuestionPlan.Lookup) async throws -> VehicleAnswer {
            try await VehicleQuestions.ask("For Alpha and Beta", garage: cars, selection: [cars[2]]) { _, _, _ in
                .init(lookup: lookup, category: "fuel")
            }
        }
        let average = try await ask(.averageMPG)
        XCTAssertTrue(average.text.contains("13.33 MPG"))
        let spending = try await ask(.spending)
        XCTAssertEqual(spending.vehicleIDs, [cars[0].id, cars[1].id])
        guard case .costs(let start, let end, let category, let place) = spending.source else { return XCTFail("Missing expense link") }
        let rows = OwnershipCosts(vehicles: cars.filter { spending.vehicleIDs.contains($0.id) }, trackingFrom: start,
                                  through: end, category: category, place: place)
        XCTAssertEqual(rows.total, 45)
        XCTAssertTrue(spending.text.contains("$45.00"))
        XCTAssertEqual(rows.days.flatMap(\.expenses).count, 2)
    }

    @MainActor func testNaturalLanguageOnAvailableModel() async throws {
        guard #available(iOS 26.0, *), SystemLanguageModel.default.availability == .available else {
            throw XCTSkip("On-device model unavailable in this test runtime")
        }
        let car = Vehicle(make: "Honda", model: "Insight", year: "2019", isPrimary: false)
        let event = VehicleEvent(vehicle: car, date: .now, label: "Maintenance")
        let visit = ServiceVisit()
        let item = ServiceItem(id: UUID())
        item.name = "Spark plugs"
        item.status = .ordered
        visit.items = [item]
        event.serviceVisit = visit
        car.events = [event]
        let reply = try await VehicleQuestions.ask("Did the shop replace the spark plugs on my Insight?", about: car)
        XCTAssertTrue(reply.text.contains("Parts ordered"), reply.text)
    }
}

final class CodeReviewRegressionTests: XCTestCase {
    func testVehicleGetNameTrimsAndCollapsesEmptyComponents() {
        XCTAssertEqual(Vehicle(make: "Mazda", model: nil, year: nil, isPrimary: false).getName(), "Mazda")
        XCTAssertEqual(Vehicle(make: " Honda ", model: "Accord", year: "2023", isPrimary: true).getName(), "2023 Honda Accord")
        XCTAssertEqual(Vehicle(make: nil, model: "Civic", year: "2020", isPrimary: false).getName(), "2020 Civic")
        XCTAssertEqual(Vehicle(make: nil, model: nil, year: nil, isPrimary: false).getName(), "")
    }

    func testMathUtilsRejectsNegativeAndNaN() {
        XCTAssertEqual(MathUtils.fuelEconomy(fuelAmount: -10, distance: 300), 0)
        XCTAssertEqual(MathUtils.fuelEconomy(fuelAmount: 10, distance: -50), 0)
        XCTAssertEqual(MathUtils.fuelEconomy(fuelAmount: .nan, distance: 300), 0)
        XCTAssertEqual(MathUtils.fuelEconomy(fuelAmount: 10, distance: .nan), 0)
        XCTAssertEqual(MathUtils.totalCost(fuelAmount: .nan, pricePerFuelAmount: 3), 0)
    }

    @MainActor
    func testHomeTrendsUsesWeightedMPGAndPumpPrice() throws {
        let day = try XCTUnwrap(VehicleEvent.date(for: 20260701))
        // 100 mi / 2 gal = 50 MPG, $4.00/gal; 200 mi / 10 gal = 20 MPG, $2.80/gal
        // Weighted MPG = 300 / 12 = 25 MPG (unweighted would be 35)
        // Weighted price = (8 + 28) / 12 = $3.00/gal (unweighted would be $3.40)
        let small = FillUp(date: day, distance: 100, distanceUnit: .miles, fuelAmount: 2, fuelUnit: .gallons,
                           pricePerFuelAmount: 4, priceUnit: .dollars, notes: nil)
        let large = FillUp(date: day, distance: 200, distanceUnit: .miles, fuelAmount: 10, fuelUnit: .gallons,
                           pricePerFuelAmount: Decimal(string: "2.80"), priceUnit: .dollars, notes: nil)
        let mpg = try XCTUnwrap(HomeTrends.overallAverage(for: .economy, in: [small, large]))
        let price = try XCTUnwrap(HomeTrends.overallAverage(for: .price, in: [small, large]))
        XCTAssertEqual(mpg, 25, accuracy: 0.001)
        XCTAssertEqual(price, 3, accuracy: 0.001)

        // Price-only fallback still works when no volume is recorded
        let priceOnly = FillUp(date: day, distance: nil, distanceUnit: nil, fuelAmount: nil, fuelUnit: .gallons,
                               pricePerFuelAmount: Decimal(string: "3.50"), priceUnit: .dollars, notes: nil)
        XCTAssertEqual(try XCTUnwrap(HomeTrends.overallAverage(for: .price, in: [priceOnly])), 3.50, accuracy: 0.001)
    }

    @MainActor
    func testMultiVehicleOwnershipCostsPrefixesFuelExpenses() throws {
        let day = try XCTUnwrap(VehicleEvent.date(for: 20260701))
        let honda = Vehicle(make: "Honda", model: "Accord", year: "2023", isPrimary: true)
        let mazda = Vehicle(make: "Mazda", model: nil, year: nil, isPrimary: false)
        let tank = FillUp(date: day, distance: 300, distanceUnit: .miles, fuelAmount: 10, fuelUnit: .gallons,
                          pricePerFuelAmount: 3, priceUnit: .dollars, notes: nil)
        tank.linkedStation = Station(.init(id: "s1", name: "Costco", address: ""))
        honda.fillUps = [tank]
        let costs = OwnershipCosts(vehicles: [honda, mazda], trackingFrom: 0)
        XCTAssertEqual(costs.days.first?.expenses.first?.label, "2023 Honda Accord · Fill-up · Costco")
    }

    @MainActor
    func testVehicleQuestionsFixes() throws {
        // B5a: "how many miles per gallon" must stay .averageMPG
        XCTAssertEqual(VehicleQuestions.refineFuelLookup(.averageMPG, in: "How many miles per gallon do I get?"), .averageMPG)
        XCTAssertEqual(VehicleQuestions.refineFuelLookup(.averageMPG, in: "How many miles did I drive?"), .totalMiles)

        // B5b: modal verb "may" is not treated as the month of May
        let today = try XCTUnwrap(VehicleEvent.date(for: 20260703))
        XCTAssertNil(VehicleQuestions.namedMonth(in: "May I see my fuel spending?", today: today))
        XCTAssertFalse(VehicleQuestions.mentionsCalendar("May I see my fuel spending?"))
        XCTAssertFalse(VehicleQuestions.mentionsCalendar("What may have been replaced?"))
        XCTAssertEqual(VehicleQuestions.namedMonth(in: "How much did I spend on gas in May?", today: today), 20260501...20260531)
        XCTAssertEqual(VehicleQuestions.namedMonth(in: "May 2025 fuel spending", today: today), 20250501...20250531)
        XCTAssertEqual(VehicleQuestions.namedMonth(in: "may", today: today), 20260501...20260531)
        XCTAssertTrue(VehicleQuestions.mentionsCalendar("before May"))

        // B5d: "Sept" works in both explicitPeriod and namedMonth
        XCTAssertEqual(VehicleQuestions.explicitPeriod(in: "on Sept 5, 2025", today: today), 20250905...20250905)
        XCTAssertEqual(VehicleQuestions.namedMonth(in: "fuel in Sept 2025", today: today), 20250901...20250930)

        // B5c: overlapping business names, case variants, and trailing punctuation
        let car = Vehicle(make: "Honda", model: "Civic", year: "2022", isPrimary: true)
        let f1 = FillUp(date: today, distance: 100, distanceUnit: .miles, fuelAmount: 5, fuelUnit: .gallons, pricePerFuelAmount: 3, priceUnit: .dollars, notes: nil)
        f1.linkedStation = Station(.init(id: "1", name: "Costco", address: ""))
        let f2 = FillUp(date: today, distance: 100, distanceUnit: .miles, fuelAmount: 5, fuelUnit: .gallons, pricePerFuelAmount: 3, priceUnit: .dollars, notes: nil)
        f2.linkedStation = Station(.init(id: "2", name: "Costco Gas", address: ""))
        car.fillUps = [f1, f2]
        let e1 = VehicleEvent(vehicle: car, date: today, label: "Service 1")
        let v1 = ServiceVisit(); v1.shop = "Honda Inc."; e1.serviceVisit = v1
        let e2 = VehicleEvent(vehicle: car, date: today, label: "Service 2")
        let v2 = ServiceVisit(); v2.shop = "honda inc."; e2.serviceVisit = v2
        car.events = [e1, e2]
        XCTAssertEqual(VehicleQuestions.matchedBusinesses(in: "Spending at Costco Gas?", from: [car]), ["Costco Gas"])
        XCTAssertEqual(VehicleQuestions.matchedBusinesses(in: "Last visit at Honda Inc.?", from: [car]).count, 1)

        // B5e: zero-value fill-ups don't corrupt averageMPG / shortestTank / lowestPumpPrice
        let zeroCar = Vehicle(make: "Honda", model: "Fit", year: "2020", isPrimary: false)
        let zero = FillUp(date: today, distance: 0, distanceUnit: .miles, fuelAmount: 10, fuelUnit: .gallons, pricePerFuelAmount: 0, priceUnit: .dollars, notes: nil)
        let real = FillUp(date: today, distance: 300, distanceUnit: .miles, fuelAmount: 10, fuelUnit: .gallons, pricePerFuelAmount: Decimal(string: "3.25"), priceUnit: .dollars, notes: nil)
        zeroCar.fillUps = [zero, real]
        XCTAssertTrue(VehicleQuestions.answer(.init(lookup: .averageMPG), about: zeroCar).text.contains("30 MPG across 1 fill-up "))
        if case .fill(let lowestID) = VehicleQuestions.answer(.init(lookup: .lowestPumpPrice), about: zeroCar).source {
            XCTAssertEqual(lowestID, real.backupID)
        } else { XCTFail("Expected real fill-up for lowestPumpPrice") }
        if case .fill(let shortestID) = VehicleQuestions.answer(.init(lookup: .shortestTank), about: zeroCar).source {
            XCTAssertEqual(shortestID, real.backupID)
        } else { XCTFail("Expected real fill-up for shortestTank") }
    }

    func testPumpDisplayReaderPricePerGallonNotMisclassifiedAsGallons() {
        let original = [
            PumpDisplayReader.Line(text: "$3.499/GAL", bounds: CGRect(x: 0.10, y: 0.80, width: 0.25, height: 0.05)),
            PumpDisplayReader.Line(text: "GALLONS", bounds: CGRect(x: 0.10, y: 0.40, width: 0.18, height: 0.05)),
            PumpDisplayReader.Line(text: "10.000", bounds: CGRect(x: 0.30, y: 0.40, width: 0.20, height: 0.06)),
            PumpDisplayReader.Line(text: "SALE", bounds: CGRect(x: 0.10, y: 0.55, width: 0.15, height: 0.05)),
            PumpDisplayReader.Line(text: "34.99", bounds: CGRect(x: 0.30, y: 0.55, width: 0.20, height: 0.06))
        ]
        let supporting = [
            PumpDisplayReader.Line(text: "10.000", bounds: CGRect(x: 0.30, y: 0.40, width: 0.20, height: 0.06)),
            PumpDisplayReader.Line(text: "34.99", bounds: CGRect(x: 0.30, y: 0.55, width: 0.20, height: 0.06))
        ]
        let reading = PumpDisplayReader.interpret(original: original, supporting: supporting)
        XCTAssertEqual(reading?.gallons, Decimal(string: "10.000"))
        XCTAssertEqual(reading?.pricePerGallon, Decimal(string: "3.499"))
        XCTAssertEqual(reading?.isPriceEstimated, false)
    }

    func testServiceSheetReaderFixes() throws {
        func cell(_ text: String, x: CGFloat, y: CGFloat, w: CGFloat = 0.2, h: CGFloat = 0.02) -> ServiceSheetReader.Cell {
            ServiceSheetReader.Cell(text: text, box: CGRect(x: x, y: 1 - y - h / 2, width: w, height: h), slope: 0)
        }
        // B9a: "THIS AMOUNT 34.99" single-cell summary page + B9d negative credit
        let summaryPage = [
            cell("THIS AMOUNT 34.99", x: 0.5, y: 0.8),
            cell("TOTAL LINE A -$42.50", x: 0.4, y: 0.4),
            cell("A TIRE CREDIT", x: 0.1, y: 0.2),
            cell("a lowercase note in left margin", x: 0.1, y: 0.3)
        ]
        let reading = try ServiceSheetReader.read([summaryPage])
        XCTAssertEqual(reading.total, Decimal(string: "34.99"))
        XCTAssertEqual(reading.items.count, 1)
        XCTAssertEqual(reading.items.first?.price, Decimal(string: "-42.50"))

        // B9b: Multi-page split item keeps real title even when footer page comes first
        let page2Footer = [
            cell("TOTAL LINE", x: 0.45, y: 0.3, w: 0.12),
            cell("C:", x: 0.58, y: 0.3, w: 0.03),
            cell("149.00", x: 0.72, y: 0.3, w: 0.08)
        ]
        let page1Header = [
            cell("LINE OPCODE", x: 0.1, y: 0.15),
            cell("C SPARK PLUGS", x: 0.1, y: 0.25)
        ]
        let merged = try ServiceSheetReader.read([page2Footer, page1Header])
        XCTAssertEqual(merged.items.first?.name, "Spark Plugs")
        XCTAssertEqual(merged.items.first?.price, Decimal(string: "149.00"))

        // B9g: Duplicate checklist pages deduplicate introductory note
        let checklist = [cell("Multi-Point Inspection Checklist", x: 0.2, y: 0.1)]
        let checkReading = try ServiceSheetReader.read([checklist, checklist])
        XCTAssertEqual(checkReading.notes.count, 1)
    }

    @MainActor
    func testServiceVisitValidationAndDuplicateItemHealing() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: Schema(versionedSchema: CurrentVehicleSchema.self), configurations: config)
        let context = container.mainContext
        let car = Vehicle(make: "Honda", model: "Accord", year: "2023", isPrimary: true)
        context.insert(car)
        let event = VehicleEvent(date: .now, label: "Service")
        context.insert(event)
        event.vehicle = car

        // Invalid values should fail before attaching a ServiceVisit
        let bad = ServiceVisit.Values(odometerMiles: -10)
        XCTAssertThrowsError(try event.applyService(bad, in: context))
        XCTAssertNil(event.serviceVisit)

        // Duplicate ServiceItem IDs are healed on apply
        let sharedID = UUID()
        let good = ServiceVisit.Values(items: [.init(id: sharedID, name: "Oil change", price: 50, status: .performed)])
        try event.applyService(good, in: context)
        let duplicate = ServiceItem(id: sharedID)
        context.insert(duplicate)
        duplicate.visit = event.serviceVisit
        XCTAssertEqual(event.serviceVisit?.items?.count, 2)
        try event.applyService(good, in: context)
        try context.save()
        XCTAssertEqual(event.serviceVisit?.items?.count, 1)
    }

    @MainActor
    func testRestorePreviewOmitsEmptySeparatorsAndDeleteClearsDraft() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: Schema(versionedSchema: CurrentVehicleSchema.self), configurations: config)
        let context = container.mainContext
        let car = Vehicle(make: "Honda", model: "Civic", year: "2021", isPrimary: true)
        context.insert(car)
        let fill = FillUp(date: .now, distance: 300, distanceUnit: .miles, fuelAmount: 10, fuelUnit: .gallons,
                          pricePerFuelAmount: 3, priceUnit: .dollars, notes: "")
        context.insert(fill)
        fill.vehicle = car
        try context.save()

        let backup = try VehicleBackup(context: context)
        let emptyContainer = try ModelContainer(for: Schema(versionedSchema: CurrentVehicleSchema.self), configurations: config)
        let empty = try VehicleBackup(context: emptyContainer.mainContext)
        let preview = try RestorePreview(backup: backup, local: empty)
        let tankRow = try XCTUnwrap(preview.rows.first { if case .tank = $0.id { return true }; return false })
        XCTAssertFalse(tankRow.incoming.hasSuffix(" · "), tankRow.incoming)
        XCTAssertFalse(tankRow.incoming.contains(" ·  · "), tankRow.incoming)

        // M12: permanently deleting an archived vehicle clears its FillUpDraft
        FillUpDraft.write(FillUp.Values(distance: 123), for: car.id)
        XCTAssertTrue(FillUpDraft.stored.contains { $0.vehicleID == car.id })
        try car.apply(.archive, in: context)
        try car.apply(.permanentlyDelete, in: context)
        XCTAssertFalse(FillUpDraft.stored.contains { $0.vehicleID == car.id })
    }

    @MainActor
    func testStationPickerRecentStationsHandlesMoreThanFiveStationsAndDuplicates() {
        func makeFill(_ id: String?) -> FillUp {
            let fill = FillUp(date: .now, distance: 250, distanceUnit: .miles, fuelAmount: 10,
                              fuelUnit: .gallons, pricePerFuelAmount: 3, priceUnit: .dollars, notes: nil)
            if let id {
                fill.linkedStation = Station(GasStation(id: id, name: "Station \(id)", address: ""))
            }
            return fill
        }

        // Fewer than 5 distinct stations returns them in order (previously returned [] due to stateful lazy filter)
        let shortHistory = [makeFill("A"), makeFill("A"), makeFill("B")]
        XCTAssertEqual(StationPicker.recentStations(from: shortHistory).map(\.id), ["A", "B"])

        // 6+ distinct stations returns the first 5 without crashing (previously trapped in Range lowerBound <= upperBound)
        let longHistory = ["S1", "S2", "S1", nil, "S3", "S4", "S5", "S6", "S7"].map(makeFill)
        XCTAssertEqual(StationPicker.recentStations(from: longHistory).map(\.id), ["S1", "S2", "S3", "S4", "S5"])
    }
}
