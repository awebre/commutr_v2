import Foundation

private struct Manifest: Decodable {
    let photos: [Photo]
}

private struct Photo: Decodable {
    struct Expected: Decodable {
        let gallons: String?
        let saleUsd: String?
        let pricePerGallonUsd: String?
    }

    let id: String
    let file: String
    let split: String
    let expected: Expected
}

private enum Outcome: String, CaseIterable {
    case complete = "Complete"
    case gallonsOnly = "Gallons only"
    case correctRejection = "Correct rejection"
    case manual = "Manual"
    case incorrect = "Incorrect"
    case error = "Error"
}

private func decimal(_ value: String?) -> Decimal? {
    value.flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
}

private func score(_ reading: PumpDisplayReading?, against expected: Photo.Expected) -> Outcome {
    let gallons = decimal(expected.gallons)
    guard let reading else { return gallons == nil ? .correctRejection : .manual }
    guard reading.gallons == gallons else { return .incorrect }

    let sale = decimal(expected.saleUsd)
    if let actualSale = reading.sale, actualSale != sale { return .incorrect }
    if let price = reading.pricePerGallon {
        if let expectedPrice = decimal(expected.pricePerGallonUsd) {
            guard price == expectedPrice else { return .incorrect }
        } else if let sale {
            let roundingTolerance = max(Decimal(1) / 100, reading.gallons / 2_000)
            guard abs(reading.gallons * price - sale) <= roundingTolerance else { return .incorrect }
        } else {
            return .incorrect
        }
    }
    return reading.sale != nil && reading.pricePerGallon != nil ? .complete : .gallonsOnly
}

private func run() throws {
    let arguments = CommandLine.arguments
    guard arguments.count == 3, ["development", "holdout", "all"].contains(arguments[2]) else {
        FileHandle.standardError.write(Data("Usage: bash benchmark.sh [development|holdout|all]\n".utf8))
        exit(2)
    }

    let path = URL(fileURLWithPath: arguments[1])
    let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: path))
    let split = arguments[2]
    let photos = manifest.photos.filter { split == "all" || $0.split == split }
    var counts: [Outcome: Int] = [:]

    for photo in photos {
        let url = path.deletingLastPathComponent().appendingPathComponent(photo.file)
        do {
            let reading = try PumpDisplayReader.read(Data(contentsOf: url))
            let outcome = score(reading, against: photo.expected)
            counts[outcome, default: 0] += 1
            let gallons = reading.map { String(describing: $0.gallons) } ?? "—"
            let sale = reading?.sale.map { String(describing: $0) } ?? "—"
            let price = reading?.pricePerGallon.map { String(describing: $0) } ?? "—"
            print("\(photo.id)\t\(outcome.rawValue)\t\(gallons) gal\t\(sale) USD\t\(price) USD/gal")
        } catch {
            counts[.error, default: 0] += 1
            print("\(photo.id)\t\(Outcome.error.rawValue)\t\(error.localizedDescription)")
        }
    }

    print("\n\(split) · \(photos.count) photos")
    for outcome in Outcome.allCases { print("\(outcome.rawValue)\t\(counts[outcome, default: 0])") }
}

do {
    try run()
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
