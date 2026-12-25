import Foundation

public enum AppInfo {
    public static let name = "AgentPulse"
    public static let version = "0.10.1"
    public static let repoName = "dff652/agent-pulse"
    public static let repoURL = "https://github.com/dff652/agent-pulse"
    public static let license = "MIT"
}

public enum AgentHost: String, Codable, CaseIterable, Hashable {
    case native = "native"
    case orca = "orca"

    public var displayName: String {
        switch self {
        case .native: return "原生端"
        case .orca: return "Orca"
        }
    }
}

public enum AgentSource: String, Codable, CaseIterable, Hashable {
    case agyApp = "agy-app"
    case agyOrca = "agy-orca"
    case agyCli = "agy-cli"
    case agyIde = "agy-ide"
    case claudeCode = "claude-code"
    case claudeOrca = "claude-orca"
    case codex = "codex"
    case codexOrca = "codex-orca"
    case pi = "pi"
    case piOrca = "pi-orca"
    case geminiCli = "gemini-cli"
    case openCode = "opencode"
    case cline = "cline"

    public var displayName: String {
        switch self {
        case .agyApp: return "AGY App"
        case .agyOrca: return "AGY Orca"
        case .agyCli: return "AGY CLI"
        case .agyIde: return "AGY IDE"
        case .claudeCode: return "Claude Code"
        case .claudeOrca: return "Claude Orca"
        case .codex: return "Codex"
        case .codexOrca: return "Codex Orca"
        case .pi: return "Pi"
        case .piOrca: return "Pi Orca"
        case .geminiCli: return "Gemini CLI"
        case .openCode: return "OpenCode"
        case .cline: return "Cline"
        }
    }

    public var family: String {
        switch self {
        case .agyApp, .agyOrca, .agyCli, .agyIde: return "antigravity"
        case .claudeCode, .claudeOrca: return "claude"
        case .codex, .codexOrca: return "codex"
        case .pi, .piOrca: return "pi"
        case .geminiCli: return "gemini-cli"
        case .openCode: return "opencode"
        case .cline: return "cline"
        }
    }

    public var channelId: String {
        family == "antigravity" ? "agy" : family
    }

    public var host: AgentHost {
        switch self {
        case .agyOrca, .claudeOrca, .codexOrca, .piOrca: return .orca
        case .agyApp, .agyCli, .agyIde, .claudeCode, .codex, .pi, .geminiCli, .openCode, .cline: return .native
        }
    }
}

public enum TimeRange: String, Codable, CaseIterable {
    case fiveHours = "5h"
    case today = "today"
    case sevenDays = "7d"
    case thirtyDays = "30d"
    case all = "all"
}

public struct TurnRecord: Codable, Equatable {
    public var dedupKey: String
    public var conversationId: String
    public var stepIndex: Int
    public var timestamp: TimeInterval
    public var source: AgentSource
    public var model: String
    public var project: String
    public var title: String
    public var inputTokens: Int64
    public var cacheReadTokens: Int64
    public var cacheWriteTokens: Int64
    public var outputTokens: Int64
    /// Thinking / reasoning tokens (ALWAYS a subset of `outputTokens`, i.e. 0 <= reasoningTokens <= outputTokens)
    public var reasoningTokens: Int64
    public var toolNames: [String]
    public var contextWindow: Int64?
    /// Real per-request latency metrics (from Antigravity/Orca conversations/*.db or Codex/Claude logs)
    public var durationSec: Double?
    public var ttftSec: Double?
    public var decodeSec: Double?

    public var visibleOutputTokens: Int64 {
        max(0, outputTokens - reasoningTokens)
    }

    public var outputTokPerSec: Double? {
        guard let d = durationSec, d >= 0.05, outputTokens > 0 else { return nil }
        return Double(outputTokens) / d
    }

    public var totalInputTokens: Int64 {
        inputTokens + cacheReadTokens + cacheWriteTokens
    }

    public var effectiveTokens: Int64 {
        inputTokens + cacheWriteTokens + outputTokens
    }

    public var totalTokens: Int64 {
        totalInputTokens + outputTokens
    }

    public var cacheHitPct: Double {
        let denom = inputTokens + cacheReadTokens
        guard denom > 0 else { return 0.0 }
        return (Double(cacheReadTokens) / Double(denom)) * 100.0
    }

    public var displayLabel: String {
        if project != "(无工作区)" && !project.isEmpty {
            return project
        }
        return title.isEmpty ? String(conversationId.prefix(10)) : title
    }

