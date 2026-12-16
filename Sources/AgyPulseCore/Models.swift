import Foundation

public enum AppInfo {
    public static let name = "AGY Pulse"
    public static let version = "0.2.0"
    public static let repoName = "dff652/agy-pulse"
    public static let repoURL = "https://github.com/dff652/agy-pulse"
    public static let license = "MIT"
}

public enum AgentSource: String, Codable, CaseIterable, Hashable {
    case agyApp = "agy-app"
    case agyOrca = "agy-orca"
    case agyCli = "agy-cli"
    case agyIde = "agy-ide"
    case claudeCode = "claude-code"
    case codex = "codex"

    public var displayName: String {
        switch self {
        case .agyApp: return "AGY App"
        case .agyOrca: return "AGY Orca"
        case .agyCli: return "AGY CLI"
        case .agyIde: return "AGY IDE"
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        }
    }

    public var family: String {
        switch self {
        case .agyApp, .agyOrca, .agyCli, .agyIde: return "antigravity"
        case .claudeCode: return "claude"
        case .codex: return "codex"
        }
    }
}

public enum TimeRange: String, Codable, CaseIterable {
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
    public var toolNames: [String]
    public var contextWindow: Int64?

    public var totalInputTokens: Int64 {
        inputTokens + cacheReadTokens + cacheWriteTokens
    }

    public var totalTokens: Int64 {
        totalInputTokens + outputTokens
    }

    public var cacheHitPct: Double {
        let denom = inputTokens + cacheReadTokens
        guard denom > 0 else { return 0.0 }
        return (Double(cacheReadTokens) / Double(denom)) * 100.0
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
        toolNames: [String] = [],
        contextWindow: Int64? = nil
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
        self.toolNames = toolNames
        self.contextWindow = contextWindow
    }
}

public struct BucketStats: Codable, Equatable {
    public var reqs: Int = 0
    public var input: Int64 = 0
    public var cacheRead: Int64 = 0
    public var cacheWrite: Int64 = 0
    public var output: Int64 = 0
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

    enum CodingKeys: String, CodingKey {
        case reqs, input, output, total, sessions, projects, sources
        case cacheRead = "cache_read"
        case cacheWrite = "cache_write"
        case cacheHitPct = "cache_hit_pct"
        case toolCalls = "tool_calls"
        case avgContext = "avg_context"
        case avgOutput = "avg_output"
        case estCostUsd = "est_cost_usd"
        case estCacheSavedUsd = "est_cache_saved_usd"
    }
}

public struct LivePulseSnapshot: Codable, Equatable {
    public var tokensPerMin1m: Int64
    public var tokensPerSec1m: Double
    public var tokensPerMin5m: Int64
    public var tokensPerSec5m: Double
    public var outputPerMin5m: Int64
    public var reqs1m: Int
    public var reqs5m: Int
    public var activeSessionsCount: Int
    public var activeSessions: [ActiveSessionPulse]
    public var recentMinutes15: [Int64]
    public var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case tokensPerMin1m = "tokens_per_min_1m"
        case tokensPerSec1m = "tokens_per_sec_1m"
        case tokensPerMin5m = "tokens_per_min_5m"
        case tokensPerSec5m = "tokens_per_sec_5m"
        case outputPerMin5m = "output_per_min_5m"
        case reqs1m = "reqs_1m"
        case reqs5m = "reqs_5m"
        case activeSessionsCount = "active_sessions_count"
        case activeSessions = "active_sessions"
        case recentMinutes15 = "recent_minutes_15"
        case updatedAt = "updated_at"
    }
}

public struct ActiveSessionPulse: Codable, Equatable {
    public var conversationId: String
    public var title: String
    public var project: String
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
    public var conversationId: String
    public var title: String
    public var project: String
    public var source: String
    public var message: String
    public var detail: String
    public var timestamp: String

    enum CodingKeys: String, CodingKey {
        case id, severity, kind, title, project, source, message, detail, timestamp
        case conversationId = "conversation_id"
    }
}

public struct SessionSummaryRow: Codable, Equatable {
    public var conversationId: String
    public var title: String
    public var project: String
    public var source: String
    public var model: String
    public var lastActive: String
    public var isLive: Bool
    public var reqs: Int
    public var input: Int64
    public var cacheRead: Int64
    public var cacheWrite: Int64
    public var output: Int64
    public var total: Int64
    public var activeContextTokens: Int64
    public var contextWindow: Int64
    public var cacheHitPct: Double
    public var toolCalls: Int
    public var estCostUsd: Double
    public var alertCount: Int

    enum CodingKeys: String, CodingKey {
        case title, project, source, model, reqs, input, output, total
        case conversationId = "conversation_id"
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
    public var contextTokens: Int64
    public var cacheHitPct: Double
    public var estCostUsd: Double
    public var toolCalls: [String]
    public var cacheCliff: Bool

    enum CodingKeys: String, CodingKey {
        case model, input, output, timestamp
        case turnNumber = "turn_number"
        case stepIndex = "step_index"
        case cacheRead = "cache_read"
        case cacheWrite = "cache_write"
        case contextTokens = "context_tokens"
        case cacheHitPct = "cache_hit_pct"
        case estCostUsd = "est_cost_usd"
        case toolCalls = "tool_calls"
        case cacheCliff = "cache_cliff"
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

public struct DashboardPayload: Codable, Equatable {
    public var appVersion: String
    public var repoUrl: String
    public var window: String
    public var range: String
    public var date: String?
    public var startDate: String?
    public var endDate: String?
    public var isSingleDay: Bool
    public var sourceFilter: String
    public var generatedAt: String
    public var scanMs: Int
    public var trackedFiles: Int
    public var orcaSessionDirs: Int
    public var overall: BucketStats
    public var livePulse: LivePulseSnapshot
    public var alerts: [AlertItem]
    public var bySource: [NamedBucketItem]
    public var byModel: [NamedBucketItem]
    public var byProject: [NamedBucketItem]
    public var byDay: [NamedBucketItem]
    public var byHour: [NamedBucketItem]
    public var sessionsList: [SessionSummaryRow]
    public var topTools: [ToolCountItem]

    enum CodingKeys: String, CodingKey {
        case window, range, date, overall, alerts
        case appVersion = "app_version"
        case repoUrl = "repo_url"
        case startDate = "start_date"
        case endDate = "end_date"
        case isSingleDay = "is_single_day"
        case sourceFilter = "source_filter"
        case generatedAt = "generated_at"
        case scanMs = "scan_ms"
        case trackedFiles = "tracked_files"
        case orcaSessionDirs = "orca_session_dirs"
        case livePulse = "live_pulse"
        case bySource = "by_source"
        case byModel = "by_model"
        case byProject = "by_project"
        case byDay = "by_day"
        case byHour = "by_hour"
        case sessionsList = "sessions_list"
        case topTools = "top_tools"
    }
}
