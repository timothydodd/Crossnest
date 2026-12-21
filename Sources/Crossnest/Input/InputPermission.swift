import ApplicationServices
import Foundation

/// The permission to watch and change keyboard and mouse input, and to reach other apps' windows.
enum InputPermission {
    /// From macOS 27.3 the user can allow only chosen apps, and `AXIsProcessTrusted` is true even then.
    /// Crossnest's features work across the whole Mac, so this asks about every app.
    static var isGranted: Bool {
        if #available(macOS 27.3, *) { return AXIsProcessTrustedWithOptions(options(prompt: false)) }
        return AXIsProcessTrusted()
    }

    /// Shows the macOS prompt if needed. Returns the current state; the grant itself comes later.
    static func request() -> Bool { AXIsProcessTrustedWithOptions(options(prompt: true)) }

    /// What System Settings > Privacy & Security calls the list Crossnest belongs in. macOS 27 renamed
    /// Accessibility, and 27.3 split it, leaving only assistive tools under the old name.
    static var settingsName: String {
        if #available(macOS 27.3, *) { return "System & App Protection Override" }
        if #available(macOS 27.0, *) { return "Device Control and Data Access" }
        return "Accessibility"
    }

    /// How to turn it on once that list is open.
    static var instructions: String {
        if #available(macOS 27.3, *) {
            return "click +, choose Crossnest, then choose Override System Protections. Choose Apps isn't enough, because these features work in every app"
        }
        return "turn on Crossnest"
    }

    /// Opens that list. On 27.3 this link leads to System & App Protection Override, not Accessibility.
    static let settingsURL =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    private static func options(prompt: Bool) -> CFDictionary {
        var options: [String: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt]
        if #available(macOS 27.3, *) {
            options[kAXTrustedCheckOptionTargetBundleIdentifier as String] = kAXTrustedCheckTargetAllApplications
        }
        return options as CFDictionary
    }
}
