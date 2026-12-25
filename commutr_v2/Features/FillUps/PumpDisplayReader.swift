import CoreImage
import Foundation
import ImageIO
import Vision

struct PumpDisplayReading: Equatable, Sendable {
    let gallons: Decimal
    let pricePerGallon: Decimal?
    let sale: Decimal?
    let isPriceEstimated: Bool
    var requiresGallonConfirmation = false

    static func estimatedPricePerGallon(sale: Decimal, gallons: Decimal) -> Decimal? {
        guard sale > 0, gallons > 0, !sale.isNaN, !gallons.isNaN else { return nil }
        return MathUtils.round(decimal: sale / gallons, scale: 3, mode: .plain)
    }
}

enum PumpDisplayReader {
    static let sharedCIContext = CIContext()

    struct Line {
        let text: String
        let bounds: CGRect
    }

    private enum Field: CaseIterable {
        case price, gallons, sale

        var labelPattern: String {
            switch self {
            case .price: #"\bper\s+gal(?:lons?)?\b|\$?\s*(?:\d+(?:\.\d+)?\s*)?/\s*gal(?:lons?)?\b"#
            case .gallons: #"\bgal(?:lons?)?\b"#
            case .sale: #"\b(?:sale|total|purchase)\b"#
            }
        }
    }

