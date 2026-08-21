import SwiftUI

struct TrackingGroupView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ContentUnavailableView("Automatic tracking unavailable", systemImage: "hand.raised",
                                   description: Text("This free personal build cannot use Apple’s Screen Time entitlement."))
            .navigationTitle("Tracking groups")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
    }
}
