import Foundation
import IOKit
import IOKit.hid

/// The per-keyboard modifier key remapping set in System Settings › Keyboard › Modifier Keys.
/// macOS stores it in the current-host global preferences as
/// `com.apple.keyboard.modifiermapping.<vendor>-<product>-0`, an array of
/// { HIDKeyboardModifierMappingSrc, HIDKeyboardModifierMappingDst } usage codes.
struct ModifierRemap: Identifiable {
    let prefKey: String
    let vendorID: Int
    let productID: Int
    /// The keyboard's name, or nil if it isn't plugged in right now.
    let name: String?
    let pairs: [(from: Int, to: Int)]

    var id: String { prefKey }
    var deviceID: String { "\(vendorID)-\(productID)" }

    var summary: String {
        pairs.map { "\(ModifierRemaps.name(of: $0.from)) → \(ModifierRemaps.name(of: $0.to))" }
            .joined(separator: ", ")
    }

    /// The layout Crossnest offers that this keyboard is using, or nil if Ctrl, Alt or Windows
    /// are remapped some other way.
    var layout: ModifierLayout? {
        let swapped = pairs.filter { ModifierLayout.swappableKeys.contains($0.from) }.map { [$0.from, $0.to] }
        return ModifierLayout.allCases.first { Set($0.pairs.map { [$0.from, $0.to] }) == Set(swapped) }
    }
}

/// Ways to swap Ctrl, Alt and Windows on one keyboard so they sit and act as they do on a PC.
enum ModifierLayout: String, CaseIterable, Identifiable {
    case standard, swapCtrlCommand, swapAltCommand

    var id: String { rawValue }

    var label: String {
        switch self {
        case .standard: "Standard keys"
        case .swapCtrlCommand: "Swap Ctrl and Windows/Command"
        case .swapAltCommand: "Swap Alt/Option and Windows/Command"
        }
    }

    var pairs: [(from: Int, to: Int)] {
        switch self {
        case .standard: []
        case .swapCtrlCommand: Self.swap(Self.leftCtrl, Self.leftCommand) + Self.swap(Self.rightCtrl, Self.rightCommand)
        case .swapAltCommand: Self.swap(Self.leftAlt, Self.leftCommand) + Self.swap(Self.rightAlt, Self.rightCommand)
        }
    }

    /// The keys a layout takes over; other remaps (Caps Lock, fn…) are left alone.
    static let swappableKeys: Set<Int> = [leftCtrl, leftAlt, leftCommand, rightCtrl, rightAlt, rightCommand]

    private static let leftCtrl = 0x7_0000_00E0
    private static let leftAlt = 0x7_0000_00E2
    private static let leftCommand = 0x7_0000_00E3
    private static let rightCtrl = 0x7_0000_00E4
    private static let rightAlt = 0x7_0000_00E6
    private static let rightCommand = 0x7_0000_00E7

    private static func swap(_ a: Int, _ b: Int) -> [(from: Int, to: Int)] {
        [(from: a, to: b), (from: b, to: a)]
    }
}

/// One of the modifiers that Ctrl, Alt and Windows can be set to act as.
enum ModifierKey: String, Codable, CaseIterable, Identifiable {
    case control, option, command

    var id: String { rawValue }

    var label: String {
        switch self {
        case .control: "Ctrl"
        case .option: "Alt/Option"
        case .command: "Windows/Command"
        }
    }

    /// HID usage codes of the left and right keys.
    var left: Int {
        switch self {
        case .control: 0x7_0000_00E0
        case .option: 0x7_0000_00E2
        case .command: 0x7_0000_00E3
        }
    }

    var right: Int {
        switch self {
        case .control: 0x7_0000_00E4
        case .option: 0x7_0000_00E6
        case .command: 0x7_0000_00E7
        }
    }
}

/// What the Ctrl, Alt and Windows keys act as, for one app. Keys are named by what they send with
/// standard keys, so on a PC keyboard in Mac mode "Alt" is the key printed Windows and the other way round.
struct KeyAssignment: Codable, Equatable {
    var ctrl: ModifierKey = .control
    var alt: ModifierKey = .option
    var windows: ModifierKey = .command

    static let standard = KeyAssignment()

    var isStandard: Bool { self == .standard }

    /// Left and right mappings for every key that doesn't act as itself.
    var pairs: [(from: Int, to: Int)] {
        [(ModifierKey.control, ctrl), (.option, alt), (.command, windows)]
            .filter { $0.0 != $0.1 }
            .flatMap { [(from: $0.0.left, to: $0.1.left), (from: $0.0.right, to: $0.1.right)] }
    }

