import Charts
import SwiftData
import SwiftUI

struct VehicleChartsView: View {
    @Query private var fillUps: [FillUp]

    @State private var range = HistoryRange.threeMonths
    let vehicle: Vehicle
    @Query private var vehicleEvents: [VehicleEvent]
    private var events: [VehicleEvent] { vehicleEvents.filter { $0.serviceVisit?.showOnCharts ?? true } }
    private struct MarkerEditor: Identifiable {
        let id = UUID()
        let date: Date
        var event: VehicleEvent?
    }
    @State private var editingMarker: MarkerEditor?
    @State private var markerRows: [Metric: Int] = [:]
    @ScaledMetric(relativeTo: .caption) private var markerFontSize: CGFloat = 12
    @State private var selections: [Metric: ObjectIdentifier] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale = VerticalScale.fit

    private enum HistoryRange: String, CaseIterable {
        case threeMonths = "3M", sixMonths = "6M", year = "1Y", all = "All"

        var months: Int? {
            switch self {
            case .threeMonths: 3
            case .sixMonths: 6
            case .year: 12
            case .all: nil
            }
        }
    }

    private enum VerticalScale: String, CaseIterable {
        case fit = "Fit readings", zero = "Start at zero"
    }

    private var end: Date {
        [fillUps.last?.date, vehicleEvents.first.flatMap { VehicleEvent.date(for: $0.day) }].compactMap { $0 }.max() ?? .now
    }
    private var start: Date? {
        range.months.flatMap { months in
            Calendar.current.date(byAdding: .month, value: -months, to: end)
                .map { Calendar.current.startOfDay(for: $0) }
        }
    }
    private var history: [FillUp] {
        let cutoff = start ?? .distantPast
        return fillUps.filter { $0.date.map { $0 >= cutoff } ?? false }
    }

    @Binding var target: Metric?

    init(vehicle: Vehicle, target: Binding<Metric?>) {
        self.vehicle = vehicle
        let vehicleID = vehicle.id
        _vehicleEvents = Query(filter: #Predicate<VehicleEvent> { $0.vehicle?.persistentModelID == vehicleID },
                        sort: [SortDescriptor(\.day, order: .reverse), SortDescriptor(\.label)])
        _target = target
        _fillUps = Query(filter: #Predicate<FillUp> { $0.vehicle?.persistentModelID == vehicleID },
                         sort: [SortDescriptor(\.date)])
    }

