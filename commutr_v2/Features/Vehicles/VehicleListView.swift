//
//  ContentView.swift
//  commutr_v2
//
//  Created by Austin Webre on 11/14/23.
//

import SwiftUI
import SwiftData

struct VehicleListView: View {
    private enum FormRoute: Identifiable {
        case add
        case edit(Vehicle)

        var id: String {
            switch self {
            case .add: "add"
            case .edit(let vehicle): "edit-\(ObjectIdentifier(vehicle))"
            }
        }
    }

    @Environment(\.modelContext) private var modelContext
    @Query(sort: [SortDescriptor(\Vehicle.make), SortDescriptor(\Vehicle.model), SortDescriptor(\Vehicle.year)])
    private var vehicles: [Vehicle]

    var selectedID: Vehicle.ID?
    var archivedSelection: () -> Void
    @State private var formRoute: FormRoute?
    @State private var errorMessage: String?
    private var activeVehicles: [Vehicle] { vehicles.filter { $0.archivedAt == nil } }
    private var archivedVehicles: [Vehicle] { vehicles.filter { $0.archivedAt != nil } }
    
    var body: some View {
        List {
            ForEach(activeVehicles) { vehicle in
                row(vehicle, archived: false)
            }
            if !archivedVehicles.isEmpty {
                Section("Archived Vehicles") {
                    ForEach(archivedVehicles) { vehicle in
                        row(vehicle, archived: true)
                    }
                }
            }
            Section {
                NavigationLink("Back Up & Restore") { VehicleBackupView() }
            }
        }
        .navigationTitle("Your Vehicles")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add Vehicle", systemImage: "plus") { formRoute = .add }
            }
        }
        .alert("Couldn’t update vehicle", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
        .sheet(item: $formRoute) { route in
            NavigationStack {
                switch route {
                case .add:
                    VehicleFormView(vehicle: nil, onClose: { formRoute = nil })
                case .edit(let vehicle):
                    VehicleFormView(vehicle: vehicle, onClose: { formRoute = nil })
                }
            }
        }
    }

    private func row(_ vehicle: Vehicle, archived: Bool) -> some View {
        VehicleManagementRow(vehicle: vehicle, archived: archived, isSelected: vehicle.id == selectedID,
                             edit: { formRoute = .edit(vehicle) },
                             perform: { perform($0, vehicle) })
    }

    private func perform(_ action: Vehicle.ArchiveAction, _ vehicle: Vehicle) {
        do {
            let wasSelected = selectedID == vehicle.id
            try vehicle.apply(action, in: modelContext)
            if wasSelected && action != .restore {
                archivedSelection()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

}

private struct VehicleManagementRow: View {
    let vehicle: Vehicle
    let archived: Bool
    let isSelected: Bool
    let edit: () -> Void
    let perform: (Vehicle.ArchiveAction) -> Void
    @State private var showConfirmation = false

    var body: some View {
        Group {
            if archived {
                HStack {
                    NavigationLink { ServiceHistoryView(vehicle: vehicle) } label: { VehicleListItem(vehicle: vehicle) }
                    Spacer()
                    Menu {
                        Button("Restore", systemImage: "arrow.uturn.backward") {
                            perform(.restore)
                        }
                        Button("Delete Permanently", systemImage: "trash", role: .destructive) {
                            showConfirmation = true
                        }
                    } label: {
                        Label("Actions for \(vehicle.getName())", systemImage: "ellipsis.circle")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                }

            } else {
                NavigationLink {
                    ServiceHistoryView(vehicle: vehicle)
                } label: {
                    HStack {
                        VehicleListItem(vehicle: vehicle)
                        Spacer()
                        if isSelected {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                                .accessibilityLabel("Current vehicle")
                        }
                    }
                }
                .buttonStyle(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Archive", systemImage: "archivebox") { showConfirmation = true }
                            .tint(.orange)
                        Button("Edit", systemImage: "pencil") { edit() }
                    }
                    .contextMenu {
                        Button("Edit", systemImage: "pencil") { edit() }
                        Button("Archive", systemImage: "archivebox") { showConfirmation = true }
                    }
            }
        }
        .confirmationDialog(archived ? "Permanently delete vehicle?" : "Archive vehicle?",
                            isPresented: $showConfirmation, titleVisibility: .visible) {
            if archived {
                Button("Delete Permanently", role: .destructive) { perform(.permanentlyDelete) }
            } else {
                Button("Archive Vehicle") { perform(.archive) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if archived {
                let count = vehicle.fillUps?.count ?? 0
                if count == 0 {
                    Text("This deletes its service history and markers. This cannot be undone.")
                } else if count == 1 {
                    Text("This also deletes 1 fill-up, service history and markers. This cannot be undone.")
                } else {
                    Text("This also deletes \(count) fill-ups, service history and markers. This cannot be undone.")
                }
            } else {
                Text("You can restore this vehicle and its fill-ups at any time.")
            }
        }
    }
}
