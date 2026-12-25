import Foundation

public struct AppSettings: Codable, Equatable {
    /// "throughput" | "cost" | "live_tpm" | "output_tps" | "icon_only"
    public var menuBarMode: String
    public var contextWarnThreshold: Int64
    public var contextCriticalThreshold: Int64
    public var cacheCliffDropPct: Double
    public var activeAlertWindowMinutes: Int
    public var mutedAlertIds: [String]
    public var notificationsEnabled: Bool
    public var notifyBridgeEvents: Bool
    public var notifyTokenAlerts: Bool
    public var notifySoundEnabled: Bool
    public var notifyCooldownMinutes: Int
    public var excludeVerifyProbeSessions: Bool
    public var showVerifyTab: Bool
    public var enableBridgeModule: Bool
    public var verifyDefaultSamples: Int
    public var verifyTimeoutSec: Int
    public var verifyDefaultTokenizer: Bool
    public var verifyDefaultImageMode: Bool
    /// "system" | "zh-Hans" | "en"
    public var language: String
    /// "system" | "light" | "dark"
    public var themeMode: String
    /// "native" | "minimal"
    public var uiStyle: String
    public var updateAutoCheck: Bool
    /// 1 | 6 | 24
    public var updateCheckIntervalHours: Int
    /// "stable" | "prerelease"
    public var updateChannel: String
    public var updateAutoDownload: Bool
    public var updateShowButton: Bool
    /// "before" | "after" | "never"
    public var updateNotesTiming: String
    public var updateDownloadMirror: String
    /// Optional offline budget caps (USD, 0 = disabled)
    public var dailyBudgetUsd: Double
    public var monthlyBudgetUsd: Double
    /// Stay silently in the menu bar on launch (skip opening main window & loading WebKit until opened)
    public var launchSilentlyInMenuBar: Bool

    public static let `default` = AppSettings(
        menuBarMode: "throughput",
        contextWarnThreshold: 150_000,
        contextCriticalThreshold: 250_000,
        cacheCliffDropPct: 35.0,
        activeAlertWindowMinutes: 30,
        mutedAlertIds: [],
        notificationsEnabled: true,
        notifyBridgeEvents: true,
        notifyTokenAlerts: true,
        notifySoundEnabled: true,
        notifyCooldownMinutes: 15,
        excludeVerifyProbeSessions: true,
        showVerifyTab: true,
        enableBridgeModule: true,
        verifyDefaultSamples: 3,
        verifyTimeoutSec: 120,
        verifyDefaultTokenizer: false,
        verifyDefaultImageMode: false,
        language: "system",
        themeMode: "system",
        uiStyle: "native",
        updateAutoCheck: true,
        updateCheckIntervalHours: 6,
        updateChannel: "stable",
        updateAutoDownload: false,
        updateShowButton: true,
        updateNotesTiming: "after",
        updateDownloadMirror: "",
        dailyBudgetUsd: 0,
        monthlyBudgetUsd: 0,
        launchSilentlyInMenuBar: true
    )

