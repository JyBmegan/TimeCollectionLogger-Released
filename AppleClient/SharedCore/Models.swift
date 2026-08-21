import Foundation

enum MobileLogSource: String, Codable, CaseIterable, Sendable {
    case manual
    case watch
    case shortcut
    case screenTime
}

enum MobileLogStatus: String, Codable, Sendable {
    case pending
    case published
}

struct MobileLog: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var category: String
    var project: String
    var start: Date
    var end: Date
    var durationMin: Int
    var durationSec: Int?
    var source: MobileLogSource
    var status: MobileLogStatus
    var notionPageID: String?
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(), name: String, category: String, project: String,
        start: Date, end: Date, durationMin: Int? = nil, durationSec: Int? = nil,
        source: MobileLogSource, status: MobileLogStatus = .pending,
        notionPageID: String? = nil, createdAt: Date = .now, updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.project = project
        self.start = start
        self.end = max(end, start)
        let elapsed = self.end.timeIntervalSince(start)
        let trackedSeconds = max(0, durationSec ?? Int(elapsed))
        let calculatedMinutes = source == .shortcut
            ? trackedSeconds / 60
            : max(1, Int(ceil(elapsed / 60)))
        self.durationMin = durationMin ?? calculatedMinutes
        self.durationSec = source == .shortcut ? trackedSeconds : durationSec
        self.source = source
        self.status = status
        self.notionPageID = notionPageID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

enum TimelineMergePolicy {
    static func gap(for category: String) -> TimeInterval {
        switch category {
        case "Research", "Exploration", "Work": return 30 * 60
        case "Entertainment", "Web": return 5 * 60
        case "Offline": return 15 * 60
        default: return 10 * 60
        }
    }
}

enum ShortcutLogPolicy {
    // Match the desktop collector: raw ActivityWatch events below five seconds
    // are ignored, then completed sessions are filtered by category.
    static let minimumEventDuration: TimeInterval = 5
    static let stabilityTimeout: TimeInterval = 5 * 60

    static func minimumRecordedMinutes(for category: String) -> Int {
        switch category {
        default: return 3
        }
    }

    static func isEligible(_ log: MobileLog) -> Bool {
        guard log.source == .shortcut else { return true }
        return log.durationMin >= minimumRecordedMinutes(for: log.category)
    }

    /// First coalesce fragments, then discard sessions below the shared
    /// three-minute threshold. This keeps one quick app switch from becoming
    /// a visible or syncable record.
    /// This lets short visits become one legitimate session before filtering.
    static func normalized(_ logs: [MobileLog], discardingLegacyMinimum: Bool = false) -> [MobileLog] {
        coalesced(logs, discardingLegacyMinimum: discardingLegacyMinimum).filter(isEligible)
    }

    static func coalesced(_ logs: [MobileLog], discardingLegacyMinimum: Bool = false) -> [MobileLog] {
        let cleaned = logs.filter { log in
            guard log.source == .shortcut else { return true }

            // Versions before the duration fix wrote short callbacks as an
            // artificial two-minute range. Those intervals are not recoverable.
            let isLegacyMinimum = discardingLegacyMinimum &&
                log.durationMin == 2 && abs(log.end.timeIntervalSince(log.start) - 2 * 60) < 1
            return !isLegacyMinimum
        }

        var result: [MobileLog] = []
        for log in cleaned.sorted(by: { $0.start < $1.start }) {
            guard let index = result.indices.reversed().first(where: {
                shouldMerge(result[$0], log)
            }) else {
                result.append(log)
                continue
            }
            result[index] = merged(result[index], log)
        }
        return result.sorted(by: { $0.start < $1.start })
    }

    private static func shouldMerge(_ existing: MobileLog, _ incoming: MobileLog) -> Bool {
        existing.source == .shortcut &&
        incoming.source == .shortcut &&
        existing.status == incoming.status &&
        existing.category == incoming.category &&
        existing.project == incoming.project &&
        incoming.start < existing.end.addingTimeInterval(TimelineMergePolicy.gap(for: incoming.category))
    }

