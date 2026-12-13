import Charts
import SwiftUI

struct OwnershipCosts {
    enum Category: String { case all, fuel, service }
    struct Expense {
        let label: String
        let amount: Decimal
        let isService: Bool
    }

    struct Day: Identifiable {
        let date: Date
        let expenses: [Expense]
        let balance: Decimal
        var id: Date { date }
    }

    let days: [Day]
    let fuel: Decimal
    let service: Decimal
    let unpriced: Int
    var total: Decimal { fuel + service }

    init(vehicle: Vehicle, trackingFrom: Int, through: Int = .max, category: Category = .all, place: String? = nil) {
        self.init(vehicles: [vehicle], trackingFrom: trackingFrom, through: through, category: category, place: place)
    }

    init(vehicles: [Vehicle], trackingFrom: Int, through: Int = .max, category: Category = .all, place: String? = nil) {
        var entries: [Int: [Expense]] = [:]
        var missing = 0
        for vehicle in vehicles {
            let name = vehicle.getName()
            let prefix = vehicles.count > 1 && !name.isEmpty ? name + " · " : ""
            for tank in category == .service ? [] : (vehicle.fillUps ?? []) {
                if let place, tank.linkedStation?.name.localizedCaseInsensitiveCompare(place) != .orderedSame { continue }
                guard let date = tank.date else { continue }
                let day = VehicleEvent.day(for: date)
                guard day >= trackingFrom, day <= through else { continue }
                guard tank.fuelAmount != nil, tank.pricePerFuelAmount != nil else { missing += 1; continue }
                let station = tank.linkedStation?.name ?? ""
                entries[day, default: []].append(Expense(label: prefix + (station.isEmpty ? "Fill-up" : "Fill-up · " + station),
                                                         amount: tank.total, isService: false))
            }
            for event in category == .fuel ? [] : (vehicle.events ?? []) {
                guard event.day >= trackingFrom, event.day <= through, let visit = event.serviceVisit else { continue }
                if let place, visit.shop.localizedCaseInsensitiveCompare(place) != .orderedSame { continue }
                guard let invoice = visit.invoiceTotal else { missing += 1; continue }
                entries[event.day, default: []].append(Expense(label: prefix + (event.label.isEmpty ? "Service visit" : event.label),
                                                               amount: invoice + (visit.cardSurcharge ?? 0), isService: true))
            }
        }

        var fuel: Decimal = 0
        var service: Decimal = 0
        var days: [Day] = []
        for day in entries.keys.sorted() {
            guard let date = VehicleEvent.date(for: day), let expenses = entries[day] else { continue }
            for expense in expenses {
                if expense.isService { service += expense.amount } else { fuel += expense.amount }
            }
            days.append(Day(date: date, expenses: expenses.sorted {
                ($0.label, $0.amount) < ($1.label, $1.amount)
            }, balance: fuel + service))
        }
        self.days = days
        self.fuel = fuel
        self.service = service
        unpriced = missing
    }

    func openingBalance(on date: Date) -> Decimal { days.last { $0.date < date }?.balance ?? 0 }
}

struct OwnershipCostView: View {
    let vehicle: Vehicle
    let summary: Bool
    let start: Date?
    let end: Date?
    let zeroScale: Bool
    @AppStorage private var trackingDay: Int
    @State private var selectedDate: Date?
    @State private var editingStart = false

    init(vehicle: Vehicle, summary: Bool = false, start: Date? = nil, end: Date? = nil, zeroScale: Bool = false) {
        self.vehicle = vehicle
        self.summary = summary
        self.start = start
        self.end = end
        self.zeroScale = zeroScale
        let id = vehicle.backupID?.uuidString ?? String(describing: vehicle.persistentModelID)
        _trackingDay = AppStorage(wrappedValue: 0, "ownershipCostStart." + id)
    }