    public init(
        dedupKey: String,
        conversationId: String,
        stepIndex: Int,
        timestamp: TimeInterval,
        source: AgentSource,
        model: String,
        project: String,
        title: String,
        inputTokens: Int64,
        cacheReadTokens: Int64,
        cacheWriteTokens: Int64 = 0,
        outputTokens: Int64,
        reasoningTokens: Int64 = 0,
        toolNames: [String] = [],
        contextWindow: Int64? = nil,
        durationSec: Double? = nil,
        ttftSec: Double? = nil,
        decodeSec: Double? = nil
    ) {
        self.dedupKey = dedupKey
        self.conversationId = conversationId
        self.stepIndex = stepIndex
        self.timestamp = timestamp
        self.source = source
        self.model = model
        self.project = project
        self.title = title
        self.inputTokens = inputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.outputTokens = outputTokens
        self.reasoningTokens = min(max(0, reasoningTokens), max(0, outputTokens))
        self.toolNames = toolNames
        self.contextWindow = contextWindow
        self.durationSec = durationSec
        self.ttftSec = ttftSec
        self.decodeSec = decodeSec
    }
}

public struct BucketStats: Codable, Equatable {
    public var reqs: Int = 0
    public var input: Int64 = 0
    public var cacheRead: Int64 = 0
    public var cacheWrite: Int64 = 0
    public var output: Int64 = 0
    public var reasoning: Int64 = 0
    public var reasoningPct: Double = 0
    public var total: Int64 = 0
    public var cacheHitPct: Double = 0
    public var toolCalls: Int = 0
    public var sessions: Int = 0
    public var projects: Int = 0
    public var sources: [String] = []
    public var avgContext: Int64 = 0
    public var avgOutput: Int64 = 0
    public var estCostUsd: Double = 0
    public var estCacheSavedUsd: Double = 0
    /// Real weighted output generation speed: Σ outputTokens / Σ durationSec (tok/s)
    public var avgOutputTokPerSec: Double = 0
    /// Real mean time-to-first-token (seconds)
    public var avgTtftSec: Double = 0
    /// Number of requests in this bucket that carried real duration timing metadata
    public var timedReqs: Int = 0

    enum CodingKeys: String, CodingKey {
        case reqs, input, output, reasoning, total, sessions, projects, sources
        case cacheRead = "cache_read"
        case cacheWrite = "cache_write"
        case reasoningPct = "reasoning_pct"
        case cacheHitPct = "cache_hit_pct"
        case toolCalls = "tool_calls"
        case avgContext = "avg_context"
        case avgOutput = "avg_output"
        case estCostUsd = "est_cost_usd"
        case estCacheSavedUsd = "est_cache_saved_usd"
        case avgOutputTokPerSec = "avg_output_tok_per_sec"
        case avgTtftSec = "avg_ttft_sec"
        case timedReqs = "timed_reqs"
    }
}

public struct ActiveSourcePulse: Codable, Equatable {
    public var channelId: String
    public var activeSessionsCount: Int
    public var liveSpeedTokPerSec: Double
    public var liveDecodeTokPerSec: Double
    public var liveTtftSec: Double
    public var rpm1m: Int
    public var totalTpm1m: Int64

    public init(
        channelId: String,
        activeSessionsCount: Int,
        liveSpeedTokPerSec: Double = 0,
        liveDecodeTokPerSec: Double = 0,
        liveTtftSec: Double = 0,
        rpm1m: Int = 0,
        totalTpm1m: Int64 = 0
    ) {
        self.channelId = channelId
        self.activeSessionsCount = activeSessionsCount
        self.liveSpeedTokPerSec = liveSpeedTokPerSec
        self.liveDecodeTokPerSec = liveDecodeTokPerSec
        self.liveTtftSec = liveTtftSec
        self.rpm1m = rpm1m
        self.totalTpm1m = totalTpm1m
    }

    enum CodingKeys: String, CodingKey {
        case channelId = "channel_id"
        case activeSessionsCount = "active_sessions_count"
        case liveSpeedTokPerSec = "live_speed_tok_per_sec"
        case liveDecodeTokPerSec = "live_decode_tok_per_sec"
        case liveTtftSec = "live_ttft_sec"
        case rpm1m = "rpm_1m"
        case totalTpm1m = "total_tpm_1m"
    }
}

