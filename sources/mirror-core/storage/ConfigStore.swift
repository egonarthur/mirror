import Foundation

/// Reads and writes `config.json` atomically. Keeps a `.bak` of the previous version so a
/// corrupted write (should never happen with atomic rename) can still be recovered.
public final class ConfigStore: @unchecked Sendable {
    public let url: URL
    private let lock = NSLock()

    public init(directory: URL) {
        url = directory.appendingPathComponent("config.json")
    }

    /// Loads the configuration. `restored` is true when the current file was unreadable and the previous
    /// version (backup) was used instead: that version may be one change behind, so the caller must not
    /// resume destructive operations on its word alone.
    public func load() -> (AppConfig, warning: String?, restored: Bool) {
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return (AppConfig(), nil, false) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: url), let cfg = try? decoder.decode(AppConfig.self, from: data) {
            return (cfg, nil, false)
        }
        // Keep the unreadable file aside for diagnosis; never silently overwrite it (the next save would
        // otherwise copy it over the good backup).
        let aside = url.deletingLastPathComponent().appendingPathComponent("config.unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try? fm.moveItem(at: url, to: aside)
        let backup = url.appendingPathExtension("bak")
        if let data = try? Data(contentsOf: backup), let cfg = try? decoder.decode(AppConfig.self, from: data) {
            try? fm.copyItem(at: backup, to: url)
            return (cfg, "A configuração estava ilegível; a cópia de segurança anterior foi usada e o arquivo danificado foi preservado em \(aside.lastPathComponent). Exclusões no espelho aguardarão sua confirmação até que cada pasta seja conferida.", true)
        }
        return (AppConfig(), "A configuração estava ilegível e foi reiniciada. O arquivo original foi preservado em \(aside.lastPathComponent).", false)
    }

    public func save(_ config: AppConfig) throws {
        lock.lock(); defer { lock.unlock() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(config)
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: url.path) {
            let backup = url.appendingPathExtension("bak")
            try? fm.removeItem(at: backup)
            try? fm.copyItem(at: url, to: backup)
        }
        try data.write(to: url, options: .atomic)
    }
}

/// Simple preferences stored in UserDefaults.
public final class Preferences: @unchecked Sendable {
    public enum Appearance: String, CaseIterable, Sendable { case system, light, dark }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Keys.reconcileInterval: 60,
            Keys.notifications: true,
            Keys.retentionDays: 90,
            Keys.appearance: Appearance.system.rawValue,
            Keys.paused: false,
            Keys.weeklyAudit: true,
        ])
    }

    enum Keys {
        static let reconcileInterval = "reconcileIntervalMinutes"
        static let notifications = "notificationsEnabled"
        static let retentionDays = "activityRetentionDays"
        static let appearance = "appearance"
        static let paused = "paused"
        static let weeklyAudit = "weeklyIntegrityAudit"
        static let lastAudit = "lastIntegrityAudit"
    }

    public static let reconcileChoices = [15, 30, 60, 360, 1440]
    public static let retentionChoices = [7, 30, 90, 180, 365]

    public var reconcileIntervalMinutes: Int {
        get { max(5, defaults.integer(forKey: Keys.reconcileInterval)) }
        set { defaults.set(newValue, forKey: Keys.reconcileInterval) }
    }
    public var notificationsEnabled: Bool {
        get { defaults.bool(forKey: Keys.notifications) }
        set { defaults.set(newValue, forKey: Keys.notifications) }
    }
    public var activityRetentionDays: Int {
        get { max(1, defaults.integer(forKey: Keys.retentionDays)) }
        set { defaults.set(newValue, forKey: Keys.retentionDays) }
    }
    public var appearance: Appearance {
        get { Appearance(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system }
        set { defaults.set(newValue.rawValue, forKey: Keys.appearance) }
    }
    public var paused: Bool {
        get { defaults.bool(forKey: Keys.paused) }
        set { defaults.set(newValue, forKey: Keys.paused) }
    }
    public var weeklyAudit: Bool {
        get { defaults.bool(forKey: Keys.weeklyAudit) }
        set { defaults.set(newValue, forKey: Keys.weeklyAudit) }
    }
    public var lastAudit: Date? {
        get { defaults.object(forKey: Keys.lastAudit) as? Date }
        set { defaults.set(newValue, forKey: Keys.lastAudit) }
    }
}
