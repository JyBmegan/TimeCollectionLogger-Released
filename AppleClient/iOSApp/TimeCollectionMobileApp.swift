import SwiftUI

@main
struct TimeCollectionMobileApp: App {
    @StateObject private var store = CloudKitStore()
    @StateObject private var watch = WatchConnectivityManager()
    @StateObject private var route = AppRoute()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(watch)
                .environmentObject(route)
                .task {
                    watch.configure(store: store)
                    await store.refresh()
                    await QuietReminderScheduler.shared.ensureScheduled()
                }
                .onOpenURL { route.handle($0) }
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    Task { await store.refresh() }
                }
        }
    }
}

@MainActor
final class AppRoute: ObservableObject {
    @Published var showRecorder = false

    func handle(_ url: URL) {
        guard url.scheme == AppConfiguration.urlScheme else { return }
        showRecorder = url.host == "record"
    }
}
