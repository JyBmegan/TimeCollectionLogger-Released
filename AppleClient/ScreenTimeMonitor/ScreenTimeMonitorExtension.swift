import DeviceActivity
import FamilyControls
import Foundation

final class ScreenTimeMonitorExtension: DeviceActivityMonitor {
    override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventDidReachThreshold(event, activity: activity)
        let prefix = "timecollection.group."
        guard event.rawValue.hasPrefix(prefix),
              let groupID = UUID(uuidString: String(event.rawValue.dropFirst(prefix.count))),
              let group = ScreenTimeConfigurationStore.group(id: groupID) else { return }
        ScreenTimeConfigurationStore.append(
            ScreenTimeObservation(id: UUID(), groupID: group.id, observedAt: .now, minutes: group.incrementMinutes)
        )
        rearm(group: group)
    }

    private func rearm(group: TrackingGroup) {
        guard let defaults = UserDefaults(suiteName: AppConfiguration.appGroupIdentifier),
              let data = defaults.data(forKey: AppConfiguration.screenTimeSelectionPrefix + group.id.uuidString),
              let selection = try? JSONDecoder().decode(FamilyActivitySelection.self, from: data) else { return }
        let activity = DeviceActivityName("timecollection.monitor.\(group.id.uuidString)")
        let eventName = DeviceActivityEvent.Name("timecollection.group.\(group.id.uuidString)")
        let schedule = DeviceActivitySchedule(
            intervalStart: DateComponents(hour: 0, minute: 0),
            intervalEnd: DateComponents(hour: 23, minute: 59), repeats: true
        )
        let event = DeviceActivityEvent(
            applications: selection.applicationTokens,
            categories: selection.categoryTokens,
            webDomains: selection.webDomainTokens,
            threshold: DateComponents(minute: group.incrementMinutes)
        )
        let center = DeviceActivityCenter()
        center.stopMonitoring([activity])
        try? center.startMonitoring(activity, during: schedule, events: [eventName: event])
    }
}
