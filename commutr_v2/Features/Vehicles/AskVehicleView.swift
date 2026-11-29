import SwiftUI

struct AskVehicleView: View {
    static let suggestions = ["What was done at my last service?", "How much have I spent on fuel and service?", "What was my last fill-up?"]

    let vehicle: Vehicle
    @State private var question = ""
    @State private var asked = ""
    @State private var answer: VehicleAnswer?
    @State private var previousVisit: UUID?
    @State private var busy = false
    @State private var task: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        List {
            Section(vehicle.getName().trimmingCharacters(in: .whitespaces)) {
                TextField("Ask about this vehicle", text: $question, axis: .vertical)
                    .focused($focused).lineLimit(1...4)
                Button("Ask", systemImage: "arrow.up.circle.fill") { submit(question) }
                    .disabled(busy || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if busy { ProgressView("Looking up records…") }
            if let answer {
                Section(asked) {
                    Text(answer.text).textSelection(.enabled)
                    switch answer.source {
                    case .visit(let id):
                        if let visit = vehicle.events?.first(where: { $0.eventID == id }) {
                            NavigationLink("View service visit") { ServiceVisitDetail(vehicle: vehicle, event: visit) }
                        }
                    case .costs(let start, let end, let category):
                        NavigationLink("View matching expenses") {
                            let costs = OwnershipCosts(vehicle: vehicle, trackingFrom: start, through: end, category: category)
                            List(costs.days.reversed()) { day in
                                Section(day.date.formatted(date: .abbreviated, time: .omitted)) {
                                    ForEach(Array(day.expenses.enumerated()), id: \.offset) { _, expense in
                                        LabeledContent(expense.label, value: expense.amount.formatted(.currency(code: "USD")))
                                    }
                                }
                            }.navigationTitle("Matching expenses")
                        }
                    case .fill(let id):
                        if let fill = vehicle.fillUps?.first(where: { $0.backupID == id }) {
                            NavigationLink("View fill-up") {
                                List {
                                    if let date = fill.date { LabeledContent("Date", value: date.formatted(date: .abbreviated, time: .omitted)) }
                                    if let station = fill.linkedStation { LabeledContent("Station", value: station.name) }
                                    if let distance = fill.distance { LabeledContent("Distance", value: "\(distance.formatted()) \(fill.distanceUnit == .kilometers ? "km" : "mi")") }
                                    if let amount = fill.fuelAmount { LabeledContent("Fuel", value: "\(amount.formatted()) \(fill.fuelUnit == .liters ? "L" : "gal")") }
                                    if fill.fuelAmount != nil, fill.pricePerFuelAmount != nil { LabeledContent("Total", value: fill.total.formatted(.currency(code: "USD"))) }
                                }.navigationTitle("Fill-up")
                            }
                        }
                    case nil: EmptyView()
                    }
                }
            }
            Section("Try asking") {
                ForEach(Self.suggestions, id: \.self) { sample in
                    Button(sample) { submit(sample) }.disabled(busy)
                }
            }
        }
        .navigationTitle("Ask Daily Commutr")
        .onDisappear { task?.cancel(); busy = false }
    }

    private func submit(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        focused = false
        asked = text
        question = ""
        answer = nil
        busy = true
        task = Task {
            defer { busy = false }
            do {
                let reply = try await VehicleQuestions.ask(text, about: vehicle, previous: previousVisit)
                try Task.checkCancellation()
                answer = reply
                if case .visit(let id) = reply.source { previousVisit = id }
                else { previousVisit = nil }
            } catch {
                if !Task.isCancelled {
                    answer = VehicleAnswer(text: "Apple Intelligence couldn’t finish this question. Try again.")
                    question = text
                }
            }
        }
    }
}
