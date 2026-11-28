//
//  Vehicle.swift
//  commutr_v2
//
//  Created by Austin Webre on 11/14/23.
//

import Foundation
import SwiftData

@Model
final class Vehicle : Identifiable {
    var backupID: UUID?
    var make: String?
    var model: String?
    var year: String?
    var isPrimary: Bool?
    var archivedAt: Date?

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
    
    public func getName() -> String {
        return "\(self.year ?? "") \(self.make ?? "") \(self.model ?? "")"
    }
}
