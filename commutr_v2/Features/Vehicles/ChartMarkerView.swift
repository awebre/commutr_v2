import SwiftData
import SwiftUI

struct MarkerComparison {
    struct Sample {
        let count: Int
        let value: Double?

        init(_ tanks: [FillUp], metric: VehicleChartsView.Metric) {
            let contributions = tanks.compactMap { metric.monthlyContribution($0.values) }
            count = contributions.count
            let total = contributions.reduce((Decimal.zero, Decimal.zero)) {
                ($0.0 + $1.numerator, $0.1 + $1.denominator)
            }
            value = count >= 3 && total.1 > 0 ? NSDecimalNumber(decimal: total.0 / total.1).doubleValue : nil
        }
    }

    let before: [FillUp]
    let after: [FillUp]

    init(history: [FillUp], date: Date) {
        let dated = history.compactMap { tank in tank.date.map { (date: $0, tank: tank) } }
        let ordered = dated.sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            return ($0.tank.backupID?.uuidString ?? "") < ($1.tank.backupID?.uuidString ?? "")
        }
        let day = VehicleEvent.day(for: date)
        before = ordered.filter { VehicleEvent.day(for: $0.date) < day }.suffix(5).map(\.tank)
        after = ordered.filter { VehicleEvent.day(for: $0.date) > day }.prefix(5).map(\.tank)
    }
}

struct ChartMarkerView: View {
    let vehicle: Vehicle
    let event: VehicleEvent?
    let history: [FillUp]
    @State private var original: String?
    @State private var originalDay: Int?
    @State private var date: Date
    @State private var label: String
    @State private var removing = false
    @State private var error: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    init(vehicle: Vehicle, event: VehicleEvent?, date: Date, history: [FillUp]) {
        self.vehicle = vehicle
        self.event = event
        _originalDay = State(initialValue: event?.day)
        _date = State(initialValue: date)
        self.history = history
        _original = State(initialValue: event?.label)
        _label = State(initialValue: event?.label ?? "")
    }

    private var trimmed: String { label.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("New tires, route change…", text: $label)
                        .accessibilityLabel("Marker label")
                    DatePicker("Event date", selection: $date, displayedComponents: .date)
                }
                let comparison = MarkerComparison(history: history, date: date)
                Section {
                    ForEach([VehicleChartsView.Metric.economy, .cost], id: \.self) { metric in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(metric == .economy ? "Fuel economy" : "Cost per mile").font(.headline)
                            sample("Before", tanks: comparison.before, metric: metric)
                            sample("After", tanks: comparison.after, metric: metric)
                        }
                    }
                } header: {
                    Text("Before and after")
                } footer: {
                    Text("Compares the five nearest fill-ups before and after the event day. Each average needs three usable fill-ups.")
                }
                if original != nil {
                    Button("Remove marker", role: .destructive) { removing = true }
                        .confirmationDialog("Remove this marker?", isPresented: $removing) {
                            Button("Remove", role: .destructive) { save(nil) }
                        }
                }
            }
            .navigationTitle(original == nil ? "Add marker" : "Chart marker")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(trimmed) }.disabled(trimmed.isEmpty || (trimmed == original && VehicleEvent.day(for: date) == originalDay))
                }
            }
            .alert("Couldn’t update marker", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") {}
            } message: { Text(error ?? "") }
        }
    }

    private func sample(_ title: String, tanks: [FillUp], metric: VehicleChartsView.Metric) -> some View {
        let sample = MarkerComparison.Sample(tanks, metric: metric)
        return LabeledContent(title) {
            if let value = sample.value {
                Text("\(metric.compactValue(value)) · \(sample.count) fill-ups")
            } else {
                Text("\(sample.count) of 3 needed")
            }
        }
        .font(.subheadline)
    }

    private func save(_ value: String?) {
        guard vehicle.modelContext === context, !vehicle.isDeleted else {
            error = "This vehicle is no longer available."
            return
        }
        if let event, event.modelContext !== context || event.isDeleted || event.vehicle !== vehicle ||
            event.label != original || event.day != originalDay {
            error = "This marker changed. Reopen it to see the latest values."
            return
        }
        do {
            try context.save()
        } catch {
            self.error = error.localizedDescription
            return
        }
        if let event {
            if let value {
                event.label = value
                event.day = VehicleEvent.day(for: date)
            } else {
                context.delete(event)
            }
        } else if let value {
            context.insert(VehicleEvent(vehicle: vehicle, date: date, label: value))
        }
        do {
            try context.save()
            dismiss()
        } catch {
            context.rollback()
            self.error = error.localizedDescription
        }
    }
}

// Both gestures report plot-local touch positions even when the finger holds still.
struct ChartPointGesture: UIViewRepresentable {
    let select: (CGPoint, Bool) -> Void

    final class Coordinator: NSObject {
        var select: (CGPoint, Bool) -> Void
        init(_ select: @escaping (CGPoint, Bool) -> Void) { self.select = select }

        @objc func tap(_ gesture: UITapGestureRecognizer) {
            select(gesture.location(in: gesture.view), false)
        }

        @objc func hold(_ gesture: UILongPressGestureRecognizer) {
            if gesture.state == .began { select(gesture.location(in: gesture.view), true) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(select) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.hold))
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap))
        tap.require(toFail: hold)
        view.addGestureRecognizer(hold)
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.select = select }
}
