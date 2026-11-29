//
//  commutr_v2App.swift
//  commutr_v2
//
//  Created by Austin Webre on 11/14/23.
//

import AppIntents
import CoreSpotlight
import SwiftUI
import WidgetKit
import SwiftData
#if DEBUG
import CoreData
#endif

@main
struct commutr_v2App: App {
    static let sharedModelContainer: ModelContainer = {
        let schema = Schema(versionedSchema: CurrentVehicleSchema.self)
        #if DEBUG
        let inMemory = ProcessInfo.processInfo.arguments.contains("-inMemoryStore")
        #else
        let inMemory = false
        #endif
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)

        do {
            return try ModelContainer(for: schema, migrationPlan: StationMigration.self, configurations: [modelConfiguration])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    init() {
        VehicleQuestionShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-initializeCloudKitSchema") {
                ProgressView("Initializing development schema…")
                    .task { await DevelopmentSchema.run() }
            } else {
                dashboard
            }
            #else
            dashboard
            #endif
        }
    }

    private var dashboard: some View {
        VehicleNavigationView()
            .background {
                if #available(iOS 18.4, *), !ProcessInfo.processInfo.arguments.contains("-inMemoryStore") {
                    ServiceIndexObserver()
                    FillUpIndexObserver()
                }
            }
            .task {
                do { try VehicleBackup.assignMissingIDs(in: Self.sharedModelContainer.mainContext) }
                catch { NSLog("Backup ID assignment failed: %@", error.localizedDescription) }
            }
            .modelContainer(Self.sharedModelContainer)
    }
}

#if DEBUG
private enum DevelopmentSchema {
    static func run() async {
        do {
            try await Task.detached { try initialize() }.value
            print("Development schema initialization succeeded for iCloud.commutr.")
            fflush(stdout)
            exit(EXIT_SUCCESS)
        } catch {
            print("Development schema initialization failed: \(error as NSError)")
            fflush(stdout)
            exit(EXIT_FAILURE)
        }
    }

    private static func initialize() throws {
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: CurrentVehicleSchema.models) else {
            throw NSError(domain: "DevelopmentSchema", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not generate the Vehicle and FillUp model."])
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let container = NSPersistentCloudKitContainer(name: "DevelopmentSchema", managedObjectModel: model)
        let description = NSPersistentStoreDescription(url: directory.appendingPathComponent("Schema.sqlite"))
        description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: "iCloud.commutr")
        description.shouldAddStoreAsynchronously = false
        container.persistentStoreDescriptions = [description]

        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }
        defer {
            let coordinator = container.persistentStoreCoordinator
            for store in coordinator.persistentStores { try? coordinator.remove(store) }
        }
        try container.initializeCloudKitSchema()
    }
}
#endif

private struct VehicleNavigationView: View {
    private enum Destination { case home, charts, vehicles, add }

    @Query(filter: #Predicate<Vehicle> { $0.archivedAt == nil })
    private var vehicles: [Vehicle]
    @AppStorage("currentVehicleID") private var savedID = Data()
    @State private var chartsOpenedFromHome = false
    @State private var chartTarget: VehicleChartsView.Metric?
    @State private var destination = Destination.home
    @Environment(\.modelContext) private var context
    @State private var openedFill: FillUp?
    @State private var openedService: VehicleEvent?
    @State private var addingFor: Vehicle?
    @State private var chooseReplacement = false

    @AppStorage(FillUpDraft.key) private var draftData = Data()

    private var resumableDrafts: [(FillUpDraft, Vehicle)] {
        let drafts = (try? JSONDecoder().decode([FillUpDraft].self, from: draftData)) ?? []
        return drafts.compactMap { draft in
            vehicles.first { $0.id == draft.vehicleID }.map { (draft, $0) }
        }
    }

    private var widgetDraft: WidgetDraft? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let (draft, vehicle) = resumableDrafts.first,
              let data = try? encoder.encode(vehicle.id) else { return nil }
        return WidgetDraft(vehicleKey: data.base64EncodedString(), name: vehicle.getName(),
                           distance: draft.values.distance, unit: draft.values.distanceUnit == .kilometers ? "km" : "mi")
    }

    private var current: Vehicle? {
        let id = try? JSONDecoder().decode(Vehicle.ID.self, from: savedID)
        return vehicles.first { $0.id == id } ?? vehicles.first { $0.isPrimary == true } ?? vehicles.first
    }

    private var selection: Binding<Destination> {
        Binding(get: { vehicles.isEmpty ? .vehicles : destination }, set: { next in
            if next == .add {
                addingFor = current
            } else {
                destination = next
            }
        })
    }

