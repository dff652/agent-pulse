import Darwin
import Foundation

public struct BridgePaths: Equatable {
    public var rootURL: URL
    public var cliURL: URL?
    public var geminiDiagnosticLogsDir: URL?

    public init(rootURL: URL, cliURL: URL? = nil, geminiDiagnosticLogsDir: URL? = nil) {
        self.rootURL = rootURL
        self.cliURL = cliURL
        self.geminiDiagnosticLogsDir = geminiDiagnosticLogsDir
    }

    public static func defaultHome(
        _ home: URL = FileManager.default.homeDirectoryForCurrentUser,
        env: [String: String] = ProcessInfo.processInfo.environment
    ) -> BridgePaths {
        let fm = FileManager.default
        let isRealHome = home.standardizedFileURL == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL

        let root: URL = {
            if isRealHome {
                for key in ["GEMINI_TASK_BRIDGE_ROOT", "T3_GEMINI_BRIDGE_ROOT"] {
                    if let raw = env[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                        return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
                    }
                }
            }
            let primary = home.appendingPathComponent(".local/share/gemini-task-bridge")
            let legacy = home.appendingPathComponent(".local/share/t3-gemini-bridge")
            if fm.fileExists(atPath: primary.path) {
                return primary
            }
            if fm.fileExists(atPath: legacy.path) {
                return legacy
            }
            return primary
        }()

        let cliCandidates = [
            home.appendingPathComponent(".local/bin/gemini-task-bridge"),
            home.appendingPathComponent(".local/bin/t3-gemini-bridge"),
        ]
        let cli = cliCandidates.first { fm.isExecutableFile(atPath: $0.path) }
        let diagDir = home.appendingPathComponent("Library/Caches/com.google.GeminiMacOS/Logs")
        return BridgePaths(rootURL: root, cliURL: cli, geminiDiagnosticLogsDir: diagDir)
    }

    public var isInstalled: Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: rootURL.path) else { return false }
        let markers = [
            ".daemon_health.json",
            "bridge_config.json",
            "pairs.json",
            "ledger.json",
        ]
        return markers.contains { fm.fileExists(atPath: rootURL.appendingPathComponent($0).path) }
    }
}

// MARK: - Snapshot Models

public struct BridgeDaemonHealth: Codable, Equatable {
    public var bridgeVersion: String
    public var pid: Int?
    public var startedAt: String?
    public var lastScanAt: String?
    public var heartbeatAgeSec: Int?
    public var isStale: Bool
    public var axTrusted: Bool
    public var screenLocked: Bool
    public var geminiRunning: Bool
    public var geminiResponsive: Bool
    public var geminiPid: Int?
    public var globalMode: String
    public var lastError: String?
    public var busyUntil: String?
    public var busyReason: String?
    public var capabilities: [String]

    enum CodingKeys: String, CodingKey {
        case pid, capabilities
        case bridgeVersion = "bridge_version"
        case startedAt = "started_at"
        case lastScanAt = "last_scan_at"
        case heartbeatAgeSec = "heartbeat_age_sec"
        case isStale = "is_stale"
        case axTrusted = "ax_trusted"
        case screenLocked = "screen_locked"
        case geminiRunning = "gemini_running"
        case geminiResponsive = "gemini_responsive"
        case geminiPid = "gemini_pid"
        case globalMode = "global_mode"
        case lastError = "last_error"
        case busyUntil = "busy_until"
        case busyReason = "busy_reason"
    }
}

public struct BridgeConfigSnapshot: Codable, Equatable {
    public var globalMode: String
    public var maxParallelTasks: Int
    public var inProgressCardProbeSeconds: Double
    public var pollIntervalSeconds: Double
    public var maxTaskWaitSeconds: Int
    public var notifications: Bool

    public init(
        globalMode: String = "hybrid",
        maxParallelTasks: Int = 1,
        inProgressCardProbeSeconds: Double = 20.0,
        pollIntervalSeconds: Double = 2.0,
        maxTaskWaitSeconds: Int = 1800,
        notifications: Bool = true
    ) {
        self.globalMode = globalMode
        self.maxParallelTasks = maxParallelTasks
        self.inProgressCardProbeSeconds = inProgressCardProbeSeconds
        self.pollIntervalSeconds = pollIntervalSeconds
        self.maxTaskWaitSeconds = maxTaskWaitSeconds
        self.notifications = notifications
    }

    enum CodingKeys: String, CodingKey {
        case notifications
        case globalMode = "global_mode"
        case maxParallelTasks = "max_parallel_tasks"
        case inProgressCardProbeSeconds = "in_progress_card_probe_seconds"
        case pollIntervalSeconds = "poll_interval_seconds"
        case maxTaskWaitSeconds = "max_task_wait_seconds"
    }
}

public struct BridgeQueueCounts: Codable, Equatable {
    public var inbox: Int = 0
    public var outbox: Int = 0
    public var sending: Int = 0
    public var sent: Int = 0
    public var failed: Int = 0
    public var controlInbox: Int = 0
    public var controlInFlight: Int = 0
    public var controlDone: Int = 0

    enum CodingKeys: String, CodingKey {
        case inbox, outbox, sending, sent, failed
        case controlInbox = "control_inbox"
        case controlInFlight = "control_in_flight"
        case controlDone = "control_done"
    }
}

public struct BridgePairItem: Codable, Equatable {
    public var pairId: String
    public var label: String
    public var geminiTitle: String
    public var adapter: String
    public var ownerScope: String
    public var workspacePath: String?
    public var route: String
    public var effectiveRoute: String
    public var replyMode: String
    public var enabled: Bool
    public var createdVia: String
    public var inFlightTaskId: String?
    public var inFlightStatus: String?
    public var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case label, adapter, route, enabled
        case pairId = "pair_id"
        case geminiTitle = "gemini_title"
        case ownerScope = "owner_scope"
        case workspacePath = "workspace_path"
        case effectiveRoute = "effective_route"
        case replyMode = "reply_mode"
        case createdVia = "created_via"
        case inFlightTaskId = "in_flight_task_id"
        case inFlightStatus = "in_flight_status"
        case updatedAt = "updated_at"
    }
}

public struct BridgeScopeQuota: Codable, Equatable {
    public var scope: String
    public var enabledCount: Int
    public var totalCount: Int
    public var limit: Int

    enum CodingKeys: String, CodingKey {
        case scope, limit
        case enabledCount = "enabled_count"
        case totalCount = "total_count"
    }
}

public struct BridgeTaskItem: Codable, Equatable {
    public var taskId: String
    public var pairId: String
    public var geminiTitle: String
    public var ownerScope: String
    public var adapter: String
    public var status: String
    public var createdAt: String
    public var dispatchedAt: String?
    public var completedAt: String?
    public var updatedAt: String
    public var elapsedSec: Int
    public var captureChannel: String?
    public var messageBytes: Int?
    public var hasPayload: Bool
    public var errorReason: String?
    public var attentionEpisode: Int

    public init(
        taskId: String,
        pairId: String,
        geminiTitle: String,
        ownerScope: String,
        adapter: String = "local",
        status: String,
        createdAt: String = "",
        dispatchedAt: String? = nil,
        completedAt: String? = nil,
        updatedAt: String = "",
        elapsedSec: Int = 0,
        captureChannel: String? = nil,
        messageBytes: Int? = nil,
        hasPayload: Bool = false,
        errorReason: String? = nil,
        attentionEpisode: Int = 0
    ) {
        self.taskId = taskId
        self.pairId = pairId
        self.geminiTitle = geminiTitle
        self.ownerScope = ownerScope
        self.adapter = adapter
        self.status = status
        self.createdAt = createdAt
        self.dispatchedAt = dispatchedAt
        self.completedAt = completedAt
        self.updatedAt = updatedAt
        self.elapsedSec = elapsedSec
        self.captureChannel = captureChannel
        self.messageBytes = messageBytes
        self.hasPayload = hasPayload
        self.errorReason = errorReason
        self.attentionEpisode = attentionEpisode
    }

    enum CodingKeys: String, CodingKey {
        case adapter, status
        case taskId = "task_id"
        case pairId = "pair_id"
        case geminiTitle = "gemini_title"
        case ownerScope = "owner_scope"
        case createdAt = "created_at"
        case dispatchedAt = "dispatched_at"
        case completedAt = "completed_at"
        case updatedAt = "updated_at"
        case elapsedSec = "elapsed_sec"
        case captureChannel = "capture_channel"
        case messageBytes = "message_bytes"
        case hasPayload = "has_payload"
        case errorReason = "error_reason"
        case attentionEpisode = "attention_episode"
    }
}

public struct BridgeControlItem: Codable, Equatable {
    public var requestId: String
    public var kind: String
    public var status: String
    public var error: String?
    public var updatedAt: String
    public var summary: String

    enum CodingKeys: String, CodingKey {
        case kind, status, error, summary
        case requestId = "request_id"
        case updatedAt = "updated_at"
    }
}

public struct BridgeThroughputSummary: Codable, Equatable {
    public var todayTasks: Int = 0
    public var todayCompleted: Int = 0
    public var todayFailed: Int = 0
    public var todaySuccessRatePct: Double = 0
    public var tasks7d: Int = 0
    public var completed7d: Int = 0
    public var totalTasks: Int = 0
    public var totalCompleted: Int = 0
    public var avgDurationSec: Int = 0
    public var p95DurationSec: Int = 0
    public var avgQueueWaitSec: Int = 0
    public var totalReplyBytes: Int64 = 0
    public var todayReplyBytes: Int64 = 0
    /// Heuristic mixed CJK/ASCII output token estimate from archived replies only (never mixed into exact billing)
    public var estOutputTokensTotal: Int64 = 0
    public var estOutputTokensToday: Int64 = 0
    public var avgEstOutputTokPerSec: Double = 0

    enum CodingKeys: String, CodingKey {
        case todayTasks = "today_tasks"
        case todayCompleted = "today_completed"
        case todayFailed = "today_failed"
        case todaySuccessRatePct = "today_success_rate_pct"
        case tasks7d = "tasks_7d"
        case completed7d = "completed_7d"
        case totalTasks = "total_tasks"
        case totalCompleted = "total_completed"
        case avgDurationSec = "avg_duration_sec"
        case p95DurationSec = "p95_duration_sec"
        case avgQueueWaitSec = "avg_queue_wait_sec"
        case totalReplyBytes = "total_reply_bytes"
        case todayReplyBytes = "today_reply_bytes"
        case estOutputTokensTotal = "est_output_tokens_total"
        case estOutputTokensToday = "est_output_tokens_today"
        case avgEstOutputTokPerSec = "avg_est_output_tok_per_sec"
    }
}

public struct BridgeDiagnosticTelemetry: Codable, Equatable {
    public var logAvailable: Bool = false
    public var latestLogFile: String? = nil
    public var toolCallTotal: Int = 0
    public var topTools: [ToolCountItem] = []
    public var streamCount: Int = 0
    public var avgStreamSec: Double = 0
    public var maxStreamSec: Double = 0
    public var avgStreamFrames: Int = 0
    public var lastStreamSec: Double? = nil
    public var lastStreamFrames: Int? = nil
    public var lastStreamRawBytes: Int? = nil
    public var avgFirstPacketSec: Double? = nil
    public var overQuotaModes: Int = 0
    public var disabledModes: Int = 0
    public var smartModelSelection: Bool? = nil
    public var lastQuotaCheckAt: String? = nil
    public var avgRpcLatencyMs: Double? = nil
    public var rpcSampleCount: Int = 0

    enum CodingKeys: String, CodingKey {
        case logAvailable = "log_available"
        case latestLogFile = "latest_log_file"
        case toolCallTotal = "tool_call_total"
        case topTools = "top_tools"
        case streamCount = "stream_count"
        case avgStreamSec = "avg_stream_sec"
        case maxStreamSec = "max_stream_sec"
        case avgStreamFrames = "avg_stream_frames"
        case lastStreamSec = "last_stream_sec"
        case lastStreamFrames = "last_stream_frames"
        case lastStreamRawBytes = "last_stream_raw_bytes"
        case avgFirstPacketSec = "avg_first_packet_sec"
        case overQuotaModes = "over_quota_modes"
        case disabledModes = "disabled_modes"
        case smartModelSelection = "smart_model_selection"
        case lastQuotaCheckAt = "last_quota_check_at"
        case avgRpcLatencyMs = "avg_rpc_latency_ms"
        case rpcSampleCount = "rpc_sample_count"
    }
}

public struct BridgeUsageQuota: Codable, Equatable {
    public var capturedAt: String? = nil
    public var capturedAgeSec: Int? = nil
    public var source: String? = nil
    public var currentUsagePct: Int? = nil
    public var currentResetText: String? = nil
    public var weeklyUsagePct: Int? = nil
    public var weeklyResetText: String? = nil
    public var aiCreditsRemaining: Int? = nil
    public var updatedLabel: String? = nil

    enum CodingKeys: String, CodingKey {
        case source
        case capturedAt = "captured_at"
        case capturedAgeSec = "captured_age_sec"
        case currentUsagePct = "current_usage_pct"
        case currentResetText = "current_reset_text"
        case weeklyUsagePct = "weekly_usage_pct"
        case weeklyResetText = "weekly_reset_text"
        case aiCreditsRemaining = "ai_credits_remaining"
        case updatedLabel = "updated_label"
    }
}

public struct BridgeSetupHost: Codable, Equatable {
    public var id: String
    public var name: String
    public var detected: Bool
    public var configured: Bool
    public var skillConfigured: Bool
    public var configPath: String
    public var skillPath: String
    public var registerCommand: String

    enum CodingKeys: String, CodingKey {
        case id, name, detected, configured
        case skillConfigured = "skill_configured"
        case configPath = "config_path"
        case skillPath = "skill_path"
        case registerCommand = "register_command"
    }
}

public struct BridgeSetupStatus: Codable, Equatable {
    public var installed: Bool
    public var cliPath: String?
    public var rootPath: String
    public var sourceDir: String
    public var defaultRepoUrl: String
    public var localVersion: String?
    public var skillPath: String?
    public var doctorReady: Bool
    public var doctorStage: String
    public var doctorNext: String?
    public var tccPythonPath: String?
    public var tccAppPath: String?
    public var hosts: [BridgeSetupHost]

