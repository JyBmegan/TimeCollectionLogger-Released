import SwiftUI

enum TimelineLabelMode: String, CaseIterable {
    case project
    case category
    case hidden
}

struct TodayTimelineView: View {
    let entries: [TimelineEntry]
    @AppStorage("hideActivityNames", store: UserDefaults(suiteName: AppConfiguration.appGroupIdentifier))
    private var hideActivityNames = false
    @AppStorage("timelineLabelMode", store: UserDefaults(suiteName: AppConfiguration.appGroupIdentifier))
    private var storedLabelMode = TimelineLabelMode.project.rawValue
    @State private var selectedDay = TimelineMerger.timelineDay(for: .now)
    @State private var displayMode = TimelineDisplayMode.twoDays
    @State private var selectedEntry: TimelineEntry?

    private var currentTimelineDay: Date {
        TimelineMerger.timelineDay(for: .now)
    }

    private var selectedEntries: [TimelineEntry] {
        entries.filter { TimelineMerger.isOnTimelineDay($0, date: selectedDay) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button {
                    displayMode = displayMode == .twoDays ? .day : .twoDays
                } label: {
                    Image(systemName: displayMode == .twoDays ? "rectangle" : "rectangle.split.2x1")
                }
                .accessibilityLabel(displayMode == .twoDays ? "Show one day" : "Show two days")
            }
            .frame(height: 32)

            Group {
                switch displayMode {
                case .twoDays:
                    TwoDayTimelineView(endDate: selectedDay, entries: entries, labelMode: labelMode,
                                       onPreviousRange: previousRange, onNextRange: nextRange,
                                       canMoveForward: selectedDay < currentTimelineDay,
                                       onSelect: { selectedEntry = $0 })
                case .day:
                    DayTimelineColumn(date: selectedDay, entries: selectedEntries, labelMode: labelMode,
                                      onPreviousDay: previousDay, onNextDay: nextDay,
                                      canMoveForward: selectedDay < currentTimelineDay,
                                      onSelect: { selectedEntry = $0 })
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 12)
        .sheet(item: $selectedEntry) { entry in TimelineEntryEditor(entry: entry) }
    }

    private var labelMode: TimelineLabelMode {
        hideActivityNames ? .hidden : (TimelineLabelMode(rawValue: storedLabelMode) ?? .project)
    }

    private var previousDay: () -> Void {
        { selectedDay = Calendar.current.date(byAdding: .day, value: -1, to: selectedDay)! }
    }

    private var nextDay: () -> Void {
        { selectedDay = min(Calendar.current.date(byAdding: .day, value: 1, to: selectedDay)!, currentTimelineDay) }
    }

    private var previousRange: () -> Void {
        { selectedDay = Calendar.current.date(byAdding: .day, value: -2, to: selectedDay)! }
    }

    private var nextRange: () -> Void {
        { selectedDay = min(Calendar.current.date(byAdding: .day, value: 2, to: selectedDay)!, currentTimelineDay) }
    }
}

struct WeekTimelineView: View {
    let entries: [TimelineEntry]
    @AppStorage("hideActivityNames", store: UserDefaults(suiteName: AppConfiguration.appGroupIdentifier))
    private var hideActivityNames = false
    @AppStorage("timelineLabelMode", store: UserDefaults(suiteName: AppConfiguration.appGroupIdentifier))
    private var storedLabelMode = TimelineLabelMode.project.rawValue
    @State private var week = TimelineMerger.weekStart(for: TimelineMerger.timelineDay(for: .now))
    @State private var selectedEntry: TimelineEntry?

    private var currentWeek: Date {
        TimelineMerger.weekStart(for: TimelineMerger.timelineDay(for: .now))
    }

    private var weekTitle: String {
        let end = Calendar.current.date(byAdding: .day, value: 6, to: week)!
        if Calendar.current.isDate(week, equalTo: end, toGranularity: .month) {
            return "\(week.formatted(.dateTime.month(.abbreviated).day())) - \(end.formatted(.dateTime.day()))"
        }
        return "\(week.formatted(.dateTime.month(.abbreviated).day())) - \(end.formatted(.dateTime.month(.abbreviated).day()))"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(weekTitle)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                Spacer(minLength: 0)
                Button { week = Calendar.current.date(byAdding: .day, value: -7, to: week)! } label: { Image(systemName: "chevron.left") }
                Button { week = currentWeek } label: { Image(systemName: "calendar") }
                Button { week = min(Calendar.current.date(byAdding: .day, value: 7, to: week)!, currentWeek) } label: { Image(systemName: "chevron.right") }
                    .disabled(week >= currentWeek)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .frame(height: 34)

            GeometryReader { proxy in
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(0..<7, id: \.self) { offset in
                            let day = Calendar.current.date(byAdding: .day, value: offset, to: week)!
                            DayTimelineColumn(date: day, entries: entries.filter { TimelineMerger.isOnTimelineDay($0, date: day) },
                                              labelMode: labelMode,
                                              hourHeight: TimelineClockLayout.weekHourHeight,
                                              onSelect: { selectedEntry = $0 })
                                .frame(width: 150)
                        }
                    }
                    // A horizontal ScrollView centers its content vertically unless
                    // it receives a cross-axis height. Keep the weekday headers at
                    // the top of the available iPad canvas.
                    .frame(minHeight: proxy.size.height, alignment: .top)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                }
            }
        }
        .sheet(item: $selectedEntry) { entry in TimelineEntryEditor(entry: entry) }
    }

    private var labelMode: TimelineLabelMode {
        hideActivityNames ? .hidden : (TimelineLabelMode(rawValue: storedLabelMode) ?? .project)
    }
}

