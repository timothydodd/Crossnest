import SwiftUI

/// Swaps Ctrl, Alt and Windows per keyboard, the same setting as System Settings › Keyboard › Modifier Keys,
/// and offers to reset every keyboard to standard keys.
struct ModifierRemapCard: View {
    @EnvironmentObject private var engine: TweakEngine
    @State private var keyboards = ModifierRemaps.keyboards()
    @State private var hasBackup = ModifierRemaps.hasBackup
    @State private var confirmReset = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Label("Modifier keys", systemImage: "arrow.left.arrow.right")
                    .font(.title2.weight(.semibold))
                Text("Swap keys on a keyboard so they sit and act as they do on a PC. This is the same setting as System Settings › Keyboard › Modifier Keys: it works in every app, even when Crossnest isn't running.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Note(symbol: "pc", text: "Swap Ctrl and Windows/Command: Ctrl acts as Command everywhere, so every Ctrl shortcut matches Windows. The Windows key becomes Control.")
                Note(symbol: "pc", text: "Swap Alt/Option and Windows/Command: for a Mac keyboard, puts Alt next to the space bar and Windows next to Ctrl, the PC order.")

                if keyboards.isEmpty {
                    Note(symbol: "keyboard", text: "No keyboard found.")
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(keyboards.enumerated()), id: \.element.id) { index, keyboard in
                            KeyboardRow(keyboard: keyboard) { layout in
                                run { try ModifierRemaps.setLayout(layout, for: keyboard) }
                            }
                            if index < keyboards.count - 1 {
                                Divider().padding(.vertical, 12)
                            }
                        }
                    }
                }

                if keyboards.contains(where: { $0.layout == .swapCtrlCommand }) {
                    Note(symbol: "exclamationmark.circle", text: "With Ctrl and Windows swapped, choose \"Windows key sends Control\" under Your keyboard (or press Detect). In Terminal, Ctrl+C then copies; press the Windows key and C to stop a command.")
                }

                HStack(spacing: 10) {
                    if keyboards.contains(where: { !$0.pairs.isEmpty }) {
                        Button("Reset All to Standard Keys…") { confirmReset = true }
                    }
                    if hasBackup {
                        Button("Restore Previous Remapping") { run(ModifierRemaps.restore) }
                    }
                }
            }
        }
        .onAppear(perform: refresh)
        .confirmationDialog("Reset modifier keys on every keyboard to standard?", isPresented: $confirmReset) {
            Button("Reset") { run(ModifierRemaps.resetAll) }
        } message: {
            Text("Crossnest saves the current remapping first, so you can restore it from here. Plugged-in keyboards change straight away; if one doesn't, unplug it and plug it back in.")
        }
    }

    private func run(_ action: () throws -> Void) {
        do {
            try action()
        } catch {
            engine.errorMessage = "Couldn't change the modifier keys: \(error.localizedDescription)"
        }
        refresh()
    }

    private func refresh() {
        keyboards = ModifierRemaps.keyboards()
        hasBackup = ModifierRemaps.hasBackup
    }
}

/// One keyboard with its layout picker. A remap Crossnest doesn't offer shows as "Custom".
private struct KeyboardRow: View {
    let keyboard: ModifierRemap
    let onSelect: (ModifierLayout) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(keyboard.name ?? "Keyboard \(keyboard.deviceID) (not plugged in)")
                    .font(.headline)
                Text(keyboard.pairs.isEmpty ? "Standard modifier keys" : keyboard.summary)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Picker("Layout", selection: Binding(
                get: { keyboard.layout },
                set: { if let layout = $0 { onSelect(layout) } }
            )) {
                if keyboard.layout == nil {
                    Text("Custom").tag(ModifierLayout?.none)
                }
                ForEach(ModifierLayout.allCases) { layout in
                    Text(layout.label).tag(ModifierLayout?.some(layout))
                }
            }
            .labelsHidden()
            .fixedSize()
        }
    }
}
