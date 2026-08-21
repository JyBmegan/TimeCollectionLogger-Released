import SwiftUI

struct RecorderView: View {
    @EnvironmentObject private var store: CloudKitStore
    @State private var timerProject = ""
    @State private var timerCategory = ""
    @State private var pastProject = ""
    @State private var pastCategory = ""
    @State private var start = Date.now.addingTimeInterval(-30 * 60)
    @State private var end = Date.now
    @State private var activeTimer = ActiveTimerStore.load()
    @State private var saveError: String?
    @FocusState private var focusedField: Field?

    private enum Field: Hashable { case timerProject, timerCategory, pastProject, pastCategory }

    var body: some View {
        NavigationStack {
            Form {
                Section("Current timer") {
                    if let activeTimer {
                        TimelineView(startedAt: activeTimer.startedAt)
                        Text("\(activeTimer.category) / \(activeTimer.project)").foregroundStyle(.secondary)
                        Button("Stop and save", role: .destructive) { stopTimer(activeTimer) }
                    } else {
                        TextField("Project", text: $timerProject).focused($focusedField, equals: .timerProject)
                        TextField("Category", text: $timerCategory).focused($focusedField, equals: .timerCategory)
                        Button { startTimer() } label: { Label("Start timer", systemImage: "play.fill") }
                    }
                }

                Section("Add past time") {
                    TextField("Project", text: $pastProject).focused($focusedField, equals: .pastProject)
                    TextField("Category", text: $pastCategory).focused($focusedField, equals: .pastCategory)
                    DatePicker("Start", selection: $start)
                    DatePicker("End", selection: $end)
                    Button { savePastEntry() } label: { Label("Save past time", systemImage: "checkmark") }
                }

                if let saveError { Text(saveError).foregroundStyle(.red) }
            }
            .navigationTitle("Record")
            .scrollDismissesKeyboard(.interactively)
            .onTapGesture { focusedField = nil }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }
                }
            }
            .onAppear { loadTimerDefaults() }
        }
    }

    private func loadTimerDefaults() {
        guard let timer = activeTimer else { return }
        timerProject = timer.project
        timerCategory = timer.category
    }

    private func startTimer() {
        guard let values = validated(project: timerProject, category: timerCategory) else { return }
        let timer = ActiveTimer(name: values.project, category: values.category,
                                project: values.project, startedAt: .now, source: .manual)
        activeTimer = timer
        ActiveTimerStore.save(timer)
        SharedTimelineCache.save(entries: store.timelineEntries, activeTimer: timer)
        focusedField = nil
    }

    private func stopTimer(_ timer: ActiveTimer) {
        let log = MobileLog(name: timer.project, category: timer.category, project: timer.project,
                            start: timer.startedAt, end: .now, source: timer.source)
        save(log) {
            activeTimer = nil
            ActiveTimerStore.save(nil)
        }
    }

    private func savePastEntry() {
        guard let values = validated(project: pastProject, category: pastCategory) else { return }
        guard end > start else {
            saveError = "End time must be after start time."
            return
        }
        let log = MobileLog(name: values.project, category: values.category, project: values.project,
                            start: start, end: end, source: .manual)
        save(log) {
            pastProject = ""
            pastCategory = ""
            end = .now
            start = .now.addingTimeInterval(-30 * 60)
            focusedField = nil
        }
    }

    private func validated(project: String, category: String) -> (project: String, category: String)? {
        let cleanProject = project.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCategory = category.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanProject.isEmpty, !cleanCategory.isEmpty else {
            saveError = "Project and category are required."
            return nil
        }
        saveError = nil
        return (cleanProject, cleanCategory)
    }

    private func save(_ log: MobileLog, onSuccess: @escaping () -> Void) {
        Task {
            do {
                try await store.save(log)
                onSuccess()
            } catch {
                saveError = error.localizedDescription
            }
        }
    }
}

private struct TimelineView: View {
    let startedAt: Date
    @State private var now = Date.now
    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        Text(startedAt, style: .timer)
            .font(.system(.title2, design: .rounded, weight: .semibold))
            .onReceive(timer) { now = $0 }
            .accessibilityLabel("Timer running for \(Int(now.timeIntervalSince(startedAt) / 60)) minutes")
    }
}