    public init(
        menuBarMode: String = "throughput",
        contextWarnThreshold: Int64 = 150_000,
        contextCriticalThreshold: Int64 = 250_000,
        cacheCliffDropPct: Double = 35.0,
        activeAlertWindowMinutes: Int = 30,
        mutedAlertIds: [String] = [],
        notificationsEnabled: Bool = true,
        notifyBridgeEvents: Bool = true,
        notifyTokenAlerts: Bool = true,
        notifySoundEnabled: Bool = true,
        notifyCooldownMinutes: Int = 15,
        excludeVerifyProbeSessions: Bool = true,
        showVerifyTab: Bool = true,
        enableBridgeModule: Bool = true,
        verifyDefaultSamples: Int = 3,
        verifyTimeoutSec: Int = 120,
        verifyDefaultTokenizer: Bool = false,
        verifyDefaultImageMode: Bool = false,
        language: String = "system",
        themeMode: String = "system",
        uiStyle: String = "native",
        updateAutoCheck: Bool = true,
        updateCheckIntervalHours: Int = 6,
        updateChannel: String = "stable",
        updateAutoDownload: Bool = false,
        updateShowButton: Bool = true,
        updateNotesTiming: String = "after",
        updateDownloadMirror: String = "",
        dailyBudgetUsd: Double = 0,
        monthlyBudgetUsd: Double = 0,
        launchSilentlyInMenuBar: Bool = true
    ) {
        self.menuBarMode = menuBarMode
        self.contextWarnThreshold = contextWarnThreshold
        self.contextCriticalThreshold = contextCriticalThreshold
        self.cacheCliffDropPct = cacheCliffDropPct
        self.activeAlertWindowMinutes = activeAlertWindowMinutes
        self.mutedAlertIds = mutedAlertIds
        self.notificationsEnabled = notificationsEnabled
        self.notifyBridgeEvents = notifyBridgeEvents
        self.notifyTokenAlerts = notifyTokenAlerts
        self.notifySoundEnabled = notifySoundEnabled
        self.notifyCooldownMinutes = notifyCooldownMinutes
        self.excludeVerifyProbeSessions = excludeVerifyProbeSessions
        self.showVerifyTab = showVerifyTab
        self.enableBridgeModule = enableBridgeModule
        self.verifyDefaultSamples = verifyDefaultSamples
        self.verifyTimeoutSec = verifyTimeoutSec
        self.verifyDefaultTokenizer = verifyDefaultTokenizer
        self.verifyDefaultImageMode = verifyDefaultImageMode
        self.language = language
        self.themeMode = themeMode
        self.uiStyle = uiStyle
        self.updateAutoCheck = updateAutoCheck
        self.updateCheckIntervalHours = updateCheckIntervalHours
        self.updateChannel = updateChannel
        self.updateAutoDownload = updateAutoDownload
        self.updateShowButton = updateShowButton
        self.updateNotesTiming = updateNotesTiming
        self.updateDownloadMirror = updateDownloadMirror
        self.dailyBudgetUsd = dailyBudgetUsd
        self.monthlyBudgetUsd = monthlyBudgetUsd
        self.launchSilentlyInMenuBar = launchSilentlyInMenuBar
    }

