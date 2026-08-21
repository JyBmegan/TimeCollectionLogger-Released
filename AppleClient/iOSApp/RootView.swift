import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @EnvironmentObject private var store: CloudKitStore
    @EnvironmentObject private var route: AppRoute
    @State private var selectedTab = 0

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    var body: some View {
        TabView(selection: $selectedTab) {
            TodayTimelineView(entries: store.timelineEntries)
                .tabItem { Label("Today", systemImage: "calendar") }
                .tag(0)

            if isPad {
                WeekTimelineView(entries: store.timelineEntries)
                    .tabItem { Label("Week", systemImage: "calendar.badge.clock") }
                    .tag(1)
            }

            StatisticsView(entries: store.timelineEntries)
                .tabItem { Label("Stats", systemImage: "chart.bar") }
                .tag(isPad ? 2 : 1)

            RecorderView()
                .tabItem { Label("Record", systemImage: "plus.circle") }
                .tag(isPad ? 3 : 2)

            SettingsView()
                .tabItem { Label("Settings", systemImage: "slider.horizontal.3") }
                .tag(isPad ? 4 : 3)
        }
        .tint(.primary)
        .sheet(isPresented: $route.showRecorder) {
            NavigationStack { RecorderView() }
        }
        .refreshable { await store.refresh() }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var store: CloudKitStore
    @AppStorage("hideActivityNames", store: AppConfiguration.sharedDefaults)
    private var hideActivityNames = false
    @AppStorage("timelineLabelMode", store: AppConfiguration.sharedDefaults)
    private var timelineLabelMode = TimelineLabelMode.project.rawValue
    @State private var showICloudFolderPicker = false
    @State private var iCloudMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Privacy") {
                    Toggle("Hide activity names", isOn: $hideActivityNames)
                    Picker("Timeline labels", selection: $timelineLabelMode) {
                        Text("Project names").tag(TimelineLabelMode.project.rawValue)
                        Text("Category only").tag(TimelineLabelMode.category.rawValue)
                        Text("Hidden").tag(TimelineLabelMode.hidden.rawValue)
                    }
                    .disabled(hideActivityNames)
                    Text("Reminders use a generic title and no sound. Disable banners and previews in iOS notification settings to keep them private.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Automatic phone tracking") {
                    Text("Screen Time app and website monitoring requires the paid Apple Developer Program. Manual timers and backfill remain available in this personal build.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Sync") {
                    Text("Choose the TimeLogger folder in iCloud Drive once. This device writes private sync files there; your Mac remains the only device with the Notion key.")
                        .foregroundStyle(.secondary)
                    Button {
                        showICloudFolderPicker = true
                    } label: {
                        Label(ICloudDriveBridge.isConfigured ? "Change TimeLogger folder" : "Choose TimeLogger folder",
                              systemImage: "folder")
                    }

                    if ICloudDriveBridge.isConfigured {
                        Button("Sync now") {
                            Task { await store.refresh() }
                        }
                        Button("Forget TimeLogger folder", role: .destructive) {
                            ICloudDriveBridge.clearConfiguration()
                            iCloudMessage = "The iCloud Drive folder was removed from this device."
                        }
                    }

                    if let lastSynced = store.lastMobileSyncAt {
                        Text("Last iCloud sync: \(lastSynced.formatted(date: .abbreviated, time: .shortened))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let iCloudMessage {
                        Text(iCloudMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let syncError = store.syncError {
                        Text(syncError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Settings")
        }
        .fileImporter(isPresented: $showICloudFolderPicker, allowedContentTypes: [.folder],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let folders):
                guard let folder = folders.first else { return }
                do {
                    try ICloudDriveBridge.configure(folderURL: folder)
                    iCloudMessage = "TimeLogger is ready. New records will be queued in iCloud Drive."
                    Task { await store.refresh() }
                } catch {
                    iCloudMessage = error.localizedDescription
                }
            case .failure(let error):
                iCloudMessage = error.localizedDescription
            }
        }
    }
}
