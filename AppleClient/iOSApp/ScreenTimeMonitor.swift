import Combine
import Foundation

@MainActor
final class ScreenTimeMonitor: ObservableObject {
    @Published private(set) var isAuthorized = false
    @Published private(set) var authorizationDescription = "Screen Time monitoring requires an Apple Developer Program membership."

    func importObservations(into store: CloudKitStore) async {}
}
