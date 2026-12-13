//
//  FillUpsTopThree.swift
//  commutr_v2
//
//  Created by Austin Webre on 11/20/23.
//

import SwiftUI
import SwiftData

struct FillUpsListView: View {
    let vehicle: Vehicle
    let fullHistory: Bool
    let draftRow: HomeDraftRow?
    let openChart: (VehicleChartsView.Metric) -> Void
    let edit: (FillUp) -> Void
    let delete: (FillUp) -> Void
    @Query private var fillUps: [FillUp]
    @State private var fillUpToDelete: FillUp?
    @ScaledMetric(relativeTo: .body) private var threeRowHeight: CGFloat = 620
    @ScaledMetric(relativeTo: .caption) private var stationLineHeight: CGFloat = 18

    init(vehicle: Vehicle, fullHistory: Bool, draftRow: HomeDraftRow?, openChart: @escaping (VehicleChartsView.Metric) -> Void,
         edit: @escaping (FillUp) -> Void, delete: @escaping (FillUp) -> Void) {
        self.vehicle = vehicle
        self.fullHistory = fullHistory
        self.draftRow = draftRow
        self.openChart = openChart
        self.edit = edit
        self.delete = delete
        let id = vehicle.id
        _fillUps = Query(filter: #Predicate<FillUp> { $0.vehicle?.persistentModelID == id && $0.date != nil },
                         sort: [SortDescriptor(\.date, order: .reverse)])
    }

    var body: some View {
        Group {
            if fullHistory {
                fullHistoryList
            } else {
                GeometryReader { viewport in
                    summaryList(availableHeight: viewport.size.height)
                }
            }
        }
        .confirmationDialog(
            "Delete this fill up?",
            isPresented: Binding(
                get: { fillUpToDelete != nil },
                set: { if !$0 { fillUpToDelete = nil } }
            ),
            presenting: fillUpToDelete
        ) { fillUp in
            Button("Delete Fill Up", role: .destructive) { delete(fillUp) }
            Button("Cancel", role: .cancel) {}
        } message: { fillUp in
            if let date = fillUp.date {
                Text(date, format: .dateTime.month().day().year())
            }
        }
    }

    private func historyLimit(availableHeight: CGFloat) -> Int {
        let draftSlots = draftRow == nil ? 0 : 1
        let stationRows = fillUps.prefix(3 - draftSlots).filter { $0.linkedStation != nil }.count
        let fitsThree = availableHeight >= threeRowHeight + CGFloat(stationRows) * stationLineHeight
        return (fitsThree ? 3 : 2) - draftSlots
    }

    private func monthStart(for date: Date) -> Date {
        Calendar.current.dateInterval(of: .month, for: date)?.start ?? Calendar.current.startOfDay(for: date)
    }

    private var fullHistoryList: some View {
        ScrollViewReader { proxy in
            let grouped = Dictionary(grouping: fillUps) { fill in
                monthStart(for: fill.date ?? .now)
            }
            let months = grouped.keys.sorted(by: >)
            List {
                ForEach(months, id: \.self) { month in
                    Section {
                        rows(grouped[month] ?? [])
                    } header: { Text(month, format: .dateTime.month(.wide).year()).id(month) }
                }
            }
            .toolbar {
                if months.count > 1 {
                    Menu("Jump to month", systemImage: "calendar") {
                        ForEach(months, id: \.self) { month in
                            Button(month.formatted(.dateTime.month(.wide).year())) { proxy.scrollTo(month, anchor: .top) }
                        }
                    }
                }
            }
        }
    }

    private func summaryList(availableHeight: CGFloat) -> some View {
        List {
            Section {
                HomeTrends(fillUps: Array(fillUps.reversed()), openChart: openChart)
            } header: {
                HStack { Text("Overall averages"); Spacer(); Text("Trends") }
            }
            Section {
                draftRow
                rows(Array(fillUps.prefix(historyLimit(availableHeight: availableHeight))))
                if fillUps.isEmpty { Text("No fill-ups yet").foregroundStyle(.secondary) }
            } header: {
                HStack {
                    Text("Fill-up history")
                    Spacer()
                    if !fillUps.isEmpty {
                        NavigationLink("See all") {
                            VehicleFillUpsCardView(fullHistory: true, vehicle: vehicle)
                                .navigationTitle("Fill-up history")
                        }
                    }
                }
            }
        }
    }

    private func rows(_ entries: [FillUp]) -> some View {
        ForEach(entries, id: \.viewID) { fillUp in
            VStack {
                HStack {
                    if let date = fillUp.date{
                        Text(date, style: .date)
                            .font(.title3)
                        Spacer()
                    }
                    Text("\(fillUp.fuelEconomy.formatted()) MPG")
                        .font(.title3)
                        .accessibilityIdentifier("fill-up-mpg-" + (fillUp.backupID?.uuidString ?? ""))
                }.padding(.bottom, 5)
                HStack {
                    if let distance = fillUp.distance,
                       let distanceUnit = fillUp.distanceUnit {
                        Text("\(distance.formatted()) \(distanceUnit == .miles ? "mi" : "km")")
                            .font(.subheadline)
                        Spacer()
                    }

                    Text(fillUp.total, format: .currency(code: "USD"))
                        .font(.subheadline)
                }
                if let station = fillUp.linkedStation {
                    Label(station.name, systemImage: "fuelpump")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .swipeActions(edge: .trailing){
                Button(){
                    edit(fillUp)
                } label: {
                    Label("Edit", systemImage: "pencil")
                }.tint(.accent)
            }
            .swipeActions(edge: .leading){
                Button(){
                    fillUpToDelete = fillUp
                } label: {
                    Label("Delete", systemImage: "trash")
                }.tint(.red)
            }
        }
    }
}

struct HomeDraftRow: View {
    let draft: FillUpDraft
    let resume: () -> Void

    var body: some View {
        Button(action: resume) {
            HStack {
                Label("Continue fill-up", systemImage: "pencil")
                    .font(.headline)
                Spacer()
                if let distance = draft.values.distance {
                    Text("\(distance.formatted()) \(draft.values.distanceUnit == .kilometers ? "km" : "mi")")
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("resume-home-draft")
    }
}