public struct LivePulseSnapshot: Codable, Equatable {
    /// True recent model output generation speed (Σ output / Σ request duration, tok/s)
    public var liveSpeedTokPerSec: Double
    /// Pure post-TTFT decode speed (Σ output / Σ decodeSec, tok/s) over the same timed window
    public var liveDecodeTokPerSec: Double
    /// Number of timed requests backing liveSpeedTokPerSec
    public var liveTimedReqs: Int
    /// Which recent timed window produced liveSpeedTokPerSec: "2m" | "5m" | "15m" | "idle"
    public var liveSpeedWindow: String
    /// True recent average TTFT (seconds) over the same timed window
    public var liveTtftSec: Double
    /// Total throughput load (including prompt cache reads): tok/s + TPM
    public var totalTokPerSec1m: Double
    public var totalTokPerSec5m: Double
    public var totalTpm1m: Int64
    public var totalTpm5m: Int64
    /// Effective burn rate (new input + cache write + output, excluding cache reads): tok/s + TPM
    public var effectiveTokPerSec1m: Double
    public var effectiveTokPerSec5m: Double
    public var effectiveTpm1m: Int64
    public var effectiveTpm5m: Int64
    /// Aggregate multi-session output rate (window-averaged output tokens/sec & tokens/min)
    public var outputTokPerSec1m: Double
    public var outputTokPerSec5m: Double
    public var outputTpm1m: Int64
    public var outputTpm5m: Int64
    /// Requests per minute
    public var rpm1m: Int
    public var rpm5m: Double
    public var reqs5m: Int
    public var activeSessionsCount: Int
    public var activeSessions: [ActiveSessionPulse]
    public var activeBySource: [ActiveSourcePulse]
    public var recentMinutes15: [Int64]
    public var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case liveSpeedTokPerSec = "live_speed_tok_per_sec"
        case liveDecodeTokPerSec = "live_decode_tok_per_sec"
        case liveTimedReqs = "live_timed_reqs"
        case liveSpeedWindow = "live_speed_window"
        case liveTtftSec = "live_ttft_sec"
        case totalTokPerSec1m = "total_tok_per_sec_1m"
        case totalTokPerSec5m = "total_tok_per_sec_5m"
        case totalTpm1m = "total_tpm_1m"
        case totalTpm5m = "total_tpm_5m"
        case effectiveTokPerSec1m = "effective_tok_per_sec_1m"
        case effectiveTokPerSec5m = "effective_tok_per_sec_5m"
        case effectiveTpm1m = "effective_tpm_1m"
        case effectiveTpm5m = "effective_tpm_5m"
        case outputTokPerSec1m = "output_tok_per_sec_1m"
        case outputTokPerSec5m = "output_tok_per_sec_5m"
        case outputTpm1m = "output_tpm_1m"
        case outputTpm5m = "output_tpm_5m"
        case rpm1m = "rpm_1m"
        case rpm5m = "rpm_5m"
        case reqs5m = "reqs_5m"
        case activeSessionsCount = "active_sessions_count"
        case activeSessions = "active_sessions"
        case activeBySource = "active_by_source"
        case recentMinutes15 = "recent_minutes_15"
        case updatedAt = "updated_at"
    }
}

public struct ActiveSessionPulse: Codable, Equatable {
    public var conversationId: String
    public var title: String
    public var project: String
    public var displayLabel: String
    public var source: String
    public var model: String
    public var activeContextTokens: Int64
    public var contextWindow: Int64
    public var cacheHitPct: Double
    public var lastActiveSecondsAgo: Int
    public var estCostUsd: Double

    enum CodingKeys: String, CodingKey {
        case title, project, source, model
        case conversationId = "conversation_id"
        case displayLabel = "display_label"
        case activeContextTokens = "active_context_tokens"
        case contextWindow = "context_window"
        case cacheHitPct = "cache_hit_pct"
        case lastActiveSecondsAgo = "last_active_seconds_ago"
        case estCostUsd = "est_cost_usd"
    }
}

public struct AlertItem: Codable, Equatable {
    public var id: String
    public var severity: String   // "critical" | "warning"
    public var kind: String       // "context_watermark" | "cache_cliff"
    public var isActive: Bool     // true if session was active within activeAlertWindowMinutes
    public var conversationId: String
    public var title: String
    public var project: String
    public var displayLabel: String
    public var source: String
    public var message: String
    public var detail: String
    public var timestamp: String

