import Charts
import SwiftUI

struct StatisticsView: View {
    let entries: [TimelineEntry]
    @State private var scope: StatisticsScope = .week

    private var timelineDay: Date { TimelineMerger.timelineDay(for: .now) }

    private var scopedEntries: [TimelineEntry] {
        switch scope {
        case .today:
            return entries.filter { TimelineMerger.isOnTimelineDay($0, date: timelineDay) }
        case .week:
            let start = TimelineMerger.weekStart(for: timelineDay)
            let end = Calendar.current.date(byAdding: .day, value: 7, to: start)!
            return entries.filter { $0.start < end && $0.end >= start }
        }
    }

    private var totalMinutes: Int { scopedEntries.reduce(0) { $0 + $1.durationMin } }

    private var activeDays: Int {
        Set(scopedEntries.map { Calendar.current.startOfDay(for: TimelineMerger.timelineDay(for: $0.start)) }).count
    }

    private var categories: [StatisticCategory] {
        Dictionary(grouping: scopedEntries, by: \.category)
            .map { StatisticCategory(name: $0.key, minutes: $0.value.reduce(0) { $0 + $1.durationMin }) }
            .sorted { $0.minutes > $1.minutes }
    }

    private var projects: [(name: String, category: String, minutes: Int)] {
        Dictionary(grouping: scopedEntries, by: { "\($0.category)\u{001F}\($0.project)" })
            .compactMap { _, items -> (name: String, category: String, minutes: Int)? in
                guard let first = items.first else { return nil }
                return (first.project, first.category, items.reduce(0) { $0 + $1.durationMin })
            }
            .sorted { $0.minutes > $1.minutes }
            .prefix(5)
            .map { $0 }
    }

    private var recentDays: [StatisticDay] {
        let start = Calendar.current.date(byAdding: .day, value: -6, to: timelineDay)!
        return (0..<7).map { offset in
            let day = Calendar.current.date(byAdding: .day, value: offset, to: start)!
            let minutes = entries
                .filter { TimelineMerger.isOnTimelineDay($0, date: day) }
                .reduce(0) { $0 + $1.durationMin }
            return StatisticDay(date: day, minutes: minutes)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center) {
                    Text("Statistics").font(.title2.weight(.bold))
                    Spacer(minLength: 12)
                    Picker("Range", selection: $scope) {
                        ForEach(StatisticsScope.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 180)
                }

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(formatted(totalMinutes))
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(scope.label).foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    StatisticMetric(value: "\(activeDays)", label: scope == .week ? "active days" : "active day")
                    StatisticMetric(value: formatted(activeDays == 0 ? 0 : totalMinutes / activeDays), label: "daily average")
                }

                StatisticTrendCard(days: recentDays)

                if categories.isEmpty {
                    ContentUnavailableView("No records", systemImage: "chart.bar")
                        .frame(maxWidth: .infinity, minHeight: 220)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 14) {
                            StatisticDonutCard(categories: categories).frame(maxWidth: .infinity)
                            StatisticSection(title: "By category", rows: categoryRows).frame(maxWidth: .infinity)
                        }
                        VStack(spacing: 14) {
                            StatisticDonutCard(categories: categories)
                            StatisticSection(title: "By category", rows: categoryRows)
                        }
                    }

                    StatisticSection(title: "Top projects", rows: projects.map {
                        StatisticRowData(name: $0.name, detail: formatted($0.minutes), minutes: $0.minutes,
                                         color: TimelinePalette.color(for: $0.category))
                    })
                }
            }
            .padding(16)
            .frame(maxWidth: 920, alignment: .leading)
        }
    }

    private var categoryRows: [StatisticRowData] {
        categories.map {
            StatisticRowData(name: $0.name, detail: formatted($0.minutes), minutes: $0.minutes,
                             color: TimelinePalette.color(for: $0.name))
        }
    }

    private func formatted(_ minutes: Int) -> String {
        let hours = minutes / 60
        let remainder = minutes % 60
        return hours == 0 ? "\(remainder)m" : "\(hours)h \(remainder)m"
    }
}

private enum StatisticsScope: String, CaseIterable, Identifiable {
    case today
    case week

    var id: String { rawValue }
    var title: String { self == .today ? "Today" : "Week" }
    var label: String { self == .today ? "recorded today" : "recorded this week" }
}

private struct StatisticCategory: Identifiable {
    let name: String
    let minutes: Int
    var id: String { name }
}

private struct StatisticDay: Identifiable {
    let date: Date
    let minutes: Int
    var id: Date { date }
}

private struct StatisticMetric: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct StatisticTrendCard: View {
    let days: [StatisticDay]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Last 7 days").font(.headline)
            Chart(days) { day in
                BarMark(
                    x: .value("Day", day.date, unit: .day),
                    y: .value("Minutes", day.minutes)
                )
                .foregroundStyle(Color.accentColor.gradient)
                .cornerRadius(4)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisGridLine().foregroundStyle(.clear)
                    AxisValueLabel(format: .dateTime.weekday(.narrow))
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisValueLabel { if let minutes = value.as(Int.self) { Text("\(minutes)m") } }
                }
            }
            .frame(height: 170)
        }
        .padding(14)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct StatisticDonutCard: View {
    let categories: [StatisticCategory]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Category split").font(.headline)
            Chart(categories) { category in
                SectorMark(
                    angle: .value("Minutes", category.minutes),
                    innerRadius: .ratio(0.62),
                    angularInset: 2
                )
                .foregroundStyle(TimelinePalette.color(for: category.name))
            }
            .chartLegend(.hidden)
            .frame(height: 190)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(categories.prefix(4)) { category in
                    HStack(spacing: 6) {
                        Circle().fill(TimelinePalette.color(for: category.name)).frame(width: 8, height: 8)
                        Text(category.name).font(.caption).lineLimit(1)
                        Spacer(minLength: 8)
                        Text("\(category.minutes)m").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(14)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct StatisticRowData: Identifiable {
    let name: String
    let detail: String
    let minutes: Int
    let color: Color
    var id: String { name + detail }
}

private struct StatisticSection: View {
    let title: String
    let rows: [StatisticRowData]

    private var maximum: CGFloat { CGFloat(rows.map(\.minutes).max() ?? 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            ForEach(rows) { row in
                HStack(spacing: 10) {
                    Circle().fill(row.color).frame(width: 10, height: 10)
                    Text(row.name).lineLimit(1).frame(width: 104, alignment: .leading)
                    GeometryReader { proxy in
                        Capsule().fill(row.color.opacity(0.22))
                            .overlay(alignment: .leading) {
                                Capsule().fill(row.color)
                                    .frame(width: max(8, proxy.size.width * CGFloat(row.minutes) / maximum))
                            }
                    }
                    .frame(height: 10)
                    Text(row.detail).monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 60, alignment: .trailing)
                }
                .frame(height: 28)
            }
        }
        .padding(14)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 8))
    }
}
