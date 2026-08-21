import AppIntents

struct StartAutomaticTimerIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Tracked App Timer"
    static var description = IntentDescription("Starts a private Time Collection timer without opening the app.")
    static var openAppWhenRun = false

    @Parameter(title: "Tracking key") var trackingKey: String
    @Parameter(title: "Category") var category: String
    @Parameter(title: "Project") var project: String

    static var parameterSummary: some ParameterSummary {
        Summary("Start \(\.$project) for \(\.$category), key \(\.$trackingKey)")
    }

    init() {
        trackingKey = ""
        category = ""
        project = ""
    }

    init(trackingKey: String, category: String, project: String) {
        self.trackingKey = trackingKey
        self.category = category
        self.project = project
    }

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            ShortcutTimerStore.start(key: trackingKey, name: project, category: category, project: project)
        }
        return .result()
    }
}

struct StopAutomaticTimerIntent: AppIntent {
    static var title: LocalizedStringResource = "Stop Tracked App Timer"
    static var description = IntentDescription("Stops a private Time Collection timer without opening the app.")
    static var openAppWhenRun = false

    @Parameter(title: "Tracking key") var trackingKey: String

    static var parameterSummary: some ParameterSummary {
        Summary("Stop timer with key \(\.$trackingKey)")
    }

    init() { trackingKey = "" }

    init(trackingKey: String) {
        self.trackingKey = trackingKey
    }

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            ShortcutTimerStore.stop(key: trackingKey)
        }
        return .result()
    }
}
