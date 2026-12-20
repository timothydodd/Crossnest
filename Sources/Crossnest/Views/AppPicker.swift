import AppKit
import SwiftUI

/// "Add App" menu for per-app features: the apps open now, or any app chosen from Applications.
struct AddAppMenu: View {
    /// Bundle IDs already added, left out of the list.
    let added: [String]
    let addRunning: (NSRunningApplication) -> Void
    let addBundle: (URL) -> Void

    var body: some View {
        Menu("Add App") {
            let running = NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
                .filter { app in !added.contains { $0 == app.bundleIdentifier } }
                .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
            if !running.isEmpty {
                Section("Open now") {
                    ForEach(running, id: \.processIdentifier) { app in
                        Button(app.localizedName ?? "App") { addRunning(app) }
                    }
                }
            }
            Divider()
            Button("Choose from Applications…") { chooseApp() }
        }
        .fixedSize()
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        if panel.runModal() == .OK {
            panel.urls.forEach(addBundle)
        }
    }
}

/// An app's icon, or the generic app icon if it isn't installed.
struct AppIcon: View {
    let bundleID: String
    var size: CGFloat = 36

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .frame(width: size, height: size)
    }

    private var image: NSImage {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSWorkspace.shared.icon(for: .application)
    }
}