private enum TimelineDisplayMode {
    case twoDays
    case day
}

private struct DayTimelineHeader: View {
    let date: Date
    var onPreviousDay: (() -> Void)? = nil
    var onNextDay: (() -> Void)? = nil
    var canMoveForward = false

    var body: some View {
        Group {
            if let onPreviousDay, let onNextDay {
                HStack(spacing: 4) {
                    Button(action: onPreviousDay) {
                        Image(systemName: "chevron.left")
                    }
                    .buttonStyle(.plain)
                    .frame(width: 32, height: 32)
                    .accessibilityLabel("Previous day")

                    Text(date, format: .dateTime.weekday(.abbreviated).month().day())
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)

                    Button(action: onNextDay) {
                        Image(systemName: "chevron.right")
                    }
                    .buttonStyle(.plain)
                    .frame(width: 32, height: 32)
                    .disabled(!canMoveForward)
                    .accessibilityLabel("Next day")
                }
                .padding(.vertical, 2)
            } else {
                Text(date, format: .dateTime.weekday(.abbreviated).month().day())
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
        }
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
    }
}

private enum TimelineClockLayout {
    static let startHour = 8
    static let endHour = 28
    static let singleDayHourHeight: CGFloat = 30
    static let expandedHourHeight: CGFloat = 72
    static let weekHourHeight: CGFloat = 42
    static let timeLabelWidth: CGFloat = 28
    static let headerToGridSpacing: CGFloat = 12
    static let rangeHeaderHeight: CGFloat = 36
    static let dayHeaderHeight: CGFloat = 36
    static let hourLabelTopInset: CGFloat = 5

    static func offset(for date: Date, hourHeight: CGFloat) -> CGFloat {
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        let displayedHour = hour < startHour ? hour + 24 : hour
        return CGFloat(displayedHour - startHour) * hourHeight + CGFloat(minute) / 60 * hourHeight
    }

    static func timelineHeight(for entries: [TimelineEntry], hourHeight: CGFloat) -> CGFloat {
        let baseline = CGFloat(endHour - startHour) * hourHeight
        let latest = entries.map { offset(for: $0.end, hourHeight: hourHeight) + 2 }.max() ?? 0
        return max(baseline, latest)
    }
}

private enum TimelineGridStyle {
    static let hourFill = Color(red: 0.43, green: 0.68, blue: 0.68).opacity(0.065)
    static let hourLine = Color(red: 0.33, green: 0.56, blue: 0.58).opacity(0.20)
}

