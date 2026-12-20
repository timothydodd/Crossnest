import SwiftUI

/// Apps that get their own Ctrl, Alt and Windows keys while they're in front, whatever the keyboards are set to.
struct ModifierExceptionsCard: View {
    @ObservedObject var exceptions: ModifierExceptions

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Per-app modifier keys", systemImage: "gamecontroller")
                        .font(.title2.weight(.semibold))
                    Spacer()
                    AddAppMenu(added: exceptions.apps.map(\.bundleID),
                               addRunning: exceptions.add,
                               addBundle: exceptions.add(bundleAt:))
                }
                Text("Some games want Ctrl and Alt somewhere else. Choose what Ctrl, Alt and Windows act as in an app: while it's in front, Crossnest sets them that way on every keyboard, and puts your usual setting back when you switch to another app. New apps start with standard keys.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Note(symbol: "menubar.rectangle", text: "Works while Crossnest is running; it stays in the menu bar when you close this window. Needs no extra permission and doesn't use Mouse Lock. Windows+L is off while one of these apps is in front.")
                Note(symbol: "keyboard", text: "Keys are named by what they send with standard keys. On a PC keyboard in Mac mode, Alt and Windows are the other way round.")

                ForEach(Array(exceptions.apps.enumerated()), id: \.element.id) { index, app in
                    if index > 0 { Divider() }
                    row(app)
                }
            }
        }
    }

    private func row(_ app: ModifierExceptionApp) -> some View {
        HStack(alignment: .top, spacing: 12) {
            AppIcon(bundleID: app.bundleID, size: 28)
            VStack(alignment: .leading, spacing: 8) {
                Text(app.name).font(.headline)
                HStack(spacing: 16) {
                    keyPicker("Ctrl acts as", app, \.ctrl)
                    keyPicker("Alt acts as", app, \.alt)
                    keyPicker("Windows acts as", app, \.windows)
                }
                if !app.keys.missing.isEmpty {
                    Note(symbol: "exclamationmark.triangle",
                         text: "No key acts as \(app.keys.missing.map(\.label).joined(separator: " or ")) in \(app.name).")
                }
            }
            Spacer()
            if !app.keys.isStandard {
                Button("Standard") { exceptions.setKeys(.standard, for: app.bundleID) }
                    .help("Ctrl, Alt and Windows act as themselves in \(app.name)")
            }
            Button {
                exceptions.remove(app.bundleID)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Remove \(app.name)")
        }
    }

    private func keyPicker(_ title: String, _ app: ModifierExceptionApp,
                           _ key: WritableKeyPath<KeyAssignment, ModifierKey>) -> some View {
        Picker(title, selection: Binding(
            get: { app.keys[keyPath: key] },
            set: { value in
                var keys = app.keys
                keys[keyPath: key] = value
                exceptions.setKeys(keys, for: app.bundleID)
            }
        )) {
            ForEach(ModifierKey.allCases) { Text($0.label).tag($0) }
        }
        .fixedSize()
    }
}
