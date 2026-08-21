import SwiftUI
import WidgetKit

struct TimeCollectionWidgetEntry: WidgetKit.TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct TimeCollectionWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> TimeCollectionWidgetEntry {
        TimeCollectionWidgetEntry(date: .now, snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (TimeCollectionWidgetEntry) -> Void) {
        completion(TimeCollectionWidgetEntry(date: .now, snapshot: SharedTimelineCache.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TimeCollectionWidgetEntry>) -> Void) {
        let entry = TimeCollectionWidgetEntry(date: .now, snapshot: SharedTimelineCache.load())
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(30 * 60))))
    }
}

struct TimeCollectionWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TimeCollectionWidgetEntry

    private var todayEntries: [TimelineEntry] {
        let day = TimelineMerger.timelineDay(for: .now)
        return entry.snapshot?.entries.filter { TimelineMerger.isOnTimelineDay($0, date: day) } ?? []
    }

    var body: some View {
        Link(destination: URL(string: "\(AppConfiguration.urlScheme)://record")!) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: entry.snapshot?.activeTimer == nil ? "clock" : "record.circle")
                    Text(entry.snapshot?.activeTimer == nil ? "Time Collection" : "Tracking")
                    Spacer()
                    Text("\(todayEntries.reduce(0) { $0 + $1.durationMin })m")
                        .font(.caption.monospacedDigit())
                }
                .font(.caption.weight(.semibold))

                if family != .systemSmall {
                    ForEach(todayEntries.prefix(4)) { item in
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 2).fill(TimelinePalette.color(for: item.category)).frame(width: 7, height: 16)
                            Text(item.category).lineLimit(1)
                            Spacer()
                            Text("\(item.durationMin)m").monospacedDigit()
                        }
                        .font(.caption2)
                    }
                } else if let active = entry.snapshot?.activeTimer {
                    Text(active.category).font(.headline).lineLimit(1)
                } else {
                    Text("Tap to record").font(.headline)
                }
                Spacer(minLength: 0)
            }
        }
        .containerBackground(for: .widget) { Color.clear }
    }
}

@main
struct TimeCollectionWidgets: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TimeCollectionWidget", provider: TimeCollectionWidgetProvider()) { entry in
            TimeCollectionWidgetView(entry: entry)
        }
        .configurationDisplayName("Time Collection")
        .description("A private summary and a quick path to record time.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
