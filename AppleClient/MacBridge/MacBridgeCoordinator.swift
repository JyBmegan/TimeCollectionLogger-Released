import Foundation
import SwiftUI

@MainActor
final class MacBridgeCoordinator: ObservableObject {
    @Published private(set) var status = "Waiting to sync"
    @Published private(set) var lastError: String?

    var symbolName: String { lastError == nil ? "arrow.triangle.2.circlepath.icloud" : "exclamationmark.icloud" }

    private let store = CloudKitStore()
    private var timer: Timer?
    private var isRunning = false

    func start() {
        guard timer == nil else { return }
        Task { await syncNow() }
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { await self?.syncNow() }
        }
    }

    func syncNow() async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        do {
            status = "Reading mobile entries"
            let pending = try await store.fetchPendingLogsForBridge()
            try writeInbox(pending)

            status = "Applying Notion confirmations"
            try await applyAcknowledgements()

            status = "Exporting Notion timeline"
            try runWidgetExporter()
            if let snapshot = try loadWidgetSnapshot() {
                try await store.publish(snapshot: snapshot)
            }

            status = "Synced at \(Date.now.formatted(date: .omitted, time: .shortened))"
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            status = "Sync needs attention"
        }
    }

    private var runtimeDirectory: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".timecollectionlogger")
    }

    private func writeInbox(_ logs: [MobileLog]) throws {
        struct Payload: Encodable {
            let version: Int
            let entries: [Entry]
        }
        struct Entry: Encodable {
            let id: String
            let name: String
            let category: String
            let project: String
            let start: String
            let end: String
            let durationMin: Int
            let source: String
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let payload = Payload(version: 1, entries: logs.map {
            Entry(id: $0.id.uuidString, name: $0.name, category: $0.category, project: $0.project,
                  start: formatter.string(from: $0.start), end: formatter.string(from: $0.end),
                  durationMin: $0.durationMin, source: $0.source.rawValue)
        })
        let data = try JSONEncoder.pretty.encode(payload)
        try FileManager.default.createDirectory(at: runtimeDirectory, withIntermediateDirectories: true)
        try data.write(to: runtimeDirectory.appendingPathComponent(AppConfiguration.bridgeInboxFile), options: .atomic)
    }

    private func applyAcknowledgements() async throws {
        struct Payload: Decodable { let acknowledgements: [Acknowledgement] }
        struct Acknowledgement: Decodable { let id: String; let notionPageId: String }
        let url = runtimeDirectory.appendingPathComponent(AppConfiguration.bridgeAcknowledgementFile)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let payload = try JSONDecoder().decode(Payload.self, from: Data(contentsOf: url))
        let pending = try await store.fetchPendingLogsForBridge()
        let byID = Dictionary(uniqueKeysWithValues: pending.map { ($0.id.uuidString, $0) })
        for acknowledgement in payload.acknowledgements {
            guard let log = byID[acknowledgement.id], !acknowledgement.notionPageId.isEmpty else { continue }
            try await store.markPublished(log, notionPageID: acknowledgement.notionPageId)
        }
    }

    private func runWidgetExporter() throws {
        let python = AppConfiguration.projectDirectory.appendingPathComponent(".venv/bin/python3")
        let executable = FileManager.default.isExecutableFile(atPath: python.path)
            ? python : URL(fileURLWithPath: "/usr/bin/python3")
        let process = Process()
        process.executableURL = executable
        process.arguments = [AppConfiguration.projectDirectory.appendingPathComponent("widget_export.py").path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw BridgeError.exporterFailed(process.terminationStatus)
        }
    }

    private func loadWidgetSnapshot() throws -> TimelineSnapshot? {
        let url = runtimeDirectory.appendingPathComponent("widget_data.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        struct WidgetFile: Decodable {
            struct Entry: Decodable {
                let sourceId: String?
                let category: String
                let project: String
                let start: String
                let end: String
                let name: String
                let durationMin: Int
            }
            let updated: String
            let weekStart: String
            let entries: [Entry]
        }
        let file = try JSONDecoder().decode(WidgetFile.self, from: Data(contentsOf: url))
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fallback = ISO8601DateFormatter()
        func parse(_ value: String) -> Date? { formatter.date(from: value) ?? fallback.date(from: value) }
        guard let updated = parse(file.updated) else { return nil }
        let entries = file.entries.compactMap { item -> TimelineEntry? in
            guard let start = parse(item.start), let end = parse(item.end) else { return nil }
            return TimelineEntry(sourceID: item.sourceId, category: item.category, project: item.project,
                                 start: start, end: end, name: item.name, durationMin: item.durationMin)
        }
        return TimelineSnapshot(weekStart: file.weekStart, updated: updated, entries: entries)
    }
}

private enum BridgeError: LocalizedError {
    case exporterFailed(Int32)
    var errorDescription: String? {
        switch self { case .exporterFailed(let status): return "widget_export.py exited with status \(status)." }
    }
}

private extension JSONEncoder {
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
