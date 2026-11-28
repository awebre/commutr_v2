import SwiftUI

struct MarkerIcon: Identifiable, Equatable {
    let rawValue: String
    let symbol: String
    let title: String
    private let searchText: String
    var id: String { rawValue }

    private init(_ name: String, _ title: String, _ keywords: String = "", storedAs: String? = nil) {
        rawValue = storedAs ?? name
        self.title = title
        searchText = "\(title) \(name) \(keywords)".lowercased()
        if name == "tire", #unavailable(iOS 18) {
            symbol = "circle.circle"
        } else {
            symbol = name
        }
    }

    init(stored: String?) {
        self = stored.flatMap { Self.byID[$0] } ?? .flag
    }

    static let flag = Self("flag", "Flag", "event milestone")
    static let wheel = Self("tire", "Wheel", "new tires tyres rotation alignment puncture", storedAs: "wheel")

    struct Group: Identifiable {
        let title: String
        let icons: [MarkerIcon]
        var id: String { title }

        init(_ title: String, _ icons: [MarkerIcon]) {
            self.title = title
            self.icons = icons
        }
    }

    static let groups: [Group] = [
        Group("Maintenance", [
            Self("oilcan", "Oil change", "lubrication filter motor oil service"),
            wheel,
            Self("wrench.adjustable", "Service", "mechanic repair maintenance", storedAs: "service"),
            Self("engine.combustion", "Engine", "motor tune up"),
            Self("battery.100percent", "Battery", "replacement voltage"),
            Self("windshield.front.and.wiper", "Wipers", "blades windshield washer"),
            Self("fan", "Fan", "air conditioning cooling ac"),
            Self("drop", "Fluids", "brake fluid coolant flush"),
            Self("air.purifier", "Air filter", "cabin intake"),
            Self("thermometer.medium", "Temperature", "coolant overheating thermostat"),
            Self("steeringwheel", "Steering", "alignment handling"),
            Self("hammer", "Bodywork", "dent panel repair"),
            Self("paintbrush", "Paint", "scratch touch up"),
            Self("sparkles", "Car wash", "detailing cleaning wax"),
            Self("key", "Key", "fob replacement"),
            Self("screwdriver", "Installation", "upgrade accessory tools")
        ]),
        Group("Driving", [
            Self("point.topleft.down.to.point.bottomright.curvepath", "Route", "new detour commute change", storedAs: "route"),
            Self("road.lanes", "Highway", "freeway motorway interstate"),
            Self("car.2", "Traffic", "congestion city driving"),
            Self("fuelpump", "Fuel", "gas petrol station grade octane"),
            Self("ev.charger", "Charging", "electric ev plug"),
            Self("speedometer", "Speed", "cruise control"),
            Self("parkingsign", "Parking", "garage"),
            Self("car.side", "Car", "vehicle"),
            Self("bolt.car", "Electric car", "hybrid ev"),
            Self("carseat.left", "Car seat", "child passenger"),
            Self("truck.box", "Moving", "cargo hauling load"),
            Self("map", "Road trip", "vacation travel journey"),
            Self("signpost.right", "Turn", "junction exit detour"),
            Self("ferry", "Ferry", "boat crossing")
        ]),
        Group("Weather & terrain", [
            Self("leaf", "Leaf", "eco efficiency autumn fall"),
            Self("snowflake", "Winter", "cold frost ice"),
            Self("sun.max", "Sun", "summer hot heat"),
            Self("cloud.rain", "Rain", "storm wet"),
            Self("cloud.snow", "Snow", "blizzard winter"),
            Self("wind", "Wind", "headwind tailwind"),
            Self("cloud.fog", "Fog", "mist visibility"),
            Self("mountain.2", "Mountains", "hills grade elevation"),
            Self("tree", "Forest", "woods park"),
            Self("water.waves", "Water", "flood coast"),
            Self("sunrise", "Sunrise", "dawn morning"),
            Self("moon", "Night", "dark evening")
        ]),
        Group("Trips & places", [
            Self("house", "Home", "house move residence"),
            Self("briefcase", "Work", "office job commute"),
            Self("building.2", "City", "urban downtown"),
            Self("graduationcap", "School", "college campus"),
            Self("cart", "Shopping", "errands groceries"),
            Self("suitcase", "Vacation", "holiday travel"),
            Self("tent", "Camping", "campsite outdoors"),
            Self("airplane", "Airport", "flight"),
            Self("bicycle", "Cycling", "bike rack"),
            Self("bus", "Bus", "transit"),
            Self("train.side.front.car", "Train", "rail transit"),
            Self("location", "Location", "destination place")
        ]),
        Group("General", [
            flag,
            Self("star", "Star", "favorite milestone"),
            Self("bookmark", "Bookmark", "save highlight"),
            Self("calendar", "Calendar", "appointment date"),
            Self("clock", "Time", "schedule"),
            Self("exclamationmark.triangle", "Warning", "problem issue alert"),
            Self("checkmark.circle", "Complete", "done inspection passed"),
            Self("note.text", "Note", "memo log"),
            Self("camera", "Photo", "picture"),
            Self("heart", "Favorite", "love"),
            Self("creditcard", "Payment", "bill cost spending"),
            Self("tag", "Tag", "price label")
        ])
    ]

    private static let byID = Dictionary(uniqueKeysWithValues: groups.flatMap(\.icons).map { ($0.id, $0) })

    static func matching(_ query: String) -> [Group] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return groups }
        return groups.compactMap { group in
            let category = group.title.lowercased()
            let icons = group.icons.filter { icon in
                words.allSatisfy { icon.searchText.contains($0) || category.contains($0) }
            }
            return icons.isEmpty ? nil : Group(group.title, icons)
        }
    }
}

struct MarkerIconPicker: View {
    @Binding var selection: MarkerIcon
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .caption) private var columnWidth: CGFloat = 84

    var body: some View {
        let groups = MarkerIcon.matching(query)
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: columnWidth))], spacing: 8) {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.icons) { icon in
                            let selected = selection == icon
                            Button {
                                selection = icon
                                dismiss()
                            } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: icon.symbol).font(.title2)
                                    Text(icon.title).font(.caption).multilineTextAlignment(.center)
                                }
                                .padding(6)
                                .frame(maxWidth: .infinity, minHeight: 66)
                                .background(selected ? Color.teal.opacity(0.14) : Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
                                .overlay(alignment: .topTrailing) {
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill").font(.caption)
                                            .foregroundStyle(.teal).padding(4)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(icon.title)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityIdentifier("marker-icon-\(icon.id)")
                        }
                    } header: {
                        Text(group.title)
                            .font(.headline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 12)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .overlay { if groups.isEmpty { ContentUnavailableView.search(text: query) } }
        .navigationTitle("Marker icon")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search icons")
    }
}