    enum CodingKeys: String, CodingKey {
        case id, severity, kind, title, project, source, message, detail, timestamp
        case isActive = "is_active"
        case conversationId = "conversation_id"
        case displayLabel = "display_label"
    }
}

public struct SessionSummaryRow: Codable, Equatable {
    public var conversationId: String
    public var title: String
    public var project: String
    public var displayLabel: String
    public var source: String
    public var model: String
    public var lastActive: String
    public var isLive: Bool
    public var reqs: Int
    public var input: Int64
    public var cacheRead: Int64
    public var cacheWrite: Int64
    public var output: Int64
    public var reasoning: Int64
    public var total: Int64
    public var activeContextTokens: Int64
    public var contextWindow: Int64
    public var cacheHitPct: Double
    public var toolCalls: Int
    public var estCostUsd: Double
    public var alertCount: Int

    enum CodingKeys: String, CodingKey {
        case title, project, source, model, reqs, input, output, reasoning, total
        case conversationId = "conversation_id"
        case displayLabel = "display_label"
        case lastActive = "last_active"
        case isLive = "is_live"
        case cacheRead = "cache_read"
        case cacheWrite = "cache_write"
        case activeContextTokens = "active_context_tokens"
        case contextWindow = "context_window"
        case cacheHitPct = "cache_hit_pct"
        case toolCalls = "tool_calls"
        case estCostUsd = "est_cost_usd"
        case alertCount = "alert_count"
    }
}

public struct TurnDetailRow: Codable, Equatable {
    public var turnNumber: Int
    public var stepIndex: Int
    public var timestamp: String
    public var model: String
    public var input: Int64
    public var cacheRead: Int64
    public var cacheWrite: Int64
    public var output: Int64
    public var reasoning: Int64
    public var contextTokens: Int64
    public var cacheHitPct: Double
    public var estCostUsd: Double
    public var toolCalls: [String]
    public var cacheCliff: Bool
    public var outputTokPerSec: Double?
    public var ttftSec: Double?
    public var durationSec: Double?

    enum CodingKeys: String, CodingKey {
        case model, input, output, reasoning, timestamp
        case turnNumber = "turn_number"
        case stepIndex = "step_index"
        case cacheRead = "cache_read"
        case cacheWrite = "cache_write"
        case contextTokens = "context_tokens"
        case cacheHitPct = "cache_hit_pct"
        case estCostUsd = "est_cost_usd"
        case toolCalls = "tool_calls"
        case cacheCliff = "cache_cliff"
        case outputTokPerSec = "output_tok_per_sec"
        case ttftSec = "ttft_sec"
        case durationSec = "duration_sec"
    }
}

public struct SessionDrilldownPayload: Codable, Equatable {
    public var conversationId: String
    public var title: String
    public var project: String
    public var source: String
    public var model: String
    public var contextWindow: Int64
    public var overall: BucketStats
    public var alerts: [AlertItem]
    public var turns: [TurnDetailRow]

    enum CodingKeys: String, CodingKey {
        case title, project, source, model, overall, alerts, turns
        case conversationId = "conversation_id"
        case contextWindow = "context_window"
    }
}

public struct ToolCountItem: Codable, Equatable {
    public var name: String
    public var count: Int
}

public struct NamedBucketItem: Codable, Equatable {
    public var name: String
    public var stats: BucketStats
}

public struct PricingRuleRow: Codable, Equatable {
    public var prefix: String
    public var price: ModelPrice
}

public struct RollingWindow5h: Codable, Equatable {
    public var stats: BucketStats
    public var oldestTurnAt: String?
    public var resetsInSec: Int
    /// 5 hourly token buckets (oldest hour -> most recent hour)
    public var hourlyBuckets: [Int64]

    public init(
        stats: BucketStats,
        oldestTurnAt: String? = nil,
        resetsInSec: Int = 0,
        hourlyBuckets: [Int64] = [Int64](repeating: 0, count: 5)
    ) {
        self.stats = stats
        self.oldestTurnAt = oldestTurnAt
        self.resetsInSec = resetsInSec
        self.hourlyBuckets = hourlyBuckets
    }

    enum CodingKeys: String, CodingKey {
        case stats
        case oldestTurnAt = "oldest_turn_at"
        case resetsInSec = "resets_in_sec"
        case hourlyBuckets = "hourly_buckets"
    }
}

