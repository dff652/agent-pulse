import Foundation

/// Fast, reusable ISO-8601 date parser supporting fractional seconds and Z / +/-HH:MM offsets.
public enum TimestampParser {
    private static let lock = NSLock()
    private static let withFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let noFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    public static func parse(_ str: String?) -> TimeInterval? {
        guard let raw = str, !raw.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if raw.contains(".") {
            if let d = withFrac.date(from: raw) { return d.timeIntervalSince1970 }
        }
        if let d = noFrac.date(from: raw) { return d.timeIntervalSince1970 }
        return withFrac.date(from: raw)?.timeIntervalSince1970
    }
}

public func extractProjectName(from rawPathOrUri: String?) -> String {
    guard let raw = rawPathOrUri?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
        return "(无工作区)"
    }
    var first = raw
    if first.hasPrefix("[") {
        if let data = first.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [Any],
           let s = arr.compactMap({ $0 as? String }).first(where: { !$0.isEmpty }) {
            first = s
        } else {
            return "(无工作区)"
        }
    }
    if first.hasPrefix("file://") {
        let dropped = String(first.dropFirst("file://".count))
        first = dropped.removingPercentEncoding ?? dropped
    }
    while first.hasSuffix("/") && first.count > 1 {
        first.removeLast()
    }
    let name = URL(fileURLWithPath: first).lastPathComponent
    return name.isEmpty || name == "/" ? "(无工作区)" : name
}

public struct StepTiming: Equatable {
    public var durationSec: Double?
    public var ttftSec: Double?
    public var decodeSec: Double?
    public var reasoningTokens: Int64?
    public var startTimestamp: Double?
    public var hasTokenUsage: Bool

    public init(
        durationSec: Double? = nil,
        ttftSec: Double? = nil,
        decodeSec: Double? = nil,
        reasoningTokens: Int64? = nil,
        startTimestamp: Double? = nil,
        hasTokenUsage: Bool = false
    ) {
        self.durationSec = durationSec
        self.ttftSec = ttftSec
        self.decodeSec = decodeSec
        self.reasoningTokens = reasoningTokens
        self.startTimestamp = startTimestamp
        self.hasTokenUsage = hasTokenUsage
    }
}

public struct CodexTotals: Equatable {
    public var input: Int64 = -1
    public var cached: Int64 = -1
    public var output: Int64 = -1
}

/// Tracks incremental read state for a single JSONL log file so updates only parse appended bytes.
public struct FileCursor {
    public var path: String
    public var source: AgentSource
    public var inode: UInt64 = 0
    public var offset: UInt64 = 0
    public var mtime: TimeInterval = 0
    public var trailingFragment: Data = Data()

    // Per-file rolling context
    public var conversationId: String
    public var project: String
    public var title: String
    public var currentModel: String = "unknown"
    public var currentContextWindow: Int64? = nil

    // Claude multi-block deduplication: msgId -> TurnRecord
    public var claudeMessages: [String: TurnRecord] = [:]
    public var claudeStepCounter: Int = 0

    // Codex rolling state
    public var codexLastTotal: CodexTotals = CodexTotals()
    public var codexPendingTools: [String] = []
    public var codexStepCounter: Int = 0
    public var latestCodexRateLimit: CodexRateLimitSnapshot? = nil
    // Pi rolling state
    public var piStepCounter: Int = 0
    // Gemini CLI JSONL rolling state
    public var geminiStepCounter: Int = 0
    // Per-turn timing trackers (Codex & Claude)
    public var lastRequestStartTs: TimeInterval? = nil
    public var firstItemStartTs: TimeInterval? = nil

    public init(path: String, source: AgentSource, conversationId: String, project: String, title: String) {
        self.path = path
        self.source = source
        self.conversationId = conversationId
        self.project = project
        self.title = title
    }

    public mutating func resetForTruncation() {
        offset = 0
        trailingFragment = Data()
        claudeMessages.removeAll()
        claudeStepCounter = 0
        codexLastTotal = CodexTotals()
        codexPendingTools.removeAll()
        codexStepCounter = 0
        piStepCounter = 0
        geminiStepCounter = 0
        lastRequestStartTs = nil
        firstItemStartTs = nil
    }
}

public enum LogParsers {
    /// Reads only newly appended complete UTF-8 lines from `cursor.path`, updating `cursor.offset`.
    public static func readAppendedLines(cursor: inout FileCursor) -> [Data] {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: cursor.path) else { return [] }
        let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0

        if cursor.inode != 0 && (inode != cursor.inode || fileSize < cursor.offset) {
            cursor.resetForTruncation()
        }
        cursor.inode = inode
        cursor.mtime = mtime

        guard fileSize > cursor.offset else { return [] }
        guard let handle = FileHandle(forReadingAtPath: cursor.path) else { return [] }
        defer { try? handle.close() }