    /// Modifiers no key acts as, so they can't be pressed while the app is in front.
    var missing: [ModifierKey] {
        ModifierKey.allCases.filter { ![ctrl, alt, windows].contains($0) }
    }

    var summary: String {
        guard !isStandard else { return "Standard keys" }
        return [("Ctrl", ModifierKey.control, ctrl), ("Alt", .option, alt), ("Windows", .command, windows)]
            .filter { $0.1 != $0.2 }
            .map { "\($0.0) → \($0.2.label)" }
            .joined(separator: ", ")
    }
}

enum ModifierRemaps {
    private static let prefix = "com.apple.keyboard.modifiermapping."
    private static let srcKey = "HIDKeyboardModifierMappingSrc"
    private static let dstKey = "HIDKeyboardModifierMappingDst"
    private static let backupURL = BackupStore.directory.appending(path: "modifier-mappings.plist")

    static func current() -> [ModifierRemap] {
        let app = kCFPreferencesAnyApplication
        CFPreferencesSynchronize(app, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        let keys = CFPreferencesCopyKeyList(app, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) as? [String] ?? []
        let connected = connectedKeyboards()
        return keys.filter { $0.hasPrefix(prefix) }.sorted().compactMap { key in
            guard let raw = CFPreferencesCopyValue(key as CFString, app, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
                    as? [[String: Any]] else { return nil }
            let pairs = raw.compactMap { entry -> (Int, Int)? in
                guard let from = (entry[srcKey] as? NSNumber)?.intValue,
                      let to = (entry[dstKey] as? NSNumber)?.intValue,
                      from != to else { return nil }
                return (from, to)
            }
            guard !pairs.isEmpty else { return nil }
            let ids = key.dropFirst(prefix.count).split(separator: "-").compactMap { Int($0) }
            let vendor = ids.first ?? 0, product = ids.count > 1 ? ids[1] : 0
            return ModifierRemap(prefKey: key, vendorID: vendor, productID: product,
                                 name: connected["\(vendor)-\(product)"],
                                 pairs: pairs.map { (from: $0.0, to: $0.1) })
        }
    }

    /// Every plugged-in keyboard, remapped or not, followed by remaps saved for keyboards that aren't plugged in.
    static func keyboards() -> [ModifierRemap] {
        let remaps = current()
        let remapped = Set(remaps.map(\.deviceID))
        let standard = connectedKeyboards().filter { !remapped.contains($0.key) }.map { deviceID, name in
            let ids = deviceID.split(separator: "-").compactMap { Int($0) }
            return ModifierRemap(prefKey: "\(prefix)\(deviceID)-0", vendorID: ids[0], productID: ids[1],
                                 name: name, pairs: [])
        }
        return (remaps + standard).sorted {
            ($0.name == nil ? 1 : 0, $0.name ?? "", $0.deviceID) < ($1.name == nil ? 1 : 0, $1.name ?? "", $1.deviceID)
        }
    }

    /// Swaps Ctrl, Alt and Windows on one keyboard, keeping its other remaps (Caps Lock, fn…).
    /// A remap of those keys that Crossnest doesn't recognise is saved to the backup first.
    static func setLayout(_ layout: ModifierLayout, for keyboard: ModifierRemap) throws {
        let existing = read(keyboard.prefKey) as? [[String: Any]] ?? []
        if keyboard.layout == nil { try backUp([keyboard.prefKey: existing]) }
        let mappings = withoutSwaps(existing) + layout.pairs.map { [srcKey: $0.from, dstKey: $0.to] as [String: Any] }
        write(mappings.isEmpty ? nil : mappings, keyboard.prefKey)
        applyLive(vendorID: keyboard.vendorID, productID: keyboard.productID, mappings: mappings)
    }

    /// Puts each plugged-in keyboard's saved remap into use, or, given `keys`, the saved remap with its
    /// Ctrl, Alt and Windows mappings replaced by those. The saved setting isn't changed, so an override
    /// lasts until the next call (or until the keyboard is plugged in again).
    static func applySaved(overriding keys: KeyAssignment? = nil) {
        let override = keys?.pairs.map { [srcKey: $0.from, dstKey: $0.to] as [String: Any] }
        for keyboard in keyboards() where keyboard.name != nil {
            let saved = read(keyboard.prefKey) as? [[String: Any]] ?? []
            let plain = withoutSwaps(saved)
            // Nothing to change on a keyboard with no swaps of its own when the override is standard too.
            if plain.count == saved.count, override?.isEmpty ?? true { continue }
            applyLive(vendorID: keyboard.vendorID, productID: keyboard.productID,
                      mappings: override.map { plain + $0 } ?? saved)
        }
    }

    static var hasBackup: Bool { FileManager.default.fileExists(atPath: backupURL.path) }

    /// Saves every remap to a backup file, removes them, and applies standard keys to plugged-in keyboards.
    static func resetAll() throws {
        let remaps = current()
        guard !remaps.isEmpty else { return }
        var backup: [String: Any] = [:]
        for remap in remaps {
            backup[remap.prefKey] = read(remap.prefKey)
        }
        try backUp(backup)

        for remap in remaps {
            write(nil, remap.prefKey)
            applyLive(vendorID: remap.vendorID, productID: remap.productID, mappings: [])
        }
    }

    /// Puts back the remaps saved by `resetAll()`.
    static func restore() throws {
        let data = try Data(contentsOf: backupURL)
        guard let backup = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return }
        for (key, value) in backup {
            write(value, key)
            let ids = key.dropFirst(prefix.count).split(separator: "-").compactMap { Int($0) }
            if ids.count > 1, let mappings = value as? [[String: Any]] {
                applyLive(vendorID: ids[0], productID: ids[1], mappings: mappings)
            }
        }
        try FileManager.default.removeItem(at: backupURL)
    }

    /// Keyboards plugged in now, keyed by "vendor-product".
    static func connectedKeyboards() -> [String: String] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
        ] as CFDictionary)
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return [:] }
        var result: [String: String] = [:]
        for device in devices {
            let vendor = IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? Int ?? 0
            let product = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int ?? 0
            let name = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Keyboard"
            result["\(vendor)-\(product)"] = name
        }
        return result
    }

    /// Key names as printed on a PC keyboard, with the Mac name alongside.
    static func name(of usage: Int) -> String {
        switch usage {
        case 0x7_0000_00E0: "Ctrl"
        case 0x7_0000_00E1: "Shift"
        case 0x7_0000_00E2: "Alt/Option"
        case 0x7_0000_00E3: "Windows/Command"
        case 0x7_0000_00E4: "Right Ctrl"
        case 0x7_0000_00E5: "Right Shift"
        case 0x7_0000_00E6: "Right Alt/Option"
        case 0x7_0000_00E7: "Right Windows/Command"
        case 0x7_0000_0039: "Caps Lock"
        case 0xFF_0000_0003, 0xFF00_0000_0003: "fn"
        case 0x7_0000_0029: "Esc"
        case 0: "Nothing"
        default: String(format: "key 0x%llX", usage)
        }
    }

    // MARK: - Private

    /// A keyboard's mappings minus those of Ctrl, Alt and Windows.
    private static func withoutSwaps(_ mappings: [[String: Any]]) -> [[String: Any]] {
        mappings.filter { entry in
            guard let src = (entry[srcKey] as? NSNumber)?.intValue else { return false }
            return !ModifierLayout.swappableKeys.contains(src)
        }
    }

    /// Adds remaps to the backup file; a keyboard already in it is replaced by its newer remap.
    private static func backUp(_ entries: [String: Any]) throws {
        var backup: [String: Any] = [:]
        if let data = try? Data(contentsOf: backupURL),
           let saved = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            backup = saved
        }
        backup.merge(entries) { _, new in new }
        try FileManager.default.createDirectory(at: BackupStore.directory, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: backup, format: .xml, options: 0)
        try data.write(to: backupURL, options: .atomic)
    }

    private static func read(_ key: String) -> Any? {
        CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
    }

    private static func write(_ value: Any?, _ key: String) {
        CFPreferencesSetValue(key as CFString, value as CFPropertyList?, kCFPreferencesAnyApplication,
                              kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
    }

    /// Applies a mapping to a plugged-in keyboard straight away, as System Settings does.
    /// Keyboards that aren't plugged in pick up the saved preference next time they connect.
    private static func applyLive(vendorID: Int, productID: Int, mappings: [[String: Any]]) {
        let pairs = mappings.map { entry in
            "{\"\(srcKey)\":\((entry[srcKey] as? NSNumber)?.int64Value ?? 0),\"\(dstKey)\":\((entry[dstKey] as? NSNumber)?.int64Value ?? 0)}"
        }.joined(separator: ",")
        Shell.run("/usr/bin/hidutil", [
            "property",
            "--matching", "{\"VendorID\":\(vendorID),\"ProductID\":\(productID)}",
            "--set", "{\"HIDKeyboardModifierMappingPairs\":[\(pairs)]}",
        ])
    }
}
