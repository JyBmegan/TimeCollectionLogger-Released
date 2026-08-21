import Foundation

enum ICloudDriveBridgeError: LocalizedError {
    case chooseTimeLoggerFolder
    case noFolderAccess
    case invalidFolder

    var errorDescription: String? {
        switch self {
        case .chooseTimeLoggerFolder:
            return "Choose the TimeLogger folder in iCloud Drive first."
        case .noFolderAccess:
            return "Time Collection cannot access the selected iCloud Drive folder."
        case .invalidFolder:
            return "Select the folder named TimeLogger in iCloud Drive."
        }
    }
}

struct ICloudDriveBridgeOutcome: Sendable {
    let syncedAt: Date
    let acknowledgements: [MobileSyncAcknowledgement]
    let snapshot: TimelineSnapshot?
}

enum ICloudDriveBridge {
    private static let bookmarkKey = "timecollection.icloud-drive.bookmark"

    static var isConfigured: Bool {
        UserDefaults.standard.data(forKey: bookmarkKey) != nil
    }

    static func configure(folderURL: URL) throws {
        guard folderURL.lastPathComponent.caseInsensitiveCompare("TimeLogger") == .orderedSame else {
            throw ICloudDriveBridgeError.invalidFolder
        }
        guard folderURL.startAccessingSecurityScopedResource() else {
            throw ICloudDriveBridgeError.noFolderAccess
        }
        defer { folderURL.stopAccessingSecurityScopedResource() }
        try FileManager.default.createDirectory(at: bridgeDirectory(in: folderURL), withIntermediateDirectories: true)
        let bookmark = try folderURL.bookmarkData(options: [],
                                                  includingResourceValuesForKeys: nil,
                                                  relativeTo: nil)
        UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
    }

    static func clearConfiguration() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
    }

    static func sync(week: Date = .now) throws -> ICloudDriveBridgeOutcome? {
        guard isConfigured else { return nil }
        return try withFolderAccess { folder in
            let bridge = bridgeDirectory(in: folder)
            let outbox = bridge.appendingPathComponent("outbox", isDirectory: true)
            let requests = bridge.appendingPathComponent("requests", isDirectory: true)
            let snapshots = bridge.appendingPathComponent("snapshots", isDirectory: true)
            for directory in [outbox, requests, snapshots] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }

            try exportPendingLogs(to: outbox)
            let acknowledgements = loadAcknowledgements(from: bridge.appendingPathComponent("acknowledgements.json"))
            removeAcknowledgedFiles(acknowledgements, from: outbox)

            let weekKey = TimelineMerger.weekKey(for: week)
            let snapshot = loadSnapshot(from: snapshots.appendingPathComponent("\(weekKey).json"))
            if snapshot == nil {
                try requestSnapshot(weekKey: weekKey, in: requests)
            }
            return ICloudDriveBridgeOutcome(syncedAt: .now, acknowledgements: acknowledgements, snapshot: snapshot)
        }
    }

    private static func withFolderAccess<T>(_ body: (URL) throws -> T) throws -> T {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else {
            throw ICloudDriveBridgeError.chooseTimeLoggerFolder
        }
        var stale = false
        let folder = try URL(resolvingBookmarkData: bookmark, options: [],
                             relativeTo: nil, bookmarkDataIsStale: &stale)
        guard folder.startAccessingSecurityScopedResource() else {
            throw ICloudDriveBridgeError.noFolderAccess
        }
        defer { folder.stopAccessingSecurityScopedResource() }
        if stale {
            let refreshed = try folder.bookmarkData(options: [],
                                                     includingResourceValuesForKeys: nil,
                                                     relativeTo: nil)
            UserDefaults.standard.set(refreshed, forKey: bookmarkKey)
        }
        return try body(folder)
    }

    private static func bridgeDirectory(in folder: URL) -> URL {
        folder.appendingPathComponent("MobileSync", isDirectory: true)
    }

    private static func exportPendingLogs(to outbox: URL) throws {
        let logs = LocalTimelineStore.shared.loadLogs().filter { $0.status == .pending && $0.durationMin >= 3 }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for log in logs {
            let destination = outbox.appendingPathComponent("\(log.id.uuidString).json")
            let data = try encoder.encode(OutboxFile(entry: .init(log)))
            try data.write(to: destination, options: .atomic)
        }
    }

    private static func loadAcknowledgements(from url: URL) -> [MobileSyncAcknowledgement] {
        guard let data = try? Data(contentsOf: url),
              let payload = try? JSONDecoder().decode(AcknowledgementFile.self, from: data) else { return [] }
        return payload.acknowledgements
    }

    private static func removeAcknowledgedFiles(_ acknowledgements: [MobileSyncAcknowledgement], from outbox: URL) {
        for acknowledgement in acknowledgements where !acknowledgement.notionPageId.isEmpty {
            let file = outbox.appendingPathComponent("\(acknowledgement.id).json")
            try? FileManager.default.removeItem(at: file)
        }
    }

    private static func requestSnapshot(weekKey: String, in requests: URL) throws {
        let request = requests.appendingPathComponent("\(weekKey)-\(MobileBridgeConfiguration.deviceID).json")
        guard !FileManager.default.fileExists(atPath: request.path) else { return }
        let payload = SnapshotRequest(weekStart: weekKey, requestedAt: MobileSyncDateCodec.string(from: .now))
        try JSONEncoder().encode(payload).write(to: request, options: .atomic)
    }

    private static func loadSnapshot(from url: URL) -> TimelineSnapshot? {
        guard let data = try? Data(contentsOf: url),
              let payload = try? JSONDecoder().decode(SnapshotFile.self, from: data),
              let updated = MobileSyncDateCodec.parse(payload.updated) else { return nil }
        let entries = payload.entries.compactMap { item -> TimelineEntry? in
            guard let start = MobileSyncDateCodec.parse(item.start),
                  let end = MobileSyncDateCodec.parse(item.end) else { return nil }
            return TimelineEntry(sourceID: item.sourceId, category: item.category, project: item.project,
                                 start: start, end: end, name: item.name, durationMin: item.durationMin)
        }
        return TimelineSnapshot(weekStart: payload.weekStart, updated: updated, entries: entries)
    }

    private struct OutboxFile: Encodable {
        let version = 1
        let entry: WireEntry
    }

    private struct WireEntry: Encodable {
        let id: String
        let name: String
        let category: String
        let project: String
        let start: String
        let end: String
        let durationMin: Int
        let source: String

        init(_ log: MobileLog) {
            id = log.id.uuidString
            name = log.name
            category = log.category
            project = log.project
            start = MobileSyncDateCodec.string(from: log.start)
            end = MobileSyncDateCodec.string(from: log.end)
            durationMin = log.durationMin
            source = log.source.rawValue
        }
    }

    private struct AcknowledgementFile: Decodable {
        let acknowledgements: [MobileSyncAcknowledgement]
    }

    private struct SnapshotRequest: Encodable {
        let version = 1
        let weekStart: String
        let requestedAt: String
    }

    private struct SnapshotFile: Decodable {
        let updated: String
        let weekStart: String
        let entries: [Entry]

        struct Entry: Decodable {
            let sourceId: String?
            let category: String
            let project: String
            let start: String
            let end: String
            let name: String
            let durationMin: Int
        }
    }
}
