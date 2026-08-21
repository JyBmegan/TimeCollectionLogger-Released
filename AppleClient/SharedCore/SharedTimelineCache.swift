import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

struct WidgetSnapshot: Codable {
    var updated: Date
    var entries: [TimelineEntry]
    var activeTimer: ActiveTimer?
}

enum SharedTimelineCache {
    private static let cacheKey = "timecollection.widget.snapshot"

    static func save(entries: [TimelineEntry], activeTimer: ActiveTimer?) {
        let snapshot = WidgetSnapshot(updated: .now, entries: entries, activeTimer: activeTimer)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        AppConfiguration.sharedDefaults.set(data, forKey: cacheKey)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    static func load() -> WidgetSnapshot? {
        guard let data = AppConfiguration.sharedDefaults.data(forKey: cacheKey) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }
}
