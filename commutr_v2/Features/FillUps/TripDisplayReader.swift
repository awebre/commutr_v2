import CoreImage
import CoreText
import Vision

struct TripReading {
    let label: String
    let distance: Decimal
    let unit: String
    let crop: CGImage
}

enum TripDisplayReader {
    static func read(_ data: Data, onText: ([String]) -> Void = { _ in }) throws -> TripReading? {
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        let lines = try PumpDisplayReader.recognize(VNImageRequestHandler(ciImage: image))
        onText(lines.map(\.text))
        let markers = lines.filter { $0.text.range(of: #"(?i)^\s*(?:trip\s*[ab]?|[ab])(?=\s|[0-9]|$)"#, options: .regularExpression) != nil }
        let labels = markers.map { $0.text.uppercased().replacingOccurrences(of: "TRIP", with: "").trimmingCharacters(in: .whitespaces).first }
        if labels.contains("A") && labels.contains("B") { return nil }
        let context = CIContext()
        if let heading = markers.first(where: { $0.text.range(of: #"(?i)^\s*trip\s*[12]\s*$"#, options: .regularExpression) != nil }) {
            guard markers.count == 1 else { return nil }
            return try numberedTrip(heading: heading, lines: lines, image: image, context: context)
        }
        let pattern = try NSRegularExpression(pattern: #"(?i)^\s*(trip\s*[ab]?|[ab])\s*([0-9]{1,4}[.,][0-9])\s*(km|mi|miles)[®™]?\s*$"#)
        var readings: [TripReading] = []
        for marker in markers {
            let box = marker.bounds
            let neighbors = lines.filter {
                $0.bounds.minX >= box.maxX - 0.002 &&
                abs($0.bounds.midY - box.midY) < max(box.height, $0.bounds.height) * 0.48
            }.sorted { $0.bounds.minX < $1.bounds.minX }
            var bounds = box
            var row = marker.text
            for next in neighbors {
                let isSeparateDistance = next.text.range(of: #"(?i)^\d{1,4}[.,]\d\s*(km|mi|miles)[®™]?$"#,
                                                        options: .regularExpression) != nil
                let gapLimit = isSeparateDistance ? 9 : 4
                guard next.bounds.minX - bounds.maxX < max(bounds.height * CGFloat(gapLimit), 0.018) else { break }
                row += " " + next.text
                bounds = bounds.union(next.bounds)
            }
            let rect = VNImageRectForNormalizedRect(bounds, Int(image.extent.width), Int(image.extent.height))
                .offsetBy(dx: image.extent.minX, dy: image.extent.minY)
            let cropRect = rect.insetBy(dx: -rect.height, dy: -rect.height * 0.7).intersection(image.extent)
            guard let crop = context.createCGImage(image, from: cropRect) else { continue }
            func parse(_ text: String) -> TripReading? {
                // Vision sometimes returns Cyrillic lookalikes in the km suffix on segmented LCDs.
                let text = text.replacingOccurrences(of: "к", with: "k")
                    .replacingOccurrences(of: "м", with: "m") as NSString
                guard let match = pattern.firstMatch(in: text as String, range: NSRange(location: 0, length: text.length)),
                      let distance = Decimal(string: text.substring(with: match.range(at: 2)).replacingOccurrences(of: ",", with: ".")),
                      distance > 0 else { return nil }
                let label = text.substring(with: match.range(at: 1)).uppercased()
                    .replacingOccurrences(of: "TRIP", with: "").trimmingCharacters(in: .whitespaces)
                return TripReading(label: label.isEmpty ? "Trip" : "Trip " + label, distance: distance,
                                   unit: text.substring(with: match.range(at: 3)).lowercased() == "km" ? "km" : "mi", crop: crop)
            }

            guard let original = parse(row) else { continue }
            let tokens = try PumpDisplayReader.recognize(VNImageRequestHandler(cgImage: crop))
            let candidate = tokens.sorted { $0.bounds.midX < $1.bounds.midX }.map(\.text).joined(separator: " ")
            guard let confirmation = parse(candidate), confirmation.label == original.label,
                  confirmation.distance == original.distance, confirmation.unit == original.unit else { continue }
            readings.append(original)
        }
        if readings.isEmpty && markers.count <= 1,
           let recovered = try readBadgedDistance(in: image, lines: lines, context: context) {
            if let explicit = labels.compactMap({ $0 }).first, recovered.label.last != explicit { return nil }
            return recovered
        }
        guard let first = readings.first, readings.allSatisfy({
            $0.label == first.label && $0.distance == first.distance && $0.unit == first.unit
        }) else { return nil }
        return first
    }

    // A numbered trip page can show miles, MPG and average speed in adjacent columns.
    // Pair a decimal with its own distance unit directly below, then confirm both in a crop.
    private static func numberedTrip(heading: PumpDisplayReader.Line, lines: [PumpDisplayReader.Line],
                                     image: CIImage, context: CIContext) throws -> TripReading? {
        let units = lines.filter { ["mi", "miles", "km"].contains($0.text.lowercased()) }
        let numbers = lines.filter {
            $0.text.range(of: #"^\d{1,4}[.,]\d$"#, options: .regularExpression) != nil
        }
        let pairs = numbers.flatMap { number in
            units.compactMap { unit -> (PumpDisplayReader.Line, PumpDisplayReader.Line)? in
                let height = number.bounds.height
                let gap = number.bounds.midY - unit.bounds.midY
                guard gap > 0, gap < 1.8 * height, (number.bounds.minX...number.bounds.maxX).contains(unit.bounds.midX),
                      heading.bounds.midY > number.bounds.midY,
                      heading.bounds.midY - number.bounds.midY < 6 * max(height, heading.bounds.height)
                else { return nil }
                return (number, unit)
            }
        }
        guard pairs.count == 1, let (number, unit) = pairs.first else { return nil }
        // Confirm this is the trip statistics grid, with a neighboring economy or speed column.
        guard lines.contains(where: { line in
            ["mpg", "mph", "km/h", "l/100km"].contains(line.text.lowercased()) &&
            abs(line.bounds.midY - unit.bounds.midY) < unit.bounds.height &&
            !line.bounds.intersects(unit.bounds)
        }) else { return nil }
        let bounds = number.bounds.union(unit.bounds)
        let size = image.extent.size
        func crop(_ bounds: CGRect) -> CGImage? {
            let rect = VNImageRectForNormalizedRect(bounds, Int(size.width), Int(size.height))
                .offsetBy(dx: image.extent.minX, dy: image.extent.minY).intersection(image.extent)
            return context.createCGImage(image, from: rect)
        }
        let padded = bounds.insetBy(dx: -number.bounds.width * 0.15, dy: -number.bounds.height * 0.15)
        guard let column = crop(padded) else { return nil }
        let second = try PumpDisplayReader.recognize(VNImageRequestHandler(cgImage: column))
        let confirmed = second.sorted { $0.bounds.midY > $1.bounds.midY }.map(\.text)
            .joined().lowercased().filter { !$0.isWhitespace }
        guard confirmed == (number.text + unit.text).lowercased(),
              let distance = Decimal(string: number.text.replacingOccurrences(of: ",", with: ".")), distance > 0,
              let review = crop(padded.union(heading.bounds).insetBy(dx: -0.01, dy: -0.01)) else { return nil }
        return TripReading(label: "Trip " + heading.text.filter(\.isNumber), distance: distance,
                           unit: unit.text.lowercased() == "km" ? "km" : "mi", crop: review)
    }

    // Some dashboards put A/B inside a square well to the left of the distance.
    // Vision can read the digits while skipping this single-character control.
    private static func readBadgedDistance(in image: CIImage, lines: [PumpDisplayReader.Line],
                                           context: CIContext) throws -> TripReading? {
        let distances = lines.filter {
            $0.text.range(of: #"(?i)^\s*[0-9]{1,4}[.,][0-9]\s*(km|mi|miles)[®™]?\s*$"#, options: .regularExpression) != nil
        }
        guard distances.count == 1, let line = distances.first else { return nil }
        let row = VNImageRectForNormalizedRect(line.bounds, Int(image.extent.width), Int(image.extent.height))
            .offsetBy(dx: image.extent.minX, dy: image.extent.minY)
        let height = row.height
        let region = CGRect(x: row.minX - 9 * height, y: row.midY - 1.5 * height,
                            width: 9 * height, height: 3 * height).integral.intersection(image.extent)
        guard !region.isEmpty, let strip = context.createCGImage(image, from: region) else { return nil }
        let request = VNDetectRectanglesRequest()
        request.minimumAspectRatio = 0.7
        request.minimumSize = 0.1
        request.minimumConfidence = 0.5
        request.maximumObservations = 8
        try VNImageRequestHandler(cgImage: strip).perform([request])
        var badges: [(String, CGRect)] = []
        for rectangle in request.results ?? [] {
            let box = VNImageRectForNormalizedRect(rectangle.boundingBox, strip.width, strip.height)
                .offsetBy(dx: region.minX, dy: region.minY)
            guard (0.8...1.9).contains(box.height / height), abs(box.midY - row.midY) < 0.4 * height else { continue }
            let interior = box.insetBy(dx: box.width * 0.12, dy: box.height * 0.12)
            if let badge = context.createCGImage(image, from: interior),
               let letter = BadgeGlyph.letter(in: badge) {
                badges.append((letter, box))
            }
        }
        // Some trip selectors use arrows around a bare letter instead of a boxed badge.
        if badges.isEmpty, lines.contains(where: { $0.text.localizedCaseInsensitiveContains("reset") }),
           lines.contains(where: { $0.text.localizedCaseInsensitiveContains("range") }) {
            let upper = row.midY + 0.25 * height
            for offset in 1...8 {
                let window = CGRect(x: row.minX - CGFloat(offset + 1) * height, y: upper - 0.6 * height,
                                    width: 2.25 * height, height: 1.2 * height).intersection(image.extent)
                guard !window.isEmpty, window.maxX <= row.minX else { continue }
                let crop = image.cropped(to: window)
                let scale = 120 / window.height
                let scaled = crop.transformed(by: .init(scaleX: scale, y: scale))
                guard let cg = context.createCGImage(scaled, from: scaled.extent) else { continue }
                if let letter = try selectorLetter(in: cg) {
                    badges.append((letter, window))
                }
            }
            if let first = badges.first, badges.allSatisfy({ $0.0 == first.0 && $0.1.intersects(first.1) }) {
                badges = [first]
            }
            if badges.isEmpty,
               let selector = try readInlineSelector(in: image, distance: line, lines: lines, context: context) {
                badges = [selector]
            }
        }
        guard badges.count == 1, let (letter, box) = badges.first,
              let digits = line.text.split(whereSeparator: { !$0.isNumber && $0 != "." && $0 != "," }).first,
              let distance = Decimal(string: digits.replacingOccurrences(of: ",", with: ".")), distance > 0 else { return nil }
        let numberCrop = row.insetBy(dx: -0.4 * height, dy: -0.35 * height).intersection(image.extent)
        guard let numberImage = context.createCGImage(image, from: numberCrop) else { return nil }
        let second = try PumpDisplayReader.recognize(VNImageRequestHandler(cgImage: numberImage))
        func compact(_ value: String) -> String {
            value.lowercased().filter { !$0.isWhitespace }.trimmingCharacters(in: CharacterSet(charactersIn: "®™"))
        }
        func confirms(_ tokens: [PumpDisplayReader.Line]) -> Bool {
            tokens.count == 1 && compact(tokens[0].text) == compact(line.text)
        }
        let review = box.union(row).insetBy(dx: -height * 0.4, dy: -height * 0.35).intersection(image.extent)
        if !confirms(second) {
            let scale = 160 / review.height
            let scaled = image.cropped(to: review).transformed(by: .init(scaleX: scale, y: scale))
            guard let cg = context.createCGImage(scaled, from: scaled.extent),
                  confirms(try PumpDisplayReader.recognize(VNImageRequestHandler(cgImage: cg)).filter { $0.text.contains(where: \.isNumber) }) else { return nil }
        }
        guard let crop = context.createCGImage(image, from: review) else { return nil }
        return TripReading(label: "Trip " + letter, distance: distance,
                           unit: compact(line.text).hasSuffix("km") ? "km" : "mi", crop: crop)
    }

    private static func readInlineSelector(in image: CIImage, distance: PumpDisplayReader.Line,
                                           lines: [PumpDisplayReader.Line], context: CIContext) throws -> (String, CGRect)? {
        let bounds = distance.bounds
        let height = bounds.height
        // The arrow selector is aligned with the distance, directly above its Reset control.
        guard lines.contains(where: {
            let gap = bounds.midY - $0.bounds.midY
            return $0.text.range(of: #"(?i)\breset\s*$"#, options: .regularExpression) != nil &&
                gap > height && gap < 2.5 * height && $0.bounds.maxX > bounds.minX &&
                $0.bounds.minX < bounds.minX + 0.5 * bounds.width
        }) else { return nil }

        let row = VNImageRectForNormalizedRect(bounds, Int(image.extent.width), Int(image.extent.height))
            .offsetBy(dx: image.extent.minX, dy: image.extent.minY)
        let pixelHeight = row.height
        let window = CGRect(x: row.minX - 4.15 * pixelHeight, y: row.midY - 0.72 * pixelHeight,
                            width: 1.47 * pixelHeight, height: 1.25 * pixelHeight).intersection(image.extent)
        guard !window.isEmpty else { return nil }
        let crop = image.cropped(to: window)
        let letters = try [100.0, 160.0].flatMap { targetHeight -> [String] in
            let scale = targetHeight / window.height
            let scaled = crop.transformed(by: .init(scaleX: scale, y: scale))
            let contrasted = scaled.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.8])
            return try [scaled, contrasted].compactMap { rendition in
                guard let cg = context.createCGImage(rendition, from: rendition.extent) else { return nil }
                return try selectorLetter(in: cg)
            }
        }
        guard letters.count >= 2, let letter = letters.first, letters.allSatisfy({ $0 == letter }) else { return nil }
        return (letter, window)
    }

    private static func selectorLetter(in image: CGImage) throws -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        guard let observations = request.results, observations.count == 1,
              let letter = observations[0].topCandidates(1).first, ["A", "B"].contains(letter.string),
              letter.confidence >= 0.5 else { return nil }
        return letter.string
    }
}

// Compare an isolated, bright badge glyph against system-font letters and digits.
// Competing characters provide a rejection margin for blurry or unrelated icons.
private enum BadgeGlyph {
    private static let side = 32
    private static let references: [(String, [Bool])] = {
        let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 24, nil)
        return "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".compactMap { character in
            var code = String(character).utf16.first!
            var glyph: CGGlyph = 0
            guard CTFontGetGlyphsForCharacters(font, &code, &glyph, 1),
                  let path = CTFontCreatePathForGlyph(font, glyph, nil),
                  let canvas = bitmap() else { return nil }
            let bounds = path.boundingBoxOfPath
            canvas.translateBy(x: 3 - bounds.minX, y: 3 - bounds.minY)
            canvas.addPath(path)
            canvas.setFillColor(gray: 1, alpha: 1)
            canvas.fillPath()
            return mask(canvas).map { (String(character), $0) }
        }
    }()

    private static func bitmap() -> CGContext? {
        CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
    }

    private static func mask(_ canvas: CGContext) -> [Bool]? {
        guard let data = canvas.data else { return nil }
        let pixels = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: side * side)
        let sorted = pixels.sorted()
        let background = Int(sorted[pixels.count / 2])
        let foreground = Int(sorted[pixels.count * 97 / 100])
        guard foreground - background >= 28 else { return nil }
        let threshold = (background + foreground) / 2
        let ink = pixels.indices.filter { Int(pixels[$0]) > threshold }
        let xs = ink.map { $0 % side }, ys = ink.map { $0 / side }
        guard let x = xs.min(), let right = xs.max(), let y = ys.min(), let bottom = ys.max(),
              right - x >= 4, bottom - y >= 6 else { return nil }
        let width = right - x + 1, height = bottom - y + 1
        return (0..<side * side).map { index in
            Int(pixels[(y + (index / side) * height / side) * side + x + (index % side) * width / side]) > threshold
        }
    }

    static func letter(in image: CGImage) -> String? {
        guard let canvas = bitmap() else { return nil }
        canvas.interpolationQuality = .high
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let sample = mask(canvas) else { return nil }
        let scores = references.map { letter, reference in
            (letter, Double(zip(reference, sample).filter { $0 != $1 }.count) / Double(sample.count))
        }.sorted { $0.1 < $1.1 }
        guard scores.count >= 2, ["A", "B"].contains(scores[0].0),
              scores[0].1 < 0.23, scores[1].1 - scores[0].1 > 0.035 else { return nil }
        return scores[0].0
    }
}