    static func read(_ data: Data, onText: ([String]) -> Void = { _ in }) throws -> PumpDisplayReading? {
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any] }
        let rawOrientation = properties?[kCGImagePropertyOrientation as String] as? UInt32 ?? 1
        let orientation = CGImagePropertyOrientation(rawValue: rawOrientation) ?? .up
        let original = try recognize(VNImageRequestHandler(data: data, orientation: orientation))
        onText(original.map(\.text))
        guard original.contains(where: { field(for: $0) == .gallons }) else {
            if let reading = try readTouchscreenRows(in: image, original: original) { return reading }
            return try readUnlabeledRows(in: image, lines: original)
        }

        // A separate rendering can expose a decimal point lost in the original read.
        let scale = 1_250 / max(image.extent.width, image.extent.height)
        let resized = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let contrast = highContrast(resized)
        let supporting = try recognize(VNImageRequestHandler(ciImage: resized)) +
            recognize(VNImageRequestHandler(ciImage: contrast.applyingFilter("CIColorInvert")))
        if let reading = interpret(original: original, supporting: supporting), reading.sale != nil {
            return try verifyVolume(of: reading, in: image, original: original)
        }
        // Larger display digits may lose a segment during resizing. Confirm the original digits against a full-size pass.
        let grayscale = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        let fullSize = try recognize(VNImageRequestHandler(ciImage: grayscale))
        let baseline = interpret(original: original, supporting: supporting + fullSize)
        if let baseline, baseline.sale != nil {
            return try verifyVolume(of: baseline, in: image, original: original)
        }

        if let reading = try? readTouchscreenRows(in: image, original: original) { return reading }
        if original.filter({ field(for: $0) == .gallons }).count == 1,
           (original.filter({ field(for: $0) == .sale }).count == 1 || standaloneSaleLabel(in: original) != nil) {
            let contrastRows = (try? recognize(VNImageRequestHandler(ciImage: contrast))) ?? []
            if let reading = try? readLabeledRows(in: image, original: original, supporting: supporting + fullSize + contrastRows,
                                                  confirmedGallons: baseline?.gallons) {
                return reading
            }
        }
        return baseline ?? (try? readSeparatedGallons(in: image, original: original))
    }

    static func interpret(original: [Line], supporting: [Line]) -> PumpDisplayReading? {
        guard let gallonLine = nearestReadout(for: .gallons, in: original),
              let gallons = confirmedAmount(from: gallonLine, supporting: supporting), gallons > 0 else {
            return nil
        }

        let sale = nearestReadout(for: .sale, in: original, excluding: gallonLine).flatMap {
            confirmedSale(from: $0, supporting: supporting)
        }

        return reading(gallons: gallons, sale: sale, original: original)
    }

    private static func reading(gallons: Decimal, sale: Decimal?, original: [Line]) -> PumpDisplayReading {
        guard let sale, sale > 0 else {
            return PumpDisplayReading(gallons: gallons, pricePerGallon: nil, sale: nil, isPriceEstimated: false)
        }
        if let price = nearestReadout(for: .price, in: original).flatMap(\.amount), price > 0,
           abs(MathUtils.totalCost(fuelAmount: gallons, pricePerFuelAmount: price) - sale) <= Decimal(1) / 100 {
            return PumpDisplayReading(gallons: gallons, pricePerGallon: price, sale: sale, isPriceEstimated: false)
        }

        guard let price = PumpDisplayReading.estimatedPricePerGallon(sale: sale, gallons: gallons) else {
            return PumpDisplayReading(gallons: gallons, pricePerGallon: nil, sale: sale, isPriceEstimated: false)
        }
        return PumpDisplayReading(gallons: gallons, pricePerGallon: price, sale: sale, isPriceEstimated: true)
    }

    private static func verifyVolume(of baseline: PumpDisplayReading, in image: CIImage,
                                     original: [Line]) throws -> PumpDisplayReading? {
        guard let volume = nearestReadout(for: .gallons, in: original) else { return nil }
        let passes = try readRow(in: image, around: volume.bounds, context: sharedCIContext)
        if let result = agreedAmount(in: passes, decimalPlaces: 3, minimumVotes: 3) {
            return reading(gallons: result, sale: baseline.sale, original: original)
        }
        // Include the confirmed full-image read when a crop preserves the digits but loses the decimal.
        let confirmed = consensus(in: [[volume]] + passes, minimumVotes: 4) { line in
            let number = line.inlineReadout ?? line.compacted
            if number.decimalPlaces == 3 { return number.amount }
            return number.decimalPlaces == nil && number.digits == volume.digits ? baseline.gallons : nil
        }
        return confirmed == baseline.gallons ? baseline : nil
    }

    private static func readLabeledRows(in image: CIImage, original: [Line], supporting: [Line],
                                        confirmedGallons: Decimal?) throws -> PumpDisplayReading? {
        let numbersAndLabels = original.map(\.compacted)
        guard let saleAnchor = nearestReadout(for: .sale, in: numbersAndLabels) else { return nil }
        let volumeAnchor = nearestReadout(for: .gallons, in: numbersAndLabels, excluding: saleAnchor) ??
            nearestReadout(for: .gallons, in: original + supporting, excluding: saleAnchor)
        // A damaged digit can make the full-image text unparsable. Use the neighboring
        // readout only to locate a crop; its value still requires independent crop votes.
        let damagedRows = original.filter { line in
            guard let label = original.first(where: { field(for: $0) == .gallons }) else { return false }
            let gap = saleAnchor.bounds.midY - line.bounds.midY
            return line.text.range(of: #"^[0-9][0-9., /]{2,8}$"#, options: .regularExpression) != nil &&
                gap > 0 && gap < saleAnchor.bounds.height * 1.7 &&
                abs(line.bounds.midX - saleAnchor.bounds.midX) < saleAnchor.bounds.width * 0.4 &&
                abs(label.bounds.midY - line.bounds.midY) < line.bounds.height
        }
        guard let volumeAnchor = volumeAnchor ?? (damagedRows.count == 1 ? damagedRows.first : nil),
              saleAnchor.bounds.midY > volumeAnchor.bounds.midY else { return nil }

        // The full-image read provides the row location. Cropped reads can recover a misread segment.
        let context = sharedCIContext
        let gallons: Decimal?
        if let confirmedGallons {
            gallons = confirmedGallons
        } else {
            let passes = try readRow(in: image, around: volumeAnchor.bounds, context: context)
            gallons = agreedAmount(in: passes, decimalPlaces: 3, minimumVotes: 3)
        }
        guard let gallons else { return nil }

        let sale: Decimal?
        if let confirmed = confirmedSale(from: saleAnchor, supporting: supporting.map(\.compacted)) {
            sale = confirmed
        } else {
            let passes = try readRow(in: image, around: saleAnchor.bounds, context: context, wide: true)
            sale = agreedSale(in: passes, original: saleAnchor)
        }
        return reading(gallons: gallons, sale: sale, original: original)
    }


    // Bright seven-segment LCDs have distinct stroke positions even when glare confuses OCR.
    // Decode the decimal and every digit so Vision can independently confirm the volume.
    private static func segmentedVolume(in image: CIImage, bounds: CGRect, context: CIContext) -> Decimal? {
        let rect = imageRect(bounds, in: image).intersection(image.extent)
        guard !rect.isEmpty, let photo = context.createCGImage(image, from: rect) else { return nil }
        let height = 100, width = Int(100 * rect.width / rect.height)
        guard (70...900).contains(width), let canvas = CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        canvas.draw(photo, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = canvas.data else { return nil }
        let pixels = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: width * height)
        let sorted = pixels.sorted()
        let low = Int(sorted[sorted.count / 10]), high = Int(sorted[sorted.count * 9 / 10])
        guard high - low > 65 else { return nil }
        let readings = [0.65, 0.75, 0.83].compactMap { fraction in
            decodeSegments(pixels, width: width, height: height, threshold: low + Int(Double(high - low) * fraction))
        }
        guard readings.count >= 2, let first = readings.first, readings.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    private static func decodeSegments(_ pixels: UnsafeBufferPointer<UInt8>, width: Int, height: Int,
                                       threshold: Int) -> Decimal? {
        func lit(_ x: Int, _ y: Int) -> Bool { Int(pixels[y * width + x]) > threshold }
        var bands: [ClosedRange<Int>] = []
        var start: Int?
        for x in 0...width {
            let active = x < width && (0..<height).filter { lit(x, $0) }.count >= 5
            if active, start == nil { start = x }
            if !active, let first = start {
                if x - first >= 3 { bands.append(first...(x - 1)) }
                start = nil
            }
        }
        guard (5...8).contains(bands.count) else { return nil }
        var digits = ""
        for band in bands {
            let rows = (0..<height).filter { y in band.filter { lit($0, y) }.count >= max(2, band.count / 10) }
            guard let top = rows.first, let bottom = rows.last else { return nil }
            let h = bottom - top + 1
            if h < 27 && top > height / 2 && band.count < 28 {
                digits += "."
                continue
            }
            guard h > 48 else { return nil }
            if Double(band.count) / Double(h) < 0.28 {
                digits += "1"
                continue
            }
            func stroke(_ x: Double, _ y: Double) -> Bool {
                let cx = band.lowerBound + Int(x * Double(band.count - 1))
                let cy = top + Int(y * Double(h - 1))
                var bright = 0
                for row in (cy - 1)...(cy + 1) {
                    for column in (cx - 1)...(cx + 1) where lit(column, row) { bright += 1 }
                }
                return bright >= 5
            }
            // Clockwise from the top, with the middle bar last. Some LCDs leave the bottom of 9 open.
            let strokes = [stroke(0.50, 0.07), stroke(0.86, 0.24), stroke(0.86, 0.76),
                           stroke(0.50, 0.93), stroke(0.14, 0.76), stroke(0.14, 0.24), stroke(0.50, 0.50)]
            let mask = strokes.enumerated().reduce(0) { $0 | ($1.element ? 1 << $1.offset : 0) }
            let glyphs = [63:"0", 6:"1", 91:"2", 79:"3", 102:"4", 109:"5", 125:"6", 7:"7",
                          127:"8", 111:"9", 103:"9"]
            guard let digit = glyphs[mask] else { return nil }
            digits += digit
        }
        guard digits.range(of: #"^[0-9]{1,3}\.[0-9]{3}$"#, options: .regularExpression) != nil else { return nil }
        return Decimal(string: digits)
    }

    private static func displayPairs(in lines: [Line]) -> [(Line, Line)] {
        let numbers = lines.map(\.compacted).filter { (4...6).contains($0.digits.count) }
        return numbers.flatMap { upper in
            numbers.compactMap { lower -> (Line, Line)? in
                let gap = upper.bounds.midY - lower.bounds.midY
                guard upper.decimalPlaces != 3, lower.decimalPlaces != 2,
                      gap > 0.55 * upper.bounds.height, gap < 2 * upper.bounds.height,
                      abs(upper.bounds.midX - lower.bounds.midX) < upper.bounds.width * 0.35 else { return nil }
                return (upper, lower)
            }
        }
    }

    private static func readUnlabeledRows(in image: CIImage, lines: [Line]) throws -> PumpDisplayReading? {
        let text = lines.map(\.text).joined(separator: " ").lowercased()
        let hasPumpLabel = text.range(of: #"\b(pump|unleaded|octane|diesel|regular)\b"#, options: .regularExpression) != nil
        let hasFuelPromotion = text.range(of: #"\b(?:save on|price of) (?:gas|fuel)\b"#, options: .regularExpression) != nil
        guard hasPumpLabel || hasFuelPromotion,
              text.range(of: #"\b(litres?|liters?|eur|gbp)\b|[/]\s*l\b|[€£]"#, options: .regularExpression) == nil else { return nil }

        var pairs = displayPairs(in: lines)
        let usedContrastPass = pairs.isEmpty && hasFuelPromotion
        if usedContrastPass {
            let scale = 1_250 / max(image.extent.width, image.extent.height)
            let resized = image.transformed(by: .init(scaleX: scale, y: scale))
            let inverted = highContrast(resized).applyingFilter("CIColorInvert")
            pairs = displayPairs(in: try recognize(VNImageRequestHandler(ciImage: inverted)))
        }
        guard pairs.count == 1, let (upper, lower) = pairs.first else { return nil }
        let context = sharedCIContext
        if upper.decimalPlaces == 2, lower.decimalPlaces == 3, let sale = upper.amount, sale > 0,
           let volume = segmentedVolume(in: image, bounds: lower.bounds, context: context), volume > 0 {
            if lower.amount != volume {
                let crops = try readRow(in: image, around: lower.bounds, context: context)
                guard crops.contains(where: { $0.count == 1 && $0[0].compacted.amount == volume }) else { return nil }
            }
            guard agreedSale(in: try readRow(in: image, around: upper.bounds, context: context), original: upper) == sale
            else { return nil }
            var result = reading(gallons: volume, sale: sale, original: [])
            result.requiresGallonConfirmation = true
            return result
        }
        guard hasPumpLabel, !usedContrastPass else { return nil }
        // Some Vision versions retain the decimal more reliably with the full pump in frame.
        if let volume = lower.amount, volume > 0, let sale = saleAmount(from: upper), sale > 0 {
            let gray = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
            let scale = 1_600 / max(image.extent.width, image.extent.height)
            var votes = 0
            for rendition in [gray, gray.transformed(by: .init(scaleX: scale, y: scale)), highContrast(image)] {
                let rows = try recognize(VNImageRequestHandler(ciImage: rendition)).map(\.compacted)
                func confirms(_ row: Line) -> Bool {
                    rows.contains { $0.digits == row.digits && $0.bounds.intersects(row.bounds)
                        && ($0.decimalPlaces == nil || $0.decimalPlaces == row.decimalPlaces) }
                }
                if confirms(upper) && confirms(lower) { votes += 1 }
                if votes == 2 {
                    var result = reading(gallons: volume, sale: sale, original: [])
                    result.requiresGallonConfirmation = true
                    return result
                }
            }
        }
        let panel = upper.bounds.union(lower.bounds)
        let bounds = panel.insetBy(dx: -0.22 * panel.width, dy: -0.10 * panel.height)
        let rect = imageRect(bounds, in: image).intersection(image.extent)
        var matchingPasses = 0
        var volume = lower.amount
        for height: CGFloat in [120, 240, 320, 480] {
            let scale = height / rect.height
            let crop = image.cropped(to: rect).transformed(by: .init(scaleX: scale, y: scale))
            guard let cg = context.createCGImage(crop, from: crop.extent) else { continue }
            let rows = try recognize(VNImageRequestHandler(cgImage: cg)).map(\.compacted)
                .filter { !$0.digits.isEmpty }.sorted { $0.bounds.midY > $1.bounds.midY }
            guard rows.count == 2, rows[0].digits == upper.digits, rows[1].digits == lower.digits,
                  rows[0].decimalPlaces == nil || rows[0].decimalPlaces == 2,
                  rows[1].decimalPlaces == nil || rows[1].decimalPlaces == 3 else { continue }
            matchingPasses += 1
            if let amount = rows[1].amount { volume = amount }
        }
        guard matchingPasses >= 3, let volume, volume > 0, let sale = saleAmount(from: upper), sale > 0 else { return nil }
        var result = reading(gallons: volume, sale: sale, original: [])
        result.requiresGallonConfirmation = true
        return result
    }

    private static func readTouchscreenRows(in image: CIImage, original: [Line]) throws -> PumpDisplayReading? {
        // Touchscreens may print the unit beside the volume and show a dollar sign without a sale label.
        let currencies = original.filter { $0.text.hasPrefix("$") && $0.decimalPlaces == 2 && $0.amount != nil }
        let pairs = currencies.flatMap { sale in
            original.compactMap { line -> (Line, Line)? in
                let verticalDistance = sale.bounds.midY - line.bounds.midY
                let overlap = min(sale.bounds.maxX, line.bounds.maxX) - max(sale.bounds.minX, line.bounds.minX)
                guard let amount = line.inlineReadout, amount.decimalPlaces == 3,
                      amount.text != line.text, !line.text.contains("$"),
                      verticalDistance > 0, verticalDistance < 2 * sale.bounds.height,
                      overlap > sale.bounds.width / 3 else { return nil }
                return (sale, line)
            }
        }
        guard pairs.count == 1, let (sale, volume) = pairs.first else { return nil }
        let context = sharedCIContext
        let volumeRows = try readRow(in: image, around: volume.bounds, context: context)
        // The small unit label may be truncated. Require it beside the same amount in two crops.
        guard let gallons = agreedAmount(in: volumeRows, decimalPlaces: 3, minimumVotes: 3),
              volumeRows.filter({ lines in
                  lines.contains {
                      let hasUnit = field(for: $0) == .gallons ||
                          $0.text.range(of: #"\bgallo\b"#, options: [.regularExpression, .caseInsensitive]) != nil
                      return hasUnit && $0.inlineReadout?.amount == gallons
                  }
              }).count >= 2,
              let total = sale.amount else { return nil }
        let saleRows = try readRow(in: image, around: sale.bounds, context: context)
        guard agreedAmount(in: saleRows, decimalPlaces: 2, minimumVotes: 2) == total else { return nil }
        return reading(gallons: gallons, sale: total, original: original)
    }

    private static func readSeparatedGallons(in image: CIImage, original: [Line]) throws -> PumpDisplayReading? {
        // Some pumps print standalone $ and Gallons labels well to the left of the LCD.
        let gallonLabels = original.filter { $0.text.caseInsensitiveCompare("Gallons") == .orderedSame }
        let dollarLabels = original.filter { $0.text == "$" }
        guard gallonLabels.count == 1, dollarLabels.count == 1,
              let label = gallonLabels.first?.bounds, let dollar = dollarLabels.first?.bounds,
              dollar.midX >= label.minX, dollar.midX <= label.maxX else { return nil }

        let labelSeparation = dollar.midY - label.midY
        guard labelSeparation > label.height, labelSeparation < 4 * label.height else { return nil }
        let rows = original.map(\.compacted).filter { line in
            let bounds = line.bounds
            let labelGap = bounds.minX - label.maxX
            return line.decimalPlaces == 3 && labelGap > 0.22 && labelGap < 0.40 &&
                abs(bounds.midY - label.midY) < 0.4 * bounds.height &&
                labelSeparation > bounds.height && labelSeparation < 2 * bounds.height
        }
        guard rows.count <= 1 else { return nil }
        let context = sharedCIContext
        let bounds: CGRect
        if let row = rows.first {
            let rect = imageRect(row.bounds, in: image)
            bounds = rect.insetBy(dx: -0.15 * rect.width, dy: -0.12 * rect.height)
                .offsetBy(dx: 0, dy: 0.06 * rect.height).intersection(image.extent)
        } else if let located = try locateSeparatedVolume(in: image, label: label, separation: labelSeparation, context: context) {
            bounds = located
        } else {
            return nil
        }
        let passes = try [280.0, 300.0, 360.0, 400.0].flatMap { height -> [[Line]] in
            let enlarged = resizedCrop(image, to: bounds, height: height)
            let contrast = highContrast(enlarged)
            return try [enlarged, contrast, contrast.applyingFilter("CIColorInvert")].map { image in
                guard let rendered = context.createCGImage(image, from: image.extent) else { return [] }
                return try recognize(VNImageRequestHandler(cgImage: rendered))
            }
        }
        let commaNormalized = passes.map { lines in
            lines.map { line in
                guard line.text.range(of: #"^[0-9]{1,3},[0-9]{3}$"#, options: .regularExpression) != nil else { return line }
                return Line(text: line.text.replacingOccurrences(of: ",", with: "."), bounds: line.bounds)
            }
        }
        guard let gallons = agreedAmount(in: commaNormalized, decimalPlaces: 3, minimumVotes: 3),
              agreedAmount(in: passes, decimalPlaces: 3, minimumVotes: 2) == gallons else { return nil }
        let sale = readSeparatedSale(in: image, dollar: dollar, volumeBounds: bounds, gallons: gallons, context: context)
        return reading(gallons: gallons, sale: sale, original: original)
    }

    private static func readSeparatedSale(in image: CIImage, dollar: CGRect, volumeBounds: CGRect,
                                          gallons: Decimal, context: CIContext) -> Decimal? {
        let dollarRect = imageRect(dollar, in: image)
        let saleHeight = max(volumeBounds.height * 1.45, dollarRect.height * 2.4)
        let saleBounds = CGRect(
            x: volumeBounds.minX - 0.18 * volumeBounds.width,
            y: max(volumeBounds.maxY, dollarRect.midY - 0.55 * saleHeight),
            width: volumeBounds.width * 1.24,
            height: saleHeight
        ).intersection(image.extent)
        guard !saleBounds.isEmpty else { return nil }
        let passes = [200.0, 260.0, 320.0, 380.0].flatMap { height -> [[Line]] in
            let enlarged = resizedCrop(image, to: saleBounds, height: height)
            let contrast = highContrast(enlarged)
            return [enlarged, contrast, contrast.applyingFilter("CIColorInvert")].map { rendition in
                guard let rendered = context.createCGImage(rendition, from: rendition.extent) else { return [] }
                return (try? recognize(VNImageRequestHandler(cgImage: rendered))) ?? []
            }
        }
        guard let sale = agreedAmount(in: passes, decimalPlaces: 2, minimumVotes: 3),
              let unitPrice = PumpDisplayReading.estimatedPricePerGallon(sale: sale, gallons: gallons),
              unitPrice >= Decimal(string: "0.50")!, unitPrice <= Decimal(25) else { return nil }
        return sale
    }

    private static func locateSeparatedVolume(in image: CIImage, label: CGRect, separation: CGFloat,
                                              context: CIContext) throws -> CGRect? {
        // When full-frame OCR misses the digits entirely, use the printed labels to find the lower row.
        let search = CGRect(x: label.maxX + separation, y: label.midY - 0.73 * separation,
                            width: 2.25 * separation, height: 1.02 * separation)
        let bounds = imageRect(search, in: image).intersection(image.extent)
        guard !bounds.isEmpty else { return nil }
        let rows = try [360.0, 400.0].compactMap { height -> Line? in
            let rendition = highContrast(resizedCrop(image, to: bounds, height: height))
            guard let rendered = context.createCGImage(rendition, from: rendition.extent) else { return nil }
            let numbers = try recognize(VNImageRequestHandler(cgImage: rendered)).map(\.compacted).filter {
                $0.decimalPlaces == 3 && (0.25...0.75).contains($0.bounds.midY)
            }
            return numbers.count == 1 ? numbers.first : nil
        }
        guard rows.count == 2, let first = rows[0].amount, first == rows[1].amount,
              rows[0].bounds.intersects(rows[1].bounds) else { return nil }
        let span = rows[0].bounds.union(rows[1].bounds)
        let width = span.width * bounds.width
        return CGRect(x: bounds.minX + span.minX * bounds.width - 0.15 * width, y: bounds.minY,
                      width: 1.3 * width, height: bounds.height).intersection(image.extent)
    }

    static func imageRect(_ bounds: CGRect, in image: CIImage) -> CGRect {
        VNImageRectForNormalizedRect(bounds, Int(image.extent.width), Int(image.extent.height))
            .offsetBy(dx: image.extent.minX, dy: image.extent.minY)
    }

    private static func resizedCrop(_ image: CIImage, to bounds: CGRect, height: CGFloat) -> CIImage {
        image.cropped(to: bounds).transformed(by: .init(translationX: -bounds.minX, y: -bounds.minY))
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: height / bounds.height])
    }

    private static func confirmedSale(from line: Line, supporting: [Line]) -> Decimal? {
        if let amount = confirmedAmount(from: line, supporting: supporting), line.decimalPlaces == 2 {
            return amount
        }
        // Pump sale displays use cents. Restore the decimal only after a second read agrees on all digits.
        guard line.decimalPlaces == nil, (4...6).contains(line.digits.count),
              nearbyReads(of: line, in: supporting).contains(where: { $0.digits == line.digits }) else { return nil }
        return Decimal(string: line.digits).map { $0 / 100 }
    }

    static func agreedSale(in passes: [[Line]], original: Line) -> Decimal? {
        // A read without a decimal can support an amount seen with cents, or corroborate the full-image digits.
        var candidates = Set(passes.joined().compactMap { line -> Decimal? in
            let number = line.compacted
            return number.decimalPlaces == 2 ? number.amount : nil
        })
        if let originalAmount = saleAmount(from: original.compacted) {
            candidates.insert(originalAmount)
        }
        let amount = consensus(in: [[original]] + passes, minimumVotes: 3) { saleAmount(from: $0.compacted) }
        return amount.flatMap { candidates.contains($0) ? $0 : nil }
    }

    private static func saleAmount(from line: Line) -> Decimal? {
        if line.decimalPlaces == 2 { return line.amount }
        guard line.decimalPlaces == nil, (4...6).contains(line.digits.count) else { return nil }
        return Decimal(string: line.digits).map { $0 / 100 }
    }

    static func agreedAmount(in passes: [[Line]], decimalPlaces: Int, minimumVotes: Int) -> Decimal? {
        consensus(in: passes, minimumVotes: minimumVotes) { line in
            let joined = line.compacted
            if joined.decimalPlaces == decimalPlaces, let amount = joined.amount { return amount }
            guard let number = line.inlineReadout, number.decimalPlaces == decimalPlaces else { return nil }
            return number.amount
        }
    }

    private static func consensus(in passes: [[Line]], minimumVotes: Int,
                                  amountOf: (Line) -> Decimal?) -> Decimal? {
        let amounts = passes.compactMap { lines -> Decimal? in
            let amounts = Set(lines.compactMap(amountOf).filter { $0 > 0 })
            return amounts.count == 1 ? amounts.first : nil
        }
        // Count each rendering once and require a lead of at least two over any conflicting amount.
        let votes = Dictionary(grouping: amounts, by: { $0 }).mapValues(\.count)
        guard let winner = votes.max(by: { $0.value < $1.value }), winner.value >= minimumVotes,
              votes.allSatisfy({ $0.key == winner.key || $0.value <= winner.value - 2 }) else { return nil }
        return winner.key
    }

    private static func readRow(in image: CIImage, around bounds: CGRect, context: CIContext,
                                wide: Bool = false) throws -> [[Line]] {
        let raster = image.extent
        let region = CGRect(x: raster.minX + bounds.minX * raster.width, y: raster.minY + bounds.minY * raster.height,
                            width: bounds.width * raster.width, height: bounds.height * raster.height)
        let variants: [(horizontalPadding: CGFloat, verticalPadding: CGFloat, height: CGFloat, grayscale: Bool)] = wide ? [
            (0.50, 0.50, 80, true), (0.50, 0.50, 160, true), (0.50, 0.50, 300, true),
            (0.50, 0.50, 80, false), (0.50, 0.50, 160, false), (0.50, 0.50, 300, false)
        ] : [
            (0.12, 0.12, 80, true), (0.09, 0.16, 160, false), (0.09, 0.16, 300, false),
            (0.12, 0.12, 160, true), (0.30, 0.30, 80, true), (0.30, 0.30, 160, true),
            (0.30, 0.34, 80, false), (0.30, 0.34, 160, false), (0.30, 0.34, 300, false),
            (0.28, 0.32, 120, false)
        ]
        return try variants.map { horizontalPadding, verticalPadding, height, grayscale in
            let box = region.insetBy(dx: -horizontalPadding * region.width, dy: -verticalPadding * region.height)
                .intersection(raster).integral
            guard !box.isEmpty else { return [] }
            let cropped = image.cropped(to: box).transformed(by: .init(translationX: -box.minX, y: -box.minY))
            let resized = cropped.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: height / box.height])
            let prepared = grayscale ? highContrast(resized) : resized
            guard let crop = context.createCGImage(prepared, from: prepared.extent) else { return [] }
            let lines = try recognize(VNImageRequestHandler(cgImage: crop))
            return lines.filter { line in
                // Extra padding can include an adjacent display. Keep observations centered on the target row.
                let center = box.minY + line.bounds.midY * box.height
                return center >= region.minY && center <= region.maxY
            }
        }
    }

    static func highContrast(_ image: CIImage) -> CIImage {
        image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.8])
    }

    static func recognize(_ handler: VNImageRequestHandler) throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = false
        try handler.perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let result = observation.topCandidates(1).first, result.confidence >= 0.5 else { return nil }
            return Line(text: result.string, bounds: observation.boundingBox)
        }
    }

    private static func field(for line: Line) -> Field? {
        Field.allCases.first { line.text.range(of: $0.labelPattern, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    private static func standaloneSaleLabel(in lines: [Line]) -> Line? {
        guard !lines.contains(where: { field(for: $0) == .sale }) else { return nil }
        let gallonLabels = lines.filter { field(for: $0) == .gallons }
        let dollarLabels = lines.filter { $0.text.trimmingCharacters(in: .whitespaces) == "$" }
        guard gallonLabels.count == 1, dollarLabels.count == 1,
              let gallon = gallonLabels.first, let dollar = dollarLabels.first else { return nil }
        let separation = dollar.bounds.midY - gallon.bounds.midY
        let minX = gallon.bounds.minX - 0.5 * gallon.bounds.width
        let maxX = gallon.bounds.maxX + 0.5 * gallon.bounds.width
        guard separation > 0.8 * gallon.bounds.height, separation < 4.5 * gallon.bounds.height,
              (minX...maxX).contains(dollar.bounds.midX) else { return nil }
        return dollar
    }

    private static func nearestReadout(for field: Field, in lines: [Line], excluding excluded: Line? = nil) -> Line? {
        var labels = lines.filter { Self.field(for: $0) == field }
        if labels.isEmpty, field == .sale, let dollar = standaloneSaleLabel(in: lines) {
            labels = [dollar]
        }
        guard !labels.isEmpty else { return nil }
        let inline = labels.compactMap { label -> Line? in
            if field == .gallons && (label.text.contains("$") || label.text.contains("/")) { return nil }
            return label.inlineReadout
        }
        if let first = inline.first {
            return inline.allSatisfy { $0.digits == first.digits } ? first : nil
        }

        let numbers = lines.filter { line in
            !line.digits.isEmpty && line.bounds != excluded?.bounds &&
                (field != .gallons || (line.decimalPlaces != 2 && !line.text.contains("$"))) &&
                (field != .sale || line.decimalPlaces != 3)
        }
        let candidates = labels.compactMap { label in
            numbers.compactMap { number -> (Line, CGFloat)? in
                let horizontalGap = max(0, label.bounds.minX - number.bounds.maxX, number.bounds.minX - label.bounds.maxX)
                let verticalGap = max(0, label.bounds.minY - number.bounds.maxY, number.bounds.minY - label.bounds.maxY)
                guard (horizontalGap <= 0.025 && verticalGap <= 0.16) ||
                        (verticalGap <= 0.018 && horizontalGap <= 0.22) else { return nil }
                return (number, abs(label.bounds.midY - number.bounds.midY) + 0.25 * horizontalGap)
            }.min { $0.1 < $1.1 }?.0
        }
        guard let first = candidates.first, candidates.allSatisfy({ $0.digits == first.digits }) else { return nil }
        return first
    }

    private static func confirmedAmount(from line: Line, supporting: [Line]) -> Decimal? {
        let amounts = Set(nearbyReads(of: line, in: supporting).compactMap { candidate in
            candidate.digits == line.digits ? candidate.amount : nil
        })
        guard amounts.count == 1, let amount = amounts.first,
              line.amount == nil || line.amount == amount else { return nil }
        return amount
    }

    private static func nearbyReads(of line: Line, in supporting: [Line]) -> [Line] {
        supporting.compactMap { other in
            guard abs(line.bounds.midX - other.bounds.midX) <= 0.09,
                  abs(line.bounds.midY - other.bounds.midY) <= 0.05 else { return nil }
            return other.inlineReadout ?? other
        }
    }
}

private extension PumpDisplayReader.Line {
    var inlineReadout: Self? {
        let pattern = #"(?<![\d.])[0-9]{1,4}\.[0-9]{2,3}(?![\d.])"#
        guard let range = text.range(of: pattern, options: .regularExpression),
              text[range.upperBound...].range(of: pattern, options: .regularExpression) == nil else { return nil }
        return Self(text: String(text[range]), bounds: bounds)
    }

    var compacted: Self {
        let candidate = Self(text: text.filter { !$0.isWhitespace }, bounds: bounds)
        return candidate.digits.isEmpty ? self : candidate
    }

    var numberText: String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: "$ \t\n"))
    }

    var digits: String {
        guard numberText.range(of: #"^[0-9]{1,6}(?:\.[0-9]{2,3})?$"#, options: .regularExpression) != nil else { return "" }
        return numberText.replacingOccurrences(of: ".", with: "")
    }

    var decimalPlaces: Int? {
        guard !digits.isEmpty else { return nil }
        return numberText.split(separator: ".").dropFirst().first?.count
    }

    var amount: Decimal? {
        guard !digits.isEmpty, decimalPlaces != nil else { return nil }
        return Decimal(string: numberText, locale: Locale(identifier: "en_US_POSIX"))
    }
}