    var body: some View {
        charts
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !events.isEmpty {
                        Menu {
                            ForEach(events) { event in
                                if let date = VehicleEvent.date(for: event.day) {
                                    Button(event.label + " · " + date.formatted(date: .abbreviated, time: .omitted)) {
                                        editingMarker = MarkerEditor(date: date, event: event)
                                    }
                                }
                            }
                        } label: {
                            Label("Saved markers", systemImage: "list.bullet")
                        }
                    }
                    Button("Add marker", systemImage: "flag") {
                        editingMarker = MarkerEditor(date: .now)
                    }
                }
            }
            .sheet(item: $editingMarker) { editor in
                if let event = editor.event, event.serviceVisit != nil {
                    NavigationStack {
                        ServiceVisitDetail(vehicle: vehicle, event: event)
                            .toolbar { ToolbarItem(placement: .cancellationAction) {
                                Button("Close") { editingMarker = nil }
                            } }
                    }
                } else {
                    ChartMarkerView(vehicle: vehicle, event: editor.event, date: editor.date, history: fillUps)
                }
            }
    }

    @ViewBuilder private var charts: some View {
        if fillUps.isEmpty && !vehicleEvents.contains(where: { $0.serviceVisit != nil }) {
            ContentUnavailableView("No fill-ups yet", systemImage: "chart.xyaxis.line",
                                   description: Text("Add a fill-up on Home to see this vehicle’s charts."))
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Picker("History range", selection: $range) {
                            ForEach(HistoryRange.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Picker("Vertical scale", selection: $scale) {
                            ForEach(VerticalScale.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.menu)
                        if !fillUps.isEmpty {
                            ForEach(Metric.homeAverages + [.cost], id: \.self) { metric in
                                card(for: metric, history: history).id(metric)
                            }
                        }
                        OwnershipCostView(vehicle: vehicle, start: start, end: end, zeroScale: scale == .zero)
                        if !fillUps.isEmpty { StationComparison(history: history) }
                    }
                    .padding()
                }
                .task(id: target) {
                    guard let target else { return }
                    proxy.scrollTo(target, anchor: .top)
                    self.target = nil
                }
            }
            .background(Color(.systemGroupedBackground))
        }
    }

    private func card(for metric: Metric, history: [FillUp]) -> some View {
        let points = history.compactMap { fillUp -> Reading? in
            guard let date = fillUp.date, let value = metric.value(for: fillUp) else { return nil }
            return Reading(fillUp: fillUp, date: date, value: value)
        }

        let marked = events.filter { event in
            guard let date = VehicleEvent.date(for: event.day) else { return false }
            return date >= (start ?? .distantPast) && date <= end
        }
        let firstDate = min(points.first?.date ?? end, marked.last.flatMap { VehicleEvent.date(for: $0.day) } ?? end,
                            end.addingTimeInterval(-86400))
        let dates = (start ?? firstDate)...end
        let midpoint = dates.lowerBound.addingTimeInterval(end.timeIntervalSince(dates.lowerBound) / 2)
        let groups = Dictionary(grouping: marked, by: \.day).values.compactMap { MarkerGroup($0, fontSize: markerFontSize) }
            .sorted { $0.date < $1.date }
        let leftInset = groups.filter { $0.date <= midpoint }.map(\.width).max().map { $0 / 2 + 3 } ?? 4
        let rightInset = groups.filter { $0.date > midpoint }.map(\.width).max().map { $0 / 2 + 3 } ?? 4
        let rowHeight = max(44, markerFontSize + 26)
        let headerHeight = groups.isEmpty ? 0 : CGFloat(max(1, markerRows[metric] ?? 1)) * rowHeight
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(metric.rawValue).font(.headline)
                Spacer()
                NavigationLink {
                    SeasonalComparisonView(fillUps: fillUps, metric: metric)
                } label: {
                    Text("Compare years").font(.subheadline)
                }
                .accessibilityIdentifier("compare-years-\(metric.rawValue)")
            }
            if let reading = points.first(where: { $0.id == selections[metric] }) ?? points.last {
                let selectedEvent = marked.first { $0.day == VehicleEvent.day(for: reading.date) }
                let domain = verticalDomain(points)
                let fraction = (reading.value - domain.lowerBound) / (domain.upperBound - domain.lowerBound)
                HStack(spacing: 8) {
                    ZStack {
                        ForEach([false, true], id: \.self) { filled in
                            Circle().trim(from: 0, to: 0.75 * (filled ? fraction : 1))
                                .stroke(.teal.opacity(filled ? 1 : 0.3), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                .rotationEffect(.degrees(135))
                        }
                        Image(systemName: metric.symbol).font(.system(size: 11, weight: .semibold))
                    }
                    .frame(width: 25, height: 25)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: fraction)
                    .accessibilityHidden(true)
                    Text(metric.compactValue(reading.value)).font(.subheadline.weight(.semibold).monospacedDigit())
                    Spacer()
                    Text(reading.date, format: .dateTime.month(.abbreviated).day().year())
                        .font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAdjustableAction { direction in
                    guard let index = points.firstIndex(where: { $0.id == reading.id }) else { return }
                    switch direction {
                    case .increment: selections[metric] = points[min(index + 1, points.count - 1)].id
                    case .decrement: selections[metric] = points[max(index - 1, 0)].id
                    @unknown default: break
                    }
                }
                Chart {
                    ForEach(points) { point in
                        LineMark(x: .value("Date", point.date), y: .value(metric.unit, point.value))
                            .symbol(.circle)
                            .symbolSize(point.id == reading.id ? 65 : (points.count > 20 ? 8 : 20))
                            .accessibilityLabel(point.date.formatted(date: .abbreviated, time: .omitted))
                            .accessibilityValue(metric.formatted(point.value))
                    }
                }
                .foregroundStyle(.teal)
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        if let frame = proxy.plotFrame {
                            let plot = geometry[frame]
                            let pills = MarkerGroup.placements(groups) { date in
                                proxy.position(forX: date).map { plot.minX + $0 }
                            }
                            ZStack(alignment: .topLeading) {
                                Canvas { canvas, _ in
                                    for pill in pills {
                                        let top = plot.minY + CGFloat(pill.row) * rowHeight + rowHeight / 2 + (markerFontSize + 16) / 2
                                        var line = Path()
                                        line.move(to: CGPoint(x: pill.x, y: top))
                                        line.addLine(to: CGPoint(x: pill.x, y: plot.maxY))
                                        canvas.stroke(line, with: .color(.teal.opacity(0.7)),
                                                      style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.1, 4]))
                                    }
                                }
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                                ChartPointGesture { location, held in
                                    guard plot.insetBy(dx: -5, dy: -5).contains(location) else { return }
                                    let local = CGPoint(x: location.x - plot.minX, y: location.y - plot.minY)
                                    func distance(_ p: Reading) -> Double {
                                        guard let x = proxy.position(forX: p.date), let y = proxy.position(forY: p.value) else { return .infinity }
                                        return hypot(x - local.x, y - local.y)
                                    }
                                    let closest = points.min { distance($0) < distance($1) }
                                    let nearbyMarkers = marked.filter { event in
                                        guard let date = VehicleEvent.date(for: event.day), let x = proxy.position(forX: date) else { return false }
                                        return abs(x - local.x) <= 8
                                    }
                                    if !held, let marker = nearbyMarkers.first, let date = VehicleEvent.date(for: marker.day) {
                                        editingMarker = MarkerEditor(date: date, event: marker)
                                    } else if held, let date: Date = proxy.value(atX: local.x) {
                                        let day = closest.flatMap { distance($0) <= 12 ? $0.date : nil } ?? date
                                        editingMarker = MarkerEditor(date: day)
                                    } else {
                                        selections[metric] = closest?.id
                                    }
                                }
                                .accessibilityHidden(true)
                                ForEach(pills, id: \.group.day) { pill in
                                    MarkerPill(group: pill.group, fontSize: markerFontSize, hitHeight: rowHeight,
                                               metric: metric) { event in
                                        editingMarker = MarkerEditor(date: pill.group.date, event: event)
                                    }
                                    .position(x: pill.x, y: plot.minY + (CGFloat(pill.row) + 0.5) * rowHeight)
                                }
                            }
                            .onChange(of: pills.map(\.row).max() ?? 0, initial: true) { _, lastRow in
                                markerRows[metric] = lastRow + 1
                            }
                        }
                    }
                }
                .chartYScale(domain: domain, range: .plotDimension(startPadding: 2, endPadding: headerHeight + 2))
                .chartXScale(domain: dates, range: .plotDimension(startPadding: leftInset, endPadding: rightInset))
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
                .frame(height: 150 + headerHeight)
                if selectedEvent == nil {
                    Button("Add marker", systemImage: "flag") { editingMarker = MarkerEditor(date: reading.date) }
                        .font(.subheadline)
                        .accessibilityIdentifier("marker-\(metric.rawValue)")
                }
            } else {
                Text("No readings available").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func verticalDomain(_ points: [Reading]) -> ClosedRange<Double> {
        let values = points.map(\.value)
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let padding = max((high - low) * 0.12, high * 0.025, 0.01)
        let lowerBound = scale == .zero ? 0 : max(0, low - padding)
        return lowerBound...(high + padding)
    }

    private struct Reading: Identifiable {
        let fillUp: FillUp
        var id: ObjectIdentifier { fillUp.viewID }
        let date: Date
        let value: Double
    }

    enum Metric: String {
        static let homeAverages: [Self] = [.economy, .range, .tank, .price]

        case economy = "Fuel economy · MPG"
        case price = "Pump price · $/gal"
        case cost = "Cost per mile · ¢/mi"

        case range = "Range · mi"
        case tank = "Cost per tank · $"

        var unit: String {
            switch self {
            case .range: "miles"
            case .tank: "dollars"
            case .economy: "miles per gallon"
            case .price: "dollars per gallon"
            case .cost: "cents per mile"
            }
        }

        var symbol: String {
            switch self {
            case .economy: "leaf.fill"
            case .range: "road.lanes"
            case .tank: "creditcard.fill"
            case .price: "fuelpump.fill"
            case .cost: "dollarsign"
            }
        }

        func compactValue(_ value: Double) -> String {
            switch self {
            case .economy: "\(value.formatted(.number.precision(.fractionLength(0...2)))) MPG"
            case .range: "\(value.formatted(.number.precision(.fractionLength(0...1)))) mi"
            case .tank: value.formatted(.currency(code: "USD"))
            case .price: "\(value.formatted(.currency(code: "USD").precision(.fractionLength(3))))/gal"
            case .cost: "\(value.formatted(.number.precision(.fractionLength(0...3)))) ¢/mi"
            }
        }

        func formatted(_ value: Double) -> String {
            "\(value.formatted(.number.precision(.fractionLength(0...3)))) \(unit)"
        }

        func value(for fillUp: FillUp) -> Double? {
            let miles = fillUp.miles.map { NSDecimalNumber(decimal: $0).doubleValue }
            let gallons = fillUp.gallons.map { NSDecimalNumber(decimal: $0).doubleValue }
            let amount = fillUp.fuelAmount.map { NSDecimalNumber(decimal: $0).doubleValue }
            let price = fillUp.pricePerFuelAmount.map { NSDecimalNumber(decimal: $0).doubleValue }
            let unitPrice = fillUp.pricePerGallon.map { NSDecimalNumber(decimal: $0).doubleValue }

            switch self {
            case .range:
                guard let miles, miles > 0 else { return nil }
                return miles
            case .tank:
                guard let amount, amount > 0, let price, price > 0 else { return nil }
                return amount * price
            case .economy:
                guard let miles, miles > 0, let gallons, gallons > 0 else { return nil }
                return miles / gallons
            case .price:
                guard let unitPrice, unitPrice > 0 else { return nil }
                return unitPrice
            case .cost:
                guard let miles, miles > 0, let amount, amount > 0, let price, price > 0 else { return nil }
                return 100 * amount * price / miles
            }
        }
    }
}

