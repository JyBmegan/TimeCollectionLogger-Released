import Foundation

struct TimelineSlice: Identifiable, Hashable, Sendable {
    var start: Date
    var end: Date
    var entries: [TimelineEntry]

    var id: String { "\(start.timeIntervalSince1970)-\(end.timeIntervalSince1970)" }
}

struct TimelineDisplayBlock: Identifiable, Hashable, Sendable {
    var entry: TimelineEntry
    var visualStart: Date
    var visualEnd: Date
    var lane: Int
    var laneCount: Int

    var id: String { entry.id }
}

struct TimelineSessionGroup: Identifiable, Hashable, Sendable {
    var start: Date
    var end: Date
    var entries: [TimelineEntry]

    var id: String { "\(start.timeIntervalSince1970)-\(end.timeIntervalSince1970)" }
}

enum TimelineLayout {
    /// Split the day at every entry boundary. Within a slice all active entries
    /// can be drawn side by side, matching the desktop timeline behaviour.
    static func timeSlices(for entries: [TimelineEntry]) -> [TimelineSlice] {
        let points = Array(Set(entries.flatMap { [$0.start, $0.end] })).sorted()
        guard points.count > 1 else { return [] }

        return zip(points, points.dropFirst()).compactMap { start, end in
            guard end > start else { return nil }
            let active = entries.filter { $0.start <= start && $0.end >= end }
            guard !active.isEmpty else { return nil }
            return TimelineSlice(start: start, end: end, entries: active)
        }
    }

    /// Short sessions still need enough room for a project name and duration.
    /// Lay out those expanded visual ranges as complete blocks, rather than
    /// letting adjacent minimum-height blocks cover each other.
    static func displayBlocks(
        for entries: [TimelineEntry], minimumVisualDuration: TimeInterval
    ) -> [TimelineDisplayBlock] {
        let candidates = entries.map { entry in
            DisplayCandidate(entry: entry, visualEnd: max(entry.end, entry.start.addingTimeInterval(minimumVisualDuration)))
        }.sorted { $0.entry.start < $1.entry.start }
        guard let first = candidates.first else { return [] }

        var result: [TimelineDisplayBlock] = []
        var cluster: [DisplayCandidate] = [first]
        var clusterEnd = first.visualEnd

        for candidate in candidates.dropFirst() {
            if candidate.entry.start < clusterEnd {
                cluster.append(candidate)
                clusterEnd = max(clusterEnd, candidate.visualEnd)
            } else {
                result.append(contentsOf: layout(cluster))
                cluster = [candidate]
                clusterEnd = candidate.visualEnd
            }
        }
        result.append(contentsOf: layout(cluster))
        return result
    }

    /// Session view folds only inactive gaps. Entries are grouped together only
    /// when their real intervals overlap, so every displayed block can retain
    /// its true duration proportion.
    static func sessionGroups(for entries: [TimelineEntry]) -> [TimelineSessionGroup] {
        let sorted = entries.sorted { $0.start < $1.start }
        guard let first = sorted.first else { return [] }

        var groups: [TimelineSessionGroup] = []
        var current = TimelineSessionGroup(start: first.start, end: first.end, entries: [first])

        for entry in sorted.dropFirst() {
            if entry.start < current.end {
                current.end = max(current.end, entry.end)
                current.entries.append(entry)
            } else {
                groups.append(current)
                current = TimelineSessionGroup(start: entry.start, end: entry.end, entries: [entry])
            }
        }
        groups.append(current)
        return groups
    }

    private struct DisplayCandidate {
        var entry: TimelineEntry
        var visualEnd: Date
    }

    private static func layout(_ cluster: [DisplayCandidate]) -> [TimelineDisplayBlock] {
        var laneEnds: [Date] = []
        var placements: [(candidate: DisplayCandidate, lane: Int)] = []

        for candidate in cluster {
            if let lane = laneEnds.firstIndex(where: { $0 <= candidate.entry.start }) {
                laneEnds[lane] = candidate.visualEnd
                placements.append((candidate, lane))
            } else {
                laneEnds.append(candidate.visualEnd)
                placements.append((candidate, laneEnds.count - 1))
            }
        }

        return placements.map {
            TimelineDisplayBlock(entry: $0.candidate.entry, visualStart: $0.candidate.entry.start,
                                 visualEnd: $0.candidate.visualEnd, lane: $0.lane,
                                 laneCount: laneEnds.count)
        }
    }
}