    var body: some View {
        Group {
            if #available(iOS 27, *) {
                TabView(selection: selection) {
                    Tab("Home", systemImage: "house", value: Destination.home) { dashboard(.home) }
                    Tab("Charts", systemImage: "chart.xyaxis.line", value: Destination.charts) { dashboard(.charts) }
                    Tab("Vehicles", systemImage: "car.2", value: Destination.vehicles) { management }
                    if current != nil {
                        Tab("Add Fill Up", systemImage: "plus", value: Destination.add, role: .prominent) { Color.clear }
                    }
                }
            } else {
                TabView(selection: selection) {
                    dashboard(.home).tabItem { Label("Home", systemImage: "house") }.tag(Destination.home)
                    dashboard(.charts).tabItem { Label("Charts", systemImage: "chart.xyaxis.line") }.tag(Destination.charts)
                    management.tabItem { Label("Vehicles", systemImage: "car.2") }.tag(Destination.vehicles)
                }
            }
        }
        .onChange(of: destination) {
            if destination != .charts {
                chartsOpenedFromHome = false
                chartTarget = nil
            }
        }
        .onChange(of: widgetDraft, initial: true) {
            if WidgetDraft.publish(widgetDraft) {
                WidgetCenter.shared.reloadTimelines(ofKind: WidgetDraft.kind)
            }
        }
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            if #available(iOS 18.4, *),
               let key = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
               let entity = EntityIdentifier(activityIdentifier: key),
               let id = UUID(uuidString: entity.identifier) {
                if entity.entityType == ServiceRecordEntity.self { showService(id) }
                if entity.entityType == FillUpRecordEntity.self { showFill(id) }
            }
        }
        .onOpenURL { url in
            guard url.scheme == "dailycommutr" else { return }
            if url.host == "fill-up", let id = UUID(uuidString: url.lastPathComponent) {
                showFill(id)
                return
            }
            if url.host == "service", let id = UUID(uuidString: url.lastPathComponent) {
                showService(id)
                return
            }
            guard url.host == "log-fill-up", addingFor == nil else { return }
            let key = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "vehicle" }?.value
            let id = key.flatMap { Data(base64Encoded: $0) }.flatMap { try? JSONDecoder().decode(Vehicle.ID.self, from: $0) }
            let shown = resumableDrafts.first { $0.1.id == id }?.1
            if let vehicle = shown ?? resumableDrafts.first?.1 ?? current {
                select(vehicle)
                destination = .home
                addingFor = vehicle
            } else {
                destination = .vehicles
            }
        }
        .sheet(item: $openedFill) { fill in
            NavigationStack {
                FillUpRecordDetail(fill: fill)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { openedFill = nil } } }
            }
        }
        .sheet(item: $openedService) { event in
            if let vehicle = event.vehicle, event.serviceVisit != nil {
                NavigationStack {
                    ServiceVisitDetail(vehicle: vehicle, event: event)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { openedService = nil } } }
                }
            }
        }
        .sheet(item: $addingFor) { vehicle in
            NavigationStack {
                FillUpFormView(mode: .add(vehicle), onClose: { addingFor = nil })
            }
        }
    }

    private func showFill(_ id: UUID) {
        let query = FetchDescriptor<FillUp>(predicate: #Predicate { $0.backupID == id })
        guard let fill = try? context.fetch(query).first, fill.vehicle != nil else { return }
        openedFill = fill
    }

    private func showService(_ id: UUID) {
        let query = FetchDescriptor<VehicleEvent>(predicate: #Predicate { $0.eventID == id })
        guard let event = try? context.fetch(query).first, event.serviceVisit != nil else { return }
        openedService = event
    }

    private var management: some View {
        NavigationStack {
            VehicleListView(selectedID: current?.id, archivedSelection: {
                savedID = Data()
                chooseReplacement = vehicles.filter { $0.archivedAt == nil }.count > 1
            })
            .confirmationDialog("Choose your current vehicle", isPresented: $chooseReplacement, titleVisibility: .visible) {
                ForEach(vehicles) { vehicle in
                    Button(menuName(vehicle)) { select(vehicle) }
                }
            }
        }
    }

    private func menuName(_ vehicle: Vehicle) -> String {
        let name = vehicle.getName()
        if vehicles.contains(where: { $0.id != vehicle.id && $0.getName() == name }) {
            return "\(name) · \(vehicle.historySummary)"
        }
        return name
    }

    private func select(_ vehicle: Vehicle) {
        if let encoded = try? JSONEncoder().encode(vehicle.id) { savedID = encoded }
    }

    private func dashboard(_ page: Destination) -> some View {
        NavigationStack {
            Group {
                if let vehicle = current {
                    Group {
                        if page == .home {
                            let draft = resumableDrafts.first { $0.1.id == vehicle.id }?.0
                            VehicleDetailView(vehicle: vehicle, draftRow: draft.map { draft in
                                HomeDraftRow(draft: draft) { addingFor = vehicle }
                            }) { metric in
                                chartsOpenedFromHome = true
                                chartTarget = metric
                                destination = .charts
                            }
                        } else {
                            VehicleChartsView(vehicle: vehicle, target: $chartTarget)
                        }
                    }
                    .id(vehicle.id)
                    .navigationTitle(vehicle.getName())
                    .toolbarTitleDisplayMode(.inline)
                    .toolbar {
                        if page == .charts && chartsOpenedFromHome {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Back to Home", systemImage: "chevron.backward") {
                                    destination = .home
                                }
                                .labelStyle(.iconOnly)
                            }
                        }
                        if page == .home {
                            ToolbarItem(placement: .topBarLeading) {
                                NavigationLink { AskVehicleView(vehicle: vehicle) } label: {
                                    Label("Ask Daily Commutr", systemImage: "text.bubble")
                                }
                            }
                            ToolbarItem(placement: .topBarTrailing) {
                                NavigationLink { FailedScansView() } label: {
                                    Label("Failed Scans", systemImage: "tray.full")
                                }
                            }
                        }
                        if vehicles.count > 1 {
                            ToolbarTitleMenu {
                                ForEach(vehicles) { option in
                                    Button {
                                        select(option)
                                    } label: {
                                        if option.id == vehicle.id {
                                            Label(menuName(option), systemImage: "checkmark")
                                        } else {
                                            Text(menuName(option))
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .safeAreaInset(edge: .bottom) {
                        if #available(iOS 27, *) {
                            EmptyView()
                        } else if #available(iOS 26, *) {
                            Button("Add Fill Up", systemImage: "plus") { addingFor = vehicle }
                                .buttonStyle(.glassProminent)
                        }
                    }
                } else {
                    ContentUnavailableView("No active vehicles", systemImage: "car.2")
                }
            }
        }
    }
}