public struct RollingWindow7d: Codable, Equatable {
    public var stats: BucketStats
    public var oldestTurnAt: String?
    public var resetsInSec: Int
    /// 7 daily token buckets (oldest day -> most recent day)
    public var dailyBuckets: [Int64]

    public init(
        stats: BucketStats,
        oldestTurnAt: String? = nil,
        resetsInSec: Int = 0,
        dailyBuckets: [Int64] = [Int64](repeating: 0, count: 7)
    ) {
        self.stats = stats
        self.oldestTurnAt = oldestTurnAt
        self.resetsInSec = resetsInSec
        self.dailyBuckets = dailyBuckets
    }

    enum CodingKeys: String, CodingKey {
        case stats
        case oldestTurnAt = "oldest_turn_at"
        case resetsInSec = "resets_in_sec"
        case dailyBuckets = "daily_buckets"
    }
}

public struct BillingWindowsPayload: Codable, Equatable {
    public var window5h: RollingWindow5h
    public var window7d: RollingWindow7d

    public init(window5h: RollingWindow5h, window7d: RollingWindow7d) {
        self.window5h = window5h
        self.window7d = window7d
    }

    enum CodingKeys: String, CodingKey {
        case window5h = "window_5h"
        case window7d = "window_7d"
    }
}

public struct HeatmapDayCell: Codable, Equatable {
    public var date: String
    public var total: Int64
    public var reqs: Int
    public var estCostUsd: Double
    public var reasoning: Int64
    /// Intensity level 0 (no activity) .. 4 (peak tier)
    public var level: Int

    public init(
        date: String,
        total: Int64 = 0,
        reqs: Int = 0,
        estCostUsd: Double = 0,
        reasoning: Int64 = 0,
        level: Int = 0
    ) {
        self.date = date
        self.total = total
        self.reqs = reqs
        self.estCostUsd = estCostUsd
        self.reasoning = reasoning
        self.level = level
    }

    enum CodingKeys: String, CodingKey {
        case date, total, reqs, reasoning, level
        case estCostUsd = "est_cost_usd"
    }
}

public struct HeatmapPayload: Codable, Equatable {
    public var days: [HeatmapDayCell]
    public var activeDays: Int
    public var currentStreakDays: Int
    public var longestStreakDays: Int
    public var peakDate: String?
    public var peakTotal: Int64
    public var totalTokens: Int64

    public init(
        days: [HeatmapDayCell] = [],
        activeDays: Int = 0,
        currentStreakDays: Int = 0,
        longestStreakDays: Int = 0,
        peakDate: String? = nil,
        peakTotal: Int64 = 0,
        totalTokens: Int64 = 0
    ) {
        self.days = days
        self.activeDays = activeDays
        self.currentStreakDays = currentStreakDays
        self.longestStreakDays = longestStreakDays
        self.peakDate = peakDate
        self.peakTotal = peakTotal
        self.totalTokens = totalTokens
    }

    enum CodingKeys: String, CodingKey {
        case days
        case activeDays = "active_days"
        case currentStreakDays = "current_streak_days"
        case longestStreakDays = "longest_streak_days"
        case peakDate = "peak_date"
        case peakTotal = "peak_total"
        case totalTokens = "total_tokens"
    }
}

public struct CodexRateLimitSnapshot: Codable, Equatable {
    public var planType: String?
    public var primaryUsedPct: Double?
    public var primaryWindowMinutes: Int?
    public var primaryResetsAt: TimeInterval?
    public var secondaryUsedPct: Double?
    public var secondaryWindowMinutes: Int?
    public var secondaryResetsAt: TimeInterval?
    public var creditsBalance: String?
    public var observedAt: TimeInterval
    public var observedAtText: String

    public init(
        planType: String? = nil,
        primaryUsedPct: Double? = nil,
        primaryWindowMinutes: Int? = nil,
        primaryResetsAt: TimeInterval? = nil,
        secondaryUsedPct: Double? = nil,
        secondaryWindowMinutes: Int? = nil,
        secondaryResetsAt: TimeInterval? = nil,
        creditsBalance: String? = nil,
        observedAt: TimeInterval = 0,
        observedAtText: String = ""
    ) {
        self.planType = planType
        self.primaryUsedPct = primaryUsedPct
        self.primaryWindowMinutes = primaryWindowMinutes
        self.primaryResetsAt = primaryResetsAt
        self.secondaryUsedPct = secondaryUsedPct
        self.secondaryWindowMinutes = secondaryWindowMinutes
        self.secondaryResetsAt = secondaryResetsAt
        self.creditsBalance = creditsBalance
        self.observedAt = observedAt
        self.observedAtText = observedAtText
    }