    private static func merged(_ existing: MobileLog, _ incoming: MobileLog) -> MobileLog {
        let overlap = max(0, min(existing.end, incoming.end).timeIntervalSince(max(existing.start, incoming.start)))
        let smallerSpan = max(1, min(existing.end.timeIntervalSince(existing.start),
                                     incoming.end.timeIntervalSince(incoming.start)))
        let combinedSeconds: Int
        if overlap / smallerSpan >= 0.5 {
            combinedSeconds = max(durationSeconds(for: existing), durationSeconds(for: incoming))
        } else {
            combinedSeconds = max(0, durationSeconds(for: existing) + durationSeconds(for: incoming) - Int(overlap))
        }
        let name = existing.name.count >= incoming.name.count ? existing.name : incoming.name
        return MobileLog(id: existing.id, name: name, category: existing.category,
                         project: existing.project, start: min(existing.start, incoming.start),
                         end: max(existing.end, incoming.end), durationMin: combinedSeconds / 60,
                         durationSec: combinedSeconds,
                         source: existing.source, status: existing.status,
                         notionPageID: existing.notionPageID, createdAt: existing.createdAt,
                         updatedAt: max(existing.updatedAt, incoming.updatedAt))
    }

    private static func durationSeconds(for log: MobileLog) -> Int {
        log.durationSec ?? max(0, log.durationMin * 60)
    }
}

enum ShortcutTrackingOverrides {
    static func category(key: String, name: String, project: String, proposed: String) -> String {
        let englishValues = [key, name, project].map { $0.lowercased() }
        if englishValues.contains(where: { $0.contains("xiaohongshu") || $0 == "xhs" }) ||
            [key, name, project].contains(where: { $0.contains("小红书") }) {
            return "Entertainment"
        }
        return proposed
    }

    static func normalized(_ log: MobileLog) -> MobileLog {
        guard log.source == .shortcut else { return log }
        var corrected = log
        corrected.category = category(key: log.name, name: log.name, project: log.project, proposed: log.category)
        return corrected
    }
}

struct TrackingGroup: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var category: String
    var project: String
    var incrementMinutes: Int
    var isEnabled: Bool

    init(
        id: UUID = UUID(), name: String, category: String, project: String,
        incrementMinutes: Int = 5, isEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.project = project
        self.incrementMinutes = max(incrementMinutes, 5)
        self.isEnabled = isEnabled
    }
}

struct TimelineEntry: Identifiable, Codable, Hashable, Sendable {
    var sourceID: String?
    var category: String
    var project: String
    var start: Date
    var end: Date
    var name: String
    var durationMin: Int

    var id: String { sourceID ?? "\(name)|\(start.timeIntervalSince1970)|\(end.timeIntervalSince1970)" }

    init(sourceID: String? = nil, category: String, project: String, start: Date,
         end: Date, name: String, durationMin: Int) {
        self.sourceID = sourceID
        self.category = category
        self.project = project
        self.start = start
        self.end = end
        self.name = name
        self.durationMin = durationMin
    }

    init(_ log: MobileLog) {
        self.init(sourceID: log.notionPageID, category: log.category, project: log.project,
                  start: log.start, end: log.end, name: log.name, durationMin: log.durationMin)
    }
}

struct TimelineSnapshot: Codable, Hashable, Sendable {
    var weekStart: String
    var updated: Date
    var entries: [TimelineEntry]
}

struct ActiveTimer: Codable, Hashable, Sendable {
    var name: String
    var category: String
    var project: String
    var startedAt: Date
    var source: MobileLogSource
}

struct ScreenTimeObservation: Codable, Hashable, Sendable {
    var id: UUID
    var groupID: UUID
    var observedAt: Date
    var minutes: Int
}

enum ScreenTimeConfigurationStore {
    private static let groupsKey = "timecollection.screen-time.groups"
    private static let observationsKey = "timecollection.screen-time.observations"

    static func saveGroup(_ group: TrackingGroup) {
        var groups = loadGroups()
        groups[group.id.uuidString] = group
        save(groups, key: groupsKey)
    }

    static func group(id: UUID) -> TrackingGroup? { loadGroups()[id.uuidString] }

    static func append(_ observation: ScreenTimeObservation) {
        var observations = loadObservations()
        guard !observations.contains(where: { $0.groupID == observation.groupID &&
            abs($0.observedAt.timeIntervalSince(observation.observedAt)) < 60 }) else { return }
        observations.append(observation)
        save(observations, key: observationsKey)
    }

