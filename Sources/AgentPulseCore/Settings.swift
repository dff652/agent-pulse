import Foundation

public struct AppSettings: Codable, Equatable {
    /// "throughput" | "cost" | "live_tpm" | "output_tps" | "icon_only"
    public var menuBarMode: String
    public var contextWarnThreshold: Int64
    public var contextCriticalThreshold: Int64
    public var cacheCliffDropPct: Double
    public var activeAlertWindowMinutes: Int
    public var mutedAlertIds: [String]

    public static let `default` = AppSettings(
        menuBarMode: "throughput",
        contextWarnThreshold: 150_000,
        contextCriticalThreshold: 250_000,
        cacheCliffDropPct: 35.0,
        activeAlertWindowMinutes: 30,
        mutedAlertIds: []
    )

    public init(
        menuBarMode: String = "throughput",
        contextWarnThreshold: Int64 = 150_000,
        contextCriticalThreshold: Int64 = 250_000,
        cacheCliffDropPct: Double = 35.0,
        activeAlertWindowMinutes: Int = 30,
        mutedAlertIds: [String] = []
    ) {
        self.menuBarMode = menuBarMode
        self.contextWarnThreshold = contextWarnThreshold
        self.contextCriticalThreshold = contextCriticalThreshold
        self.cacheCliffDropPct = cacheCliffDropPct
        self.activeAlertWindowMinutes = activeAlertWindowMinutes
        self.mutedAlertIds = mutedAlertIds
    }

    enum CodingKeys: String, CodingKey {
        case menuBarMode = "menu_bar_mode"
        case contextWarnThreshold = "context_warn_threshold"
        case contextCriticalThreshold = "context_critical_threshold"
        case cacheCliffDropPct = "cache_cliff_drop_pct"
        case activeAlertWindowMinutes = "active_alert_window_minutes"
        case mutedAlertIds = "muted_alert_ids"
    }

    public mutating func sanitize() {
        let validModes: Set<String> = ["throughput", "cost", "live_tpm", "output_tps", "icon_only"]
        if !validModes.contains(menuBarMode) { menuBarMode = "throughput" }
        contextWarnThreshold = max(20_000, min(1_500_000, contextWarnThreshold))
        contextCriticalThreshold = max(contextWarnThreshold + 20_000, min(2_000_000, contextCriticalThreshold))
        cacheCliffDropPct = max(10.0, min(90.0, cacheCliffDropPct))
        activeAlertWindowMinutes = max(5, min(240, activeAlertWindowMinutes))
        if mutedAlertIds.count > 500 {
            mutedAlertIds = Array(mutedAlertIds.suffix(500))
        }
    }
}

public final class SettingsStore {
    public static let defaultPath: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/agent-pulse/settings.json")

    public let fileURL: URL
    private let lock = NSLock()
    private var current: AppSettings

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultPath
        if let data = try? Data(contentsOf: self.fileURL),
           var decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            decoded.sanitize()
            self.current = decoded
        } else {
            self.current = .default
        }
    }

    public func get() -> AppSettings {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    @discardableResult
    public func update(_ transform: (inout AppSettings) -> Void) -> AppSettings {
        lock.lock()
        transform(&current)
        current.sanitize()
        let copy = current
        lock.unlock()
        persist(copy)
        return copy
    }

    private func persist(_ s: AppSettings) {
        let fm = FileManager.default
        try? fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(s) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
