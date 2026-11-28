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
        before = ordered.filter { $0.date < date }.suffix(5).map(\.tank)
        after = ordered.filter { $0.date > date }.prefix(5).map(\.tank)
    }
}

struct ChartMarkerView: View {
    let fillUp: FillUp
    let history: [FillUp]
    @State private var original: String?
    @State private var label: String
    @State private var removing = false
    @State private var error: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    init(fillUp: FillUp, history: [FillUp]) {
        self.fillUp = fillUp
        self.history = history
        _original = State(initialValue: fillUp.markerLabel)
        _label = State(initialValue: fillUp.markerLabel ?? "")
    }

    private var trimmed: String { label.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("New tires, route change…", text: $label)
                        .accessibilityLabel("Marker label")
                } header: {
                    if let date = fillUp.date { Text(date, style: .date) }
                }
                if let date = fillUp.date {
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
                        Text("Compares the five nearest fill-ups on each side of this marker. Each average needs three usable fill-ups.")
                    }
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
                    Button("Save") { save(trimmed) }.disabled(trimmed.isEmpty || trimmed == original)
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
        guard fillUp.modelContext === context, !fillUp.isDeleted, fillUp.markerLabel == original else {
            error = "This fill-up changed. Close the marker and select the fill-up again."
            return
        }
        fillUp.markerLabel = value
        do {
            try context.save()
            dismiss()
        } catch {
            fillUp.markerLabel = original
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
