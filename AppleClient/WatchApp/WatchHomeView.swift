import SwiftUI

struct WatchHomeView: View {
    @EnvironmentObject private var session: WatchSessionManager

    var body: some View {
        VStack(spacing: 10) {
            Text("\(session.todayTotal)m")
                .font(.system(.title2, design: .rounded, weight: .bold))
            Text("today")
                .font(.caption2)
                .foregroundStyle(.secondary)

            if let startedAt = session.timerStartedAt {
                Text(startedAt, style: .timer).font(.headline)
                Button("Stop", role: .destructive) { session.stop() }
            } else {
                Button("Start") { session.start() }
                Button("Add 15m") { session.quickAdd() }
                    .tint(TimelinePalette.color(for: "Offline"))
            }
        }
        .navigationTitle("Time")
    }
}
