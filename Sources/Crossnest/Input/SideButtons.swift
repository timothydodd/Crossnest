import AppKit
import CoreGraphics

/// Makes a mouse's side buttons go back and forward in Safari and Finder, which ignore them, by pressing
/// Cmd+[ or Cmd+] instead. Other browsers handle the buttons themselves, so they're left alone.
@MainActor
final class SideButtons {
    /// Physical positions on a US (ANSI) layout.
    private static let leftBracket: CGKeyCode = 33
    private static let rightBracket: CGKeyCode = 30

    /// Buttons whose press was swallowed, so their release is too.
    private var held: Set<Int64> = []

    /// The key that goes with Command for a mouse button, or nil for buttons that aren't back or forward.
    static func key(forButton button: Int64) -> CGKeyCode? {
        switch button {
        case 3: leftBracket
        case 4: rightBracket
        default: nil
        }
    }

    static func isSupported(_ bundleID: String) -> Bool {
        ["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.apple.finder"].contains(bundleID)
            || bundleID.hasPrefix("com.apple.Safari.WebApp.")  // sites added to the Dock
    }

    func stop() { held = [] }

    func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        guard let key = Self.key(forButton: button) else { return false }
        if type == .otherMouseUp { return held.remove(button) != nil }

        // The shortcut goes to the app in front, so leave the click alone if the pointer is over another one.
        guard type == .otherMouseDown,
              let front = NSWorkspace.shared.frontmostApplication,
              let bundleID = front.bundleIdentifier, Self.isSupported(bundleID),
              Self.windowOwner(at: event.location) == front.processIdentifier else { return false }
        held.insert(button)
        DispatchQueue.main.async { Self.press(key) }
        return true
    }

    /// The app whose window is under the point.
    private static func windowOwner(at point: CGPoint) -> pid_t? {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        for window in info where (window[kCGWindowLayer as String] as? Int) == 0 {
            if let dict = window[kCGWindowBounds as String] as? NSDictionary,
               let bounds = CGRect(dictionaryRepresentation: dict), bounds.contains(point) {
                return window[kCGWindowOwnerPID as String] as? pid_t
            }
        }
        return nil
    }

    private static func press(_ key: CGKeyCode) {
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: keyDown)
            event?.flags = .maskCommand
            event?.setIntegerValueField(.eventSourceUserData, value: EventTap.syntheticMarker)
            event?.post(tap: .cghidEventTap)
        }
    }
}
