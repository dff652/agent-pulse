import AgentPulseCore
import Foundation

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

// 3. Test Codex cached_input_tokens subtraction + duplicate total_token_usage dedup
do {
    let lines = [
        #"{"type":"session_meta","payload":{"id":"codex-1","cwd":"/Users/test/ie-platform"}}"#,
        #"{"type":"turn_context","payload":{"model":"gpt-6.3-astra","cwd":"/Users/test/ie-platform"}}"#,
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

    let settingsStore = SettingsStore(fileURL: tmp.appendingPathComponent("settings.json"))
    let pricingCatalog = PricingCatalog(configURL: tmp.appendingPathComponent("pricing.json"))
    let store = TelemetryStore(paths: TelemetryPaths.defaultHome(tmp), pricing: pricingCatalog, settingsStore: settingsStore)
    let count = store.refreshIncremental()
    expect(count == 4, "Store should parse 4 turns across app + old + orca, got \(count)")

    let snap = store.snapshot(range: .today, now: now)
    expect(snap.overall.reqs == 4, "Overall reqs == 4")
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

print("AgentPulseTests: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
