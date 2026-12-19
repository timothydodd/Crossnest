#if DRYDOCK_UPDATES
import AppKit
import CryptoKit

/// Self-updates from Drydock (registry.dodd.rocks). Only compiled into the builds published to Drydock,
/// which pass `-Xswiftc -DDRYDOCK_UPDATES`; local and other builds never contain it.
@MainActor
final class DrydockUpdater {
    static let shared = DrydockUpdater()

    private static let server = "https://registry.dodd.rocks"
    private static let slug = "crossnest"

    private var started = false
    private var busy = false

    /// Checks once, quietly, at launch, and adds "Check for Updates…" to the app menu.
    func start() {
        guard !started else { return }
        started = true
        addMenuItem()
        // SwiftUI can rebuild the main menu; put the item back if it went missing.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { DrydockUpdater.shared.addMenuItem() }
        }
        Task { await check(userInitiated: false) }
    }

    /// "Check for Updates…": reports the result either way.
    func checkNow() {
        Task { await check(userInitiated: true) }
    }

    private let menuItemTag = 0x44_59_44_4B  // 'DYDK'

    /// Inserts "Check for Updates…" under About in the app menu.
    private func addMenuItem() {
        guard let appMenu = NSApp.mainMenu?.items.first?.submenu,
              appMenu.item(withTag: menuItemTag) == nil else { return }
        let item = NSMenuItem(title: "Check for Updates…", action: #selector(MenuTarget.checkForUpdates(_:)),
                              keyEquivalent: "")
        item.target = MenuTarget.shared
        item.tag = menuItemTag
        appMenu.insertItem(item, at: min(1, appMenu.numberOfItems))
    }

    // MARK: - Check

    private struct UpdateCheck: Decodable {
        struct Release: Decodable { let notes: String? }
        struct Asset: Decodable { let name: String; let sha256: String; let url: URL }
        let updateAvailable: Bool
        let latestVersion: String?
        let release: Release?
        let asset: Asset?
    }

    private var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? ProcessInfo.processInfo.processName
    }

    private var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private func check(userInitiated: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let result = try await fetch()
            guard result.updateAvailable, let asset = result.asset, asset.name.hasSuffix(".zip") else {
                if userInitiated {
                    inform("You're up to date.", "\(appName) \(currentVersion) is the latest version.")
                }
                return
            }
            let latest = result.latestVersion ?? "a newer version"
            guard ask(version: latest, notes: result.release?.notes) else { return }
            try await install(asset)
        } catch {
            if userInitiated { inform("Couldn't update \(appName).", error.localizedDescription) }
        }
    }

    private func fetch() async throws -> UpdateCheck {
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x64"
        #endif
        var url = URLComponents(string: "\(Self.server)/api/v1/projects/\(Self.slug)/update")!
        url.queryItems = [.init(name: "version", value: currentVersion),
                          .init(name: "platform", value: "macos"),
                          .init(name: "arch", value: arch)]
        let (data, response) = try await URLSession.shared.data(from: url.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("The update server didn't answer.") }
        return try JSONDecoder().decode(UpdateCheck.self, from: data)
    }

    // MARK: - Install

    private func install(_ asset: UpdateCheck.Asset) async throws {
        let target = Bundle.main.bundleURL
        guard target.pathExtension == "app" else { throw UpdateError("Only an installed .app can update itself.") }
        guard FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            throw UpdateError("No permission to replace \(target.path).")
        }

        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(Self.slug)-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        let (downloaded, response) = try await URLSession.shared.download(from: asset.url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("The download failed.") }
        let zip = work.appendingPathComponent(asset.name)
        try FileManager.default.moveItem(at: downloaded, to: zip)

        let digest = SHA256.hash(data: try Data(contentsOf: zip, options: .mappedIfSafe))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        guard hex == asset.sha256.lowercased() else { throw UpdateError("The download didn't match its checksum.") }

        let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path])
        guard let newApp = try FileManager.default.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }) else { throw UpdateError("The download has no app in it.") }

        // Waits for this process to quit, swaps the bundle (restoring the old one if that fails), relaunches.
        let script = work.appendingPathComponent("update.sh")
        try """
        #!/bin/sh
        PID="$1"; NEW="$2"; DEST="$3"; WORK="$4"
        while kill -0 "$PID" 2>/dev/null; do sleep 0.2; done
        rm -rf "$DEST.updating" "$DEST.old"
        if ditto "$NEW" "$DEST.updating" && mv "$DEST" "$DEST.old"; then
          if mv "$DEST.updating" "$DEST"; then rm -rf "$DEST.old"; else mv "$DEST.old" "$DEST"; fi
        fi
        rm -rf "$DEST.updating"
        xattr -dr com.apple.quarantine "$DEST" 2>/dev/null
        open "$DEST"
        rm -rf "$WORK"
        """.write(to: script, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path, String(ProcessInfo.processInfo.processIdentifier),
                             newApp.path, target.path, work.path]
        try process.run()
        NSApp.terminate(nil)
    }

    private func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError("\(tool) failed.") }
    }

    // MARK: - Prompts

    private func ask(version: String, notes: String?) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "\(appName) \(version) is available."
        var text = "You have \(currentVersion). Install the update and relaunch?"
        if let notes, !notes.isEmpty {
            text += "\n\n" + (notes.count > 1200 ? String(notes.prefix(1200)) + "…" : notes)
        }
        alert.informativeText = text
        alert.addButton(withTitle: "Install and Relaunch")
        alert.addButton(withTitle: "Not Now")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func inform(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }
}

private final class MenuTarget: NSObject {
    static let shared = MenuTarget()
    @MainActor @objc func checkForUpdates(_ sender: Any?) { DrydockUpdater.shared.checkNow() }
}

private struct UpdateError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

#endif
