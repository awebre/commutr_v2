import Foundation
import FoundationModels

struct ServiceFact: Hashable {
    struct Item: Hashable {
        let name: String
        let status: ServiceItem.Status
        let price: Decimal?

        var description: String {
            "\(name) — \(status.rawValue)" + (price.map { ", " + $0.usd } ?? "")
        }
    }

    let id: UUID
    let vehicle: String
    let day: Int
    let title: String
    let shop: String
    let mileage: Decimal?
    let invoice: Decimal?
    let surcharge: Decimal?
    let items: [Item]

    init?(_ event: VehicleEvent) {
        guard let visit = event.serviceVisit, let car = event.vehicle,
              VehicleEvent.date(for: event.day) != nil else { return nil }
        id = event.eventID
        vehicle = car.getName().trimmingCharacters(in: .whitespaces)
        day = event.day
        title = event.label
        shop = visit.shop
        mileage = visit.odometerMiles
        invoice = visit.invoiceTotal
        surcharge = visit.cardSurcharge
        items = (visit.items ?? []).sorted { ($0.position, $0.itemID.uuidString) < ($1.position, $1.itemID.uuidString) }
            .map { Item(name: $0.name, status: $0.status, price: $0.price) }
    }

    var heading: String {
        [VehicleEvent.date(for: day)?.formatted(date: .abbreviated, time: .omitted), shop.isEmpty ? nil : shop,
         mileage.map { "\($0.formatted()) mi" }].compactMap { $0 }.joined(separator: " · ")
    }

    var visitTotal: String {
        guard let invoice else { return "No invoice total recorded." }
        if let surcharge, surcharge != 0 {
            return "Total paid \((invoice + surcharge).usd) (\(invoice.usd) invoice + \(surcharge.usd) card surcharge)."
        }
        return "Invoice total \(invoice.usd)."
    }
}

private extension Decimal {
    var usd: String { formatted(.currency(code: "USD")) }
}

struct VehicleAnswer {
    enum Source { case visit(UUID), fill(UUID), costs(start: Int, end: Int, category: OwnershipCosts.Category) }
    let text: String
    var source: Source?
}

struct VehicleQuestionPlan {
    enum Lookup: String { case service, lastPerformed, visitTotal, latestFill, spending, unresolvedDates, unsupported }
    var lookup: Lookup
    var topic = ""
    var start = 0
    var end = Int.max
    var previousVisit = false
    var category = "all"
}

@available(iOS 26.0, *)
@Generable
private struct ClassifiedVehicleQuestion {
    @Guide(description: "Choose one supported record lookup.", .anyOf(["service", "lastPerformed", "visitTotal", "latestFill", "fuelSpending", "serviceSpending", "combinedSpending", "unsupported"]))
    var lookup: String
    @Guide(description: "Copy the exact part or maintenance item named in the question. Return an empty string for whole visits, spending, and fill-ups. Never supply an example item.")
    var topic: String
    @Guide(description: "True only when referring to the previously shown visit.")
    var previousVisit: Bool
    @Guide(description: "Copy the explicit calendar phrase verbatim from the question (e.g. last month); empty for last service, that visit, or no calendar restriction.")
    var calendarPhrase: String
    @Guide(description: "Inclusive start for the calendar phrase as YYYYMMDD. Zero if none.")
    var startDay: Int
    @Guide(description: "Inclusive end as Gregorian YYYYMMDD, or 0 if unbounded.")
    var endDay: Int
}

enum VehicleQuestions {
    @MainActor
    static func ask(_ question: String, about vehicle: Vehicle, previous: UUID? = nil,
                    resolve: @MainActor (String, Vehicle, UUID?) async throws -> VehicleQuestionPlan? = resolveQuestion) async throws -> VehicleAnswer {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let plan = try await resolve(text, vehicle, previous) else {
            return VehicleAnswer(text: "Apple Intelligence is unavailable on this device. Check Apple Intelligence in Settings and try again.")
        }
        try Task.checkCancellation()
        return answer(plan, about: vehicle, previous: previous)
    }

