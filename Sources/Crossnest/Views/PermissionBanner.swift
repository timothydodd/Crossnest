import SwiftUI

/// Shown while a live feature is on but Crossnest hasn't been given permission yet.
struct PermissionBanner: View {
    @EnvironmentObject private var live: LiveFeatures

    var body: some View {
        Banner(symbol: "hand.raised.circle.fill",
               title: "Crossnest needs your permission",
               message: "Keyboard shortcuts, smooth scrolling and Mouse Lock need to see your keyboard and mouse. In System Settings › Privacy & Security, open \(InputPermission.settingsName), \(InputPermission.instructions). The features start as soon as you do.") {
            Button("Open System Settings") {
                // Prompting first tells macOS about this build, so it's easy to find in the list.
                live.requestPermission()
                live.openPermissionSettings()
            }
                .buttonStyle(.borderedProminent)
        }
    }
}
