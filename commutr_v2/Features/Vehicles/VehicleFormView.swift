//
//  VehicleAddView.swift
//  commutr_v2
//
//  Created by Austin Webre on 11/14/23.
//

import SwiftUI
import SwiftData

struct VehicleFormView: View {
    let vehicle: Vehicle?
    let onClose: () -> Void
    @Environment(\.modelContext) private var modelContext

    @State private var year: String
    @State private var make: String
    @State private var model: String
    @State private var isPrimary: Bool
    @State private var errorMessage: String?

    init(vehicle: Vehicle?, onClose: @escaping () -> Void) {
        self.vehicle = vehicle
        self.onClose = onClose
        _year = State(initialValue: vehicle?.year ?? "")
        _make = State(initialValue: vehicle?.make ?? "")
        _model = State(initialValue: vehicle?.model ?? "")
        _isPrimary = State(initialValue: vehicle?.isPrimary ?? false)
    }

    private var displayName: String {
        [year, make, model]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    var body: some View {
        Form {
            TextField("Year", text: $year)
                .keyboardType(.numberPad)
            TextField("Make", text: $make)
            TextField("Model", text: $model)
            Toggle("Primary", isOn: $isPrimary)
        }
        .navigationTitle(vehicle != nil ? (displayName.isEmpty ? "Edit Vehicle" : "Edit \(displayName)") : "Add Vehicle")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", systemImage: "xmark", action: onClose)
            }
            ToolbarItem(placement: .topBarTrailing) {
                if #available(iOS 26.0, *) {
                    Button("Save", systemImage: "checkmark", role: .confirm, action: save)
                } else {
                    Button("Save", systemImage: "checkmark", action: save)
                }
            }
        }
        .alert("Couldn’t save vehicle", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func save() {
        let trimmedYear = year.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedMake = make.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedYear.isEmpty || !trimmedMake.isEmpty || !trimmedModel.isEmpty else {
            errorMessage = "Enter a year, make, or model."
            return
        }

        let target: Vehicle
        let inserted: Bool
        if let existing = vehicle {
            guard existing.modelContext === modelContext, !existing.isDeleted, existing.archivedAt == nil else {
                errorMessage = "This vehicle is no longer active."
                return
            }
            target = existing
            inserted = false
        } else {
            target = Vehicle(make: nil, model: nil, year: nil, isPrimary: false)
            modelContext.insert(target)
            inserted = true
        }

        target.make = trimmedMake
        target.model = trimmedModel
        target.year = trimmedYear
        target.isPrimary = isPrimary
        do {
            if isPrimary {
                let others = try modelContext.fetch(FetchDescriptor<Vehicle>())
                for other in others where other !== target && other.isPrimary == true {
                    other.isPrimary = false
                }
            }
            try modelContext.save()
            onClose()
        } catch {
            if inserted { modelContext.delete(target) }
            modelContext.rollback()
            errorMessage = error.localizedDescription
        }
    }
}

#Preview {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: Vehicle.self, configurations: config)
    let vehicle = Vehicle(make: "Honda", model: "Accord", year: "2023", isPrimary: true)
    container.mainContext.insert(vehicle)

    return NavigationStack {
        VehicleFormView(vehicle: vehicle, onClose: {})
    }
    .modelContainer(container)
}
