import AppKit
import SwiftUI

@main
struct TimeCollectionMacBridgeApp: App {
    @NSApplicationDelegateAdaptor(BridgeApplicationDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Time Collection Bridge", systemImage: appDelegate.bridge.symbolName) {
            Text(appDelegate.bridge.status)
            Button("Sync now") { Task { await appDelegate.bridge.syncNow() } }
            Button("Quit") { NSApplication.shared.terminate(nil) }
        }
        .menuBarExtraStyle(.window)
        Settings {
            MacBridgeSettingsView(bridge: appDelegate.bridge)
        }
    }
}

@MainActor
final class BridgeApplicationDelegate: NSObject, NSApplicationDelegate {
    let bridge = MacBridgeCoordinator()

    func applicationDidFinishLaunching(_ notification: Notification) {
        bridge.start()
    }
}

private struct MacBridgeSettingsView: View {
    @ObservedObject var bridge: MacBridgeCoordinator

    var body: some View {
        Form {
            Text(bridge.status)
            if let error = bridge.lastError { Text(error).foregroundStyle(.red) }
            Button("Sync now") { Task { await bridge.syncNow() } }
        }
        .padding()
        .frame(width: 420)
    }
}
