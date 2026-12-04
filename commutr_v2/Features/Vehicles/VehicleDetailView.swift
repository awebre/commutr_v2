//
//  VehicleDetailView.swift
//  commutr_v2
//
//  Created by Austin Webre on 11/18/23.
//

import SwiftUI
import SwiftData

struct VehicleDetailView: View {
    var vehicle: Vehicle
    var draftRow: HomeDraftRow? = nil
    
    var openChart: (VehicleChartsView.Metric) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
            VehicleFillUpsCardView(openChart: openChart, draftRow: draftRow, vehicle: vehicle)

            if #unavailable(iOS 26.0) {
                AddFillUpButton(vehicle: vehicle)
                    .padding(.horizontal, 20)
            }
        }
        .background(Color(.systemGroupedBackground))
    }
}

#Preview {
    let container = ModelContainer.previewContainer()
    let vehicle = try! container.mainContext.fetch(FetchDescriptor<Vehicle>()).first!
    VehicleDetailView(vehicle: vehicle)
        .modelContainer(container)
}

extension ModelContainer {
    @MainActor static func previewContainer() -> ModelContainer {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: Vehicle.self, FillUp.self, configurations: config)
        
        let vehicle = Vehicle(make: "Honda", model: "Accord", year: "2023", isPrimary: true)
        
        container.mainContext.insert(vehicle)
        
        let fillUps = [
            FillUp(
                date: Date(),
                distance: 100,
                distanceUnit: .miles,
                fuelAmount: 12.5,
                fuelUnit: .gallons,
                pricePerFuelAmount: 3.59,
                priceUnit: .dollars,
                notes: "Test fill-up"
            ),
            FillUp(
                date: Date(),
                distance: 100,
                distanceUnit: .miles,
                fuelAmount: 12.5,
                fuelUnit: .gallons,
                pricePerFuelAmount: 3.59,
                priceUnit: .dollars,
                notes: "Test fill-up"
            ),
            FillUp(
                date: Date(),
                distance: 100,
                distanceUnit: .miles,
                fuelAmount: 12.5,
                fuelUnit: .gallons,
                pricePerFuelAmount: 3.59,
                priceUnit: .dollars,
                notes: "Test fill-up"
            ),
            FillUp(
                date: Date(),
                distance: 100,
                distanceUnit: .miles,
                fuelAmount: 12.5,
                fuelUnit: .gallons,
                pricePerFuelAmount: 3.59,
                priceUnit: .dollars,
                notes: "Test fill-up"
            ),
            FillUp(
                date: Date(),
                distance: 100,
                distanceUnit: .miles,
                fuelAmount: 12.5,
                fuelUnit: .gallons,
                pricePerFuelAmount: 3.59,
                priceUnit: .dollars,
                notes: "Test fill-up"
            ),
            FillUp(
                date: Date(),
                distance: 100,
                distanceUnit: .miles,
                fuelAmount: 12.5,
                fuelUnit: .gallons,
                pricePerFuelAmount: 3.59,
                priceUnit: .dollars,
                notes: "Test fill-up"
            ),
            FillUp(
                date: Date(),
                distance: 100,
                distanceUnit: .miles,
                fuelAmount: 12.5,
                fuelUnit: .gallons,
                pricePerFuelAmount: 3.59,
                priceUnit: .dollars,
                notes: "Test fill-up"
            ),
            FillUp(
                date: Date(),
                distance: 100,
                distanceUnit: .miles,
                fuelAmount: 12.5,
                fuelUnit: .gallons,
                pricePerFuelAmount: 3.59,
                priceUnit: .dollars,
                notes: "Test fill-up"
            ),
            FillUp(
                date: Date(),
                distance: 100,
                distanceUnit: .miles,
                fuelAmount: 12.5,
                fuelUnit: .gallons,
                pricePerFuelAmount: 3.59,
                priceUnit: .dollars,
                notes: "Test fill-up"
            ),
            FillUp(
                date: Date(),
                distance: 100,
                distanceUnit: .miles,
                fuelAmount: 12.5,
                fuelUnit: .gallons,
                pricePerFuelAmount: 3.59,
                priceUnit: .dollars,
                notes: "Test fill-up"
            ),
            FillUp(
                date: Date(),
                distance: 100,
                distanceUnit: .miles,
                fuelAmount: 12.5,
                fuelUnit: .gallons,
                pricePerFuelAmount: 3.59,
                priceUnit: .dollars,
                notes: "Test fill-up"
            )
        ]
        