private struct StationComparison: View {
    let history: [FillUp]
    @State private var byBrand = false

    @State private var metric = Metric.visits

    private enum Metric: String, CaseIterable {
        case visits = "Visits", spend = "Spending", price = "Avg $/gal"

        func value(for group: StationTotals) -> Decimal? {
            switch self {
            case .visits: Decimal(group.visits)
            case .spend: group.pricedGallons > 0 ? group.spend : nil
            case .price: group.averagePrice
            }
        }

        func label(_ value: Decimal) -> String {
            switch self {
            case .visits: value.formatted()
            case .spend: value.formatted(.currency(code: "USD"))
            case .price: value.formatted(.currency(code: "USD").precision(.fractionLength(3)))
            }
        }
    }

    var body: some View {
        let groups = StationTotals.group(history, byBrand: byBrand)
        VStack(alignment: .leading, spacing: 12) {
            Text("Station stats").font(.headline)
            Picker("Group fill-ups by", selection: $byBrand) {
                Text("Station").tag(false)
                Text("Brand").tag(true)
            }
            .pickerStyle(.segmented)
            if groups.isEmpty {
                Text("No fill-ups with a station in this range. Choose a station when logging or editing a fill-up.")
                    .foregroundStyle(.secondary)
            } else {
                Picker("Compare", selection: $metric) {
                    ForEach(Metric.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                let bars = groups.compactMap { group in
                    metric.value(for: group).map { (group: group, value: $0) }
                }.sorted { $0.value > $1.value }
                if let maximum = bars.first?.value, maximum > 0 {
                    ForEach(bars, id: \.group.id) { bar in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(bar.group.name).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(metric.label(bar.value)).font(.subheadline.monospacedDigit())
                            }
                            if !bar.group.address.isEmpty {
                                Text(bar.group.address).font(.caption).foregroundStyle(.secondary)
                            }
                            GeometryReader { geometry in
                                let fraction = NSDecimalNumber(decimal: bar.value / maximum).doubleValue
                                Capsule().fill(.teal).frame(width: geometry.size.width * fraction)
                            }
                            .frame(height: 10)
                            .accessibilityHidden(true)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel([bar.group.name, bar.group.address].filter { !$0.isEmpty }.joined(separator: ", "))
                        .accessibilityValue("\(metric.rawValue), \(metric.label(bar.value))")
                    }
                } else {
                    Text("No priced fill-ups in this range.").foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

struct StationTotals: Identifiable {
    let id: String
    let name: String
    let address: String
    var visits = 0
    var spend: Decimal = 0
    var pricedGallons: Decimal = 0
    var averagePrice: Decimal? { pricedGallons > 0 ? spend / pricedGallons : nil }

    // Map listings identify places, so infer a brand only from a recognizable listing name.
    private static let brands = ["Shell", "Chevron", "Texaco", "Exxon", "Mobil", "ExxonMobil",
                                 "Costco", "Sam’s Club", "Murphy USA", "Murphy Express", "Walmart",
                                 "Circle K", "7-Eleven", "Speedway", "Valero", "Marathon", "Sunoco",
                                 "BP", "Arco", "Phillips 66", "Conoco", "QuikTrip", "RaceTrac",
                                 "Buc-ee’s", "Kroger", "Wawa", "Sheetz", "Casey’s", "Love’s"]
    private static func tokens(_ name: String) -> [String] {
        name.lowercased().filter { $0 != "’" && $0 != "'" }.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
    private static let prefixes = brands.map { (name: $0, tokens: tokens($0)) }
    static func group(_ history: [FillUp], byBrand: Bool) -> [Self] {
        var totals = [String: Self]()
        for fill in history {
            guard let station = fill.linkedStation else { continue }
            let name: String
            if byBrand {
                let words = tokens(station.name)
                name = prefixes.first { words.starts(with: $0.tokens) }?.name ?? "Unidentified brand"
            } else {
                name = station.name
            }
            let key = byBrand ? name : station.placeID
            var row = totals[key] ?? Self(id: key, name: name, address: byBrand ? "" : station.address)
            row.visits += 1
            if let amount = fill.fuelAmount, amount > 0, let price = fill.pricePerFuelAmount, price > 0,
               let gallons = fill.gallons {
                row.spend += amount * price
                row.pricedGallons += gallons
            }
            totals[key] = row
        }
        return totals.values.sorted {
            if $0.visits != $1.visits { return $0.visits > $1.visits }
            if $0.name != $1.name { return $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            if $0.address != $1.address { return $0.address < $1.address }
            return $0.id < $1.id
        }
    }
}