    enum CodingKeys: String, CodingKey {
        case menuBarMode = "menu_bar_mode"
        case contextWarnThreshold = "context_warn_threshold"
        case contextCriticalThreshold = "context_critical_threshold"
        case cacheCliffDropPct = "cache_cliff_drop_pct"
        case activeAlertWindowMinutes = "active_alert_window_minutes"
        case mutedAlertIds = "muted_alert_ids"
        case notificationsEnabled = "notifications_enabled"
        case notifyBridgeEvents = "notify_bridge_events"
        case notifyTokenAlerts = "notify_token_alerts"
        case notifySoundEnabled = "notify_sound_enabled"
        case notifyCooldownMinutes = "notify_cooldown_minutes"
        case excludeVerifyProbeSessions = "exclude_verify_probe_sessions"
        case showVerifyTab = "show_verify_tab"
        case enableBridgeModule = "enable_bridge_module"
        case verifyDefaultSamples = "verify_default_samples"
        case verifyTimeoutSec = "verify_timeout_sec"
        case verifyDefaultTokenizer = "verify_default_tokenizer"
        case verifyDefaultImageMode = "verify_default_image_mode"
        case language = "language"
        case themeMode = "theme_mode"
        case uiStyle = "ui_style"
        case updateAutoCheck = "update_auto_check"
        case updateCheckIntervalHours = "update_check_interval_hours"
        case updateChannel = "update_channel"
        case updateAutoDownload = "update_auto_download"
        case updateShowButton = "update_show_button"
        case updateNotesTiming = "update_notes_timing"
        case updateDownloadMirror = "update_download_mirror"
        case dailyBudgetUsd = "daily_budget_usd"
        case monthlyBudgetUsd = "monthly_budget_usd"
        case launchSilentlyInMenuBar = "launch_silently_in_menu_bar"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let def = AppSettings.default
        self.menuBarMode = (try? c.decodeIfPresent(String.self, forKey: .menuBarMode)) ?? def.menuBarMode
        self.contextWarnThreshold = (try? c.decodeIfPresent(Int64.self, forKey: .contextWarnThreshold)) ?? def.contextWarnThreshold
        self.contextCriticalThreshold = (try? c.decodeIfPresent(Int64.self, forKey: .contextCriticalThreshold)) ?? def.contextCriticalThreshold
        self.cacheCliffDropPct = (try? c.decodeIfPresent(Double.self, forKey: .cacheCliffDropPct)) ?? def.cacheCliffDropPct
        self.activeAlertWindowMinutes = (try? c.decodeIfPresent(Int.self, forKey: .activeAlertWindowMinutes)) ?? def.activeAlertWindowMinutes
        self.mutedAlertIds = (try? c.decodeIfPresent([String].self, forKey: .mutedAlertIds)) ?? def.mutedAlertIds
        self.notificationsEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled)) ?? def.notificationsEnabled
        self.notifyBridgeEvents = (try? c.decodeIfPresent(Bool.self, forKey: .notifyBridgeEvents)) ?? def.notifyBridgeEvents
        self.notifyTokenAlerts = (try? c.decodeIfPresent(Bool.self, forKey: .notifyTokenAlerts)) ?? def.notifyTokenAlerts
        self.notifySoundEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .notifySoundEnabled)) ?? def.notifySoundEnabled
        self.notifyCooldownMinutes = (try? c.decodeIfPresent(Int.self, forKey: .notifyCooldownMinutes)) ?? def.notifyCooldownMinutes
        self.excludeVerifyProbeSessions = (try? c.decodeIfPresent(Bool.self, forKey: .excludeVerifyProbeSessions)) ?? def.excludeVerifyProbeSessions
        self.showVerifyTab = (try? c.decodeIfPresent(Bool.self, forKey: .showVerifyTab)) ?? def.showVerifyTab
        self.enableBridgeModule = (try? c.decodeIfPresent(Bool.self, forKey: .enableBridgeModule)) ?? def.enableBridgeModule
        self.verifyDefaultSamples = (try? c.decodeIfPresent(Int.self, forKey: .verifyDefaultSamples)) ?? def.verifyDefaultSamples
        self.verifyTimeoutSec = (try? c.decodeIfPresent(Int.self, forKey: .verifyTimeoutSec)) ?? def.verifyTimeoutSec
        self.verifyDefaultTokenizer = (try? c.decodeIfPresent(Bool.self, forKey: .verifyDefaultTokenizer)) ?? def.verifyDefaultTokenizer
        self.verifyDefaultImageMode = (try? c.decodeIfPresent(Bool.self, forKey: .verifyDefaultImageMode)) ?? def.verifyDefaultImageMode
        self.language = (try? c.decodeIfPresent(String.self, forKey: .language)) ?? def.language
        self.themeMode = (try? c.decodeIfPresent(String.self, forKey: .themeMode)) ?? def.themeMode
        self.uiStyle = (try? c.decodeIfPresent(String.self, forKey: .uiStyle)) ?? def.uiStyle
        self.updateAutoCheck = (try? c.decodeIfPresent(Bool.self, forKey: .updateAutoCheck)) ?? def.updateAutoCheck
        self.updateCheckIntervalHours = (try? c.decodeIfPresent(Int.self, forKey: .updateCheckIntervalHours)) ?? def.updateCheckIntervalHours
        self.updateChannel = (try? c.decodeIfPresent(String.self, forKey: .updateChannel)) ?? def.updateChannel
        self.updateAutoDownload = (try? c.decodeIfPresent(Bool.self, forKey: .updateAutoDownload)) ?? def.updateAutoDownload
        self.updateShowButton = (try? c.decodeIfPresent(Bool.self, forKey: .updateShowButton)) ?? def.updateShowButton
        self.updateNotesTiming = (try? c.decodeIfPresent(String.self, forKey: .updateNotesTiming)) ?? def.updateNotesTiming
        self.updateDownloadMirror = (try? c.decodeIfPresent(String.self, forKey: .updateDownloadMirror)) ?? def.updateDownloadMirror
        self.dailyBudgetUsd = (try? c.decodeIfPresent(Double.self, forKey: .dailyBudgetUsd)) ?? def.dailyBudgetUsd
        self.monthlyBudgetUsd = (try? c.decodeIfPresent(Double.self, forKey: .monthlyBudgetUsd)) ?? def.monthlyBudgetUsd
        self.launchSilentlyInMenuBar = (try? c.decodeIfPresent(Bool.self, forKey: .launchSilentlyInMenuBar)) ?? def.launchSilentlyInMenuBar
    }

    public mutating func sanitize() {
        let validModes: Set<String> = ["throughput", "cost", "live_tpm", "output_tps", "icon_only"]
        if !validModes.contains(menuBarMode) { menuBarMode = "throughput" }
        contextWarnThreshold = max(20_000, min(1_500_000, contextWarnThreshold))
        contextCriticalThreshold = max(contextWarnThreshold + 20_000, min(2_000_000, contextCriticalThreshold))
        cacheCliffDropPct = max(10.0, min(90.0, cacheCliffDropPct))
        activeAlertWindowMinutes = max(5, min(240, activeAlertWindowMinutes))
        notifyCooldownMinutes = max(1, min(120, notifyCooldownMinutes))
        verifyDefaultSamples = max(1, min(3, verifyDefaultSamples))
        verifyTimeoutSec = max(30, min(300, verifyTimeoutSec))
        if mutedAlertIds.count > 500 {
            mutedAlertIds = Array(mutedAlertIds.suffix(500))
        }
        let validLangs: Set<String> = ["system", "zh-Hans", "en"]
        if !validLangs.contains(language) { language = "system" }
        let validThemes: Set<String> = ["system", "light", "dark"]
        if !validThemes.contains(themeMode) { themeMode = "system" }
        let validStyles: Set<String> = ["native", "minimal"]
        if !validStyles.contains(uiStyle) { uiStyle = "native" }
        let validIntervals: Set<Int> = [1, 6, 24]
        if !validIntervals.contains(updateCheckIntervalHours) { updateCheckIntervalHours = 6 }
        let validChannels: Set<String> = ["stable", "prerelease"]
        if !validChannels.contains(updateChannel) { updateChannel = "stable" }
        let validTimings: Set<String> = ["before", "after", "never"]
        if !validTimings.contains(updateNotesTiming) { updateNotesTiming = "after" }
        updateDownloadMirror = updateDownloadMirror.trimmingCharacters(in: .whitespacesAndNewlines)
        if !updateDownloadMirror.isEmpty && !updateDownloadMirror.hasPrefix("https://") {
            updateDownloadMirror = ""
        }
        if !dailyBudgetUsd.isFinite || dailyBudgetUsd < 0 { dailyBudgetUsd = 0 }
        dailyBudgetUsd = min(100_000, dailyBudgetUsd)
        if !monthlyBudgetUsd.isFinite || monthlyBudgetUsd < 0 { monthlyBudgetUsd = 0 }
        monthlyBudgetUsd = min(1_000_000, monthlyBudgetUsd)
    }
}

public struct ConfigBackupPayload: Codable, Equatable {
    public var schemaVersion: Int
    public var appVersion: String
    public var exportedAt: String
    public var settings: AppSettings
    public var pricingOverrides: [String: ModelPrice]

    public init(
        schemaVersion: Int = 1,
        appVersion: String = AppInfo.version,
        exportedAt: String = "",
        settings: AppSettings,
        pricingOverrides: [String: ModelPrice]
    ) {
        self.schemaVersion = schemaVersion
        self.appVersion = appVersion
        self.exportedAt = exportedAt
        self.settings = settings
        self.pricingOverrides = pricingOverrides
    }

    enum CodingKeys: String, CodingKey {
        case settings
        case schemaVersion = "schema_version"
        case appVersion = "app_version"
        case exportedAt = "exported_at"
        case pricingOverrides = "pricing_overrides"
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
