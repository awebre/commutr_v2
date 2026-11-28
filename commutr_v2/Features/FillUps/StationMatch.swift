import CoreLocation
import ImageIO

enum StationMatch {
    struct Candidate {
        let station: GasStation
        let distance: Double
    }

    struct Option {
        let candidate: Candidate
        let evidence: String?
    }

    static func location(in data: Data) -> CLLocation? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any],
              let latitude = gps[kCGImagePropertyGPSLatitude as String] as? Double,
              let longitude = gps[kCGImagePropertyGPSLongitude as String] as? Double,
              let ns = gps[kCGImagePropertyGPSLatitudeRef as String] as? String, ["N", "S"].contains(ns),
              let ew = gps[kCGImagePropertyGPSLongitudeRef as String] as? String, ["E", "W"].contains(ew),
              (0...90).contains(latitude), (0...180).contains(longitude) else { return nil }
        return CLLocation(latitude: ns == "S" ? -latitude : latitude, longitude: ew == "W" ? -longitude : longitude)
    }

    static func options(_ candidates: [Candidate], text: [String]) -> [Option] {
        func words(_ text: String) -> [String] {
            text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        }
        let lines = text.map { " " + words($0).joined(separator: " ") + " " }
        let generic = ["gas", "station", "fuel", "gasoline", "service", "store", "food", "mart", "the"]
        let options = candidates.filter { $0.distance <= 250 }.map { candidate in
            let station = candidate.station
            let name = words(station.name)
            let address = words(station.address)
            func contains(_ tokens: [String]) -> Bool {
                let phrase = " " + tokens.joined(separator: " ") + " "
                return lines.contains { $0.contains(phrase) }
            }
            var evidence: String?
            if address.count >= 2, address.first?.first?.isNumber == true, contains(address) {
                evidence = station.address
            } else if name.contains(where: { $0.count >= 2 && $0.contains(where: \.isLetter) && !generic.contains($0) }), contains(name) {
                evidence = station.name
            }
            return Option(candidate: candidate, evidence: evidence)
        }
        return options.sorted {
            if ($0.evidence != nil) != ($1.evidence != nil) { return $0.evidence != nil }
            return $0.candidate.distance < $1.candidate.distance
        }
    }

    static func suggested(_ options: [Option]) -> GasStation? {
        guard let first = options.first else { return nil }
        if first.evidence != nil {
            return options.dropFirst().contains { $0.evidence != nil } ? nil : first.candidate.station
        }
        guard first.candidate.distance <= 50,
              options.dropFirst().first.map({ $0.candidate.distance > 150 }) ?? true else { return nil }
        return first.candidate.station
    }
}
