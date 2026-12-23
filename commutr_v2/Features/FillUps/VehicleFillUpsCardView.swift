//
//  VehicleFillUpsCardView.swift
//  commutr_v2
//
//  Created by Austin Webre on 11/21/23.
//

import SwiftUI
import SwiftData

struct VehicleFillUpsCardView: View {
    private struct EditSelection: Identifiable {
        let fillUp: FillUp
        var id: ObjectIdentifier { fillUp.viewID }
    }

    private enum UndoAction {
        case edit(FillUp, previous: FillUp.Values)
        case delete(FillUp.Values, UUID)

        var message: LocalizedStringResource {
            switch self {
            case .edit: "Fill-up updated"
            case .delete: "Fill-up deleted"
            }
        }

        var label: String {
            switch self {
            case .edit: "Undo Fill Up Edit"
            case .delete: "Undo Fill Up Deletion"
            }
        }
    }

    private struct UndoOffer {
        let id = UUID()
        let action: UndoAction
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var isUndoFocused: Bool
    var fullHistory = false
    var openChart: (VehicleChartsView.Metric) -> Void = { _ in }
    var draftRow: HomeDraftRow? = nil
    @State private var editSelection: EditSelection?
    @State private var savedEdit: UndoAction?
    @State private var undoOffer: UndoOffer?

    var vehicle: Vehicle

    @State private var stationError: String?

    var body: some View {
        FillUpsListView(
            vehicle: vehicle, fullHistory: fullHistory, draftRow: draftRow, openChart: openChart,
            edit: { editSelection = EditSelection(fillUp: $0) },
            delete: delete
        )
        .alert("Couldn’t save station", isPresented: Binding(get: { stationError != nil }, set: { if !$0 { stationError = nil } })) {
            Button("OK") {}
        } message: { Text(stationError ?? "") }
        .sheet(item: $editSelection, onDismiss: showSavedEdit) { selection in
            NavigationStack {
                FillUpFormView(mode: .edit(selection.fillUp, save: saveEdit),
                               onClose: { editSelection = nil })
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if let undoOffer {
                    undoBanner(for: undoOffer.action)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: undoOffer?.id)
        }
        .onChange(of: undoOffer?.id) {
            if let undoOffer {
                let message = String(localized: undoOffer.action.message)
                AccessibilityNotification.Announcement(String(localized: "\(message). Undo available.")).post()
            }
        }
        .task(id: isUndoFocused ? nil : undoOffer?.id) {
            guard let id = undoOffer?.id, !isUndoFocused else { return }
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, undoOffer?.id == id, !isUndoFocused else { return }
            undoOffer = nil
        }
    }

    private func undoBanner(for action: UndoAction) -> some View {
        HStack(spacing: 12) {
            Text(action.message)
                .font(.subheadline.weight(.medium))
            Spacer(minLength: 8)
            Button("Undo", action: undo)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 4)
                .frame(minHeight: 44)
                .accessibilityLabel(action.label)
                .accessibilityFocused($isUndoFocused)
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.vertical, 2)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(.primary.opacity(0.1))
                .allowsHitTesting(false)
        }
        .frame(maxWidth: 480)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func saveEdit(_ fillUp: FillUp, values: FillUp.Values) throws {
        guard canChange(fillUp) else {
            throw BackupProblem("This fill-up is no longer available.")
        }
        let previous = fillUp.values
        guard previous != values else { return }

        try fillUp.apply(values, in: modelContext)
        savedEdit = .edit(fillUp, previous: previous)
    }

    private func showSavedEdit() {
        guard let savedEdit else { return }
        undoOffer = UndoOffer(action: savedEdit)
        self.savedEdit = nil
    }

    private func delete(_ fillUp: FillUp) {
        guard canChange(fillUp) else { return }
        let values = fillUp.values
        let id = fillUp.backupID ?? UUID()
        modelContext.delete(fillUp)
        undoOffer = UndoOffer(action: .delete(values, id))
    }

    private func undo() {
        guard let undoOffer else { return }
        self.undoOffer = nil
        switch undoOffer.action {
        case .edit(let fillUp, let previous):
            guard canChange(fillUp) else { return }
            do { try fillUp.apply(previous, in: modelContext) }
            catch { stationError = error.localizedDescription; self.undoOffer = undoOffer; return }
        case .delete(let values, let id):
            guard vehicle.modelContext === modelContext, !vehicle.isDeleted else { return }
            do {
                let restored = try values.makeFillUp(for: vehicle, in: modelContext)
                restored.backupID = id
            }
            catch { stationError = error.localizedDescription; self.undoOffer = undoOffer; return }
        }
    }

    private func canChange(_ fillUp: FillUp) -> Bool {
        fillUp.modelContext === modelContext && !fillUp.isDeleted && fillUp.vehicle === vehicle
    }
}



//#Preview {
//    VehicleFillUpsCardView()
//}
