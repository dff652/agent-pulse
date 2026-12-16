import AgyPulseCore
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
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("agy-pulse-test-\(UUID().uuidString)")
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

// 4. Test end-to-end TelemetryStore: multi-agent aggregation, alerts (watermark + cache cliff), drilldown, CSV
do {
    let tmp = makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmp) }

    let agyBrain = tmp.appendingPathComponent(".gemini/antigravity/brain/sess-alert/.system_generated/logs")
    let orcaBrain = tmp.appendingPathComponent("Library/Application Support/orca/agy-sessions/hash1/brain/sess-orca/.system_generated/logs")
    try FileManager.default.createDirectory(at: agyBrain, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: orcaBrain, withIntermediateDirectories: true)

    let now = Date()
    let iso = ISO8601DateFormatter()
    let t1 = iso.string(from: now.addingTimeInterval(-40))
    let t2 = iso.string(from: now.addingTimeInterval(-10))

    // sess-alert: turn 1 has 90% cache hit, turn 2 hits 280K context AND drops cache hit to 10% (cache cliff + critical watermark!)
    let agyLog = [
        #"{"step_index":1,"created_at":"\#(t1)","model":"gemini-4-neon-xhigh","input_tokens":10000,"cache_read_tokens":90000,"output_tokens":1000,"tool_calls":[{"name":"read_file"}]}"#,
        #"{"step_index":2,"created_at":"\#(t2)","model":"gemini-4-neon-xhigh","input_tokens":252000,"cache_read_tokens":28000,"output_tokens":1200,"tool_calls":[{"name":"edit_file"}]}"#,
    ].joined(separator: "\n") + "\n"
    try agyLog.write(to: agyBrain.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

    let orcaLog = #"{"step_index":1,"created_at":"\#(t2)","model":"gemini-4-neon-high","input_tokens":5000,"cache_read_tokens":45000,"output_tokens":800}"# + "\n"
    try orcaLog.write(to: orcaBrain.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

    let store = TelemetryStore(paths: TelemetryPaths.defaultHome(tmp))
    let count = store.refreshIncremental()
    expect(count == 3, "Store should parse 3 turns across app + orca, got \(count)")

    let snap = store.snapshot(range: .today, now: now)
    expect(snap.overall.reqs == 3, "Overall reqs == 3")
    expect(snap.bySource.count == 2, "2 sources (agy-app + agy-orca)")
    expect(snap.livePulse.reqs1m == 3, "Live pulse 1m reqs == 3")
    expect(snap.livePulse.activeSessionsCount == 2, "2 active sessions in last 2m")
    expect(snap.overall.estCostUsd > 0 && snap.overall.estCacheSavedUsd > 0, "Cost & cache savings positive")

    let hasWatermark = snap.alerts.contains { $0.kind == "context_watermark" && $0.severity == "critical" }
    let hasCliff = snap.alerts.contains { $0.kind == "cache_cliff" }
    expect(hasWatermark, "Should trigger critical context_watermark alert at 280K")
    expect(hasCliff, "Should trigger cache_cliff alert (90% -> 10%)")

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
    expect(rangeSnap.appVersion == AppInfo.version && rangeSnap.repoUrl == AppInfo.repoURL, "AppInfo version & repoUrl included in payload")
    let singleSnap = store.snapshot(range: .today, startDate: todayStr, endDate: todayStr, sourceFilter: "all", now: now)
    expect(singleSnap.isSingleDay && singleSnap.overall.reqs == 3, "Single-day custom range sets isSingleDay=true")
}

print("AgyPulseTests: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