    enum CodingKeys: String, CodingKey {
        case installed, hosts
        case cliPath = "cli_path"
        case rootPath = "root_path"
        case sourceDir = "source_dir"
        case defaultRepoUrl = "default_repo_url"
        case localVersion = "local_version"
        case skillPath = "skill_path"
        case doctorReady = "doctor_ready"
        case doctorStage = "doctor_stage"
        case doctorNext = "doctor_next"
        case tccPythonPath = "tcc_python_path"
        case tccAppPath = "tcc_app_path"
    }
}

public struct BridgeUpdateInfo: Codable, Equatable {
    public var ok: Bool
    public var repoUrl: String
    public var localVersion: String
    public var remoteVersion: String?
    public var updateAvailable: Bool
    public var changelogPreview: String
    public var error: String?

    enum CodingKeys: String, CodingKey {
        case ok, error
        case repoUrl = "repo_url"
        case localVersion = "local_version"
        case remoteVersion = "remote_version"
        case updateAvailable = "update_available"
        case changelogPreview = "changelog_preview"
    }
}

public struct BridgeSkillDocument: Codable, Equatable {
    public var exists: Bool
    public var path: String
    public var version: String?
    public var isGitTracked: Bool
    public var hasBackup: Bool
    public var content: String

    enum CodingKeys: String, CodingKey {
        case exists, path, version, content
        case isGitTracked = "is_git_tracked"
        case hasBackup = "has_backup"
    }
}

public struct BridgeSnapshot: Codable, Equatable {
    public var installed: Bool
    public var rootPath: String
    public var cliPath: String?
    public var statusSummary: String  // "healthy" | "attention" | "degraded" | "offline" | "uninstalled"
    public var health: BridgeDaemonHealth?
    public var config: BridgeConfigSnapshot
    public var counts: BridgeQueueCounts
    public var activeSlots: Int
    public var maxParallelTasks: Int
    public var queuedCount: Int
    public var needsAttentionCount: Int
    public var statusCounts: [String: Int]
    public var throughput: BridgeThroughputSummary
    public var diagnostics: BridgeDiagnosticTelemetry
    public var usageQuota: BridgeUsageQuota?
    public var pairs: [BridgePairItem]
    public var scopeQuotas: [BridgeScopeQuota]
    public var activeTasks: [BridgeTaskItem]
    public var recentTasks: [BridgeTaskItem]
    public var recentControls: [BridgeControlItem]
    public var recentLogs: [String]
    public var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case installed, health, config, counts, pairs, throughput, diagnostics
        case rootPath = "root_path"
        case cliPath = "cli_path"
        case statusSummary = "status_summary"
        case activeSlots = "active_slots"
        case maxParallelTasks = "max_parallel_tasks"
        case queuedCount = "queued_count"
        case needsAttentionCount = "needs_attention_count"
        case statusCounts = "status_counts"
        case usageQuota = "usage_quota"
        case scopeQuotas = "scope_quotas"
        case activeTasks = "active_tasks"
        case recentTasks = "recent_tasks"
        case recentControls = "recent_controls"
        case recentLogs = "recent_logs"
        case updatedAt = "updated_at"
    }
}

public struct BridgeTaskDetail: Codable, Equatable {
    public var taskId: String
    public var pairId: String
    public var geminiTitle: String
    public var ownerScope: String
    public var status: String
    public var captureChannel: String?
    public var createdAt: String
    public var dispatchedAt: String?
    public var completedAt: String?
    public var elapsedSec: Int
    public var message: String
    public var messageBytes: Int
    public var errorReason: String?

    enum CodingKeys: String, CodingKey {
        case status, message
        case taskId = "task_id"
        case pairId = "pair_id"
        case geminiTitle = "gemini_title"
        case ownerScope = "owner_scope"
        case captureChannel = "capture_channel"
        case createdAt = "created_at"
        case dispatchedAt = "dispatched_at"
        case completedAt = "completed_at"
        case elapsedSec = "elapsed_sec"
        case messageBytes = "message_bytes"
        case errorReason = "error_reason"
    }
}

public struct BridgeActionResult: Codable, Equatable {
    public var ok: Bool
    public var action: String
    public var message: String
    public var output: String?

    public init(ok: Bool, action: String, message: String, output: String? = nil) {
        self.ok = ok
        self.action = action
        self.message = message
        self.output = output
    }
}

// MARK: - BridgeStore

/// Thread-safe read-only monitor + safe CLI/locked-config controller for gemini-task-bridge.
public final class BridgeStore {
    public let paths: BridgePaths

    private let lock = NSLock()
    private var cachedLedgerMtime: TimeInterval = 0
    private var cachedLedgerRaw: [String: Any] = [:]
    private var cachedPairsMtime: TimeInterval = 0
    private var cachedPairsRaw: [String: Any] = [:]
    private var cachedPayloadEstTokens: [String: Int64] = [:]

    // Incremental diagnostic*.log tailing state (reads only appended bytes; avoids full multi-MB re-parse)
    private struct DiagLogCursor {
        var fileName: String = ""
        var inode: UInt64 = 0
        var offset: UInt64 = 0
        var trailing: Data = Data()
        var toolCounts: [String: Int] = [:]
        var toolCallTotal: Int = 0
        var streamDurations: [Double] = []
        var streamFrames: [Int] = []
        var firstPacketSecs: [Double] = []
        var rpcLatencies: [Double] = []
        var lastStreamSec: Double? = nil
        var lastStreamFrames: Int? = nil
        var lastStreamRawBytes: Int? = nil
        var overQuotaModes: Int = 0
        var disabledModes: Int = 0
        var smartModelSelection: Bool? = nil
        var lastQuotaCheckAt: String? = nil

        mutating func reset(fileName: String, inode: UInt64) {
            self = DiagLogCursor(fileName: fileName, inode: inode)
        }

        mutating func ingestLineBytes(_ lineData: Data) {
            // Fast UTF-8 byte pre-filter: ~98% of diagnostic lines match none of our 7 markers -> 0 String allocations!
            guard Self.mightContainInterestingMarker(lineData) else { return }
            guard let line = String(data: lineData, encoding: .utf8), !line.isEmpty else { return }

            if line.contains("Executing function call "),
               let colonRange = line.range(of: "): ") {
                let tool = line[colonRange.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                if !tool.isEmpty {
                    toolCounts[tool, default: 0] += 1
                    toolCallTotal += 1
                }
                return
            }

            if line.contains("Loop exited normally after ") && line.contains("[Stream] [") {
                if let dur = BridgeStore.extractBracketSeconds(line, marker: "[Stream] [") {
                    streamDurations.append(dur)
                    lastStreamSec = (dur * 10.0).rounded() / 10.0
                }
                if let afterRange = line.range(of: "Loop exited normally after ") {
                    let tail = line[afterRange.upperBound...]
                    let digits = tail.prefix { $0.isNumber }
                    if let frames = Int(digits) {
                        streamFrames.append(frames)
                        lastStreamFrames = frames
                    }
                }
                return
            }

            if line.contains("] RECV#1:") && line.contains("[Stream] [") {
                if let sec = BridgeStore.extractBracketSeconds(line, marker: "[Stream] ["), sec >= 0 && sec < 120 {
                    firstPacketSecs.append(sec)
                }
                return
            }

            if line.contains("isMessageTreeCompleted=true [raw=") {
                if let r = line.range(of: "[raw=") {
                    let tail = line[r.upperBound...]
                    let digits = tail.prefix { $0.isNumber }
                    if let b = Int(digits) {
                        lastStreamRawBytes = b
                    }
                }
                return
            }

            if let qRange = line.range(of: "Quota info updated, ") {
                let tail = line[qRange.upperBound...]
                let digits = tail.prefix { $0.isNumber }
                if let n = Int(digits) {
                    overQuotaModes = n
                    lastQuotaCheckAt = BridgeStore.formatLogPrefixTimestamp(line)
                }
                return
            }

            if line.contains(" modes disabled") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let digits = trimmed.prefix { $0.isNumber }
                if let n = Int(digits) {
                    disabledModes = n
                }
                return
            }

            if let sRange = line.range(of: "Smart model selection enabled: ") {
                let v = line[sRange.upperBound...].trimmingCharacters(in: .whitespaces)
                if v.hasPrefix("true") { smartModelSelection = true }
                else if v.hasPrefix("false") { smartModelSelection = false }
                return
            }

            if let lRange = line.range(of: #"latencyMs=NoPII<String>(value: ""#) {
                let tail = line[lRange.upperBound...]
                if let endQ = tail.firstIndex(of: "\"") {
                    if let ms = Double(tail[..<endQ]), ms >= 0 && ms < 60_000 {
                        rpcLatencies.append(ms)
                        if rpcLatencies.count > 250 {
                            rpcLatencies.removeFirst(rpcLatencies.count - 150)
                        }
                    }
                }
            }
        }

        private static let kExec = Data("Executing function call ".utf8)
        private static let kStream = Data("[Stream] [".utf8)
        private static let kCompleted = Data("isMessageTreeCompleted=true [raw=".utf8)
        private static let kQuota = Data("Quota info updated, ".utf8)
        private static let kDisabled = Data(" modes disabled".utf8)
        private static let kSmart = Data("Smart model selection enabled: ".utf8)
        private static let kLatency = Data("latencyMs=NoPII".utf8)

        private static func mightContainInterestingMarker(_ d: Data) -> Bool {
            if d.range(of: kLatency) != nil { return true }
            if d.range(of: kExec) != nil { return true }
            if d.range(of: kStream) != nil { return true }
            if d.range(of: kCompleted) != nil { return true }
            if d.range(of: kQuota) != nil { return true }
            if d.range(of: kDisabled) != nil { return true }
            if d.range(of: kSmart) != nil { return true }
            return false
        }

        func buildTelemetry() -> BridgeDiagnosticTelemetry {
            var out = BridgeDiagnosticTelemetry()
            out.logAvailable = !fileName.isEmpty
            out.latestLogFile = fileName.isEmpty ? nil : fileName
            out.toolCallTotal = toolCallTotal
            out.topTools = toolCounts
                .sorted { a, b in a.value != b.value ? a.value > b.value : a.key < b.key }
                .prefix(10)
                .map { ToolCountItem(name: $0.key, count: $0.value) }
            out.streamCount = streamDurations.count
            if !streamDurations.isEmpty {
                let avg = streamDurations.reduce(0, +) / Double(streamDurations.count)
                out.avgStreamSec = (avg * 10.0).rounded() / 10.0
                out.maxStreamSec = ((streamDurations.max() ?? 0) * 10.0).rounded() / 10.0
            }
            if !streamFrames.isEmpty {
                out.avgStreamFrames = streamFrames.reduce(0, +) / streamFrames.count
            }
            if !firstPacketSecs.isEmpty {
                let avgFp = firstPacketSecs.reduce(0, +) / Double(firstPacketSecs.count)
                out.avgFirstPacketSec = (avgFp * 1000.0).rounded() / 1000.0
            }
            out.lastStreamSec = lastStreamSec
            out.lastStreamFrames = lastStreamFrames
            out.lastStreamRawBytes = lastStreamRawBytes
            if !rpcLatencies.isEmpty {
                let recent = rpcLatencies.suffix(100)
                let avgRpc = recent.reduce(0, +) / Double(recent.count)
                out.avgRpcLatencyMs = avgRpc.rounded()
                out.rpcSampleCount = recent.count
            }
            out.overQuotaModes = overQuotaModes
            out.disabledModes = disabledModes
            out.smartModelSelection = smartModelSelection
            out.lastQuotaCheckAt = lastQuotaCheckAt
            return out
        }
    }

    private var diagCursor = DiagLogCursor()
    private var cachedDiagTelemetry = BridgeDiagnosticTelemetry()
    private var lastDiagCheckAt: TimeInterval = 0

    // Short-lived BridgeSnapshot cache so multi-view ticks (todayAll / popover / dashboard) share one computation
    private var cachedSnapshotSig: String = ""
    private var cachedSnapshotAt: TimeInterval = 0
    private var cachedSnapshot: BridgeSnapshot? = nil

    // Cached controls & tail logs (re-read only when directory / log mtime+size changes)
    private var cachedControlsSig: String = ""
    private var cachedControls: [BridgeControlItem] = []
    private var cachedLogSig: String = ""
    private var cachedLogs: [String] = []

    private static let activeStatuses: Set<String> = [
        "dispatching", "in_flight", "needs_attention", "captured_to_outbox", "direct_t3_sending",
    ]
    private static let slotStatuses: Set<String> = [
        "dispatching", "in_flight", "needs_attention",
    ]

    public init(paths: BridgePaths = .defaultHome()) {
        self.paths = paths
    }

    public func watchDirectories() -> [String] {
        guard paths.isInstalled else { return [] }
        return [paths.rootURL.path]
    }

