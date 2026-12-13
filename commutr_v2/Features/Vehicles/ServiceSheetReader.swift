import Foundation
import Vision

/// Reads the printed invoice table using both text and its position on the page.
enum ServiceSheetReader {
    struct Cell {
        let text: String
        let box: CGRect
        /// Change in normalized page y per unit x, with y increasing down the page.
        let slope: CGFloat
        var x: CGFloat { box.midX }
        var y: CGFloat { 1 - box.midY }

        func rowDistance(to other: Cell) -> CGFloat {
            abs(other.y - y - slope * (other.x - x))
        }
    }

    struct Item {
        let key: String
        let name: String
        let price: Decimal?
        let status: ServiceItem.Status
    }

    struct Reading {
        var date: Date?
        var shop: String?
        var miles: String?
        var total: Decimal?
        var tax: Decimal?
        var cardSurcharge: Decimal?
        var unverifiedPaymentDifference: Decimal?
        var items: [Item] = []
        var notes: [String] = []
        var warnings: [String] = []
    }

    static func recognize(_ image: CGImage) throws -> [Cell] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let text = candidate.string
            let quad = try? candidate.boundingBox(for: text.startIndex..<text.endIndex)
            let slope: CGFloat
            if let quad, quad.bottomRight.x - quad.bottomLeft.x > 0.005 {
                let raw = (quad.bottomLeft.y - quad.bottomRight.y) / (quad.bottomRight.x - quad.bottomLeft.x)
                slope = min(max(raw, -0.5), 0.5)
            } else {
                slope = 0
            }
            return Cell(text: text, box: observation.boundingBox, slope: slope)
        }
    }

    private static func match(_ pattern: String, _ text: String) -> String? {
        guard let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return String(text[range])
    }

    private static func money(_ text: String) -> Decimal? {
        guard let amount = match(#"^\s*(?:-\s*\$|\$?\s*-?)\s*(?:\d{1,3}(?:,\d{3})+|\d+)\.\d{2}\s*$"#, text) else { return nil }
        return Decimal(string: amount.filter { $0.isNumber || ".-".contains($0) }, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func amount(beside label: Cell, in cells: [Cell]) -> Decimal? {
        if let tail = match(#"(?:-\s*\$|\$?\s*-?)[\d,]+\.\d{2}\s*$"#, label.text) { return money(tail) }
        let nearby = cells.filter { $0.x > label.box.maxX && money($0.text) != nil && label.rowDistance(to: $0) < 0.009 }
        return nearby.min { label.rowDistance(to: $0) < label.rowDistance(to: $1) }.flatMap { money($0.text) }
    }

    private static func labeledAmount(_ pattern: String, _ cells: [Cell]) -> Decimal? {
        for cell in cells where match(pattern, cell.text) != nil {
            if let found = amount(beside: cell, in: cells) { return found }
        }
        return nil
    }

    private static func under(_ label: Cell, in cells: [Cell], pattern: String) -> String? {
        cells.filter { $0.y > label.y && $0.y - label.y < 0.047 && abs($0.x - label.x) < 0.08 }
            .sorted { abs($0.x-label.x) + ($0.y-label.y) < abs($1.x-label.x) + ($1.y-label.y) }
            .compactMap { match(pattern, $0.text) }.first
    }

    private static func invoiceItems(_ cells: [Cell]) -> [Item] {
        var totals: [String: Cell] = [:]
        var headers: [String: Cell] = [:]
        let tableTop = cells.first { match(#"LINE\s+OPCODE|TECH\s+TYPE\s+HOURS"#, $0.text) != nil }?.y
        let tableBottom = cells.filter { match(#"^(?:ARBITRATION REQUIRED|ESTIMATE\s*:|CUSTOMER PAY SHOP CHARGE)"#, $0.text) != nil }
            .map(\.y).min() ?? 1
        for cell in cells {
            if let label = match(#"TOTAL\s*LINE\s*[A-Z]\b"#, cell.text), let letter = label.last {
                totals[String(letter).uppercased()] = cell
            } else if match(#"TOTAL\s*LINE\s*$"#, cell.text) != nil {
                // Vision sometimes puts the letter in its own observation.
                let letter = cells.filter { $0.x > cell.x && $0.box.minX - cell.box.maxX < 0.05 &&
                    cell.rowDistance(to: $0) < 0.008 && match(#"^[A-Z]\s*[:.]?$"#, $0.text) != nil }
                    .min { $0.x < $1.x }
                if let key = letter?.text.first { totals[String(key).uppercased()] = cell }
            }
        }
        for cell in cells where cell.box.minX < 0.30 && cell.y < tableBottom {
            guard let range = cell.text.range(of: #"^[A-Z](?=\s|\*|$)"#, options: .regularExpression) else { continue }
            let key = String(cell.text[range])
            if let total = totals[key] {
                guard cell.y < total.y else { continue }
            } else {
                // A missing footer is recoverable when a lettered header is visibly in
                // the operation column. Exclude surrounding prose and table headings.
                guard let tableTop, cell.y >= tableTop - 0.003, cell.box.minX < 0.22 else { continue }
            }
            if cell.y < (headers[key]?.y ?? .infinity) { headers[key] = cell }
        }
        let printedTotals = totals.values.compactMap { label in
            cells.filter { $0.x > label.box.maxX && money($0.text) != nil && label.rowDistance(to: $0) < 0.009 }
                .min { label.rowDistance(to: $0) < label.rowDistance(to: $1) }
        }
        let columns = printedTotals.map(\.x).sorted()
        let totalColumn = columns.isEmpty ? nil : columns[columns.count / 2]
        return Set(totals.keys).union(headers.keys).sorted().map { key in
            let header = headers[key]
            let nextY = headers.values.filter { $0.y > (header?.y ?? 1) }.map(\.y).min() ?? tableBottom
            return lineItem(key: key, header: header, total: totals[key], end: nextY, totalColumn: totalColumn, cells: cells)
        }
    }

    private static func breakdownTotal(in cells: [Cell], totalColumn: CGFloat?) -> Decimal? {
        // Other invoice lines locate the total column. The labelled cost breakdown
        // locates the row even if Vision lost the entire TOTAL LINE heading.
        let labels = cells.filter { match(#"\b(?:PARTS|LABOR|OTHER)\s*:"#, $0.text) != nil }
        guard let anchor = labels.max(by: { $0.x < $1.x }) else { return nil }
        let slope = labels.filter { $0.slope != 0 }.map(\.slope).sorted()
        let tilt = slope.isEmpty ? anchor.slope : slope[slope.count / 2]
        let row = cells.filter { abs($0.y - anchor.y - tilt * ($0.x - anchor.x)) < 0.0065 }.sorted { $0.x < $1.x }
        let text = row.map(\.text).joined(separator: " ")
        let components = ["PARTS", "LABOR", "OTHER"].compactMap { label -> Decimal? in
            guard let field = match(label + #"\s*:\s*(?:-\s*\$|\$?\s*-?)[\d,]+\.\d{2}\b"#, text),
                  let value = field.components(separatedBy: ":").last else { return nil }
            return money(value)
        }
        if components.count == 3 { return components.reduce(0, +) }
        guard let totalColumn else { return nil }
        let amounts = row.filter { abs($0.x - totalColumn) < 0.035 }.compactMap { money($0.text) }
        return amounts.count == 1 ? amounts[0] : nil
    }

    private static func lineItem(key: String, header: Cell?, total: Cell?, end: CGFloat, totalColumn: CGFloat?, cells: [Cell]) -> Item {
        let prefix = "^" + key + #"(?=\s|\*|$)\**\s*"#
        var price = total.flatMap { amount(beside: $0, in: cells) }
        guard let header else {
            return Item(key: key, name: "Invoice line " + key, price: price, status: .unconfirmed)
        }
        let section = cells.filter { $0.y >= header.y - 0.003 && $0.y < end }
        if price == nil {
            price = breakdownTotal(in: section, totalColumn: totalColumn)
        }
        let titleCells = cells.filter {
            $0.box.minX < 0.8 && header.rowDistance(to: $0) < (header.text.contains("(") && $0.text.hasSuffix(")") ? 0.01 : 0.006) &&
                !$0.text.contains("****") && match(#"^(?:LIST|NET|TOTAL)$"#, $0.text) == nil && $0.box.minX >= header.box.minX - 0.003
        }.sorted { $0.x < $1.x }
        var title = titleCells.map(\.text).joined(separator: " ")
            .replacingOccurrences(of: prefix, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^C/S:\s*"#, with: "", options: .regularExpression)
        // Dealer operation codes often precede the plain-language service in parentheses.
        if let description = match(#"\([^)]+"#, title) { title = String(description.dropFirst()) }
        if let end = title.range(of: #" WITH (?:HONDA|FACTORY)(?: INSPECTIONS)?$"#, options: [.caseInsensitive, .regularExpression]) { title = String(title[..<end.lowerBound]) }
        let body = section.filter { $0.y <= (total.map { $0.y + 0.008 } ?? end) }
            .sorted { $0.y < $1.y }.map(\.text).joined(separator: " ").uppercased()
        let status: ServiceItem.Status
        if body.contains("NO WORK PERFORMED") { status = .notPerformed }
        else if body.contains("SPECIAL ORDER") { status = .ordered }
        else if body.contains("DECLINED") { status = .declined }
        else if body.contains("RECOMMEND") { status = .recommended }
        else if title.isEmpty || (total == nil && price == nil) { status = .unconfirmed }
        else { status = .performed }
        // Operation codes often repeat the description one row below. Restore
        // word spacing when both transcriptions contain the same letters.
        if !title.contains(" "), let spaced = section.compactMap({ match(#"\([^)]+\)"#, $0.text) })
            .map({ String($0.dropFirst().dropLast()) })
            .first(where: { $0.contains(" ") && $0.filter(\.isLetter).lowercased() == title.filter(\.isLetter).lowercased() }) {
            title = spaced
        }
        if price == nil, [.notPerformed, .ordered, .declined].contains(status),
           section.contains(where: { match(#"^\(N\s*/\s*C\)$"#, $0.text) != nil }) { price = 0 }
        if title == title.uppercased() { title = title.localizedCapitalized }
        return Item(key: key, name: title.isEmpty ? "Invoice line " + key : title,
                    price: price, status: status)
    }

    // Each side of the checklist has its own front/rear headings. Bind a measured
    // value to its printed row and column, leaving unreadable cells empty.
    private static func inspectionNotes(_ cells: [Cell]) -> [String] {
        var notes = ["Multi-point inspection checklist attached."]
        for (unitPattern, label, unit) in [(#"\b\d{1,2}\s+32nds\b"#, "Tire tread", "/32 in"),
                                           (#"\b\d{1,2}\s+mms?\b"#, "Brake thickness", " mm")] {
            var readings: [String] = []
            for axle in ["Front", "Rear"] {
                let left = cells.filter { $0.text.caseInsensitiveCompare("Left " + axle) == .orderedSame }
                for start in left {
                    guard let right = cells.filter({ $0.text.caseInsensitiveCompare("Right " + axle) == .orderedSame })
                        .min(by: { abs($0.y-start.y) < abs($1.y-start.y) }),
                          abs(right.y - start.y) < 0.025, right.x > start.x else { continue }
                    let midpoint = (start.x + right.x) / 2
                    for (heading, side) in [(start, "left"), (right, "right")] {
                        let candidates = cells.filter {
                            $0.y > heading.y && $0.y - heading.y < 0.04 &&
                                $0.x > start.x && $0.x < right.x && ($0.x < midpoint) == (side == "left")
                        }
                        if let value = candidates.compactMap({ match(unitPattern, $0.text) }).first {
                            readings.append("\(side) \(axle.lowercased()) \(value.prefix(while: \.isNumber))\(unit)")
                        }
                    }
                }
            }
            if !readings.isEmpty { notes.append(label + ": " + readings.joined(separator: ", ")) }
        }
        return notes
    }

    static func read(_ pages: [[Cell]]) throws -> Reading {
        var result = Reading()
        var items: [String: Item] = [:]
        var invoiceIDs = Set<String>()
        var paid: Decimal?
        var surcharge: Decimal?
        var receiptSeen = false
        var unrecognized = 0
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "ddMMMyy"
        for cells in pages {
            func label(_ pattern: String) -> Cell? { cells.first { match(pattern, $0.text) != nil } }
            if label("inspection checklist") != nil {
                for note in inspectionNotes(cells) where !result.notes.contains(note) {
                    result.notes.append(note)
                }
                continue
            }
            if label("transaction amount|surcharge amount") != nil {
                receiptSeen = true
                // Blurred, tilted receipts often give unreliable individual digits. Read the
                // explicitly currency-prefixed column in label order when all three exist.
                let labels = ["base amount", "surcharge amount", "transaction amount"].compactMap(label)
                let amounts = cells.filter { $0.text.hasPrefix("$") && money($0.text) != nil }.sorted { $0.y < $1.y }
                if labels.count == 3, amounts.count == 3,
                   zip(labels, amounts).allSatisfy({ $1.x > $0.x && abs($1.y - $0.y) < 0.07 }),
                   let base = money(amounts[0].text), let fee = money(amounts[1].text), let payment = money(amounts[2].text) {
                    paid = payment
                    if base + fee == payment { surcharge = fee }
                }
                continue
            }
            guard label(#"TOTAL\s*LINE(?:\s*[A-Z]\b|\s*$)|^\W*INVOICE\W*$|^THIS AMOUNT\b|^INVOICE TOTAL|^AMOUNT DUE|LINE\s+OPCODE"#) != nil else {
                unrecognized += 1
                continue
            }
            if let invoice = label(#"^\W*INVOICE\W*$"#),
               let id = cells.filter({ $0.y < invoice.y && invoice.y - $0.y < 0.04 && abs($0.x - invoice.x) < 0.045 && match(#"^\d{3,}$"#,$0.text) != nil }).max(by: { $0.y < $1.y }) {
                invoiceIDs.insert(id.text)
            }
            if let field = label(#"^(?:shop|dealer(?:ship)?|service center)\s*:\s*\S"#) {
                result.shop = result.shop ?? field.text.components(separatedBy: ":").dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces)
            }
            if let field = label(#"INV\.?\s*DATE"#), let day = under(field, in: cells, pattern: #"\b\d{2}[A-Z]{3}\d{2}\b"#) {
                result.date = result.date ?? formatter.date(from: day)
            }
            if let field = label("MILEAGE IN"), let miles = under(field, in: cells, pattern: #"\b[\d,]+\s*/\s*[\d,]+\b"#) {
                result.miles = result.miles ?? miles.components(separatedBy: "/")[0].filter(\.isNumber)
            }
            result.tax = result.tax ?? labeledAmount("^SALES TAX", cells)
            result.total = result.total ?? labeledAmount("^THIS AMOUNT|^INVOICE TOTAL|^AMOUNT DUE", cells)
            for item in invoiceItems(cells) {
                if let prior = items[item.key] {
                    let placeholder = "Invoice line " + item.key
                    let chosenName: String
                    if prior.name == placeholder && item.name != placeholder {
                        chosenName = item.name
                    } else if prior.status == .unconfirmed && item.status != .unconfirmed && item.name != placeholder {
                        chosenName = item.name
                    } else {
                        chosenName = prior.name
                    }
                    let chosenStatus = prior.status == .unconfirmed && item.status != .unconfirmed ? item.status : prior.status
                    items[item.key] = Item(key: item.key, name: chosenName, price: prior.price ?? item.price, status: chosenStatus)
                } else {
                    items[item.key] = item
                }
            }
            if let fee = labeledAmount(#"CUSTOMER PAY SHOP CHARGE|^MISC\.? CHARGES"#, cells), fee != 0 {
                items["~fee"] = Item(key: "~fee", name: "Shop charge", price: fee, status: .performed)
            }
        }
        guard invoiceIDs.count <= 1 else { throw NSError(domain: "ServiceSheet", code: 1, userInfo: [NSLocalizedDescriptionKey: "These pages contain different invoice numbers. Select one shop visit at a time."]) }
        result.items = items.keys.sorted().compactMap { items[$0] }
        if let id = invoiceIDs.first { result.notes.insert("Invoice #" + id, at: 0) }
        if let paid { result.notes.append("Card payment " + paid.formatted(.currency(code: "USD"))) }
        if let surcharge, let paid, let total = result.total, total + surcharge == paid {
            result.cardSurcharge = surcharge
        } else if receiptSeen {
            if let paid, let total = result.total, paid > total {
                result.unverifiedPaymentDifference = paid - total
                let difference = (paid - total).formatted(.currency(code: "USD"))
                result.warnings.append("The card payment is " + difference + " above the invoice. Check the surcharge on the receipt.")
            } else {
                result.warnings.append("Check the card receipt. Its base amount and surcharge could not be verified.")
            }
        }
        if let total = result.total, let tax = result.tax, !items.isEmpty,
           items.values.compactMap(\.price).reduce(tax, +) != total {
            result.warnings.append("The item prices and tax do not add up to the invoice total. Check for missing pages or charges.")
        }
        if let last = items.keys.filter({ $0.count == 1 }).max()?.utf8.first, last >= 65 && last <= 90 {
            let missing = (65...last).map { String(UnicodeScalar($0)) }.filter { items[$0] == nil }
            if !missing.isEmpty {
                result.warnings.append("Check invoice lines " + missing.joined(separator: ", ") +
                    ". Add any missing work under Service items after choosing Use in visit.")
            }
        }
        if unrecognized > 0 || result.items.isEmpty {
            result.warnings.append("Some pages could not be itemized. They’re attached for manual review.")
        }
        return result
    }
}
