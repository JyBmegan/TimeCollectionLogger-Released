import SwiftUI

struct TimelineEntryEditor: View {
    @EnvironmentObject private var store: CloudKitStore
    @Environment(\.dismiss) private var dismiss
    let entry: TimelineEntry
    @State private var project: String
    @State private var category: String
    @State private var start: Date
    @State private var end: Date
    @State private var message: String?

    init(entry: TimelineEntry) {
        self.entry = entry
        _project = State(initialValue: entry.project)
        _category = State(initialValue: entry.category)
        _start = State(initialValue: entry.start)
        _end = State(initialValue: entry.end)
    }

    private var matchingLog: MobileLog? {
        store.mobileLogs.first {
            ($0.notionPageID != nil && $0.notionPageID == entry.sourceID) ||
            ($0.notionPageID == nil && $0.project == entry.project && $0.start == entry.start && $0.end == entry.end)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let log = matchingLog, log.status == .pending {
                    TextField("Project", text: $project)
                    TextField("Category", text: $category)
                    DatePicker("Start", selection: $start)
                    DatePicker("End", selection: $end)
                    if let message { Text(message).foregroundStyle(.red) }
                } else {
                    Section("Synced record") {
                        Text("This entry has already been published by your Mac. Edit it in Notion for now, so the next snapshot stays the single source of truth.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Edit time")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                if let log = matchingLog, log.status == .pending {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { save(log) }
                    }
                }
            }
        }
    }

    private func save(_ log: MobileLog) {
        let cleanProject = project.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCategory = category.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanProject.isEmpty, !cleanCategory.isEmpty, end > start else {
            message = "Project, category, and a valid time range are required."
            return
        }
        var updated = log
        updated.name = cleanProject
        updated.project = cleanProject
        updated.category = cleanCategory
        updated.start = start
        updated.end = end
        updated.durationMin = max(1, Int(ceil(end.timeIntervalSince(start) / 60)))
        updated.updatedAt = .now
        Task {
            try? await store.save(updated)
            dismiss()
        }
    }
}
