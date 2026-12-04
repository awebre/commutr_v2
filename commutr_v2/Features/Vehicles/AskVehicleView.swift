import SwiftUI
import SwiftData

struct AskVehicleView: View {
    static let suggestions = ["What was done at my last service?", "How much have I spent on fuel and service?", "What was my last fill-up?"]

    private struct Turn: Identifiable {
        let id = UUID()
        let question: String
        let selection: [Vehicle.ID]
        var answer: VehicleAnswer?
    }

    let vehicle: Vehicle
    @Query(sort: [SortDescriptor(\Vehicle.make), SortDescriptor(\Vehicle.model), SortDescriptor(\Vehicle.year)]) private var garage: [Vehicle]
    private var active: [Vehicle] { garage.filter { $0.archivedAt == nil } }
    @State private var selectedIDs: [Vehicle.ID]?

    private var selection: [Vehicle] {
        guard let selectedIDs else { return [vehicle] }
        return garage.filter { selectedIDs.contains($0.id) }
    }

    private var scopeTitle: String {
        if selection.count == 1 { return selection[0].getName().trimmingCharacters(in: .whitespaces) }
        return Set(selection.map(\.id)) == Set(active.map(\.id)) ? "All active vehicles" : "\(selection.count) vehicles"
    }
    @State private var draft = ""
    @State private var turns: [Turn] = []
    @FocusState private var focused: Bool

    private var pending: Turn? {
        guard let last = turns.last, last.answer == nil else { return nil }
        return last
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if turns.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Try asking").font(.headline)
                            ForEach(Self.suggestions, id: \.self) { sample in
                                Button(sample) { submit(sample) }
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(turns) { turn in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(turn.question)
                                .padding(.horizontal, 14).padding(.vertical, 10)
                                .background(Color.accentColor.opacity(0.17), in: RoundedRectangle(cornerRadius: 18))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .accessibilityIdentifier("chatQuestion")
                            if let answer = turn.answer {
                                if !answer.scopeLabel.isEmpty && garage.count > 1 {
                                    Text(answer.scopeLabel).font(.caption).foregroundStyle(.secondary)
                                }
                                Text(answer.text).textSelection(.enabled)
                                sourceLink(answer)
                            } else {
                                HStack {
                                    ProgressView()
                                    Text("Looking up records…").foregroundStyle(.secondary)
                                }
                            }
                        }
                        .id(turn.id)
                    }
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: turns.count) {
                if let last = turns.last { proxy.scrollTo(last.id, anchor: .top) }
            }
            .onChange(of: pending?.id) { old, new in
                if let old, new == nil { proxy.scrollTo(old, anchor: .top) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            composer.padding(.horizontal).padding(.vertical, 6)
        }
        .navigationTitle("Ask Daily Commutr")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text("Ask Daily Commutr").font(.headline)
                    if garage.count > 1 {
                        Menu {
                            Button("All active vehicles") { selectedIDs = active.map(\.id) }
                            ForEach(active) { car in
                                Button(car.getName().trimmingCharacters(in: .whitespaces)) { selectedIDs = [car.id] }
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text(scopeTitle)
                                Image(systemName: "chevron.down")
                            }.font(.caption)
                        }
                        .disabled(pending != nil)
                        .accessibilityLabel("Vehicle scope, " + scopeTitle)
                    } else {
                        Text(scopeTitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .task(id: pending?.id) {
            guard let turn = pending else { return }
            let previous: UUID?
            if case .visit(let id) = turns.dropLast().last?.answer?.source { previous = id }
            else { previous = nil }
            let answer: VehicleAnswer
            do {
                answer = try await VehicleQuestions.ask(turn.question, garage: garage, selection: garage.filter { turn.selection.contains($0.id) }, previous: previous)
            } catch {
                answer = VehicleAnswer(text: "Apple Intelligence couldn’t finish this question. Try again.")
            }
            guard !Task.isCancelled, turns.last?.id == turn.id else { return }
            if !answer.vehicleIDs.isEmpty { selectedIDs = answer.vehicleIDs }
            turns[turns.count - 1].answer = answer
        }
    }

    private var composer: some View {
        let shape = RoundedRectangle(cornerRadius: 25)
        let field = HStack(alignment: .bottom, spacing: 8) {
            TextField(selection.count == 1 ? "Ask about this vehicle" : "Ask about these vehicles", text: $draft, axis: .vertical)
                .lineLimit(1...4).focused($focused)
                .accessibilityIdentifier("chatComposer")
                .padding(.leading, 12).padding(.vertical, 7)
            Button { submit(draft) } label: {
                Image(systemName: "arrow.up.circle.fill").font(.title)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Send")
            .disabled(pending != nil || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(4)
        return Group {
            if #available(iOS 26, *) { field.glassEffect(.regular, in: shape) }
            else { field.background(.regularMaterial, in: shape) }
        }
    }

    private func submit(_ question: String) {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, pending == nil else { return }
        turns.append(Turn(question: text, selection: selection.map(\.id)))
        draft = ""
        focused = false
    }

    @ViewBuilder private func sourceLink(_ answer: VehicleAnswer) -> some View {
        let cars = garage.filter { answer.vehicleIDs.contains($0.id) }
        switch answer.source {
        case .visit(let id):
            if let visit = cars.flatMap({ $0.events ?? [] }).first(where: { $0.eventID == id }), let vehicle = visit.vehicle {
                NavigationLink("View service visit") { ServiceVisitDetail(vehicle: vehicle, event: visit) }
            }
        case .costs(let start, let end, let category, let place):
            NavigationLink("View matching expenses") {
                let costs = OwnershipCosts(vehicles: cars, trackingFrom: start, through: end, category: category, place: place)
                List(costs.days.reversed()) { day in
                    Section(day.date.formatted(date: .abbreviated, time: .omitted)) {
                        ForEach(Array(day.expenses.enumerated()), id: \.offset) { _, expense in
                            LabeledContent(expense.label, value: expense.amount.formatted(.currency(code: "USD")))
                        }
                    }
                }.navigationTitle("Matching expenses")
            }
        case .fill(let id):
            if let fill = cars.flatMap({ $0.fillUps ?? [] }).first(where: { $0.backupID == id }) {
                NavigationLink("View fill-up") {
                    FillUpRecordDetail(fill: fill)
                }
            }
        case nil: EmptyView()
        }
    }
}

struct FillUpRecordDetail: View {
    let fill: FillUp

    var body: some View {
        List {
            if let car = fill.vehicle { LabeledContent("Vehicle", value: car.getName().trimmingCharacters(in: .whitespaces)) }
            if let date = fill.date { LabeledContent("Date", value: date.formatted(date: .abbreviated, time: .omitted)) }
            if let station = fill.linkedStation { LabeledContent("Station", value: station.name) }
            if let distance = fill.distance { LabeledContent("Distance", value: "\(distance.formatted()) \(fill.distanceUnit == .kilometers ? "km" : "mi")") }
            if let amount = fill.fuelAmount { LabeledContent("Fuel", value: "\(amount.formatted()) \(fill.fuelUnit == .liters ? "L" : "gal")") }
            if let price = fill.pricePerFuelAmount {
                let unit = fill.fuelUnit == .liters ? "L" : "US gal"
                LabeledContent("Pump price", value: "\(price.formatted(.currency(code: "USD").precision(.fractionLength(2...3))))/\(unit)")
            }
            if fill.fuelAmount != nil, fill.pricePerFuelAmount != nil { LabeledContent("Total", value: fill.total.formatted(.currency(code: "USD"))) }
        }.navigationTitle("Fill-up")
    }
}
