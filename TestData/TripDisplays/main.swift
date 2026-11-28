import Foundation

struct Example: Decodable {
    let image: String
    let split: String
    let label: String?
    let distance: Decimal?
    let unit: String?
}

let examples = try JSONDecoder().decode([Example].self, from: Data(contentsOf: URL(fileURLWithPath: "manifest.json")))
for split in ["development", "holdout"] where CommandLine.arguments.dropFirst().contains(split) {
    var counts: [String: Int] = [:]
    for example in examples where example.split == split {
        let reading = try TripDisplayReader.read(Data(contentsOf: URL(fileURLWithPath: "images/\(example.image).jpg")))
        let result: String
        if let reading {
            result = reading.label == example.label && reading.unit == example.unit && reading.distance == example.distance ? "correct" : "wrong"
            print(example.image, reading.label, reading.distance, reading.unit, result)
        } else {
            result = example.distance == nil ? "correct rejection" : "omission"
            print(example.image, result)
        }
        counts[result, default: 0] += 1
    }
    print(split, ["correct", "wrong", "omission", "correct rejection"].map { "\($0)=\(counts[$0, default: 0])" }.joined(separator: ", "))
}
