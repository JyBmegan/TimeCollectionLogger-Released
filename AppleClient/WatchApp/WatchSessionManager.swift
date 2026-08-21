import Foundation
import WatchConnectivity

@MainActor
final class WatchSessionManager: NSObject, ObservableObject {
    @Published private(set) var todayTotal = 0
    @Published private(set) var timerStartedAt: Date?
    @Published private(set) var timerName = ""

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func start() { send(["action": "start", "name": "Watch", "category": "Offline", "project": "Watch"]) }
    func stop() { send(["action": "stop"]) }
    func quickAdd() { send(["action": "quickAdd", "name": "Watch", "category": "Offline", "project": "Watch"]) }

    private func send(_ message: [String: Any]) {
        let session = WCSession.default
        if session.isReachable {
            session.sendMessage(message, replyHandler: nil, errorHandler: { _ in session.transferUserInfo(message) })
        } else {
            session.transferUserInfo(message)
        }
    }

    private func apply(_ context: [String: Any]) {
        todayTotal = context["todayTotal"] as? Int ?? 0
        timerName = context["timerName"] as? String ?? ""
        if let seconds = context["timerStartedAt"] as? TimeInterval {
            timerStartedAt = Date(timeIntervalSince1970: seconds)
        } else {
            timerStartedAt = nil
        }
    }
}

extension WatchSessionManager: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in apply(session.receivedApplicationContext) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in apply(applicationContext) }
    }
}