struct DayTimelineColumn: View {
    let date: Date
    let entries: [TimelineEntry]
    let labelMode: TimelineLabelMode
    var onPreviousDay: (() -> Void)? = nil
    var onNextDay: (() -> Void)? = nil
    var canMoveForward = false
    var hourHeight: CGFloat = TimelineClockLayout.singleDayHourHeight
    var onSelect: ((TimelineEntry) -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            DayTimelineHeader(date: date, onPreviousDay: onPreviousDay, onNextDay: onNextDay,
                              canMoveForward: canMoveForward)
            ScrollView {
                let timelineHeight = TimelineClockLayout.timelineHeight(for: entries, hourHeight: hourHeight)
                HStack(alignment: .top, spacing: 4) {
                    TimelineHourAxis(hourHeight: hourHeight)
                    DayTimelineCanvas(entries: entries, labelMode: labelMode, hourHeight: hourHeight,
                                      onSelect: onSelect)
                        .frame(maxWidth: .infinity, minHeight: timelineHeight)
                }
                .frame(height: timelineHeight)
                .padding(.top, TimelineClockLayout.headerToGridSpacing)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct TwoDayTimelineView: View {
    let endDate: Date
    let entries: [TimelineEntry]
    let labelMode: TimelineLabelMode
    let onPreviousRange: () -> Void
    let onNextRange: () -> Void
    let canMoveForward: Bool
    let onSelect: (TimelineEntry) -> Void

    private var startDate: Date {
        Calendar.current.date(byAdding: .day, value: -1, to: endDate)!
    }

    private var firstEntries: [TimelineEntry] {
        entries.filter { TimelineMerger.isOnTimelineDay($0, date: startDate) }
    }

    private var secondEntries: [TimelineEntry] {
        entries.filter { TimelineMerger.isOnTimelineDay($0, date: endDate) }
    }

    private var timelineHeight: CGFloat {
        max(
            TimelineClockLayout.timelineHeight(for: firstEntries, hourHeight: TimelineClockLayout.expandedHourHeight),
            TimelineClockLayout.timelineHeight(for: secondEntries, hourHeight: TimelineClockLayout.expandedHourHeight)
        )
    }

    var body: some View {
        GeometryReader { proxy in
            let columnWidth = max((proxy.size.width - TimelineClockLayout.timeLabelWidth - 8) / 2, 60)
            VStack(spacing: 0) {
                TwoDayTimelineHeader(startDate: startDate, endDate: endDate,
                                     onPreviousRange: onPreviousRange, onNextRange: onNextRange,
                                     canMoveForward: canMoveForward)
                    .frame(height: TimelineClockLayout.rangeHeaderHeight)

                HStack(spacing: 4) {
                    Color.clear.frame(width: TimelineClockLayout.timeLabelWidth)
                    DayColumnLabel(date: startDate).frame(width: columnWidth)
                    DayColumnLabel(date: endDate).frame(width: columnWidth)
                }
                .frame(height: TimelineClockLayout.dayHeaderHeight)

                ScrollView {
                    HStack(alignment: .top, spacing: 4) {
                        TimelineHourAxis(hourHeight: TimelineClockLayout.expandedHourHeight)
                        DayTimelineCanvas(entries: firstEntries, labelMode: labelMode,
                                          hourHeight: TimelineClockLayout.expandedHourHeight, onSelect: onSelect)
                            .frame(width: columnWidth, height: timelineHeight)
                        DayTimelineCanvas(entries: secondEntries, labelMode: labelMode,
                                          hourHeight: TimelineClockLayout.expandedHourHeight, onSelect: onSelect)
                            .frame(width: columnWidth, height: timelineHeight)
                    }
                    .padding(.top, TimelineClockLayout.headerToGridSpacing)
                }
                .frame(height: max(0, proxy.size.height - TimelineClockLayout.rangeHeaderHeight
                                  - TimelineClockLayout.dayHeaderHeight), alignment: .top)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct TwoDayTimelineHeader: View {
    let startDate: Date
    let endDate: Date
    let onPreviousRange: () -> Void
    let onNextRange: () -> Void
    let canMoveForward: Bool

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onPreviousRange) { Image(systemName: "chevron.left") }
                .buttonStyle(.plain)
                .frame(width: 32, height: 32)
                .accessibilityLabel("Previous two days")

            Spacer(minLength: 0)

            Text("\(startDate.formatted(.dateTime.day()))-\(endDate.formatted(.dateTime.month(.abbreviated).day()))")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()

            Spacer(minLength: 0)

            Button(action: onNextRange) { Image(systemName: "chevron.right") }
                .buttonStyle(.plain)
                .frame(width: 32, height: 32)
                .disabled(!canMoveForward)
                .accessibilityLabel("Next two days")
        }
        .frame(height: 32)
    }
}

private struct DayColumnLabel: View {
    let date: Date

    var body: some View {
        Text(date, format: .dateTime.day())
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
    }
}

private struct TimelineHourAxis: View {
    let hourHeight: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            ForEach(TimelineClockLayout.startHour..<TimelineClockLayout.endHour, id: \.self) { hour in
                Text(String(format: "%02d", hour % 24))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.top, TimelineClockLayout.hourLabelTopInset)
                    .frame(width: TimelineClockLayout.timeLabelWidth, height: hourHeight, alignment: .topTrailing)
            }
        }
    }
}

private struct DayTimelineCanvas: View {
    let entries: [TimelineEntry]
    let labelMode: TimelineLabelMode
    let hourHeight: CGFloat
    var onSelect: ((TimelineEntry) -> Void)? = nil

    private var minimumVisualDuration: TimeInterval {
        TimeInterval(3600 / hourHeight)
    }

    private var blocks: [TimelineDisplayBlock] {
        TimelineLayout.displayBlocks(for: entries, minimumVisualDuration: minimumVisualDuration)
    }

