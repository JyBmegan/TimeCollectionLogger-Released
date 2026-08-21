import XCTest
@testable import TimeCollectioniOS

final class TimelineMergerTests: XCTestCase {
    func testPublishedMobileLogIsHiddenWhenSnapshotContainsItsNotionPage() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let log = MobileLog(name: "Phone: Manual", category: "Offline", project: "Phone",
                            start: start, end: start.addingTimeInterval(900), source: .manual,
                            status: .published, notionPageID: "page-1")
        let snapshot = TimelineSnapshot(weekStart: "2023-11-13", updated: start,
                                        entries: [TimelineEntry(sourceID: "page-1", category: "Offline", project: "Phone",
                                                                start: start, end: start.addingTimeInterval(900),
                                                                name: "Phone: Manual", durationMin: 15)])

        XCTAssertEqual(TimelineMerger.merged(snapshot: snapshot, mobileLogs: [log]).count, 1)
    }

    func testPendingMobileLogStaysVisibleBeforeMacBridgePublishesIt() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let log = MobileLog(name: "Watch: Manual", category: "Offline", project: "Watch",
                            start: start, end: start.addingTimeInterval(900), source: .watch)

        XCTAssertEqual(TimelineMerger.merged(snapshot: nil, mobileLogs: [log]).map(\.name), ["Watch: Manual"])
    }

    func testWeekStartsOnMonday() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(Calendar.current.component(.weekday, from: TimelineMerger.weekStart(for: date)), 2)
    }

    func testEarlyMorningEntriesBelongToPreviousTimelineDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let morning = calendar.date(from: DateComponents(year: 2026, month: 8, day: 20, hour: 1, minute: 15))!
        let previousDay = calendar.date(from: DateComponents(year: 2026, month: 8, day: 19))!
        let entry = TimelineEntry(category: "Entertainment", project: "Xiaohongshu", start: morning,
                                  end: morning.addingTimeInterval(300), name: "Xiaohongshu", durationMin: 5)

        XCTAssertTrue(calendar.isDate(TimelineMerger.timelineDay(for: morning, calendar: calendar), inSameDayAs: previousDay))
        XCTAssertTrue(TimelineMerger.isOnTimelineDay(entry, date: previousDay, calendar: calendar))
    }

    func testShortShortcutLogKeepsItsRealEndTime() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let end = start.addingTimeInterval(12)
        let log = MobileLog(name: "QQ", category: "Entertainment", project: "QQ",
                            start: start, end: end, source: .shortcut)

        XCTAssertEqual(log.end, end)
        XCTAssertEqual(log.durationMin, 0)
    }

    func testOverlappingShortcutFragmentsAreShownOnce() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let first = MobileLog(name: "QQ", category: "Entertainment", project: "QQ",
                              start: start, end: start.addingTimeInterval(180), source: .shortcut)
        let duplicate = MobileLog(name: "QQ", category: "Entertainment", project: "QQ",
                                  start: start.addingTimeInterval(30), end: start.addingTimeInterval(210), source: .shortcut)

        let entries = TimelineMerger.merged(snapshot: nil, mobileLogs: [first, duplicate])
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].start, start)
        XCTAssertEqual(entries[0].end, start.addingTimeInterval(210))
        XCTAssertEqual(entries[0].durationMin, 3)
    }

    func testOverlappingEntriesReceiveSeparateTimelineLanes() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let qq = TimelineEntry(category: "Entertainment", project: "QQ", start: start,
                               end: start.addingTimeInterval(600), name: "QQ", durationMin: 10)
        let wechat = TimelineEntry(category: "Entertainment", project: "Wechat",
                                   start: start.addingTimeInterval(120), end: start.addingTimeInterval(480),
                                   name: "Wechat", durationMin: 6)

        let slices = TimelineLayout.timeSlices(for: [qq, wechat])
        XCTAssertEqual(slices.count, 3)
        XCTAssertEqual(slices[0].entries.map(\.project), ["QQ"])
        XCTAssertEqual(Set(slices[1].entries.map(\.project)), Set(["QQ", "Wechat"]))
        XCTAssertEqual(slices[2].entries.map(\.project), ["QQ"])
    }

    func testDisplayBlocksSplitVisualCollisionsIntoLanes() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let qq = TimelineEntry(category: "Entertainment", project: "QQ", start: start,
                               end: start.addingTimeInterval(300), name: "QQ", durationMin: 5)
        let wechat = TimelineEntry(category: "Entertainment", project: "Wechat",
                                   start: start.addingTimeInterval(1_200), end: start.addingTimeInterval(1_500),
                                   name: "Wechat", durationMin: 5)

        let blocks = TimelineLayout.displayBlocks(for: [qq, wechat], minimumVisualDuration: 1_800)
        XCTAssertEqual(blocks.map(\.laneCount), [2, 2])
        XCTAssertEqual(Set(blocks.map(\.lane)), Set([0, 1]))
    }

    func testSessionGroupsFoldOnlyInactiveGaps() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let first = TimelineEntry(category: "Entertainment", project: "QQ", start: start,
                                  end: start.addingTimeInterval(300), name: "QQ", durationMin: 5)
        let overlapping = TimelineEntry(category: "Entertainment", project: "Wechat",
                                        start: start.addingTimeInterval(120), end: start.addingTimeInterval(420),
                                        name: "Wechat", durationMin: 5)
        let later = TimelineEntry(category: "Entertainment", project: "Bilibili",
                                  start: start.addingTimeInterval(1_200), end: start.addingTimeInterval(1_500),
                                  name: "Bilibili", durationMin: 5)

        let groups = TimelineLayout.sessionGroups(for: [first, overlapping, later])
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].entries.map(\.project), ["QQ", "Wechat"])
        XCTAssertEqual(groups[1].entries.map(\.project), ["Bilibili"])
    }

    func testShortcutPolicyDropsShortAndLegacyMinimumRecords() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let short = MobileLog(name: "QQ", category: "Entertainment", project: "QQ",
                              start: start, end: start.addingTimeInterval(30), source: .shortcut)
        let legacy = MobileLog(name: "QQ", category: "Entertainment", project: "QQ",
                               start: start.addingTimeInterval(300), end: start.addingTimeInterval(420),
                               durationMin: 2, source: .shortcut)
        let manual = MobileLog(name: "Phone: Manual", category: "Offline", project: "Phone",
                               start: start, end: start.addingTimeInterval(30), source: .manual)

        XCTAssertEqual(ShortcutLogPolicy.normalized([short, legacy, manual], discardingLegacyMinimum: true).map(\.source), [.manual])
    }

    func testShortcutPolicyAccumulatesNearbySameProject() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let first = MobileLog(name: "QQ: chat", category: "Entertainment", project: "QQ",
                              start: start, end: start.addingTimeInterval(180), source: .shortcut)
        let second = MobileLog(name: "QQ: group", category: "Entertainment", project: "QQ",
                               start: start.addingTimeInterval(300), end: start.addingTimeInterval(480),
                               source: .shortcut)

        let records = ShortcutLogPolicy.normalized([first, second])
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].start, start)
        XCTAssertEqual(records[0].end, start.addingTimeInterval(480))
        XCTAssertEqual(records[0].durationMin, 6)
    }

    func testShortcutPolicyMatchesDesktopCategoryThresholds() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let entertainment = MobileLog(name: "QQ", category: "Entertainment", project: "QQ",
                                      start: start, end: start.addingTimeInterval(180), source: .shortcut)
        let web = MobileLog(name: "Chrome", category: "Web", project: "Search",
                            start: start.addingTimeInterval(600), end: start.addingTimeInterval(720),
                            source: .shortcut)

        XCTAssertEqual(ShortcutLogPolicy.normalized([entertainment, web]).map(\.project), ["Search"])
    }

    func testShortcutPolicyAccumulatesSecondsBeforeApplyingThreshold() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let first = MobileLog(name: "QQ", category: "Entertainment", project: "QQ",
                              start: start, end: start.addingTimeInterval(150), source: .shortcut)
        let second = MobileLog(name: "QQ", category: "Entertainment", project: "QQ",
                               start: start.addingTimeInterval(270), end: start.addingTimeInterval(420),
                               source: .shortcut)

        let records = ShortcutLogPolicy.normalized([first, second])
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].durationSec, 300)
        XCTAssertEqual(records[0].durationMin, 5)
    }

    func testXiaohongshuShortcutAlwaysUsesEntertainmentCategory() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let log = MobileLog(name: "Xiaohongshu", category: "Web", project: "Xiaohongshu",
                            start: start, end: start.addingTimeInterval(600), source: .shortcut)

        XCTAssertEqual(ShortcutTrackingOverrides.normalized(log).category, "Entertainment")
        XCTAssertEqual(
            ShortcutTrackingOverrides.category(key: "xhs", name: "", project: "", proposed: "Web"),
            "Entertainment"
        )
    }

    func testTimelineCoalescesSameProjectEvenWhenNamesDiffer() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let first = TimelineEntry(category: "Entertainment", project: "QQ", start: start,
                                  end: start.addingTimeInterval(180), name: "QQ: chat", durationMin: 3)
        let second = TimelineEntry(category: "Entertainment", project: "QQ", start: start.addingTimeInterval(300),
                                   end: start.addingTimeInterval(480), name: "QQ: group", durationMin: 3)

        let entries = TimelineMerger.merged(snapshot: TimelineSnapshot(weekStart: "2023-11-13", updated: start,
                                                                        entries: [first, second]), mobileLogs: [])
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].durationMin, 6)
    }
}
