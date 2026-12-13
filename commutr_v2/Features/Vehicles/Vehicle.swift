//
//  Vehicle.swift
//  commutr_v2
//
//  Created by Austin Webre on 11/14/23.
//

import Foundation
import SwiftData

@Model
final class Vehicle: Identifiable {
    var backupID: UUID?
    var make: String?
    var model: String?
    var year: String?
    var isPrimary: Bool?
    var archivedAt: Date?

    @Relationship(deleteRule: .cascade, inverse: \VehicleEvent.vehicle)
    var events: [VehicleEvent]?

    var historySummary: String {
        let entries = fillUps ?? []
        let count = entries.count == 1 ? "1 fill-up" : "\(entries.count) fill-ups"
        guard let latest = entries.compactMap(\.date).max() else { return count }
        return "\(count) · Latest \(latest.formatted(date: .abbreviated, time: .omitted))"
    }

    enum ArchiveAction {
        case archive, restore, permanentlyDelete
    }

    func apply(_ action: ArchiveAction, in context: ModelContext) throws {
        guard modelContext === context, !isDeleted else { return }
        // Preserve any other pending edits before starting this operation.
        try context.save()
        let deletedID = action == .permanentlyDelete ? id : nil
        switch action {
        case .archive:
            guard archivedAt == nil else { return }
            archivedAt = .now
            isPrimary = false
        case .restore:
            guard archivedAt != nil else { return }
            archivedAt = nil
        case .permanentlyDelete:
            guard archivedAt != nil else { return }
            context.delete(self)
        }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        if let deletedID {
            FillUpDraft.write(nil, for: deletedID)
        }
    }
    
    @Relationship(deleteRule: .cascade)
    var fillUps: [FillUp]?
    
    init(make: String?, model: String?, year: String?, isPrimary: Bool?){
        self.backupID = UUID()
        self.make = make
        self.model = model
        self.year = year
        self.isPrimary = isPrimary
        self.fillUps = []
    }
    
    func getName() -> String {
        [year, make, model]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func current(in vehicles: [Vehicle], savedIDData: Data? = UserDefaults.standard.data(forKey: "currentVehicleID")) -> Vehicle? {
        let active = vehicles.filter { $0.archivedAt == nil }
        let id = savedIDData.flatMap { try? JSONDecoder().decode(Vehicle.ID.self, from: $0) }
        return active.first { $0.id == id } ?? active.first { $0.isPrimary == true } ?? active.first
    }
}

@Model
final class VehicleEvent {
    @Relationship(deleteRule: .cascade, inverse: \ServiceVisit.event)
    var serviceVisit: ServiceVisit?
    var iconName: String?
    var icon: MarkerIcon { MarkerIcon(stored: iconName) }
    var eventID: UUID = UUID()
    var day: Int = 0
    var label: String = ""
    var vehicle: Vehicle?

    init(vehicle: Vehicle? = nil, date: Date, label: String, id: UUID = UUID(), iconName: String? = nil) {
        self.vehicle = vehicle
        self.day = Self.day(for: date)
        self.label = label
        self.eventID = id
        self.iconName = iconName
    }

    // Keep a calendar date stable across travel and daylight-saving changes.
    static func day(for date: Date) -> Int {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return parts.year! * 10_000 + parts.month! * 100 + parts.day!
    }

    static func date(for day: Int) -> Date? {
        guard (10101...99991231).contains(day) else { return nil }
        let parts = DateComponents(year: day / 10_000, month: day / 100 % 100, day: day % 100)
        guard let date = Calendar(identifier: .gregorian).date(from: parts), Self.day(for: date) == day else { return nil }
        return date
    }

    static func migrateLegacyMarkers(in context: ModelContext) throws {
        let labeled = try context.fetch(FetchDescriptor<FillUp>(predicate: #Predicate { $0.markerLabel != nil }))
        for tank in labeled {
            guard let date = tank.date, let vehicle = tank.vehicle, let label = tank.markerLabel else { continue }
            let id = tank.backupID ?? UUID()
            tank.backupID = id
            if try context.fetchCount(FetchDescriptor<VehicleEvent>(predicate: #Predicate { $0.eventID == id })) == 0 {
                let event = VehicleEvent(date: date, label: label, id: id)
                context.insert(event)
                event.vehicle = vehicle
            }
            tank.markerLabel = nil
        }
        if context.hasChanges { try context.save() }
    }
}