    var body: some View {
        let costs = OwnershipCosts(vehicle: vehicle, trackingFrom: trackingDay)
        if summary {
            NavigationLink {
                ScrollView { OwnershipCostView(vehicle: vehicle).padding() }
                    .background(Color(.systemGroupedBackground))
                    .navigationTitle("Ownership costs")
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recorded ownership costs").font(.headline)
                    Text(costs.total, format: .currency(code: "USD")).font(.title2.bold()).monospacedDigit()
                    breakdown(costs)
                }
            }
            .accessibilityIdentifier("ownership-cost-summary")
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text("Recorded ownership costs").font(.headline)
                if let first = costs.days.first, let last = costs.days.last {
                    plot(costs, earliest: first.date, latest: last.date)
                    breakdown(costs)
                } else {
                    Text("No priced fill-ups or service visits in this tracking period.").foregroundStyle(.secondary)
                }
                if costs.unpriced > 0 {
                    Text("\(costs.unpriced) unpriced \(costs.unpriced == 1 ? "entry" : "entries") excluded")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button {
                    editingStart = true
                } label: {
                    Label(VehicleEvent.date(for: trackingDay).map { "Tracking from " + $0.formatted(date: .abbreviated, time: .omitted) } ?? "Tracking from first entry",
                          systemImage: "calendar")
                }
                .font(.subheadline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding().background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
            .sheet(isPresented: $editingStart) {
                NavigationStack {
                    Form {
                        Toggle("Use a starting date", isOn: Binding(get: { trackingDay != 0 }, set: { on in
                            trackingDay = on ? VehicleEvent.day(for: costs.days.first?.date ?? .now) : 0
                        }))
                        if let date = VehicleEvent.date(for: trackingDay) {
                            DatePicker("Track from", selection: Binding(get: { date }, set: { trackingDay = VehicleEvent.day(for: $0) }),
                                       displayedComponents: .date)
                        }
                    }
                    .navigationTitle("Cost tracking").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { editingStart = false } } }
                }.presentationDetents([.medium])
            }
        }
    }

    private func breakdown(_ costs: OwnershipCosts) -> some View {
        Text("Fuel \(costs.fuel.formatted(.currency(code: "USD"))) · Service \(costs.service.formatted(.currency(code: "USD")))")
            .font(.footnote).foregroundStyle(.secondary)
    }

    private struct Point {
        let date: Date
        let total: Decimal
    }

    private func plot(_ costs: OwnershipCosts, earliest: Date, latest: Date) -> some View {
        let calendar = Calendar.current
        let through = max(latest, calendar.startOfDay(for: end ?? .now))
        let first = VehicleEvent.date(for: trackingDay) ?? earliest
        let lower = max(first, start.map { calendar.startOfDay(for: $0) } ?? first)
        let upper = max(through, calendar.date(byAdding: .day, value: 1, to: lower)!)
        let opening = costs.openingBalance(on: lower)
        let days = costs.days.filter { $0.date >= lower && $0.date <= through }
        let selected = selectedDate.flatMap { date in days.last { $0.date <= date } }
        let balance = selectedDate == nil ? costs.total : selected?.balance ?? opening
        let points = [Point(date: lower, total: opening)] + days.map { Point(date: $0.date, total: $0.balance) }
            + [Point(date: upper, total: costs.total)]
        let values = points.map { NSDecimalNumber(decimal: $0.total).doubleValue }
        let minimum = values.min() ?? 0
        let low = zeroScale ? min(0, minimum) : minimum
        let high = max(low + 1, values.max() ?? 0)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(balance, format: .currency(code: "USD")).font(.title3.bold()).monospacedDigit()
                Spacer()
                if let selectedDate { Text(selected?.date ?? selectedDate, format: .dateTime.month(.abbreviated).day().year()).font(.caption) }
            }
            if let selected {
                ForEach(Array(selected.expenses.enumerated()), id: \.offset) { _, expense in
                    LabeledContent(expense.label, value: expense.amount.formatted(.currency(code: "USD"))).font(.caption)
                }
            } else if selectedDate != nil {
                Text("Opening balance").font(.caption)
            }
            Chart {
                ForEach(points.indices, id: \.self) { i in
                    LineMark(x: .value("Date", points[i].date), y: .value("Running total", values[i]))
                        .interpolationMethod(.stepEnd).foregroundStyle(.teal)
                }
                if let selected {
                    PointMark(x: .value("Date", selected.date), y: .value("Running total", NSDecimalNumber(decimal: selected.balance).doubleValue))
                        .foregroundStyle(.teal)
                }
            }
            .chartXScale(domain: lower...upper)
            .chartYScale(domain: low...high)
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
            .chartXSelection(value: $selectedDate)
            .chartGesture { proxy in
                SpatialTapGesture().onEnded { tap in
                    proxy.selectXValue(at: tap.location.x)
                }.simultaneously(with: DragGesture(minimumDistance: 8).onChanged { drag in
                    if abs(drag.translation.width) > abs(drag.translation.height) {
                        proxy.selectXValue(at: drag.location.x)
                    }
                })
            }
            .frame(height: 150)
            .onChange(of: lower) { selectedDate = nil }
            .onChange(of: upper) { selectedDate = nil }
            if start != nil {
                Text("Spent in range \((costs.total - opening).formatted(.currency(code: "USD")))").font(.subheadline)
            }
        }
    }
}