    /// Cheap lock-only check for whether Bridge currently has active/queued tasks needing elapsed-time ticks.
    public func hasActiveWork() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let snap = cachedSnapshot, snap.installed else { return false }
        return snap.activeSlots > 0 || snap.queuedCount > 0 || snap.needsAttentionCount > 0
    }

    // MARK: - Snapshot

    public func snapshot(now: Date = Date()) -> BridgeSnapshot {
        return autoreleasepool {
            let nowTs = now.timeIntervalSince1970
            let nowStr = FastTimeFormat.localDateTime(nowTs)

            guard paths.isInstalled else {
                return BridgeSnapshot(
                    installed: false,
                    rootPath: paths.rootURL.path,
                    cliPath: paths.cliURL?.path,
                    statusSummary: "uninstalled",
                    health: nil,
                    config: BridgeConfigSnapshot(),
                    counts: BridgeQueueCounts(),
                    activeSlots: 0,
                    maxParallelTasks: 1,
                    queuedCount: 0,
                    needsAttentionCount: 0,
                    statusCounts: [:],
                    throughput: BridgeThroughputSummary(),
                    diagnostics: BridgeDiagnosticTelemetry(),
                    usageQuota: nil,
                    pairs: [],
                    scopeQuotas: [],
                    activeTasks: [],
                    recentTasks: [],
                    recentControls: [],
                    recentLogs: [],
                    updatedAt: nowStr
                )
            }

            let sig = computeSnapshotSignature(nowTs: nowTs)
            lock.lock()
            if let cached = cachedSnapshot,
               cachedSnapshotSig == sig,
               abs(nowTs - cachedSnapshotAt) < 1.8 {
                lock.unlock()
                return cached
            }
            lock.unlock()

            let snap = buildSnapshot(now: now, nowTs: nowTs, nowStr: nowStr)
            lock.lock()
            cachedSnapshotSig = sig
            cachedSnapshotAt = nowTs
            cachedSnapshot = snap
            lock.unlock()
            return snap
        }
    }

    private func computeSnapshotSignature(nowTs: TimeInterval) -> String {
        let root = paths.rootURL
        let h = Self.fileMtimeSize(root.appendingPathComponent(".daemon_health.json"))
        let l = Self.fileMtimeSize(root.appendingPathComponent("ledger.json"))
        let p = Self.fileMtimeSize(root.appendingPathComponent("pairs.json"))
        let c = Self.fileMtimeSize(root.appendingPathComponent("bridge_config.json"))
        let q = Self.fileMtimeSize(root.appendingPathComponent(".usage_quota.json"))
        let lg = Self.fileMtimeSize(root.appendingPathComponent("logs/bridge.log"))
        let ci = Self.fileMtime(root.appendingPathComponent("control/inbox"))
        let cf = Self.fileMtime(root.appendingPathComponent("control/in_flight"))
        let cd = Self.fileMtime(root.appendingPathComponent("control/done"))
        let secBucket = Int(nowTs / 2.0)
        return "\(h)|\(l)|\(p)|\(c)|\(q)|\(lg)|\(Int(ci))|\(Int(cf))|\(Int(cd))|\(secBucket)"
    }

    private func buildSnapshot(now: Date, nowTs: TimeInterval, nowStr: String) -> BridgeSnapshot {
        let health = readDaemonHealth(now: now)
        let config = readConfig()
        let counts = readQueueCounts()
        let pairsDict = readCachedPairs()
        let ledgerDict = readCachedLedger()

        let dispatches = (ledgerDict["dispatches"] as? [String: [String: Any]]) ?? [:]
        let tasks = (ledgerDict["tasks"] as? [String: [String: Any]]) ?? [:]

        // Single directory read for sent/payloads instead of N per-task fileExists syscalls
        let payloadsDir = paths.rootURL.appendingPathComponent("sent/payloads")
        let existingPayloadFiles = Set((try? FileManager.default.contentsOfDirectory(atPath: payloadsDir.path)) ?? [])

        // Build ownerScope lookup by pairId
        var scopeByPair: [String: String] = [:]
        var labelByPair: [String: String] = [:]
        for (pid, pObj) in pairsDict {
            scopeByPair[pid] = (pObj["ownerScope"] as? String) ?? "default"
            labelByPair[pid] = (pObj["label"] as? String) ?? ""
        }

        // Parse dispatches merged with delivery task records
        var allTaskItems: [BridgeTaskItem] = []
        allTaskItems.reserveCapacity(dispatches.count)
        var activeByPair: [String: (taskId: String, status: String)] = [:]
        var statusCounts: [String: Int] = [:]

        for (tid, dObj) in dispatches {
            let status = (dObj["status"] as? String) ?? "unknown"
            statusCounts[status, default: 0] += 1

            let pairId = (dObj["pairId"] as? String) ?? ""
            let tObj = tasks[tid]
            let receipt = tObj?["receipt"] as? [String: Any]
            let adapter = (dObj["adapter"] as? String) ?? (tObj?["adapter"] as? String) ?? "local"
            let title = (dObj["geminiTitle"] as? String) ?? labelByPair[pairId] ?? pairId
            let scope = scopeByPair[pairId] ?? "default"

            let createdAtRaw = (dObj["createdAt"] as? String) ?? ""
            let dispatchedAtRaw = dObj["dispatchedAt"] as? String
            let completedAtRaw = dObj["completedAt"] as? String
            let updatedAtRaw = (dObj["updatedAt"] as? String) ?? (tObj?["updatedAt"] as? String) ?? createdAtRaw

            let createdDate = Self.parseISO(createdAtRaw)
            let dispatchedDate = dispatchedAtRaw.flatMap { Self.parseISO($0) }
            let completedDate = completedAtRaw.flatMap { Self.parseISO($0) }
            let updatedDate = Self.parseISO(updatedAtRaw)

            let startRef = dispatchedDate ?? createdDate ?? now
            let endRef: Date
            if Self.activeStatuses.contains(status) || status == "queued" {
                endRef = now
            } else {
                endRef = completedDate ?? updatedDate ?? startRef
            }
            let elapsed = max(0, Int(endRef.timeIntervalSince(startRef)))

            let payloadRel = (tObj?["payloadRelPath"] as? String) ?? (receipt?["payloadRelPath"] as? String)
            let hasPayload: Bool
            if let rel = payloadRel, !rel.isEmpty {
                if rel.hasPrefix("sent/payloads/") {
                    hasPayload = existingPayloadFiles.contains(String(rel.dropFirst("sent/payloads/".count)))
                } else {
                    hasPayload = FileManager.default.fileExists(atPath: paths.rootURL.appendingPathComponent(rel).path)
                }
            } else {
                hasPayload = existingPayloadFiles.contains("\(tid).json")
            }

            let captureChannel = (tObj?["captureChannel"] as? String) ?? (receipt?["captureChannel"] as? String)
            let messageBytes = (tObj?["messageBytes"] as? NSNumber)?.intValue ?? (receipt?["messageBytes"] as? NSNumber)?.intValue
            let errorReason = (dObj["error"] as? String) ?? (dObj["reason"] as? String) ?? (tObj?["error"] as? String)
            let attentionEpisode = (dObj["attentionEpisode"] as? NSNumber)?.intValue ?? 0

            let item = BridgeTaskItem(
                taskId: tid,
                pairId: pairId,
                geminiTitle: title,
                ownerScope: scope,
                adapter: adapter,
                status: status,
                createdAt: Self.formatDisplayTimeFast(createdDate, fallback: createdAtRaw),
                dispatchedAt: dispatchedDate.map { FastTimeFormat.localDateTime($0.timeIntervalSince1970) },
                completedAt: completedDate.map { FastTimeFormat.localDateTime($0.timeIntervalSince1970) },
                updatedAt: Self.formatDisplayTimeFast(updatedDate, fallback: updatedAtRaw),
                elapsedSec: elapsed,
                captureChannel: captureChannel,
                messageBytes: messageBytes,
                hasPayload: hasPayload,
                errorReason: errorReason,
                attentionEpisode: attentionEpisode
            )
            allTaskItems.append(item)

            if Self.activeStatuses.contains(status) {
                if let existing = activeByPair[pairId] {
                    if status == "needs_attention" || existing.status != "needs_attention" {
                        activeByPair[pairId] = (tid, status)
                    }
                } else {
                    activeByPair[pairId] = (tid, status)
                }
            }
        }

        // Active + queued tasks sorted by priority (needs_attention > in_flight > dispatching > queued) then newest
        let activePriority: [String: Int] = [
            "needs_attention": 0,
            "in_flight": 1,
            "dispatching": 2,
            "captured_to_outbox": 3,
            "direct_t3_sending": 4,
            "queued": 5,
        ]
        let activeTasks = allTaskItems
            .filter { activePriority[$0.status] != nil }
            .sorted { a, b in
                let pa = activePriority[a.status] ?? 99
                let pb = activePriority[b.status] ?? 99
                if pa != pb { return pa < pb }
                return a.updatedAt > b.updatedAt
            }

        let recentTasks = allTaskItems
            .sorted { a, b in
                if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
                return a.taskId > b.taskId
            }
            .prefix(60)

        // Build pairs + per-scope quotas
        var pairItems: [BridgePairItem] = []
        var scopeAcc: [String: (enabled: Int, total: Int)] = [:]

        for (pid, pObj) in pairsDict {
            let adapter = (pObj["adapter"] as? String) ?? ((pObj["t3ThreadId"] as? String)?.isEmpty == false ? "t3" : "local")
            let route = (pObj["route"] as? String) ?? "gemini"
            let enabled = (pObj["enabled"] as? Bool) ?? true
            let effectiveRoute = Self.resolveEffectiveRoute(globalMode: config.globalMode, adapter: adapter, route: route, enabled: enabled)
            let ownerScope = (pObj["ownerScope"] as? String) ?? "default"
            let updatedRaw = (pObj["updatedAt"] as? String) ?? (pObj["createdAt"] as? String) ?? ""
            let updatedDate = Self.parseISO(updatedRaw)

            var acc = scopeAcc[ownerScope] ?? (0, 0)
            acc.total += 1
            if enabled { acc.enabled += 1 }
            scopeAcc[ownerScope] = acc

            let active = activeByPair[pid]
            pairItems.append(BridgePairItem(
                pairId: pid,
                label: (pObj["label"] as? String) ?? "",
                geminiTitle: (pObj["geminiTitle"] as? String) ?? pid,
                adapter: adapter,
                ownerScope: ownerScope,
                workspacePath: pObj["workspacePath"] as? String,
                route: route,
                effectiveRoute: effectiveRoute,
                replyMode: (pObj["replyMode"] as? String) ?? "auto",
                enabled: enabled,
                createdVia: (pObj["createdVia"] as? String) ?? "cli",
                inFlightTaskId: active?.taskId,
                inFlightStatus: active?.status,
                updatedAt: Self.formatDisplayTimeFast(updatedDate, fallback: updatedRaw)
            ))
        }

        pairItems.sort { a, b in
            let aBusy = a.inFlightTaskId != nil ? 0 : 1
            let bBusy = b.inFlightTaskId != nil ? 0 : 1
            if aBusy != bBusy { return aBusy < bBusy }
            if a.enabled != b.enabled { return a.enabled && !b.enabled }
            return a.pairId < b.pairId
        }

        let scopeQuotas = scopeAcc.map { scope, acc in
            BridgeScopeQuota(scope: scope, enabledCount: acc.enabled, totalCount: acc.total, limit: 10)
        }.sorted { a, b in
            if a.enabledCount != b.enabledCount { return a.enabledCount > b.enabledCount }
            return a.scope < b.scope
        }

        let activeSlots = allTaskItems.filter { Self.slotStatuses.contains($0.status) }.count
        let queuedCount = statusCounts["queued"] ?? 0
        let needsAttentionCount = statusCounts["needs_attention"] ?? 0

        let statusSummary: String
        if health == nil || health?.isStale == true {
            statusSummary = "offline"
        } else if needsAttentionCount > 0 {
            statusSummary = "attention"
        } else if health?.axTrusted == false || health?.geminiRunning == false || health?.geminiResponsive == false || health?.screenLocked == true {
            statusSummary = "degraded"
        } else {
            statusSummary = "healthy"
        }

        let recentControls = readRecentControlsCached()
        let recentLogs = readTailLinesCached(url: paths.rootURL.appendingPathComponent("logs/bridge.log"), maxBytes: 32_768, maxLines: 80)
        let throughput = computeThroughput(dispatches: dispatches, tasks: tasks, now: now)
        let diagnostics = readDiagnosticTelemetry(nowTs: nowTs)
        let usageQuota = readUsageQuota(now: now)

        return BridgeSnapshot(
            installed: true,
            rootPath: paths.rootURL.path,
            cliPath: paths.cliURL?.path,
            statusSummary: statusSummary,
            health: health,
            config: config,
            counts: counts,
            activeSlots: activeSlots,
            maxParallelTasks: config.maxParallelTasks,
            queuedCount: queuedCount,
            needsAttentionCount: needsAttentionCount,
            statusCounts: statusCounts,
            throughput: throughput,
            diagnostics: diagnostics,
            usageQuota: usageQuota,
            pairs: pairItems,
            scopeQuotas: scopeQuotas,
            activeTasks: activeTasks,
            recentTasks: Array(recentTasks),
            recentControls: recentControls,
            recentLogs: recentLogs,
            updatedAt: nowStr
        )
    }

    // MARK: - Active Alerts Integration

    public func activeAlerts(from snap: BridgeSnapshot, mutedIds: Set<String> = []) -> [AlertItem] {
        guard snap.installed else { return [] }
        var alerts: [AlertItem] = []

        // 1. Tasks waiting on user confirmation cards
        for task in snap.activeTasks where task.status == "needs_attention" {
            let aid = "bridge:attn:\(task.taskId)"
            if mutedIds.contains(aid) { continue }
            alerts.append(AlertItem(
                id: aid,
                severity: "critical",
                kind: "bridge_needs_attention",
                isActive: true,
                conversationId: "bridge:\(task.taskId)",
                title: task.geminiTitle,
                project: task.pairId,
                displayLabel: "Gemini Bridge · \(task.pairId)",
                source: "gemini-bridge",
                message: "Gemini 确认卡片等待人工处理",
                detail: "任务 \(task.taskId)（会话「\(task.geminiTitle)」）处于 needs_attention，请在 Gemini.app 中确认或拒绝后继续等待（切勿重发）。",
                timestamp: task.updatedAt
            ))
        }

        if let h = snap.health {
            if h.isStale {
                let aid = "bridge:daemon_stale"
                if !mutedIds.contains(aid) {
                    let ageStr = h.heartbeatAgeSec.map { "\($0)s 前" } ?? "未知"
                    alerts.append(AlertItem(
                        id: aid,
                        severity: "critical",
                        kind: "bridge_daemon_stale",
                        isActive: true,
                        conversationId: "bridge:daemon",
                        title: "Gemini Bridge 守护进程",
                        project: "gemini-task-bridge",
                        displayLabel: "Gemini Bridge",
                        source: "gemini-bridge",
                        message: "Bridge 守护进程心跳超时（上次扫描 \(ageStr)）",
                        detail: "LaunchAgent 可能已停止或阻塞，可在 Gemini Bridge 面板点击「重启服务」或执行 gemini-task-bridge doctor。",
                        timestamp: snap.updatedAt
                    ))
                }
            } else {
                if !h.axTrusted {
                    let aid = "bridge:ax_untrusted"
                    if !mutedIds.contains(aid) {
                        alerts.append(AlertItem(
                            id: aid,
                            severity: "critical",
                            kind: "bridge_ax_untrusted",
                            isActive: true,
                            conversationId: "bridge:daemon",
                            title: "macOS 辅助功能权限",
                            project: "gemini-task-bridge",
                            displayLabel: "Gemini Bridge",
                            source: "gemini-bridge",
                            message: "Bridge Daemon 缺少 Accessibility 权限",
                            detail: "请在「系统设置 → 隐私与安全性 → 辅助功能」中重新勾选 Python.app 并重启服务。",
                            timestamp: snap.updatedAt
                        ))
                    }
                }
                if !h.geminiRunning {
                    let aid = "bridge:gemini_not_running"
                    if !mutedIds.contains(aid) {
                        alerts.append(AlertItem(
                            id: aid,
                            severity: "warning",
                            kind: "bridge_gemini_not_running",
                            isActive: true,
                            conversationId: "bridge:daemon",
                            title: "Gemini.app",
                            project: "gemini-task-bridge",
                            displayLabel: "Gemini Bridge",
                            source: "gemini-bridge",
                            message: "Gemini.app 未运行",
                            detail: "打开 Gemini.app 并将主窗口保持在后台后，排队任务会自动恢复派发。",
                            timestamp: snap.updatedAt
                        ))
                    }
                } else if !h.geminiResponsive {
                    let aid = "bridge:gemini_frozen"
                    if !mutedIds.contains(aid) {
                        alerts.append(AlertItem(
                            id: aid,
                            severity: "critical",
                            kind: "bridge_gemini_frozen",
                            isActive: true,
                            conversationId: "bridge:daemon",
                            title: "Gemini.app 窗口无响应",
                            project: "gemini-task-bridge",
                            displayLabel: "Gemini Bridge",
                            source: "gemini-bridge",
                            message: "Gemini.app 窗口无响应（已暂停派发）",
                            detail: "建议强制退出并重新打开 Gemini.app（pkill -x Gemini && open -a Gemini），排队任务会自动继续。",
                            timestamp: snap.updatedAt
                        ))
                    }
                }
                if h.screenLocked && (snap.activeSlots > 0 || snap.queuedCount > 0) {
                    let aid = "bridge:screen_locked"
                    if !mutedIds.contains(aid) {
                        alerts.append(AlertItem(
                            id: aid,
                            severity: "warning",
                            kind: "bridge_screen_locked",
                            isActive: true,
                            conversationId: "bridge:daemon",
                            title: "macOS 锁屏暂停",
                            project: "gemini-task-bridge",
                            displayLabel: "Gemini Bridge",
                            source: "gemini-bridge",
                            message: "锁屏中，\(snap.activeSlots + snap.queuedCount) 个任务等待恢复",
                            detail: "建议在 Gemini.app → 设置 → 任务 中开启「让此 Mac 保持唤醒状态以运行任务」。",
                            timestamp: snap.updatedAt
                        ))
                    }
                }
            }
        } else {
            let aid = "bridge:no_health"
            if !mutedIds.contains(aid) {
                alerts.append(AlertItem(
                    id: aid,
                    severity: "warning",
                    kind: "bridge_daemon_stale",
                    isActive: true,
                    conversationId: "bridge:daemon",
                    title: "Gemini Bridge 守护进程",
                    project: "gemini-task-bridge",
                    displayLabel: "Gemini Bridge",
                    source: "gemini-bridge",
                    message: "未检测到 Bridge Daemon 心跳文件",
                    detail: "请检查 LaunchAgent 服务状态或在 Gemini Bridge 面板点击「重启服务」。",
                    timestamp: snap.updatedAt
                ))
            }
        }

        if snap.diagnostics.overQuotaModes > 0 {
            let aid = "bridge:over_quota"
            if !mutedIds.contains(aid) {
                alerts.append(AlertItem(
                    id: aid,
                    severity: "warning",
                    kind: "bridge_over_quota",
                    isActive: true,
                    conversationId: "bridge:daemon",
                    title: "Gemini.app 模型配额告警",
                    project: "gemini-task-bridge",
                    displayLabel: "Gemini Bridge",
                    source: "gemini-bridge",
                    message: "Gemini.app 有 \(snap.diagnostics.overQuotaModes) 个模式超出配额",
                    detail: "诊断日志检测到 over quota（禁用模式数：\(snap.diagnostics.disabledModes)），可能需要切换档位或等待配额重置。",
                    timestamp: snap.diagnostics.lastQuotaCheckAt ?? snap.updatedAt
                ))
            }
        }

        return alerts
    }

    // MARK: - Task Detail (Read Payload)

    public func taskDetail(taskId: String, now: Date = Date()) -> BridgeTaskDetail? {
        guard Self.isSafeIdentifier(taskId) else { return nil }
        let snap = snapshot(now: now)
        let taskItem = snap.recentTasks.first { $0.taskId == taskId } ?? snap.activeTasks.first { $0.taskId == taskId }

        let candidates = [
            paths.rootURL.appendingPathComponent("sent/payloads/\(taskId).json"),
            paths.rootURL.appendingPathComponent("outbox/\(taskId).json"),
            paths.rootURL.appendingPathComponent("sent/\(taskId).json"),
        ]
        var message = ""
        var msgBytes = taskItem?.messageBytes ?? 0
        var captureChannel = taskItem?.captureChannel

        for url in candidates {
            if let dict = readJSONObject(url: url, maxBytes: 1_048_576) {
                if let m = dict["message"] as? String {
                    message = m
                    msgBytes = (dict["messageBytes"] as? NSNumber)?.intValue ?? m.utf8.count
                }
                if captureChannel == nil, let ch = dict["captureChannel"] as? String {
                    captureChannel = ch
                }
                break
            }
        }

        guard let item = taskItem else {
            if message.isEmpty { return nil }
            return BridgeTaskDetail(
                taskId: taskId,
                pairId: "-",
                geminiTitle: taskId,
                ownerScope: "default",
                status: "completed",
                captureChannel: captureChannel,
                createdAt: "",
                dispatchedAt: nil,
                completedAt: nil,
                elapsedSec: 0,
                message: message,
                messageBytes: msgBytes,
                errorReason: nil
            )
        }

        return BridgeTaskDetail(
            taskId: item.taskId,
            pairId: item.pairId,
            geminiTitle: item.geminiTitle,
            ownerScope: item.ownerScope,
            status: item.status,
            captureChannel: captureChannel,
            createdAt: item.createdAt,
            dispatchedAt: item.dispatchedAt,
            completedAt: item.completedAt,
            elapsedSec: item.elapsedSec,
            message: message,
            messageBytes: msgBytes,
            errorReason: item.errorReason
        )
    }

    // MARK: - Safe Actions (CLI + Locked Config Update)

    public func runCLI(_ args: [String], timeoutSec: TimeInterval = 20.0) -> (exitCode: Int32, stdout: String, stderr: String) {
        guard let cli = paths.cliURL, FileManager.default.isExecutableFile(atPath: cli.path) else {
            return (127, "", "未找到 gemini-task-bridge 可执行文件（~/.local/bin/gemini-task-bridge）")
        }
        let proc = Process()
        proc.executableURL = cli
        proc.arguments = ["--root", paths.rootURL.path] + args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
        } catch {
            return (1, "", error.localizedDescription)
        }

        let deadline = Date().addingTimeInterval(timeoutSec)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            proc.terminate()
            return (124, "", "CLI 执行超时（>\(Int(timeoutSec))s）")
        }

        let outStr = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (proc.terminationStatus, outStr.trimmingCharacters(in: .whitespacesAndNewlines), errStr.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public func restartService() -> BridgeActionResult {
        let res = runCLI(["service", "restart"], timeoutSec: 25.0)
        return BridgeActionResult(
            ok: res.exitCode == 0,
            action: "restartService",
            message: res.exitCode == 0 ? "已重启 Bridge LaunchAgent 服务" : "重启服务失败：\(res.stderr.isEmpty ? res.stdout : res.stderr)",
            output: res.stdout.isEmpty ? res.stderr : res.stdout
        )
    }

    public func runDoctor() -> BridgeActionResult {
        let res = runCLI(["doctor", "--json"], timeoutSec: 15.0)
        let raw = res.stdout.isEmpty ? res.stderr : res.stdout
        return BridgeActionResult(
            ok: res.exitCode == 0,
            action: "runDoctor",
            message: res.exitCode == 0 ? "Doctor 体检通过（ready: true）" : "Doctor 检测到阻塞项，请查看诊断详情",
            output: raw
        )
    }

    public func setGlobalMode(_ mode: String) -> BridgeActionResult {
        guard ["hybrid", "t3-all", "gemini-all"].contains(mode) else {
            return BridgeActionResult(ok: false, action: "setGlobalMode", message: "无效模式：\(mode)", output: nil)
        }
        let res = runCLI(["mode", mode], timeoutSec: 15.0)
        return BridgeActionResult(
            ok: res.exitCode == 0,
            action: "setGlobalMode",
            message: res.exitCode == 0 ? "已切换全局模式为 \(mode)" : "切换模式失败：\(res.stderr.isEmpty ? res.stdout : res.stderr)",
            output: res.stdout.isEmpty ? res.stderr : res.stdout
        )
    }

    public func removePair(pairId: String) -> BridgeActionResult {
        guard Self.isSafeIdentifier(pairId) else {
            return BridgeActionResult(ok: false, action: "removePair", message: "非法的 pairId", output: nil)
        }
        let res = runCLI(["pair", "remove", pairId], timeoutSec: 15.0)
        return BridgeActionResult(
            ok: res.exitCode == 0,
            action: "removePair",
            message: res.exitCode == 0 ? "已移除配对 \(pairId)" : "移除配对失败：\(res.stderr.isEmpty ? res.stdout : res.stderr)",
            output: res.stdout.isEmpty ? res.stderr : res.stdout
        )
    }

    public static func parseRefreshUsageQuotaResult(exitCode: Int32, stdout: String, stderr: String) -> BridgeActionResult {
        let raw = stdout.isEmpty ? stderr : stdout
        if exitCode == 0 {
            return BridgeActionResult(ok: true, action: "refreshUsageQuota", message: "已刷新 Gemini.app 用量限额", output: nil)
        }
        var jsonObj: [String: Any]? = nil
        if let data = raw.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            jsonObj = parsed
        }
        let status = (jsonObj?["status"] as? String) ?? ""
        let reason = (jsonObj?["reason"] as? String) ?? ""
        let errorCode = (jsonObj?["error"] as? String) ?? ""
        let activeTasks = (jsonObj?["activeTasks"] as? Int) ?? 0

        if status == "pending" {
            if reason == "tasks_in_flight" || activeTasks > 0 {
                let cntPart = activeTasks > 0 ? "\(activeTasks) 个" : ""
                return BridgeActionResult(
                    ok: false,
                    action: "refreshUsageQuota",
                    message: "当前有 \(cntPart) Bridge 任务运行中，刷新已排队等待空闲自动执行（或手动打开 Gemini 设置 → 用量限额 静默同步）",
                    output: nil
                )
            }
            return BridgeActionResult(
                ok: false,
                action: "refreshUsageQuota",
                message: "Gemini.app 正忙或位于前台，刷新已排队等待空闲自动执行（或手动打开 Gemini 设置 → 用量限额 静默同步）",
                output: nil
            )
        }
        if errorCode == "gemini_in_use" || raw.contains("gemini_in_use") {
            return BridgeActionResult(ok: false, action: "refreshUsageQuota", message: "Gemini.app 正在前台使用中，已跳过刷新以免打断操作", output: nil)
        }
        if errorCode == "usage_quota_parse_failed" || raw.contains("usage_quota_parse_failed") {
            return BridgeActionResult(ok: false, action: "refreshUsageQuota", message: "未能从 Gemini.app 设置窗解析到用量限额（可手动打开 Gemini 设置 → 用量限额 静默同步）", output: raw)
        }
        if raw.contains("invalid choice: 'quota'") {
            return BridgeActionResult(ok: false, action: "refreshUsageQuota", message: "本机 gemini-task-bridge 版本较旧，请先在设置页点击「升级 Bridge」", output: raw)
        }
        return BridgeActionResult(ok: false, action: "refreshUsageQuota", message: "刷新额度失败（可手动打开 Gemini 设置 → 用量限额 自动静默采集）", output: raw)
    }

    public func refreshUsageQuota(force: Bool = false) -> BridgeActionResult {
        var cliArgs = ["quota", "--refresh", "--wait", "20", "--json"]
        if force { cliArgs.append("--force") }
        let res = runCLI(cliArgs, timeoutSec: 25.0)
        return Self.parseRefreshUsageQuotaResult(exitCode: res.exitCode, stdout: res.stdout, stderr: res.stderr)
    }

    // MARK: - Transparent 3-Step Guided Setup & Host Registration

    public func setupStatus(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> BridgeSetupStatus {
        let fm = FileManager.default
        let resolvedCLI: URL? = {
            if let c = paths.cliURL, fm.isExecutableFile(atPath: c.path) { return c }
            let primary = home.appendingPathComponent(".local/bin/gemini-task-bridge")
            if fm.isExecutableFile(atPath: primary.path) { return primary }
            let legacy = home.appendingPathComponent(".local/bin/t3-gemini-bridge")
            if fm.isExecutableFile(atPath: legacy.path) { return legacy }
            return nil
        }()
        let cliPathStr = resolvedCLI?.path ?? home.appendingPathComponent(".local/bin/gemini-task-bridge").path
        let resolvedSrc = resolveSourceRepoDir(home: home)
        let srcDir = resolvedSrc.path
        let detectedOrigin = Self.detectGitOriginURL(repoDir: resolvedSrc)
        let defaultRepo = detectedOrigin ?? "https://github.com/xsj0413abc-ui/gemini-task-bridge.git"
        let localVersion = readDaemonHealth(now: Date())?.bridgeVersion
        let canonicalSkillFile = resolveSkillFileURL(home: home)

        var doctorReady = false
        var doctorStage = resolvedCLI == nil ? "not_installed" : "daemon"
        var doctorNext: String? = resolvedCLI == nil ? "点击 Step 1 安装 gemini-task-bridge CLI 与后台服务" : nil
        var tccPy: String? = nil
        var tccApp: String? = nil

        if let cli = resolvedCLI {
            let res = Self.runExecutable(cli.path, args: ["--root", paths.rootURL.path, "doctor", "--json"], timeoutSec: 10.0)
            let raw = res.stdout.isEmpty ? res.stderr : res.stdout
            if let data = raw.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                doctorReady = (obj["ready"] as? Bool) ?? false
                doctorStage = (obj["stage"] as? String) ?? (doctorReady ? "ok" : "daemon")
                doctorNext = obj["next"] as? String
                if let agent = obj["agent"] as? [String: Any],
                   let py = agent["pythonExecutable"] as? String, !py.isEmpty {
                    tccPy = py
                    tccApp = Self.enclosingAppBundlePath(for: py) ?? py
                } else if let py = obj["tccPythonExecutable"] as? String, !py.isEmpty {
                    tccPy = py
                    tccApp = Self.enclosingAppBundlePath(for: py) ?? py
                }
            }
        }

        // Detect hosts (MCP + Skill dual detection, read-only)
        let claudeConfig = home.appendingPathComponent(".claude.json")
        let claudeSkill = home.appendingPathComponent(".claude/skills/gemini-task-bridge")
        let claudeDetected = fm.fileExists(atPath: home.appendingPathComponent(".claude").path) || Self.findInPath("claude") != nil
        let claudeConfigured = (try? String(contentsOf: claudeConfig, encoding: .utf8))?.contains("gemini-task-bridge") ?? false
        let claudeSkillOk = fm.fileExists(atPath: claudeSkill.appendingPathComponent("SKILL.md").path)

        let codexConfig = home.appendingPathComponent(".codex/config.toml")
        let codexSkill = home.appendingPathComponent(".codex/skills/gemini-task-bridge")
        let codexDetected = fm.fileExists(atPath: home.appendingPathComponent(".codex").path) || Self.findInPath("codex") != nil
        let codexConfigured = (try? String(contentsOf: codexConfig, encoding: .utf8))?.contains("gemini-task-bridge") ?? false
        let codexSkillOk = fm.fileExists(atPath: codexSkill.appendingPathComponent("SKILL.md").path)

        let agyConfig = home.appendingPathComponent(".gemini/config/mcp_config.json")
        let agySkill = home.appendingPathComponent(".gemini/config/skills/gemini-task-bridge")
        let agyDetected = fm.fileExists(atPath: home.appendingPathComponent(".gemini/config").path) || fm.fileExists(atPath: "/Applications/Antigravity.app")
        let agyConfigured = (try? String(contentsOf: agyConfig, encoding: .utf8))?.contains("gemini-task-bridge") ?? false
        let agySkillOk = fm.fileExists(atPath: agySkill.appendingPathComponent("SKILL.md").path)

        let hosts: [BridgeSetupHost] = [
            BridgeSetupHost(
                id: "antigravity",
                name: "Antigravity",
                detected: agyDetected,
                configured: agyConfigured,
                skillConfigured: agySkillOk,
                configPath: agyConfig.path,
                skillPath: agySkill.path,
                registerCommand: "# 在 ~/.gemini/config/mcp_config.json 的 mcpServers 中合并 gemini-task-bridge，并将 Skill 软链至 ~/.gemini/config/skills/gemini-task-bridge"
            ),
            BridgeSetupHost(
                id: "claude-code",
                name: "Claude Code",
                detected: claudeDetected,
                configured: claudeConfigured,
                skillConfigured: claudeSkillOk,
                configPath: claudeConfig.path,
                skillPath: claudeSkill.path,
                registerCommand: #"env -u CLAUDE_CONFIG_DIR claude mcp add --transport stdio --scope user gemini-task-bridge -- "\#(cliPathStr)" mcp --scope claude-code"#
            ),
            BridgeSetupHost(
                id: "codex",
                name: "Codex",
                detected: codexDetected,
                configured: codexConfigured,
                skillConfigured: codexSkillOk,
                configPath: codexConfig.path,
                skillPath: codexSkill.path,
                registerCommand: #"codex mcp add gemini-task-bridge -- "\#(cliPathStr)" mcp --scope codex"#
            ),
        ]

        return BridgeSetupStatus(
            installed: resolvedCLI != nil && paths.isInstalled,
            cliPath: resolvedCLI?.path,
            rootPath: paths.rootURL.path,
            sourceDir: srcDir,
            defaultRepoUrl: defaultRepo,
            localVersion: localVersion,
            skillPath: canonicalSkillFile?.path,
            doctorReady: doctorReady,
            doctorStage: doctorStage,
            doctorNext: doctorNext,
            tccPythonPath: tccPy,
            tccAppPath: tccApp,
            hosts: hosts
        )
    }

    public func checkBridgeUpdate(
        repoUrl rawUrl: String,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> BridgeUpdateInfo {
        let resolvedSrc = resolveSourceRepoDir(home: home)
        let fallbackOrigin = Self.detectGitOriginURL(repoDir: resolvedSrc) ?? "https://github.com/xsj0413abc-ui/gemini-task-bridge.git"
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let repoUrl = trimmed.isEmpty ? fallbackOrigin : trimmed
        let localVer = readDaemonHealth(now: Date())?.bridgeVersion ?? "0.0.0"

        guard Self.isSafeGitHubRepoURL(repoUrl),
              let (owner, repo) = Self.parseGitHubOwnerRepo(repoUrl) else {
            return BridgeUpdateInfo(
                ok: false,
                repoUrl: repoUrl,
                localVersion: localVer,
                remoteVersion: nil,
                updateAvailable: false,
                changelogPreview: "",
                error: "无效的 GitHub 仓库地址"
            )
        }

        let rawURLStr = "https://raw.githubusercontent.com/\(owner)/\(repo)/main/CHANGELOG.md"
        guard let url = URL(string: rawURLStr) else {
            return BridgeUpdateInfo(ok: false, repoUrl: repoUrl, localVersion: localVer, remoteVersion: nil, updateAvailable: false, changelogPreview: "", error: "URL 构造失败")
        }

        let sem = DispatchSemaphore(value: 0)
        var fetchedText: String? = nil
        var fetchErr: String? = nil
        var req = URLRequest(url: url, timeoutInterval: 8.0)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: req) { data, resp, err in
            defer { sem.signal() }
            if let err = err {
                fetchErr = err.localizedDescription
                return
            }
            if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                fetchErr = "HTTP \(http.statusCode)"
                return
            }
            if let data = data, let text = String(data: data, encoding: .utf8) {
                fetchedText = text
            }
        }.resume()
        _ = sem.wait(timeout: .now() + 9.0)

        guard let changelog = fetchedText else {
            return BridgeUpdateInfo(
                ok: false,
                repoUrl: repoUrl,
                localVersion: localVer,
                remoteVersion: nil,
                updateAvailable: false,
                changelogPreview: "",
                error: fetchErr ?? "请求远端 CHANGELOG 超时"
            )
        }

        let parsed = Self.parseChangelogTopRelease(changelog)
        let avail = parsed.version.map { Self.compareSemver($0, localVer) > 0 } ?? false
        return BridgeUpdateInfo(
            ok: true,
            repoUrl: repoUrl,
            localVersion: localVer,
            remoteVersion: parsed.version,
            updateAvailable: avail,
            changelogPreview: parsed.preview,
            error: nil
        )
    }

    public func readSkillDocument(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> BridgeSkillDocument {
        let fm = FileManager.default
        guard let url = resolveSkillFileURL(home: home), fm.fileExists(atPath: url.path) else {
            let fallback = resolveSourceRepoDir(home: home).appendingPathComponent("skills/gemini-task-bridge/SKILL.md")
            return BridgeSkillDocument(exists: false, path: fallback.path, version: nil, isGitTracked: false, hasBackup: false, content: "")
        }
        let content = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let ver = Self.extractSkillFrontmatterVersion(content)
        let resolvedDir = url.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let isGit = fm.fileExists(atPath: resolvedDir.appendingPathComponent(".git").path)
        let hasBak = latestSkillBackupURL(for: url) != nil
        return BridgeSkillDocument(
            exists: true,
            path: url.resolvingSymlinksInPath().path,
            version: ver,
            isGitTracked: isGit,
            hasBackup: hasBak,
            content: content
        )
    }

    public func saveSkillDocument(
        content: String,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> BridgeActionResult {
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return BridgeActionResult(ok: false, action: "bridgeSaveSkill", message: "SKILL.md 内容不能为空", output: nil)
        }
        guard let url = resolveSkillFileURL(home: home) else {
            return BridgeActionResult(ok: false, action: "bridgeSaveSkill", message: "未找到已安装的 SKILL.md，请先完成 Step 1 安装", output: nil)
        }
        let target = url.resolvingSymlinksInPath()
        let fm = FileManager.default
        let stampFmt = DateFormatter()
        stampFmt.dateFormat = "yyyyMMdd-HHmmss"
        let bakURL = URL(fileURLWithPath: target.path + ".bak.\(stampFmt.string(from: Date()))")
        if fm.fileExists(atPath: target.path) {
            try? fm.copyItem(at: target, to: bakURL)
        }
        do {
            try content.write(to: target, atomically: true, encoding: .utf8)
            return BridgeActionResult(
                ok: true,
                action: "bridgeSaveSkill",
                message: "已保存 SKILL.md（自动备份至 \(bakURL.lastPathComponent)），所有软链宿主新开会话即生效",
                output: target.path
            )
        } catch {
            return BridgeActionResult(ok: false, action: "bridgeSaveSkill", message: "保存失败：\(error.localizedDescription)", output: nil)
        }
    }

    public func restoreSkillDocument(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> BridgeActionResult {
        guard let url = resolveSkillFileURL(home: home) else {
            return BridgeActionResult(ok: false, action: "bridgeRestoreSkill", message: "未找到 SKILL.md", output: nil)
        }
        let target = url.resolvingSymlinksInPath()
        let fm = FileManager.default
        let repoRoot = target.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        if fm.fileExists(atPath: repoRoot.appendingPathComponent(".git").path) {
            let res = Self.runExecutable("/usr/bin/git", args: ["-C", repoRoot.path, "checkout", "--", "skills/gemini-task-bridge/SKILL.md"], timeoutSec: 15.0)
            if res.exitCode == 0 {
                return BridgeActionResult(ok: true, action: "bridgeRestoreSkill", message: "已从 Git 仓库还原默认 SKILL.md", output: target.path)
            }
        }
        if let bak = latestSkillBackupURL(for: target) {
            do {
                let data = try Data(contentsOf: bak)
                try data.write(to: target, options: .atomic)
                return BridgeActionResult(ok: true, action: "bridgeRestoreSkill", message: "已从备份 \(bak.lastPathComponent) 还原 SKILL.md", output: target.path)
            } catch {
                return BridgeActionResult(ok: false, action: "bridgeRestoreSkill", message: "还原失败：\(error.localizedDescription)", output: nil)
            }
        }
        return BridgeActionResult(ok: false, action: "bridgeRestoreSkill", message: "未找到可用的 Git 仓库或历史备份文件", output: nil)
    }

    public func installSkillForHost(
        hostId: String,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> (ok: Bool, detail: String) {
        let fm = FileManager.default
        let srcSkill = resolveSourceRepoDir(home: home).appendingPathComponent("skills/gemini-task-bridge")
        guard fm.fileExists(atPath: srcSkill.appendingPathComponent("SKILL.md").path) else {
            return (false, "未找到源码中的 skills/gemini-task-bridge 目录")
        }
        let resolvedSrcPath = srcSkill.resolvingSymlinksInPath().path
        let stamp = Int(Date().timeIntervalSince1970)
        var backupNotes: [String] = []

        // 1. Ensure canonical ~/.agents/skills/gemini-task-bridge symlink points to srcSkill
        let canonicalParent = home.appendingPathComponent(".agents/skills")
        let canonicalLink = canonicalParent.appendingPathComponent("gemini-task-bridge")
        try? fm.createDirectory(at: canonicalParent, withIntermediateDirectories: true)
        if let attrs = try? fm.attributesOfItem(atPath: canonicalLink.path) {
            let isSym = (attrs[.type] as? FileAttributeType) == .typeSymbolicLink
            let resolvedCanonical = canonicalLink.resolvingSymlinksInPath().path
            if resolvedCanonical != resolvedSrcPath {
                if isSym {
                    try? fm.removeItem(at: canonicalLink)
                } else {
                    var bak = URL(fileURLWithPath: canonicalLink.path + ".bak.\(stamp)")
                    if fm.fileExists(atPath: bak.path) {
                        bak = URL(fileURLWithPath: canonicalLink.path + ".bak.\(stamp).\(Int.random(in: 100...999))")
                    }
                    do {
                        try fm.moveItem(at: canonicalLink, to: bak)
                        backupNotes.append("原共享目录已备份至 \(bak.lastPathComponent)")
                    } catch {
                        return (false, "备份旧共享 Skill 目录失败：\(error.localizedDescription)")
                    }
                }
                do {
                    try fm.createSymbolicLink(atPath: canonicalLink.path, withDestinationPath: srcSkill.path)
                } catch {
                    return (false, "创建共享 Skill 软链失败：\(error.localizedDescription)")
                }
            }
        } else {
            do {
                try fm.createSymbolicLink(atPath: canonicalLink.path, withDestinationPath: srcSkill.path)
            } catch {
                return (false, "创建共享 Skill 软链失败：\(error.localizedDescription)")
            }
        }

        // 2. Link host-specific skill dir to canonical ~/.agents/skills/gemini-task-bridge
        let hostLink: URL
        switch hostId {
        case "antigravity":
            hostLink = home.appendingPathComponent(".gemini/config/skills/gemini-task-bridge")
        case "claude-code":
            hostLink = home.appendingPathComponent(".claude/skills/gemini-task-bridge")
        case "codex":
            hostLink = home.appendingPathComponent(".codex/skills/gemini-task-bridge")
        default:
            return (false, "未知宿主 \(hostId)")
        }

        try? fm.createDirectory(at: hostLink.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let attrs = try? fm.attributesOfItem(atPath: hostLink.path) {
            let isSym = (attrs[.type] as? FileAttributeType) == .typeSymbolicLink
            if isSym {
                try? fm.removeItem(at: hostLink)
            } else {
                var bak = URL(fileURLWithPath: hostLink.path + ".bak.\(stamp)")
                if fm.fileExists(atPath: bak.path) {
                    bak = URL(fileURLWithPath: hostLink.path + ".bak.\(stamp).\(Int.random(in: 100...999))")
                }
                do {
                    try fm.moveItem(at: hostLink, to: bak)
                    backupNotes.append("原宿主目录已备份至 \(bak.lastPathComponent)")
                } catch {
                    return (false, "备份旧宿主 Skill 目录失败：\(error.localizedDescription)")
                }
            }
        }
        do {
            try fm.createSymbolicLink(atPath: hostLink.path, withDestinationPath: canonicalLink.path)
            let note = backupNotes.isEmpty ? "" : "（\(backupNotes.joined(separator: "；"))）"
            return (true, "Skill 已软链至 \(hostLink.path)\(note)")
        } catch {
            return (false, "Skill 软链失败：\(error.localizedDescription)")
        }
    }

    public func syncSkillOnly(
        hostId: String,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> BridgeActionResult {
        let hostNames: [String: String] = [
            "antigravity": "Antigravity",
            "claude-code": "Claude Code",
            "codex": "Codex",
        ]
        let fm = FileManager.default
        let targets: [String]
        if hostId == "all" {
            var detected: [String] = []
            if fm.fileExists(atPath: home.appendingPathComponent(".gemini/config").path) || fm.fileExists(atPath: "/Applications/Antigravity.app") {
                detected.append("antigravity")
            }
            if fm.fileExists(atPath: home.appendingPathComponent(".claude").path) || Self.findInPath("claude") != nil {
                detected.append("claude-code")
            }
            if fm.fileExists(atPath: home.appendingPathComponent(".codex").path) || Self.findInPath("codex") != nil {
                detected.append("codex")
            }
            targets = detected.isEmpty ? ["antigravity", "claude-code", "codex"] : detected
        } else {
            targets = [hostId]
        }

        var okNames: [String] = []
        var details: [String] = []
        var anyFail = false
        for tid in targets {
            let res = installSkillForHost(hostId: tid, home: home)
            let name = hostNames[tid] ?? tid
            details.append("[\(name)] \(res.detail)")
            if res.ok {
                okNames.append(name)
            } else {
                anyFail = true
            }
        }

        let ver = readSkillDocument(home: home).version
        let verTag = ver.map { " v\($0)" } ?? ""
        if anyFail {
            return BridgeActionResult(
                ok: false,
                action: "bridgeSyncSkill",
                message: "部分宿主 Skill 同步失败（已成功：\(okNames.isEmpty ? "无" : okNames.joined(separator: " / "))）",
                output: details.joined(separator: "\n")
            )
        }
        return BridgeActionResult(
            ok: true,
            action: "bridgeSyncSkill",
            message: "\(okNames.joined(separator: " / ")) Skill 已同步至最新\(verTag)（未修改 MCP 配置）",
            output: details.joined(separator: "\n")
        )
    }

    private func resolveSourceRepoDir(home: URL) -> URL {
        let fm = FileManager.default
        let symlinkCandidates = [
            home.appendingPathComponent(".agents/skills/gemini-task-bridge"),
            home.appendingPathComponent(".gemini/config/skills/gemini-task-bridge"),
            home.appendingPathComponent(".claude/skills/gemini-task-bridge"),
            home.appendingPathComponent(".codex/skills/gemini-task-bridge"),
        ]
        for cand in symlinkCandidates {
            let resolved = cand.resolvingSymlinksInPath()
            if fm.fileExists(atPath: resolved.appendingPathComponent("SKILL.md").path) {
                let repoCandidate = resolved.deletingLastPathComponent().deletingLastPathComponent()
                if fm.fileExists(atPath: repoCandidate.appendingPathComponent("skills/gemini-task-bridge/scripts/install.sh").path) {
                    return repoCandidate
                }
            }
        }
        return home.appendingPathComponent(".local/share/gemini-task-bridge-src")
    }

    private func resolveSkillFileURL(home: URL) -> URL? {
        let fm = FileManager.default
        let candidates = [
            home.appendingPathComponent(".agents/skills/gemini-task-bridge/SKILL.md"),
            home.appendingPathComponent(".gemini/config/skills/gemini-task-bridge/SKILL.md"),
            home.appendingPathComponent(".claude/skills/gemini-task-bridge/SKILL.md"),
            home.appendingPathComponent(".codex/skills/gemini-task-bridge/SKILL.md"),
            resolveSourceRepoDir(home: home).appendingPathComponent("skills/gemini-task-bridge/SKILL.md"),
        ]
        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    private func latestSkillBackupURL(for skillURL: URL) -> URL? {
        let target = skillURL.resolvingSymlinksInPath()
        let dir = target.deletingLastPathComponent()
        let prefix = target.lastPathComponent + ".bak."
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return nil }
        guard let newest = items.filter({ $0.hasPrefix(prefix) }).sorted().last else { return nil }
        return dir.appendingPathComponent(newest)
    }

    private static func detectGitOriginURL(repoDir: URL) -> String? {
        guard FileManager.default.fileExists(atPath: repoDir.appendingPathComponent(".git").path) else { return nil }
        let res = runExecutable("/usr/bin/git", args: ["-C", repoDir.path, "remote", "get-url", "origin"], timeoutSec: 5.0)
        guard res.exitCode == 0, !res.stdout.isEmpty else { return nil }
        let url = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return isSafeGitHubRepoURL(url) ? url : nil
    }

    public static func parseGitHubOwnerRepo(_ url: String) -> (owner: String, repo: String)? {
        guard let range = url.range(of: "https://github.com/") else { return nil }
        let tail = String(url[range.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let parts = tail.split(separator: "/").map(String.init)
        guard parts.count == 2 else { return nil }
        let repo = parts[1].hasSuffix(".git") ? String(parts[1].dropLast(4)) : parts[1]
        return (parts[0], repo)
    }

    public static func parseChangelogTopRelease(_ markdown: String) -> (version: String?, preview: String) {
        let lines = markdown.components(separatedBy: .newlines)
        var version: String? = nil
        var body: [String] = []
        var collecting = false
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("## ") {
                if collecting { break }
                let head = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                if let m = head.range(of: #"\d+\.\d+\.\d+"#, options: .regularExpression) {
                    version = String(head[m])
                    collecting = true
                    body.append(trimmed)
                }
            } else if collecting {
                body.append(line)
                if body.count >= 18 { break }
            }
        }
        return (version, body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public static func compareSemver(_ a: String, _ b: String) -> Int {
        let pa = a.split(separator: ".").compactMap { Int($0) }
        let pb = b.split(separator: ".").compactMap { Int($0) }
        let n = max(pa.count, pb.count)
        for i in 0..<n {
            let va = i < pa.count ? pa[i] : 0
            let vb = i < pb.count ? pb[i] : 0
            if va != vb { return va > vb ? 1 : -1 }
        }
        return 0
    }

    private static func extractSkillFrontmatterVersion(_ content: String) -> String? {
        for line in content.components(separatedBy: .newlines).prefix(20) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("version:") {
                return t.dropFirst(8).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            }
        }
        return nil
    }

    public func installOrUpgrade(
        repoUrl rawUrl: String,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> BridgeActionResult {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let repoUrl = trimmed.isEmpty ? "https://github.com/xsj0413abc-ui/gemini-task-bridge.git" : trimmed
        guard Self.isSafeGitHubRepoURL(repoUrl) else {
            return BridgeActionResult(ok: false, action: "bridgeInstall", message: "仅允许标准的 https://github.com/<owner>/<repo> 地址", output: nil)
        }

        let srcURL = resolveSourceRepoDir(home: home)
        let fm = FileManager.default
        var logLines: [String] = []

        if fm.fileExists(atPath: srcURL.appendingPathComponent(".git").path) {
            logLines.append("$ git -C \(srcURL.path) pull --ff-only")
            let pullRes = Self.runExecutable("/usr/bin/git", args: ["-C", srcURL.path, "pull", "--ff-only"], timeoutSec: 60.0)
            if !pullRes.stdout.isEmpty { logLines.append(pullRes.stdout) }
            if !pullRes.stderr.isEmpty { logLines.append(pullRes.stderr) }
            if pullRes.exitCode != 0 {
                return BridgeActionResult(ok: false, action: "bridgeInstall", message: "拉取更新失败（exit \(pullRes.exitCode)）", output: logLines.joined(separator: "\n"))
            }
        } else {
            try? fm.createDirectory(at: srcURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            logLines.append("$ git clone --depth 1 \(repoUrl) \(srcURL.path)")
            let cloneRes = Self.runExecutable("/usr/bin/git", args: ["clone", "--depth", "1", repoUrl, srcURL.path], timeoutSec: 90.0)
            if !cloneRes.stdout.isEmpty { logLines.append(cloneRes.stdout) }
            if !cloneRes.stderr.isEmpty { logLines.append(cloneRes.stderr) }
            if cloneRes.exitCode != 0 {
                return BridgeActionResult(ok: false, action: "bridgeInstall", message: "克隆仓库失败（exit \(cloneRes.exitCode)）", output: logLines.joined(separator: "\n"))
            }
        }

        let installer = srcURL.appendingPathComponent("skills/gemini-task-bridge/scripts/install.sh")
        guard fm.fileExists(atPath: installer.path) else {
            return BridgeActionResult(ok: false, action: "bridgeInstall", message: "仓库中未找到 install.sh", output: logLines.joined(separator: "\n"))
        }

        logLines.append("$ bash \(installer.path) --install-service --add-to-path --no-open")
        let instRes = Self.runExecutable("/bin/bash", args: [installer.path, "--install-service", "--add-to-path", "--no-open"], timeoutSec: 60.0)
        if !instRes.stdout.isEmpty { logLines.append(instRes.stdout) }
        if !instRes.stderr.isEmpty { logLines.append(instRes.stderr) }
        let ok = instRes.exitCode == 0
        return BridgeActionResult(
            ok: ok,
            action: "bridgeInstall",
            message: ok ? "gemini-task-bridge 安装 / 升级完成，请继续 Step 2 检查权限" : "安装脚本返回失败（exit \(instRes.exitCode)）",
            output: logLines.joined(separator: "\n")
        )
    }

    public func configureHost(
        hostId: String,
        includeSkill: Bool = true,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> BridgeActionResult {
        let fm = FileManager.default
        let cliPath = paths.cliURL?.path ?? home.appendingPathComponent(".local/bin/gemini-task-bridge").path
        guard fm.isExecutableFile(atPath: cliPath) else {
            return BridgeActionResult(ok: false, action: "bridgeConfigureHost", message: "请先完成 Step 1 安装 gemini-task-bridge", output: nil)
        }

        let stampFmt = DateFormatter()
        stampFmt.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = stampFmt.string(from: Date())
        let skillRes: (ok: Bool, detail: String) = includeSkill ? installSkillForHost(hostId: hostId, home: home) : (true, "")
        let skillSuffix = includeSkill ? (skillRes.ok ? " + Skill 已同步" : "（Skill: \(skillRes.detail)）") : ""

        switch hostId {
        case "antigravity":
            let cfgURL = home.appendingPathComponent(".gemini/config/mcp_config.json")
            try? fm.createDirectory(at: cfgURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            var backupNote = ""
            var rootObj: [String: Any] = [:]
            if fm.fileExists(atPath: cfgURL.path) {
                let bakURL = URL(fileURLWithPath: cfgURL.path + ".bak.\(stamp)")
                try? fm.copyItem(at: cfgURL, to: bakURL)
                backupNote = "（原配置已备份至 \(bakURL.lastPathComponent)）"
                if let data = try? Data(contentsOf: cfgURL), !data.isEmpty {
                    guard let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                        return BridgeActionResult(ok: false, action: "bridgeConfigureHost", message: "现有 mcp_config.json 格式异常，已放弃写入以保护原配置", output: nil)
                    }
                    rootObj = parsed
                }
            }
            var servers = (rootObj["mcpServers"] as? [String: Any]) ?? [:]
            servers["gemini-task-bridge"] = [
                "command": cliPath,
                "args": ["mcp", "--scope", "antigravity"],
            ]
            rootObj["mcpServers"] = servers
            guard let outData = try? JSONSerialization.data(withJSONObject: rootObj, options: [.prettyPrinted, .sortedKeys]) else {
                return BridgeActionResult(ok: false, action: "bridgeConfigureHost", message: "序列化 mcp_config.json 失败", output: nil)
            }
            do {
                try outData.write(to: cfgURL, options: .atomic)
                return BridgeActionResult(ok: true, action: "bridgeConfigureHost", message: "已写入 Antigravity MCP 配置\(backupNote)\(skillSuffix)，新开会话生效", output: cfgURL.path + (skillRes.detail.isEmpty ? "" : "\n" + skillRes.detail))
            } catch {
                return BridgeActionResult(ok: false, action: "bridgeConfigureHost", message: "写入失败：\(error.localizedDescription)", output: nil)
            }

        case "claude-code":
            guard let claudeBin = Self.findInPath("claude") else {
                return BridgeActionResult(ok: false, action: "bridgeConfigureHost", message: "未在 PATH 中找到 claude 命令，请复制命令手动执行", output: nil)
            }
            var env = ProcessInfo.processInfo.environment
            env.removeValue(forKey: "CLAUDE_CONFIG_DIR")
            let res = Self.runExecutable(claudeBin, args: ["mcp", "add", "--transport", "stdio", "--scope", "user", "gemini-task-bridge", "--", cliPath, "mcp", "--scope", "claude-code"], env: env, timeoutSec: 20.0)
            let out = [res.stdout, res.stderr, skillRes.detail].filter { !$0.isEmpty }.joined(separator: "\n")
            return BridgeActionResult(
                ok: res.exitCode == 0,
                action: "bridgeConfigureHost",
                message: res.exitCode == 0 ? "已注册到 Claude Code\(skillSuffix)" : "Claude Code 注册失败（exit \(res.exitCode)）",
                output: out
            )

        case "codex":
            guard let codexBin = Self.findInPath("codex") else {
                return BridgeActionResult(ok: false, action: "bridgeConfigureHost", message: "未在 PATH 中找到 codex 命令，请复制命令手动执行", output: nil)
            }
            let res = Self.runExecutable(codexBin, args: ["mcp", "add", "gemini-task-bridge", "--", cliPath, "mcp", "--scope", "codex"], timeoutSec: 20.0)
            let out = [res.stdout, res.stderr, skillRes.detail].filter { !$0.isEmpty }.joined(separator: "\n")
            return BridgeActionResult(
                ok: res.exitCode == 0,
                action: "bridgeConfigureHost",
                message: res.exitCode == 0 ? "已注册到 Codex\(skillSuffix)" : "Codex 注册失败（exit \(res.exitCode)）",
                output: out
            )

        default:
            return BridgeActionResult(ok: false, action: "bridgeConfigureHost", message: "不支持的宿主：\(hostId)", output: nil)
        }
    }

    public static func isSafeGitHubRepoURL(_ url: String) -> Bool {
        let pattern = #"^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(?:\.git)?$"#
        return url.range(of: pattern, options: .regularExpression) != nil
    }

    private static func enclosingAppBundlePath(for execPath: String) -> String? {
        var cur = URL(fileURLWithPath: execPath)
        for _ in 0..<6 {
            if cur.pathExtension == "app" {
                return cur.path
            }
            let parent = cur.deletingLastPathComponent()
            if parent.path == cur.path { break }
            cur = parent
        }
        return nil
    }

    private static func findInPath(_ tool: String) -> String? {
        let fm = FileManager.default
        let extra = ["/opt/homebrew/bin", "/usr/local/bin", fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path, "/usr/bin"]
        let envPaths = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for dir in envPaths + extra {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent(tool).path
            if fm.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    private static func runExecutable(
        _ path: String,
        args: [String],
        env: [String: String]? = nil,
        timeoutSec: TimeInterval = 30.0
    ) -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        if let env = env { proc.environment = env }
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do {
            try proc.run()
        } catch {
            return (1, "", error.localizedDescription)
        }
        let deadline = Date().addingTimeInterval(timeoutSec)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            proc.terminate()
            return (124, "", "执行超时（>\(Int(timeoutSec))s）")
        }
        let outStr = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (proc.terminationStatus, outStr.trimmingCharacters(in: .whitespacesAndNewlines), errStr.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Safely updates hot-reloaded daemon knobs in bridge_config.json under `.config.lock` (`flock(LOCK_EX)`)
    /// using an atomic `0o600` temp file rename (preserving `st_nlink == 1` and `O_NOFOLLOW` invariants).
    public func updateConfig(
        maxParallelTasks: Int? = nil,
        inProgressCardProbeSeconds: Double? = nil,
        pollIntervalSeconds: Double? = nil,
        notifications: Bool? = nil
    ) -> BridgeActionResult {
        guard paths.isInstalled else {
            return BridgeActionResult(ok: false, action: "updateConfig", message: "未检测到 Bridge 数据目录", output: nil)
        }

        let lockPath = paths.rootURL.appendingPathComponent(".config.lock").path
        let fd = open(lockPath, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            return BridgeActionResult(ok: false, action: "updateConfig", message: "无法打开 .config.lock", output: nil)
        }
        defer {
            flock(fd, LOCK_UN)
            close(fd)
        }
        guard flock(fd, LOCK_EX) == 0 else {
            return BridgeActionResult(ok: false, action: "updateConfig", message: "获取 .config.lock 失败", output: nil)
        }

        let cfgURL = paths.rootURL.appendingPathComponent("bridge_config.json")
        var obj = readJSONObject(url: cfgURL, maxBytes: 65_536) ?? [
            "schemaVersion": 2,
            "global_mode": "hybrid",
        ]

        if let p = maxParallelTasks {
            obj["max_parallel_tasks"] = max(1, min(8, p))
        }
        if let probe = inProgressCardProbeSeconds {
            obj["in_progress_card_probe_seconds"] = (max(0.0, min(300.0, probe)) * 10.0).rounded() / 10.0
        }
        if let poll = pollIntervalSeconds {
            obj["poll_interval_seconds"] = (max(0.5, min(30.0, poll)) * 10.0).rounded() / 10.0
        }
        if let notify = notifications {
            obj["notifications"] = notify
        }

        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else {
            return BridgeActionResult(ok: false, action: "updateConfig", message: "序列化配置失败", output: nil)
        }

        let tmpName = ".bridge_config.\(UUID().uuidString.prefix(8)).tmp"
        let tmpPath = paths.rootURL.appendingPathComponent(tmpName).path
        let tfd = open(tmpPath, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard tfd >= 0 else {
            return BridgeActionResult(ok: false, action: "updateConfig", message: "创建临时配置文件失败", output: nil)
        }
        let written = data.withUnsafeBytes { rawBuf -> Int in
            guard let ptr = rawBuf.baseAddress else { return -1 }
            return write(tfd, ptr, data.count)
        }
        let syncOk = fsync(tfd) == 0
        close(tfd)
        guard written == data.count, syncOk else {
            unlink(tmpPath)
            return BridgeActionResult(ok: false, action: "updateConfig", message: "写入临时配置文件失败", output: nil)
        }
        guard rename(tmpPath, cfgURL.path) == 0 else {
            unlink(tmpPath)
            return BridgeActionResult(ok: false, action: "updateConfig", message: "原子替换 bridge_config.json 失败", output: nil)
        }

        return BridgeActionResult(
            ok: true,
            action: "updateConfig",
            message: "已保存 Bridge 配置（Daemon 下个扫描周期自动热加载）",
            output: nil
        )
    }

    // MARK: - Throughput & Diagnostic Log Telemetry

    private func computeThroughput(
        dispatches: [String: [String: Any]],
        tasks: [String: [String: Any]],
        now: Date
    ) -> BridgeThroughputSummary {
        var out = BridgeThroughputSummary()
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now)
        let weekStart = cal.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart

        let terminalSuccess: Set<String> = ["completed", "direct_t3"]
        let terminalFail: Set<String> = ["failed", "timed_out", "unknown_timeout"]

        var completedDurations: [Int] = []
        var queueWaits: [Int] = []
        var timedEstTokens: Int64 = 0
        var timedDurationSec: Double = 0

        for (tid, dObj) in dispatches {
            let status = (dObj["status"] as? String) ?? "unknown"
            let createdDate = (dObj["createdAt"] as? String).flatMap { Self.parseISO($0) }
            let dispatchedDate = (dObj["dispatchedAt"] as? String).flatMap { Self.parseISO($0) }
            let completedDate = (dObj["completedAt"] as? String).flatMap { Self.parseISO($0) }
            let updatedDate = (dObj["updatedAt"] as? String).flatMap { Self.parseISO($0) }
            let refDate = completedDate ?? updatedDate ?? createdDate

            out.totalTasks += 1
            let isSuccess = terminalSuccess.contains(status)
            let isFail = terminalFail.contains(status)
            if isSuccess { out.totalCompleted += 1 }

            let isToday = refDate.map { $0 >= todayStart } ?? false
            let is7d = refDate.map { $0 >= weekStart } ?? false

            if isToday {
                out.todayTasks += 1
                if isSuccess { out.todayCompleted += 1 }
                if isFail { out.todayFailed += 1 }
            }
            if is7d {
                out.tasks7d += 1
                if isSuccess { out.completed7d += 1 }
            }

            if let c = createdDate, let d = dispatchedDate {
                let waitSec = max(0, Int(d.timeIntervalSince(c)))
                if waitSec <= 86_400 {
                    queueWaits.append(waitSec)
                }
            }

            let tObj = tasks[tid]
            let receipt = tObj?["receipt"] as? [String: Any]
            let msgBytes = Int64((tObj?["messageBytes"] as? NSNumber)?.intValue ?? (receipt?["messageBytes"] as? NSNumber)?.intValue ?? 0)
            let payloadRel = (tObj?["payloadRelPath"] as? String) ?? (receipt?["payloadRelPath"] as? String)
            let estTok = estimateOutputTokens(taskId: tid, payloadRelPath: payloadRel, fallbackBytes: msgBytes)

            if msgBytes > 0 {
                out.totalReplyBytes += msgBytes
                if isToday { out.todayReplyBytes += msgBytes }
            }
            if estTok > 0 {
                out.estOutputTokensTotal += estTok
                if isToday { out.estOutputTokensToday += estTok }
            }

            if isSuccess, let start = dispatchedDate ?? createdDate, let end = completedDate ?? updatedDate {
                let dur = max(1, Int(end.timeIntervalSince(start)))
                if dur <= 14_400 {
                    completedDurations.append(dur)
                    if estTok > 0 {
                        timedEstTokens += estTok
                        timedDurationSec += Double(dur)
                    }
                }
            }
        }

        let todayTerminal = out.todayCompleted + out.todayFailed
        if todayTerminal > 0 {
            out.todaySuccessRatePct = ((Double(out.todayCompleted) / Double(todayTerminal)) * 1000.0).rounded() / 10.0
        }
        if !completedDurations.isEmpty {
            completedDurations.sort()
            let sum = completedDurations.reduce(0, +)
            out.avgDurationSec = sum / completedDurations.count
            let p95Idx = min(completedDurations.count - 1, Int((Double(completedDurations.count - 1) * 0.95).rounded()))
            out.p95DurationSec = completedDurations[p95Idx]
        }
        if !queueWaits.isEmpty {
            out.avgQueueWaitSec = queueWaits.reduce(0, +) / queueWaits.count
        }
        if timedDurationSec > 0 && timedEstTokens > 0 {
            out.avgEstOutputTokPerSec = ((Double(timedEstTokens) / timedDurationSec) * 10.0).rounded() / 10.0
        }
        return out
    }

    private func estimateOutputTokens(taskId: String, payloadRelPath: String?, fallbackBytes: Int64) -> Int64 {
        lock.lock()
        if let cached = cachedPayloadEstTokens[taskId] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let url: URL = {
            if let rel = payloadRelPath, !rel.isEmpty {
                return paths.rootURL.appendingPathComponent(rel)
            }
            return paths.rootURL.appendingPathComponent("sent/payloads/\(taskId).json")
        }()

        if let obj = readJSONObject(url: url, maxBytes: 1_048_576),
           let msg = obj["message"] as? String, !msg.isEmpty {
            let est = Self.estimateTextTokens(msg)
            lock.lock()
            cachedPayloadEstTokens[taskId] = est
            lock.unlock()
            return est
        }
        return fallbackBytes > 0 ? max(1, fallbackBytes / 3) : 0
    }

    /// Mixed CJK / ASCII heuristic token estimator (approx. ~1.5 CJK chars/tok, ~4 ASCII chars/tok).
    public static func estimateTextTokens(_ text: String) -> Int64 {
        guard !text.isEmpty else { return 0 }
        var cjkCount: Double = 0
        var otherCount: Double = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x3000...0x303F).contains(v) || (0xFF00...0xFFEF).contains(v) {
                cjkCount += 1.0
            } else {
                otherCount += 1.0
            }
        }
        return max(1, Int64((cjkCount * 0.67 + otherCount * 0.25).rounded()))
    }

    private func readDiagnosticTelemetry(nowTs: TimeInterval = Date().timeIntervalSince1970) -> BridgeDiagnosticTelemetry {
        guard let dir = paths.geminiDiagnosticLogsDir else { return BridgeDiagnosticTelemetry() }

        // Throttle filesystem check & incremental read to once per 5 seconds (0 overhead on burst ticks)
        lock.lock()
        if lastDiagCheckAt > 0 && (nowTs - lastDiagCheckAt) < 5.0 {
            let res = cachedDiagTelemetry
            lock.unlock()
            return res
        }
        lock.unlock()

        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return BridgeDiagnosticTelemetry()
        }

        var latestURL: URL? = nil
        var latestMtime: TimeInterval = -1
        var latestSize: UInt64 = 0
        for url in files {
            let name = url.lastPathComponent
            guard name.hasPrefix("diagnostic") && url.pathExtension == "log" else { continue }
            let rv = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let mt = rv?.contentModificationDate?.timeIntervalSince1970 ?? 0
            if mt > latestMtime {
                latestMtime = mt
                latestSize = UInt64(rv?.fileSize ?? 0)
                latestURL = url
            }
        }

        guard let targetURL = latestURL else {
            lock.lock()
            lastDiagCheckAt = nowTs
            cachedDiagTelemetry = BridgeDiagnosticTelemetry()
            lock.unlock()
            return BridgeDiagnosticTelemetry()
        }

        let attrs = try? fm.attributesOfItem(atPath: targetURL.path)
        let inode = (attrs?[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let fileName = targetURL.lastPathComponent

        lock.lock()
        var cursor = diagCursor
        let sameFile = (cursor.fileName == fileName && cursor.inode == inode && latestSize >= cursor.offset)
        if sameFile && latestSize == cursor.offset {
            lastDiagCheckAt = nowTs
            let res = cachedDiagTelemetry
            lock.unlock()
            return res
        }
        lock.unlock()

        if !sameFile {
            cursor.reset(fileName: fileName, inode: inode)
            // Cap initial tail at 4 MB if opening a massive existing log for the first time
            let maxInitial: UInt64 = 4_194_304
            if latestSize > maxInitial {
                cursor.offset = latestSize - maxInitial
            }
        }

        Self.ingestDiagnosticBytes(url: targetURL, cursor: &cursor)
        let built: BridgeDiagnosticTelemetry
        if !cursor.trailing.isEmpty {
            var preview = cursor
            preview.ingestLineBytes(preview.trailing)
            built = preview.buildTelemetry()
        } else {
            built = cursor.buildTelemetry()
        }

        lock.lock()
        diagCursor = cursor
        cachedDiagTelemetry = built
        lastDiagCheckAt = nowTs
        lock.unlock()
        return built
    }

    private static func ingestDiagnosticBytes(url: URL, cursor: inout DiagLogCursor) {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? fh.close() }
        do {
            try fh.seek(toOffset: cursor.offset)
            let newline: UInt8 = 0x0A
            var pending = Data()
            if !cursor.trailing.isEmpty {
                pending.append(cursor.trailing)
                cursor.trailing.removeAll(keepingCapacity: false)
            }
            while true {
                var eof = false
                autoreleasepool {
                    guard let chunk = try? fh.read(upToCount: 65_536), !chunk.isEmpty else {
                        eof = true
                        return
                    }
                    cursor.offset += UInt64(chunk.count)
                    pending.append(chunk)
                    var start = pending.startIndex
                    while let nl = pending[start...].firstIndex(of: newline) {
                        if nl > start {
                            cursor.ingestLineBytes(pending.subdata(in: start..<nl))
                        }
                        start = pending.index(after: nl)
                    }
                    if start > pending.startIndex {
                        if start < pending.endIndex {
                            pending = pending.subdata(in: start..<pending.endIndex)
                        } else {
                            pending.removeAll(keepingCapacity: true)
                        }
                    }
                }
                if eof { break }
            }
            if !pending.isEmpty {
                // If line lacks trailing newline at EOF, still ingest if parsing standalone or keep in trailing
                cursor.trailing = pending
            }
        } catch {
            return
        }
    }

    public static func parseDiagnosticLog(url: URL, maxBytes: Int = 4_194_304) -> BridgeDiagnosticTelemetry {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return BridgeDiagnosticTelemetry()
        }
        let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        guard fileSize > 0 else { return BridgeDiagnosticTelemetry() }
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        var cursor = DiagLogCursor(fileName: url.lastPathComponent, inode: inode)
        if fileSize > UInt64(maxBytes) {
            cursor.offset = fileSize - UInt64(maxBytes)
        }
        ingestDiagnosticBytes(url: url, cursor: &cursor)
        if !cursor.trailing.isEmpty {
            cursor.ingestLineBytes(cursor.trailing)
            cursor.trailing.removeAll(keepingCapacity: false)
        }
        return cursor.buildTelemetry()
    }

    private static func extractBracketSeconds(_ line: String, marker: String) -> Double? {
        guard let r = line.range(of: marker) else { return nil }
        let tail = line[r.upperBound...]
        guard let endS = tail.range(of: "s]") else { return nil }
        return Double(tail[..<endS.lowerBound])
    }

    private static func formatLogPrefixTimestamp(_ line: String) -> String? {
        // Prefix format: "20261221-145714.051" -> "2026-12-21 14:57:14"
        guard line.count >= 15 else { return nil }
        let chars = Array(line.prefix(15))
        guard chars[8] == "-" else { return nil }
        let y = String(chars[0..<4])
        let mo = String(chars[4..<6])
        let d = String(chars[6..<8])
        let h = String(chars[9..<11])
        let mi = String(chars[11..<13])
        let s = String(chars[13..<15])
        return "\(y)-\(mo)-\(d) \(h):\(mi):\(s)"
    }

    // MARK: - Private Readers

    private func readUsageQuota(now: Date) -> BridgeUsageQuota? {
        let url = paths.rootURL.appendingPathComponent(".usage_quota.json")
        guard let obj = readJSONObject(url: url, maxBytes: 65_536) else { return nil }
        let capturedRaw = obj["capturedAt"] as? String
        let capturedDate = capturedRaw.flatMap { Self.parseISO($0) }
        let ageSec = capturedDate.map { max(0, Int(now.timeIntervalSince($0))) }
        return BridgeUsageQuota(
            capturedAt: capturedDate.map { FastTimeFormat.localDateTime($0.timeIntervalSince1970) } ?? capturedRaw,
            capturedAgeSec: ageSec,
            source: obj["source"] as? String,
            currentUsagePct: (obj["currentUsagePct"] as? NSNumber)?.intValue,
            currentResetText: obj["currentResetText"] as? String,
            weeklyUsagePct: (obj["weeklyUsagePct"] as? NSNumber)?.intValue,
            weeklyResetText: obj["weeklyResetText"] as? String,
            aiCreditsRemaining: (obj["aiCreditsRemaining"] as? NSNumber)?.intValue,
            updatedLabel: obj["updatedLabel"] as? String
        )
    }

    private func readDaemonHealth(now: Date) -> BridgeDaemonHealth? {
        let url = paths.rootURL.appendingPathComponent(".daemon_health.json")
        guard let obj = readJSONObject(url: url, maxBytes: 65_536) else { return nil }

        let lastScanRaw = obj["lastScanAt"] as? String
        let lastScanDate = lastScanRaw.flatMap { Self.parseISO($0) }
        let ageSec = lastScanDate.map { max(0, Int(now.timeIntervalSince($0))) }

        var busyUntilRaw: String? = nil
        var busyReason: String? = nil
        var isInsideBusy = false
        if let busy = obj["busy"] as? [String: Any] {
            busyUntilRaw = busy["until"] as? String
            busyReason = (busy["op"] as? String) ?? (busy["reason"] as? String)
            if let u = busyUntilRaw, let uDate = Self.parseISO(u), uDate > now {
                isInsideBusy = true
            }
        }

        let isStale: Bool
        if let age = ageSec {
            isStale = !isInsideBusy && age > 20
        } else {
            isStale = true
        }

        let startedRaw = obj["startedAt"] as? String
        return BridgeDaemonHealth(
            bridgeVersion: (obj["bridgeVersion"] as? String) ?? "unknown",
            pid: (obj["pid"] as? NSNumber)?.intValue,
            startedAt: startedRaw.flatMap { r in Self.parseISO(r).map { FastTimeFormat.localDateTime($0.timeIntervalSince1970) } ?? r },
            lastScanAt: lastScanDate.map { FastTimeFormat.localDateTime($0.timeIntervalSince1970) } ?? lastScanRaw,
            heartbeatAgeSec: ageSec,
            isStale: isStale,
            axTrusted: (obj["axTrusted"] as? Bool) ?? false,
            screenLocked: (obj["screenLocked"] as? Bool) ?? false,
            geminiRunning: (obj["geminiRunning"] as? Bool) ?? false,
            geminiResponsive: (obj["geminiResponsive"] as? Bool) ?? true,
            geminiPid: (obj["geminiPid"] as? NSNumber)?.intValue,
            globalMode: (obj["globalMode"] as? String) ?? "hybrid",
            lastError: obj["lastError"] as? String,
            busyUntil: busyUntilRaw,
            busyReason: busyReason,
            capabilities: (obj["capabilities"] as? [String]) ?? []
        )
    }

    private func readConfig() -> BridgeConfigSnapshot {
        let url = paths.rootURL.appendingPathComponent("bridge_config.json")
        guard let obj = readJSONObject(url: url, maxBytes: 65_536) else {
            return BridgeConfigSnapshot()
        }
        return BridgeConfigSnapshot(
            globalMode: (obj["global_mode"] as? String) ?? "hybrid",
            maxParallelTasks: max(1, (obj["max_parallel_tasks"] as? NSNumber)?.intValue ?? 1),
            inProgressCardProbeSeconds: (obj["in_progress_card_probe_seconds"] as? NSNumber)?.doubleValue ?? 20.0,
            pollIntervalSeconds: (obj["poll_interval_seconds"] as? NSNumber)?.doubleValue ?? 2.0,
            maxTaskWaitSeconds: (obj["max_task_wait_seconds"] as? NSNumber)?.intValue ?? 1800,
            notifications: (obj["notifications"] as? Bool) ?? true
        )
    }

    private func readQueueCounts() -> BridgeQueueCounts {
        func countFiles(_ rel: String) -> Int {
            let dir = paths.rootURL.appendingPathComponent(rel)
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return 0 }
            return items.filter { !$0.hasPrefix(".") && !$0.hasPrefix("_") }.count
        }
        return BridgeQueueCounts(
            inbox: countFiles("inbox"),
            outbox: countFiles("outbox"),
            sending: countFiles("sending"),
            sent: countFiles("sent"),
            failed: countFiles("failed"),
            controlInbox: countFiles("control/inbox"),
            controlInFlight: countFiles("control/in_flight"),
            controlDone: countFiles("control/done")
        )
    }

    private func readCachedPairs() -> [String: [String: Any]] {
        let url = paths.rootURL.appendingPathComponent("pairs.json")
        let mtime = Self.fileMtime(url)
        lock.lock()
        if mtime > 0 && mtime == cachedPairsMtime {
            let res = (cachedPairsRaw["pairs"] as? [String: [String: Any]]) ?? [:]
            lock.unlock()
            return res
        }
        lock.unlock()

        let raw = readJSONObject(url: url, maxBytes: 2_097_152) ?? [:]
        lock.lock()
        cachedPairsMtime = mtime
        cachedPairsRaw = raw
        lock.unlock()
        return (raw["pairs"] as? [String: [String: Any]]) ?? [:]
    }

    private func readCachedLedger() -> [String: Any] {
        let url = paths.rootURL.appendingPathComponent("ledger.json")
        let mtime = Self.fileMtime(url)
        lock.lock()
        if mtime > 0 && mtime == cachedLedgerMtime {
            let res = cachedLedgerRaw
            lock.unlock()
            return res
        }
        lock.unlock()

        let raw = readJSONObject(url: url, maxBytes: 33_554_432) ?? [:]
        lock.lock()
        cachedLedgerMtime = mtime
        cachedLedgerRaw = raw
        lock.unlock()
        return raw
    }

    private func readRecentControlsCached() -> [BridgeControlItem] {
        let root = paths.rootURL
        let sig = "\(Int(Self.fileMtime(root.appendingPathComponent("control/in_flight"))))|\(Int(Self.fileMtime(root.appendingPathComponent("control/inbox"))))|\(Int(Self.fileMtime(root.appendingPathComponent("control/done"))))"
        lock.lock()
        if !cachedControlsSig.isEmpty && cachedControlsSig == sig {
            let res = cachedControls
            lock.unlock()
            return res
        }
        lock.unlock()
        let fresh = readRecentControls()
        lock.lock()
        cachedControlsSig = sig
        cachedControls = fresh
        lock.unlock()
        return fresh
    }

    private func readRecentControls() -> [BridgeControlItem] {
        let fm = FileManager.default
        var collected: [(mtime: TimeInterval, item: BridgeControlItem)] = []
        let buckets: [(dir: String, fallbackStatus: String)] = [
            ("control/in_flight", "in_flight"),
            ("control/inbox", "queued"),
            ("control/done", "done"),
        ]

        for (rel, fallbackStatus) in buckets {
            let dirURL = paths.rootURL.appendingPathComponent(rel)
            guard let files = try? fm.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            let sorted = files
                .filter { $0.pathExtension == "json" }
                .compactMap { url -> (URL, TimeInterval)? in
                    let mt = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
                    return (url, mt)
                }
                .sorted { $0.1 > $1.1 }
                .prefix(20)

            for (url, mt) in sorted {
                guard let obj = readJSONObject(url: url, maxBytes: 262_144) else { continue }
                let reqId = (obj["requestId"] as? String) ?? url.deletingPathExtension().lastPathComponent
                let kind = (obj["kind"] as? String) ?? "unknown"
                let status = (obj["status"] as? String) ?? fallbackStatus
                let err = obj["error"] as? String
                let summary = Self.summarizeControl(kind: kind, obj: obj)
                let updatedStr = FastTimeFormat.localDateTime(mt)
                collected.append((mt, BridgeControlItem(
                    requestId: reqId,
                    kind: kind,
                    status: status,
                    error: err,
                    updatedAt: updatedStr,
                    summary: summary
                )))
            }
        }

        return collected
            .sorted { a, b in
                let aActive = (a.item.status == "in_flight" || a.item.status == "queued") ? 0 : 1
                let bActive = (b.item.status == "in_flight" || b.item.status == "queued") ? 0 : 1
                if aActive != bActive { return aActive < bActive }
                return a.mtime > b.mtime
            }
            .prefix(20)
            .map { $0.item }
    }

    private static func summarizeControl(kind: String, obj: [String: Any]) -> String {
        if let err = obj["error"] as? String, !err.isEmpty {
            return err
        }
        if let res = obj["result"] as? [String: Any] {
            if kind == "list_chats", let convs = res["conversations"] as? [[String: Any]] {
                let cur = (res["currentTitle"] as? String).map { " · 当前: \($0)" } ?? ""
                return "发现 \(convs.count) 个会话\(cur)"
            }
            if kind == "create_pair" {
                let pid = (res["pairId"] as? String) ?? (obj["pairId"] as? String) ?? ""
                let title = (res["geminiTitle"] as? String) ?? ""
                return title.isEmpty ? pid : "\(pid) → \(title)"
            }
            if kind == "image_generate" || kind == "chat_image" {
                let files = (res["files"] as? [String]) ?? []
                return files.isEmpty ? "生图完成" : "生成 \(files.count) 张图片"
            }
        }
        if let pid = obj["pairId"] as? String, !pid.isEmpty {
            return pid
        }
        return kind
    }

    private func readJSONObject(url: URL, maxBytes: Int) -> [String: Any]? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.intValue,
              size > 0, size <= maxBytes,
              let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    private func readTailLinesCached(url: URL, maxBytes: Int, maxLines: Int) -> [String] {
        let sig = Self.fileMtimeSize(url)
        lock.lock()
        if !cachedLogSig.isEmpty && cachedLogSig == sig {
            let res = cachedLogs
            lock.unlock()
            return res
        }
        lock.unlock()
        let lines = readTailLines(url: url, maxBytes: maxBytes, maxLines: maxLines)
        lock.lock()
        cachedLogSig = sig
        cachedLogs = lines
        lock.unlock()
        return lines
    }

    private func readTailLines(url: URL, maxBytes: Int, maxLines: Int) -> [String] {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? fh.close() }
        let fileSize = (try? fh.seekToEnd()) ?? 0
        guard fileSize > 0 else { return [] }
        let offset = fileSize > UInt64(maxBytes) ? fileSize - UInt64(maxBytes) : 0
        try? fh.seek(toOffset: offset)
        guard let data = try? fh.readToEnd(), let text = String(data: data, encoding: .utf8) else { return [] }
        var lines = text.components(separatedBy: .newlines).filter { !$0.isEmpty }
        if offset > 0 && lines.count > 1 {
            lines.removeFirst() // Drop partial first line when seeking mid-file
        }
        if lines.count > maxLines {
            lines = Array(lines.suffix(maxLines))
        }
        return lines
    }

    private static func resolveEffectiveRoute(globalMode: String, adapter: String, route: String, enabled: Bool) -> String {
        if !enabled { return "disabled" }
        switch globalMode {
        case "t3-all":
            return adapter == "t3" ? "t3" : "paused"
        case "gemini-all":
            return "gemini"
        default:
            return adapter == "local" ? "gemini" : route
        }
    }

    private static func isSafeIdentifier(_ s: String) -> Bool {
        guard !s.isEmpty, s.count <= 128 else { return false }
        return !s.contains("/") && !s.contains("\\") && !s.contains("..")
    }

    private static func fileMtime(_ url: URL) -> TimeInterval {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    }

    private static func fileMtimeSize(_ url: URL) -> String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return "0:0" }
        let mt = Int(((attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0) * 10.0)
        let sz = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        return "\(mt):\(sz)"
    }

    private static func makeLocalDateTimeFormatter() -> DateFormatter {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.timeZone = .current
        return f
    }

    private static func parseISO(_ raw: String) -> Date? {
        guard let ts = TimestampParser.parse(raw) else { return nil }
        return Date(timeIntervalSince1970: ts)
    }

    private static func formatDisplayTimeFast(_ date: Date?, fallback: String) -> String {
        if let d = date { return FastTimeFormat.localDateTime(d.timeIntervalSince1970) }
        return fallback
    }

    private static func formatDisplayTime(_ date: Date?, fallback: String, formatter: DateFormatter) -> String {
        if let d = date { return formatter.string(from: d) }
        return fallback
    }
}