    static func takeObservations() -> [ScreenTimeObservation] {
        let observations = loadObservations()
        save([ScreenTimeObservation](), key: observationsKey)
        return observations
    }

    private static func loadGroups() -> [String: TrackingGroup] {
        load([String: TrackingGroup].self, key: groupsKey) ?? [:]
    }

    private static func loadObservations() -> [ScreenTimeObservation] {
        load([ScreenTimeObservation].self, key: observationsKey) ?? []
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let defaults = UserDefaults(suiteName: AppConfiguration.appGroupIdentifier),
              let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func save<T: Encodable>(_ value: T, key: String) {
        guard let defaults = UserDefaults(suiteName: AppConfiguration.appGroupIdentifier),
              let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}

enum TimelineMerger {
    static let minimumDisplayDuration = 3
    static let dayRolloverHour = 4

    static func merged(snapshot: TimelineSnapshot?, mobileLogs: [MobileLog]) -> [TimelineEntry] {
        var entries = snapshot?.entries ?? []
        let snapshotPageIDs = Set(entries.compactMap(\.sourceID))
        for log in mobileLogs {
            if let notionPageID = log.notionPageID, snapshotPageIDs.contains(notionPageID) {
                continue
            }
            entries.append(TimelineEntry(log))
        }
        return coalesced(entries.filter { $0.durationMin >= minimumDisplayDuration })
    }

    /// The phone can emit an App "closed" automation after the next App has
    /// already opened. Collapse matching fragments so one foreground session
    /// is shown once, even when Shortcuts delivers those events out of order.
    static func coalesced(_ entries: [TimelineEntry]) -> [TimelineEntry] {
        let sorted = entries.sorted { $0.start < $1.start }
        var result: [TimelineEntry] = []

        for entry in sorted {
            var mergeIndex: Int?
            for index in result.indices.reversed() {
                let previous = result[index]
                guard previous.category == entry.category,
                      previous.project == entry.project,
                      entry.start < previous.end.addingTimeInterval(TimelineMergePolicy.gap(for: entry.category))
                else { continue }
                mergeIndex = index
                break
            }

            guard let mergeIndex else {
                result.append(entry)
                continue
            }

            let previous = result[mergeIndex]
            result[mergeIndex] = TimelineEntry(
                sourceID: previous.sourceID == entry.sourceID ? previous.sourceID : nil,
                category: previous.category,
                project: previous.project,
                start: min(previous.start, entry.start),
                end: max(previous.end, entry.end),
                name: previous.name.count >= entry.name.count ? previous.name : entry.name,
                durationMin: mergedDuration(previous, entry)
            )
        }
        return result.sorted { $0.start < $1.start }
    }

    private static func mergedDuration(_ previous: TimelineEntry, _ entry: TimelineEntry) -> Int {
        let overlap = max(0, min(previous.end, entry.end).timeIntervalSince(max(previous.start, entry.start)))
        let smallerSpan = max(1, min(previous.end.timeIntervalSince(previous.start),
                                     entry.end.timeIntervalSince(entry.start)))
        if overlap / smallerSpan >= 0.5 {
            return max(previous.durationMin, entry.durationMin)
        }
        return max(1, previous.durationMin + entry.durationMin - Int(overlap / 60))
    }

    static func weekStart(for date: Date, calendar: Calendar = .current) -> Date {
        let day = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: day)
        return calendar.date(byAdding: .day, value: -((weekday + 5) % 7), to: day)!
    }

    /// Keep late-night activity with the evening it belongs to. This is the
    /// same 04:00 rollover used by the Mac desktop timeline.
    static func timelineDay(for date: Date, calendar: Calendar = .current) -> Date {
        let day = calendar.startOfDay(for: date)
        guard calendar.component(.hour, from: date) < dayRolloverHour else { return day }
        return calendar.date(byAdding: .day, value: -1, to: day)!
    }

    static func isOnTimelineDay(_ entry: TimelineEntry, date: Date, calendar: Calendar = .current) -> Bool {
        calendar.isDate(timelineDay(for: entry.start, calendar: calendar), inSameDayAs: date)
    }

    static func weekKey(for date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: weekStart(for: date, calendar: calendar))
    }
}
