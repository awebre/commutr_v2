import SwiftUI

struct VehicleListItem: View {
    var vehicle: Vehicle

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(vehicle.getName())
                if vehicle.isPrimary == true {
                    Circle().fill(.accent).frame(width: 10, height: 10)
                        .accessibilityLabel("Primary vehicle")
                }
            }
            Text(vehicle.historySummary)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
