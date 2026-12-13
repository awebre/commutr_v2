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
        vehicle = car.getName()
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
    enum Source { case visit(UUID), fill(UUID), costs(start: Int, end: Int, category: OwnershipCosts.Category, place: String? = nil) }
    let text: String
    var source: Source?
    var vehicleIDs: [Vehicle.ID] = []
    var scopeLabel = ""
}

struct VehicleQuestionPlan {
    enum Lookup: String {
        case service, lastPerformed, visitTotal, latestFill, spending
        case fillCount, totalMiles, totalGallons, lowestPumpPrice, highestPumpPrice, averageMPG, longestTank, shortestTank
        case clarify, unresolvedDates, unsupported
    }
    var lookup: Lookup
    var topic = ""
    var start = 0
    var end = Int.max
    var previousVisit = false
    var category = "all"
    var itemStatus: ServiceItem.Status?
    var latestVisitOnly = false
    var place: String?
}

@available(iOS 26.0, *)
@Generable
private struct ClassifiedVehicleQuestion {
    @Guide(description: "Choose one supported record lookup.", .anyOf(["service", "lastPerformed", "visitTotal", "latestFill", "fuelSpending", "serviceSpending", "combinedSpending", "fillCount", "totalMiles", "totalGallons", "averageMPG", "lowestPumpPrice", "highestPumpPrice", "longestTank", "shortestTank", "clarify", "unsupported"]))
    var lookup: String
    @Guide(description: "Copy the exact part or maintenance item named in the question. Return an empty string for whole visits, spending, and fill-ups. Never supply an example item.")
    var topic: String
    @Guide(description: "Copy an explicitly named business (shop or fuel station) verbatim. Empty when no business name was supplied.")
    var placeName: String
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
        try await ask(question, vehicles: [vehicle], previous: previous, resolve: resolve)
    }

    // Capture scope per answer so changing the chat selection cannot redirect its evidence links.
    @MainActor
    static func ask(_ question: String, garage: [Vehicle], selection: [Vehicle], previous: UUID? = nil,
                    resolve: @MainActor (String, Vehicle, UUID?) async throws -> VehicleQuestionPlan? = resolveQuestion) async throws -> VehicleAnswer {
        let scoped = VehicleQuestionScope(question, garage: garage, selection: selection)
        if let clarification = scoped.clarification { return VehicleAnswer(text: clarification) }
        let prior = previous.flatMap { id in scoped.vehicles.contains { $0.events?.contains { $0.eventID == id } == true } ? id : nil }
        return try await ask(scoped.question, vehicles: scoped.vehicles, previous: prior, resolve: resolve)
    }

    @MainActor
    private static func ask(_ question: String, vehicles: [Vehicle], previous: UUID?,
                            resolve: @MainActor (String, Vehicle, UUID?) async throws -> VehicleQuestionPlan?) async throws -> VehicleAnswer {
        guard let vehicle = vehicles.first else { return VehicleAnswer(text: "Choose a saved vehicle first.") }
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var plan = try await resolve(text, vehicle, previous) else {
            return VehicleAnswer(text: "Apple Intelligence is unavailable on this device. Check Apple Intelligence in Settings and try again.")
        }
        try Task.checkCancellation()
        let named = matchedBusinesses(in: text, from: vehicles)
        if named.count > 1 { return answer(.init(lookup: .clarify), about: vehicle) }
        if let place = named.first { plan.place = place }
        if plan.lookup == .visitTotal && plan.topic.isEmpty && !plan.previousVisit {
            // An invoice can be identified by its work even when its date or shop is absent.
            let queried = itemWords(text)
            let items = vehicles.flatMap { $0.events ?? [] }.flatMap { $0.serviceVisit?.items ?? [] }
            let matched = items.map { itemWords($0.name).intersection(queried) }.filter { !$0.isEmpty }
            if let best = matched.max(by: { $0.count < $1.count }),
               matched.allSatisfy({ $0.isSubset(of: best) }) {
                plan.topic = best.sorted().joined(separator: " ")
            }
        }
        var result = answer(plan, vehicles: vehicles, previous: previous)
        result.vehicleIDs = vehicles.map(\.id)
        result.scopeLabel = vehicles.map { $0.getName() }.joined(separator: ", ")
        return result
    }

    static func matchedBusinesses(in text: String, from vehicles: [Vehicle]) -> [String] {
        var uniqueByLower: [String: String] = [:]
        for car in vehicles {
            for name in (car.fillUps ?? []).compactMap({ $0.linkedStation?.name }) + (car.events ?? []).compactMap({ $0.serviceVisit?.shop }) {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let key = trimmed.lowercased()
                if uniqueByLower[key] == nil { uniqueByLower[key] = trimmed }
            }
        }
        var matches: [(name: String, range: Range<String.Index>)] = []
        for business in uniqueByLower.values {
            let pattern = #"(?<![\p{L}\d])"# + NSRegularExpression.escapedPattern(for: business) + #"(?![\p{L}\d])"#
            if let range = text.range(of: pattern, options: [.caseInsensitive, .regularExpression]) {
                matches.append((business, range))
            }
        }
        // Prefer the more specific name when one business name is contained inside another (e.g. "Costco" vs "Costco Gas").
        let maximal = matches.filter { candidate in
            !matches.contains { other in
                other.name != candidate.name &&
                other.range.lowerBound <= candidate.range.lowerBound &&
                other.range.upperBound >= candidate.range.upperBound
            }
        }
        return maximal.map(\.name)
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
    static func interpret(_ text: String, vehicleName: String, hasPrevious: Bool, today: Date = .now) async throws -> VehicleQuestionPlan {
        let session = LanguageModelSession(instructions: """
            Select the operation which answers the question using the selected vehicle's saved records.
            Choose the scope first. A single tank (including its price, MPG or location) is latestFill. An entire single invoice or card fee is visitTotal. A particular service line, including its price, is service. A question asking for the last completed instance of work is lastPerformed.
            For money summed over records, use fuelSpending for fuel purchases, serviceSpending for shop bills including fees, or combinedSpending for both. A time period alone does not identify a single transaction.
            For fill-up statistics choose fillCount, totalMiles (trip distances), totalGallons, averageMPG (fuel economy), lowestPumpPrice or highestPumpPrice (an extreme recorded unit price), longestTank or shortestTank (extreme trip distance).
            service can retrieve the shop, odometer, or work and status from a visit. Topic is only the maintenance component or operation, never words like visit, cost, card, mileage, or parts ordered. Leave it empty if no particular component is named.
            For a reference to a previously shown shop visit set previousVisit true. If a reference needs missing context choose clarify.
            Use unsupported for predictions, live market data, warranty coverage, purchase price, advice, comparisons, other vehicles, or facts outside these records.
            Use calendar dates only if explicitly requested. A vehicle's model year is never a date restriction.
            """)
        let request = "Selected vehicle: \(vehicleName). Today (YYYYMMDD): \(VehicleEvent.day(for: today)). Prior visit available: \(hasPrevious).\nQuestion: \(text.prefix(1000))"
        let parsed = try await session.respond(to: request, generating: ClassifiedVehicleQuestion.self,
                                               options: GenerationOptions(samplingMode: .greedy)).content
        let questionWithoutVehicleName = text.replacingOccurrences(of: vehicleName.trimmingCharacters(in: .whitespaces), with: "", options: .caseInsensitive)
        let rolling = rollingInterval.firstMatch(in: questionWithoutVehicleName, range: NSRange(questionWithoutVehicleName.startIndex..., in: questionWithoutVehicleName))
        guard let period = resolvePeriod(in: text, withoutVehicle: questionWithoutVehicleName, rolling: rolling,
                                         calendarPhrase: parsed.calendarPhrase, startDay: parsed.startDay, endDay: parsed.endDay, today: today) else {
            return VehicleQuestionPlan(lookup: .unresolvedDates)
        }
        return buildPlan(from: parsed, text: text, vehicleName: vehicleName, withoutVehicle: questionWithoutVehicleName,
                         rolling: rolling, period: period, hasPrevious: hasPrevious)
    }

    private static func resolvePeriod(in text: String, withoutVehicle: String, rolling: NSTextCheckingResult?,
                                      calendarPhrase: String, startDay: Int, endDay: Int, today: Date) -> ClosedRange<Int>? {
        if let rolling {
            return rollingPeriod(in: withoutVehicle, match: rolling, today: today)
        }
        if let relative = explicitPeriod(in: withoutVehicle, today: today) ?? relativePeriod(in: withoutVehicle, today: today) ?? namedMonth(in: withoutVehicle, today: today) {
            return relative
        }
        let phrase = calendarPhrase.trimmingCharacters(in: .whitespacesAndNewlines)
        let dated = !phrase.isEmpty && text.localizedStandardContains(phrase) && mentionsCalendar(phrase)
        if dated, startDay != 0 || endDay != 0 {
            let start = startDay
            let end = endDay == 0 ? Int.max : endDay
            guard start <= end else { return nil }
            return start...end
        }
        if mentionsCalendar(withoutVehicle) { return nil }
        return 0...Int.max
    }

    @available(iOS 26.0, *)
    private static func buildPlan(from parsed: ClassifiedVehicleQuestion, text: String, vehicleName: String,
                                  withoutVehicle: String, rolling: NSTextCheckingResult?,
                                  period: ClosedRange<Int>, hasPrevious: Bool) -> VehicleQuestionPlan {
        var lookup: VehicleQuestionPlan.Lookup
        let category: String
        switch parsed.lookup {
        case "fuelSpending": (lookup, category) = (.spending, "fuel")
        case "serviceSpending": (lookup, category) = (.spending, "service")
        case "combinedSpending": (lookup, category) = (.spending, "all")
        default: (lookup, category) = (VehicleQuestionPlan.Lookup(rawValue: parsed.lookup) ?? .unsupported, "all")
        }
        func has(_ pattern: String) -> Bool {
            text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
        let asksForLiveValue = has(#"\b(current(?:ly)?|right (?:this |at this )?(?:minute|moment)|right now|now|remaining)\b"#)
        let historical = has(#"\b(last|latest|recorded|logged|saved|service visit)\b"#)
        let asksForPerson = has(#"\b(who|which (?:technician|mechanic|employee)|name of the (?:technician|mechanic))\b"#)
        let identity = has(#"\b(card|account|routing|policy) (?:number|digits)|\blast four\b"#)
        if identity || asksForPerson || (asksForLiveValue && !historical && has(#"\b(odometer|fuel level|pressure|temperature)\b"#)) {
            return .init(lookup: .unsupported)
        }
        let comparative = has(#"\b(cheaper|more expensive|better|worse|more|less) than (?:before|then|that|previously)\b"#)
        if comparative && !hasPrevious { return .init(lookup: .clarify) }
        // These attributes aren't captured by the vehicle ledger. A model-proposed
        // lookup of a nearby record cannot provide evidence for them.
        let fuelReading = has(#"\b(fuel|gas(?:oline)?|gallons?|tank)\b"#)
        let inventory = has(#"\b(remaining|left|still in|in (?:my|the) tank)\b"#) ||
            (asksForLiveValue && has(#"\bhow much (?:fuel|gas(?:oline)?) (?:is|do I have)\b"#))
        if fuelReading && inventory { return .init(lookup: .unsupported) }
        if has(#"\b(warrant(?:y|ies)|viscosity|live prices?|market value|insurance premium|loan balance|purchase price)\b"#) || (has(#"\b(price|cost|cheap\w*)\b"#) && has(#"\b(nearby|nearest|right now|live)\b"#)) {
            return VehicleQuestionPlan(lookup: .unsupported)
        }
        let fuel = has(#"\b(fuel|gas|gasoline|petrol|pump|fill[- ]?ups?)\b"#)
        let shop = has(#"\b(services?|servicing|maintenance|repairs?|garages?|shops?|mechanics?)\b"#)
        let economic = has(#"\b(spend|spent|spending|expenditure|set me back|outlay|bills?|budget)\b"#)
        let explicitPeriod = period.lowerBound != 0 || period.upperBound != .max
        if economic && explicitPeriod && (fuel || shop) &&
            !has(#"\b(last|latest|recent|that|one) (?:service|visit|tank|fill[- ]?up)|\b(each|per|most|least|average|typical)\b"#) {
            lookup = .spending
        }
        lookup = refineFuelLookup(lookup, in: text)
        // An unqualified pronoun needs a prior visit. In "what did it cost to
        // repair ...", the rest of the sentence supplies the missing referent.
        let pronounOnly = has(#"\b(?:did (?:it|that) cost|(?:pay|paid|spend|spent) (?:for|on) (?:it|that)|was (?:it|that) (?:cheaper|more expensive|better|worse))[ ?.!,]*$"#)
        let demonstrative = has(#"\bthat (?:one|visit|bill|service)\b"#) &&
            !has(#"\b(last|latest|recent|repairs?|replac\w*|fill|oil|fuel|gas)\b"#)
        if !hasPrevious && (pronounOnly || demonstrative) { return .init(lookup: .clarify) }
        // Use explicit purchase categories to constrain a model-proposed spending sum.
        let generalSpending = rolling.map { match in
            let subject = (withoutVehicle as NSString).replacingCharacters(in: match.range, with: "")
            return subject.range(of: #"^\s*(?:(?:how much|what) (?:did I spend|have I spent)|(?:my |total )?spending)\s*(?:(?:for|over|in|during) )?(?:the )?[\s?!.,]*$"#,
                                 options: [.regularExpression, .caseInsensitive]) != nil
        } ?? false
        if generalSpending { lookup = .spending }
        var purchase = generalSpending ? "all" : category
        if lookup == .spending {
            if fuel != shop { purchase = fuel ? "fuel" : "service" }
            if fuel && shop && !has(#"\b(except|excluding|only|without|not)\b"#) { purchase = "all" }
        }
        let status: ServiceItem.Status?
        if has(#"\b(declin(?:e|ed)|turn(?:ed)? down)\b"#) { status = .declined }
        else if has(#"(?<!\bin\s)\b(order(?:ed)?|on order|backordered)\b"#) { status = .ordered }
        else if has(#"\b(recommended|suggested)\b"#) { status = .recommended }
        else { status = nil }
        let asksWhen = has(#"\b(when|what date|how long ago)\b"#)
        let completedWork = has(#"\b(replac(?:e|ed)|chang(?:e|ed)|rotat(?:e|ed)|install(?:ed)?|fix(?:ed)?|repair(?:ed)?|perform(?:ed)?|done)\b"#)
        if lookup == .service && status == nil && asksWhen && completedWork { lookup = .lastPerformed }
        var topic = parsed.topic
        let topicIsExplicit = !topic.isEmpty && text.localizedStandardContains(topic)
        let wholeInvoice = lookup == .visitTotal && (parsed.previousVisit || !topicIsExplicit ||
            topic.range(of: #"\b(visit|service|fee|surcharge|invoice|total)\b"#, options: [.regularExpression, .caseInsensitive]) != nil)
        if wholeInvoice || (lookup == .service && (
            has(#"\b(odometer|mileage)\b"#) ||
            (status != nil && has(#"\b(which|what)\s+(?:parts?|items?|work|did I)\b"#)))) {
            topic = ""
        }
        let latestVisit = has(#"\b(last|latest|most recent)\s+(?:shop |service )?(?:visit|service|appointment)\b"#)
        let place = parsed.placeName.trimmingCharacters(in: .whitespacesAndNewlines)
        let genericPlaces = ["shop", "the shop", "garage", "the garage", "station", "the station", "pump", "the pump", "gas station"]
        let vehicleWords = vehicleName.lowercased().split(separator: " ").map(String.init)
        let isVehicle = !place.isEmpty && place.lowercased().split(separator: " ").allSatisfy { vehicleWords.contains(String($0)) }
        let explicitPlace = !place.isEmpty && !isVehicle && !genericPlaces.contains(place.lowercased()) &&
            text.localizedStandardContains(place)
        return VehicleQuestionPlan(lookup: lookup, topic: topic, start: period.lowerBound, end: period.upperBound,
                                   previousVisit: parsed.previousVisit, category: purchase,
                                   itemStatus: status, latestVisitOnly: latestVisit, place: explicitPlace ? place : nil)
    }

    static func refineFuelLookup(_ initial: VehicleQuestionPlan.Lookup, in text: String) -> VehicleQuestionPlan.Lookup {
        func has(_ pattern: String) -> Bool {
            text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
        // Validate the unit of a historical aggregate. Money, volume, distance and
        // transaction count all use the same records but different arithmetic.
        let quantity = #"\b(how (?:many|much)|total|sum(?: of)?)\s+(?:recorded |logged |trip )?"#
        let singleTank = has(#"\b(last|latest|most recent|single)\s+(?:(?:gas(?:oline)?|fuel|petrol) (?:purchase|stop)|fill[- ]?up|tank)\b"#)
        let fuelLookups: [VehicleQuestionPlan.Lookup] = [.fillCount, .totalMiles, .totalGallons, .spending, .latestFill, .lowestPumpPrice, .highestPumpPrice, .averageMPG, .longestTank, .shortestTank]
        guard fuelLookups.contains(initial) && !has(#"\b(next|will|could|would|before I need|estimate|forecast)\b"#) else {
            return initial
        }
        var lookup = initial
        let recordedDistance = has(#"\bhow far\b"#) && has(#"\b(did|have|driven|drove|logged|recorded)\b"#)
        if has(#"\b(farthest|furthest|longest|most miles)\b"#) && has(#"\b(tank|fill[- ]?up|distance|trip)\b"#) {
            lookup = .longestTank
        } else if has(#"\b(shortest|fewest miles|least distance)\b"#) {
            lookup = .shortestTank
        } else if singleTank {
            lookup = .latestFill
        } else if has(quantity + #"miles\b(?!\s*(?:per\s+gallon|/gal))"#) || recordedDistance {
            lookup = .totalMiles
        } else if has(quantity + #"gallons\b"#) || has(#"\bin (?:US )?gallons\b"#) {
            lookup = .totalGallons
        } else if has(#"\b(?:per gallon|pump price|unit price)\b"#) {
            if has(#"\b(lowest|least expensive|cheapest|minimum)\b"#) { lookup = .lowestPumpPrice }
            if has(#"\b(highest|most expensive|maximum|priciest)\b"#) { lookup = .highestPumpPrice }
        }
        return lookup
    }

    // Capturing the requested unit also lets us reject an uncertain count instead of
    // widening an explicitly time-limited question to the entire vehicle history.
    private static let rollingInterval = try! NSRegularExpression(
        pattern: #"\b(?:last|past|previous)\s+((?:\d+(?:\.\d+)?|a|few|several|couple|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|\w+teen|\w+ty|hundred)(?:[ -][a-z]+){0,5}?)\s+(days?|weeks?|months?|years?)\b"#,
        options: .caseInsensitive
    )

    private static func rollingPeriod(in question: String, match: NSTextCheckingResult, today: Date) -> ClosedRange<Int>? {
        let text = question as NSString
        let remainder = text.replacingCharacters(in: match.range, with: " ")
        guard !mentionsCalendar(remainder),
              remainder.range(of: #"\b(before|after|since|until|between|except|excluding|outside|ago|through|versus|compared)\b"#,
                              options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        let literal = text.substring(with: match.range(at: 1)).lowercased().replacingOccurrences(of: "-", with: " ")
        let count: Int
        if let digits = Int(literal) { count = digits }
        else if literal == "a" { count = 1 }
        else {
            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: "en_US")
            formatter.numberStyle = .spellOut
            guard let value = formatter.number(from: literal),
                  formatter.string(from: value)?.replacingOccurrences(of: "-", with: " ") == literal else { return nil }
            count = value.intValue
        }
        guard (1...1000).contains(count) else { return nil }
        let component: Calendar.Component
        switch text.substring(with: match.range(at: 2)).lowercased().first {
        case "d": component = .day
        case "w": component = .weekOfYear
        case "m": component = .month
        default: component = .year
        }
        let calendar = Calendar(identifier: .gregorian)
        let offset = component == .day ? 1 - count : -count
        guard let start = calendar.date(byAdding: component, value: offset, to: calendar.startOfDay(for: today)) else { return nil }
        return VehicleEvent.day(for: start)...VehicleEvent.day(for: today)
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

    private static let explicitDayPattern = try! NSRegularExpression(
        pattern: #"\b(?:(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\s+\d{1,2}(?:,?\s+\d{4})?|\d{4}-\d{2}-\d{2}|\d{1,2}/\d{1,2}/\d{4})\b"#
    )

    // Treat a printed day as one inclusive day. A model can return midnight of the
    // following day as the end, which would include a second day's transactions.
    static func explicitPeriod(in text: String, today: Date) -> ClosedRange<Int>? {
        let value = text.lowercased()
        let days = explicitDayPattern.matches(in: value, range: NSRange(value.startIndex..., in: value)).compactMap { Range($0.range, in: value) }
        func printedDay(_ range: Range<String.Index>, inferredYear: Int) -> Int? {
            var printed = String(value[range])
                .replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: #"\bsept\b"#, with: "sep", options: .regularExpression)
            if printed.range(of: #"\b\d{4}\b"#, options: .regularExpression) == nil { printed += " \(inferredYear)" }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.isLenient = false
            for format in ["MMMM d yyyy", "MMM d yyyy", "yyyy-MM-dd", "M/d/yyyy"] {
                formatter.dateFormat = format
                if let date = formatter.date(from: printed) { return VehicleEvent.day(for: date) }
            }
            return nil
        }
        let yearNow = VehicleEvent.day(for: today) / 10000
        if days.count == 2 {
            let join = value[days[0].upperBound..<days[1].lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            guard ["to", "through", "–", "-"].contains(join) || (join == "and" && value.contains("between")),
                  value.range(of: #"\b(except|excluding|before|after|outside)\b"#, options: .regularExpression) == nil else { return nil }
            let firstYear = printedDay(days[0], inferredYear: yearNow).map { $0 / 10000 } ?? yearNow
            guard let end = printedDay(days[1], inferredYear: firstYear),
                  let start = printedDay(days[0], inferredYear: end / 10000), start <= end else { return nil }
            return start...end
        }
        guard value.range(of: #"\b(before|after|through|until|between|since|from|excluding|except|versus|vs)\b"#,
                          options: .regularExpression) == nil else { return nil }
        for (word, offset) in [("today", 0), ("yesterday", -1)] {
            if let range = value.range(of: #"\b"# + word + #"\b"#, options: .regularExpression),
               !mentionsCalendar(value.replacingCharacters(in: range, with: "")),
               let date = Calendar(identifier: .gregorian).date(byAdding: .day, value: offset, to: today) {
                let day = VehicleEvent.day(for: date)
                return day...day
            }
        }
        if let range = days.first {
            guard days.count == 1, !mentionsCalendar(value.replacingCharacters(in: range, with: "")),
                  let day = printedDay(range, inferredYear: yearNow) else { return nil }
            return day...day
        }
        guard let range = value.range(of: #"\b(?:19|20)\d{2}\b"#, options: .regularExpression),
              let year = Int(value[range]) else { return nil }
        let remainder = value.replacingCharacters(in: range, with: "")
        guard !mentionsCalendar(remainder),
              remainder.range(of: #"\b(spring|summer|fall|winter|quarter|first|last|half|early|late|q[1-4])\b"#, options: .regularExpression) == nil,
              !remainder.contains(where: \.isNumber) else { return nil }
        let now = VehicleEvent.day(for: today)
        let toDate = value.contains("so far") || value.contains("to date") || value.contains("ytd")
        return (year * 10000 + 101)...(toDate && now / 10000 == year ? now : year * 10000 + 1231)
    }

    // Only resolve a standalone named month. Leave explicit days and compound ranges to the interpreter.
    static func monthlyFuelSpending(_ month: String, about car: Vehicle, today: Date = .now) -> VehicleAnswer {
        guard let period = namedMonth(in: month, today: today) else {
            return answer(.init(lookup: .unresolvedDates), about: car)
        }
        return answer(.init(lookup: .spending, start: period.lowerBound, end: period.upperBound, category: "fuel"), about: car)
    }

    static func namedMonth(in question: String, today: Date) -> ClosedRange<Int>? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        let words = question.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let months = zip(calendar.monthSymbols, calendar.shortMonthSymbols).enumerated()
        let mayPrepositions: Set<String> = ["in", "for", "during", "of", "before", "after", "since", "until", "through", "from", "between", "this", "last", "next", "early", "late", "mid"]
        let matches = words.enumerated().compactMap { index, word -> (Int, Int)? in
            if word == "sept" { return (index, 9) }
            guard let found = months.first(where: { _, symbols in [symbols.0.lowercased(), symbols.1.lowercased()].contains(word) }) else {
                return nil
            }
            let month = found.offset + 1
            if month == 5 {
                let prev = index > 0 ? words[index - 1] : nil
                let nextNum = words.indices.contains(index + 1) ? Int(words[index + 1]) : nil
                let isDateMay = words.count == 1
                    || prev.map { mayPrepositions.contains($0) } == true
                    || nextNum.map { (1...31).contains($0) || (1900...2100).contains($0) } == true
                guard isDateMay else { return nil }
            }
            return (index, month)
        }
        guard matches.count == 1, let (index, month) = matches.first else { return nil }
        var remainder = words
        var year = calendar.component(.year, from: today)
        if words.indices.contains(index + 1), let explicit = Int(words[index + 1]), (1900...2100).contains(explicit) {
            year = explicit
            remainder.remove(at: index + 1)
        }
        remainder.remove(at: index)
        let modifiers = ["before", "after", "since", "until", "between", "through", "from", "except", "excluding", "last", "next", "first", "second", "half", "early", "late"]
        guard !remainder.contains(where: { $0.contains(where: \.isNumber) || modifiers.contains($0) }),
              !mentionsCalendar(remainder.joined(separator: " ")),
              let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let days = calendar.range(of: .day, in: .month, for: start) else { return nil }
        let now = VehicleEvent.day(for: today)
        let first = year * 10000 + month * 100 + 1
        let toDate = question.range(of: #"\b(so far|to date|up to now)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        return first...(toDate && now / 100 == first / 100 ? now : first + days.count - 1)
    }

    static func mentionsCalendar(_ text: String) -> Bool {
        text.range(of: #"(?i)(?:^\s*may\s*$|\b(?:today|yesterday|(?:this|last|past|previous)\s+(?:\d+\s+)?(?:days?|weeks?|months?|years?)|jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|(?:in|for|during|of|before|after|since|until|through|from|between|this|last|next|early|late|mid)\s+may|may\s+(?:\d{1,2}|(?:19|20)\d{2})|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?|(?:19|20)\d{2}|\d{1,2}[/.-]\d{1,2})\b)"#, options: .regularExpression) != nil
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

    private static func itemWords(_ value: String) -> Set<String> {
        let ignored: Set<String> = ["my", "the", "a", "an", "of", "on", "for", "and", "at", "to", "service", "work", "shop", "maintenance"]
        return Set(value.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).compactMap { part in
            let word = String(part)
            if ignored.contains(word) || word.hasPrefix("replac") { return nil }
            if word.hasPrefix("rotat") { return "rotate" }
            if ["changing", "changed", "change"].contains(word) { return "change" }
            return word.count > 3 && word.hasSuffix("s") ? String(word.dropLast()) : word
        })
    }

    static func answer(_ plan: VehicleQuestionPlan, about car: Vehicle, previous: UUID? = nil) -> VehicleAnswer {
        answer(plan, vehicles: [car], previous: previous)
    }

    static func answer(_ plan: VehicleQuestionPlan, vehicles: [Vehicle], previous: UUID? = nil) -> VehicleAnswer {
        guard (plan.start == 0 || VehicleEvent.date(for: plan.start) != nil),
              (plan.end == .max || VehicleEvent.date(for: plan.end) != nil), plan.start <= plan.end else {
            return VehicleAnswer(text: "I couldn’t resolve that date range. Try giving the start and end dates.")
        }
        let period = plan.start...plan.end
        switch plan.lookup {
        case .service, .lastPerformed, .visitTotal:
            let topic = plan.topic.trimmingCharacters(in: .whitespacesAndNewlines)
            let words = itemWords(topic)
            func matches(_ name: String) -> Bool {
                topic.isEmpty || (!words.isEmpty && words.isSubset(of: itemWords(name)))
            }
            let visits = vehicles.flatMap { $0.events ?? [] }.compactMap(ServiceFact.init).filter { visit in
                if let place = plan.place, visit.shop.localizedCaseInsensitiveCompare(place) != .orderedSame { return false }
                return period.contains(visit.day) && (!plan.previousVisit || visit.id == previous)
            }.sorted { ($0.day, $0.id.uuidString) > ($1.day, $1.id.uuidString) }
            var latestUnconfirmed: VehicleAnswer?
            for visit in visits.prefix(plan.latestVisitOnly ? 1 : visits.count) {
                let heading = vehicles.count > 1 ? visit.vehicle + " · " + visit.heading : visit.heading
                let rows = visit.items.filter { matches($0.name) && (plan.itemStatus == nil || $0.status == plan.itemStatus) }
                if plan.itemStatus != nil && rows.isEmpty { continue }
                guard topic.isEmpty || !rows.isEmpty || matches(visit.title) else { continue }
                if plan.lookup == .lastPerformed {
                    let completed = rows.filter { $0.status == .performed }
                    if !completed.isEmpty {
                        return VehicleAnswer(text: ([heading] + completed.map(\.description)).joined(separator: "\n"), source: .visit(visit.id))
                    }
                    if latestUnconfirmed == nil {
                        latestUnconfirmed = VehicleAnswer(text: (["No completed \(topic) service found.", heading] + rows.map(\.description)).joined(separator: "\n"),
                                                          source: .visit(visit.id))
                    }
                    continue
                }
                let details = plan.lookup == .visitTotal ? [visit.visitTotal] :
                    (rows.isEmpty ? [visit.title] : rows.map(\.description))
                return VehicleAnswer(text: ([heading] + details).joined(separator: "\n"), source: .visit(visit.id))
            }
            if let latestUnconfirmed { return latestUnconfirmed }
            return VehicleAnswer(text: topic.isEmpty ? "No matching service visit recorded." : "No matching service record for “\(topic)”.")
        case .latestFill, .longestTank, .shortestTank, .lowestPumpPrice, .highestPumpPrice, .fillCount, .totalMiles, .totalGallons, .averageMPG:
            return fillAnswer(plan.lookup, vehicles: vehicles, period: period, place: plan.place)
        case .spending:
            let category = OwnershipCosts.Category(rawValue: plan.category) ?? .all
            let costs = OwnershipCosts(vehicles: vehicles, trackingFrom: plan.start, through: plan.end, category: category, place: plan.place)
            let dates = [VehicleEvent.date(for: plan.start).map { "from " + $0.formatted(date: .abbreviated, time: .omitted) },
                         VehicleEvent.date(for: plan.end).map { "through " + $0.formatted(date: .abbreviated, time: .omitted) }].compactMap { $0 }
            let scope = (dates.isEmpty ? "across all records" : dates.joined(separator: " ")) + (plan.place.map { " at " + $0 } ?? "")
            guard !costs.days.isEmpty else {
                let message = costs.unpriced == 0 ? "No matching purchases \(scope)." :
                    "No price recorded for \(costs.unpriced) matching \(costs.unpriced == 1 ? "entry" : "entries") \(scope)."
                return VehicleAnswer(text: message)
            }
            let total: String
            switch plan.category {
            case "fuel": total = "\(costs.fuel.usd) recorded for fuel"
            case "service": total = "\(costs.service.usd) recorded for service"
            default: total = "\(costs.total.usd) recorded (\(costs.fuel.usd) fuel and \(costs.service.usd) service)"
            }
            return VehicleAnswer(text: "\(total) \(scope)." + (costs.unpriced == 0 ? "" : " Excluded \(costs.unpriced) unpriced \(costs.unpriced == 1 ? "entry" : "entries")."), source: .costs(start: plan.start, end: plan.end, category: category, place: plan.place))
        case .clarify:
            return VehicleAnswer(text: "Which fill-up or shop visit do you mean? A date or service item will help me find it.")
        case .unresolvedDates:
            return VehicleAnswer(text: "I couldn’t resolve that date range. Try giving the start and end dates.")
        case .unsupported:
            return VehicleAnswer(text: "That information is outside this vehicle’s saved fill-up and service records.")
        }
    }

    private static func fillAnswer(_ lookup: VehicleQuestionPlan.Lookup, vehicles: [Vehicle],
                                   period: ClosedRange<Int>, place: String?) -> VehicleAnswer {
        let tanks = vehicles.flatMap { $0.fillUps ?? [] }.filter { tank in
            guard let date = tank.date, period.contains(VehicleEvent.day(for: date)) else { return false }
            return place.map { tank.linkedStation?.name.localizedCaseInsensitiveCompare($0) == .orderedSame } ?? true
        }
        guard !tanks.isEmpty else { return VehicleAnswer(text: "No fill-up recorded for that period.") }
        let selected: FillUp
        switch lookup {
        case .fillCount:
            return VehicleAnswer(text: "\(tanks.count) recorded fill-up\(tanks.count == 1 ? "" : "s").")
        case .totalMiles, .totalGallons:
            let distance = lookup == .totalMiles
            let values = tanks.compactMap { distance ? $0.miles : $0.gallons }
            guard !values.isEmpty else { return VehicleAnswer(text: "No recorded measurements for that period.") }
            let unit = distance ? "mi" : "gal"
            let noun = values.count == 1 ? "fill-up" : "fill-ups"
            return VehicleAnswer(text: "\(values.reduce(0, +).formatted(.number.precision(.fractionLength(0...3)))) \(unit) across \(values.count) recorded \(noun).")
        case .averageMPG:
            let pairs = tanks.compactMap { value -> (Decimal, Decimal)? in
                guard let miles = value.miles, miles > 0, let gallons = value.gallons, gallons > 0 else { return nil }
                return (miles, gallons)
            }
            guard !pairs.isEmpty else { return VehicleAnswer(text: "No fill-ups with both distance and fuel recorded.") }
            let mpg = MathUtils.fuelEconomy(fuelAmount: pairs.reduce(0) { $0 + $1.1 }, distance: pairs.reduce(0) { $0 + $1.0 })
            let noun = pairs.count == 1 ? "fill-up" : "fill-ups"
            return VehicleAnswer(text: "\(mpg.formatted()) MPG across \(pairs.count) \(noun) (total miles divided by total US gallons).")
        case .lowestPumpPrice, .highestPumpPrice, .longestTank, .shortestTank:
            let byDistance = lookup == .longestTank || lookup == .shortestTank
            let ascending = lookup == .lowestPumpPrice || lookup == .shortestTank
            let ranked = tanks.compactMap { tank -> (FillUp, Decimal)? in
                guard let value = byDistance ? tank.miles : tank.pricePerGallon, value > 0 else { return nil }
                return (tank, value)
            }
            guard let winner = ranked.min(by: { a, b in
                if a.1 == b.1 { return a.0.date! > b.0.date! }
                return ascending ? a.1 < b.1 : a.1 > b.1
            })?.0 else {
                return VehicleAnswer(text: byDistance ? "No trip distances recorded for that period." : "No prices recorded for that period.")
            }
            selected = winner
        default:
            selected = tanks.max { ($0.date!, $0.backupID?.uuidString ?? "") < ($1.date!, $1.backupID?.uuidString ?? "") }!
        }
        var lines = [selected.date!.formatted(date: .abbreviated, time: .omitted)]
        if vehicles.count > 1, let owner = vehicles.first(where: { ($0.fillUps ?? []).contains { $0 === selected } }) {
            let name = owner.getName()
            if !name.isEmpty { lines.insert(name, at: 0) }
        }
        if let station = selected.linkedStation { lines.append(station.name) }
        if let volume = selected.fuelAmount { lines.append("\(volume.formatted()) \(selected.fuelUnit == .liters ? "L" : "gal")") }
        if let distance = selected.distance { lines.append("\(distance.formatted()) \(selected.distanceUnit == .kilometers ? "km" : "mi")") }
        if let price = selected.pricePerGallon {
            lines.append(price.formatted(.currency(code: "USD").precision(.fractionLength(2...3))) + "/US gal")
        }
        if let gallons = selected.gallons, gallons > 0, let miles = selected.miles, miles > 0 {
            lines.append("\(selected.fuelEconomy.formatted()) MPG")
        }
        if selected.fuelAmount != nil, selected.pricePerFuelAmount != nil { lines.append(selected.total.usd) }
        return VehicleAnswer(text: lines.joined(separator: " · "), source: selected.backupID.map(VehicleAnswer.Source.fill))
    }
}

struct VehicleQuestionScope {
    var question: String
    var vehicles: [Vehicle]
    var clarification: String?

    init(_ text: String, garage: [Vehicle], selection: [Vehicle]) {
        question = text
        vehicles = selection
        let active = garage.filter { $0.archivedAt == nil }
        let allPattern = #"\b(?:(?:all|both|each of|every)(?:\s+of)?\s+(?:(?:my|our|the|active|saved)\s+)*(?:cars?|vehicles?)|(?:my|our)\s+(?:cars|vehicles)|across\s+(?:cars|vehicles))\b"#
        let all = text.range(of: allPattern, options: [.regularExpression, .caseInsensitive])
        var aliases: [String: [Vehicle]] = [:]
        for car in garage {
            let make = (car.make ?? "").trimmingCharacters(in: .whitespaces)
            let model = (car.model ?? "").trimmingCharacters(in: .whitespaces)
            let names = Set([make, model, [make, model].filter { !$0.isEmpty }.joined(separator: " ")].map { $0.lowercased() })
            for name in names where !name.isEmpty { aliases[name, default: []].append(car) }
        }
        let names = aliases.keys.sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern(for:))
        var named: [Vehicle] = []
        if !names.isEmpty, let regex = try? NSRegularExpression(pattern: #"(?<![\p{L}\d])(?:(\d{4})\s+)?("# + names.joined(separator: "|") + #")(?![\p{L}\d])"#, options: .caseInsensitive) {
            let original = text as NSString
            let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            let businesses = Set(garage.flatMap { car in (car.events ?? []).compactMap { $0.serviceVisit?.shop } + (car.fillUps ?? []).compactMap { $0.linkedStation?.name } })
            let businessRanges = businesses.filter { !$0.isEmpty }.flatMap { business -> [NSRange] in
                let pattern = #"(?<![\p{L}\d])(?:at|from|by)\s+(?:the\s+)?"# + NSRegularExpression.escapedPattern(for: business) + #"(?![\p{L}\d])"#
                return (try? NSRegularExpression(pattern: pattern, options: .caseInsensitive))?.matches(in: text, range: NSRange(text.startIndex..., in: text)).map(\.range) ?? []
            }
            for match in matches.reversed() {
                if businessRanges.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) { continue }
                let name = original.substring(with: match.range(at: 2))
                let year = match.range(at: 1).location == NSNotFound ? nil : original.substring(with: match.range(at: 1))
                let candidates = (aliases[name.lowercased()] ?? []).filter {
                    year == nil || $0.year?.trimmingCharacters(in: .whitespacesAndNewlines) == year
                }
                guard candidates.count == 1, let car = candidates.first else {
                    let options = candidates.map { $0.getName() }.sorted()
                    clarification = options.isEmpty ? "I couldn’t find that vehicle. Choose a saved vehicle." :
                        "Which \(name) do you mean? " + options.joined(separator: " or ") + "."
                    return
                }
                if !named.contains(where: { $0.id == car.id }) { named.insert(car, at: 0) }
                question = (question as NSString).replacingCharacters(in: match.range, with: "vehicle")
            }
        }
        if let all {
            let isPair = text[all].lowercased().hasPrefix("both")
            if isPair, named.count != 2 && (active.count != 2 || named.contains(where: { $0.archivedAt != nil })) {
                clarification = "Which two vehicles do you mean? Include their model names."
                return
            }
            vehicles = isPair && named.count == 2 ? named : active
            question = question.replacingOccurrences(of: allPattern, with: "this vehicle", options: [.regularExpression, .caseInsensitive])
        } else if !named.isEmpty {
            vehicles = named
        }
        if (all != nil || !named.isEmpty || selection.count > 1) && text.range(of: #"\b(except|excluding|other than|versus|vs\.?|compared? to|compare|each (?:of|car|vehicle)|per (?:car|vehicle)|which (?:one|car|vehicle) (?:cost|spent|had|has))\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            clarification = "I can combine records for a group or look up one vehicle. Which total or record would you like?"
        }
    }
}
