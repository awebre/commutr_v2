import Foundation
import FoundationModels

private struct Corpus: Decodable {
    struct Car: Decodable {
        struct Tank: Decodable {
            let id: String, day: Int, miles: Decimal, gallons: Decimal
            let unitPrice: Decimal?, station: String?
        }
        struct Visit: Decodable {
            struct Item: Decodable { let name: String, status: ServiceItem.Status, price: Decimal? }
            let id: String, day: Int, title: String, shop: String
            let mileage: Decimal?, invoice: Decimal?, surcharge: Decimal?, items: [Item]
        }
        let id: String, year: String, make: String, model: String, fillUps: [Tank], visits: [Visit]
    }
    struct Query: Decodable { let id: String, split: String, question: String, vehicle: String, previousVisit: String? }
    let referenceDay: Int, vehicles: [Car], cases: [Query]
}

@main struct Runner {
    @MainActor static func main() async throws {
        let args = CommandLine.arguments
        guard args.count == 3, SystemLanguageModel.default.availability == .available else {
            throw BackupProblem("Pass a corpus and split on a Mac with Apple Intelligence available.")
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: args[1]))
        let corpus = try JSONDecoder().decode(Corpus.self, from: data)
        var cars: [String: Vehicle] = [:], ids: [String: UUID] = [:]
        for sample in corpus.vehicles {
            let car = Vehicle(make: sample.make, model: sample.model, year: sample.year, isPrimary: false)
            cars[sample.id] = car
            car.fillUps = sample.fillUps.map { row in
                let tank = FillUp(date: VehicleEvent.date(for: row.day)!, distance: row.miles, distanceUnit: .miles,
                                  fuelAmount: row.gallons, fuelUnit: .gallons, pricePerFuelAmount: row.unitPrice,
                                  priceUnit: .dollars, notes: nil)
                ids[row.id] = tank.backupID
                if let name = row.station { tank.linkedStation = Station(.init(id: name, name: name, address: "")) }
                return tank
            }
            car.events = sample.visits.map { row in
                let event = VehicleEvent(vehicle: car, date: VehicleEvent.date(for: row.day)!, label: row.title)
                ids[row.id] = event.eventID
                let visit = ServiceVisit()
                visit.shop = row.shop
                visit.odometerMiles = row.mileage
                visit.invoiceTotal = row.invoice
                visit.cardSurcharge = row.surcharge
                visit.items = row.items.enumerated().map { index, entry in
                    let item = ServiceItem(id: UUID())
                    item.name = entry.name
                    item.price = entry.price
                    item.status = entry.status
                    item.position = index
                    return item
                }
                event.serviceVisit = visit
                return event
            }
        }
        let keys = Dictionary(uniqueKeysWithValues: ids.map { ($1, $0) })
        for query in corpus.cases where query.split == args[2] {
            var result: [String: Any] = ["id": query.id, "source": "none"]
            do {
                let interpret: @MainActor (String, Vehicle, UUID?) async throws -> VehicleQuestionPlan? = { text, car, previous in
                    let p = try await VehicleQuestions.interpret(text, vehicleName: car.getName(), hasPrevious: previous != nil,
                                                                 today: VehicleEvent.date(for: corpus.referenceDay)!)
                    result["lookup"] = p.lookup.rawValue
                    result["topic"] = p.topic
                    return p
                }
                let selected = cars[query.vehicle]!
                let previous = query.previousVisit.flatMap { ids[$0] }
                #if BASELINE
                let answer = try await VehicleQuestions.ask(query.question, about: selected, previous: previous, resolve: interpret)
                #else
                let answer = try await VehicleQuestions.ask(query.question, garage: corpus.vehicles.compactMap { cars[$0.id] },
                                                            selection: [selected], previous: previous, resolve: interpret)
                result["vehicles"] = cars.filter { answer.vehicleIDs.contains($0.value.id) }.keys.sorted()
                #endif
                result["text"] = answer.text
                switch answer.source {
                case .visit(let id), .fill(let id): result["source"] = keys[id]!
                #if BASELINE
                case .costs(let start, let end, let category):
                    result["source"] = "costs"
                    result["startDay"] = start
                    result["endDay"] = end
                    result["category"] = category.rawValue
                #else
                case .costs(let start, let end, let category, let place):
                    result["place"] = place
                    result["source"] = "costs"
                    result["startDay"] = start
                    result["endDay"] = end
                    result["category"] = category.rawValue
                #endif
                case nil: break
                }
            } catch { result["error"] = String(describing: error) }
            FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: result))
            FileHandle.standardOutput.write(Data([10]))
        }
    }
}