        for fillUp in fillUps {
            fillUp.vehicle = vehicle
            container.mainContext.insert(fillUp)
        }
        
        return container
    }
}

struct HomeTrends: View {
    typealias Metric = VehicleChartsView.Metric
    let fillUps: [FillUp]
    let openChart: (Metric) -> Void

    private struct Summary: Identifiable {
        let metric: Metric
        let readings: [Double]
        var id: Metric { metric }
        var name: String { String(metric.rawValue.components(separatedBy: " · ")[0]) }

        func format(_ value: Double) -> String {
            switch metric {
            case .price, .tank: value.formatted(.currency(code: "USD"))
            case .range: "\(value.formatted(.number.precision(.fractionLength(0)))) mi"
            default: "\(value.formatted(.number.precision(.fractionLength(0...2)))) MPG"
            }
        }

        var change: String? {
            guard readings.count >= 13 else { return nil }
            let baseline = readings.dropLast(3).suffix(10).reduce(0, +) / 10
            guard baseline > 0 else { return nil }
            let recent = readings.suffix(3).reduce(0, +) / 3
            let tenths = ((recent / baseline - 1) * 1000).rounded()
            guard tenths != 0 else { return 0.formatted(.percent) }
            return (tenths / 1000).formatted(.percent.precision(.fractionLength(0...1)).sign(strategy: .always()))
        }

    }

    var body: some View {
        let summaries = Metric.homeAverages.map { metric in
            Summary(metric: metric, readings: fillUps.compactMap(metric.value(for:)))
        }
        VStack(spacing: 0) {
            ForEach(summaries) { summary in
                if summary.id != .economy { Divider() }
                Button {
                    openChart(summary.metric)
                } label: {
                    HStack {
                        let recent = Array(summary.readings.suffix(10))
                        TrendGraphic(values: recent, gauge: true)
                            .frame(width: 34, height: 34)
                            .overlay {
                                Image(systemName: summary.metric.symbol)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityHidden(true)
                        VStack(alignment: .leading) {
                            Text(summary.name).font(.subheadline)
                            let count = summary.readings.count
                            Text(count == 0 ? "—" : summary.format(summary.readings.reduce(0, +) / Double(count)))
                                .font(.title3.bold().monospacedDigit())
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            TrendGraphic(values: Array(summary.readings.suffix(13)), gauge: false)
                                .frame(width: 76, height: 22)
                            if let change = summary.change {
                                Text(change).font(.caption.monospacedDigit())
                                    .accessibilityLabel("Last 3 compared with previous 10: \(change)")
                            }
                        }
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home-stat-\(summary.name)")
                .accessibilityHint("Opens the matching chart")
            }
        }
    }
}

private struct TrendGraphic: View {
    let values: [Double]
    let gauge: Bool

    var body: some View {
        Canvas { context, size in
            guard let low = values.min(), let high = values.max(), let last = values.last else { return }
            func position(_ value: Double) -> Double {
                high > low ? (value - low) / (high - low) : 0.5
            }
            var path = Path()
            if gauge {
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) / 2 - 2
                let stroke = StrokeStyle(lineWidth: 3, lineCap: .round)
                func arc(fraction: Double) -> Path {
                    Path { arc in
                        arc.addArc(center: center, radius: radius, startAngle: .degrees(135),
                                   endAngle: .degrees(135 + 270 * fraction), clockwise: false)
                    }
                }
                context.stroke(arc(fraction: 1), with: .color(.teal.opacity(0.30)), style: stroke)
                if position(last) > 0 {
                    context.stroke(arc(fraction: position(last)), with: .color(.teal), style: stroke)
                }
            } else {
                for (index, value) in values.enumerated() {
                    let x = 2 + (size.width - 4) * Double(index) / Double(max(1, values.count - 1))
                    let point = CGPoint(x: x, y: 3 + (size.height - 6) * (1 - position(value)))
                    if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    if values.count == 13 && index == 9 {
                        context.stroke(path, with: .color(.secondary), lineWidth: 2)
                        path = Path()
                        path.move(to: point)
                    }
                    if index == values.count - 1 {
                        context.fill(Path(ellipseIn: CGRect(x: x - 2, y: point.y - 2, width: 4, height: 4)), with: .color(.teal))
                    }
                }
                context.stroke(path, with: .color(.teal), lineWidth: 2)
            }
        }
        .accessibilityHidden(true)
    }
}
