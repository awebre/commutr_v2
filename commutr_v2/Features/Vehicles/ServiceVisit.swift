import Foundation
import SwiftData

@Model
final class ServiceVisit {
    var event: VehicleEvent?
    var shop = ""
    var notes = ""
    var odometerMiles: Decimal?
    var invoiceTotal: Decimal?
    var tax: Decimal?
    var cardSurcharge: Decimal?
    var showOnCharts = false
    var invoiceName: String?
    @Attribute(.externalStorage) var invoiceData: Data?
    @Relationship(deleteRule: .cascade, inverse: \ServiceItem.visit)
    var items: [ServiceItem]?

    init() {}

    struct Values: Codable, Equatable {
        var shop = ""
        var notes = ""
        var odometerMiles: Decimal?
        var invoiceTotal: Decimal?
        var tax: Decimal?
        var cardSurcharge: Decimal?
        var showOnCharts = false
        var invoiceName: String?
        var invoiceData: Data?
        var items: [ServiceItem.Values] = []

        func validate() throws {
            guard (cardSurcharge ?? 0) >= 0 else { throw BackupProblem("Card surcharge must be zero or greater.") }
            guard Set(items.map(\.id)).count == items.count,
                  items.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  (odometerMiles ?? 0) >= 0, (invoiceData == nil) == (invoiceName == nil) else {
                throw BackupProblem("Check the service descriptions, odometer, and invoice.")
            }
        }
    }

    var values: Values {
        Values(shop: shop, notes: notes, odometerMiles: odometerMiles, invoiceTotal: invoiceTotal,
               tax: tax, cardSurcharge: cardSurcharge, showOnCharts: showOnCharts, invoiceName: invoiceName, invoiceData: invoiceData,
               items: (items ?? []).sorted {
                   ($0.position, $0.itemID.uuidString) < ($1.position, $1.itemID.uuidString)
               }.map { .init(id: $0.itemID, name: $0.name, price: $0.price, status: $0.status) })
    }

    func apply(_ value: Values, in context: ModelContext) throws {
        try value.validate()
        shop = value.shop
        notes = value.notes
        odometerMiles = value.odometerMiles
        invoiceTotal = value.invoiceTotal
        tax = value.tax
        cardSurcharge = value.cardSurcharge
        showOnCharts = value.showOnCharts
        invoiceName = value.invoiceName
        invoiceData = value.invoiceData
        let existing = items ?? []
        let retained = Set(value.items.map(\.id))
        var kept: [UUID: ServiceItem] = [:]
        for item in existing {
            if retained.contains(item.itemID), kept[item.itemID] == nil {
                kept[item.itemID] = item
            } else {
                item.visit = nil
                context.delete(item)
            }
        }
        for (index, row) in value.items.enumerated() {
            let item: ServiceItem
            if let found = kept[row.id] {
                item = found
            } else {
                item = ServiceItem(id: row.id)
                context.insert(item)
                item.visit = self
            }
            item.position = index
            item.name = row.name
            item.price = row.price
            item.status = row.status
        }
    }
}

@Model
final class ServiceItem {
    var itemID: UUID = UUID()
    var position = 0
    var name = ""
    var price: Decimal?
    var disposition = "Performed"
    var status: Status {
        get { Status(rawValue: disposition) ?? .performed }
        set { disposition = newValue.rawValue }
    }
    enum Status: String, Codable, CaseIterable {
        case performed = "Performed", recommended = "Recommended", declined = "Declined"
        case ordered = "Parts ordered", notPerformed = "Not performed", unconfirmed = "Needs review"
    }
    var visit: ServiceVisit?
    init(id: UUID) { itemID = id }

    struct Values: Codable, Equatable, Identifiable {
        var id = UUID()
        var name = ""
        var price: Decimal?
        var status: Status = .performed
    }
}

extension VehicleEvent {
    func applyService(_ values: ServiceVisit.Values?, in context: ModelContext) throws {
        if let values {
            try values.validate()
            let visit = serviceVisit ?? ServiceVisit()
            if visit.modelContext == nil { context.insert(visit) }
            serviceVisit = visit
            try visit.apply(values, in: context)
        } else if let visit = serviceVisit {
            serviceVisit = nil
            context.delete(visit)
        }
    }
}
