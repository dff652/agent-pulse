import AgentPulseCore
import Foundation
import SQLite3

var passed = 0
var failed = 0

func expect(_ condition: Bool, _ msg: String, file: String = #file, line: Int = #line) {
    if condition {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL [\(URL(fileURLWithPath: file).lastPathComponent):\(line)] \(msg)\n", stderr)
    }
}

func makeTempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("agent-pulse-test-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

// 1. Test Antigravity / Orca parser + dedup + incremental tailing
do {
    let tmp = makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmp) }
    let f = tmp.appendingPathComponent("transcript.jsonl")
    let line1 = #"{"step_index":1,"created_at":"2026-12-16T08:00:00Z","model":"gemini-4-neon-xhigh","input_tokens":20000,"cache_read_tokens":80000,"output_tokens":1500,"tool_calls":[{"name":"read_file"},{"name":"run_command"}]}"# + "\n"
    let line2 = #"{"step_index":2,"created_at":"2026-12-16T08:01:00Z","content":"plain user msg without tokens"}"# + "\n"
    try (line1 + line2).write(to: f, atomically: true, encoding: .utf8)

    var cursor = FileCursor(path: f.path, source: .agyOrca, conversationId: "conv-1", project: "demo-proj", title: "Demo")
    let firstLines = LogParsers.readAppendedLines(cursor: &cursor)
    let firstRecs = LogParsers.parseAntigravityLines(firstLines, cursor: &cursor)
    expect(firstRecs.count == 1, "Expected 1 AGY record, got \(firstRecs.count)")
    expect(firstRecs.first?.inputTokens == 20000, "AGY input tokens")
    expect(firstRecs.first?.cacheReadTokens == 80000, "AGY cache read tokens")
    expect(firstRecs.first?.outputTokens == 1500, "AGY output tokens")
    expect(firstRecs.first?.effectiveTokens == 21500, "AGY effective tokens (input + cacheWrite + output)")
    expect(firstRecs.first?.toolNames == ["read_file", "run_command"], "AGY tools")
    expect(abs((firstRecs.first?.cacheHitPct ?? 0) - 80.0) < 0.01, "AGY cache hit should be 80%")

    // Incremental append should ONLY parse the newly appended line
    let line3 = #"{"step_index":5,"created_at":"2026-12-16T08:02:00Z","model":"gemini-4-neon-xhigh","input_tokens":180000,"cache_read_tokens":20000,"output_tokens":900}"# + "\n"
    let fh = try FileHandle(forWritingTo: f)
    try fh.seekToEnd()
    try fh.write(contentsOf: Data(line3.utf8))
    try fh.close()

    let appendedLines = LogParsers.readAppendedLines(cursor: &cursor)
    expect(appendedLines.count == 1, "Incremental tail should read only 1 new line, got \(appendedLines.count)")
    let appendedRecs = LogParsers.parseAntigravityLines(appendedLines, cursor: &cursor)
    expect(appendedRecs.count == 1 && appendedRecs[0].stepIndex == 5, "Appended stepIndex == 5")
}

// 2. Test Claude Code multi-block message.id deduplication + tool merging
do {
    let lines = [
        #"{"type":"user","sessionId":"cs-1","cwd":"/Users/test/my-repo","timestamp":"2026-12-16T08:00:00Z","message":{"content":"Fix login bug"}}"#,
        #"{"type":"assistant","sessionId":"cs-1","cwd":"/Users/test/my-repo","timestamp":"2026-12-16T08:00:05.100Z","message":{"id":"msg_123","model":"google/models/claude-sonnet-5","usage":{"input_tokens":10000,"cache_creation_input_tokens":5000,"cache_read_input_tokens":85000,"output_tokens":400},"content":[{"type":"thinking","thinking":"..."}]}}"#,
        #"{"type":"assistant","sessionId":"cs-1","cwd":"/Users/test/my-repo","timestamp":"2026-12-16T08:00:05.500Z","message":{"id":"msg_123","model":"google/models/claude-sonnet-5","usage":{"input_tokens":10000,"cache_creation_input_tokens":5000,"cache_read_input_tokens":85000,"output_tokens":400},"content":[{"type":"tool_use","name":"Bash"}]}}"#,
    ].map { Data($0.utf8) }

    var cursor = FileCursor(path: "/tmp/c.jsonl", source: .claudeCode, conversationId: "cs-1", project: "(无工作区)", title: "")
    let recs = LogParsers.parseClaudeLines(lines, cursor: &cursor)
    expect(recs.count == 1, "Claude multi-block lines with same message.id must collapse to 1 TurnRecord, got \(recs.count)")
    expect(recs.first?.project == "my-repo", "Claude project from cwd")
    expect(recs.first?.title == "Fix login bug", "Claude title from first user msg")
    expect(recs.first?.model == "claude-sonnet-5", "Normalized model prefix stripped")
    expect(recs.first?.inputTokens == 10000 && recs.first?.cacheWriteTokens == 5000 && recs.first?.cacheReadTokens == 85000 && recs.first?.outputTokens == 400, "Claude tokens preserved without double-counting")
    expect(recs.first?.toolNames == ["Bash"], "Claude tools merged from second block")
}

// 3. Test Codex cached_input_tokens subtraction + duplicate total_token_usage dedup + timing/TTFT extraction
do {
    let lines = [
        #"{"type":"session_meta","payload":{"id":"codex-1","cwd":"/Users/test/ie-platform"}}"#,
        #"{"type":"turn_context","payload":{"model":"gpt-6.3-astra","cwd":"/Users/test/ie-platform"}}"#,
        #"{"type":"event_msg","timestamp":"2026-12-16T08:09:50.000Z","payload":{"type":"task_started"}}"#,
        #"{"type":"event_msg","timestamp":"2026-12-16T08:09:53.000Z","payload":{"type":"item_completed","started_at_ms":1797408592500,"completed_at_ms":1797408593000}}"#,
        #"{"type":"response_item","payload":{"type":"custom_tool_call","name":"exec"}}"#,
        #"{"type":"event_msg","timestamp":"2026-12-16T08:10:00.000Z","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":200000,"cached_input_tokens":180000,"cache_write_input_tokens":0,"output_tokens":500},"total_token_usage":{"input_tokens":200000,"cached_input_tokens":180000,"output_tokens":500},"model_context_window":258400}}}"#,
        #"{"type":"event_msg","timestamp":"2026-12-16T08:10:01.000Z","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":200000,"cached_input_tokens":180000,"cache_write_input_tokens":0,"output_tokens":500},"total_token_usage":{"input_tokens":200000,"cached_input_tokens":180000,"output_tokens":500},"model_context_window":258400}}}"#,
    ].map { Data($0.utf8) }

    var cursor = FileCursor(path: "/tmp/x.jsonl", source: .codex, conversationId: "codex-1", project: "(无工作区)", title: "")
    let recs = LogParsers.parseCodexLines(lines, cursor: &cursor)
    expect(recs.count == 1, "Codex duplicate total_token_usage snapshot must be deduplicated, got \(recs.count)")
    expect(recs.first?.inputTokens == 20000, "Codex uncached input must subtract cached_input_tokens (200000 - 180000 = 20000), got \(recs.first?.inputTokens ?? -1)")
    expect(recs.first?.cacheReadTokens == 180000, "Codex cached input == 180000")
    expect(recs.first?.totalInputTokens == 200000, "Codex totalInputTokens == 200000")
    expect(recs.first?.contextWindow == 258400, "Codex context window parsed")
    expect(recs.first?.toolNames == ["exec"], "Codex pending tools attached")
    expect(abs((recs.first?.durationSec ?? 0) - 10.0) < 0.05, "Codex turn duration == 10.0s, got \(recs.first?.durationSec ?? -1)")
    expect(abs((recs.first?.ttftSec ?? 0) - 2.5) < 0.05, "Codex TTFT == 2.5s, got \(recs.first?.ttftSec ?? -1)")
    expect(abs((recs.first?.outputTokPerSec ?? 0) - 50.0) < 0.5, "Codex output speed == 50.0 tok/s, got \(recs.first?.outputTokPerSec ?? -1)")
}

// Helper to encode Antigravity steps.metadata protobuf with f1 (start), f6 (first token), f7 (done)
func encodeVarint(_ v: UInt64) -> [UInt8] {
    var val = v
    var out: [UInt8] = []
    while true {
        let byte = UInt8(val & 0x7F)
        val >>= 7
        if val == 0 {
            out.append(byte)
            break
        } else {
            out.append(byte | 0x80)
        }
    }
    return out
}

func encodeTimestampField(fieldNum: UInt64, sec: UInt64, nanos: UInt64 = 0) -> [UInt8] {
    var inner: [UInt8] = []
    inner.append(contentsOf: encodeVarint((1 << 3) | 0))
    inner.append(contentsOf: encodeVarint(sec))
    if nanos > 0 {
        inner.append(contentsOf: encodeVarint((2 << 3) | 0))
        inner.append(contentsOf: encodeVarint(nanos))
    }
    var msg: [UInt8] = []
    msg.append(contentsOf: encodeVarint((fieldNum << 3) | 2))
    msg.append(contentsOf: encodeVarint(UInt64(inner.count)))
    msg.append(contentsOf: inner)
    return msg
}

func makeStepMetadataBlob(startSec: UInt64, ttftSec: UInt64, totalSec: UInt64) -> Data {
    var bytes: [UInt8] = []
    bytes.append(contentsOf: encodeTimestampField(fieldNum: 1, sec: startSec))
    bytes.append(contentsOf: encodeTimestampField(fieldNum: 6, sec: startSec + ttftSec))
    bytes.append(contentsOf: encodeTimestampField(fieldNum: 7, sec: startSec + totalSec))
    return Data(bytes)
}

// 3b. Test Antigravity steps.metadata protobuf wire timing decoder
do {
    let blob = makeStepMetadataBlob(startSec: 1_797_417_900, ttftSec: 4, totalSec: 10)
    let timing = LogParsers.parseAntigravityStepMetadataTiming(blob)
    expect(timing != nil, "Protobuf timing should parse cleanly")
    expect(abs((timing?.durationSec ?? 0) - 10.0) < 0.01, "Protobuf duration == 10.0s")
    expect(abs((timing?.ttftSec ?? 0) - 4.0) < 0.01, "Protobuf TTFT == 4.0s")
    expect(abs((timing?.decodeSec ?? 0) - 6.0) < 0.01, "Protobuf decode == 6.0s")
}

// 4. Test SettingsStore persistence + sanitization + PricingCatalog save/reset
do {
    let tmp = makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmp) }

    let settingsURL = tmp.appendingPathComponent("settings.json")
    let store = SettingsStore(fileURL: settingsURL)
    expect(store.get() == .default, "Fresh SettingsStore returns default settings")

    let updated = store.update { s in
        s.menuBarMode = "live_tpm"
        s.contextWarnThreshold = 120_000
        s.contextCriticalThreshold = 100_000 // lower than warn — sanitize must raise to warn + 20_000
        s.activeAlertWindowMinutes = 20
        s.mutedAlertIds = ["alert-1"]
    }
    expect(updated.menuBarMode == "live_tpm", "menuBarMode persisted")
    expect(updated.contextCriticalThreshold == 140_000, "sanitize enforces critical >= warn + 20K, got \(updated.contextCriticalThreshold)")

    let reloaded = SettingsStore(fileURL: settingsURL).get()
    expect(reloaded == updated, "SettingsStore reloads exact saved settings from disk")

    let pricingURL = tmp.appendingPathComponent("pricing.json")
    let catalog = PricingCatalog(configURL: pricingURL)
    let customPrice = ModelPrice(inputPerMillion: 9.0, cacheReadPerMillion: 0.9, cacheWritePerMillion: 9.0, outputPerMillion: 36.0, contextWindow: 500_000)
    catalog.saveOverrides(["gemini-4-neon": customPrice, "my-local-model": customPrice])
    expect(catalog.price(for: "gemini-4-neon-xhigh").inputPerMillion == 9.0, "Pricing override applied immediately")
    expect(catalog.allEffectiveRules().contains { $0.prefix == "my-local-model" }, "Custom prefix included in allEffectiveRules")

    let reloadedCatalog = PricingCatalog(configURL: pricingURL)
    expect(reloadedCatalog.price(for: "my-local-model-v1").outputPerMillion == 36.0, "Pricing overrides persist across reload")

    reloadedCatalog.resetToDefaults()
    expect(reloadedCatalog.price(for: "gemini-4-neon-xhigh").inputPerMillion == 2.50, "resetToDefaults restores built-in pricing")
    expect(!FileManager.default.fileExists(atPath: pricingURL.path), "resetToDefaults removes override file")
}

