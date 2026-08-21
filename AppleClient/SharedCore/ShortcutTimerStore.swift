import Foundation

@MainActor
enum ShortcutTimerStore {
    private static let timersKey = "timecollection.shortcut.timers"

    static var displayTimer: ActiveTimer? {
        loadTimers().values.sorted { $0.startedAt < $1.startedAt }.first
    }

    static func start(key: String, name: String, category: String, project: String) {
        let normalizedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedKey.isEmpty else { return }

        var timers = loadTimers()
        guard timers[normalizedKey] == nil else { return }
        let now = Date.now

        // iOS can delay an "App closed" automation. A phone has one foreground
        // app, so starting a different tracked app is the most reliable stop.
        let finishedTimers = timers.values
        timers.removeAll()
        saveLogs(for: finishedTimers, endingAt: now)
        let normalizedCategory = ShortcutTrackingOverrides.category(
            key: normalizedKey, name: name, project: project, proposed: category
        )
        timers[normalizedKey] = ActiveTimer(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty(or: "Phone: Shortcut"),
            category: normalizedCategory.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty(or: "Phone"),
            project: project.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty(or: "Phone"),
            startedAt: now,
            source: .shortcut
        )
        saveTimers(timers)
        updateWidget()
    }

    static func stop(key: String) {
        let normalizedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        var timers = loadTimers()
        guard let timer = timers.removeValue(forKey: normalizedKey) else { return }
        saveTimers(timers)
        saveLogs(for: [timer], endingAt: .now)
        updateWidget()
    }

    private static func saveLogs(for timers: some Sequence<ActiveTimer>, endingAt end: Date) {
        for timer in timers {
            guard end.timeIntervalSince(timer.startedAt) >= ShortcutLogPolicy.minimumEventDuration else { continue }
            let category = ShortcutTrackingOverrides.category(
                key: "", name: timer.name, project: timer.project, proposed: timer.category
            )
            let log = MobileLog(name: timer.name, category: category, project: timer.project,
                                start: timer.startedAt, end: end, source: .shortcut)
            LocalTimelineStore.shared.save(log)
        }
        // App automations can run while the UI is not open. Once the user has
        // selected TimeLogger in Files, completed records are exported there
        // immediately and the Mac imports them on its next bridge pass.
        Task { _ = try? ICloudDriveBridge.sync() }
    }

    private static func loadTimers() -> [String: ActiveTimer] {
        guard let data = UserDefaults.standard.data(forKey: timersKey) else { return [:] }
        return (try? JSONDecoder().decode([String: ActiveTimer].self, from: data)) ?? [:]
    }

    private static func saveTimers(_ timers: [String: ActiveTimer]) {
        guard let data = try? JSONEncoder().encode(timers) else { return }
        UserDefaults.standard.set(data, forKey: timersKey)
    }

    private static func updateWidget() {
        let entries = TimelineMerger.merged(snapshot: nil, mobileLogs: LocalTimelineStore.shared.loadLogs())
        SharedTimelineCache.save(entries: entries, activeTimer: ActiveTimerStore.load() ?? displayTimer)
    }
}

private extension String {
    func nonEmpty(or fallback: String) -> String {
        isEmpty ? fallback : self
    }
}
