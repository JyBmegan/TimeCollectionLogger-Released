import CloudKit
import Combine
import Foundation

@MainActor
final class CloudKitStore: ObservableObject {
    @Published private(set) var mobileLogs: [MobileLog] = []
    @Published private(set) var trackingGroups: [TrackingGroup] = []
    @Published private(set) var snapshot: TimelineSnapshot?
    @Published private(set) var syncError: String?
    @Published private(set) var isSyncing = false
    @Published private(set) var lastMobileSyncAt: Date?

    // A Personal Team build has no CloudKit entitlement. Deferring this avoids
    // constructing CKContainer until the paid sync configuration is enabled.
    private lazy var database = CKContainer(identifier: AppConfiguration.cloudContainerIdentifier).privateCloudDatabase
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let localStore = LocalTimelineStore.shared

    var timelineEntries: [TimelineEntry] {
        TimelineMerger.merged(snapshot: snapshot, mobileLogs: mobileLogs)
    }

    func refresh(week: Date = .now) async {
        isSyncing = true
        defer { isSyncing = false }
        guard AppConfiguration.cloudKitEnabled else {
            localStore.normalizeKnownShortcutCategories()
            localStore.compactShortcutLogs()
            do {
                if let outcome = try ICloudDriveBridge.sync(week: week) {
                    localStore.applyAcknowledgements(outcome.acknowledgements)
                    if let snapshot = outcome.snapshot { localStore.save(snapshot) }
                    lastMobileSyncAt = outcome.syncedAt
                }
                syncError = nil
            } catch {
                // The local record remains queued. Network availability should
                // never make the recorder fail or discard a completed session.
                syncError = error.localizedDescription
            }
            mobileLogs = localStore.loadLogs()
            trackingGroups = localStore.loadGroups()
            snapshot = localStore.loadSnapshot(weekKey: TimelineMerger.weekKey(for: week))
            SharedTimelineCache.save(entries: timelineEntries,
                                     activeTimer: ActiveTimerStore.load() ?? ShortcutTimerStore.displayTimer)
            return
        }
        do {
            async let logs = fetchMobileLogs(since: Calendar.current.date(byAdding: .day, value: -35, to: week) ?? week)
            async let groups = fetchTrackingGroups()
            async let snapshot = fetchSnapshot(weekKey: TimelineMerger.weekKey(for: week))
            mobileLogs = try await logs
            trackingGroups = try await groups
            self.snapshot = try await snapshot
            syncError = nil
            SharedTimelineCache.save(entries: timelineEntries, activeTimer: ActiveTimerStore.load())
        } catch {
            syncError = error.localizedDescription
        }
    }

    func save(_ log: MobileLog) async throws {
        guard AppConfiguration.cloudKitEnabled else {
            localStore.save(log)
            await refresh()
            return
        }
        let record = record(for: log)
        _ = try await save(record)
        mobileLogs.removeAll { $0.id == log.id }
        mobileLogs.append(log)
        mobileLogs.sort { $0.start < $1.start }
        SharedTimelineCache.save(entries: timelineEntries, activeTimer: ActiveTimerStore.load())
    }

