import Foundation
import WatchConnectivity

@MainActor
final class WatchConnectivityManager: NSObject, ObservableObject {
    @Published private(set) var isReachable = false
    private weak var store: CloudKitStore?

    func configure(store: CloudKitStore) {
        self.store = store
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        publishContext()
    }

    private func handle(_ values: [String: Any]) {
        guard let action = values["action"] as? String else { return }
        let name = (values["name"] as? String) ?? "Watch"
        let category = (values["category"] as? String) ?? "Offline"
        let project = (values["project"] as? String) ?? "Watch"
        switch action {
        case "start":
            let timer = ActiveTimer(name: name, category: category, project: project, startedAt: .now, source: .watch)
            ActiveTimerStore.save(timer)
            publishContext()
        case "stop":
            guard let timer = ActiveTimerStore.load(), let store else { return }
            let log = MobileLog(name: timer.name, category: timer.category, project: timer.project,
                                start: timer.startedAt, end: .now, source: .watch)
            Task {
                try? await store.save(log)
                ActiveTimerStore.save(nil)
                publishContext()
            }
        case "quickAdd":
            guard let store else { return }
            let end = Date.now
            let log = MobileLog(name: name, category: category, project: project,
                                start: end.addingTimeInterval(-15 * 60), end: end,
                                durationMin: 15, source: .watch)
            Task { try? await store.save(log); publishContext() }
        default: break
        }
    }

    private func publishContext() {
        guard WCSession.isSupported() else { return }
        let day = TimelineMerger.timelineDay(for: .now)
        let todayTotal = store?.timelineEntries.filter { TimelineMerger.isOnTimelineDay($0, date: day) }
            .reduce(0) { $0 + $1.durationMin } ?? 0
        var context: [String: Any] = ["todayTotal": todayTotal]
        if let timer = ActiveTimerStore.load() {
            context["timerStartedAt"] = timer.startedAt.timeIntervalSince1970
            context["timerName"] = timer.name
        }
        try? WCSession.default.updateApplicationContext(context)
    }
}

extension WatchConnectivityManager: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in isReachable = activationState == .activated }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in isReachable = session.isReachable }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in handle(message) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Task { @MainActor in handle(userInfo) }
    }
}