    @MainActor
    private static func resolveQuestion(_ text: String, vehicle: Vehicle, previous: UUID?) async throws -> VehicleQuestionPlan? {
        if #available(iOS 26.0, *), SystemLanguageModel.default.availability == .available {
            do {
                return try await interpret(text, vehicleName: vehicle.getName(), hasPrevious: previous != nil)
            } catch {
                try Task.checkCancellation()
                guard let offline = simpleLookup(text, about: vehicle, previous: previous) else { throw error }
                return offline
            }
        }
        return simpleLookup(text, about: vehicle, previous: previous)
    }

    @available(iOS 26.0, *)
    static func interpret(_ text: String, vehicleName: String, hasPrevious: Bool) async throws -> VehicleQuestionPlan {
        let session = LanguageModelSession(instructions: """
            Select the operation which answers the question using the selected vehicle's saved records.
            Classify spending by what was purchased: fuelSpending for gas only, serviceSpending for maintenance only, combinedSpending for both or overall spending. Use latestFill only for one transaction.
            visitTotal: entire invoice for one service visit, with card fee. Omit topic for a whole visit.
            latestFill: details of a single fill-up.
            Money spent on gas during a month is fuelSpending. Fuel plus repairs across all history is combinedSpending.
            lastPerformed: "When did I replace my battery?" uses lastPerformed. WHEN a requested repair/replacement was last performed. Copy the named item into topic.
            service: work recorded at one visit, including its disposition. For a general service history question, leave topic empty.
            A follow-up about that same visit has previousVisit true. Otherwise it is false.
            Use unsupported for other vehicles, advice, estimates, comparisons or unsupported measurements.
            Use calendar dates only if explicitly requested. A vehicle's model year is never a date restriction.
            """)
        let today = Date.now
        let request = "Selected vehicle: \(vehicleName). Today (YYYYMMDD): \(VehicleEvent.day(for: today)). Prior visit available: \(hasPrevious).\nQuestion: \(text.prefix(1000))"
        let parsed = try await session.respond(to: request, generating: ClassifiedVehicleQuestion.self,
                                               options: GenerationOptions(samplingMode: .greedy)).content
        let phrase = parsed.calendarPhrase.trimmingCharacters(in: .whitespacesAndNewlines)
        let dated = !phrase.isEmpty && text.localizedStandardContains(phrase) && mentionsCalendar(phrase)
        let questionWithoutVehicleName = text.replacingOccurrences(of: vehicleName.trimmingCharacters(in: .whitespaces), with: "", options: .caseInsensitive)
        let period: ClosedRange<Int>
        if let relative = relativePeriod(in: questionWithoutVehicleName, today: today) {
            period = relative
        } else if dated, parsed.startDay != 0 || parsed.endDay != 0 {
            let start = parsed.startDay
            let end = parsed.endDay == 0 ? Int.max : parsed.endDay
            guard start <= end else { return VehicleQuestionPlan(lookup: .unresolvedDates) }
            period = start...end
        } else if mentionsCalendar(questionWithoutVehicleName) {
            return VehicleQuestionPlan(lookup: .unresolvedDates)
        } else {
            period = 0...Int.max
        }
        let lookup: VehicleQuestionPlan.Lookup
        let category: String
        switch parsed.lookup {
        case "fuelSpending": (lookup, category) = (.spending, "fuel")
        case "serviceSpending": (lookup, category) = (.spending, "service")
        case "combinedSpending": (lookup, category) = (.spending, "all")
        default: (lookup, category) = (VehicleQuestionPlan.Lookup(rawValue: parsed.lookup) ?? .unsupported, "all")
        }
        // A spending lookup must retain both categories when the question explicitly joins them.
        let fuel = #"(?:fuel|gas|gasoline|fill[- ]?ups?)"#
        let service = #"(?:service|maintenance|repairs?)"#
        let both = #"\b(?:\#(fuel)\s*(?:and|plus|&)\s*\#(service)|\#(service)\s*(?:and|plus|&)\s*\#(fuel))\b"#
        let combined = lookup == .spending && text.range(of: both, options: [.regularExpression, .caseInsensitive]) != nil
        return VehicleQuestionPlan(lookup: lookup, topic: lookup == .visitTotal && parsed.previousVisit ? "" : parsed.topic,
                                   start: period.lowerBound, end: period.upperBound,
                                   previousVisit: parsed.previousVisit, category: combined ? "all" : category)
    }

    // Resolve a single named period from the user's words. More specific or compound
    // ranges (such as "March this year" or "before last month") need the full date parser.
    static func relativePeriod(in question: String, today: Date) -> ClosedRange<Int>? {
        let text = question.lowercased()
        let namedPeriod = #"\b(?:(?:this|last|previous)\s+(?:calendar\s+)?(?:month|year)|(?:year|month)[ -]to[ -]date|ytd|mtd)\b"#
        guard let match = text.range(of: namedPeriod, options: .regularExpression) else { return nil }
        let remainder = text.replacingCharacters(in: match, with: " ")
        let modifier = #"\b(before|after|since|until|between|except|excluding|outside|not|prior|earlier|later|half|quarter|first|end|start|beginning|week|days?|through)\b"#
        guard remainder.range(of: namedPeriod, options: .regularExpression) == nil,
              !mentionsCalendar(remainder),
              remainder.range(of: modifier, options: .regularExpression) == nil else { return nil }

        let phrase = text[match]
        let component: Calendar.Component = phrase.contains("year") || phrase == "ytd" ? .year : .month
        let calendar = Calendar(identifier: .gregorian)
        guard let start = calendar.dateInterval(of: component, for: today)?.start else { return nil }
        if phrase.hasPrefix("last") || phrase.hasPrefix("previous") {
            guard let prior = calendar.date(byAdding: component, value: -1, to: start),
                  let end = calendar.date(byAdding: .day, value: -1, to: start) else { return nil }
            return VehicleEvent.day(for: prior)...VehicleEvent.day(for: end)
        }
        return VehicleEvent.day(for: start)...VehicleEvent.day(for: today)
    }

    private static func mentionsCalendar(_ text: String) -> Bool {
        text.range(of: #"(?i)\b(today|yesterday|(?:this|last|past|previous)\s+(?:\d+\s+)?(?:days?|weeks?|months?|years?)|jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?|(?:19|20)\d{2}|\d{1,2}[/.-]\d{1,2})\b"#, options: .regularExpression) != nil
    }

    // When Apple Intelligence cannot generate, support simple, unqualified service lookups.
    // Match the entire question so an unrecognized date, vehicle, or price qualifier isn't silently discarded.
    private static func simpleLookup(_ question: String, about car: Vehicle, previous: UUID?) -> VehicleQuestionPlan? {
        var text = question.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        for name in [car.getName(), car.model ?? ""].map({ $0.lowercased().trimmingCharacters(in: .whitespaces) }) where !name.isEmpty {
            for prefix in [" on my ", " on the ", " on "] where text.hasSuffix(prefix + name) {
                text.removeLast(prefix.count + name.count)
            }
        }
        if previous != nil, ["how much did that visit cost", "how much did that visit cost with the card fee"].contains(text) {
            return VehicleQuestionPlan(lookup: .visitTotal, previousVisit: true)
        }
        guard !mentionsCalendar(text) else { return nil }
        let prefixes = ["when did i last replace ", "when did i replace ", "did the shop replace ", "did they replace "]
        guard let prefix = prefixes.first(where: { text.hasPrefix($0) }) else { return nil }
        var topic = String(text.dropFirst(prefix.count))
        let followUp = topic.hasSuffix(" too") && previous != nil
        if topic.hasSuffix(" too") { topic.removeLast(4) }
        for article in ["my ", "the "] where topic.hasPrefix(article) { topic.removeFirst(article.count) }
        guard !topic.isEmpty else { return nil }
        return VehicleQuestionPlan(lookup: prefix.hasPrefix("when") ? .lastPerformed : .service, topic: topic, previousVisit: followUp)
    }

    static func answer(_ plan: VehicleQuestionPlan, about car: Vehicle, previous: UUID? = nil) -> VehicleAnswer {
        guard (plan.start == 0 || VehicleEvent.date(for: plan.start) != nil),
              (plan.end == .max || VehicleEvent.date(for: plan.end) != nil), plan.start <= plan.end else {
            return VehicleAnswer(text: "I couldn’t resolve that date range. Try giving the start and end dates.")
        }
        let period = plan.start...plan.end
        switch plan.lookup {
        case .service, .lastPerformed, .visitTotal:
            let topic = plan.topic.trimmingCharacters(in: .whitespacesAndNewlines)
            let ignored = ["my", "the", "a", "an", "replace", "replaced"]
            let words = topic.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                .map(String.init).filter { !ignored.contains($0) }
            func matches(_ name: String) -> Bool {
                (topic.isEmpty || !words.isEmpty) && words.allSatisfy { word in
                    name.localizedStandardContains(word.count > 3 && word.hasSuffix("s") ? String(word.dropLast()) : word)
                }
            }
            let visits = (car.events ?? []).compactMap(ServiceFact.init).filter {
                period.contains($0.day) && (!plan.previousVisit || $0.id == previous)
            }.sorted { ($0.day, $0.id.uuidString) > ($1.day, $1.id.uuidString) }
            var latestUnconfirmed: VehicleAnswer?
            for visit in visits {
                let rows = visit.items.filter { matches($0.name) }
                guard topic.isEmpty || !rows.isEmpty || matches(visit.title) else { continue }
                if plan.lookup == .lastPerformed {
                    let completed = rows.filter { $0.status == .performed }
                    if !completed.isEmpty {
                        return VehicleAnswer(text: ([visit.heading] + completed.map(\.description)).joined(separator: "\n"), source: .visit(visit.id))
                    }
                    if latestUnconfirmed == nil {
                        latestUnconfirmed = VehicleAnswer(text: (["No completed \(topic) service found.", visit.heading] + rows.map(\.description)).joined(separator: "\n"),
                                                          source: .visit(visit.id))
                    }
                    continue
                }
                let details = plan.lookup == .visitTotal ? [visit.visitTotal] :
                    (rows.isEmpty ? [visit.title] : rows.map(\.description))
                return VehicleAnswer(text: ([visit.heading] + details).joined(separator: "\n"), source: .visit(visit.id))
            }
            if let latestUnconfirmed { return latestUnconfirmed }
            return VehicleAnswer(text: topic.isEmpty ? "No matching service visit recorded." : "No matching service record for “\(topic)”.")
        case .latestFill:
            let tanks = (car.fillUps ?? []).filter { $0.date.map { period.contains(VehicleEvent.day(for: $0)) } ?? false }
            guard let tank = tanks.max(by: { ($0.date!, $0.backupID?.uuidString ?? "") < ($1.date!, $1.backupID?.uuidString ?? "") }),
                  let date = tank.date else { return VehicleAnswer(text: "No fill-up recorded for that period.") }
            var lines = [date.formatted(date: .abbreviated, time: .omitted)]
            if let station = tank.linkedStation { lines.append(station.name) }
            if let volume = tank.fuelAmount { lines.append("\(volume.formatted()) \(tank.fuelUnit == .liters ? "L" : "gal")") }
            if let distance = tank.distance { lines.append("\(distance.formatted()) \(tank.distanceUnit == .kilometers ? "km" : "mi")") }
            if tank.fuelAmount != nil, tank.pricePerFuelAmount != nil { lines.append(tank.total.usd) }
            return VehicleAnswer(text: lines.joined(separator: " · "), source: tank.backupID.map(VehicleAnswer.Source.fill))
        case .spending:
            let category = OwnershipCosts.Category(rawValue: plan.category) ?? .all
            let costs = OwnershipCosts(vehicle: car, trackingFrom: plan.start, through: plan.end, category: category)
            let dates = [VehicleEvent.date(for: plan.start).map { "from " + $0.formatted(date: .abbreviated, time: .omitted) },
                         VehicleEvent.date(for: plan.end).map { "through " + $0.formatted(date: .abbreviated, time: .omitted) }].compactMap { $0 }
            let scope = dates.isEmpty ? "across all records" : dates.joined(separator: " ")
            guard !costs.days.isEmpty else { return VehicleAnswer(text: "No priced entries \(scope).") }
            let total: String
            switch plan.category {
            case "fuel": total = "\(costs.fuel.usd) recorded for fuel"
            case "service": total = "\(costs.service.usd) recorded for service"
            default: total = "\(costs.total.usd) recorded (\(costs.fuel.usd) fuel and \(costs.service.usd) service)"
            }
            return VehicleAnswer(text: "\(total) \(scope)." + (costs.unpriced == 0 ? "" : " Excluded \(costs.unpriced) unpriced entries."), source: .costs(start: plan.start, end: plan.end, category: category))
        case .unresolvedDates:
            return VehicleAnswer(text: "I couldn’t resolve that date range. Try giving the start and end dates.")
        case .unsupported:
            return VehicleAnswer(text: "I can look up service work, invoice totals, recorded spending, and your latest fill-up for this vehicle.")
        }
    }
}
