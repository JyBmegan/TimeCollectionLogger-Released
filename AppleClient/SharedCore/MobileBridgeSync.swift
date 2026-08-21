import Foundation
import Security

enum MobileBridgeConfiguration {
    private static let endpointKey = "timecollection.mobile-sync.endpoint"
    private static let deviceIDKey = "timecollection.mobile-sync.device-id"
    private static let keychainService = "com.timecollectionlogger.mobile.sync"
    private static let keychainAccount = "pairing-token"

    static var endpoint: String? {
        guard let stored = UserDefaults.standard.string(forKey: endpointKey) else { return nil }
        return normalizedEndpoint(stored)
    }

    static var hasCredentials: Bool {
        endpoint != nil && pairingToken != nil
    }

    static var deviceID: String {
        if let existing = UserDefaults.standard.string(forKey: deviceIDKey), !existing.isEmpty {
            return existing
        }
        let generated = UUID().uuidString
        UserDefaults.standard.set(generated, forKey: deviceIDKey)
        return generated
    }

    static func save(endpoint: String, pairingToken: String) throws {
        guard let normalized = normalizedEndpoint(endpoint) else {
            throw MobileBridgeSyncError.invalidEndpoint
        }
        let token = pairingToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw MobileBridgeSyncError.missingPairingToken }
        UserDefaults.standard.set(normalized, forKey: endpointKey)
        try savePairingToken(token)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: endpointKey)
        SecItemDelete(keychainQuery() as CFDictionary)
    }

    static var pairingToken: String? {
        var query = keychainQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty else { return nil }
        return token
    }

    private static func normalizedEndpoint(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let components = URLComponents(string: value),
              components.scheme == "https",
              components.host != nil else { return nil }
        return value
    }

    private static func savePairingToken(_ token: String) throws {
        let data = Data(token.utf8)
        let query = keychainQuery()
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw MobileBridgeSyncError.keychain(status) }
    }

    private static func keychainQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
    }
}

enum MobileBridgeSyncError: LocalizedError {
    case invalidEndpoint
    case missingPairingToken
    case keychain(OSStatus)
    case server(status: Int)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "Enter the private HTTPS address shown by Tailscale."
        case .missingPairingToken:
            return "Enter the pairing token from your Mac."
        case .keychain:
            return "The pairing token could not be saved in Keychain."
        case .server(let status):
            return "Mac sync returned status \(status). Check Tailscale and the pairing token."
        case .invalidResponse:
            return "Mac sync returned an unreadable response."
        }
    }
}

struct MobileBridgeSyncOutcome: Sendable {
    let syncedAt: Date
    let acknowledgementCount: Int
    let rejectedCount: Int
    let snapshot: TimelineSnapshot?
}

struct MobileSyncAcknowledgement: Decodable {
    let id: String
    let notionPageId: String
}

enum MobileBridgeSyncService {
    static func sync(week: Date = .now) async throws -> MobileBridgeSyncOutcome? {
        guard let endpoint = MobileBridgeConfiguration.endpoint,
              let token = MobileBridgeConfiguration.pairingToken else { return nil }
        guard let url = URL(string: "\(endpoint)/v1/sync") else {
            throw MobileBridgeSyncError.invalidEndpoint
        }

        let pending = LocalTimelineStore.shared.loadLogs().filter {
            $0.status == .pending && $0.durationMin >= 3
        }
        let requestBody = MobileBridgeRequest(
            deviceID: MobileBridgeConfiguration.deviceID,
            requestedWeek: TimelineMerger.weekKey(for: week),
            entries: pending
        )
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 45
        request.httpBody = try JSONEncoder().encode(requestBody)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw MobileBridgeSyncError.invalidResponse
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw MobileBridgeSyncError.server(status: httpResponse.statusCode)
        }
        let payload = try JSONDecoder().decode(MobileBridgeResponse.self, from: data)
        guard payload.version == 1 else { throw MobileBridgeSyncError.invalidResponse }

        LocalTimelineStore.shared.applyAcknowledgements(payload.acknowledgements)
        let snapshot = payload.snapshot?.timelineSnapshot()
        if let snapshot { LocalTimelineStore.shared.save(snapshot) }
        return MobileBridgeSyncOutcome(
            syncedAt: MobileSyncDateCodec.parse(payload.serverTime) ?? .now,
            acknowledgementCount: payload.acknowledgements.count,
            rejectedCount: payload.rejected.count,
            snapshot: snapshot
        )
    }
}

private struct MobileBridgeRequest: Encodable {
    let version = 1
    let deviceID: String
    let requestedWeek: String
    let entries: [Entry]

    init(deviceID: String, requestedWeek: String, entries: [MobileLog]) {
        self.deviceID = deviceID
        self.requestedWeek = requestedWeek
        self.entries = entries.map(Entry.init)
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
}

private struct MobileBridgeResponse: Decodable {
    let version: Int
    let acknowledgements: [MobileSyncAcknowledgement]
    let rejected: [Rejected]
    let snapshot: Snapshot?
    let serverTime: String

    struct Rejected: Decodable {
        let id: String
        let reason: String
    }

    struct Snapshot: Decodable {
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

        func timelineSnapshot() -> TimelineSnapshot? {
            guard let updatedDate = MobileSyncDateCodec.parse(updated) else { return nil }
            let timelineEntries = entries.compactMap { item -> TimelineEntry? in
                guard let startDate = MobileSyncDateCodec.parse(item.start),
                      let endDate = MobileSyncDateCodec.parse(item.end) else { return nil }
                return TimelineEntry(sourceID: item.sourceId, category: item.category, project: item.project,
                                     start: startDate, end: endDate, name: item.name,
                                     durationMin: item.durationMin)
            }
            return TimelineSnapshot(weekStart: weekStart, updated: updatedDate, entries: timelineEntries)
        }
    }
}

enum MobileSyncDateCodec {
    static func string(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    static func parse(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: value)
    }
}
