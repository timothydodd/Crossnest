import AppKit

/// An app that gets its own Ctrl, Alt and Windows keys while it's in front.
struct ModifierExceptionApp: Codable, Identifiable, Equatable {
    let bundleID: String
    var name: String
    /// What the keys act as while it's in front. Standard by default.
    var keys = KeyAssignment.standard

    var id: String { bundleID }

    init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }

    // Apps saved before keys could be chosen get standard keys.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bundleID = try c.decode(String.self, forKey: .bundleID)
        name = try c.decode(String.self, forKey: .name)
        keys = try c.decodeIfPresent(KeyAssignment.self, forKey: .keys) ?? .standard
    }
}

/// Sets Ctrl, Alt and Windows the way a chosen app wants them while it's in front (standard keys, say,
/// for a game that doesn't work well with the swaps in `ModifierLayout`), and puts the keyboards' own
/// setting back when another app comes forward. The saved setting isn't touched: only the mapping in
/// use on plugged-in keyboards changes.
@MainActor
final class ModifierExceptions: ObservableObject {
    @Published private(set) var apps: [ModifierExceptionApp] {
        didSet {
            if let data = try? JSONEncoder().encode(apps) {
                UserDefaults.standard.set(data, forKey: Self.defaultsKey)
            }
            // Starts or stops this, and keeps Crossnest in the menu bar while there are apps.
            LiveFeatures.shared.set(.modifierExceptions, on: !apps.isEmpty)
            refresh()
        }
    }

    /// True while a chosen app is in front and its own keys are in use.
    @Published private(set) var isSuspended = false
    /// The keys in use for the app in front, or nil when the keyboards' own setting is.
    private var applied: KeyAssignment?

    private var isRunning = false
    private var observers: [NSObjectProtocol] = []
    private static let defaultsKey = "modifierExceptionApps"

    init() {
        let data = UserDefaults.standard.data(forKey: Self.defaultsKey)
        apps = data.flatMap { try? JSONDecoder().decode([ModifierExceptionApp].self, from: $0) } ?? []
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            },
            // Keyboards come back from sleep with the saved setting.
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh(force: true) }
            },
        ]
        // Also puts the swaps back if Crossnest last quit unexpectedly while a chosen app was in front.
        refresh(force: true)
    }

    /// Stops watching and puts the swaps back.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        refresh()
    }

    func add(_ app: NSRunningApplication) {
        guard let bundleID = app.bundleIdentifier else { return }
        add(bundleID: bundleID, name: app.localizedName ?? bundleID)
    }

    func add(bundleAt url: URL) {
        guard let bundleID = Bundle(url: url)?.bundleIdentifier else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        add(bundleID: bundleID, name: name)
    }

    func setKeys(_ keys: KeyAssignment, for bundleID: String) {
        guard let index = apps.firstIndex(where: { $0.bundleID == bundleID }) else { return }
        apps[index].keys = keys
    }

    func remove(_ bundleID: String) {
        apps.removeAll { $0.bundleID == bundleID }
    }

    private func add(bundleID: String, name: String) {
        guard !apps.contains(where: { $0.bundleID == bundleID }) else { return }
        apps.append(ModifierExceptionApp(bundleID: bundleID, name: name))
    }

    private func refresh(force: Bool = false) {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let keys = isRunning ? apps.first { $0.bundleID == front }?.keys : nil
        guard force || keys != applied else { return }
        applied = keys
        isSuspended = keys != nil
        ModifierRemaps.applySaved(overriding: keys)
    }
}