    var body: some View {
        GeometryReader { proxy in
            let timelineWidth = max(proxy.size.width, 3)
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(TimelineClockLayout.startHour..<TimelineClockLayout.endHour, id: \.self) { hour in
                        Rectangle()
                            .fill(TimelineGridStyle.hourFill.opacity(hour.isMultiple(of: 2) ? 1 : 0))
                            .overlay(alignment: .top) { Rectangle().fill(TimelineGridStyle.hourLine).frame(height: 1) }
                            .frame(height: hourHeight)
                    }
                }

                ForEach(blocks) { block in
                    let laneWidth = max(timelineWidth / CGFloat(block.laneCount), 2)
                    TimelineBlock(entry: block.entry,
                                  visualHeight: max(1, TimelineClockLayout.offset(for: block.visualEnd, hourHeight: hourHeight)
                                                       - TimelineClockLayout.offset(for: block.visualStart, hourHeight: hourHeight) - 1),
                                  labelMode: labelMode,
                                  onSelect: onSelect)
                        .frame(width: max(laneWidth - 2, 1), alignment: .leading)
                        .offset(x: CGFloat(block.lane) * laneWidth,
                                y: TimelineClockLayout.offset(for: block.visualStart, hourHeight: hourHeight))
                }
            }
        }
    }
}

private struct SessionTimelineColumn: View {
    let date: Date
    let entries: [TimelineEntry]
    let showNames: Bool
    let onPreviousDay: () -> Void
    let onNextDay: () -> Void
    let canMoveForward: Bool

    private var groups: [TimelineSessionGroup] {
        TimelineLayout.sessionGroups(for: entries)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                DayTimelineHeader(date: date, onPreviousDay: onPreviousDay, onNextDay: onNextDay,
                                  canMoveForward: canMoveForward)

                if groups.isEmpty {
                    ContentUnavailableView("No records", systemImage: "clock")
                        .frame(maxWidth: .infinity, minHeight: 280)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                            SessionGroupRow(group: group, showNames: showNames)
                            if index < groups.count - 1 {
                                SessionGapRow(end: group.end, nextStart: groups[index + 1].start)
                            }
                        }
                    }
                    .padding(.top, 12)
                }
            }
        }
    }
}

private struct SessionGroupRow: View {
    let group: TimelineSessionGroup
    let showNames: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(group.start, format: .dateTime.hour().minute())
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)

            HStack(alignment: .top, spacing: 4) {
                ForEach(group.entries) { entry in
                    SessionBlock(entry: entry, showNames: showNames)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

private struct SessionGapRow: View {
    let end: Date
    let nextStart: Date

    private var minutes: Int {
        max(0, Int(nextStart.timeIntervalSince(end) / 60))
    }

    var body: some View {
        HStack(spacing: 8) {
            Color.clear.frame(width: 42, height: 24)
            HStack(spacing: 5) {
                Rectangle().fill(.quaternary).frame(height: 1)
                Text("\(end.formatted(date: .omitted, time: .shortened)) - \(nextStart.formatted(date: .omitted, time: .shortened))  \(minutes)m")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Rectangle().fill(.quaternary).frame(height: 1)
            }
        }
    }
}

private struct SessionBlock: View {
    let entry: TimelineEntry
    let showNames: Bool

    private var height: CGFloat {
        CGFloat(max(1, entry.durationMin)) * 4
    }

    private var showsProject: Bool {
        showNames && height >= 18
    }

    private var showsDuration: Bool {
        height >= 12
    }

    var body: some View {
        HStack(spacing: 4) {
            if showsProject {
                Text(entry.project)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
            if showsDuration {
                Text("\(entry.durationMin)m")
                    .monospacedDigit()
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .frame(height: height, alignment: .center)
        .background(TimelinePalette.blockColor(for: entry.category), in: RoundedRectangle(cornerRadius: 4))
        .overlay {
            RoundedRectangle(cornerRadius: 4)
                .stroke(.white.opacity(0.14), lineWidth: 1)
        }
        .accessibilityLabel("\(entry.category), \(entry.project), \(entry.durationMin) minutes")
    }
}

private struct TimelineBlock: View {
    let entry: TimelineEntry
    let visualHeight: CGFloat
    let labelMode: TimelineLabelMode
    var onSelect: ((TimelineEntry) -> Void)? = nil

    private var durationText: String {
        let seconds = max(0, entry.end.timeIntervalSince(entry.start))
        if seconds < 60 { return "\(max(1, Int(seconds.rounded())))s" }
        return "\(entry.durationMin)m"
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4)
                .fill(TimelinePalette.blockColor(for: entry.category))
                .overlay {
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(.white.opacity(0.14), lineWidth: 1)
                }

            if labelMode != .hidden && visualHeight >= 18 {
                VStack(alignment: .leading, spacing: 1) {
                    Text(labelMode == .category ? entry.category : entry.project).lineLimit(1)
                    Text(durationText).font(.caption2.monospacedDigit())
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .padding(4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(height: visualHeight, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture { onSelect?(entry) }
        .accessibilityLabel("\(entry.category), \(entry.project), \(entry.durationMin) minutes")
    }
}
