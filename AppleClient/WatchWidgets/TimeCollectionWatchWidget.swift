import SwiftUI
import WidgetKit

struct WatchStatusEntry: WidgetKit.TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct WatchStatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchStatusEntry { WatchStatusEntry(date: .now, snapshot: nil) }
    func getSnapshot(in context: Context, completion: @escaping (WatchStatusEntry) -> Void) {
        completion(WatchStatusEntry(date: .now, snapshot: SharedTimelineCache.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchStatusEntry>) -> Void) {
        completion(Timeline(entries: [WatchStatusEntry(date: .now, snapshot: SharedTimelineCache.load())],
                           policy: .after(.now.addingTimeInterval(30 * 60))))
    }
}

struct WatchStatusWidgetView: View {
    let entry: WatchStatusEntry

    var body: some View {
        if let timer = entry.snapshot?.activeTimer {
            VStack(spacing: 2) {
                Image(systemName: "record.circle")
                Text(timer.startedAt, style: .timer).font(.caption2).monospacedDigit()
            }
        } else {
            let day = TimelineMerger.timelineDay(for: .now)
            let total = entry.snapshot?.entries.filter { TimelineMerger.isOnTimelineDay($0, date: day) }
                .reduce(0) { $0 + $1.durationMin } ?? 0
            VStack(spacing: 2) {
                Image(systemName: "clock")
                Text("\(total)m").font(.headline).monospacedDigit()
            }
        }
    }
}

@main
struct TimeCollectionWatchWidgets: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TimeCollectionWatchStatus", provider: WatchStatusProvider()) { entry in
            WatchStatusWidgetView(entry: entry)
        }
        .configurationDisplayName("Time")
        .description("Today or the active timer.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