// 5. Test end-to-end TelemetryStore: TPM / effective TPM / out tok/s, active vs historical alert denoising, mute, displayLabel, range & CSV
do {
    let tmp = makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmp) }

    let agyBrain = tmp.appendingPathComponent(".gemini/antigravity/brain/sess-alert/.system_generated/logs")
    let oldBrain = tmp.appendingPathComponent(".gemini/antigravity/brain/sess-old/.system_generated/logs")
    let orcaBrain = tmp.appendingPathComponent("Library/Application Support/orca/agy-sessions/hash1/brain/sess-orca/.system_generated/logs")
    try FileManager.default.createDirectory(at: agyBrain, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: oldBrain, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: orcaBrain, withIntermediateDirectories: true)

    // Pin 'now' to 14:00 local time so -2h (12:00) is always within the same local calendar day
    let now = Calendar.current.date(bySettingHour: 14, minute: 0, second: 0, of: Date())!
    let iso = ISO8601DateFormatter()
    let t1 = iso.string(from: now.addingTimeInterval(-40))
    let t2 = iso.string(from: now.addingTimeInterval(-10))
    let tOld = iso.string(from: now.addingTimeInterval(-7200)) // 2 hours ago (> default 30m active alert window)

    // sess-alert: turn 1 has 90% cache hit, turn 2 hits 280K context AND drops cache hit to 10% (active alerts!)
    let agyLog = [
        #"{"step_index":1,"created_at":"\#(t1)","model":"gemini-4-neon-xhigh","input_tokens":10000,"cache_read_tokens":90000,"output_tokens":1000,"tool_calls":[{"name":"read_file"}]}"#,
        #"{"step_index":2,"created_at":"\#(t2)","model":"gemini-4-neon-xhigh","input_tokens":252000,"cache_read_tokens":28000,"output_tokens":1200,"tool_calls":[{"name":"edit_file"}]}"#,
    ].joined(separator: "\n") + "\n"
    try agyLog.write(to: agyBrain.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

    // sess-old: 2 hours ago, hits 260K context -> should land in historicalAlerts, NOT active alerts
    let oldLog = #"{"step_index":1,"created_at":"\#(tOld)","model":"gemini-4-neon-xhigh","input_tokens":20000,"cache_read_tokens":240000,"output_tokens":600}"# + "\n"
    try oldLog.write(to: oldBrain.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

    // sess-orca: active 10s ago
    let orcaLog = #"{"step_index":1,"created_at":"\#(t2)","model":"gemini-4-neon-high","input_tokens":5000,"cache_read_tokens":45000,"output_tokens":800}"# + "\n"
    try orcaLog.write(to: orcaBrain.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

    // Create real Antigravity per-conversation SQLite DB with protobuf step timing for sess-alert:
    // step 1: output=1000, dur=10s, ttft=4s -> 100 tok/s
    // step 2: output=1200, dur=10s, ttft=6s -> 120 tok/s
    // Combined weighted avg = 2200 / 20s = 110.0 tok/s, avg TTFT = 5.0s
    let convsDir = tmp.appendingPathComponent(".gemini/antigravity/conversations")
    try FileManager.default.createDirectory(at: convsDir, withIntermediateDirectories: true)
    let convDbPath = convsDir.appendingPathComponent("sess-alert.db").path
    var dbHandle: OpaquePointer?
    if sqlite3_open(convDbPath, &dbHandle) == SQLITE_OK, let h = dbHandle {
        sqlite3_exec(h, "CREATE TABLE steps (idx INTEGER PRIMARY KEY, metadata BLOB);", nil, nil, nil)
        let b1 = makeStepMetadataBlob(startSec: UInt64(now.timeIntervalSince1970) - 40, ttftSec: 4, totalSec: 10)
        let b2 = makeStepMetadataBlob(startSec: UInt64(now.timeIntervalSince1970) - 10, ttftSec: 6, totalSec: 10)
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(h, "INSERT INTO steps (idx, metadata) VALUES (?, ?);", -1, &stmt, nil) == SQLITE_OK, let st = stmt {
            for (stepIdx, blob) in [(1, b1), (2, b2)] {
                sqlite3_reset(st)
                sqlite3_bind_int64(st, 1, Int64(stepIdx))
                blob.withUnsafeBytes { raw in
                    _ = sqlite3_bind_blob(st, 2, raw.baseAddress, Int32(blob.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                }
                sqlite3_step(st)
            }
            sqlite3_finalize(st)
        }
        sqlite3_close(h)
    }

    let settingsStore = SettingsStore(fileURL: tmp.appendingPathComponent("settings.json"))
    let pricingCatalog = PricingCatalog(configURL: tmp.appendingPathComponent("pricing.json"))
    let store = TelemetryStore(paths: TelemetryPaths.defaultHome(tmp), pricing: pricingCatalog, settingsStore: settingsStore)
    let count = store.refreshIncremental()
    expect(count >= 4, "Store should parse 4 turns + timing enrichments, got \(count)")

    let snap = store.snapshot(range: .today, now: now)
    expect(snap.overall.reqs == 4, "Overall reqs == 4")
    expect(snap.overall.timedReqs == 2, "2 timed requests from sess-alert.db, got \(snap.overall.timedReqs)")
    expect(abs(snap.overall.avgOutputTokPerSec - 110.0) < 0.2, "Weighted avg speed == 110.0 tok/s, got \(snap.overall.avgOutputTokPerSec)")
    expect(abs(snap.overall.avgTtftSec - 5.0) < 0.05, "Avg TTFT == 5.0s, got \(snap.overall.avgTtftSec)")
    expect(abs(snap.livePulse.liveSpeedTokPerSec - 110.0) < 0.2 && snap.livePulse.liveSpeedWindow == "2m", "Live real speed == 110.0 tok/s (2m), got \(snap.livePulse.liveSpeedTokPerSec) (\(snap.livePulse.liveSpeedWindow))")
    expect(abs(snap.livePulse.liveTtftSec - 5.0) < 0.05, "Live TTFT == 5.0s, got \(snap.livePulse.liveTtftSec)")
    expect(snap.bySource.count == 2, "2 sources (agy-app + agy-orca)")
    expect(snap.livePulse.rpm1m == 3, "Live pulse 1m RPM == 3 (excludes 2h-old turn)")
    expect(snap.livePulse.totalTpm1m == 433_000, "Total 1m TPM == 433,000, got \(snap.livePulse.totalTpm1m)")
    expect(abs(snap.livePulse.totalTokPerSec1m - 7216.7) < 0.2, "Total 1m tok/s == 7216.7, got \(snap.livePulse.totalTokPerSec1m)")
    expect(snap.livePulse.effectiveTpm1m == 270_000, "Effective 1m TPM == 270,000 (excl. 163K cache reads), got \(snap.livePulse.effectiveTpm1m)")
    expect(abs(snap.livePulse.effectiveTokPerSec1m - 4500.0) < 0.1, "Effective 1m tok/s == 4500.0, got \(snap.livePulse.effectiveTokPerSec1m)")
    expect(snap.livePulse.effectiveTpm1m < snap.livePulse.totalTpm1m, "Effective TPM strictly less than total TPM when cache hits > 0")
    expect(snap.livePulse.outputTpm1m == 3_000, "Output 1m TPM == 3,000, got \(snap.livePulse.outputTpm1m)")
    expect(abs(snap.livePulse.outputTokPerSec1m - 50.0) < 0.01, "Output 1m tok/s == 50.0 (3000 / 60), got \(snap.livePulse.outputTokPerSec1m)")
    expect(formatRatePerSec(17_500) == "17.5K" && formatRatePerSec(873.4) == "873" && formatRatePerSec(3.4) == "3.4", "formatRatePerSec formatting")
    expect(snap.livePulse.activeSessionsCount == 2, "2 active sessions in last 2m")
    expect(snap.overall.estCostUsd > 0 && snap.overall.estCacheSavedUsd > 0, "Cost & cache savings positive")

    // Display label fallback when no workspace metadata
    if let firstActive = snap.livePulse.activeSessions.first {
        expect(firstActive.displayLabel != "(无工作区)" && !firstActive.displayLabel.isEmpty, "displayLabel never falls back to literal '(无工作区)', got \(firstActive.displayLabel)")
    }

    // Active vs Historical alert denoising
    let activeWatermark = snap.alerts.contains { $0.conversationId == "sess-alert" && $0.kind == "context_watermark" && $0.severity == "critical" && $0.isActive }
    let activeCliff = snap.alerts.contains { $0.conversationId == "sess-alert" && $0.kind == "cache_cliff" && $0.isActive }
    let oldInActive = snap.alerts.contains { $0.conversationId == "sess-old" }
    let oldInHistory = snap.historicalAlerts.contains { $0.conversationId == "sess-old" && $0.kind == "context_watermark" && !$0.isActive }
    expect(activeWatermark, "Should trigger active critical context_watermark alert for sess-alert")
    expect(activeCliff, "Should trigger active cache_cliff alert for sess-alert (90% -> 10%)")
    expect(!oldInActive, "2h-old alert must NOT pollute active alerts badge")
    expect(oldInHistory, "2h-old alert should be archived in historicalAlerts")

    // Alert muting
    if let firstAlertId = snap.alerts.first?.id {
        settingsStore.update { $0.mutedAlertIds.append(firstAlertId) }
        let mutedSnap = store.snapshot(range: .today, now: now)
        expect(mutedSnap.alerts.count == snap.alerts.count - 1, "Muted alert removed from active alerts")
        expect(mutedSnap.mutedAlertsCount == 1, "mutedAlertsCount == 1, got \(mutedSnap.mutedAlertsCount)")
    }

    let drill = store.sessionDrilldown(conversationId: "sess-alert")
    expect(drill?.turns.count == 2, "Drilldown should have 2 turns")
    expect(drill?.turns.last?.cacheCliff == true, "Turn 2 marked as cacheCliff")
    expect(abs((drill?.turns.first?.outputTokPerSec ?? 0) - 100.0) < 0.2, "Drilldown turn 1 speed == 100 tok/s")
    expect(abs((drill?.turns.first?.ttftSec ?? 0) - 4.0) < 0.05, "Drilldown turn 1 TTFT == 4.0s")

    let csv = store.exportSessionsCSV(range: .today, dateString: nil, sourceFilter: "all")
    expect(csv.hasPrefix("\u{FEFF}last_active,source,project"), "CSV starts with UTF-8 BOM + header")
    expect(csv.contains("sess-alert") && csv.contains("sess-orca"), "CSV includes both sessions")

    // Custom date range & auto-swap verification
    let df = DateFormatter()
    df.dateFormat = "yyyy-MM-dd"
    let todayStr = df.string(from: now)
    let yestStr = df.string(from: Calendar.current.date(byAdding: .day, value: -2, to: now)!)
    let rangeSnap = store.snapshot(range: .today, startDate: todayStr, endDate: yestStr, sourceFilter: "all", now: now)
    expect(!rangeSnap.isSingleDay && rangeSnap.byDay.count == 3, "Reversed start/end range auto-swaps and produces 3 continuous day buckets, got \(rangeSnap.byDay.count)")
    expect(rangeSnap.appName == AppInfo.name && rangeSnap.appVersion == AppInfo.version && rangeSnap.repoUrl == AppInfo.repoURL, "AppInfo name, version & repoUrl included in payload")
    let singleSnap = store.snapshot(range: .today, startDate: todayStr, endDate: todayStr, sourceFilter: "all", now: now)
    expect(singleSnap.isSingleDay && singleSnap.overall.reqs == 4, "Single-day custom range sets isSingleDay=true")
}

// 6. Test Pi parser (CLI + Orca worker preamble + saved-history preamble + zero-token error skip + durationMs + models-store.json + TelemetryStore e2e)
do {
    let lines = [
        #"{"type":"session","version":3,"id":"pi-sess-1","timestamp":"2026-12-16T15:51:32.609Z","cwd":"/Users/test/orca/workspaces/ie-platform/race-v097-pi"}"#,
        #"{"type":"model_change","id":"m1","timestamp":"2026-12-16T15:51:32.700Z","provider":"google-ai-ultra","modelId":"gemini-4-carbon"}"#,
        #"{"type":"message","id":"u1","timestamp":"2026-12-16T15:51:33.000Z","message":{"role":"user","content":[{"type":"text","text":"You are working inside Orca, a multi-agent IDE. You are a dispatched worker.\nYour task ID is: task_123\n\n---\n\n=== TASK ===\n\n# 任务：跨智能体深度评审与验证\n详细内容..."}]}}"#,
        #"{"type":"message","id":"e1","timestamp":"2026-12-16T15:51:35.000Z","message":{"role":"assistant","provider":"google-ai-ultra","model":"google-ai-ultra/gemini-4-carbon","stopReason":"error","usage":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"totalTokens":0},"durationMs":1200,"content":[]}}"#,
        #"{"type":"message","id":"a1","timestamp":"2026-12-16T15:51:45.000Z","message":{"role":"assistant","provider":"google-ai-ultra","model":"google-ai-ultra/gemini-4-carbon","stopReason":"toolUse","usage":{"input":2920,"output":500,"cacheRead":3000,"cacheWrite":0,"reasoning":200,"totalTokens":6420},"durationMs":5000,"content":[{"type":"thinking","thinking":"..."},{"type":"toolCall","id":"c1","name":"bash"},{"type":"toolCall","id":"c2","name":"read"}]}}"#,
    ].map { Data($0.utf8) }

    var cursor = FileCursor(path: "/tmp/2026-12-16_other.jsonl", source: .pi, conversationId: "other-id", project: "(无工作区)", title: "other-id")
    let recs = LogParsers.parsePiLines(lines, cursor: &cursor, modelContextWindows: ["gemini-4-carbon": 1_048_576])
    expect(recs.count == 1, "Pi parser skips 0-token error turn and returns 1 record, got \(recs.count)")
    expect(recs.first?.conversationId == "pi-sess-1", "Pi session id parsed from header")
    expect(recs.first?.source == .piOrca && recs.first?.source.host == .orca, "Pi Orca worker session attributed to .piOrca")
    expect(recs.first?.project == "race-v097-pi", "Pi project parsed from session cwd")
    expect(recs.first?.title == "任务：跨智能体深度评审与验证", "Pi Orca worker preamble stripped cleanly, got '\(recs.first?.title ?? "")'")
    expect(recs.first?.model == "gemini-4-carbon", "Pi google-ai-ultra/ prefix normalized, got '\(recs.first?.model ?? "")'")
    expect(recs.first?.inputTokens == 2920 && recs.first?.cacheReadTokens == 3000 && recs.first?.outputTokens == 500, "Pi token counts exact (reasoning inside output)")
    expect(recs.first?.toolNames == ["bash", "read"], "Pi toolCall names extracted")
    expect(recs.first?.contextWindow == 1_048_576, "Pi contextWindow loaded from models-store map")
    expect(abs((recs.first?.durationSec ?? 0) - 5.0) < 0.01, "Pi durationMs converted to 5.0s")
    expect(abs((recs.first?.outputTokPerSec ?? 0) - 100.0) < 0.5, "Pi output speed == 100.0 tok/s")

    // Saved chat history preamble extraction + session_info title override
    let histLines = [
        #"{"type":"session","version":3,"id":"pi-sess-2","cwd":"/Users/test/homelab-ops"}"#,
        #"{"type":"message","id":"u2","timestamp":"2026-12-16T16:00:00Z","message":{"role":"user","content":[{"type":"text","text":"The saved chat history below provides context for the new user message.\n...\nUse the current user message for instructions.\n如何登录？这是最新版本？"}]}}"#,
        #"{"type":"message","id":"a2","timestamp":"2026-12-16T16:00:10Z","message":{"role":"assistant","model":"gemini-4-neon","usage":{"input":1000,"output":200,"cacheRead":9000,"cacheWrite":0,"totalTokens":10200},"durationMs":4000,"content":[]}}"#,
    ].map { Data($0.utf8) }
    var cursor2 = FileCursor(path: "/tmp/p2.jsonl", source: .pi, conversationId: "p2", project: "(无工作区)", title: "p2")
    let recs2 = LogParsers.parsePiLines(histLines, cursor: &cursor2)
    expect(recs2.first?.title == "如何登录？这是最新版本？", "Pi saved-history preamble stripped, got '\(recs2.first?.title ?? "")'")

    // End-to-end TelemetryStore discovery, models-store.json loading, sourceFilter="pi", and FSEvents watch dirs
    let tmp = makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmp) }
    let piAgent = tmp.appendingPathComponent(".pi/agent")
    let piSessDir = piAgent.appendingPathComponent("sessions/--Users-test-demo--")
    try FileManager.default.createDirectory(at: piSessDir, withIntermediateDirectories: true)

    let modelsStoreJSON = #"{"google-ai-ultra":{"models":[{"id":"gemini-4-hydrogen","contextWindow":1048576}]}}"#
    try modelsStoreJSON.write(to: piAgent.appendingPathComponent("models-store.json"), atomically: true, encoding: .utf8)

    let now = Calendar.current.date(bySettingHour: 14, minute: 0, second: 0, of: Date())!
    let iso = ISO8601DateFormatter()
    let tNow = iso.string(from: now.addingTimeInterval(-15))
    let piLog = [
        #"{"type":"session","version":3,"id":"01a27-pi-e2e","timestamp":"\#(tNow)","cwd":"/Users/test/demo-pi"}"#,
        #"{"type":"message","id":"u0","timestamp":"\#(tNow)","message":{"role":"user","content":[{"type":"text","text":"排查测试"}]}}"#,
        #"{"type":"message","id":"a0","timestamp":"\#(tNow)","message":{"role":"assistant","provider":"google-ai-ultra","model":"gemini-4-hydrogen","usage":{"input":10000,"cacheRead":90000,"cacheWrite":0,"output":600,"totalTokens":100600},"durationMs":6000,"content":[{"type":"toolCall","name":"bash"}]}}"#,
    ].joined(separator: "\n") + "\n"
    try piLog.write(to: piSessDir.appendingPathComponent("2026-12-16T06-00-00-000Z_01a27-pi-e2e.jsonl"), atomically: true, encoding: .utf8)

    let paths = TelemetryPaths.defaultHome(tmp)
    expect(paths.existingWatchDirectories().contains(piAgent.appendingPathComponent("sessions").path), "Watch directories include ~/.pi/agent/sessions")

    let store = TelemetryStore(
        paths: paths,
        pricing: PricingCatalog(configURL: tmp.appendingPathComponent("pricing.json")),
        settingsStore: SettingsStore(fileURL: tmp.appendingPathComponent("settings.json"))
    )
    let parsedCount = store.refreshIncremental()
    expect(parsedCount == 1, "Store parses 1 Pi turn, got \(parsedCount)")

    let piSnap = store.snapshot(range: .today, sourceFilter: "pi", now: now)
    expect(piSnap.overall.reqs == 1 && piSnap.overall.total == 100_600, "Pi snapshot reqs=1 total=100600")
    expect(abs(piSnap.overall.cacheHitPct - 90.0) < 0.1, "Pi cache hit == 90.0%")
    expect(abs(piSnap.overall.avgOutputTokPerSec - 100.0) < 0.2, "Pi avg speed == 100.0 tok/s")
    expect(piSnap.bySource.first?.name == "pi", "bySource reports 'pi'")
    expect(piSnap.sessionsList.first?.contextWindow == 1_048_576, "Pi session uses contextWindow from models-store.json")
    expect(piSnap.overall.estCostUsd > 0 && piSnap.overall.estCacheSavedUsd > 0, "Pi subscription estimates equivalent API cost & cache savings")

    let otherSnap = store.snapshot(range: .today, sourceFilter: "codex", now: now)
    expect(otherSnap.overall.reqs == 0, "sourceFilter=codex excludes Pi turns")
}

// 7. Test Agent × Host dual-dimension attribution & orthogonal filtering across AGY, Codex, Claude, and Pi
do {
    let tmp = makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmp) }

    let now = Calendar.current.date(bySettingHour: 14, minute: 0, second: 0, of: Date())!
    let iso = ISO8601DateFormatter()
    let tNow = iso.string(from: now.addingTimeInterval(-30))

    // AGY native + AGY Orca
    let agyAppDir = tmp.appendingPathComponent(".gemini/antigravity/brain/agy-n/.system_generated/logs")
    let agyOrcaDir = tmp.appendingPathComponent("Library/Application Support/orca/agy-sessions/h1/brain/agy-o/.system_generated/logs")
    try FileManager.default.createDirectory(at: agyAppDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: agyOrcaDir, withIntermediateDirectories: true)
    try (#"{"step_index":1,"created_at":"\#(tNow)","model":"gemini-4-neon","input_tokens":1000,"cache_read_tokens":4000,"output_tokens":200}"# + "\n")
        .write(to: agyAppDir.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)
    try (#"{"step_index":1,"created_at":"\#(tNow)","model":"gemini-4-neon","input_tokens":2000,"cache_read_tokens":8000,"output_tokens":300}"# + "\n")
        .write(to: agyOrcaDir.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

    // Codex native (Codex Desktop) + Codex Orca (originator=orca_desktop)
    let codexDir = tmp.appendingPathComponent(".codex/sessions/2026/12/17")
    try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)
    let codexNativeLog = [
        #"{"type":"session_meta","payload":{"id":"cx-native","cwd":"/Users/test/orca/workspaces/repo/wt","originator":"Codex Desktop"}}"#,
        #"{"type":"turn_context","payload":{"model":"gpt-6.3-astra"}}"#,
        #"{"type":"event_msg","timestamp":"\#(tNow)","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":5000,"cached_input_tokens":4000,"output_tokens":100},"total_token_usage":{"input_tokens":5000,"cached_input_tokens":4000,"output_tokens":100}}}}"#,
    ].joined(separator: "\n") + "\n"
    let codexOrcaLog = [
        #"{"type":"session_meta","payload":{"id":"cx-orca","cwd":"/Users/test/repo","originator":"orca_desktop"}}"#,
        #"{"type":"turn_context","payload":{"model":"gpt-6.3-astra"}}"#,
        #"{"type":"event_msg","timestamp":"\#(tNow)","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":6000,"cached_input_tokens":5000,"output_tokens":200},"total_token_usage":{"input_tokens":6000,"cached_input_tokens":5000,"output_tokens":200}}}}"#,
    ].joined(separator: "\n") + "\n"
    try codexNativeLog.write(to: codexDir.appendingPathComponent("cx-native.jsonl"), atomically: true, encoding: .utf8)
    try codexOrcaLog.write(to: codexDir.appendingPathComponent("cx-orca.jsonl"), atomically: true, encoding: .utf8)

    // Claude native + Claude Orca (via /orca/workspaces/)
    let claudeNativeDir = tmp.appendingPathComponent(".claude/projects/-Users-test-repo")
    let claudeOrcaDir = tmp.appendingPathComponent(".claude/projects/-Users-test-orca-workspaces-repo-w1")
    try FileManager.default.createDirectory(at: claudeNativeDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: claudeOrcaDir, withIntermediateDirectories: true)
    try (#"{"type":"assistant","sessionId":"cl-native","cwd":"/Users/test/repo","timestamp":"\#(tNow)","message":{"id":"m1","model":"claude-sonnet-5","usage":{"input_tokens":1000,"cache_read_input_tokens":2000,"output_tokens":100}}}"# + "\n")
        .write(to: claudeNativeDir.appendingPathComponent("cl-native.jsonl"), atomically: true, encoding: .utf8)
    try (#"{"type":"assistant","sessionId":"cl-orca","cwd":"/Users/test/orca/workspaces/repo/w1","timestamp":"\#(tNow)","message":{"id":"m2","model":"claude-sonnet-5","usage":{"input_tokens":1500,"cache_read_input_tokens":3000,"output_tokens":150}}}"# + "\n")
        .write(to: claudeOrcaDir.appendingPathComponent("cl-orca.jsonl"), atomically: true, encoding: .utf8)

    // Pi CLI + Pi Orca (attributed via Orca agent-session-domain.db even with non-orca cwd)
    let piDir = tmp.appendingPathComponent(".pi/agent/sessions/--Users-test-repo--")
    try FileManager.default.createDirectory(at: piDir, withIntermediateDirectories: true)
    let piNativeFile = piDir.appendingPathComponent("2026-12-17T06-00-00Z_pi-native.jsonl")
    let piOrcaFile = piDir.appendingPathComponent("2026-12-17T06-01-00Z_pi-orca.jsonl")
    try [
        #"{"type":"session","version":3,"id":"pi-native","cwd":"/Users/test/repo"}"#,
        #"{"type":"message","id":"a1","timestamp":"\#(tNow)","message":{"role":"assistant","model":"gemini-4-carbon","usage":{"input":1000,"cacheRead":2000,"cacheWrite":0,"output":100,"totalTokens":3100},"durationMs":2000}}"#,
    ].joined(separator: "\n").appending("\n").write(to: piNativeFile, atomically: true, encoding: .utf8)
    try [
        #"{"type":"session","version":3,"id":"pi-orca","cwd":"/Users/test/repo"}"#,
        #"{"type":"message","id":"a2","timestamp":"\#(tNow)","message":{"role":"assistant","model":"gemini-4-carbon","usage":{"input":2000,"cacheRead":4000,"cacheWrite":0,"output":200,"totalTokens":6200},"durationMs":2000}}"#,
    ].joined(separator: "\n").appending("\n").write(to: piOrcaFile, atomically: true, encoding: .utf8)

    // Seed read-only Orca agent-session-domain.db linking piOrcaFile
    let orcaRoot = tmp.appendingPathComponent("Library/Application Support/orca")
    try FileManager.default.createDirectory(at: orcaRoot, withIntermediateDirectories: true)
    let orcaDbPath = orcaRoot.appendingPathComponent("agent-session-domain.db").path
    var orcaDb: OpaquePointer?
    if sqlite3_open(orcaDbPath, &orcaDb) == SQLITE_OK, let h = orcaDb {
        sqlite3_exec(h, "CREATE TABLE agent_session_records (session_id TEXT PRIMARY KEY, record_json TEXT);", nil, nil, nil)
        let recJson = #"{"provider":"pi","providerHandleChain":[{"handle":{"nativeId":"\#(piOrcaFile.path)"}}]}"#
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(h, "INSERT INTO agent_session_records VALUES (?, ?);", -1, &stmt, nil) == SQLITE_OK, let st = stmt {
            sqlite3_bind_text(st, 1, "orca-pi-1", -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_text(st, 2, recJson, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_step(st)
            sqlite3_finalize(st)
        }
        sqlite3_close(h)
    }

    let store = TelemetryStore(
        paths: TelemetryPaths.defaultHome(tmp),
        pricing: PricingCatalog(configURL: tmp.appendingPathComponent("pricing.json")),
        settingsStore: SettingsStore(fileURL: tmp.appendingPathComponent("settings.json"))
    )
    _ = store.refreshIncremental()

    let allSnap = store.snapshot(range: .today, sourceFilter: "all", hostFilter: "all", now: now)
    expect(allSnap.overall.reqs == 8, "All 8 turns (4 native + 4 orca) parsed, got \(allSnap.overall.reqs)")
    expect(allSnap.byHost.count == 2, "byHost splits into native + orca, got \(allSnap.byHost.count)")

    let allOrca = store.snapshot(range: .today, sourceFilter: "all", hostFilter: "orca", now: now)
    expect(allOrca.overall.reqs == 4, "hostFilter=orca captures ALL 4 Orca agents (AGY+Codex+Claude+Pi), got \(allOrca.overall.reqs)")
    let orcaSources = Set(allOrca.bySource.map { $0.name })
    expect(orcaSources == Set(["agy-orca", "codex-orca", "claude-orca", "pi-orca"]), "Orca sources exact: \(orcaSources)")

    let allNative = store.snapshot(range: .today, sourceFilter: "all", hostFilter: "native", now: now)
    expect(allNative.overall.reqs == 4, "hostFilter=native captures ALL 4 native agents, got \(allNative.overall.reqs)")
    let nativeSources = Set(allNative.bySource.map { $0.name })
    expect(nativeSources == Set(["agy-app", "codex", "claude-code", "pi"]), "Native sources exact (originator overrides worktree cwd): \(nativeSources)")

    // Orthogonal intersections
    expect(store.snapshot(range: .today, sourceFilter: "codex", hostFilter: "all", now: now).overall.reqs == 2, "codex × all == 2")
    expect(store.snapshot(range: .today, sourceFilter: "codex", hostFilter: "orca", now: now).overall.reqs == 1, "codex × orca == 1")
    expect(store.snapshot(range: .today, sourceFilter: "codex", hostFilter: "native", now: now).overall.reqs == 1, "codex × native == 1")
    expect(store.snapshot(range: .today, sourceFilter: "pi", hostFilter: "orca", now: now).overall.reqs == 1, "pi × orca == 1 (attributed via Orca domain DB)")
    expect(store.snapshot(range: .today, sourceFilter: "pi", hostFilter: "native", now: now).overall.reqs == 1, "pi × native == 1")
    expect(store.snapshot(range: .today, sourceFilter: "agy", hostFilter: "native", now: now).overall.reqs == 1, "agy × native == 1")
    expect(store.snapshot(range: .today, sourceFilter: "orca", hostFilter: "all", now: now).overall.reqs == 4, "legacy -s orca returns all 4 Orca agents")
}

// 8. Test 5h & 7d Rolling Billing Block Windows (window boundaries, resets_in_sec, buckets, -r 5h, sourceFilter/hostFilter isolation, JSON keys)
do {
    let tmp = makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmp) }

    // Pin 'now' to 15:00 local time so all relative offsets are deterministic
    let now = Calendar.current.date(bySettingHour: 15, minute: 0, second: 0, of: Date())!
    let iso = ISO8601DateFormatter()

    let t30m = iso.string(from: now.addingTimeInterval(-30 * 60))               // inside 5h (bucket 4: 0..1h ago)
    let t3h  = iso.string(from: now.addingTimeInterval(-3 * 3600))             // inside 5h (bucket 1: 3..4h ago), oldest in 5h -> resets in 2h (7200s)
    let t6h  = iso.string(from: now.addingTimeInterval(-6 * 3600))             // outside 5h, inside 7d (bucket 6: 0..1d ago)
    let t3d  = iso.string(from: now.addingTimeInterval(-3 * 86400 - 3600))     // outside 5h, inside 7d (bucket 3: 3..4d ago), oldest in 7d -> resets in 4d - 1h (342000s)
    let t8d  = iso.string(from: now.addingTimeInterval(-8 * 86400))            // older than 7d -> excluded from both 5h and 7d

    // AGY native session: turns at 30m, 3h, 6h, 3d, 8d
    let agyDir = tmp.appendingPathComponent(".gemini/antigravity/brain/bw-agy/.system_generated/logs")
    try FileManager.default.createDirectory(at: agyDir, withIntermediateDirectories: true)
    let agyLines = [
        #"{"step_index":1,"created_at":"\#(t8d)","model":"gemini-4-neon","input_tokens":90000,"cache_read_tokens":0,"output_tokens":1000}"#,   // 91,000 (>7d)
        #"{"step_index":2,"created_at":"\#(t3d)","model":"gemini-4-neon","input_tokens":10000,"cache_read_tokens":30000,"output_tokens":500}"#, // 40,500 (7d only)
        #"{"step_index":3,"created_at":"\#(t6h)","model":"gemini-4-neon","input_tokens":5000,"cache_read_tokens":15000,"output_tokens":500}"#,  // 20,500 (7d only)
        #"{"step_index":4,"created_at":"\#(t3h)","model":"gemini-4-neon","input_tokens":2000,"cache_read_tokens":8000,"output_tokens":500}"#,   // 10,500 (5h + 7d)
        #"{"step_index":5,"created_at":"\#(t30m)","model":"gemini-4-neon","input_tokens":1000,"cache_read_tokens":4000,"output_tokens":500}"#,  // 5,500  (5h + 7d)
    ].joined(separator: "\n") + "\n"
    try agyLines.write(to: agyDir.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

    // Codex Orca session: 1 turn at 1h ago (inside 5h) + 1 turn at 2d ago (inside 7d)
    let t1h = iso.string(from: now.addingTimeInterval(-3600))                  // 1h ago -> resets in 4h (14400s) for codex-orca alone
    let t2d = iso.string(from: now.addingTimeInterval(-2 * 86400))             // 2d ago -> resets in 5d (432000s) for codex-orca alone
    let codexDir = tmp.appendingPathComponent(".codex/sessions/2026/12/17")
    try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)
    let codexLines = [
        #"{"type":"session_meta","payload":{"id":"bw-cx-orca","cwd":"/Users/test/repo","originator":"orca_desktop"}}"#,
        #"{"type":"turn_context","payload":{"model":"gpt-6.3-astra"}}"#,
        #"{"type":"event_msg","timestamp":"\#(t2d)","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":20000,"cached_input_tokens":15000,"output_tokens":1000},"total_token_usage":{"input_tokens":20000,"cached_input_tokens":15000,"output_tokens":1000}}}}"#,
        #"{"type":"event_msg","timestamp":"\#(t1h)","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":10000,"cached_input_tokens":8000,"output_tokens":500},"total_token_usage":{"input_tokens":30000,"cached_input_tokens":23000,"output_tokens":1500}}}}"#,
    ].joined(separator: "\n") + "\n"
    try codexLines.write(to: codexDir.appendingPathComponent("bw-cx-orca.jsonl"), atomically: true, encoding: .utf8)

    let store = TelemetryStore(
        paths: TelemetryPaths.defaultHome(tmp),
        pricing: PricingCatalog(configURL: tmp.appendingPathComponent("pricing.json")),
        settingsStore: SettingsStore(fileURL: tmp.appendingPathComponent("settings.json"))
    )
    _ = store.refreshIncremental()

    // Full snapshot (range: .today) should still populate full 5h & 7d rolling windows independent of calendar range
    let snapToday = store.snapshot(range: .today, sourceFilter: "all", hostFilter: "all", now: now)
    let snap30d   = store.snapshot(range: .thirtyDays, sourceFilter: "all", hostFilter: "all", now: now)
    let snap5h    = store.snapshot(range: .fiveHours, sourceFilter: "all", hostFilter: "all", now: now)

    expect(snapToday.billingWindows == snap30d.billingWindows, "billingWindows is independent of selected calendar range (today vs 30d)")
    expect(snapToday.billingWindows == snap5h.billingWindows, "billingWindows is independent of selected calendar range (today vs 5h)")
    expect(snap5h.range == "5h" && snap5h.overall == snap5h.billingWindows.window5h.stats, "-r 5h overall matches window5h.stats exactly")

    // Verify 5h window: AGY 30m (5500) + AGY 3h (10500) + Codex 1h (10500) = 26,500 tokens, 3 reqs, 2 sessions
    let w5 = snapToday.billingWindows.window5h
    expect(w5.stats.reqs == 3, "5h window reqs == 3, got \(w5.stats.reqs)")
    expect(w5.stats.total == 26_500, "5h window total == 26,500, got \(w5.stats.total)")
    expect(w5.stats.sessions == 2, "5h window sessions == 2, got \(w5.stats.sessions)")
    expect(w5.stats.estCostUsd > 0, "5h window estCostUsd > 0")
    expect(w5.oldestTurnAt != nil, "5h window oldestTurnAt populated")
    expect(abs(w5.resetsInSec - 7200) <= 2, "5h resetsInSec == 7200 (2h left from 3h-old turn), got \(w5.resetsInSec)")
    expect(w5.hourlyBuckets.count == 5, "5h hourlyBuckets has 5 slots")
    expect(w5.hourlyBuckets.reduce(0, +) == w5.stats.total, "5h hourlyBuckets sum equals total (\(w5.hourlyBuckets.reduce(0, +)) vs \(w5.stats.total))")
    expect(w5.hourlyBuckets[4] == 5_500 && w5.hourlyBuckets[3] == 10_500 && w5.hourlyBuckets[1] == 10_500, "5h hourlyBuckets placement exact: \(w5.hourlyBuckets)")

    // Verify 7d window: 5h (26,500) + AGY 6h (20,500) + AGY 3d1h (40,500) + Codex 2d (21,000) = 108,500 tokens, 6 reqs (8d turn excluded!)
    let w7 = snapToday.billingWindows.window7d
    expect(w7.stats.reqs == 6, "7d window reqs == 6 (8d turn excluded), got \(w7.stats.reqs)")
    expect(w7.stats.total == 108_500, "7d window total == 108,500, got \(w7.stats.total)")
    expect(w7.oldestTurnAt != nil, "7d window oldestTurnAt populated")
    expect(abs(w7.resetsInSec - 342_000) <= 2, "7d resetsInSec == 342000 (7d - 3d1h), got \(w7.resetsInSec)")
    expect(w7.dailyBuckets.count == 7, "7d dailyBuckets has 7 slots")
    expect(w7.dailyBuckets.reduce(0, +) == w7.stats.total, "7d dailyBuckets sum equals total (\(w7.dailyBuckets.reduce(0, +)) vs \(w7.stats.total))")
    expect(w7.dailyBuckets[6] == 47_000 && w7.dailyBuckets[4] == 21_000 && w7.dailyBuckets[3] == 40_500, "7d dailyBuckets placement exact: \(w7.dailyBuckets)")

    // Verify sourceFilter & hostFilter isolation
    let snapOrca = store.snapshot(range: .today, sourceFilter: "all", hostFilter: "orca", now: now)
    expect(snapOrca.billingWindows.window5h.stats.reqs == 1 && snapOrca.billingWindows.window5h.stats.total == 10_500, "hostFilter=orca isolates 5h window")
    expect(abs(snapOrca.billingWindows.window5h.resetsInSec - 14_400) <= 2, "hostFilter=orca recalculates 5h resetsInSec from 1h-old Codex turn (14400s), got \(snapOrca.billingWindows.window5h.resetsInSec)")
    expect(snapOrca.billingWindows.window7d.stats.reqs == 2 && snapOrca.billingWindows.window7d.stats.total == 31_500, "hostFilter=orca isolates 7d window")
    expect(abs(snapOrca.billingWindows.window7d.resetsInSec - 432_000) <= 2, "hostFilter=orca recalculates 7d resetsInSec from 2d-old Codex turn (432000s), got \(snapOrca.billingWindows.window7d.resetsInSec)")

    let snapAgyNative = store.snapshot(range: .today, sourceFilter: "agy", hostFilter: "native", now: now)
    expect(snapAgyNative.billingWindows.window5h.stats.reqs == 2 && snapAgyNative.billingWindows.window5h.stats.total == 16_000, "agy × native isolates 5h window")
    expect(snapAgyNative.billingWindows.window7d.stats.reqs == 4 && snapAgyNative.billingWindows.window7d.stats.total == 77_000, "agy × native isolates 7d window")

    // Empty filtered window
    let snapEmpty = store.snapshot(range: .today, sourceFilter: "pi", hostFilter: "all", now: now)
    expect(snapEmpty.billingWindows.window5h.stats.reqs == 0 && snapEmpty.billingWindows.window5h.resetsInSec == 0 && snapEmpty.billingWindows.window5h.oldestTurnAt == nil, "Empty 5h window has resetsInSec=0 and oldestTurnAt=nil")
    expect(snapEmpty.billingWindows.window7d.stats.reqs == 0 && snapEmpty.billingWindows.window7d.resetsInSec == 0 && snapEmpty.billingWindows.window7d.oldestTurnAt == nil, "Empty 7d window has resetsInSec=0 and oldestTurnAt=nil")

    // Countdown formatter
    expect(formatCountdown(0) == "0m" && formatCountdown(30) == "<1m" && formatCountdown(300) == "5m", "formatCountdown sub-hour")
    expect(formatCountdown(5400) == "1h 30m" && formatCountdown(7200) == "2h", "formatCountdown hours")
    expect(formatCountdown(90_000) == "1d 1h" && formatCountdown(172_800) == "2d", "formatCountdown days")

    // JSON serialization check
    let enc = JSONEncoder()
    if let data = try? enc.encode(snapToday), let jsonStr = String(data: data, encoding: .utf8) {
        expect(jsonStr.contains("\"billing_windows\"") && jsonStr.contains("\"window_5h\"") && jsonStr.contains("\"window_7d\""), "JSON contains billing_windows, window_5h, window_7d")
        expect(jsonStr.contains("\"resets_in_sec\"") && jsonStr.contains("\"hourly_buckets\"") && jsonStr.contains("\"daily_buckets\"") && jsonStr.contains("\"oldest_turn_at\""), "JSON contains rolling window metadata keys")
    } else {
        expect(false, "Failed to encode DashboardPayload with billing_windows")
    }
}

// 9. Test Feature 2: Thinking / Reasoning Token Split across all 4 agents, protobuf 9.9, zero double-counting, reasoning_pct & CSV
do {
    // Helper to encode protobuf field 9 (token usage) with 9.3 (output) & 9.9 (thinking_tokens) & 9.10 (visible)
    func makeTokenUsageField9(output: UInt64, thinking: UInt64) -> [UInt8] {
        var inner: [UInt8] = []
        inner.append(contentsOf: encodeVarint((3 << 3) | 0))
        inner.append(contentsOf: encodeVarint(output))
        inner.append(contentsOf: encodeVarint((9 << 3) | 0))
        inner.append(contentsOf: encodeVarint(thinking))
        inner.append(contentsOf: encodeVarint((10 << 3) | 0))
        inner.append(contentsOf: encodeVarint(output >= thinking ? output - thinking : 0))
        var msg: [UInt8] = []
        msg.append(contentsOf: encodeVarint((9 << 3) | 2))
        msg.append(contentsOf: encodeVarint(UInt64(inner.count)))
        msg.append(contentsOf: inner)
        return msg
    }

    // 9a. Antigravity protobuf timing + field 9.9 reasoning tokens (and reasoning-only blob without valid timing)
    var blobBytes = Array(makeStepMetadataBlob(startSec: 1_797_418_000, ttftSec: 3, totalSec: 8))
    blobBytes.append(contentsOf: makeTokenUsageField9(output: 1200, thinking: 900))
    let meta1 = LogParsers.parseAntigravityStepMetadataTiming(Data(blobBytes))
    expect(meta1 != nil && abs((meta1?.durationSec ?? 0) - 8.0) < 0.01 && meta1?.reasoningTokens == 900,
           "Protobuf parses both timing (8s) and field 9.9 reasoningTokens (900), got \(String(describing: meta1))")

    let reasoningOnlyBlob = Data(makeTokenUsageField9(output: 1000, thinking: 650))
    let meta2 = LogParsers.parseAntigravityStepMetadataTiming(reasoningOnlyBlob)
    expect(meta2 != nil && meta2?.durationSec == nil && meta2?.reasoningTokens == 650,
           "Protobuf parses field 9.9 even without timestamps (reasoningTokens=650), got \(String(describing: meta2))")

    // 9b. Codex: last_usage_includes_reasoning=true (default) AND false (additive)
    let cxLines = [
        #"{"type":"session_meta","payload":{"id":"cx-reas","cwd":"/Users/test/repo"}}"#,
        #"{"type":"turn_context","payload":{"model":"gpt-6.3-astra"}}"#,
        #"{"type":"event_msg","timestamp":"2026-12-17T08:00:00Z","payload":{"type":"token_count","info":{"last_usage_includes_reasoning":true,"last_token_usage":{"input_tokens":10000,"cached_input_tokens":8000,"output_tokens":1000,"reasoning_output_tokens":750},"total_token_usage":{"input_tokens":10000,"cached_input_tokens":8000,"output_tokens":1000}}}}"#,
        #"{"type":"event_msg","timestamp":"2026-12-17T08:01:00Z","payload":{"type":"token_count","info":{"last_usage_includes_reasoning":false,"last_token_usage":{"input_tokens":5000,"cached_input_tokens":4000,"output_tokens":300,"reasoning_output_tokens":200},"total_token_usage":{"input_tokens":15000,"cached_input_tokens":12000,"output_tokens":1300}}}}"#,
    ].map { Data($0.utf8) }
    var cxCur = FileCursor(path: "/tmp/cx-reas.jsonl", source: .codex, conversationId: "cx-reas", project: "(无工作区)", title: "")
    let cxRecs = LogParsers.parseCodexLines(cxLines, cursor: &cxCur)
    expect(cxRecs.count == 2, "Codex reasoning test parses 2 turns, got \(cxRecs.count)")
    expect(cxRecs[0].outputTokens == 1000 && cxRecs[0].reasoningTokens == 750 && cxRecs[0].visibleOutputTokens == 250 && cxRecs[0].totalTokens == 11_000,
           "Codex includes_reasoning=true: output=1000, reasoning=750, visible=250, total=11000 (no double-count)")
    expect(cxRecs[1].outputTokens == 500 && cxRecs[1].reasoningTokens == 200 && cxRecs[1].visibleOutputTokens == 300 && cxRecs[1].totalTokens == 5_500,
           "Codex includes_reasoning=false: output=300+200=500, reasoning=200, visible=300, total=5500")

    // 9c. Claude Code: output_tokens_details.thinking_tokens with multi-block max-merge
    let clLines = [
        #"{"type":"assistant","sessionId":"cl-reas","cwd":"/Users/test/repo","timestamp":"2026-12-17T08:00:01Z","message":{"id":"msg_r1","model":"claude-sonnet-5","usage":{"input_tokens":2000,"cache_read_input_tokens":8000,"output_tokens":600,"output_tokens_details":{"thinking_tokens":420}},"content":[{"type":"thinking","thinking":"..."}]}}"#,
        #"{"type":"assistant","sessionId":"cl-reas","cwd":"/Users/test/repo","timestamp":"2026-12-17T08:00:02Z","message":{"id":"msg_r1","model":"claude-sonnet-5","usage":{"input_tokens":2000,"cache_read_input_tokens":8000,"output_tokens":800,"output_tokens_details":{"thinking_tokens":420}},"content":[{"type":"text","text":"answer"}]}}"#,
    ].map { Data($0.utf8) }
    var clCur = FileCursor(path: "/tmp/cl-reas.jsonl", source: .claudeCode, conversationId: "cl-reas", project: "(无工作区)", title: "")
    let clRecs = LogParsers.parseClaudeLines(clLines, cursor: &clCur)
    expect(clRecs.count == 1 && clRecs[0].outputTokens == 800 && clRecs[0].reasoningTokens == 420 && clRecs[0].visibleOutputTokens == 380 && clRecs[0].totalTokens == 10_800,
           "Claude multi-block max-merge preserves output=800, reasoning=420, total=10800")

    // 9d. Pi: usage.reasoning already inside usage.output
    let piLines = [
        #"{"type":"session","version":3,"id":"pi-reas","cwd":"/Users/test/repo"}"#,
        #"{"type":"message","id":"m1","timestamp":"2026-12-17T08:00:00Z","message":{"role":"assistant","model":"gemini-4-carbon","usage":{"input":1000,"cacheRead":9000,"cacheWrite":0,"output":500,"reasoning":300,"totalTokens":10500},"durationMs":5000}}"#,
    ].map { Data($0.utf8) }
    var piCur = FileCursor(path: "/tmp/pi-reas.jsonl", source: .pi, conversationId: "pi-reas", project: "(无工作区)", title: "")
    let piRecs = LogParsers.parsePiLines(piLines, cursor: &piCur)
    expect(piRecs.count == 1 && piRecs[0].outputTokens == 500 && piRecs[0].reasoningTokens == 300 && piRecs[0].visibleOutputTokens == 200 && piRecs[0].totalTokens == 10_500,
           "Pi usage.reasoning=300 inside output=500, total=10500")

    // 9e. End-to-end TelemetryStore: Antigravity SQLite field 9.9 enrichment + zero cost double-counting + reasoning_pct + Drilldown + CSV
    let tmp = makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmp) }
    let now = Calendar.current.date(bySettingHour: 15, minute: 0, second: 0, of: Date())!
    let iso = ISO8601DateFormatter()
    let t1 = iso.string(from: now.addingTimeInterval(-60))

    let agyDir = tmp.appendingPathComponent(".gemini/antigravity/brain/reas-agy/.system_generated/logs")
    try FileManager.default.createDirectory(at: agyDir, withIntermediateDirectories: true)
    try (#"{"step_index":1,"created_at":"\#(t1)","model":"gemini-4-neon-xhigh","input_tokens":10000,"cache_read_tokens":90000,"output_tokens":2000}"# + "\n")
        .write(to: agyDir.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

    let convsDir = tmp.appendingPathComponent(".gemini/antigravity/conversations")
    try FileManager.default.createDirectory(at: convsDir, withIntermediateDirectories: true)
    let convDbPath = convsDir.appendingPathComponent("reas-agy.db").path
    var dbH: OpaquePointer?
    if sqlite3_open(convDbPath, &dbH) == SQLITE_OK, let h = dbH {
        sqlite3_exec(h, "CREATE TABLE steps (idx INTEGER PRIMARY KEY, metadata BLOB);", nil, nil, nil)
        var stepBlob = Array(makeStepMetadataBlob(startSec: UInt64(now.timeIntervalSince1970) - 60, ttftSec: 2, totalSec: 10))
        stepBlob.append(contentsOf: makeTokenUsageField9(output: 2000, thinking: 1500))
        let blobData = Data(stepBlob)
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(h, "INSERT INTO steps (idx, metadata) VALUES (1, ?);", -1, &stmt, nil) == SQLITE_OK, let st = stmt {
            blobData.withUnsafeBytes { raw in
                _ = sqlite3_bind_blob(st, 1, raw.baseAddress, Int32(blobData.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
            sqlite3_step(st)
            sqlite3_finalize(st)
        }
        sqlite3_close(h)
    }

    let pricing = PricingCatalog(configURL: tmp.appendingPathComponent("pricing.json"))
    let store = TelemetryStore(
        paths: TelemetryPaths.defaultHome(tmp),
        pricing: pricing,
        settingsStore: SettingsStore(fileURL: tmp.appendingPathComponent("settings.json"))
    )
    _ = store.refreshIncremental()

    let snap = store.snapshot(range: .today, now: now)
    let expectedCost = pricing.estimate(model: "gemini-4-neon-xhigh", input: 10_000, cacheRead: 90_000, cacheWrite: 0, output: 2_000).costUsd
    expect(snap.overall.total == 102_000, "AGY e2e total == 102,000 (reasoning NOT double-counted), got \(snap.overall.total)")
    expect(snap.overall.output == 2_000 && snap.overall.reasoning == 1_500, "AGY e2e output=2000, reasoning=1500 from protobuf 9.9, got out=\(snap.overall.output) reas=\(snap.overall.reasoning)")
    expect(abs(snap.overall.reasoningPct - 75.0) < 0.1, "AGY e2e reasoningPct == 75.0%, got \(snap.overall.reasoningPct)")
    expect(abs(snap.overall.estCostUsd - ((expectedCost * 1000.0).rounded() / 1000.0)) < 0.001, "estCostUsd unchanged (no double-counting of reasoning)")
    expect(snap.sessionsList.first?.reasoning == 1_500, "SessionSummaryRow carries reasoning=1500")

    let drill = store.sessionDrilldown(conversationId: "reas-agy")
    expect(drill?.turns.first?.reasoning == 1_500 && drill?.overall.reasoning == 1_500, "SessionDrilldown carries turn & overall reasoning=1500")

    let csv = store.exportSessionsCSV(range: .today, dateString: nil, sourceFilter: "all")
    expect(csv.contains(",output_tokens,reasoning_tokens,"), "CSV header includes reasoning_tokens column")
    expect(csv.contains(",2000,1500,"), "CSV row includes output=2000, reasoning=1500")

    let enc = JSONEncoder()
    if let data = try? enc.encode(snap), let jsonStr = String(data: data, encoding: .utf8) {
        expect(jsonStr.contains("\"reasoning\":1500") && jsonStr.contains("\"reasoning_pct\":75"), "JSON contains reasoning and reasoning_pct")
    } else {
        expect(false, "Failed to encode DashboardPayload with reasoning fields")
    }
}

// 10. Test Feature 3: 16-week GitHub-style Daily Consumption Heatmap (alignment, levels 0..4, streaks, peak, range independence, filter isolation, JSON keys)
do {
    let tmp = makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmp) }

    let cal = Calendar.current
    let now = cal.date(bySettingHour: 15, minute: 0, second: 0, of: Date())!
    let dayFmt = DateFormatter()
    dayFmt.dateFormat = "yyyy-MM-dd"
    dayFmt.timeZone = cal.timeZone
    let iso = ISO8601DateFormatter()

    func dayOffsetDate(_ daysAgo: Int) -> Date {
        cal.date(byAdding: .day, value: -daysAgo, to: now)!
    }

    // Seed AGY native turns on days:
    // - today (0d): 100,000 tokens (peak!)
    // - yesterday (1d): 20,000 tokens
    // - 2d ago: 5,000 tokens (creates 3-day current streak: 2d, 1d, 0d)
    // - 10d, 11d, 12d, 13d ago: 1,000 / 2,000 / 3,000 / 4,000 tokens (creates 4-day longest streak!)
    // - 130d ago: 500,000 tokens (outside 16-week grid -> MUST be excluded!)
    let agyDir = tmp.appendingPathComponent(".gemini/antigravity/brain/hm-agy/.system_generated/logs")
    try FileManager.default.createDirectory(at: agyDir, withIntermediateDirectories: true)
    let agyEntries: [(Int, Int, Int64, Int64, Int64)] = [
        (1, 130, 400_000, 99_000, 1_000),
        (2, 13, 800, 100, 100),     // 1,000
        (3, 12, 1_500, 300, 200),   // 2,000
        (4, 11, 2_000, 700, 300),   // 3,000
        (5, 10, 3_000, 600, 400),   // 4,000
        (6, 2, 4_000, 500, 500),    // 5,000
        (7, 1, 15_000, 4_000, 1_000), // 20,000
        (8, 0, 80_000, 18_000, 2_000), // 100,000
    ]
    let agyLog = agyEntries.map { (step, dAgo, inp, cr, out) in
        let ts = iso.string(from: dayOffsetDate(dAgo))
        return #"{"step_index":\#(step),"created_at":"\#(ts)","model":"gemini-4-neon","input_tokens":\#(inp),"cache_read_tokens":\#(cr),"output_tokens":\#(out)}"#
    }.joined(separator: "\n") + "\n"
    try agyLog.write(to: agyDir.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

    // Seed Codex Orca turn ONLY on yesterday (1d ago) and 2d ago (today=0 -> tests yesterday-anchored current streak!)
    let codexDir = tmp.appendingPathComponent(".codex/sessions/2026/12/17")
    try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)
    let cxLog = [
        #"{"type":"session_meta","payload":{"id":"hm-cx-orca","cwd":"/Users/test/repo","originator":"orca_desktop"}}"#,
        #"{"type":"turn_context","payload":{"model":"gpt-6.3-astra"}}"#,
        #"{"type":"event_msg","timestamp":"\#(iso.string(from: dayOffsetDate(2)))","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":8000,"cached_input_tokens":6000,"output_tokens":500,"reasoning_output_tokens":200},"total_token_usage":{"input_tokens":8000,"cached_input_tokens":6000,"output_tokens":500}}}}"#,
        #"{"type":"event_msg","timestamp":"\#(iso.string(from: dayOffsetDate(1)))","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":12000,"cached_input_tokens":10000,"output_tokens":1000,"reasoning_output_tokens":400},"total_token_usage":{"input_tokens":20000,"cached_input_tokens":16000,"output_tokens":1500}}}}"#,
    ].joined(separator: "\n") + "\n"
    try cxLog.write(to: codexDir.appendingPathComponent("hm-cx-orca.jsonl"), atomically: true, encoding: .utf8)

    let store = TelemetryStore(
        paths: TelemetryPaths.defaultHome(tmp),
        pricing: PricingCatalog(configURL: tmp.appendingPathComponent("pricing.json")),
        settingsStore: SettingsStore(fileURL: tmp.appendingPathComponent("settings.json"))
    )
    _ = store.refreshIncremental()

    let snapToday = store.snapshot(range: .today, sourceFilter: "all", hostFilter: "all", now: now)
    let snap5h    = store.snapshot(range: .fiveHours, sourceFilter: "all", hostFilter: "all", now: now)
    let snap30d   = store.snapshot(range: .thirtyDays, sourceFilter: "all", hostFilter: "all", now: now)
    let hm = snapToday.heatmap

    // Calendar-range independence
    expect(hm == snap5h.heatmap && hm == snap30d.heatmap, "Heatmap is independent of selected calendar range")

    // Day count & Monday alignment & ends on today
    expect(hm.days.count >= 106 && hm.days.count <= 112, "16-week heatmap has 106..112 days, got \(hm.days.count)")
    if let firstDate = hm.days.first.flatMap({ dayFmt.date(from: $0.date) }) {
        expect(cal.component(.weekday, from: firstDate) == 2, "Heatmap starts cleanly on Monday (weekday==2), got \(cal.component(.weekday, from: firstDate))")
    } else {
        expect(false, "Heatmap first day missing/unparseable")
    }
    expect(hm.days.last?.date == dayFmt.string(from: now), "Heatmap ends on today (\(dayFmt.string(from: now))), got \(hm.days.last?.date ?? "nil")")

    // Summary stats (130d ago turn excluded!)
    let expectedTotal: Int64 = [1_000, 2_000, 3_000, 4_000, 5_000, 8_500, 20_000, 13_000, 100_000].reduce(0, +)
    expect(hm.activeDays == 7, "Heatmap activeDays == 7 (130d excluded), got \(hm.activeDays)")
    expect(hm.totalTokens == expectedTotal, "Heatmap totalTokens == \(expectedTotal), got \(hm.totalTokens)")
    expect(hm.peakDate == dayFmt.string(from: now) && hm.peakTotal == 100_000, "Heatmap peak is today (100,000), got \(hm.peakDate ?? "nil") / \(hm.peakTotal)")
    expect(hm.currentStreakDays == 3, "Heatmap currentStreakDays == 3, got \(hm.currentStreakDays)")
    expect(hm.longestStreakDays == 4, "Heatmap longestStreakDays == 4, got \(hm.longestStreakDays)")

    // Intensity levels 0..4 check
    let zeroCells = hm.days.filter { $0.total == 0 }
    expect(zeroCells.allSatisfy { $0.level == 0 }, "All 0-token heatmap days have level == 0")
    let levelsPresent = Set(hm.days.filter { $0.total > 0 }.map { $0.level })
    expect(levelsPresent == Set([1, 2, 3, 4]), "Spread non-zero days span all levels 1..4, got \(levelsPresent)")
    expect(hm.days.last?.level == 4, "Peak day gets level 4")

    // Source/Host isolation + yesterday-anchored current streak (today=0, yesterday & 2d ago active -> currentStreak=2)
    let hmOrca = store.snapshot(range: .today, sourceFilter: "codex", hostFilter: "orca", now: now).heatmap
    expect(hmOrca.activeDays == 2 && hmOrca.totalTokens == 21_500, "codex × orca isolates heatmap (active=2, total=21500), got active=\(hmOrca.activeDays) total=\(hmOrca.totalTokens)")
    expect(hmOrca.currentStreakDays == 2 && hmOrca.longestStreakDays == 2, "Yesterday-anchored current streak == 2 when today is 0, got cur=\(hmOrca.currentStreakDays) long=\(hmOrca.longestStreakDays)")
    expect(hmOrca.peakDate == dayFmt.string(from: dayOffsetDate(1)) && hmOrca.peakTotal == 13_000, "Orca heatmap peak is yesterday (13000)")
    let yestCell = hmOrca.days.first { $0.date == dayFmt.string(from: dayOffsetDate(1)) }
    expect(yestCell?.reasoning == 400 && (yestCell?.estCostUsd ?? 0) > 0, "Heatmap cell carries reasoning=400 and estCostUsd > 0")

    // Empty filtered heatmap
    let hmEmpty = store.snapshot(range: .today, sourceFilter: "pi", hostFilter: "all", now: now).heatmap
    expect(hmEmpty.activeDays == 0 && hmEmpty.currentStreakDays == 0 && hmEmpty.longestStreakDays == 0 && hmEmpty.peakDate == nil && hmEmpty.peakTotal == 0,
           "Empty filtered heatmap resets all stats cleanly")

    // JSON keys verification
    let enc = JSONEncoder()
    if let data = try? enc.encode(snapToday), let jsonStr = String(data: data, encoding: .utf8) {
        expect(jsonStr.contains("\"heatmap\"") && jsonStr.contains("\"active_days\"") && jsonStr.contains("\"current_streak_days\"") && jsonStr.contains("\"longest_streak_days\"") && jsonStr.contains("\"peak_date\"") && jsonStr.contains("\"peak_total\"") && jsonStr.contains("\"total_tokens\""),
               "JSON contains all heatmap payload keys")
    } else {
        expect(false, "Failed to encode DashboardPayload with heatmap")
    }
}

// 11. Test Feature 4: Gemini CLI, OpenCode (SQLite + legacy JSON dedup), Cline, new Pricing rules, watch dirs & filters
do {
    // 11a. Pricing normalization & new default rules
    expect(PricingCatalog.normalizeModelName("openrouter/deepseek/deepseek-r1") == "deepseek-r1", "Strip openrouter/deepseek/ prefixes")
    expect(PricingCatalog.normalizeModelName("amazon-bedrock/anthropic/claude-haiku-4-5") == "claude-haiku-4-5", "Strip amazon-bedrock/anthropic/ prefixes")
    expect(PricingCatalog.normalizeModelName("github-copilot/gpt-4.1-mini") == "gpt-4.1-mini", "Strip github-copilot/ prefix")
    expect(PricingCatalog.normalizeModelName("x-ai/grok-3") == "grok-3", "Strip x-ai/ prefix")

    let tmpP = makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmpP) }
    let cat = PricingCatalog(configURL: tmpP.appendingPathComponent("pricing.json"))
    expect(abs(cat.price(for: "gemini-2.5-flash-lite-preview").inputPerMillion - 0.10) < 0.001, "gemini-2.5-flash-lite pricing matched before gemini-2.5-flash")
    expect(abs(cat.price(for: "gemini-2.0-flash").cacheReadPerMillion - 0.025) < 0.001, "gemini-2.0-flash pricing")
    expect(abs(cat.price(for: "claude-haiku-4-5-20251001").inputPerMillion - 1.00) < 0.001, "claude-haiku-4-5 pricing matched before claude-haiku")
    expect(abs(cat.price(for: "gpt-4.1-mini").inputPerMillion - 0.40) < 0.001 && abs(cat.price(for: "gpt-4.1").inputPerMillion - 2.00) < 0.001, "gpt-4.1-mini vs gpt-4.1 pricing")
    expect(abs(cat.price(for: "gpt-4o-2024-11-20").outputPerMillion - 10.00) < 0.001, "gpt-4o pricing")
    expect(abs(cat.price(for: "openrouter/deepseek/deepseek-r1").outputPerMillion - 2.19) < 0.001, "deepseek-r1 pricing")
    expect(abs(cat.price(for: "deepseek-chat").inputPerMillion - 0.27) < 0.001, "deepseek-chat pricing")
    expect(abs(cat.price(for: "qwen/qwen-2.5-coder-32b").outputPerMillion - 1.20) < 0.001, "qwen pricing")
    expect(abs(cat.price(for: "x-ai/grok-3").outputPerMillion - 15.00) < 0.001, "grok pricing")

    // 11b. End-to-end TelemetryStore with Gemini CLI (.json + .jsonl), OpenCode (opencode.db + legacy JSON overlap), and Cline
    let tmp = makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmp) }
    let now = Calendar.current.date(bySettingHour: 15, minute: 0, second: 0, of: Date())!
    let iso = ISO8601DateFormatter()
    let t1 = iso.string(from: now.addingTimeInterval(-120))
    let t2 = iso.string(from: now.addingTimeInterval(-60))
    let tsMs1 = Int64((now.addingTimeInterval(-120).timeIntervalSince1970 * 1000.0).rounded())
    let tsMs2 = Int64((now.addingTimeInterval(-60).timeIntervalSince1970 * 1000.0).rounded())

    // --- Seed Gemini CLI: projects.json + session-*.json + session-*.jsonl ---
    let geminiRoot = tmp.appendingPathComponent(".gemini")
    let geminiChats = geminiRoot.appendingPathComponent("tmp/hash_demo_1/chats")
    try FileManager.default.createDirectory(at: geminiChats, withIntermediateDirectories: true)
    try #"{"projects":{"hash_demo_1":"/Users/test/gemini-proj"}}"#
        .write(to: geminiRoot.appendingPathComponent("projects.json"), atomically: true, encoding: .utf8)

    let geminiSessionJSON = """
    {
      "sessionId": "gem-sess-1",
      "projectHash": "hash_demo_1",
      "startTime": "\(t1)",
      "lastUpdated": "\(t1)",
      "messages": [
        { "id": "u1", "timestamp": "\(t1)", "type": "user", "content": "Refactor auth middleware" },
        { "id": "g1", "timestamp": "\(t1)", "type": "gemini", "model": "gemini-3.1-pro-preview",
          "tokens": { "input": 20000, "output": 100, "cached": 15000, "thoughts": 400, "tool": 200, "total": 20700 },
          "toolCalls": [{ "id": "tc1", "name": "read_file" }, { "id": "tc2", "name": "edit_file" }] }
      ]
    }
    """
    try geminiSessionJSON.write(to: geminiChats.appendingPathComponent("session-2026-12-17.json"), atomically: true, encoding: .utf8)

    // Also test incremental Gemini CLI .jsonl format WITHOUT inline projectHash (must resolve from path via projects.json!)
    let geminiJsonl = [
        #"{"sessionId":"gem-sess-2","id":"u2","timestamp":"\#(t2)","type":"user","content":"Check CI workflow"}"#,
        #"{"sessionId":"gem-sess-2","id":"g2","timestamp":"\#(t2)","type":"gemini","model":"gemini-2.5-flash-lite","tokens":{"input":4000,"output":200,"cached":3000,"thoughts":100,"tool":0,"total":4300}}"#,
    ].joined(separator: "\n") + "\n"
    try geminiJsonl.write(to: geminiChats.appendingPathComponent("session-2026-12-17-b.jsonl"), atomically: true, encoding: .utf8)

    // --- Seed OpenCode: BOTH legacy JSON AND opencode.db sharing msg_shared (zero dupes!) + msg_db_only ---
    let ocRoot = tmp.appendingPathComponent(".local/share/opencode")
    let ocMsgDir = ocRoot.appendingPathComponent("storage/message/ses_oc1")
    let ocSessDir = ocRoot.appendingPathComponent("storage/session/proj1")
    let ocPartDir = ocRoot.appendingPathComponent("storage/part/msg_shared")
    try FileManager.default.createDirectory(at: ocMsgDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: ocSessDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: ocPartDir, withIntermediateDirectories: true)

    try #"{"id":"ses_oc1","directory":"/Users/test/opencode-app","title":"Build OpenCode parser"}"#
        .write(to: ocSessDir.appendingPathComponent("ses_oc1.json"), atomically: true, encoding: .utf8)
    try #"{"id":"prt_1","type":"tool","tool":"bash"}"#
        .write(to: ocPartDir.appendingPathComponent("prt_1.json"), atomically: true, encoding: .utf8)

    let ocSharedMsg = """
    {"id":"msg_shared","sessionID":"ses_oc1","role":"assistant","time":{"created":\(tsMs1 - 5000),"completed":\(tsMs1)},"modelID":"deepseek/deepseek-r1","providerID":"openrouter","tokens":{"input":1000,"output":300,"reasoning":200,"cache":{"read":4000,"write":500}}}
    """
    try ocSharedMsg.write(to: ocMsgDir.appendingPathComponent("msg_shared.json"), atomically: true, encoding: .utf8)

    let ocDbOnlyMsg = """
    {"id":"msg_db_only","sessionID":"ses_oc1","role":"assistant","time":{"created":\(tsMs2 - 4000),"completed":\(tsMs2)},"modelID":"claude-sonnet-4-20250514","providerID":"anthropic","tokens":{"input":2000,"output":400,"reasoning":100,"cache":{"read":6000,"write":0}}}
    """
    let ocDbPath = ocRoot.appendingPathComponent("opencode.db").path
    var ocDb: OpaquePointer?
    if sqlite3_open(ocDbPath, &ocDb) == SQLITE_OK, let h = ocDb {
        sqlite3_exec(h, "CREATE TABLE session (id TEXT PRIMARY KEY, project_id TEXT, parent_id TEXT, directory TEXT, title TEXT, time_created INTEGER, time_updated INTEGER);", nil, nil, nil)
        sqlite3_exec(h, "CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT, time_created INTEGER, time_updated INTEGER, data TEXT);", nil, nil, nil)
        sqlite3_exec(h, "CREATE TABLE part (id TEXT PRIMARY KEY, message_id TEXT, session_id TEXT, data TEXT);", nil, nil, nil)
        sqlite3_exec(h, "INSERT INTO session VALUES ('ses_oc1','p1',NULL,'/Users/test/opencode-app','Build OpenCode parser',\(tsMs1),\(tsMs2));", nil, nil, nil)
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(h, "INSERT INTO message VALUES (?, 'ses_oc1', ?, ?, ?);", -1, &stmt, nil) == SQLITE_OK, let st = stmt {
            for (mid, t, json) in [("msg_shared", tsMs1, ocSharedMsg), ("msg_db_only", tsMs2, ocDbOnlyMsg)] {
                sqlite3_reset(st)
                sqlite3_bind_text(st, 1, mid, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                sqlite3_bind_int64(st, 2, t)
                sqlite3_bind_int64(st, 3, t)
                sqlite3_bind_text(st, 4, json, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                sqlite3_step(st)
            }
            sqlite3_finalize(st)
        }
        sqlite3_exec(h, #"INSERT INTO part VALUES ('prt_1','msg_shared','ses_oc1','{"type":"tool","tool":"bash"}');"#, nil, nil, nil)
        sqlite3_exec(h, #"INSERT INTO part VALUES ('prt_2','msg_db_only','ses_oc1','{"type":"tool","tool":"edit"}');"#, nil, nil, nil)
        sqlite3_close(h)
    }

    // --- Seed Cline: Cursor globalStorage task with ui_messages.json + task_metadata.json ---
    let clineTaskDir = tmp.appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/saoudrizwan.claude-dev/tasks/task_cline_1")
    try FileManager.default.createDirectory(at: clineTaskDir, withIntermediateDirectories: true)

    let clineMeta = """
    {
      "model_usage": [
        { "ts": \(tsMs1 - 1000), "model_id": "claude-3-5-sonnet-20241022", "model_provider_id": "anthropic", "mode": "act" },
        { "ts": \(tsMs2 - 1000), "model_id": "openrouter/x-ai/grok-3", "model_provider_id": "openrouter", "mode": "act" }
      ],
      "files_in_context": [{ "path": "/Users/test/cline-web/src/App.tsx" }]
    }
    """
    try clineMeta.write(to: clineTaskDir.appendingPathComponent("task_metadata.json"), atomically: true, encoding: .utf8)

    let clineUI = """
    [
      { "ts": \(tsMs1 - 2000), "type": "say", "say": "text", "text": "Fix checkout button alignment" },
      { "ts": \(tsMs1), "type": "say", "say": "api_req_started", "text": "{\\"request\\":\\"Current Working Directory (/Users/test/cline-web)\\",\\"tokensIn\\":1500,\\"tokensOut\\":300,\\"cacheWrites\\":100,\\"cacheReads\\":8000,\\"cost\\":0.02}" },
      { "ts": \(tsMs1 + 500), "type": "say", "say": "tool", "text": "{\\"tool\\":\\"readFile\\"}" },
      { "ts": \(tsMs1 + 800), "type": "ask", "ask": "command", "text": "npm test" },
      { "ts": \(tsMs2 - 500), "type": "say", "say": "api_req_started", "text": "{\\"tokensIn\\":0,\\"tokensOut\\":0,\\"cacheWrites\\":0,\\"cacheReads\\":0}" },
      { "ts": \(tsMs2), "type": "say", "say": "api_req_started", "text": "{\\"tokensIn\\":1000,\\"tokensOut\\":500,\\"cacheWrites\\":0,\\"cacheReads\\":4000,\\"reasoningTokens\\":200}" }
    ]
    """
    try clineUI.write(to: clineTaskDir.appendingPathComponent("ui_messages.json"), atomically: true, encoding: .utf8)

    let paths = TelemetryPaths.defaultHome(tmp)
    let watchDirs = paths.existingWatchDirectories()
    expect(watchDirs.contains(paths.geminiCliTmpRoot.path), "Watch dirs include ~/.gemini/tmp")
    expect(watchDirs.contains(paths.openCodeDataRoot.path), "Watch dirs include OpenCode data root")
    expect(watchDirs.contains(clineTaskDir.deletingLastPathComponent().path), "Watch dirs include Cursor Cline tasks root")

    let store = TelemetryStore(
        paths: paths,
        pricing: PricingCatalog(configURL: tmp.appendingPathComponent("pricing.json")),
        settingsStore: SettingsStore(fileURL: tmp.appendingPathComponent("settings.json"))
    )
    _ = store.refreshIncremental()

    // Verify Gemini CLI (.json + .jsonl)
    let gemSnap = store.snapshot(range: .today, sourceFilter: "gemini-cli", hostFilter: "native", now: now)
    expect(gemSnap.overall.reqs == 2 && gemSnap.overall.sessions == 2, "Gemini CLI parsed 2 turns across .json + .jsonl, got reqs=\(gemSnap.overall.reqs) sess=\(gemSnap.overall.sessions)")
    // .json: uncached=(20000-15000)+200=5200, cached=15000, output=100+400=500, reas=400, total=20700
    // .jsonl: uncached=(4000-3000)+0=1000, cached=3000, output=200+100=300, reas=100, total=4300
    expect(gemSnap.overall.input == 6_200 && gemSnap.overall.cacheRead == 18_000 && gemSnap.overall.output == 800 && gemSnap.overall.reasoning == 500 && gemSnap.overall.total == 25_000,
           "Gemini CLI invariant exact: input=6200, cached=18000, output=800, reasoning=500, total=25000")
    expect(gemSnap.byProject.count == 1 && gemSnap.byProject.first?.name == "gemini-proj" && gemSnap.byProject.first?.stats.reqs == 2,
           "Gemini CLI resolves projectHash from path even when .jsonl omits inline projectHash, got \(gemSnap.byProject)")
    expect(gemSnap.sessionsList.first(where: { $0.conversationId == "gem-sess-2" })?.project == "gemini-proj",
           "Gemini CLI .jsonl session without inline projectHash resolves project == 'gemini-proj'")
    expect(gemSnap.sessionsList.contains { $0.title == "Refactor auth middleware" } && gemSnap.sessionsList.contains { $0.title == "Check CI workflow" },
           "Gemini CLI titles extracted for both .json and .jsonl sessions")
    expect(gemSnap.topTools.count == 2 && gemSnap.overall.toolCalls == 2, "Gemini CLI extracted 2 tool calls")

    // Verify OpenCode (SQLite + legacy JSON overlap -> strictly 2 unique turns, NO duplicate for msg_shared!)
    let ocSnap = store.snapshot(range: .today, sourceFilter: "opencode", hostFilter: "native", now: now)
    expect(ocSnap.overall.reqs == 2, "OpenCode deduplicates SQLite + legacy JSON to exactly 2 turns, got \(ocSnap.overall.reqs)")
    // msg_shared: in=1000, cr=4000, cw=500, out=300+200=500, reas=200 (total=6000, dur=5s)
    // msg_db_only: in=2000, cr=6000, cw=0, out=400+100=500, reas=100 (total=8500, dur=4s)
    expect(ocSnap.overall.total == 14_500 && ocSnap.overall.output == 1_000 && ocSnap.overall.reasoning == 300,
           "OpenCode separate reasoning added cleanly: total=14500, output=1000, reasoning=300, got tot=\(ocSnap.overall.total) out=\(ocSnap.overall.output) reas=\(ocSnap.overall.reasoning)")
    expect(ocSnap.overall.timedReqs == 2 && ocSnap.overall.avgOutputTokPerSec > 100.0, "OpenCode computes durationSec from time.completed - time.created")
    expect(ocSnap.byProject.first?.name == "opencode-app", "OpenCode project from session.directory")
    expect(ocSnap.overall.toolCalls == 2, "OpenCode extracted 2 tool calls from part table")

    // Verify Cline (skips 0-token entry, timestamp-matches model changes, extracts tools & project)
    let clSnap = store.snapshot(range: .today, sourceFilter: "cline", hostFilter: "native", now: now)
    expect(clSnap.overall.reqs == 2, "Cline parsed 2 non-zero api_req_started turns (skipped 0-token), got \(clSnap.overall.reqs)")
    expect(clSnap.overall.input == 2_500 && clSnap.overall.cacheRead == 12_000 && clSnap.overall.cacheWrite == 100 && clSnap.overall.output == 800 && clSnap.overall.reasoning == 200 && clSnap.overall.total == 15_400,
           "Cline token counts exact: total=15400, reasoning=200")
    expect(clSnap.byProject.first?.name == "cline-web", "Cline project extracted from CWD/context")
    expect(clSnap.sessionsList.first?.title == "Fix checkout button alignment", "Cline title from first say=text")
    let clModels = Set(clSnap.byModel.map { $0.name })
    expect(clModels == Set(["claude-3-5-sonnet-20241022", "grok-3"]), "Cline timestamp-matched both models (and normalized openrouter/x-ai/grok-3), got \(clModels)")
    expect(clSnap.overall.toolCalls == 2, "Cline extracted readFile + execute_command tools")

    // Verify all 3 appear together under hostFilter=native and are excluded under hostFilter=orca
    let allNative = store.snapshot(range: .today, sourceFilter: "all", hostFilter: "native", now: now)
    expect(allNative.overall.reqs == 6 && Set(allNative.bySource.map { $0.name }) == Set(["gemini-cli", "opencode", "cline"]),
           "All 3 new sources aggregate under hostFilter=native (6 reqs)")
    expect(store.snapshot(range: .today, sourceFilter: "all", hostFilter: "orca", now: now).overall.reqs == 0,
           "All 3 new sources excluded under hostFilter=orca")
    expect(AppInfo.version == "0.10.1", "AppInfo.version bumped to 0.10.1")
}

// Test Gemini Task Bridge read-only monitor, alerts integration, task detail, and locked config update
do {
    let tmp = makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmp) }

    // 1) Uninstalled directory
    let emptyBridge = BridgeStore(paths: BridgePaths(rootURL: tmp.appendingPathComponent("missing-bridge")))
    let emptySnap = emptyBridge.snapshot()
    expect(!emptySnap.installed && emptySnap.statusSummary == "uninstalled", "Uninstalled bridge root returns installed=false")
    expect(emptyBridge.activeAlerts(from: emptySnap).isEmpty, "Uninstalled bridge produces 0 alerts")

    // 2) Populated bridge root
    let bRoot = tmp.appendingPathComponent("gemini-task-bridge")
    for sub in ["inbox", "outbox", "sending", "sent/payloads", "failed", "control/inbox", "control/in_flight", "control/done", "logs"] {
        try FileManager.default.createDirectory(at: bRoot.appendingPathComponent(sub), withIntermediateDirectories: true)
    }

    let now = Date()
    let isoFmt = ISO8601DateFormatter()
    isoFmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let nowIso = isoFmt.string(from: now.addingTimeInterval(-3))
    let earlierIso = isoFmt.string(from: now.addingTimeInterval(-95))

    let healthJSON = """
    {
      "schemaVersion": 1,
      "bridgeVersion": "2.3.2",
      "capabilities": ["local_adapter", "daemon_control_plane", "chat_image"],
      "pid": 12345,
      "startedAt": "\(earlierIso)",
      "lastScanAt": "\(nowIso)",
      "axTrusted": true,
      "screenLocked": false,
      "geminiRunning": true,
      "geminiResponsive": true,
      "geminiPid": 999,
      "globalMode": "hybrid",
      "lastError": null
    }
    """
    try healthJSON.write(to: bRoot.appendingPathComponent(".daemon_health.json"), atomically: true, encoding: .utf8)

    let cfgJSON = """
    {
      "schemaVersion": 2,
      "global_mode": "hybrid",
      "poll_interval_seconds": 2.0,
      "max_parallel_tasks": 4,
      "in_progress_card_probe_seconds": 20.0,
      "max_task_wait_seconds": 1800,
      "notifications": true
    }
    """
    try cfgJSON.write(to: bRoot.appendingPathComponent("bridge_config.json"), atomically: true, encoding: .utf8)

    let pairsJSON = """
    {
      "schemaVersion": 2,
      "pairs": {
        "pair-alpha": {
          "pairId": "pair-alpha",
          "adapter": "local",
          "label": "Alpha Reviewer",
          "geminiTitle": "Alpha Review Chat",
          "workspacePath": "/Users/test/repo-a",
          "route": "gemini",
          "replyMode": "auto",
          "enabled": true,
          "ownerScope": "antigravity",
          "createdVia": "mcp",
          "updatedAt": "\(earlierIso)"
        },
        "pair-beta": {
          "pairId": "pair-beta",
          "adapter": "local",
          "label": "Beta Worker",
          "geminiTitle": "Beta Worker Chat",
          "workspacePath": "/Users/test/repo-b",
          "route": "gemini",
          "replyMode": "auto",
          "enabled": true,
          "ownerScope": "antigravity",
          "createdVia": "cli",
          "updatedAt": "\(earlierIso)"
        }
      }
    }
    """
    try pairsJSON.write(to: bRoot.appendingPathComponent("pairs.json"), atomically: true, encoding: .utf8)

    let ledgerJSON = """
    {
      "schemaVersion": 2,
      "tasks": {
        "t-done": {
          "status": "sent",
          "adapter": "local",
          "pairId": "pair-beta",
          "captureChannel": "ax_capture_sentinel",
          "payloadRelPath": "sent/payloads/t-done.json",
          "messageBytes": 42,
          "updatedAt": "\(nowIso)"
        }
      },
      "dispatches": {
        "t-attn": {
          "status": "needs_attention",
          "pairId": "pair-alpha",
          "adapter": "local",
          "geminiTitle": "Alpha Review Chat",
          "createdAt": "\(earlierIso)",
          "dispatchedAt": "\(earlierIso)",
          "updatedAt": "\(nowIso)",
          "attentionEpisode": 1
        },
        "t-run": {
          "status": "in_flight",
          "pairId": "pair-beta",
          "adapter": "local",
          "geminiTitle": "Beta Worker Chat",
          "createdAt": "\(earlierIso)",
          "dispatchedAt": "\(earlierIso)",
          "updatedAt": "\(nowIso)"
        },
        "t-queued": {
          "status": "queued",
          "pairId": "pair-beta",
          "adapter": "local",
          "geminiTitle": "Beta Worker Chat",
          "createdAt": "\(nowIso)",
          "updatedAt": "\(nowIso)"
        },
        "t-done": {
          "status": "completed",
          "pairId": "pair-beta",
          "adapter": "local",
          "geminiTitle": "Beta Worker Chat",
          "createdAt": "\(earlierIso)",
          "dispatchedAt": "\(earlierIso)",
          "completedAt": "\(nowIso)",
          "updatedAt": "\(nowIso)"
        }
      }
    }
    """
    try ledgerJSON.write(to: bRoot.appendingPathComponent("ledger.json"), atomically: true, encoding: .utf8)

    let payloadJSON = """
    {"schemaVersion": 1, "taskId": "t-done", "pairId": "pair-beta", "captureChannel": "ax_capture_sentinel", "message": "All checks passed cleanly.", "messageBytes": 26}
    """
    try payloadJSON.write(to: bRoot.appendingPathComponent("sent/payloads/t-done.json"), atomically: true, encoding: .utf8)

    let ctrlJSON = """
    {"requestId": "req-1234567890abcd", "kind": "list_chats", "status": "ok", "result": {"conversations": [{"title": "Alpha Review Chat"}], "currentTitle": "Alpha Review Chat"}}
    """
    try ctrlJSON.write(to: bRoot.appendingPathComponent("control/done/req-1234567890abcd.json"), atomically: true, encoding: .utf8)
    let quotaJSON = """
    {"schemaVersion": 1, "capturedAt": "\(nowIso)", "source": "passive", "currentUsagePct": 12, "currentResetText": "18:55", "weeklyUsagePct": 1, "weeklyResetText": "12月27日 03:55", "aiCreditsRemaining": 0, "updatedLabel": "刚刚"}
    """
    try quotaJSON.write(to: bRoot.appendingPathComponent(".usage_quota.json"), atomically: true, encoding: .utf8)
    try "2026-12-21 line1\n2026-12-21 line2\n".write(to: bRoot.appendingPathComponent("logs/bridge.log"), atomically: true, encoding: .utf8)

    // Mock Gemini.app diagnostic*.log
    let diagDir = tmp.appendingPathComponent("GeminiLogs")
    try FileManager.default.createDirectory(at: diagDir, withIntermediateDirectories: true)
    let diagContent = """
    20261221-143000.100 [com.apple.root.user-initiated-qos.cooperative] [RobinProcessQueryStreamer.swift process(_:host:):1415] [Stream] [0.140s] RECV#1: other extension [raw=1070B]
    20261221-143010.200 [com.apple.root.user-initiated-qos.cooperative] [DesktopToolServiceImpl.swift handleSessionRequest(_:coworkContext:):936] [ClientTools] Executing function call (1/1): view_file
    20261221-143012.300 [com.apple.root.user-initiated-qos.cooperative] [DesktopToolServiceImpl.swift handleSessionRequest(_:coworkContext:):936] [ClientTools] Executing function call (1/1): run_command
    20261221-143015.400 [com.apple.root.user-initiated-qos.cooperative] [DesktopToolServiceImpl.swift handleSessionRequest(_:coworkContext:):936] [ClientTools] Executing function call (1/1): view_file
    20261221-143120.500 [com.apple.root.user-initiated-qos.cooperative] [RobinProcessQueryStreamer.swift finishGenerateResponse(isMessageTreeCompleted:host:):1714] [Stream] [80.400s] RECV#120: isMessageTreeCompleted=true [raw=98200B]
    20261221-143120.600 [com.apple.root.user-initiated-qos.cooperative] [ChatQueryHandler.swift processStreamResponses():2292] [Stream] [80.500s] Loop exited normally after 121 responses
    20261221-143121.000 [com.apple.main-thread] [QuotaEnforcementServiceImpl.swift fetchQuotaInfo():703] Quota info updated, 1 modes over quota
        1 modes disabled,
    20261221-143122.000 [com.apple.main-thread] [UsageLimitsServiceImpl.swift performSmartModelSelectionFetch():147] UsageLimitsService: Smart model selection enabled: true
    20261221-143123.000 [com.apple.root.default-qos.cooperative] [FieldMaskRobinRpcUnaryInterceptor.swift rpcDidFinish():106] [FieldMask] method=NoPII<String>(value: "GetUsageInfo") masked=NoPII<Bool>(value: false) latencyMs=NoPII<String>(value: "240.00") sinceLaunchMs=NoPII<String>(value: "1000.00")
    """
    try diagContent.write(to: diagDir.appendingPathComponent("diagnostic20261221-143000-TEST.log"), atomically: true, encoding: .utf8)

    let bStore = BridgeStore(paths: BridgePaths(rootURL: bRoot, geminiDiagnosticLogsDir: diagDir))
    let bSnap = bStore.snapshot(now: now)
    expect(bSnap.installed, "Bridge snapshot marks installed=true")
    expect(bSnap.statusSummary == "attention", "needs_attention elevates statusSummary to attention, got \(bSnap.statusSummary)")
    expect(bSnap.activeSlots == 2 && bSnap.maxParallelTasks == 4 && bSnap.queuedCount == 1 && bSnap.needsAttentionCount == 1,
           "Bridge slot & queue counts accurate: active=\(bSnap.activeSlots) max=\(bSnap.maxParallelTasks) queued=\(bSnap.queuedCount) attn=\(bSnap.needsAttentionCount)")
    expect(bSnap.activeTasks.first?.taskId == "t-attn", "needs_attention task sorts first in activeTasks")
    expect(bSnap.scopeQuotas.first?.scope == "antigravity" && bSnap.scopeQuotas.first?.enabledCount == 2, "Scope quota calculated cleanly")
    expect(bSnap.recentControls.count == 1 && bSnap.recentControls.first?.kind == "list_chats", "Control queue parsed")
    expect(bSnap.recentLogs.count == 2, "Tail log reader extracted 2 lines")

    // Throughput & mixed token estimator assertions
    expect(bSnap.throughput.todayCompleted == 1 && bSnap.throughput.todayTasks == 4 && bSnap.throughput.totalCompleted == 1,
           "Bridge throughput counts todayCompleted=1, todayTasks=4, got \(bSnap.throughput)")
    expect(bSnap.throughput.estOutputTokensTotal > 0 && bSnap.throughput.avgDurationSec >= 80,
           "Bridge throughput estimates output tokens & avg duration")
    expect(BridgeStore.estimateTextTokens("中文测试代码") == 4 && BridgeStore.estimateTextTokens("hello world test") == 4,
           "Mixed CJK/ASCII estimator produces sensible bounds")

    // Diagnostic log telemetry & over-quota alert assertions
    let dg = bSnap.diagnostics
    expect(dg.logAvailable && dg.toolCallTotal == 3 && dg.topTools.first?.name == "view_file" && dg.topTools.first?.count == 2,
           "Diagnostic parser extracted 3 tool calls with view_file=2, got total=\(dg.toolCallTotal) top=\(dg.topTools)")
    expect(dg.streamCount == 1 && abs(dg.avgStreamSec - 80.5) < 0.1 && dg.avgStreamFrames == 121 && dg.lastStreamRawBytes == 98200,
           "Diagnostic parser extracted stream duration/frames/rawBytes")
    expect(dg.avgFirstPacketSec != nil && abs((dg.avgFirstPacketSec ?? 0) - 0.14) < 0.01, "Diagnostic parser extracted RECV#1 first packet latency")
    expect(dg.overQuotaModes == 1 && dg.disabledModes == 1 && dg.smartModelSelection == true && dg.avgRpcLatencyMs == 240.0,
           "Diagnostic parser extracted quota, smart model selection, and RPC latency")
    expect(bStore.activeAlerts(from: bSnap).contains { $0.kind == "bridge_over_quota" },
           "Over-quota diagnostic state generates bridge_over_quota alert")

    // Usage quota snapshot + GitHub URL validation + Antigravity host backup/merge config
    expect(bSnap.usageQuota?.currentUsagePct == 12 && bSnap.usageQuota?.weeklyUsagePct == 1 && bSnap.usageQuota?.aiCreditsRemaining == 0,
           "Bridge snapshot parses .usage_quota.json cleanly")
    expect(BridgeStore.isSafeGitHubRepoURL("https://github.com/xsj0413abc-ui/gemini-task-bridge.git"), "Valid GitHub URL accepted")
    expect(!BridgeStore.isSafeGitHubRepoURL("https://evil.com/x;rm -rf /"), "Unsafe repo URL rejected")
    let fakeBin = tmp.appendingPathComponent("fake-bridge")
    try "#!/bin/sh\necho ok\n".write(to: fakeBin, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeBin.path)
    let bStoreWithCli = BridgeStore(paths: BridgePaths(rootURL: bRoot, cliURL: fakeBin, geminiDiagnosticLogsDir: diagDir))
    let agyDir = tmp.appendingPathComponent(".gemini/config")
    try FileManager.default.createDirectory(at: agyDir, withIntermediateDirectories: true)
    try #"{"mcpServers":{"existing":{"command":"/usr/bin/true"}}}"#.write(to: agyDir.appendingPathComponent("mcp_config.json"), atomically: true, encoding: .utf8)
    let cfgRes = bStoreWithCli.configureHost(hostId: "antigravity", home: tmp)
    expect(cfgRes.ok, "configureHost(antigravity) succeeds with backup: \(cfgRes.message)")
    let mergedRaw = try String(contentsOf: agyDir.appendingPathComponent("mcp_config.json"), encoding: .utf8)
    expect(mergedRaw.contains("\"existing\"") && mergedRaw.contains("\"gemini-task-bridge\""), "Existing MCP servers preserved alongside gemini-task-bridge")
    let agyFiles = (try? FileManager.default.contentsOfDirectory(atPath: agyDir.path)) ?? []
    expect(agyFiles.contains { $0.hasPrefix("mcp_config.json.bak.") }, "Backup file created before writing mcp_config.json")

    // Semver & Changelog parser + Skill symlink + SKILL.md read/save/restore
    let parsedCl = BridgeStore.parseChangelogTopRelease("# Changelog\n\n## 2.4.0\n\n- Added quota\n\n## 2.3.2\n- Old\n")
    expect(parsedCl.version == "2.4.0" && parsedCl.preview.contains("Added quota"), "Changelog top release parsed cleanly")
    expect(BridgeStore.compareSemver("2.4.0", "2.3.2") > 0 && BridgeStore.compareSemver("2.4.0", "2.4.0") == 0, "Semver comparison exact")
    let parsedGH = BridgeStore.parseGitHubOwnerRepo("https://github.com/dff652/gemini-task-bridge.git")
    expect(parsedGH?.owner == "dff652" && parsedGH?.repo == "gemini-task-bridge", "GitHub owner/repo parsed")

    let mockSrcSkill = tmp.appendingPathComponent(".local/share/gemini-task-bridge-src/skills/gemini-task-bridge")
    try FileManager.default.createDirectory(at: mockSrcSkill, withIntermediateDirectories: true)
    try "---\nname: gemini-task-bridge\nmetadata:\n  version: \"2.4.0\"\n---\n# Original Skill\n".write(
        to: mockSrcSkill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8
    )
    // Legacy physical directory at canonical ~/.agents/skills/gemini-task-bridge should be backed up and migrated to symlink
    let legacyCanonical = tmp.appendingPathComponent(".agents/skills/gemini-task-bridge")
    try FileManager.default.createDirectory(at: legacyCanonical, withIntermediateDirectories: true)
    try "# Stale Physical Copy\n".write(to: legacyCanonical.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

    let mcpBeforeSync = try String(contentsOf: agyDir.appendingPathComponent("mcp_config.json"), encoding: .utf8)
    let syncOnlyRes = bStoreWithCli.syncSkillOnly(hostId: "antigravity", home: tmp)
    expect(syncOnlyRes.ok && syncOnlyRes.message.contains("v2.4.0"), "syncSkillOnly migrates physical canonical dir and links host: \(syncOnlyRes.message)")
    let canonicalAttrs = try? FileManager.default.attributesOfItem(atPath: legacyCanonical.path)
    expect((canonicalAttrs?[.type] as? FileAttributeType) == .typeSymbolicLink, "Canonical skill path replaced with symlink")
    let canonicalParentItems = (try? FileManager.default.contentsOfDirectory(atPath: tmp.appendingPathComponent(".agents/skills").path)) ?? []
    expect(canonicalParentItems.contains { $0.hasPrefix("gemini-task-bridge.bak.") }, "Legacy physical canonical skill backed up before replacement")
    let mcpAfterSync = try String(contentsOf: agyDir.appendingPathComponent("mcp_config.json"), encoding: .utf8)
    expect(mcpAfterSync == mcpBeforeSync, "syncSkillOnly does not modify mcp_config.json")

    let syncAllRes = bStoreWithCli.syncSkillOnly(hostId: "all", home: tmp)
    expect(syncAllRes.ok, "syncSkillOnly(all) succeeds: \(syncAllRes.message)")

    let doc1 = bStoreWithCli.readSkillDocument(home: tmp)
    expect(doc1.exists && doc1.version == "2.4.0" && doc1.content.contains("# Original Skill"), "readSkillDocument resolves symlinked SKILL.md")
    let saveRes = bStoreWithCli.saveSkillDocument(content: "# Edited Skill\n", home: tmp)
    expect(saveRes.ok && bStoreWithCli.readSkillDocument(home: tmp).content.contains("# Edited Skill"), "saveSkillDocument updates SKILL.md with backup")
    let restoreRes = bStoreWithCli.restoreSkillDocument(home: tmp)
    expect(restoreRes.ok && bStoreWithCli.readSkillDocument(home: tmp).content.contains("# Original Skill"), "restoreSkillDocument reverts from backup")

    // Task detail + traversal guard
    let detail = bStore.taskDetail(taskId: "t-done", now: now)
    expect(detail?.message == "All checks passed cleanly." && detail?.captureChannel == "ax_capture_sentinel", "Task detail reads archived payload")
    expect(bStore.taskDetail(taskId: "../pairs.json", now: now) == nil, "Task detail rejects path traversal")

    // TelemetryStore integration merges bridge alerts + payload
    let tStore = TelemetryStore(
        paths: TelemetryPaths.defaultHome(tmp),
        pricing: PricingCatalog(configURL: tmp.appendingPathComponent("p.json")),
        settingsStore: SettingsStore(fileURL: tmp.appendingPathComponent("s.json")),
        bridgeStore: bStore
    )
    let dash = tStore.snapshot(range: .today, now: now)
    expect(dash.geminiBridge?.installed == true, "DashboardPayload includes geminiBridge snapshot")
    expect(dash.alerts.contains { $0.kind == "bridge_needs_attention" && $0.source == "gemini-bridge" && $0.severity == "critical" },
           "Bridge needs_attention alert merged into active alerts")

    // Locked atomic config update (including legacy notifications toggle)
    let upd = bStore.updateConfig(maxParallelTasks: 3, inProgressCardProbeSeconds: 15.0, pollIntervalSeconds: 1.5, notifications: false)
    expect(upd.ok, "updateConfig succeeds under .config.lock: \(upd.message)")
    let bSnap2 = bStore.snapshot(now: now)
    expect(bSnap2.config.maxParallelTasks == 3 && bSnap2.config.inProgressCardProbeSeconds == 15.0 && bSnap2.config.pollIntervalSeconds == 1.5 && bSnap2.config.notifications == false,
           "Updated bridge_config.json persisted and re-read cleanly including notifications=false")

    // Stale heartbeat detection
    let staleSnap = bStore.snapshot(now: now.addingTimeInterval(60))
    expect(staleSnap.health?.isStale == true && staleSnap.statusSummary == "offline", "Heartbeat > 20s marks daemon stale/offline")
    expect(bStore.activeAlerts(from: staleSnap).contains { $0.kind == "bridge_daemon_stale" }, "Stale daemon raises bridge_daemon_stale alert")

    // Backwards-compatible AppSettings decoding (older JSON without notification fields)
    let legacySettingsData = #"{"menu_bar_mode":"cost","context_warn_threshold":120000}"#.data(using: .utf8)!
    let decodedLegacy = try JSONDecoder().decode(AppSettings.self, from: legacySettingsData)
    expect(decodedLegacy.menuBarMode == "cost" && decodedLegacy.notificationsEnabled == true && decodedLegacy.notifyBridgeEvents == true && decodedLegacy.notifyCooldownMinutes == 15,
           "Legacy settings.json decodes cleanly with notification defaults")

    // NotificationEngine: silent startup baseline, transition detection, cooldown, and toggle guards
    let engine = NotificationEngine()
    let t0: TimeInterval = 1_700_000_000
    let seedEvents = engine.evaluate(snapshot: dash, now: t0)
    expect(seedEvents.isEmpty, "NotificationEngine first evaluation seeds silently without flooding")

    // Transition: new task enters needs_attention & another times out
    var dash2 = dash
    if var br = dash2.geminiBridge {
        br.activeTasks.append(BridgeTaskItem(
            taskId: "t-new-attn",
            pairId: "codex-pair",
            geminiTitle: "Refactor Worker",
            ownerScope: "codex",
            status: "needs_attention",
            elapsedSec: 45,
            errorReason: "card_detected"
        ))
        br.recentTasks.append(BridgeTaskItem(
            taskId: "t-timeout-1",
            pairId: "agy-pair",
            geminiTitle: "Build Fixer",
            ownerScope: "antigravity",
            status: "timed_out",
            elapsedSec: 1800,
            errorReason: "max_task_wait_exceeded"
        ))
        if var h = br.health {
            h.geminiResponsive = false
            br.health = h
        }
        dash2.geminiBridge = br
    }
    let evs1 = engine.evaluate(snapshot: dash2, now: t0 + 10)
    expect(evs1.contains { $0.actionKind == "focus_gemini" && $0.targetId == "t-new-attn" }, "New needs_attention task triggers focus_gemini notification")
    expect(evs1.contains { $0.actionKind == "open_bridge_task" && $0.targetId == "t-timeout-1" }, "New timed_out task triggers open_bridge_task notification")
    expect(evs1.contains { $0.dedupKey == "bridge_unresponsive" }, "Unresponsive Gemini window triggers notification")

    // Repeating same state does not re-fire
    let evsRepeat = engine.evaluate(snapshot: dash2, now: t0 + 20)
    expect(evsRepeat.isEmpty, "Unchanged active states do not emit duplicate notifications")

    // Condition recovers then re-enters within cooldown -> suppressed; after cooldown -> fires again
    var dashRecovered = dash2
    if var br = dashRecovered.geminiBridge, var h = br.health {
        h.geminiResponsive = true
        br.health = h
        dashRecovered.geminiBridge = br
    }
    _ = engine.evaluate(snapshot: dashRecovered, now: t0 + 30)
    let evsCooldown = engine.evaluate(snapshot: dash2, now: t0 + 60)
    expect(!evsCooldown.contains { $0.dedupKey == "bridge_unresponsive" }, "Cooldown suppresses repeated condition notification")
    _ = engine.evaluate(snapshot: dashRecovered, now: t0 + 15 * 60)
    let evsAfterCooldown = engine.evaluate(snapshot: dash2, now: t0 + 16 * 60)
    expect(evsAfterCooldown.contains { $0.dedupKey == "bridge_unresponsive" }, "Notification fires again after cooldown expires")
    expect(decodedLegacy.excludeVerifyProbeSessions == true, "Legacy settings.json defaults excludeVerifyProbeSessions=true")
    expect(decodedLegacy.showVerifyTab == true && decodedLegacy.verifyDefaultSamples == 3 && decodedLegacy.verifyTimeoutSec == 120 && decodedLegacy.verifyDefaultTokenizer == false && decodedLegacy.verifyDefaultImageMode == false,
           "Legacy settings.json decodes with safe verify strategy defaults")
    var clampSettings = AppSettings(verifyDefaultSamples: 99, verifyTimeoutSec: 5)
    clampSettings.sanitize()
    expect(clampSettings.verifyDefaultSamples == 3 && clampSettings.verifyTimeoutSec == 30,
           "AppSettings.sanitize clamps verifyDefaultSamples (1..3) and verifyTimeoutSec (30..300)")
}

// Test Dubias Model Fingerprint Verification (Verdict Engine, Challenge Generator, Parsers, VerifyStore, Keychain Isolation, Stats & Drift Tracks, Probe Exclusion)
do {
    // 1. Model normalization & effort splitting
    let s1 = VerifyVerdictEngine.splitModelAndEffort("google-ai-ultra/gemini-4-neon-xhigh")
    expect(s1.model == "gemini-4-neon" && s1.effort == "xhigh", "Splits provider prefix and -xhigh effort: \(s1)")
    let s2 = VerifyVerdictEngine.splitModelAndEffort("claude-opus-5:high")
    expect(s2.model == "claude-opus-5" && s2.effort == "high", "Splits colon effort :high: \(s2)")
    let s3 = VerifyVerdictEngine.splitModelAndEffort("claude-sonnet-4-20250514")
    expect(s3.model == "claude-sonnet-4" && s3.effort == nil, "Strips 8-digit release date suffix: \(s3)")
    let s4 = VerifyVerdictEngine.splitModelAndEffort("google/models/gemini-4-helium[1m]")
    expect(s4.model == "gemini-4-helium" && s4.effort == nil, "Strips provider prefix and [1m] context tag: \(s4)")
    expect(VerifyVerdictEngine.modelsMatch("claude-opus-4-6", "claude-opus-4.6"), "Matches hyphen vs dot version")
    expect(VerifyVerdictEngine.modelsMatch("gemini-4-neon-preview", "google/models/gemini-4-neon-xhigh"), "Matches preview & effort/provider variants")
    expect(!VerifyVerdictEngine.modelsMatch("claude-opus-5", "claude-sonnet-5"), "Distinguishes distinct models")

    // 2. 5-State Verdict Engine
    let bank: [VerifyCandidate] = [
        VerifyCandidate(model: "claude-opus-5", displayName: "Claude Opus 5", family: "anthropic", familyName: "Anthropic", probability: 0.91, score: 12.4),
        VerifyCandidate(model: "claude-sonnet-5", displayName: "Claude Sonnet 5", family: "anthropic", familyName: "Anthropic", probability: 0.06, score: 3.1),
        VerifyCandidate(model: "gemini-4-neon", displayName: "Gemini 4 Neon", family: "google", familyName: "Google", probability: 0.03, score: 1.2),
    ]
    let vMatched = VerifyVerdictEngine.evaluate(
        claimedModel: "anthropic/claude-opus-5-high", bankModels: bank,
        topPrediction: "claude-opus-5", topPredictionName: "Claude Opus 5", topProbability: 0.91,
        usedOutputs: 3, evidenceInsufficient: false, errorMessage: nil
    )
    expect(vMatched.verdict == .matched && vMatched.claimedInBank, "High-confidence matching model -> matched")

    let vMismatch = VerifyVerdictEngine.evaluate(
        claimedModel: "claude-sonnet-5", bankModels: bank,
        topPrediction: "claude-opus-5", topPredictionName: "Claude Opus 5", topProbability: 0.91,
        usedOutputs: 3, evidenceInsufficient: false, errorMessage: nil
    )
    expect(vMismatch.verdict == .mismatch && vMismatch.claimedInBank, "High-confidence different bank model -> mismatch")

    let vUncertainLowProb = VerifyVerdictEngine.evaluate(
        claimedModel: "claude-opus-5", bankModels: bank,
        topPrediction: "claude-opus-5", topPredictionName: "Claude Opus 5", topProbability: 0.42,
        usedOutputs: 3, evidenceInsufficient: false, errorMessage: nil
    )
    expect(vUncertainLowProb.verdict == .uncertain, "Low probability (<0.55) -> uncertain")

    let vUncertainFew = VerifyVerdictEngine.evaluate(
        claimedModel: "claude-opus-5", bankModels: bank,
        topPrediction: "claude-opus-5", topPredictionName: "Claude Opus 5", topProbability: 0.95,
        usedOutputs: 2, evidenceInsufficient: true, errorMessage: nil
    )
    expect(vUncertainFew.verdict == .uncertain, "Fewer than 3 valid outputs -> uncertain")

    let vOutOfBank = VerifyVerdictEngine.evaluate(
        claimedModel: "gpt-6.3-astra", bankModels: bank,
        topPrediction: "claude-opus-5", topPredictionName: "Claude Opus 5", topProbability: 0.91,
        usedOutputs: 3, evidenceInsufficient: false, errorMessage: nil
    )
    expect(vOutOfBank.verdict == .outOfBank && !vOutOfBank.claimedInBank, "Unenrolled model (gpt-6.3-astra) -> outOfBank (no false alarm)")

    let vErr = VerifyVerdictEngine.evaluate(
        claimedModel: "claude-opus-5", bankModels: bank,
        topPrediction: nil, topPredictionName: nil, topProbability: nil,
        usedOutputs: 0, evidenceInsufficient: true, errorMessage: "HTTP 401"
    )
    expect(vErr.verdict == .error && vErr.reason == "HTTP 401", "Missing prediction with error -> error")

    // 3. Dubias Challenge Generator & Number Parser
    let chs = DubiasChallengeGenerator.generate(count: 3)
    expect(chs.count == 3, "Generates 3 challenges")
    let chLens = Set(chs.map { $0.expectedCount })
    expect(chLens.count == 3 && chs.allSatisfy { (292...332).contains($0.expectedCount) && !$0.prompt.isEmpty },
           "3 distinct challenge lengths in 292...332 with non-empty prompts")
    let parsedNums = DubiasChallengeGenerator.parseValidIntegers("Result: 1, 42, 355, 0, 356, -9, 12.5, foo77bar, 99\n200")
    expect(parsedNums == [1, 42, 355, 99, 200], "Parses only clean integers in 1...355, got \(parsedNums)")
    expect(DubiasChallengeGenerator.minimumNumbers(expectedCount: 300) == 165, "minimumNumbers matches Dubias 0.55 threshold")

    // 4. AGY JSON print output parser (including leading log noise & tool_calls detection)
    let agyClean = """
    [info] starting headless session
    {"conversation_id":"conv-probe-001","result":"12, 88, 241","tool_calls":[]}
    """
    let agyParsed1 = ModelVerifyRunner.parseAgyPrintOutput(agyClean)
    expect(agyParsed1.text == "12, 88, 241" && agyParsed1.sessionId == "conv-probe-001" && agyParsed1.toolCallsDetected == 0,
           "parseAgyPrintOutput extracts text, conversation_id, and 0 tool_calls despite leading log line")
    let agyWithTool = #"{"conversation_id":"conv-probe-002","result":"1, 2, 3","tool_calls":[{"name":"python"}]}"#
    let agyParsed2 = ModelVerifyRunner.parseAgyPrintOutput(agyWithTool)
    expect(agyParsed2.toolCallsDetected == 1 && agyParsed2.sessionId == "conv-probe-002",
           "parseAgyPrintOutput flags tool_calls > 0")

    // 5. Dubias fpd-detection-v1 & fpd-detection-batch-v1 JSON parser (with tokenizer + transportSessionId)
    let fpdV1JSON = """
    {
      "schema": "fpd-detection-v1",
      "bank": { "models": 78, "reference_sha256": "abc123def456" },
      "analysis": {
        "prediction": "gemini-4-neon",
        "prediction_name": "Gemini 4 Neon",
        "family_prediction_name": "Google",
        "probability": 0.94,
        "used_outputs": 3,
        "evidence": { "insufficient": false },
        "results": [
          { "model": "gemini-4-neon", "display_name": "Gemini 4 Neon", "family": "google", "family_name": "Google", "probability": 0.94, "score": 15.2 },
          { "model": "gemini-4-carbon", "display_name": "Gemini 4 Carbon", "family": "google", "family_name": "Google", "probability": 0.05, "score": 4.1 },
          { "model": "claude-opus-5", "display_name": "Claude Opus 5", "family": "anthropic", "family_name": "Anthropic", "probability": 0.01, "score": 0.8 }
        ]
      },
      "rounds": [{
        "samples": [
          { "state": "complete", "parsed_numbers": 310, "expected_count": 310, "transportSessionId": "codex-probe-sid-1" },
          { "state": "complete", "parsed_numbers": 298, "expected_count": 298, "transportSessionId": "codex-probe-sid-2" },
          { "state": "truncated", "parsed_numbers": 320, "expected_count": 320, "transportSessionId": "codex-probe-sid-3" }
        ]
      }],
      "tokenizer": {
        "verdict": {
          "status": "match",
          "summary": "Tokenizer token counts match reference",
          "expected_tokenizer": "gemini-spm"
        },
        "posterior": {
          "top": [{ "tokenizer": "gemini-spm", "probability": 0.99 }]
        }
      }
    }
    """.data(using: .utf8)!
    let reqCodex = VerifyRequest(targetKind: .codex, claimedModel: "gemini-4-neon-xhigh", enableTokenizer: true)
    let parsedRec1 = ModelVerifyRunner.parseDubiasDetectionJSON(
        fpdV1JSON, request: reqCodex, targetId: "cli:codex", targetLabel: "Codex CLI",
        endpointHost: nil, normalizedModel: "gemini-4-neon", effort: "xhigh",
        durationSec: 21.4, extraSamples: nil, extraProbeSessionIds: []
    )
    expect(parsedRec1 != nil && parsedRec1?.verdict == .matched, "Parsed fpd-detection-v1 as matched")
    expect(parsedRec1?.bankModelCount == 78 && parsedRec1?.bankSha256 == "abc123def456", "Parsed bank metadata")
    expect(parsedRec1?.candidates.count == 3 && parsedRec1?.samples.count == 3, "Parsed top candidates & 3 samples")
    expect(parsedRec1?.tokenizer?.status == "match" && parsedRec1?.tokenizer?.expectedTokenizer == "gemini-spm", "Parsed tokenizer summary")
    expect(Set(parsedRec1?.probeSessionIds ?? []) == Set(["codex-probe-sid-1", "codex-probe-sid-2", "codex-probe-sid-3"]),
           "Extracted all 3 transportSessionIds into probeSessionIds")

    // Batch envelope (fpd-detection-batch-v1)
    let batchJSON = """
    {
      "schema": "fpd-detection-batch-v1",
      "results": [
        {
          "schema": "fpd-detection-v1",
          "bank": { "models": 78 },
          "analysis": {
            "prediction": "claude-sonnet-5",
            "prediction_name": "Claude Sonnet 5",
            "probability": 0.89,
            "used_outputs": 3,
            "evidence": { "insufficient": false },
            "results": [
              { "model": "claude-sonnet-5", "display_name": "Claude Sonnet 5", "family": "anthropic", "family_name": "Anthropic", "probability": 0.89, "score": 11.1 },
              { "model": "claude-opus-5", "display_name": "Claude Opus 5", "family": "anthropic", "family_name": "Anthropic", "probability": 0.11, "score": 2.3 }
            ]
          }
        }
      ]
    }
    """.data(using: .utf8)!
    let reqApi = VerifyRequest(targetKind: .api, baseUrl: "https://relay.example.com/v1", apiFormat: "message", claimedModel: "claude-opus-5")
    let parsedRec2 = ModelVerifyRunner.parseDubiasDetectionJSON(
        batchJSON, request: reqApi, targetId: "api:relay", targetLabel: "Relay Proxy",
        endpointHost: "relay.example.com", normalizedModel: "claude-opus-5", effort: nil,
        durationSec: 18.2, extraSamples: nil, extraProbeSessionIds: []
    )
    expect(parsedRec2?.verdict == .mismatch && parsedRec2?.topPrediction == "claude-sonnet-5",
           "Parsed fpd-detection-batch-v1 mismatch (claimed claude-opus-5, got claude-sonnet-5)")

    // 6. VerifyStore: Keychain/Secret isolation, 0o600 permissions, KPI stats, drift tracks & unfiltered availableTargets
    let tmp = makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmp) }
    let histURL = tmp.appendingPathComponent("verify-history.json")
    let profURL = tmp.appendingPathComponent("verify-profiles.json")
    let memSecrets = InMemoryVerifySecretStore()
    let vStore = VerifyStore(historyURL: histURL, profilesURL: profURL, secretStore: memSecrets)

    let savedProf = vStore.saveProfile(
        VerifyApiProfile(id: "prof-relay", name: "Relay Proxy", baseUrl: "https://relay.example.com/v1", apiFormat: "responses", defaultModel: "claude-opus-5"),
        apiKey: "sk-super-secret-token-999"
    )
    expect(savedProf.hasKeychainKey == true, "Profile marks hasKeychainKey=true")
    expect(vStore.apiKey(forProfileId: "prof-relay") == "sk-super-secret-token-999", "Secret retrievable from secretStore")
    let rawProfFile = (try? String(contentsOf: profURL, encoding: .utf8)) ?? ""
    expect(!rawProfFile.contains("sk-super-secret-token-999"), "API key MUST NEVER appear in plaintext verify-profiles.json")
    let profAttrs = try FileManager.default.attributesOfItem(atPath: profURL.path)
    let profPerm = (profAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
    expect((profPerm & 0o777) == 0o600, "verify-profiles.json has 0o600 permissions, got \(String(profPerm, radix: 8))")

    // Append 3 records across 2 targets (including a drift on api:relay!)
    let tBase: TimeInterval = 1_766_300_000
    let r1 = VerifyRecord(
        id: "rec-1", timestamp: tBase, timestampText: "2026-12-21 10:00:00",
        targetKind: .api, targetId: "api:relay", targetLabel: "Relay Proxy",
        claimedModel: "claude-opus-5", normalizedClaimedModel: "claude-opus-5",
        verdict: .matched, verdictReason: "match",
        topPrediction: "claude-opus-5", topPredictionName: "Claude Opus 5", topProbability: 0.92,
        claimedInBank: true,
        tokenizer: VerifyTokenizerSummary(enabled: true, status: "match"), durationSec: 15.0
    )
    let r2 = VerifyRecord(
        id: "rec-2", timestamp: tBase + 3600, timestampText: "2026-12-21 11:00:00",
        targetKind: .api, targetId: "api:relay", targetLabel: "Relay Proxy",
        claimedModel: "claude-opus-5", normalizedClaimedModel: "claude-opus-5",
        verdict: .mismatch, verdictReason: "drift to sonnet",
        topPrediction: "claude-sonnet-5", topPredictionName: "Claude Sonnet 5", topProbability: 0.88,
        claimedInBank: true,
        tokenizer: VerifyTokenizerSummary(enabled: true, status: "mismatch"), durationSec: 21.0
    )
    let r3 = VerifyRecord(
        id: "rec-3", timestamp: tBase + 7200, timestampText: "2026-12-21 12:00:00",
        targetKind: .codex, targetId: "cli:codex", targetLabel: "Codex CLI",
        claimedModel: "gpt-6.3-astra", normalizedClaimedModel: "gpt-6.3-astra",
        verdict: .outOfBank, verdictReason: "not in bank",
        topPrediction: "gpt-6.2-astra", topPredictionName: "GPT-6.2 Astra", topProbability: 0.70,
        claimedInBank: false,
        durationSec: 24.0, probeSessionIds: ["probe-codex-session-xyz"]
    )
    vStore.appendRecord(r1)
    vStore.appendRecord(r2)
    vStore.appendRecord(r3)

    let dummyEnv = VerifyEnvironmentStatus(
        npxAvailable: true,
        nodeVersion: "v26.13.1",
        runnerMode: "npx",
        ready: true
    )
    let ovAll = vStore.buildOverview(env: dummyEnv)
    expect(ovAll.stats.totalRuns == 3 && ovAll.stats.matchedCount == 1 && ovAll.stats.mismatchCount == 1 && ovAll.stats.outOfBankCount == 1,
           "VerifyStatsSummary counts all verdicts accurately")
    expect(abs(ovAll.stats.matchRatePct - 50.0) < 0.01, "matchRatePct excludes outOfBank (1 / (1+1) = 50%), got \(ovAll.stats.matchRatePct)")
    expect(ovAll.stats.uniqueTargets == 2 && ovAll.stats.tokenizerRuns == 2 && ovAll.stats.tokenizerMatchCount == 1,
           "Unique targets & tokenizer summary exact")
    expect(abs(ovAll.stats.avgDurationSec - 20.0) < 0.01, "avgDurationSec == 20.0s")
    expect(ovAll.stats.lastMismatchAt == "2026-12-21 11:00:00", "Tracks most recent mismatch timestamp")

    // Drift tracks: api:relay has 2 chronological points and point[1].driftFromPrevious == true
    let relayTrack = ovAll.driftTracks.first { $0.targetId == "api:relay" }
    expect(relayTrack != nil && relayTrack?.points.count == 2 && relayTrack?.mismatchCount == 1,
           "Drift track detects model switch on api:relay (1 mismatch)")
    expect(relayTrack?.points[0].recordId == "rec-1" && relayTrack?.points[1].recordId == "rec-2" && relayTrack?.points[1].driftFromPrevious == true,
           "Drift track points ordered oldest -> newest with driftFromPrevious flagged")

    // Filtering by single target still preserves all availableTargets for dropdown
    let ovFiltered = vStore.buildOverview(env: dummyEnv, targetFilter: "cli:codex")
    expect(ovFiltered.timeline.count == 1 && ovFiltered.availableTargets.count == 2,
           "Filtered overview retains full availableTargets list (2) for dropdown switching")

    // 7. TelemetryStore E2E probe-session exclusion
    let fakeHome = tmp.appendingPathComponent("fake-home")
    let codexDir = fakeHome.appendingPathComponent(".codex/sessions/2026/12/21")
    try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)

    let now = Date()
    let isoFmt = ISO8601DateFormatter()
    isoFmt.formatOptions = [.withInternetDateTime]
    let tsIso = isoFmt.string(from: now.addingTimeInterval(-30))

    let probeLines = [
        #"{"timestamp":"\#(tsIso)","type":"session_meta","payload":{"id":"probe-codex-session-xyz","cwd":"/tmp/ap-probe","originator":"codex_cli_rs"}}"#,
        #"{"timestamp":"\#(tsIso)","type":"turn_context","payload":{"model":"gpt-6.3-astra"}}"#,
        #"{"timestamp":"\#(tsIso)","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":500,"cached_input_tokens":0,"output_tokens":400,"reasoning_output_tokens":0},"total_token_usage":{"input_tokens":500,"cached_input_tokens":0,"output_tokens":400,"reasoning_output_tokens":0}}}}"#,
    ].joined(separator: "\n") + "\n"
    let realLines = [
        #"{"timestamp":"\#(tsIso)","type":"session_meta","payload":{"id":"real-codex-session-001","cwd":"/Users/dev/my-app","originator":"codex_cli_rs"}}"#,
        #"{"timestamp":"\#(tsIso)","type":"turn_context","payload":{"model":"gpt-6.3-astra"}}"#,
        #"{"timestamp":"\#(tsIso)","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":3000,"cached_input_tokens":1000,"output_tokens":600,"reasoning_output_tokens":100},"total_token_usage":{"input_tokens":3000,"cached_input_tokens":1000,"output_tokens":600,"reasoning_output_tokens":100}}}}"#,
    ].joined(separator: "\n") + "\n"
    try probeLines.write(to: codexDir.appendingPathComponent("rollout-probe.jsonl"), atomically: true, encoding: .utf8)
    try realLines.write(to: codexDir.appendingPathComponent("rollout-real.jsonl"), atomically: true, encoding: .utf8)

    let sStore = SettingsStore(fileURL: tmp.appendingPathComponent("settings.json"))
    let tStore = TelemetryStore(
        paths: TelemetryPaths.defaultHome(fakeHome),
        pricing: PricingCatalog(configURL: tmp.appendingPathComponent("pricing.json")),
        settingsStore: sStore,
        bridgeStore: BridgeStore(paths: BridgePaths(rootURL: tmp.appendingPathComponent("no-bridge"))),
        verifyStore: vStore
    )
    _ = tStore.refreshIncremental()

    let snapExcluded = tStore.snapshot(range: .today, sourceFilter: "codex", now: now)
    expect(snapExcluded.overall.reqs == 1 && snapExcluded.sessionsList.count == 1 && snapExcluded.sessionsList.first?.conversationId == "real-codex-session-001",
           "TelemetryStore excludes verify probe sessions by default (reqs=\(snapExcluded.overall.reqs))")
    let pulseExcluded = tStore.livePulse(sourceFilter: "codex", now: now)
    expect(pulseExcluded.reqs5m == 1 && pulseExcluded.activeSessionsCount == 1, "livePulse also excludes verify probe sessions when enabled")

    sStore.update { $0.excludeVerifyProbeSessions = false }
    let snapIncluded = tStore.snapshot(range: .today, sourceFilter: "codex", now: now)
    expect(snapIncluded.overall.reqs == 2 && snapIncluded.sessionsList.count == 2,
           "Disabling excludeVerifyProbeSessions restores probe sessions in TelemetryStore (reqs=\(snapIncluded.overall.reqs))")

    // 8. Per-agent model catalog (reads local Codex/Pi/Claude configs + per-agent TelemetryStore history without cross-leaking)
    let codexCfgDir = fakeHome.appendingPathComponent(".codex")
    let piCfgDir = fakeHome.appendingPathComponent(".pi/agent")
    let claudeCfgDir = fakeHome.appendingPathComponent(".claude")
    try FileManager.default.createDirectory(at: codexCfgDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: piCfgDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: claudeCfgDir, withIntermediateDirectories: true)

    let codexToml = """
    model = "gpt-6.3-astra"
    model_reasoning_effort = "high"

    [desktop]
    model = "should-not-override"
    """
    try codexToml.write(to: codexCfgDir.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)
    try #"{"defaultProvider":"google-ai-ultra","defaultModel":"gemini-4-hydrogen"}"#.write(
        to: piCfgDir.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8
    )
    try #"{"google-ai-ultra":{"models":[{"id":"gemini-3.5-flash-lite"},{"id":"gemini-4-neon"}]},"other":{"models":[{"id":"custom-pi-model"}]}}"#.write(
        to: piCfgDir.appendingPathComponent("models-store.json"), atomically: true, encoding: .utf8
    )
    try #"{"effortLevel":"high","model":"google/models/gemini-4-helium[1m]","modelPicker":{"options":[{"model":"google/models/gemini-4-neon[1m]"},{"model":"claude-opus-5-5"}]}}"#.write(
        to: claudeCfgDir.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8
    )

    let recentByAgent = tStore.recentModelsByVerifyAgent()
    expect(recentByAgent["codex"] == ["gpt-6.3-astra"], "TelemetryStore groups Codex models under codex key")
    expect(recentByAgent["agy"] == nil, "Unobserved agent has no leaked models from Codex")

    let hints = VerifyModelCatalog.buildHints(
        home: fakeHome,
        historyByAgent: ["codex": ["gpt-6.3-astra"], "agy": ["gemini-4-neon-xhigh", "gemini-4-carbon-high"]]
    )
    expect(hints["codex"]?.defaultModel == "gpt-6.3-astra" && hints["codex"]?.defaultEffort == "high",
           "Codex hint reads top-level TOML model & effort without being overwritten by [desktop]")
    expect(!(hints["codex"]?.models.contains("gemini-4-neon-xhigh") ?? true),
           "Codex model list MUST NOT contain AGY gemini-4-neon-xhigh")
    expect(hints["pi"]?.defaultModel == "gemini-4-hydrogen" && hints["pi"]?.models.first == "gemini-4-hydrogen" && (hints["pi"]?.models.contains("gemini-3.5-flash-lite") ?? false),
           "Pi hint reads settings.json defaultModel + models-store.json models")
    expect(hints["claude"]?.defaultModel == "google/models/gemini-4-helium[1m]" && hints["claude"]?.defaultEffort == "high" && (hints["claude"]?.models.contains("google/models/gemini-4-neon[1m]") ?? false),
           "Claude hint preserves custom modelPicker.options & effortLevel")
    expect(hints["agy"]?.defaultModel == "gemini-4-neon" && hints["agy"]?.defaultEffort == "xhigh" && !(hints["agy"]?.models.contains("gpt-6.3-astra") ?? true),
           "AGY hint prioritizes AGY telemetry history (base model + extracted effort) and excludes Codex models")

    // 9. VerifyStrategyConfig propagation in VerifyOverviewPayload
    let customStrategy = VerifyStrategyConfig(
        excludeProbeSessions: false, showVerifyTab: false, defaultSamples: 1, timeoutSec: 60, defaultTokenizer: true, defaultImageMode: true
    )
    let ovStrat = vStore.buildOverview(env: dummyEnv, strategy: customStrategy)
    expect(ovStrat.strategy == customStrategy && ovStrat.excludeProbeSessions == false,
           "VerifyOverviewPayload carries VerifyStrategyConfig and mirrors excludeProbeSessions")
}

