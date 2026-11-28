import Charts
import SwiftUI

struct SeasonalComparison {
    struct Month: Hashable {
        let year: Int
        let number: Int
    }

    struct Total {
        var numerator: Decimal = 0
        var denominator: Decimal = 0
        var count = 0

        var value: Double { NSDecimalNumber(decimal: numerator / denominator).doubleValue }
    }

    private(set) var totals: [Month: Total] = [:]
    var years: [Int] { Set(totals.keys.map(\.year)).sorted(by: >) }

    init(_ fillUps: [FillUp], metric: VehicleChartsView.Metric, calendar: Calendar = Calendar(identifier: .gregorian)) {
        for fillUp in fillUps {
            let values = fillUp.values
            guard let date = values.date, let contribution = metric.monthlyContribution(values) else { continue }
            let month = Month(year: calendar.component(.year, from: date),
                              number: calendar.component(.month, from: date))
            totals[month, default: Total()].numerator += contribution.numerator
            totals[month, default: Total()].denominator += contribution.denominator
            totals[month, default: Total()].count += 1
        }
    }

    struct Point: Identifiable {
        let month: Int
        let value: Double
        let segment: Int
        var id: Int { month }
    }

    func points(for year: Int) -> [Point] {
        var points: [Point] = []
        var segment = 0
        for month in 1...12 {
            guard let total = totals[Month(year: year, number: month)] else { continue }
            if points.last?.month != month - 1 { segment = month }
            points.append(Point(month: month, value: total.value, segment: segment))
        }
        return points
    }
}

struct SeasonalComparisonView: View {
    let fillUps: [FillUp]
    let metric: VehicleChartsView.Metric
    @State private var selectedYear: Int?
    @State private var selectedMonth: Int?
    @Environment(\.locale) private var locale

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        return calendar
    }

    var body: some View {
        let data = SeasonalComparison(fillUps, metric: metric, calendar: calendar)
        let years = data.years
        Group {
            if let latest = years.first {
                let year = selectedYear.flatMap { years.contains($0) ? $0 : nil } ?? latest
                let month = selectedMonth ?? data.points(for: year).last?.month ?? 1
                List {
                    Section {
                        Picker("Year", selection: Binding(get: { year }, set: {
                            selectedYear = $0
                            selectedMonth = nil
                        })) {
                            ForEach(years, id: \.self) { Text(String($0)).tag($0) }
                        }
                        plot(data, year: year, month: month)
                            .padding(.vertical, 8)
                    } footer: {
                        Text(metric.monthlyExplanation)
                    }
                    Section {
                        Picker("Month", selection: Binding(get: { month }, set: { selectedMonth = $0 })) {
                            ForEach(1...12, id: \.self) { Text(calendar.monthSymbols[$0 - 1]).tag($0) }
                        }
                        ForEach([year, year - 1], id: \.self) { comparisonYear in
                            let total = data.totals[.init(year: comparisonYear, number: month)]
                            HStack {
                                swatch(primary: comparisonYear == year)
                                Text(String(comparisonYear))
                                Spacer()
                                if let total {
                                    VStack(alignment: .trailing) {
                                        Text(metric.compactValue(total.value))
                                            .fontWeight(.semibold).monospacedDigit()
                                        Text(total.count == 1 ? "1 fill-up" : "\(total.count) fill-ups")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                } else {
                                    Text("No readings").foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            } else {
                ContentUnavailableView("No readings available", systemImage: metric.symbol,
                                       description: Text(metric.monthlyExplanation))
            }
        }
        .navigationTitle(metric.seasonalTitle)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func stroke(primary: Bool) -> StrokeStyle {
        StrokeStyle(lineWidth: 2, lineCap: .round, dash: primary ? [] : [4, 4])
    }

    private func swatch(primary: Bool) -> some View {
        Path { path in
            path.move(to: CGPoint(x: 0, y: 4))
            path.addLine(to: CGPoint(x: 24, y: 4))
        }
        .stroke(primary ? Color.teal : .secondary, style: stroke(primary: primary))
        .frame(width: 24, height: 8)
        .accessibilityHidden(true)
    }

    private func plot(_ data: SeasonalComparison, year: Int, month: Int) -> some View {
        Chart {
            RuleMark(x: .value("Selected month", month))
                .foregroundStyle(.secondary.opacity(0.25))
                .accessibilityHidden(true)
            ForEach([year - 1, year], id: \.self) { comparisonYear in
                let primary = comparisonYear == year
                ForEach(data.points(for: comparisonYear)) { point in
                    LineMark(x: .value("Month", point.month), y: .value(metric.unit, point.value),
                             series: .value("Consecutive months", "\(comparisonYear)-\(point.segment)"))
                        .lineStyle(stroke(primary: primary))
                        .foregroundStyle(primary ? Color.teal : .secondary)
                        .symbol(primary ? BasicChartSymbolShape.circle : .diamond)
                        .symbolSize(point.month == month ? 55 : 20)
                        .accessibilityLabel("\(calendar.monthSymbols[point.month - 1]) \(String(comparisonYear))")
                        .accessibilityValue(metric.compactValue(point.value))
                }
            }
        }
        .chartXScale(domain: 1...12, range: .plotDimension(padding: 8))
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) }
        .chartXAxis {
            AxisMarks(values: [1, 3, 5, 7, 9, 12]) { tick in
                if let number = tick.as(Int.self) {
                    AxisValueLabel { Text(calendar.shortMonthSymbols[number - 1]) }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { location in
                        guard let frame = proxy.plotFrame else { return }
                        let plot = geometry[frame]
                        guard plot.contains(location),
                              let value: Double = proxy.value(atX: location.x - plot.minX) else { return }
                        selectedMonth = min(12, max(1, Int(value.rounded())))
                    }
            }
            .accessibilityHidden(true)
        }
        .frame(height: 210)
    }
}

extension VehicleChartsView.Metric {
    var seasonalTitle: String {
        switch self {
        case .economy: "Seasonal MPG"
        case .range: "Seasonal range"
        case .tank: "Seasonal cost per tank"
        case .price: "Seasonal pump price"
        case .cost: "Seasonal cost per mile"
        }
    }

    var monthlyExplanation: String {
        switch self {
        case .economy: "Monthly MPG uses total miles divided by total US gallons."
        case .range: "Average miles driven per fill-up each month."
        case .tank: "Average amount spent per priced fill-up each month."
        case .price: "Monthly pump price uses total fuel spending divided by the US gallons purchased at a recorded price."
        case .cost: "Monthly cost per mile uses spending and distance from fill-ups with both readings."
        }
    }

    func monthlyContribution(_ values: FillUp.Values) -> (numerator: Decimal, denominator: Decimal)? {
        switch self {
        case .economy:
            guard let miles = values.miles, miles > 0, let gallons = values.gallons, gallons > 0 else { return nil }
            return (miles, gallons)
        case .range:
            guard let miles = values.miles, miles > 0 else { return nil }
            return (miles, 1)
        case .tank, .price, .cost:
            guard let amount = values.fuelAmount, amount > 0,
                  let price = values.pricePerFuelAmount, price > 0 else { return nil }
            let spending = amount * price
            if self == .tank { return (spending, 1) }
            if self == .price {
                guard let gallons = values.gallons, gallons > 0 else { return nil }
                return (spending, gallons)
            }
            guard let miles = values.miles, miles > 0 else { return nil }
            return (100 * spending, miles)
        }
    }
}
