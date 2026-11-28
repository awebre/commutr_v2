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
    @State private var icon: MarkerIcon
    @State private var choosingIcon = false
    @State private var originalIcon: String?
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
        _icon = State(initialValue: event?.icon ?? .flag)
        _originalIcon = State(initialValue: event?.iconName)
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
                    Button {
                        choosingIcon = true
                    } label: {
                        HStack(spacing: 8) {
                            Text("Marker icon")
                            Spacer(minLength: 8)
                            Image(systemName: icon.symbol).foregroundStyle(.teal)
                            Text(icon.title)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Marker icon")
                    .accessibilityValue(icon.title)
                    .accessibilityIdentifier("choose-marker-icon")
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
            .navigationDestination(isPresented: $choosingIcon) {
                MarkerIconPicker(selection: $icon)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(trimmed) }.disabled(trimmed.isEmpty || (trimmed == original && VehicleEvent.day(for: date) == originalDay && icon == MarkerIcon(stored: originalIcon)))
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
            event.label != original || event.day != originalDay || event.iconName != originalIcon {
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
                if icon != event.icon { event.iconName = icon == .flag ? nil : icon.rawValue }
                event.label = value
                event.day = VehicleEvent.day(for: date)
            } else {
                context.delete(event)
            }
        } else if let value {
            context.insert(VehicleEvent(vehicle: vehicle, date: date, label: value, iconName: icon == .flag ? nil : icon.rawValue))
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

struct MarkerGroup {
    let day: Int
    let date: Date
    let events: [VehicleEvent]
    let title: String
    let width: CGFloat

    init?(_ events: [VehicleEvent], fontSize: CGFloat) {
        guard let first = events.first, let date = VehicleEvent.date(for: first.day) else { return nil }
        self.day = first.day
        self.date = date
        self.events = events
        title = events.count == 1 ? first.label : "\(events.count) markers"
        let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        let textWidth = (title as NSString).size(withAttributes: [.font: font]).width
        width = min(148, ceil(textWidth) + fontSize + 30)
    }

    struct Placement {
        let group: MarkerGroup
        let x: CGFloat
        let row: Int
    }

    // Dates arrive in plot order. Move overlapping labels into the next free row.
    static func placements(_ groups: [Self], position: (Date) -> CGFloat?) -> [Placement] {
        var ends: [CGFloat] = []
        return groups.compactMap { group in
            guard let x = position(group.date) else { return nil }
            let left = x - group.width / 2
            let right = x + group.width / 2
            let row = ends.firstIndex { $0 + 6 <= left } ?? ends.count
            if row == ends.count { ends.append(right) } else { ends[row] = right }
            return Placement(group: group, x: x, row: row)
        }
    }
}

struct MarkerPill: View {
    let group: MarkerGroup
    let fontSize: CGFloat
    let hitHeight: CGFloat
    let metric: VehicleChartsView.Metric
    let open: (VehicleEvent) -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Group {
            if group.events.count == 1, let event = group.events.first {
                Button { open(event) } label: { label }
            } else {
                Menu {
                    ForEach(group.events) { event in
                        Button(event.label, systemImage: event.icon.symbol) { open(event) }
                    }
                } label: { label }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(group.title)
        .accessibilityValue(group.date.formatted(date: .abbreviated, time: .omitted))
        .accessibilityIdentifier("marker-pill-\(metric.rawValue)-\(group.day)")
    }

    private var label: some View {
        let content = HStack(spacing: 5) {
            Image(systemName: group.events.count == 1 ? group.events[0].icon.symbol : "flag.2.crossed")
                .foregroundStyle(.teal)
            Text(group.title).lineLimit(1)
        }
        .font(.system(size: fontSize, weight: .semibold))
        .padding(.horizontal, 8)
        .frame(width: group.width, height: fontSize + 16)
        return pillBackground(content)
            .frame(minWidth: 44, minHeight: hitHeight)
            .contentShape(Rectangle())
    }

    @ViewBuilder private func pillBackground(_ content: some View) -> some View {
        if reduceTransparency {
            content.background(Color(.secondarySystemBackground), in: Capsule())
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular.tint(.teal.opacity(0.09)).interactive(), in: Capsule())
        } else {
            content.background(.thinMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(.teal.opacity(0.2)) }
        }
    }
}
