//
//  AddFillUpsView.swift
//  commutr_v2
//
//  Created by Austin Webre on 11/19/23.
//

import SwiftUI
import SwiftData

struct FillUpFormView: View {
    enum Mode {
        case add(Vehicle)
        case edit(FillUp, save: (FillUp, FillUp.Values) throws -> Void)
    }

    private enum Field {
        case date, distance, fuelAmount, pricePerFuelAmount
    }

    @Environment(\.modelContext) private var modelContext
    @State private var values: FillUp.Values
    @State private var discardPrompt = false
    @State private var finished = false
    @FocusState private var focusedField: Field?

    private let mode: Mode
    private let onClose: () -> Void

    init(mode: Mode, onClose: @escaping () -> Void) {
        self.mode = mode
        self.onClose = onClose

        switch mode {
        case .add(let vehicle):
            let draft = FillUpDraft.stored.first { $0.vehicleID == vehicle.id }
            _values = State(initialValue: draft?.values ?? FillUp.Values(
                date: .now, distanceUnit: .miles, fuelUnit: .gallons, priceUnit: .dollars, notes: ""
            ))
        case .edit(let fillUp, _):
            var draft = fillUp.values
            draft.date = draft.date ?? .now
            draft.distanceUnit = draft.distanceUnit ?? .miles
            draft.fuelUnit = draft.fuelUnit ?? .gallons
            draft.priceUnit = draft.priceUnit ?? .dollars
            _values = State(initialValue: draft)
        }
    }

    @State private var stationError: String?

    var body: some View {
        Form {
            if case .add(let vehicle) = mode {
                LabeledContent("Vehicle", value: vehicle.getName())
            }
            Section("Distance since last fill-up") {
                HStack {
                    TextField("450.25", value: $values.distance, format: .number)
                        .keyboardType(.decimalPad)
                        .focused($focusedField, equals: .distance)
                    Text(values.distanceUnit == .kilometers ? "Kilometers" : "Miles")
                }.alignmentGuide(.listRowSeparatorLeading) {$0[.leading]}
                if case .add = mode {
                    TripScanButton { reading in
                        focusedField = nil
                        values.distance = reading.distance
                        values.distanceUnit = reading.unit == "km" ? .kilometers : .miles
                    }
                }
            }
            if case .add = mode {
                PumpScanButton(existingStation: values.station) { reading, station in
                    values.station = station
                    focusedField = nil
                    let wasLiters = values.fuelUnit == .liters
                    values.fuelAmount = reading.gallons
                    values.fuelUnit = .gallons
                    if let price = reading.pricePerGallon {
                        values.pricePerFuelAmount = price
                    } else if wasLiters, let existingPrice = values.pricePerFuelAmount {
                        values.pricePerFuelAmount = MathUtils.round(decimal: existingPrice * MathUtils.litersPerGallon, scale: 3, mode: .plain)
                    }
                }
            }

            Section(header: Text("Fill Up Information")){
                NavigationLink {
                    StationPicker(selection: $values.station)
                } label: {
                    LabeledContent("Station", value: values.station?.name ?? "Optional")
                }
                DatePicker("Date", selection: Binding(
                    get: { values.date ?? .now },
                    set: { values.date = $0 }
                ), displayedComponents: .date)
                    .focused($focusedField, equals: .date)
                HStack {
                    TextField("$2.89", value: $values.pricePerFuelAmount, format: .number)
                        .keyboardType(.decimalPad)
                        .focused($focusedField, equals: .pricePerFuelAmount)
                    Text(values.fuelUnit == .liters ? "$/Liter" : "$/Gallon")
                }.alignmentGuide(.listRowSeparatorLeading) {$0[.leading]}
                HStack {
                    TextField("16.739", value: $values.fuelAmount, format: .number)
                        .keyboardType(.decimalPad)
                        .focused($focusedField, equals: .fuelAmount)
                    Text(values.fuelUnit == .liters ? "Liters" : "Gallons")
                }.alignmentGuide(.listRowSeparatorLeading) {$0[.leading]}
            }
            
            Section(header: Text("Stats")) {
                HStack {
                    Text("Total Cost: ")
                    Text(total, format: .currency(code: "USD"))
                }
                
                HStack {
                    Text("Fuel Economy: ")
                    Text("\(fuelEconomy.formatted()) MPG")
                }
            }
        }
        .onChange(of: values) {
            if case .add(let vehicle) = mode, !finished {
                FillUpDraft.write(values, for: vehicle.id)
            }
        }
        .navigationBarBackButtonHidden(true)
        .alert("Couldn’t save fill-up", isPresented: Binding(get: { stationError != nil }, set: { if !$0 { stationError = nil } })) {
            Button("OK") {}
        } message: { Text(stationError ?? "") }
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if case .add(let vehicle) = mode {
                    Button("Close", systemImage: "xmark") {
                        if FillUpDraft.stored.contains(where: { $0.vehicleID == vehicle.id }) {
                            discardPrompt = true
                        } else {
                            onClose()
                        }
                    }
                    .confirmationDialog("Close fill-up?", isPresented: $discardPrompt) {
                        Button("Keep Draft") { FillUpDraft.write(values, for: vehicle.id); onClose() }
                        Button("Discard Draft", role: .destructive) {
                            finished = true
                            FillUpDraft.write(nil, for: vehicle.id)
                            onClose()
                        }
                        Button("Cancel", role: .cancel) {}
                    }
                } else {
                    Button("Cancel", systemImage: "xmark", action: onClose)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if #available(iOS 26.0, *) {
                    Button("Save", systemImage: "checkmark", role: .confirm, action: save)
                        .foregroundColor(.accentText)
                } else {
                    Button("Save", systemImage: "checkmark", action: save)
                }

            }
        }
        .toolbar {
            ToolbarItem(placement: .keyboard) {
                Button("Done", action: { focusedField = nil })
            }
        }
    }

    private var title: String {
        switch mode {
        case .add: "Add New Fill Up"
        case .edit: "Update Fill Up"
        }
    }

    private var total: Decimal {
        MathUtils.totalCost(fuelAmount: values.fuelAmount, pricePerFuelAmount: values.pricePerFuelAmount)
    }

    private var fuelEconomy: Decimal {
        MathUtils.fuelEconomy(fuelAmount: values.gallons, distance: values.miles)
    }

    private func save() {
        if values.distance == nil && values.fuelAmount == nil && values.pricePerFuelAmount == nil {
            stationError = "Enter a distance, fuel amount, or price."
            return
        }
        if let d = values.distance, d < 0 || d.isNaN {
            stationError = "Distance cannot be negative."
            return
        }
        if let fuel = values.fuelAmount, fuel < 0 || fuel.isNaN {
            stationError = "Fuel amount cannot be negative."
            return
        }
        if let price = values.pricePerFuelAmount, price < 0 || price.isNaN {
            stationError = "Price cannot be negative."
            return
        }
        do {
            switch mode {
            case .add(let vehicle):
                guard vehicle.modelContext === modelContext, !vehicle.isDeleted, vehicle.archivedAt == nil else {
                    stationError = "This vehicle is no longer active."
                    return
                }
                try values.saveNewFillUp(for: vehicle, in: modelContext)
                finished = true
                FillUpDraft.write(nil, for: vehicle.id)
            case .edit(let fillUp, let saveEdit):
                try saveEdit(fillUp, values)
            }
            onClose()
        } catch {
            stationError = error.localizedDescription
        }
    }
}

//#Preview {
//    FillUpFormView()
//}
