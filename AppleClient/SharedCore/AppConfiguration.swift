import Foundation

enum AppConfiguration {
    // Personal Team provisioning profiles cannot use CloudKit or Family Controls.
    // Keep the app installable for personal use; the paid configuration can enable these later.
    static let cloudKitEnabled = false
    static let screenTimeEnabled = false
    static let cloudContainerIdentifier = "iCloud.com.timecollectionlogger.mobile"
    static let appGroupIdentifier = "group.com.timecollectionlogger.mobile"
    static let urlScheme = "timecollection"
    static let bridgeInboxFile = "mobile_inbox.json"
    static let bridgeAcknowledgementFile = "mobile_sync_ack.json"
    static let screenTimeSelectionPrefix = "timecollection.screen-time.selection."

    static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroupIdentifier) ?? .standard
    }

    static var projectDirectory: URL {
        if let configured = ProcessInfo.processInfo.environment["TCL_PROJECT_DIR"], !configured.isEmpty {
            return URL(fileURLWithPath: configured)
        }
        return URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("0_MyFolders/0_Projects/TimeCollectionLogger")
    }
}
