import SwiftUI

@main
struct TimeCollectionWatchApp: App {
    @StateObject private var session = WatchSessionManager()

    var body: some Scene {
        WindowGroup {
            WatchHomeView()
                .environmentObject(session)
        }
    }
}
