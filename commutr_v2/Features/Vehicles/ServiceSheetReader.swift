import Foundation
import Vision
import ImageIO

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
        var invoice: String?
        var total: Decimal?
        var tax: Decimal?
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
            let slope = quad.map { ($0.bottomLeft.y - $0.bottomRight.y) / max(0.001, $0.bottomRight.x - $0.bottomLeft.x) } ?? 0
            return Cell(text: text, box: observation.boundingBox, slope: slope)
        }
    }

    private static func match(_ pattern: String, _ text: String) -> String? {
        guard let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return String(text[range])
    }

    private static func money(_ text: String) -> Decimal? {
        guard let amount = match(#"^\s*\$?\s*-?(?:\d{1,3}(?:,\d{3})+|\d+)\.\d{2}\s*$"#, text) else { return nil }
        return Decimal(string: amount.filter { $0.isNumber || ".-".contains($0) }, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func amount(beside label: Cell, in cells: [Cell]) -> Decimal? {
        if let tail = match(#"\$?-?[\d,]+\.\d{2}\s*$"#, label.text) { return money(tail) }
        let nearby = cells.filter { $0.x > label.box.maxX && money($0.text) != nil && label.rowDistance(to: $0) < 0.009 }
        return nearby.min { label.rowDistance(to: $0) < label.rowDistance(to: $1) }.flatMap { money($0.text) }
    }

    private static func labeledAmount(_ pattern: String, _ cells: [Cell]) -> Decimal? {
        cells.first { match(pattern, $0.text) != nil }.flatMap { amount(beside: $0, in: cells) }
    }

    private static func under(_ label: Cell, in cells: [Cell], pattern: String) -> String? {
        cells.filter { $0.y > label.y && $0.y - label.y < 0.047 && abs($0.x - label.x) < 0.08 }
            .sorted { abs($0.x-label.x) + ($0.y-label.y) < abs($1.x-label.x) + ($1.y-label.y) }
            .compactMap { match(pattern, $0.text) }.first
    }

    private static func lineItem(key: String, total: Cell, cells: [Cell]) -> Item {
        let prefix = "^" + key + #"(?=\s|\*|$)\**\s*"#
        let header = cells.filter { $0.box.minX < 0.3 && $0.y < total.y && match(prefix, $0.text) != nil }
            .max { $0.y < $1.y }
        guard let header else {
            return Item(key: key, name: "Invoice line " + key, price: amount(beside: total, in: cells), status: .unconfirmed)
        }
        let titleCells = cells.filter {
            $0.box.minX < 0.8 && header.rowDistance(to: $0) < 0.006 &&
                !$0.text.contains("****") && match(#"^(?:LIST|NET|TOTAL)$"#, $0.text) == nil && $0.box.minX >= header.box.minX - 0.003
        }.sorted { $0.x < $1.x }
        var title = titleCells.map(\.text).joined(separator: " ")
            .replacingOccurrences(of: prefix, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^C/S:\s*"#, with: "", options: .regularExpression)
        // Dealer operation codes often precede the plain-language service in parentheses.
        if let description = match(#"\([^)]+"#, title) { title = String(description.dropFirst()) }
        if let end = title.range(of: #" WITH (?:HONDA|FACTORY)(?: INSPECTIONS)?$"#, options: [.caseInsensitive, .regularExpression]) { title = String(title[..<end.lowerBound]) }
        let body = cells.filter { $0.y >= header.y - 0.003 && $0.y <= total.y + 0.008 }
            .sorted { $0.y < $1.y }.map(\.text).joined(separator: " ").uppercased()
        let status: ServiceItem.Status
        if body.contains("NO WORK PERFORMED") { status = .notPerformed }
        else if body.contains("SPECIAL ORDER") { status = .ordered }
        else if body.contains("DECLINED") { status = .declined }
        else if body.contains("RECOMMEND") { status = .recommended }
        else if title.isEmpty { status = .unconfirmed }
        else { status = .performed }
        if title == title.uppercased() { title = title.localizedCapitalized }
        return Item(key: key, name: title.isEmpty ? "Invoice line " + key : title,
                    price: amount(beside: total, in: cells), status: status)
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
        formatter.dateFormat = "ddMMMyy"
        for cells in pages {
            func label(_ pattern: String) -> Cell? { cells.first { match(pattern, $0.text) != nil } }
            if label("inspection checklist") != nil {
                result.notes += inspectionNotes(cells)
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
            guard label(#"TOTAL\s+LINE\s+[A-Z]\b|^\W*INVOICE\W*$|^THIS AMOUNT$|^INVOICE TOTAL|^AMOUNT DUE"#) != nil else {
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
            for cell in cells {
                guard let heading = match(#"TOTAL\s+LINE\s+[A-Z]\b"#, cell.text),
                      let key = heading.last.map(String.init) else { continue }
                let item = lineItem(key: key, total: cell, cells: cells)
                if items[key] == nil || items[key]?.price == nil { items[key] = item }
            }
            if let fee = labeledAmount(#"CUSTOMER PAY SHOP CHARGE|^MISC\.? CHARGES"#, cells), fee != 0 {
                items["~fee"] = Item(key: "~fee", name: "Shop charge", price: fee, status: .performed)
            }
        }
        guard invoiceIDs.count <= 1 else { throw NSError(domain: "ServiceSheet", code: 1, userInfo: [NSLocalizedDescriptionKey: "These pages contain different invoice numbers. Select one shop visit at a time."]) }
        result.invoice = invoiceIDs.first
        result.items = items.keys.sorted().compactMap { items[$0] }
        if let id = result.invoice { result.notes.insert("Invoice #"+id, at: 0) }
        if let paid { result.notes.append("Card payment " + paid.formatted(.currency(code: "USD"))) }
        if let surcharge, let paid, let total = result.total, total + surcharge == paid {
            result.notes.append("Card surcharge " + surcharge.formatted(.currency(code: "USD")))
        } else if receiptSeen {
            if let paid, let total = result.total, paid > total {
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
        if unrecognized > 0 || result.items.isEmpty {
            result.warnings.append("Some pages could not be itemized. They’re attached for manual review.")
        }
        return result
    }
}