    enum CodingKeys: String, CodingKey {
        case planType = "plan_type"
        case primaryUsedPct = "primary_used_pct"
        case primaryWindowMinutes = "primary_window_minutes"
        case primaryResetsAt = "primary_resets_at"
        case secondaryUsedPct = "secondary_used_pct"
        case secondaryWindowMinutes = "secondary_window_minutes"
        case secondaryResetsAt = "secondary_resets_at"
        case creditsBalance = "credits_balance"
        case observedAt = "observed_at"
        case observedAtText = "observed_at_text"
    }
}

public struct BudgetUsageSnapshot: Codable, Equatable {
    public var todayCostUsd: Double
    public var monthCostUsd: Double
    public var dailyBudgetUsd: Double
    public var monthlyBudgetUsd: Double

    public init(
        todayCostUsd: Double = 0,
        monthCostUsd: Double = 0,
        dailyBudgetUsd: Double = 0,
        monthlyBudgetUsd: Double = 0
    ) {
        self.todayCostUsd = todayCostUsd
        self.monthCostUsd = monthCostUsd
        self.dailyBudgetUsd = dailyBudgetUsd
        self.monthlyBudgetUsd = monthlyBudgetUsd
    }

    enum CodingKeys: String, CodingKey {
        case todayCostUsd = "today_cost_usd"
        case monthCostUsd = "month_cost_usd"
        case dailyBudgetUsd = "daily_budget_usd"
        case monthlyBudgetUsd = "monthly_budget_usd"
    }
}

public struct DashboardPayload: Codable, Equatable {
    public var appName: String
    public var appVersion: String
    public var repoUrl: String
    public var window: String
    public var range: String
    public var date: String?
    public var startDate: String?
    public var endDate: String?
    public var isSingleDay: Bool
    public var sourceFilter: String
    public var hostFilter: String
    public var generatedAt: String
    public var scanMs: Int
    public var trackedFiles: Int
    public var orcaSessionDirs: Int
    public var overall: BucketStats
    public var livePulse: LivePulseSnapshot
    public var billingWindows: BillingWindowsPayload
    public var heatmap: HeatmapPayload
    /// Active (recent) alerts that need immediate attention — drives red badge count
    public var alerts: [AlertItem]
    /// Historical (inactive) alerts within the queried window
    public var historicalAlerts: [AlertItem]
    public var mutedAlertsCount: Int
    public var bySource: [NamedBucketItem]
    public var byHost: [NamedBucketItem]
    public var byModel: [NamedBucketItem]
    public var byProject: [NamedBucketItem]
    public var byDay: [NamedBucketItem]
    public var byHour: [NamedBucketItem]
    public var sessionsList: [SessionSummaryRow]
    public var topTools: [ToolCountItem]
    public var settings: AppSettings
    public var launchAtLogin: Bool
    public var pricingRules: [PricingRuleRow]
    public var geminiBridge: BridgeSnapshot?
    public var codexRateLimit: CodexRateLimitSnapshot?
    public var budgetUsage: BudgetUsageSnapshot?

    enum CodingKeys: String, CodingKey {
        case window, range, date, overall, heatmap, alerts, settings
        case appName = "app_name"
        case appVersion = "app_version"
        case repoUrl = "repo_url"
        case startDate = "start_date"
        case endDate = "end_date"
        case isSingleDay = "is_single_day"
        case sourceFilter = "source_filter"
        case hostFilter = "host_filter"
        case generatedAt = "generated_at"
        case scanMs = "scan_ms"
        case trackedFiles = "tracked_files"
        case orcaSessionDirs = "orca_session_dirs"
        case livePulse = "live_pulse"
        case billingWindows = "billing_windows"
        case historicalAlerts = "historical_alerts"
        case mutedAlertsCount = "muted_alerts_count"
        case bySource = "by_source"
        case byHost = "by_host"
        case byModel = "by_model"
        case byProject = "by_project"
        case byDay = "by_day"
        case byHour = "by_hour"
        case sessionsList = "sessions_list"
        case topTools = "top_tools"
        case launchAtLogin = "launch_at_login"
        case pricingRules = "pricing_rules"
        case geminiBridge = "gemini_bridge"
        case codexRateLimit = "codex_rate_limit"
        case budgetUsage = "budget_usage"
    }
}