        do {
            try handle.seek(toOffset: cursor.offset)
            let chunk = try handle.readToEnd() ?? Data()
            cursor.offset += UInt64(chunk.count)
            guard !chunk.isEmpty else { return [] }

            var buffer = Data()
            if !cursor.trailingFragment.isEmpty {
                buffer.append(cursor.trailingFragment)
                cursor.trailingFragment.removeAll(keepingCapacity: true)
            }
            buffer.append(chunk)

            var lines: [Data] = []
            let newline: UInt8 = 0x0A
            var start = buffer.startIndex
            while let nlIdx = buffer[start...].firstIndex(of: newline) {
                if nlIdx > start {
                    lines.append(buffer.subdata(in: start..<nlIdx))
                }
                start = buffer.index(after: nlIdx)
            }
            if start < buffer.endIndex {
                cursor.trailingFragment = buffer.subdata(in: start..<buffer.endIndex)
            }
            return lines
        } catch {
            return []
        }
    }

    /// Parses newly appended lines for Antigravity / Orca `transcript.jsonl`.
    public static func parseAntigravityLines(_ lines: [Data], cursor: inout FileCursor) -> [TurnRecord] {
        var out: [TurnRecord] = []
        let keyIn = Data("\"input_tokens\"".utf8)
        let keyOut = Data("\"output_tokens\"".utf8)

        for lineData in lines {
            if lineData.range(of: keyIn) == nil && lineData.range(of: keyOut) == nil {
                continue
            }
            guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }
            let inTok = int64Val(obj["input_tokens"])
            let cacheTok = int64Val(obj["cache_read_tokens"])
            let cacheWrite = int64Val(obj["cache_write_tokens"])
            let outTok = int64Val(obj["output_tokens"])
            let rawReas = max(int64Val(obj["thinking_tokens"]), int64Val(obj["reasoning_tokens"]))
            let reasTok = min(max(0, rawReas), outTok)
            if inTok == 0 && cacheTok == 0 && outTok == 0 { continue }

            guard let ts = TimestampParser.parse(obj["created_at"] as? String) else { continue }
            let stepIdx = (obj["step_index"] as? NSNumber)?.intValue ?? 0
            let model = PricingCatalog.normalizeModelName((obj["model"] as? String) ?? "unknown")
            var tools: [String] = []
            if let arr = obj["tool_calls"] as? [[String: Any]] {
                tools.reserveCapacity(arr.count)
                for tc in arr {
                    if let name = tc["name"] as? String, !name.isEmpty {
                        tools.append(name)
                    }
                }
            }
            let dedupKey = "agy:\(cursor.conversationId):\(stepIdx)"
            out.append(TurnRecord(
                dedupKey: dedupKey,
                conversationId: cursor.conversationId,
                stepIndex: stepIdx,
                timestamp: ts,
                source: cursor.source,
                model: model,
                project: cursor.project,
                title: cursor.title,
                inputTokens: inTok,
                cacheReadTokens: cacheTok,
                cacheWriteTokens: cacheWrite,
                outputTokens: outTok,
                reasoningTokens: reasTok,
                toolNames: tools,
                contextWindow: nil
            ))
        }
        return out
    }

    /// Parses newly appended lines for Claude Code `~/.claude/projects/**/*.jsonl`.
    /// Deduplicates multi-block assistant lines sharing the same `message.id` while merging tool_use calls.
    public static func parseClaudeLines(_ lines: [Data], cursor: inout FileCursor) -> [TurnRecord] {
        var touchedIds: [String] = []
        var touchedSet: Set<String> = []

        for lineData in lines {
            guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }
            if let sid = obj["sessionId"] as? String, !sid.isEmpty {
                cursor.conversationId = sid
            }
            if let cwd = obj["cwd"] as? String, !cwd.isEmpty {
                cursor.project = extractProjectName(from: cwd)
                if isOrcaWorkspacePath(cwd) {
                    cursor.source = .claudeOrca
                }
            }
            let lineType = obj["type"] as? String ?? ""
            if lineType == "user" {
                if let userTs = TimestampParser.parse(obj["timestamp"] as? String) {
                    cursor.lastRequestStartTs = userTs
                }
                if let msg = obj["message"] as? [String: Any] {
                    var extractedText: String? = nil
                    if let contentStr = msg["content"] as? String {
                        extractedText = contentStr
                    } else if let blocks = msg["content"] as? [[String: Any]] {
                        let texts = blocks.compactMap { b -> String? in
                            guard (b["type"] as? String) == "text" else { return nil }
                            return b["text"] as? String
                        }
                        if !texts.isEmpty {
                            extractedText = texts.joined(separator: "\n")
                        }
                    }
                    if let text = extractedText {
                        if containsOrcaPromptMarker(text) {
                            cursor.source = .claudeOrca
                        }
                        if cursor.title.isEmpty || cursor.title == String(cursor.conversationId.prefix(8)) {
                            let clean = cleanPiPromptTitle(text)
                            if !clean.isEmpty { cursor.title = clean }
                        }
                    }
                }
                continue
            }

            guard let msg = obj["message"] as? [String: Any] else { continue }
            guard let usage = (msg["usage"] as? [String: Any]) ?? (obj["usage"] as? [String: Any]) else {
                continue
            }
            let inTok = int64Val(usage["input_tokens"])
            let cacheWrite = int64Val(usage["cache_creation_input_tokens"])
            let cacheRead = int64Val(usage["cache_read_input_tokens"])
            let outTok = int64Val(usage["output_tokens"])
            let outDetails = usage["output_tokens_details"] as? [String: Any]
            let rawReas = max(
                max(int64Val(outDetails?["thinking_tokens"]), int64Val(outDetails?["reasoning_tokens"])),
                max(int64Val(usage["thinking_tokens"]), int64Val(usage["reasoning_tokens"]))
            )
            let reasTok = min(max(0, rawReas), outTok)
            if inTok == 0 && cacheRead == 0 && cacheWrite == 0 && outTok == 0 { continue }

            guard let ts = TimestampParser.parse(obj["timestamp"] as? String) else { continue }
            let model = PricingCatalog.normalizeModelName((msg["model"] as? String) ?? (obj["requestedModel"] as? String) ?? "claude-unknown")
            let msgId = (msg["id"] as? String) ?? (obj["uuid"] as? String) ?? "\(ts)-\(cursor.claudeStepCounter)"

            var newTools: [String] = []
            if let blocks = msg["content"] as? [[String: Any]] {
                for b in blocks {
                    if (b["type"] as? String) == "tool_use", let name = b["name"] as? String, !name.isEmpty {
                        newTools.append(name)
                    }
                }
            }

            let inferredDur: Double? = {
                guard let reqStart = cursor.lastRequestStartTs else { return nil }
                let d = ts - reqStart
                return (d >= 0.1 && d <= 300.0) ? d : nil
            }()

            if var existing = cursor.claudeMessages[msgId] {
                existing.inputTokens = max(existing.inputTokens, inTok)
                existing.cacheReadTokens = max(existing.cacheReadTokens, cacheRead)
                existing.cacheWriteTokens = max(existing.cacheWriteTokens, cacheWrite)
                existing.outputTokens = max(existing.outputTokens, outTok)
                existing.reasoningTokens = min(max(existing.reasoningTokens, reasTok), existing.outputTokens)
                existing.timestamp = max(existing.timestamp, ts)
                existing.project = cursor.project
                existing.title = cursor.title
                existing.source = cursor.source
                if let d = inferredDur {
                    existing.durationSec = max(existing.durationSec ?? 0, d)
                }
                if !newTools.isEmpty {
                    existing.toolNames.append(contentsOf: newTools)
                }
                cursor.claudeMessages[msgId] = existing
            } else {
                cursor.claudeStepCounter += 1
                let rec = TurnRecord(
                    dedupKey: "claude:\(cursor.conversationId):\(msgId)",
                    conversationId: cursor.conversationId,
                    stepIndex: cursor.claudeStepCounter,
                    timestamp: ts,
                    source: cursor.source,
                    model: model,
                    project: cursor.project,
                    title: cursor.title,
                    inputTokens: inTok,
                    cacheReadTokens: cacheRead,
                    cacheWriteTokens: cacheWrite,
                    outputTokens: outTok,
                    reasoningTokens: reasTok,
                    toolNames: newTools,
                    contextWindow: nil,
                    durationSec: inferredDur
                )
                cursor.claudeMessages[msgId] = rec
            }
            if touchedSet.insert(msgId).inserted {
                touchedIds.append(msgId)
            }
        }

        return touchedIds.compactMap { cursor.claudeMessages[$0] }
    }

    /// Parses newly appended lines for Codex `~/.codex/sessions/**/*.jsonl`.
    /// Note: OpenAI/Codex `input_tokens` already includes `cached_input_tokens`, so uncached = max(0, input - cached).
    /// Also deduplicates consecutive identical `total_token_usage` snapshots.
    public static func parseCodexLines(_ lines: [Data], cursor: inout FileCursor) -> [TurnRecord] {
        var out: [TurnRecord] = []

        for lineData in lines {
            guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }
            let topType = obj["type"] as? String ?? ""
            let payload = obj["payload"] as? [String: Any] ?? [:]

            if topType == "session_meta" {
                if let sid = payload["id"] as? String, !sid.isEmpty {
                    cursor.conversationId = sid
                }
                if let cwd = payload["cwd"] as? String, !cwd.isEmpty {
                    cursor.project = extractProjectName(from: cwd)
                }
                if let orig = payload["originator"] as? String, !orig.isEmpty {
                    if orig.lowercased().contains("orca") {
                        cursor.source = .codexOrca
                    } else {
                        cursor.source = .codex
                    }
                } else if let cwd = payload["cwd"] as? String, isOrcaWorkspacePath(cwd) {
                    cursor.source = .codexOrca
                }
                continue
            }

            if topType == "turn_context" {
                if let model = payload["model"] as? String, !model.isEmpty {
                    cursor.currentModel = PricingCatalog.normalizeModelName(model)
                }
                if let cwd = payload["cwd"] as? String, !cwd.isEmpty {
                    cursor.project = extractProjectName(from: cwd)
                }
                continue
            }

            let pType = payload["type"] as? String ?? ""

            // Capture request-start boundary timestamps for Codex timing/TTFT calculation
            if (topType == "event_msg" && (pType == "task_started" || pType == "user_message"))
                || (topType == "response_item" && (pType == "custom_tool_call_output" || pType == "function_call_output")) {
                if let boundaryTs = TimestampParser.parse(obj["timestamp"] as? String) {
                    cursor.lastRequestStartTs = boundaryTs
                    cursor.firstItemStartTs = nil
                }
            }

            if topType == "event_msg" && pType == "item_completed" {
                if cursor.firstItemStartTs == nil,
                   let reqStart = cursor.lastRequestStartTs,
                   let startedMs = (payload["started_at_ms"] as? NSNumber)?.doubleValue {
                    let sSec = startedMs / 1000.0
                    if sSec >= reqStart - 0.1 {
                        cursor.firstItemStartTs = max(reqStart, sSec)
                    }
                }
                continue
            }

            // Capture first user message as session title
            if (topType == "response_item" && pType == "message" && (payload["role"] as? String) == "user")
                || (topType == "event_msg" && pType == "user_message") {
                if cursor.title.isEmpty || cursor.title == String(cursor.conversationId.prefix(8)) {
                    if let msgStr = payload["message"] as? String {
                        let clean = cleanPiPromptTitle(msgStr)
                        if !clean.isEmpty { cursor.title = clean }
                    } else if let content = payload["content"] as? [[String: Any]] {
                        for b in content {
                            if let txt = (b["text"] as? String) ?? (b["input_text"] as? String) {
                                let clean = cleanPiPromptTitle(txt)
                                if !clean.isEmpty {
                                    cursor.title = clean
                                    break
                                }
                            }
                        }
                    }
                }
                continue
            }

            if topType == "response_item" && (pType == "function_call" || pType == "custom_tool_call") {
                if let name = payload["name"] as? String, !name.isEmpty {
                    cursor.codexPendingTools.append(name)
                }
                continue
            }

            if topType == "event_msg" && pType == "token_count" {
                if let rl = payload["rate_limits"] as? [String: Any] {
                    let primary = rl["primary"] as? [String: Any]
                    let secondary = rl["secondary"] as? [String: Any]
                    let pUsed = (primary?["used_percent"] as? NSNumber)?.doubleValue
                    let sUsed = (secondary?["used_percent"] as? NSNumber)?.doubleValue
                    if pUsed != nil || sUsed != nil {
                        let obsTs = TimestampParser.parse(obj["timestamp"] as? String) ?? Date().timeIntervalSince1970
                        if cursor.latestCodexRateLimit == nil || obsTs >= (cursor.latestCodexRateLimit?.observedAt ?? 0) {
                            let creditsObj = rl["credits"] as? [String: Any]
                            let balStr: String? = {
                                if let s = creditsObj?["balance"] as? String, !s.isEmpty { return s }
                                if let n = creditsObj?["balance"] as? NSNumber { return String(format: "%.2f", n.doubleValue) }
                                return nil
                            }()
                            let fmt = DateFormatter()
                            fmt.dateFormat = "MM-dd HH:mm"
                            cursor.latestCodexRateLimit = CodexRateLimitSnapshot(
                                planType: (rl["plan_type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                                primaryUsedPct: pUsed,
                                primaryWindowMinutes: (primary?["window_minutes"] as? NSNumber)?.intValue,
                                primaryResetsAt: (primary?["resets_at"] as? NSNumber)?.doubleValue,
                                secondaryUsedPct: sUsed,
                                secondaryWindowMinutes: (secondary?["window_minutes"] as? NSNumber)?.intValue,
                                secondaryResetsAt: (secondary?["resets_at"] as? NSNumber)?.doubleValue,
                                creditsBalance: balStr,
                                observedAt: obsTs,
                                observedAtText: fmt.string(from: Date(timeIntervalSince1970: obsTs))
                            )
                        }
                    }
                }
                guard let info = payload["info"] as? [String: Any],
                      let lastUsage = info["last_token_usage"] as? [String: Any] else {
                    continue
                }
                let totalUsage = info["total_token_usage"] as? [String: Any]
                if let tot = totalUsage {
                    let curTotals = CodexTotals(
                        input: int64Val(tot["input_tokens"]),
                        cached: int64Val(tot["cached_input_tokens"]),
                        output: int64Val(tot["output_tokens"])
                    )
                    if curTotals == cursor.codexLastTotal {
                        continue // duplicate snapshot
                    }
                    cursor.codexLastTotal = curTotals
                }

                let rawIn = int64Val(lastUsage["input_tokens"])
                let cachedIn = int64Val(lastUsage["cached_input_tokens"])
                let cacheWrite = int64Val(lastUsage["cache_write_input_tokens"])
                let rawOut = int64Val(lastUsage["output_tokens"])
                let codexOutDetails = lastUsage["output_tokens_details"] as? [String: Any]
                let rawReas = max(
                    int64Val(lastUsage["reasoning_output_tokens"]),
                    int64Val(codexOutDetails?["reasoning_tokens"])
                )
                let includesReas = (info["last_usage_includes_reasoning"] as? Bool) ?? true
                let finalOutTok: Int64
                let reasTok: Int64
                if includesReas {
                    finalOutTok = rawOut
                    reasTok = min(max(0, rawReas), rawOut)
                } else {
                    reasTok = max(0, rawReas)
                    finalOutTok = rawOut + reasTok
                }
                if rawIn == 0 && cachedIn == 0 && finalOutTok == 0 { continue }

                let uncachedIn = max(0, rawIn - cachedIn)
                let ctxWin = int64Val(info["model_context_window"])
                if ctxWin > 0 { cursor.currentContextWindow = ctxWin }

                guard let ts = TimestampParser.parse(obj["timestamp"] as? String) else { continue }
                var turnDur: Double? = nil
                var turnTtft: Double? = nil
                var turnDecode: Double? = nil
                if let reqStart = cursor.lastRequestStartTs {
                    let d = ts - reqStart
                    if d >= 0.1 && d <= 300.0 {
                        turnDur = d
                        if let firstStart = cursor.firstItemStartTs {
                            let ttft = firstStart - reqStart
                            if ttft >= 0.02 && ttft <= min(d, 120.0) {
                                turnTtft = ttft
                                turnDecode = max(0.05, d - ttft)
                            }
                        }
                    }
                }
                cursor.lastRequestStartTs = ts
                cursor.firstItemStartTs = nil

                cursor.codexStepCounter += 1
                let tools = cursor.codexPendingTools
                cursor.codexPendingTools.removeAll(keepingCapacity: true)

                let rec = TurnRecord(
                    dedupKey: "codex:\(cursor.conversationId):\(cursor.codexStepCounter)",
                    conversationId: cursor.conversationId,
                    stepIndex: cursor.codexStepCounter,
                    timestamp: ts,
                    source: cursor.source,
                    model: cursor.currentModel == "unknown" ? "codex" : cursor.currentModel,
                    project: cursor.project,
                    title: cursor.title.isEmpty ? String(cursor.conversationId.prefix(8)) : cursor.title,
                    inputTokens: uncachedIn,
                    cacheReadTokens: cachedIn,
                    cacheWriteTokens: cacheWrite,
                    outputTokens: finalOutTok,
                    reasoningTokens: reasTok,
                    toolNames: tools,
                    contextWindow: cursor.currentContextWindow,
                    durationSec: turnDur,
                    ttftSec: turnTtft,
                    decodeSec: turnDecode
                )
                out.append(rec)
            }
        }
        return out
    }

    /// Parses newly appended lines for Pi (`~/.pi/agent/sessions/**/*.jsonl`, covering both CLI and Orca-launched Pi).
    /// Note: Pi `usage.input` is already uncached input tokens, `usage.output` already includes `reasoning`,
    /// and `message.durationMs` carries native per-request duration in milliseconds.
    public static func parsePiLines(
        _ lines: [Data],
        cursor: inout FileCursor,
        modelContextWindows: [String: Int64] = [:]
    ) -> [TurnRecord] {
        var out: [TurnRecord] = []

        for lineData in lines {
            guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }
            let topType = obj["type"] as? String ?? ""

            if topType == "session" {
                let oldPrefix = String(cursor.conversationId.prefix(8))
                if let sid = obj["id"] as? String, !sid.isEmpty {
                    if cursor.title == oldPrefix { cursor.title = "" }
                    cursor.conversationId = sid
                }
                if let cwd = obj["cwd"] as? String, !cwd.isEmpty {
                    cursor.project = extractProjectName(from: cwd)
                    if isOrcaWorkspacePath(cwd) {
                        cursor.source = .piOrca
                    }
                }
                continue
            }

            if topType == "session_info" {
                if let name = obj["name"] as? String {
                    let clean = cleanTitle(name)
                    if !clean.isEmpty { cursor.title = clean }
                }
                continue
            }

            if topType == "model_change" {
                if let modelId = obj["modelId"] as? String, !modelId.isEmpty {
                    cursor.currentModel = PricingCatalog.normalizeModelName(modelId)
                }
                continue
            }

            guard topType == "message", let msg = obj["message"] as? [String: Any] else {
                continue
            }
            let role = msg["role"] as? String ?? ""

            if role == "user" {
                var rawText: String? = nil
                if let contentStr = msg["content"] as? String {
                    rawText = contentStr
                } else if let blocks = msg["content"] as? [[String: Any]] {
                    let texts = blocks.compactMap { b -> String? in
                        guard (b["type"] as? String) == "text" else { return nil }
                        return b["text"] as? String
                    }
                    if !texts.isEmpty {
                        rawText = texts.joined(separator: "\n")
                    }
                }
                if let raw = rawText {
                    if containsOrcaPromptMarker(raw) {
                        cursor.source = .piOrca
                    }
                    if cursor.title.isEmpty || cursor.title == String(cursor.conversationId.prefix(8)) {
                        let clean = cleanPiPromptTitle(raw)
                        if !clean.isEmpty { cursor.title = clean }
                    }
                }
                continue
            }

            guard role == "assistant", let usage = msg["usage"] as? [String: Any] else {
                continue
            }

            let inTok = int64Val(usage["input"])
            let cacheRead = int64Val(usage["cacheRead"])
            let cacheWrite = int64Val(usage["cacheWrite"])
            let outTok = int64Val(usage["output"])
            let reasTok = min(max(0, int64Val(usage["reasoning"])), outTok)
            if inTok == 0 && cacheRead == 0 && cacheWrite == 0 && outTok == 0 {
                continue
            }

            let msgTsSec: TimeInterval? = {
                guard let n = (msg["timestamp"] as? NSNumber)?.doubleValue, n > 0 else { return nil }
                return n > 1_000_000_000_000.0 ? (n / 1000.0) : n
            }()
            guard let ts = TimestampParser.parse(obj["timestamp"] as? String) ?? msgTsSec else {
                continue
            }

            let rawModel = (msg["model"] as? String) ?? cursor.currentModel
            let model = PricingCatalog.normalizeModelName(rawModel.isEmpty || rawModel == "unknown" ? "pi" : rawModel)
            cursor.currentModel = model

            var tools: [String] = []
            if let blocks = msg["content"] as? [[String: Any]] {
                for b in blocks {
                    let bType = b["type"] as? String ?? ""
                    if (bType == "toolCall" || bType == "tool_use"),
                       let name = b["name"] as? String, !name.isEmpty {
                        tools.append(name)
                    }
                }
            }

            let durSec: Double? = {
                if let dms = (msg["durationMs"] as? NSNumber)?.doubleValue {
                    let d = dms / 1000.0
                    if d >= 0.05 && d <= 600.0 { return d }
                }
                if let startTs = msgTsSec, ts > startTs {
                    let d = ts - startTs
                    if d >= 0.05 && d <= 600.0 { return d }
                }
                return nil
            }()

            let ctxWin = modelContextWindows[model] ?? modelContextWindows[rawModel]
            cursor.piStepCounter += 1
            let entryId = (obj["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "\(cursor.piStepCounter)"

            out.append(TurnRecord(
                dedupKey: "pi:\(cursor.conversationId):\(entryId)",
                conversationId: cursor.conversationId,
                stepIndex: cursor.piStepCounter,
                timestamp: ts,
                source: cursor.source,
                model: model,
                project: cursor.project,
                title: cursor.title.isEmpty ? String(cursor.conversationId.prefix(8)) : cursor.title,
                inputTokens: inTok,
                cacheReadTokens: cacheRead,
                cacheWriteTokens: cacheWrite,
                outputTokens: outTok,
                reasoningTokens: reasTok,
                toolNames: tools,
                contextWindow: ctxWin,
                durationSec: durSec,
                ttftSec: nil,
                decodeSec: nil
            ))
        }
        return out
    }

    // MARK: - Gemini CLI (`~/.gemini/tmp/<projectHash>/chats/session-*.{json,jsonl}`)

    /// Parses a monolithic Gemini CLI `session-*.json` file.
    /// Invariant: `tokens.input` includes `tokens.cached`, while `tokens.thoughts` is separate from `tokens.output`
    /// -> `inputTokens = max(0, input - cached) + tool`, `cacheReadTokens = cached`,
    /// `reasoningTokens = thoughts`, `outputTokens = output + thoughts` (unless `total` indicates already bundled).
    public static func parseGeminiCliSessionJSON(
        _ data: Data,
        fallbackSessionId: String,
        projectMap: [String: String] = [:],
        defaultProject: String = "(无工作区)"
    ) -> [TurnRecord] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let messages = root["messages"] as? [[String: Any]] else {
            return []
        }
        let sessionId = (root["sessionId"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackSessionId
        let projHash = (root["projectHash"] as? String) ?? ""
        let resolvedProject: String = {
            if !projHash.isEmpty, let mapped = projectMap[projHash], !mapped.isEmpty {
                return extractProjectName(from: mapped)
            }
            return defaultProject
        }()
        let fallbackTs = TimestampParser.parse(root["lastUpdated"] as? String)
            ?? TimestampParser.parse(root["startTime"] as? String)

        var title = String(sessionId.prefix(8))
        for msg in messages {
            if (msg["type"] as? String) == "user" {
                let raw = extractGeminiMessageText(msg["content"])
                let clean = cleanTitle(raw)
                if !clean.isEmpty {
                    title = clean
                    break
                }
            }
        }

        var out: [TurnRecord] = []
        var stepIdx = 0
        for msg in messages {
            stepIdx += 1
            if let rec = parseGeminiMessageObject(
                msg,
                sessionId: sessionId,
                stepIndex: stepIdx,
                project: resolvedProject,
                title: title,
                fallbackTs: fallbackTs
            ) {
                out.append(rec)
            }
        }
        return out
    }

    /// Parses newly appended lines for Gemini CLI `session-*.jsonl` files.
    public static func parseGeminiCliLines(
        _ lines: [Data],
        cursor: inout FileCursor,
        projectMap: [String: String] = [:]
    ) -> [TurnRecord] {
        var out: [TurnRecord] = []
        for lineData in lines {
            guard let msg = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }
            if let sid = msg["sessionId"] as? String, !sid.isEmpty {
                if cursor.title == String(cursor.conversationId.prefix(8)) { cursor.title = "" }
                cursor.conversationId = sid
            }
            if let ph = msg["projectHash"] as? String, !ph.isEmpty, let mapped = projectMap[ph], !mapped.isEmpty {
                cursor.project = extractProjectName(from: mapped)
            }
            let mType = msg["type"] as? String ?? ""
            if mType == "user" {
                if cursor.title.isEmpty || cursor.title == String(cursor.conversationId.prefix(8)) {
                    let clean = cleanTitle(extractGeminiMessageText(msg["content"]))
                    if !clean.isEmpty { cursor.title = clean }
                }
                continue
            }
            cursor.geminiStepCounter += 1
            let title = cursor.title.isEmpty ? String(cursor.conversationId.prefix(8)) : cursor.title
            if let rec = parseGeminiMessageObject(
                msg,
                sessionId: cursor.conversationId,
                stepIndex: cursor.geminiStepCounter,
                project: cursor.project,
                title: title,
                fallbackTs: nil
            ) {
                out.append(rec)
            }
        }
        return out
    }

    private static func extractGeminiMessageText(_ content: Any?) -> String {
        if let s = content as? String { return s }
        if let arr = content as? [[String: Any]] {
            return arr.compactMap { $0["text"] as? String }.joined(separator: " ")
        }
        return ""
    }

    private static func parseGeminiMessageObject(
        _ msg: [String: Any],
        sessionId: String,
        stepIndex: Int,
        project: String,
        title: String,
        fallbackTs: TimeInterval?
    ) -> TurnRecord? {
        let mType = (msg["type"] as? String) ?? ""
        guard mType == "gemini" || mType == "assistant" else { return nil }
        guard let tokens = msg["tokens"] as? [String: Any] else { return nil }

        let rawIn = max(0, int64Val(tokens["input"]))
        let cached = max(0, int64Val(tokens["cached"]))
        let toolTok = max(0, int64Val(tokens["tool"]))
        let rawOut = max(0, int64Val(tokens["output"]))
        let thoughts = max(0, int64Val(tokens["thoughts"]))
        let reportedTotal = int64Val(tokens["total"])

        let uncachedIn = max(0, rawIn - cached) + toolTok
        let outTok: Int64
        let reasTok: Int64
        if reportedTotal > 0 && (rawIn + rawOut + toolTok == reportedTotal) && thoughts <= rawOut {
            outTok = rawOut
            reasTok = thoughts
        } else {
            reasTok = thoughts
            outTok = rawOut + thoughts
        }
        if uncachedIn == 0 && cached == 0 && outTok == 0 { return nil }

        guard let ts = TimestampParser.parse(msg["timestamp"] as? String) ?? fallbackTs else {
            return nil
        }
        let model = PricingCatalog.normalizeModelName((msg["model"] as? String) ?? "gemini-2.5-pro")
        var tools: [String] = []
        if let arr = msg["toolCalls"] as? [[String: Any]] {
            tools.reserveCapacity(arr.count)
            for tc in arr {
                if let name = tc["name"] as? String, !name.isEmpty {
                    tools.append(name)
                }
            }
        }
        let msgId = (msg["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "\(stepIndex)"
        return TurnRecord(
            dedupKey: "gemini:\(sessionId):\(msgId)",
            conversationId: sessionId,
            stepIndex: stepIndex,
            timestamp: ts,
            source: .geminiCli,
            model: model,
            project: project,
            title: title,
            inputTokens: uncachedIn,
            cacheReadTokens: cached,
            cacheWriteTokens: 0,
            outputTokens: outTok,
            reasoningTokens: reasTok,
            toolNames: tools,
            contextWindow: nil
        )
    }

    // MARK: - OpenCode (`opencode.db` SQLite + legacy `storage/message/**/*.json`)

    /// Parses an OpenCode assistant message JSON object (shared by `opencode.db` `message.data` and legacy JSON files).
    /// Unified `dedupKey = "opencode:\(sessionId):\(msgId)"` ensures zero duplicates across SQLite & legacy JSON.
    public static func parseOpenCodeMessageJSON(
        _ obj: [String: Any],
        fallbackSessionId: String,
        fallbackMsgId: String,
        project: String,
        title: String,
        toolNames: [String] = [],
        stepIndex: Int = 1,
        fallbackTimestampSec: TimeInterval? = nil
    ) -> TurnRecord? {
        guard (obj["role"] as? String) == "assistant" else { return nil }
        guard let tokens = obj["tokens"] as? [String: Any] else { return nil }

        let inTok = max(0, int64Val(tokens["input"]))
        let cache = tokens["cache"] as? [String: Any]
        let cacheRead = max(0, int64Val(cache?["read"]))
        let cacheWrite = max(0, int64Val(cache?["write"]))
        let rawOut = max(0, int64Val(tokens["output"]))
        let rawReas = max(0, int64Val(tokens["reasoning"]))
        let reportedTotal = int64Val(tokens["total"])

        let outTok: Int64
        let reasTok: Int64
        if reportedTotal > 0 && (inTok + rawOut + cacheRead + cacheWrite == reportedTotal) && rawReas <= rawOut {
            outTok = rawOut
            reasTok = rawReas
        } else {
            reasTok = rawReas
            outTok = rawOut + rawReas
        }
        if inTok == 0 && cacheRead == 0 && cacheWrite == 0 && outTok == 0 { return nil }

        let sessionId = (obj["sessionID"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackSessionId
        let msgId = (obj["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackMsgId

        let timeObj = obj["time"] as? [String: Any]
        let createdSec = epochSeconds(timeObj?["created"]) ?? epochSeconds(obj["timestamp"])
        let completedSec = epochSeconds(timeObj?["completed"])
        guard let ts = completedSec ?? createdSec ?? fallbackTimestampSec else { return nil }

        var durSec: Double? = nil
        if let c0 = createdSec, let c1 = completedSec, c1 > c0 {
            let d = c1 - c0
            if d >= 0.05 && d <= 600.0 { durSec = d }
        }

        let modelDict = obj["model"] as? [String: Any]
        let rawModel = (obj["modelID"] as? String)
            ?? (modelDict?["modelID"] as? String)
            ?? (obj["model"] as? String)
            ?? "opencode"
        let model = PricingCatalog.normalizeModelName(rawModel.isEmpty ? "opencode" : rawModel)
        let resolvedTitle = title.isEmpty ? String(sessionId.prefix(8)) : title

        return TurnRecord(
            dedupKey: "opencode:\(sessionId):\(msgId)",
            conversationId: sessionId,
            stepIndex: stepIndex,
            timestamp: ts,
            source: .openCode,
            model: model,
            project: project.isEmpty ? "(无工作区)" : project,
            title: resolvedTitle,
            inputTokens: inTok,
            cacheReadTokens: cacheRead,
            cacheWriteTokens: cacheWrite,
            outputTokens: outTok,
            reasoningTokens: reasTok,
            toolNames: toolNames,
            contextWindow: nil,
            durationSec: durSec
        )
    }

    // MARK: - Cline (`ui_messages.json` + `task_metadata.json`)

    /// Parses a Cline task directory (`ui_messages.json` + optional `task_metadata.json`).
    /// `dedupKey = "cline:\(taskId):\(tsMs)"` is stable across full-file rewrites and IDE symlinks.
    public static func parseClineTask(
        taskId: String,
        uiMessagesData: Data,
        taskMetadataData: Data?
    ) -> [TurnRecord] {
        guard let entries = try? JSONSerialization.jsonObject(with: uiMessagesData) as? [[String: Any]] else {
            return []
        }

        var modelTimeline: [(tsMs: Int64, model: String)] = []
        var fallbackContextProject = "(无工作区)"
        var project = "(无工作区)"
        if let metaData = taskMetadataData,
           let meta = try? JSONSerialization.jsonObject(with: metaData) as? [String: Any] {
            if let usages = meta["model_usage"] as? [[String: Any]] {
                for u in usages {
                    guard let mid = u["model_id"] as? String, !mid.isEmpty else { continue }
                    let rawTs = int64Val(u["ts"])
                    let tsMs = (rawTs > 0 && rawTs < 1_000_000_000_000) ? rawTs * 1000 : rawTs
                    modelTimeline.append((tsMs, PricingCatalog.normalizeModelName(mid)))
                }
                modelTimeline.sort { $0.tsMs < $1.tsMs }
            }
            if let files = meta["files_in_context"] as? [[String: Any]] {
                for f in files {
                    if let p = f["path"] as? String, !p.isEmpty {
                        let candidate = inferProjectFromFilePath(p)
                        if candidate != "(无工作区)" {
                            fallbackContextProject = candidate
                            break
                        }
                    }
                }
            }
        }

        var title = String(taskId.prefix(8))
        for entry in entries {
            if (entry["type"] as? String) == "say",
               (entry["say"] as? String) == "text",
               let txt = entry["text"] as? String {
                let clean = cleanTitle(txt)
                if !clean.isEmpty {
                    title = clean
                    break
                }
            }
        }

        var out: [TurnRecord] = []
        var stepIdx = 0

        for entry in entries {
            let eType = entry["type"] as? String ?? ""
            let say = entry["say"] as? String ?? ""
            let ask = entry["ask"] as? String ?? ""

            if eType == "say" && say == "api_req_started" {
                let rawTs = int64Val(entry["ts"])
                guard rawTs > 0 else { continue }
                let tsMs = rawTs < 1_000_000_000_000 ? rawTs * 1000 : rawTs
                let tsSec = Double(tsMs) / 1000.0

                let infoObj: [String: Any]?
                if let dict = entry["text"] as? [String: Any] {
                    infoObj = dict
                } else if let textStr = entry["text"] as? String,
                          let textData = textStr.data(using: .utf8) {
                    infoObj = try? JSONSerialization.jsonObject(with: textData) as? [String: Any]
                } else {
                    infoObj = nil
                }
                guard let info = infoObj else { continue }

                if project == "(无工作区)", let reqText = info["request"] as? String {
                    if let cwdProj = extractClineCwdProject(from: reqText) {
                        project = cwdProj
                    }
                }

                let inTok = max(0, int64Val(info["tokensIn"]))
                let outTok = max(0, int64Val(info["tokensOut"]))
                let cacheRead = max(0, int64Val(info["cacheReads"]))
                let cacheWrite = max(0, int64Val(info["cacheWrites"]))
                if inTok == 0 && outTok == 0 && cacheRead == 0 && cacheWrite == 0 { continue }

                let rawReas = max(int64Val(info["reasoningTokens"]), int64Val(info["thoughtsTokens"]))
                let reasTok = min(max(0, rawReas), outTok)

                let resolvedModel: String = {
                    if let matched = modelTimeline.last(where: { $0.tsMs <= tsMs }) {
                        return matched.model
                    }
                    return modelTimeline.first?.model ?? "cline-unknown"
                }()

                stepIdx += 1
                out.append(TurnRecord(
                    dedupKey: "cline:\(taskId):\(tsMs)",
                    conversationId: taskId,
                    stepIndex: stepIdx,
                    timestamp: tsSec,
                    source: .cline,
                    model: resolvedModel,
                    project: project,
                    title: title,
                    inputTokens: inTok,
                    cacheReadTokens: cacheRead,
                    cacheWriteTokens: cacheWrite,
                    outputTokens: outTok,
                    reasoningTokens: reasTok,
                    toolNames: [],
                    contextWindow: nil
                ))
            } else if !out.isEmpty {
                // Attach tool/command calls to the most recent api_req_started turn
                if (eType == "say" && say == "tool") || (eType == "ask" && ask == "tool") {
                    if let textStr = entry["text"] as? String,
                       let textData = textStr.data(using: .utf8),
                       let tObj = try? JSONSerialization.jsonObject(with: textData) as? [String: Any],
                       let toolName = tObj["tool"] as? String, !toolName.isEmpty {
                        out[out.count - 1].toolNames.append(toolName)
                    }
                } else if eType == "ask" && ask == "command" {
                    out[out.count - 1].toolNames.append("execute_command")
                }
            }
        }

        // Prefer CWD project discovered in requests; fall back to files_in_context if absent
        let resolvedProject = (project != "(无工作区)") ? project : fallbackContextProject
        if resolvedProject != "(无工作区)" {
            for idx in out.indices where out[idx].project == "(无工作区)" {
                out[idx].project = resolvedProject
            }
        }
        return out
    }

    private static func epochSeconds(_ any: Any?) -> TimeInterval? {
        if let n = any as? NSNumber {
            let v = n.doubleValue
            guard v > 0 else { return nil }
            return v > 1_000_000_000_000.0 ? (v / 1000.0) : v
        }
        if let s = any as? String {
            return TimestampParser.parse(s)
        }
        return nil
    }

    private static func extractClineCwdProject(from req: String) -> String? {
        guard let range = req.range(of: "Current Working Directory") else { return nil }
        let tail = String(req[range.upperBound...].prefix(260))
        if let firstLine = tail.split(whereSeparator: { $0.isNewline }).first {
            let line = String(firstLine)
            if let open = line.firstIndex(of: "("), let close = line[open...].firstIndex(of: ")") {
                let inside = String(line[line.index(after: open)..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
                if inside.hasPrefix("/") {
                    let name = extractProjectName(from: inside)
                    if name != "(无工作区)" { return name }
                }
            }
            if let colon = line.firstIndex(of: ":") {
                let after = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if after.hasPrefix("/") {
                    let name = extractProjectName(from: after)
                    if name != "(无工作区)" { return name }
                }
            }
        }
        return nil
    }

    private static func inferProjectFromFilePath(_ rawPath: String) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return "(无工作区)" }
        let url = URL(fileURLWithPath: trimmed)
        let dir = url.pathExtension.isEmpty ? url : url.deletingLastPathComponent()
        return extractProjectName(from: dir.path)
    }
    /// Extracts nanosecond timestamps (field 1 start, field 6 first token, field 7 completed)
    /// and token usage thinking/reasoning tokens (field 9 -> subfield 9.9).
    public static func parseAntigravityStepMetadataTiming(_ data: Data) -> StepTiming? {
        return data.withUnsafeBytes { raw -> StepTiming? in
            let bytes = raw.bindMemory(to: UInt8.self)
            let n = bytes.count
            var i = 0
            var tStart: Double = 0
            var tFirst: Double = 0
            var tDone: Double = 0
            var reasoningTok: Int64? = nil
            var sawTokenUsage = false

            while i < n {
                guard let tag = readVarint(bytes, n, &i) else { break }
                let fn = tag >> 3
                let wt = tag & 7
                switch wt {
                case 0:
                    guard readVarint(bytes, n, &i) != nil else { i = n; break }
                case 1:
                    if i + 8 > n { i = n; break }
                    i += 8
                case 2:
                    guard let len64 = readVarint(bytes, n, &i) else { i = n; break }
                    let len = Int(len64)
                    if len < 0 || i + len > n { i = n; break }
                    if fn == 1 || fn == 6 || fn == 7 {
                        let ts = parseProtoTimestamp(bytes, start: i, end: i + len)
                        if fn == 1 { tStart = ts }
                        else if fn == 6 { tFirst = ts }
                        else if fn == 7 { tDone = ts }
                    } else if fn == 9 {
                        sawTokenUsage = true
                        if let rt = parseProtoTokenUsageReasoning(bytes, start: i, end: i + len) {
                            reasoningTok = rt
                        }
                    }
                    i += len
                case 5:
                    if i + 4 > n { i = n; break }
                    i += 4
                default:
                    i = n
                }
            }

            var duration: Double? = nil
            var ttft: Double? = nil
            var decode: Double? = nil
            let startTs: Double? = tStart > 1_600_000_000.0 ? tStart : nil
            if let s = startTs, tDone > s {
                let d = tDone - s
                if d >= 0.05 && d <= 600.0 {
                    duration = d
                    if tFirst > s && tFirst <= tDone + 0.05 {
                        let candidateTtft = tFirst - s
                        if candidateTtft >= 0.01 && candidateTtft <= 300.0 {
                            ttft = candidateTtft
                        }
                        if tDone > tFirst {
                            decode = tDone - tFirst
                        }
                    }
                }
            }

            guard duration != nil || reasoningTok != nil else { return nil }
            return StepTiming(
                durationSec: duration,
                ttftSec: ttft,
                decodeSec: decode,
                reasoningTokens: reasoningTok,
                startTimestamp: startTs,
                hasTokenUsage: sawTokenUsage
            )
        }
    }

    private static func parseProtoTokenUsageReasoning(_ bytes: UnsafeBufferPointer<UInt8>, start: Int, end: Int) -> Int64? {
        var i = start
        var thinkingTok: Int64? = nil
        while i < end {
            guard let tag = readVarint(bytes, end, &i) else { break }
            let fn = tag >> 3
            let wt = tag & 7
            switch wt {
            case 0:
                guard let v = readVarint(bytes, end, &i) else { return thinkingTok }
                if fn == 9, v <= UInt64(Int64.max) {
                    thinkingTok = Int64(v)
                }
            case 1:
                if i + 8 > end { return thinkingTok }
                i += 8
            case 2:
                guard let ln = readVarint(bytes, end, &i) else { return thinkingTok }
                let l = Int(ln)
                if l < 0 || i + l > end { return thinkingTok }
                i += l
            case 5:
                if i + 4 > end { return thinkingTok }
                i += 4
            default:
                return thinkingTok
            }
        }
        return thinkingTok
    }

    private static func readVarint(_ bytes: UnsafeBufferPointer<UInt8>, _ n: Int, _ i: inout Int) -> UInt64? {
        var val: UInt64 = 0
        var shift: UInt64 = 0
        while i < n && shift < 64 {
            let b = bytes[i]
            i += 1
            val |= UInt64(b & 0x7F) << shift
            if (b & 0x80) == 0 { return val }
            shift += 7
        }
        return nil
    }

    private static func parseProtoTimestamp(_ bytes: UnsafeBufferPointer<UInt8>, start: Int, end: Int) -> Double {
        var i = start
        var sec: UInt64 = 0
        var nanos: UInt64 = 0
        while i < end {
            guard let tag = readVarint(bytes, end, &i) else { break }
            let fn = tag >> 3
            let wt = tag & 7
            switch wt {
            case 0:
                guard let v = readVarint(bytes, end, &i) else { return 0 }
                if fn == 1 { sec = v }
                else if fn == 2 { nanos = v }
            case 1:
                i = min(end, i + 8)
            case 2:
                guard let ln = readVarint(bytes, end, &i) else { return 0 }
                i = min(end, i + Int(ln))
            case 5:
                i = min(end, i + 4)
            default:
                return 0
            }
        }
        guard sec > 0 else { return 0 }
        return Double(sec) + Double(nanos) / 1_000_000_000.0
    }

    private static func int64Val(_ any: Any?) -> Int64 {
        if let n = any as? NSNumber { return n.int64Value }
        if let i = any as? Int64 { return i }
        if let i = any as? Int { return Int64(i) }
        if let s = any as? String, let i = Int64(s) { return i }
        return 0
    }

    private static func cleanTitle(_ raw: String) -> String {
        let trimmed = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("<") else { return "" }
        if trimmed.count > 64 {
            return String(trimmed.prefix(64)) + "…"
        }
        return trimmed
    }

    private static func isOrcaWorkspacePath(_ path: String) -> Bool {
        path.contains("/orca/workspaces/") || path.contains("-orca-workspaces-")
    }

    private static func containsOrcaPromptMarker(_ text: String) -> Bool {
        let head = text.prefix(2048)
        return head.contains("You are working inside Orca")
            || head.contains("orca_session_id:")
            || head.contains("ORCA_SESSION_ID:")
            || head.contains("[Orca:")
    }

    /// Extracts a readable session title from Pi/Claude user prompts, stripping Orca worker or saved-history preambles.
    private static func cleanPiPromptTitle(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("You are working inside Orca") {
            if let range = text.range(of: "=== TASK ===") {
                text = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if let range = text.range(of: "\n---\n") {
                text = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            while text.hasPrefix("#") {
                text.removeFirst()
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if text.hasPrefix("The saved chat history below provides context"),
                  let range = text.range(of: "Use the current user message for instructions.") {
            text = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Prefer the first non-empty line when the prompt is multi-line structured text
        if let firstLine = text.split(whereSeparator: { $0.isNewline }).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            let clean = cleanTitle(String(firstLine))
            if !clean.isEmpty { return clean }
        }
        return cleanTitle(text)
    }
}