// MARK: - 14. UpdateEngine & Bilingual/Updater Settings

do {
    expect(UpdateEngineHelpers.compareSemVer("v0.9.0", "0.10.0") == -1, "SemVer compares minor numerically (0.9.0 < 0.10.0)")
    expect(UpdateEngineHelpers.compareSemVer("1.0.0", "1.0.0-beta.1") == 1, "SemVer treats stable > prerelease")
    expect(UpdateEngineHelpers.compareSemVer("v0.9.0", "0.9.0") == 0, "SemVer strips v prefix")

    expect(UpdateEngineHelpers.applyDownloadMirror(url: "https://github.com/a/b.zip", mirrorPrefix: "https://ghproxy.net") == "https://ghproxy.net/https://github.com/a/b.zip",
           "Mirror prefix appends slash cleanly")
    expect(UpdateEngineHelpers.applyDownloadMirror(url: "https://github.com/a/b.zip", mirrorPrefix: "http://insecure.local") == "https://github.com/a/b.zip",
           "Non-HTTPS mirror prefix is ignored for safety")

    let sampleJSON = """
    [
      {
        "tag_name": "v0.10.0-beta.1",
        "name": "AgentPulse v0.10.0 Beta 1",
        "draft": false,
        "prerelease": true,
        "body": "### Beta\\n- Preview feature",
        "html_url": "https://github.com/dff652/agent-pulse/releases/tag/v0.10.0-beta.1",
        "published_at": "2026-12-22T08:00:00Z",
        "assets": [
          {"name": "AgentPulse-v0.10.0-beta.1-macos-universal.zip", "browser_download_url": "https://example.com/beta.zip", "size": 5000000},
          {"name": "SHA256SUMS.txt", "browser_download_url": "https://example.com/SHA256SUMS.txt", "size": 200}
        ]
      },
      {
        "tag_name": "v0.9.1",
        "name": "AgentPulse v0.9.1",
        "draft": false,
        "prerelease": false,
        "body": "### Fixed\\n- Bug fix",
        "html_url": "https://github.com/dff652/agent-pulse/releases/tag/v0.9.1",
        "published_at": "2026-12-21T10:00:00Z",
        "assets": [
          {"name": "AgentPulse-v0.9.1-macos-universal.zip", "browser_download_url": "https://example.com/stable.zip", "size": 4900000},
          {"name": "SHA256SUMS.txt", "browser_download_url": "https://example.com/SHA256SUMS.txt", "size": 200}
        ]
      },
      {
        "tag_name": "v9.9.9",
        "draft": true,
        "prerelease": false,
        "assets": []
      }
    ]
    """
    let stableRes = UpdateEngineHelpers.parseGitHubReleases(data: Data(sampleJSON.utf8), currentVersion: "0.9.0", channel: "stable")
    expect(stableRes.hasUpdate && stableRes.latestVersion == "0.9.1" && stableRes.state == "available" && stableRes.assetName == "AgentPulse-v0.9.1-macos-universal.zip",
           "Stable channel ignores draft & prerelease and picks v0.9.1")
    let preRes = UpdateEngineHelpers.parseGitHubReleases(data: Data(sampleJSON.utf8), currentVersion: "0.9.0", channel: "prerelease")
    expect(preRes.hasUpdate && preRes.latestVersion == "0.10.0-beta.1" && preRes.isPrerelease,
           "Prerelease channel picks v0.10.0-beta.1")
    let upToDate = UpdateEngineHelpers.parseGitHubReleases(data: Data(sampleJSON.utf8), currentVersion: "0.9.1", channel: "stable")
    expect(!upToDate.hasUpdate && upToDate.state == "up_to_date", "Matching version reports up_to_date")

    let tmpFile = FileManager.default.temporaryDirectory.appendingPathComponent("ap-sha-test-\(UUID().uuidString).bin")
    defer { try? FileManager.default.removeItem(at: tmpFile) }
    try Data("agent-pulse-checksum".utf8).write(to: tmpFile)
    let digest = UpdateEngineHelpers.sha256Hex(fileURL: tmpFile) ?? ""
    let sums = "\(digest)  AgentPulse-v0.9.1-macos-universal.zip\n"
    expect(digest.count == 64 && UpdateEngineHelpers.parseSHA256Sums(sums, filename: "AgentPulse-v0.9.1-macos-universal.zip") == digest,
           "SHA256 file digest matches parsed SHA256SUMS.txt entry")

    var s = AppSettings.default
    s.language = "fr"
    s.updateCheckIntervalHours = 99
    s.updateChannel = "nightly"
    s.updateNotesTiming = "bogus"
    s.updateDownloadMirror = "http://bad.example"
    s.themeMode = "neon"
    s.uiStyle = "glossy"
    s.sanitize()
    expect(s.language == "system" && s.themeMode == "system" && s.uiStyle == "native" && s.updateCheckIntervalHours == 6 && s.updateChannel == "stable" && s.updateNotesTiming == "after" && s.updateDownloadMirror == "",
           "AppSettings.sanitize enforces valid language, theme, uiStyle & updater values")

    let agyArgs = ModelVerifyRunner.buildCLIProbeArgs(kind: .agy, model: "gemini-4-neon-xhigh", effort: "high", prompt: "Generate 10 numbers")
    expect(agyArgs.contains("--output-format") && agyArgs.contains("json") && agyArgs.contains("-p=Generate 10 numbers") && !agyArgs.contains("--effort"),
           "AGY CLI probe attaches prompt to -p= and omits conflicting --effort when model name encodes effort suffix")
    if let pIdx = agyArgs.firstIndex(where: { $0.hasPrefix("-p") }) {
        expect(agyArgs[pIdx] == "-p=Generate 10 numbers", "AGY CLI -p flag never takes --output-format as prompt")
    }
    let agyNoSuffix = ModelVerifyRunner.buildCLIProbeArgs(kind: .agy, model: "gemini-4-neon", effort: "high", prompt: "Test")
    expect(agyNoSuffix.contains("--effort") && agyNoSuffix.contains("high"),
           "AGY CLI probe includes --effort when model name has no encoded effort suffix")

    let insuffMatch = VerifyVerdictEngine.evaluate(
        claimedModel: "gemini-4-neon-high",
        bankModels: [VerifyCandidate(model: "gemini-4-neon", displayName: "gemini-4-neon")],
        topPrediction: "gemini-4-neon",
        topPredictionName: "gemini-4-neon",
        topProbability: 0.992,
        usedOutputs: 3,
        evidenceInsufficient: true,
        errorMessage: nil
    )
    expect(insuffMatch.verdict == .uncertain && insuffMatch.reason.contains("边际区分度有限"),
           "VerifyVerdictEngine clarifies Dubias marginal-evidence reason when 3/3 samples match at high probability")

    // Codex native local rate_limits parsing + ap-probe fallback exclusion + budget settings
    var codexCur = FileCursor(path: "/tmp/codex.jsonl", source: .codex, conversationId: "c1", project: "proj", title: "test")
    let codexRlLine = #"{"timestamp":"2026-12-21T10:00:00Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":100,"cached_input_tokens":50,"output_tokens":20},"model_context_window":200000},"rate_limits":{"plan_type":"plus","primary":{"used_percent":7.0,"window_minutes":300,"resets_at":1797848394},"secondary":{"used_percent":18.0,"window_minutes":10080,"resets_at":1798322820},"credits":{"balance":"6126.20"}}}}"#.data(using: .utf8)!
    let codexParsed = LogParsers.parseCodexLines([codexRlLine], cursor: &codexCur)
    expect(codexParsed.count == 1 && codexCur.latestCodexRateLimit?.primaryUsedPct == 7.0 && codexCur.latestCodexRateLimit?.secondaryUsedPct == 18.0 && codexCur.latestCodexRateLimit?.planType == "plus",
           "Codex parser extracts native local rate_limits without network or credentials")

    let probeRec = TurnRecord(
        dedupKey: "k-probe", conversationId: "untracked-cid", stepIndex: 1, timestamp: 100,
        source: .agyCli, model: "gemini-4-neon", project: "ap-probe-1142A13C", title: "ap-probe-1142A13C",
        inputTokens: 10, cacheReadTokens: 0, cacheWriteTokens: 0, outputTokens: 5
    )
    let normalRec = TurnRecord(
        dedupKey: "k-norm", conversationId: "norm-cid", stepIndex: 1, timestamp: 100,
        source: .agyApp, model: "gemini-4-neon", project: "agent-pulse", title: "Feature",
        inputTokens: 10, cacheReadTokens: 0, cacheWriteTokens: 0, outputTokens: 5
    )
    expect(TelemetryStore.isVerifyProbeTurn(probeRec, excludedIds: []) && !TelemetryStore.isVerifyProbeTurn(normalRec, excludedIds: []),
           "TelemetryStore excludes ap-probe-* fallback workspaces even when probe session ID was not recorded")

    var budgetSettings = AppSettings(dailyBudgetUsd: -10, monthlyBudgetUsd: 500)
    budgetSettings.sanitize()
    expect(budgetSettings.dailyBudgetUsd == 0 && budgetSettings.monthlyBudgetUsd == 500,
           "AppSettings sanitizes offline daily & monthly budget caps safely")

    // AGY model catalog strips effort suffix to avoid duplicating Effort picker
    let agyHints = VerifyModelCatalog.buildHints(
        home: URL(fileURLWithPath: "/nonexistent"),
        historyByAgent: ["agy": ["gemini-4-neon-xhigh", "gemini-4-neon-high", "gemini-4-neon-medium"]]
    )["agy"]
    expect(agyHints?.defaultModel == "gemini-4-neon" && agyHints?.defaultEffort == "xhigh" && (agyHints?.models.filter { $0.contains("gemini-4-neon") }.count ?? 0) == 1,
           "VerifyModelCatalog deduplicates AGY effort-suffixed models into base model + defaultEffort")

    // Drift track does NOT flag weak-confidence recovery back to claimed model as drift
    let tmpDirDrift = FileManager.default.temporaryDirectory.appendingPathComponent("ap-drift-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpDirDrift, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDirDrift) }
    let driftStore = VerifyStore(
        historyURL: tmpDirDrift.appendingPathComponent("h.json"),
        profilesURL: tmpDirDrift.appendingPathComponent("p.json"),
        secretStore: InMemoryVerifySecretStore()
    )
    driftStore.appendRecord(VerifyRecord(
        timestamp: 100, timestampText: "2026-12-21 17:55:00",
        targetKind: .agy, targetId: "agy", targetLabel: "AGY CLI",
        claimedModel: "gemini-4-neon-xhigh", normalizedClaimedModel: "gemini-4-neon",
        verdict: .uncertain, verdictReason: "weak", topPrediction: "gemini-4-hydrogen", topProbability: nil
    ))
    driftStore.appendRecord(VerifyRecord(
        timestamp: 200, timestampText: "2026-12-21 17:57:00",
        targetKind: .agy, targetId: "agy", targetLabel: "AGY CLI",
        claimedModel: "gemini-4-neon-high", normalizedClaimedModel: "gemini-4-neon",
        verdict: .uncertain, verdictReason: "marginal", topPrediction: "gemini-4-neon", topProbability: 0.992
    ))
    let tracksUncertain = driftStore.computeDriftTracks(records: driftStore.allRecords())
    expect(tracksUncertain.first?.points.allSatisfy { !$0.driftFromPrevious } == true,
           "VerifyStore.computeDriftTracks does not falsely flag uncertain recovery back to claimed model as drift")

    driftStore.appendRecord(VerifyRecord(
        timestamp: 300, timestampText: "2026-12-21 18:00:00",
        targetKind: .agy, targetId: "agy", targetLabel: "AGY CLI",
        claimedModel: "gemini-4-neon", normalizedClaimedModel: "gemini-4-neon",
        verdict: .matched, verdictReason: "ok", topPrediction: "gemini-4-neon", topProbability: 0.99
    ))
    driftStore.appendRecord(VerifyRecord(
        timestamp: 400, timestampText: "2026-12-21 18:10:00",
        targetKind: .agy, targetId: "agy", targetLabel: "AGY CLI",
        claimedModel: "gemini-4-neon", normalizedClaimedModel: "gemini-4-neon",
        verdict: .mismatch, verdictReason: "drift", topPrediction: "gemini-4-hydrogen", topProbability: 0.98
    ))
    let tracksReal = driftStore.computeDriftTracks(records: driftStore.allRecords())
    expect(tracksReal.first?.points.last?.driftFromPrevious == true,
           "VerifyStore.computeDriftTracks flags genuine matched -> mismatch model switch as drift")

    let backup = ConfigBackupPayload(
        exportedAt: "2026-12-21T17:00:00Z",
        settings: AppSettings(language: "en", themeMode: "dark", uiStyle: "minimal"),
        pricingOverrides: ["custom-model": ModelPrice(inputPerMillion: 2.0, cacheReadPerMillion: 0.2, cacheWritePerMillion: 2.0, outputPerMillion: 8.0, contextWindow: 200_000)]
    )
    let backupData = try JSONEncoder().encode(backup)
    let decodedBackup = try JSONDecoder().decode(ConfigBackupPayload.self, from: backupData)
    expect(decodedBackup.settings.themeMode == "dark" && decodedBackup.settings.uiStyle == "minimal" && decodedBackup.pricingOverrides["custom-model"]?.outputPerMillion == 8.0,
           "ConfigBackupPayload round-trips settings and pricing overrides cleanly")

    // BridgeStore quota refresh result parsing (pending tasks_in_flight, legacy pending, parse_failed, ok)
    let rPendingTasks = BridgeStore.parseRefreshUsageQuotaResult(
        exitCode: 3,
        stdout: #"{"ok":false,"completed":false,"requestId":"abc","status":"pending","reason":"tasks_in_flight","activeTasks":2,"queued":true}"#,
        stderr: ""
    )
    expect(!rPendingTasks.ok && rPendingTasks.output == nil && rPendingTasks.message.contains("2 个") && rPendingTasks.message.contains("排队"),
           "BridgeStore explains tasks_in_flight pending quota refresh clearly without raw JSON")

    let rPendingLegacy = BridgeStore.parseRefreshUsageQuotaResult(
        exitCode: 3,
        stdout: #"{"ok":false,"completed":false,"requestId":"abc","status":"pending"}"#,
        stderr: ""
    )
    expect(!rPendingLegacy.ok && rPendingLegacy.output == nil && rPendingLegacy.message.contains("排队"),
           "BridgeStore handles legacy pending quota refresh gracefully")

    let rParseFail = BridgeStore.parseRefreshUsageQuotaResult(
        exitCode: 2,
        stdout: #"{"ok":false,"completed":true,"status":"failed","error":"usage_quota_parse_failed"}"#,
        stderr: ""
    )
    expect(!rParseFail.ok && rParseFail.message.contains("未能") && rParseFail.output != nil,
           "BridgeStore surfaces usage_quota_parse_failed specifically")

    let rQuotaOk = BridgeStore.parseRefreshUsageQuotaResult(exitCode: 0, stdout: #"{"ok":true}"#, stderr: "")
    expect(rQuotaOk.ok && rQuotaOk.output == nil, "BridgeStore handles successful quota refresh")

    // Speed outlier guard + AGY timing rewind & streaming accuracy test
    expect(!TelemetryStore.isSaneTimedTurn(outputTokens: 1200, durationSec: 0.10),
           "isSaneTimedTurn rejects corrupt sub-250ms >2000 tok/s spikes")
    expect(TelemetryStore.isSaneTimedTurn(outputTokens: 800, durationSec: 4.0),
           "isSaneTimedTurn accepts realistic 200 tok/s turns")

    let tmpRewind = makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmpRewind) }
    let agyRoot = tmpRewind.appendingPathComponent(".gemini/antigravity")
    let cidRew = "conv-rewind-1"
    let logDir = agyRoot.appendingPathComponent("brain/\(cidRew)/.system_generated/logs")
    let convDir = agyRoot.appendingPathComponent("conversations")
    try FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: convDir, withIntermediateDirectories: true)
    let trURL = logDir.appendingPathComponent("transcript.jsonl")
    let dbURL = convDir.appendingPathComponent("\(cidRew).db")

    let nowSec = UInt64(Date().timeIntervalSince1970)
    let isoFmt = ISO8601DateFormatter()
    isoFmt.formatOptions = [.withInternetDateTime]

    // Create SQLite DB where idx=10 is initially a short GENERIC tool step (step_type=5, dur=1.0s)
    var rwDb: OpaquePointer?
    expect(sqlite3_open(dbURL.path, &rwDb) == SQLITE_OK, "Open temp AGY SQLite DB")
    if let h = rwDb {
        sqlite3_exec(h, "CREATE TABLE steps (idx INTEGER PRIMARY KEY, step_type INTEGER NOT NULL DEFAULT 0, metadata BLOB);", nil, nil, nil)
        let toolMeta = encodeTimestampField(fieldNum: 1, sec: nowSec - 60, nanos: 0)
            + encodeTimestampField(fieldNum: 6, sec: nowSec - 59, nanos: 0)
            + encodeTimestampField(fieldNum: 7, sec: nowSec - 59, nanos: 0)
        var ins: OpaquePointer?
        sqlite3_prepare_v2(h, "INSERT INTO steps (idx, step_type, metadata) VALUES (10, 5, ?);", -1, &ins, nil)
        toolMeta.withUnsafeBytes { raw in
            _ = sqlite3_bind_blob(ins, 1, raw.baseAddress, Int32(raw.count), nil)
            _ = sqlite3_step(ins)
        }
        sqlite3_finalize(ins)
        sqlite3_close(h)
    }

    // Initial scan caches DB maxIdx=10 (but must ignore step_type=5 tool step)
    let t0Iso = isoFmt.string(from: Date(timeIntervalSince1970: Double(nowSec - 60)))
    try (#"{"step_index":8,"created_at":"\#(t0Iso)","model":"gemini-4-neon-high","input_tokens":1000,"cache_read_tokens":9000,"output_tokens":200}"# + "\n")
        .write(to: trURL, atomically: true, encoding: .utf8)

    let emptyDir = tmpRewind.appendingPathComponent("empty")
    try FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)
    let rewStore = TelemetryStore(
        paths: TelemetryPaths.defaultHome(tmpRewind),
        settingsStore: SettingsStore(fileURL: tmpRewind.appendingPathComponent("s.json")),
        bridgeStore: BridgeStore(paths: BridgePaths(rootURL: emptyDir)),
        verifyStore: VerifyStore(historyURL: tmpRewind.appendingPathComponent("vh.json"), profilesURL: tmpRewind.appendingPathComponent("vp.json"), secretStore: InMemoryVerifySecretStore())
    )
    _ = rewStore.refreshIncremental()

    // Now simulate rewind: idx=10 becomes a PLANNER_RESPONSE (step_type=15, dur=20s, ttft=15s, decode=5s, out=1000)
    let tNewSec = nowSec - 25
    let tNewIso = isoFmt.string(from: Date(timeIntervalSince1970: Double(tNewSec)))
    let fhRew = try FileHandle(forWritingTo: trURL)
    try fhRew.seekToEnd()
    try fhRew.write(contentsOf: Data((#"{"step_index":10,"created_at":"\#(tNewIso)","model":"gemini-4-neon-high","input_tokens":1000,"cache_read_tokens":9000,"output_tokens":1000}"# + "\n").utf8))
    try fhRew.close()

    var rwDb2: OpaquePointer?
    if sqlite3_open(dbURL.path, &rwDb2) == SQLITE_OK, let h = rwDb2 {
        let modelMeta = encodeTimestampField(fieldNum: 1, sec: tNewSec, nanos: 0)
            + encodeTimestampField(fieldNum: 6, sec: tNewSec + 15, nanos: 0)
            + encodeTimestampField(fieldNum: 7, sec: tNewSec + 20, nanos: 0)
        var upd: OpaquePointer?
        sqlite3_prepare_v2(h, "UPDATE steps SET step_type = 15, metadata = ? WHERE idx = 10;", -1, &upd, nil)
        modelMeta.withUnsafeBytes { raw in
            _ = sqlite3_bind_blob(upd, 1, raw.baseAddress, Int32(raw.count), nil)
            _ = sqlite3_step(upd)
        }
        sqlite3_finalize(upd)
        sqlite3_close(h)
    }

    _ = rewStore.refreshIncremental()
    let snapRew = rewStore.snapshot(range: .today, sourceFilter: "all", hostFilter: "all")
    expect(abs(snapRew.livePulse.liveSpeedTokPerSec - 50.0) < 0.5,
           "Rewound step_index=10 must re-read real 20s duration (50 tok/s), got \(snapRew.livePulse.liveSpeedTokPerSec)")
    expect(abs(snapRew.livePulse.liveDecodeTokPerSec - 200.0) < 1.0,
           "Live pulse computes pure post-TTFT decode speed (200 tok/s), got \(snapRew.livePulse.liveDecodeTokPerSec)")
    expect(snapRew.livePulse.activeBySource.first?.channelId == "agy" && snapRew.livePulse.activeBySource.first?.activeSessionsCount == 1,
           "Live pulse reports activeBySource with channelId=agy for tab breathing dots")

    // Fast ASCII ISO-8601 parser parity with Foundation ISO8601DateFormatter (Z, fractional, +/- offsets)
    let isoSamples = [
        "2026-12-25T12:34:56Z",
        "2026-12-25T12:34:56.789Z",
        "2026-12-25T20:34:56+08:00",
        "2026-12-25T07:34:56.125-05:00",
        "2024-02-29T23:59:59Z",
    ]
    let refIso1 = ISO8601DateFormatter(); refIso1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let refIso2 = ISO8601DateFormatter(); refIso2.formatOptions = [.withInternetDateTime]
    for s in isoSamples {
        let fast = TimestampParser.parseFastASCII(s)
        let ref = (refIso1.date(from: s) ?? refIso2.date(from: s))?.timeIntervalSince1970
        expect(fast != nil && ref != nil && abs(fast! - ref!) < 0.001, "Fast ASCII ISO parser matches ICU for \(s)")
    }

    // Persistent SQLite index round-trip: second TelemetryStore instance reloads turns without re-parsing old files
    let rewStore2 = TelemetryStore(
        paths: TelemetryPaths.defaultHome(tmpRewind),
        settingsStore: SettingsStore(fileURL: tmpRewind.appendingPathComponent("s.json")),
        bridgeStore: BridgeStore(paths: BridgePaths(rootURL: emptyDir)),
        verifyStore: VerifyStore(historyURL: tmpRewind.appendingPathComponent("vh.json"), profilesURL: tmpRewind.appendingPathComponent("vp.json"), secretStore: InMemoryVerifySecretStore())
    )
    let persistedSnap = rewStore2.snapshot(range: .today, sourceFilter: "all", hostFilter: "all")
    expect(persistedSnap.overall.reqs == 2 && abs(persistedSnap.livePulse.liveSpeedTokPerSec - 50.0) < 0.5,
           "Persisted SQLite index restores hot turns & timings immediately on cold start without re-parsing")
    let persistedDrill = rewStore2.sessionDrilldown(conversationId: cidRew)
    expect(persistedDrill?.turns.count == 2, "Persisted SQLite index serves sessionDrilldown immediately")

    // Corrupt index.sqlite auto-recovery
    let idxFile = tmpRewind.appendingPathComponent(".cache/agent-pulse/index-v1.sqlite")
    try Data("NOT A SQLITE FILE".utf8).write(to: idxFile, options: .atomic)
    let recoveredStore = TelemetryStore(
        paths: TelemetryPaths.defaultHome(tmpRewind),
        settingsStore: SettingsStore(fileURL: tmpRewind.appendingPathComponent("s.json")),
        bridgeStore: BridgeStore(paths: BridgePaths(rootURL: emptyDir)),
        verifyStore: VerifyStore(historyURL: tmpRewind.appendingPathComponent("vh.json"), profilesURL: tmpRewind.appendingPathComponent("vp.json"), secretStore: InMemoryVerifySecretStore())
    )
    _ = recoveredStore.refreshIncremental()
    expect(recoveredStore.snapshot(range: .today).overall.reqs == 2, "Corrupt SQLite index auto-rebuilds cleanly from source logs")

    // Silent menu bar launch setting default & persistence
    expect(AppSettings.default.launchSilentlyInMenuBar == true, "AppSettings.default.launchSilentlyInMenuBar defaults to true")
    let silentSettingsStore = SettingsStore(fileURL: tmpRewind.appendingPathComponent("silent_settings.json"))
    expect(silentSettingsStore.get().launchSilentlyInMenuBar == true, "Fresh SettingsStore defaults launchSilentlyInMenuBar to true")
    _ = silentSettingsStore.update { $0.launchSilentlyInMenuBar = false }
    let silentSettingsReload = SettingsStore(fileURL: tmpRewind.appendingPathComponent("silent_settings.json"))
    expect(silentSettingsReload.get().launchSilentlyInMenuBar == false, "SettingsStore persists launchSilentlyInMenuBar=false across reload")

    // Regression test: FSEvents bridge path change must NOT self-deadlock on non-recursive NSLock
    let bridgeTmp = tmpRewind.appendingPathComponent("bridge-deadlock-test")
    try FileManager.default.createDirectory(at: bridgeTmp, withIntermediateDirectories: true)
    let bridgeHealthFile = bridgeTmp.appendingPathComponent(".daemon_health.json")
    try Data("{\"pid\":123}".utf8).write(to: bridgeHealthFile)
    let bridgeDeadlockStore = TelemetryStore(
        paths: TelemetryPaths.defaultHome(tmpRewind),
        settingsStore: SettingsStore(fileURL: tmpRewind.appendingPathComponent("s2.json")),
        bridgeStore: BridgeStore(paths: BridgePaths(rootURL: bridgeTmp)),
        verifyStore: VerifyStore(historyURL: tmpRewind.appendingPathComponent("vh2.json"), profilesURL: tmpRewind.appendingPathComponent("vp2.json"), secretStore: InMemoryVerifySecretStore())
    )
    let fsRes = bridgeDeadlockStore.refreshForChangedPaths([bridgeHealthFile.path])
    expect(fsRes.bridgeChanged == true, "refreshForChangedPaths detects bridge file change without NSLock self-deadlock")
    expect(bridgeDeadlockStore.snapshot(range: .today).overall.reqs == 2, "snapshot() succeeds immediately after bridge FSEvents path update")
} catch {
    expect(false, "UpdateEngine test threw unexpected error: \(error)")
}

print("AgentPulseTests: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
