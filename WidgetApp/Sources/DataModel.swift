import Foundation

struct TimeEntry: Codable, Identifiable {
    let id: String
    let category: String
    let project: String
    let start: String
    let end: String
    let name: String
    let durationMin: Int

    init(category: String, project: String, start: String, end: String, name: String, durationMin: Int) {
        self.category = category
        self.project = project
        self.start = start
        self.end = end
        self.name = name
        self.durationMin = durationMin
        self.id = "\(name)|\(start)|\(end)"
    }

    enum CodingKeys: String, CodingKey {
        case category, project, start, end, name, durationMin
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        category = try c.decode(String.self, forKey: .category)
        project = try c.decode(String.self, forKey: .project)
        start = try c.decode(String.self, forKey: .start)
        end = try c.decode(String.self, forKey: .end)
        name = try c.decode(String.self, forKey: .name)
        durationMin = try c.decode(Int.self, forKey: .durationMin)
        id = "\(name)|\(start)|\(end)"
    }
}

struct WidgetData: Codable {
    let updated: String
    let weekStart: String
    let entries: [TimeEntry]
}

struct BufferDump: Codable {
    let entries: [TimeEntry]
}

class DataLoader: ObservableObject {
    @Published var data: WidgetData?
    @Published var error: String?
    @Published var weekOffset: Int = 0

    var isAtCurrentWeek: Bool {
        guard let w = data?.weekStart, !w.isEmpty else { return true }
        return w == _currentMonday()
    }

    private let cachePath = NSHomeDirectory() + "/.timecollectionlogger/widget_data.json"
    private let bufferPath = NSHomeDirectory() + "/.timecollectionlogger/buffer_dump.json"
    private var timer: Timer?

    private let pythonPath = NSHomeDirectory() + "/0_MyFolders/0_Projects/TimeCollectionLogger/.venv/bin/python3"
    private let exportScript = NSHomeDirectory() + "/0_MyFolders/0_Projects/TimeCollectionLogger/widget_export.py"

    init() {
        load()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.load()
            // 如果数据已是当前周，自动重置偏移量
            if self.weekOffset != 0 && self.isAtCurrentWeek {
                self.weekOffset = 0
            }
            // 如果在当前周但缓存是旧的，触发导出刷新
            if self.weekOffset == 0 && !self.isAtCurrentWeek {
                self.navigateWeek(0)
            }
        }
    }

    func load() {
        var entries: [TimeEntry] = []
        var updated = ""
        var weekStart = ""

        if let d = _loadWidgetData() {
            entries = d.entries
            updated = d.updated
            weekStart = d.weekStart
        }

        if weekStart.isEmpty {
            weekStart = _currentMonday()
        }

        if weekOffset == 0 && weekStart == _currentMonday(), let b = _loadBuffer() {
            var seen = Set(entries.map { $0.id })
            for entry in b.entries where !seen.contains(entry.id) {
                entries.append(entry)
                seen.insert(entry.id)
            }
        }

        data = WidgetData(updated: updated, weekStart: weekStart, entries: entries)
    }

    func navigateWeek(_ offset: Int) {
        weekOffset = offset
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let targetMonday = self._mondayForOffset(offset)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: self.pythonPath)
            process.arguments = [self.exportScript, "--monday", targetMonday]
            process.standardOutput = FileHandle.nullDevice

            let errPipe = Pipe()
            process.standardError = errPipe

            do {
                try process.run()
                process.waitUntilExit()

                if process.terminationStatus != 0 {
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    let errMsg = String(data: errData, encoding: .utf8) ?? "unknown error"
                    DispatchQueue.main.async {
                        self.error = "数据导出失败: \(errMsg.prefix(200))"
                        self.load()  // fallback to cache
                    }
                    return
                }

                DispatchQueue.main.async {
                    self.load()
                }
            } catch {
                DispatchQueue.main.async {
                    self.error = "无法运行导出脚本: \(error.localizedDescription)"
                    self.load()  // fallback to cache
                }
            }
        }
    }

    private func _currentMonday() -> String {
        var cal = Calendar.current
        cal.firstWeekday = 2  // Monday (regardless of locale)
        let today = Date()
        // Get the Monday of the current week
        let weekday = cal.component(.weekday, from: today)
        let daysFromMonday = (weekday + 5) % 7  // weekday=2(Mon)→0, 3(Tue)→1, ..., 1(Sun)→6
        let monday = cal.date(byAdding: .day, value: -daysFromMonday, to: today)!
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd"
        return fmt.string(from: monday)
    }

    private func _mondayForOffset(_ offset: Int) -> String {
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd"
        guard let baseMonday = fmt.date(from: _currentMonday()) else { return _currentMonday() }
        let target = Calendar.current.date(byAdding: .day, value: offset * 7, to: baseMonday)!
        return fmt.string(from: target)
    }

    private func _loadWidgetData() -> WidgetData? {
        guard FileManager.default.fileExists(atPath: cachePath) else { return nil }
        do {
            let raw = try Data(contentsOf: URL(fileURLWithPath: cachePath))
            return try JSONDecoder().decode(WidgetData.self, from: raw)
        } catch { return nil }
    }

    private func _loadBuffer() -> BufferDump? {
        guard FileManager.default.fileExists(atPath: bufferPath) else { return nil }
        do {
            let raw = try Data(contentsOf: URL(fileURLWithPath: bufferPath))
            return try JSONDecoder().decode(BufferDump.self, from: raw)
        } catch { return nil }
    }
}