    func save(_ group: TrackingGroup) async throws {
        guard AppConfiguration.cloudKitEnabled else {
            localStore.save(group)
            trackingGroups = localStore.loadGroups()
            return
        }
        let record = CKRecord(recordType: "TrackingGroup", recordID: .init(recordName: group.id.uuidString))
        record["payload"] = try encoder.encode(group) as CKRecordValue
        record["updatedAt"] = Date.now as CKRecordValue
        _ = try await save(record)
        trackingGroups.removeAll { $0.id == group.id }
        trackingGroups.append(group)
        trackingGroups.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func markPublished(_ log: MobileLog, notionPageID: String) async throws {
        var published = log
        published.status = .published
        published.notionPageID = notionPageID
        published.updatedAt = .now
        try await save(published)
    }

    func publish(snapshot: TimelineSnapshot) async throws {
        guard AppConfiguration.cloudKitEnabled else {
            localStore.save(snapshot)
            self.snapshot = snapshot
            return
        }
        let id = CKRecord.ID(recordName: "week-\(snapshot.weekStart)")
        let record = CKRecord(recordType: "TimelineSnapshot", recordID: id)
        record["weekStart"] = snapshot.weekStart as CKRecordValue
        record["updated"] = snapshot.updated as CKRecordValue
        record["entries"] = try encoder.encode(snapshot.entries) as CKRecordValue
        _ = try await save(record)
    }

    func fetchPendingLogsForBridge() async throws -> [MobileLog] {
        guard AppConfiguration.cloudKitEnabled else {
            return localStore.loadLogs().filter { $0.status == .pending }
        }
        return try await fetchMobileLogs(since: Calendar.current.date(byAdding: .day, value: -35, to: .now) ?? .now)
            .filter { $0.status == .pending }
    }

    private func fetchMobileLogs(since: Date) async throws -> [MobileLog] {
        let predicate = NSPredicate(format: "start >= %@", since as NSDate)
        let records = try await query(CKQuery(recordType: "MobileLog", predicate: predicate))
        return records.compactMap(log(from:)).sorted { $0.start < $1.start }
    }

    private func fetchTrackingGroups() async throws -> [TrackingGroup] {
        let records = try await query(CKQuery(recordType: "TrackingGroup", predicate: NSPredicate(value: true)))
        return records.compactMap { record in
            guard let data = record["payload"] as? Data else { return nil }
            return try? decoder.decode(TrackingGroup.self, from: data)
        }
    }

    private func fetchSnapshot(weekKey: String) async throws -> TimelineSnapshot? {
        let id = CKRecord.ID(recordName: "week-\(weekKey)")
        do {
            let record = try await fetch(id)
            guard let storedWeek = record["weekStart"] as? String,
                  let updated = record["updated"] as? Date,
                  let data = record["entries"] as? Data else { return nil }
            return TimelineSnapshot(weekStart: storedWeek, updated: updated,
                                    entries: try decoder.decode([TimelineEntry].self, from: data))
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }

    private func record(for log: MobileLog) -> CKRecord {
        let record = CKRecord(recordType: "MobileLog", recordID: .init(recordName: log.id.uuidString))
        record["id"] = log.id.uuidString as CKRecordValue
        record["name"] = log.name as CKRecordValue
        record["category"] = log.category as CKRecordValue
        record["project"] = log.project as CKRecordValue
        record["start"] = log.start as CKRecordValue
        record["end"] = log.end as CKRecordValue
        record["durationMin"] = log.durationMin as CKRecordValue
        record["source"] = log.source.rawValue as CKRecordValue
        record["status"] = log.status.rawValue as CKRecordValue
        record["notionPageID"] = log.notionPageID as CKRecordValue?
        record["createdAt"] = log.createdAt as CKRecordValue
        record["updatedAt"] = log.updatedAt as CKRecordValue
        return record
    }

    private func log(from record: CKRecord) -> MobileLog? {
        guard let idValue = record["id"] as? String,
              let id = UUID(uuidString: idValue),
              let name = record["name"] as? String,
              let category = record["category"] as? String,
              let project = record["project"] as? String,
              let start = record["start"] as? Date,
              let end = record["end"] as? Date,
              let source = MobileLogSource(rawValue: record["source"] as? String ?? ""),
              let status = MobileLogStatus(rawValue: record["status"] as? String ?? "") else { return nil }
        return MobileLog(id: id, name: name, category: category, project: project,
                         start: start, end: end,
                         durationMin: record["durationMin"] as? Int,
                         source: source, status: status,
                         notionPageID: record["notionPageID"] as? String,
                         createdAt: record["createdAt"] as? Date ?? record.creationDate ?? .now,
                         updatedAt: record["updatedAt"] as? Date ?? record.modificationDate ?? .now)
    }

    private func query(_ query: CKQuery) async throws -> [CKRecord] {
        try await withCheckedThrowingContinuation { continuation in
            var records: [CKRecord] = []
            let operation = CKQueryOperation(query: query)
            operation.recordMatchedBlock = { _, result in
                if case .success(let record) = result { records.append(record) }
            }
            operation.queryResultBlock = { result in
                switch result {
                case .success: continuation.resume(returning: records)
                case .failure(let error): continuation.resume(throwing: error)
                }
            }
            database.add(operation)
        }
    }

    private func fetch(_ id: CKRecord.ID) async throws -> CKRecord {
        try await withCheckedThrowingContinuation { continuation in
            database.fetch(withRecordID: id) { record, error in
                if let error { continuation.resume(throwing: error) }
                else if let record { continuation.resume(returning: record) }
                else { continuation.resume(throwing: CKError(.unknownItem)) }
            }
        }
    }

    private func save(_ record: CKRecord) async throws -> CKRecord {
        try await withCheckedThrowingContinuation { continuation in
            database.save(record) { saved, error in
                if let error { continuation.resume(throwing: error) }
                else if let saved { continuation.resume(returning: saved) }
                else { continuation.resume(throwing: CKError(.internalError)) }
            }
        }
    }
}

final class LocalTimelineStore {
    static let shared = LocalTimelineStore()

    private enum Key {
        static let logs = "timecollection.local.logs"
        static let groups = "timecollection.local.groups"
        static let snapshots = "timecollection.local.snapshots"
        static let shortcutCandidates = "timecollection.local.shortcut-candidates"
        static let didMigrateShortcutRecords = "timecollection.migrated.shortcut-records.v1"
    }

    private let defaults = UserDefaults.standard

    func loadLogs() -> [MobileLog] {
        storedLogs()
    }

    func save(_ log: MobileLog) {
        guard log.source == .shortcut else {
            var logs = storedLogs()
            logs.removeAll { $0.id == log.id }
            logs.append(log)
            encode(logs.sorted { $0.start < $1.start }, key: Key.logs)
            return
        }

        reconcileShortcutLogs(adding: [log], at: log.end)
    }

    func compactShortcutLogs() {
        let needsLegacyCleanup = !defaults.bool(forKey: Key.didMigrateShortcutRecords)
        reconcileShortcutLogs(adding: [], at: .now, discardingLegacyMinimum: needsLegacyCleanup)
        if needsLegacyCleanup { defaults.set(true, forKey: Key.didMigrateShortcutRecords) }
    }

    func normalizeKnownShortcutCategories() {
        let logs = storedLogs().map(ShortcutTrackingOverrides.normalized)
        let candidates = storedShortcutCandidates().map(ShortcutTrackingOverrides.normalized)
        encode(logs.sorted { $0.start < $1.start }, key: Key.logs)
        encode(candidates.sorted { $0.start < $1.start }, key: Key.shortcutCandidates)
    }

    private func reconcileShortcutLogs(
        adding incoming: [MobileLog], at now: Date, discardingLegacyMinimum: Bool = false
    ) {
        let incomingStart = incoming.map(\.start).min()
        let viableCandidates = storedShortcutCandidates().filter { candidate in
            guard let incomingStart else {
                return now.timeIntervalSince(candidate.end) <= ShortcutLogPolicy.stabilityTimeout
            }
            return candidate.start > incomingStart ||
                incomingStart.timeIntervalSince(candidate.end) <= ShortcutLogPolicy.stabilityTimeout
        }

        let persisted = storedLogs()
        let nonShortcutLogs = persisted.filter { $0.source != .shortcut }
        let shortcutLogs = persisted.filter { $0.source == .shortcut }
        let compacted = ShortcutLogPolicy.coalesced(
            shortcutLogs + viableCandidates + incoming,
            discardingLegacyMinimum: discardingLegacyMinimum
        )
        let completed = compacted.filter(ShortcutLogPolicy.isEligible)
        let candidates = compacted.filter {
            !ShortcutLogPolicy.isEligible($0) &&
                now.timeIntervalSince($0.end) <= ShortcutLogPolicy.stabilityTimeout
        }

        encode((nonShortcutLogs + completed).sorted { $0.start < $1.start }, key: Key.logs)
        encode(candidates.sorted { $0.start < $1.start }, key: Key.shortcutCandidates)
    }

    func loadGroups() -> [TrackingGroup] {
        decode([TrackingGroup].self, key: Key.groups)?.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        } ?? []
    }

    func save(_ group: TrackingGroup) {
        var groups = loadGroups()
        groups.removeAll { $0.id == group.id }
        groups.append(group)
        encode(groups, key: Key.groups)
    }

    func loadSnapshot(weekKey: String) -> TimelineSnapshot? {
        decode([String: TimelineSnapshot].self, key: Key.snapshots)?[weekKey]
    }

    func save(_ snapshot: TimelineSnapshot) {
        var snapshots = decode([String: TimelineSnapshot].self, key: Key.snapshots) ?? [:]
        snapshots[snapshot.weekStart] = snapshot
        encode(snapshots, key: Key.snapshots)
    }

    func applyAcknowledgements(_ acknowledgements: [MobileSyncAcknowledgement]) {
        guard !acknowledgements.isEmpty else { return }
        let pageIDs = Dictionary(uniqueKeysWithValues: acknowledgements.compactMap { acknowledgement in
            acknowledgement.notionPageId.isEmpty ? nil : (acknowledgement.id, acknowledgement.notionPageId)
        })
        guard !pageIDs.isEmpty else { return }
        let updated = storedLogs().map { log -> MobileLog in
            guard let pageID = pageIDs[log.id.uuidString] else { return log }
            var published = log
            published.status = .published
            published.notionPageID = pageID
            published.updatedAt = .now
            return published
        }
        encode(updated.sorted { $0.start < $1.start }, key: Key.logs)
    }

    private func decode<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func storedLogs() -> [MobileLog] {
        decode([MobileLog].self, key: Key.logs)?.sorted { $0.start < $1.start } ?? []
    }

    private func storedShortcutCandidates() -> [MobileLog] {
        decode([MobileLog].self, key: Key.shortcutCandidates) ?? []
    }

    private func encode<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}

enum ActiveTimerStore {
    private static let key = "timecollection.active.timer"

    static func load() -> ActiveTimer? {
        guard let data = AppConfiguration.sharedDefaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(ActiveTimer.self, from: data)
    }

    static func save(_ timer: ActiveTimer?) {
        if let timer, let data = try? JSONEncoder().encode(timer) { AppConfiguration.sharedDefaults.set(data, forKey: key) }
        else { AppConfiguration.sharedDefaults.removeObject(forKey: key) }
    }
}
