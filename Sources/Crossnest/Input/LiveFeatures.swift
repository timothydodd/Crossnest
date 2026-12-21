import AppKit
import ApplicationServices
import ServiceManagement

/// Features that work by watching the keyboard and mouse while Crossnest runs,
/// as opposed to tweaks that change a macOS setting once.
enum LiveFeature: String, CaseIterable {
    case smoothScrolling
    case sideButtons
    case altTab
    case lockShortcut
    case ctrlShortcuts
    case mouseLock
    case modifierExceptions

    /// Whether it watches the keyboard or mouse, which needs permission (see `InputPermission`).
    var usesEventTap: Bool { self != .modifierExceptions }

    var menuTitle: String {
        switch self {
        case .smoothScrolling: "Smooth Scrolling"
        case .sideButtons: "Mouse Back and Forward Buttons"
        case .altTab: "Alt+Tab Window Switcher"
        case .lockShortcut: "Windows+L Locks the Screen"
        case .ctrlShortcuts: "PC Ctrl Shortcuts"
        case .mouseLock: "Mouse Lock"
        case .modifierExceptions: "Per-App Modifier Keys"
        }
    }
}

/// Which modifier the keyboard's Windows key sends. Many PC keyboards send Command (macOS's default),
/// but keyboards with a "Mac mode" swap Alt and Windows so Alt sends Command and Windows sends Option.
/// With Ctrl and Windows swapped (see `ModifierLayout`), Windows sends Control.
enum WindowsKey: String, CaseIterable, Identifiable {
    case command, option, control

    var id: String { rawValue }

    var windowsFlag: CGEventFlags {
        switch self {
        case .command: .maskCommand
        case .option: .maskAlternate
        case .control: .maskControl
        }
    }

    var altFlag: CGEventFlags { self == .option ? .maskCommand : .maskAlternate }

    var label: String {
        switch self {
        case .command: "Windows key sends Command, Alt sends Option"
        case .option: "Windows key sends Option, Alt sends Command (Mac mode)"
        case .control: "Windows key sends Control, Ctrl sends Command (Ctrl and Windows swapped)"
        }
    }
}

@MainActor
final class LiveFeatures: ObservableObject {
    static let shared = LiveFeatures()

    @Published private(set) var enabled: Set<LiveFeature>
    @Published private(set) var hasPermission = InputPermission.isGranted
    @Published private(set) var opensAtLogin = SMAppService.mainApp.status == .enabled
    @Published var windowsKey: WindowsKey {
        didSet {
            UserDefaults.standard.set(windowsKey.rawValue, forKey: "windowsKey")
            applyKeyboardLayout()
        }
    }

    private let tap = EventTap()
    private let scroller = SmoothScroller()
    private let sideButtons = SideButtons()
    private let altTab = AltTabController()
    private let lock = LockShortcut()
    private let ctrlShortcuts = CtrlShortcuts()
    let mouseLock = MouseLock()
    let modifierExceptions = ModifierExceptions()
    private var permissionTimer: Timer?
    private let defaultsKey = "enabledLiveFeatures"

    private init() {
        let saved = UserDefaults.standard.stringArray(forKey: defaultsKey) ?? []
        enabled = Set(saved.compactMap(LiveFeature.init(rawValue:)))
        windowsKey = WindowsKey(rawValue: UserDefaults.standard.string(forKey: "windowsKey") ?? "") ?? .command
        // On exactly when there are apps in its list.
        if modifierExceptions.apps.isEmpty { enabled.remove(.modifierExceptions) } else { enabled.insert(.modifierExceptions) }
        applyKeyboardLayout()
        reconcile()
    }

    var needsPermission: Bool { usesEventTap && !hasPermission }

    private var usesEventTap: Bool { enabled.contains(where: \.usesEventTap) }

    func isOn(_ feature: LiveFeature) -> Bool { enabled.contains(feature) }

    func set(_ feature: LiveFeature, on: Bool) {
        if on { enabled.insert(feature) } else { enabled.remove(feature) }
        UserDefaults.standard.set(enabled.map(\.rawValue).sorted(), forKey: defaultsKey)
        if on && feature.usesEventTap && !hasPermission { requestPermission() }
        reconcile()
    }

    /// Shows the macOS prompt that leads to System Settings.
    func requestPermission() {
        hasPermission = InputPermission.request()
    }

    func openPermissionSettings() {
        NSWorkspace.shared.open(InputPermission.settingsURL)
    }

    func setOpensAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Crossnest: login item change failed: \(error)")
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Starts or stops the event tap to match what's enabled and permitted.
    private func reconcile() {
        if !enabled.contains(.smoothScrolling) { scroller.stop() }
        if !enabled.contains(.sideButtons) { sideButtons.stop() }
        if !enabled.contains(.altTab) { altTab.stop() }
        if !enabled.contains(.mouseLock) { mouseLock.stop() }
        if enabled.contains(.modifierExceptions) { modifierExceptions.start() } else { modifierExceptions.stop() }

        guard usesEventTap else {
            tap.stop()
            stopWaitingForPermission()
            return
        }
        hasPermission = InputPermission.isGranted
        guard hasPermission else {
            waitForPermission()
            return
        }
        stopWaitingForPermission()
        // Mouse Lock has its own tap on its own thread (see MouseClampTap); this one handles keys, scrolling and side buttons.
        if enabled.contains(.mouseLock) { mouseLock.start() }
        var types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .scrollWheel]
        if enabled.contains(.sideButtons) { types += [.otherMouseDown, .otherMouseUp] }
        tap.start(types: types) { [weak self] type, event in
            MainActor.assumeIsolated { self?.handle(type, event) ?? false }
        }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .scrollWheel {
            return enabled.contains(.smoothScrolling) && scroller.handle(event)
        }
        if type == .otherMouseDown || type == .otherMouseUp {
            return enabled.contains(.sideButtons) && sideButtons.handle(type, event)
        }
        // First, so a remapped Ctrl+L becomes Cmd+L and isn't mistaken for Windows+L.
        // Not when the Windows key sends Control: Ctrl already sends Command, and Control+L is Windows+L.
        if enabled.contains(.ctrlShortcuts), windowsKey != .control, ctrlShortcuts.handle(type, event) { return false }
        if enabled.contains(.altTab), altTab.handle(type, event) { return true }
        // Not in an app with its own modifier keys: there the Windows key isn't the one chosen under
        // Your keyboard, and a game's Ctrl+L mustn't lock the screen.
        if enabled.contains(.lockShortcut), !modifierExceptions.isSuspended, lock.handle(type, event) { return true }
        return false
    }

    private func applyKeyboardLayout() {
        altTab.altModifier = windowsKey.altFlag
        lock.windowsModifier = windowsKey.windowsFlag
    }

    /// macOS doesn't announce when permission is granted, so check every second until it is.
    private func waitForPermission() {
        guard permissionTimer == nil else { return }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, InputPermission.isGranted else { return }
                self.reconcile()
            }
        }
    }

    private func stopWaitingForPermission() {
        permissionTimer?.invalidate()
        permissionTimer = nil
    }
}
