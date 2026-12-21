import AgentPulseCore
import Foundation

func printUsage() {
    print("""
    \(AppInfo.name) v\(AppInfo.version) — Unified multi-agent AI coding telemetry CLI
    GitHub: \(AppInfo.repoURL) (\(AppInfo.license))

    Usage:
      agent-pulse [options]                     Show throughput summary
      agent-pulse live [--source all]           Watch live TPM / out tok/s / RPM (2s refresh)
      agent-pulse drilldown <conversation_id>   Show per-turn context & cache curve for one session
      agent-pulse bridge [--json]               Show Gemini Task Bridge daemon, slots, pairs & active tasks
      agent-pulse verify [options]              Run Dubias model fingerprint verification (API / local CLI)
      agent-pulse verify history [--json]       Show verification stats summary & history timeline
      agent-pulse verify env [--json]           Check lmfpd / Node / Bun & local agent CLI availability
      agent-pulse export-csv <path> [options]   Export session metrics to UTF-8 CSV
      agent-pulse open                          Launch AgentPulse.app desktop menu bar app

    Options:
      -r, --range <5h|today|7d|30d|all>         Time window (default: today)
      -d, --date <YYYY-MM-DD>                   Specific single local date
      --from <YYYY-MM-DD>                       Custom range start date (inclusive)
      --to <YYYY-MM-DD>                         Custom range end date (inclusive)
      -s, --source <all|agy|claude|codex|pi|gemini-cli|opencode|cline>  Agent/source filter (default: all)
      -H, --host <all|native|orca>              Launch host filter (default: all)
      --json                                    Output structured JSON
      -V, --version                             Print version & GitHub URL
      -h, --help                                Show help
    """)
}

let args = Array(CommandLine.arguments.dropFirst())
if args.contains("-h") || args.contains("--help") {
    printUsage()
    exit(0)
}
if args.contains("-V") || args.contains("--version") {
    print("\(AppInfo.name) v\(AppInfo.version) (\(AppInfo.repoURL))")
    exit(0)
}

if args.first == "open" {
    let appPath = "/Applications/AgentPulse.app"
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = FileManager.default.fileExists(atPath: appPath) ? [appPath] : ["-a", "AgentPulse"]
    try? p.run()
    p.waitUntilExit()
    exit(p.terminationStatus)
}

if args.first == "bridge" {
    let wantJSON = args.contains("--json")
    let bStore = BridgeStore()
    let bSnap = bStore.snapshot()
    if wantJSON {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? enc.encode(bSnap), let s = String(data: data, encoding: .utf8) {
            print(s)
        }
        exit(bSnap.installed ? 0 : 2)
    }
    if !bSnap.installed {
        print("Gemini Task Bridge: 未检测到安装目录 (\(bSnap.rootPath))")
        exit(0)
    }
    let h = bSnap.health
    let ver = h?.bridgeVersion ?? "-"
    let ageStr = h?.heartbeatAgeSec.map { "\($0)s 前" } ?? "无心跳"
    print("Gemini Task Bridge v\(ver)  [\(bSnap.statusSummary.uppercased())]  模式: \(bSnap.config.globalMode)")
    print("  守护进程: PID \(h?.pid.map(String.init) ?? "-") · 心跳 \(ageStr) · AX \(h?.axTrusted == true ? "OK" : "MISSING") · Gemini \(h?.geminiRunning == true ? (h?.geminiResponsive == true ? "正常" : "卡死") : "未运行")")
    print("  执行槽位: \(bSnap.activeSlots)/\(bSnap.maxParallelTasks) · 排队: \(bSnap.queuedCount) · 待确认: \(bSnap.needsAttentionCount) · 探测节流: \(Int(bSnap.config.inProgressCardProbeSeconds))s")
    if let uq = bSnap.usageQuota {
        let cur = uq.currentUsagePct.map { "\($0)%" } ?? "-"
        let wk = uq.weeklyUsagePct.map { "\($0)%" } ?? "-"
        let curR = uq.currentResetText.map { " (重置 \($0))" } ?? ""
        let wkR = uq.weeklyResetText.map { " (重置 \($0))" } ?? ""
        print("  Gemini额度: 当前 \(cur)\(curR) · 每周 \(wk)\(wkR) · AI点数 \(uq.aiCreditsRemaining.map(String.init) ?? "-")")
    }
    print("  会话配对: \(bSnap.pairs.count) 个 (\(bSnap.scopeQuotas.map { "\($0.scope) \($0.enabledCount)/\($0.limit)" }.joined(separator: ", ")))")
    let tp = bSnap.throughput
    print("  任务吞吐: 今日 \(tp.todayCompleted)/\(tp.todayTasks) · 近7天 \(tp.completed7d)/\(tp.tasks7d) · 均耗时 \(tp.avgDurationSec)s (P95 \(tp.p95DurationSec)s) · 表观估算 ≈ \(formatCompact(tp.estOutputTokensToday)) tok (累计 ≈ \(formatCompact(tp.estOutputTokensTotal)))")
    let dg = bSnap.diagnostics
    if dg.logAvailable {
        let topToolsStr = dg.topTools.prefix(4).map { "\($0.name)(\($0.count))" }.joined(separator: ", ")
        let rpcStr = dg.avgRpcLatencyMs.map { "\(Int($0))ms" } ?? "-"
        let fpStr = dg.avgFirstPacketSec.map { "\(Int(($0 * 1000).rounded()))ms" } ?? "-"
        print("  Gemini遥测: 流式 \(dg.streamCount) 轮 (均 \(dg.avgStreamSec)s · 首包 \(fpStr)) · RPC \(rpcStr) · 超额模式 \(dg.overQuotaModes) · 工具 \(dg.toolCallTotal) 次 [\(topToolsStr)]")
    }
    if !bSnap.activeTasks.isEmpty {
        print("\n进行中 / 排队任务:")
        for t in bSnap.activeTasks {
            print("  [\(t.status)] \(t.taskId)  pair=\(t.pairId)  (\(t.elapsedSec)s)  \(t.geminiTitle)")
        }
    }
    exit(0)
}

if args.first == "verify" {
    let vArgs = Array(args.dropFirst())
    let wantJSON = vArgs.contains("--json")
    let vStore = VerifyStore()
    let runner = ModelVerifyRunner(store: vStore)
    let vEnc = JSONEncoder()
    vEnc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]

    if vArgs.first == "env" {
        let env = runner.detectEnvironment()
        if wantJSON {
            if let data = try? vEnc.encode(env), let s = String(data: data, encoding: .utf8) { print(s) }
        } else {
            print("=== AgentPulse 模型验真运行环境 ===")
            print("  Dubias 引擎: \(env.runnerMode) (\(env.fpdBinary ?? (env.bunAvailable ? "bunx" : (env.npxAvailable ? "npx" : "未找到")))) | Node: \(env.nodeVersion ?? "-")")
            print("  本机 Agent : codex=\(env.codexPath != nil ? "OK" : "-") | pi=\(env.piPath != nil ? "OK" : "-") | claude=\(env.claudePath != nil ? "OK" : "-") | agy=\(env.agyPath != nil ? "OK" : "-")")
            if env.fpdBinary == nil {
                print("  推荐全局安装: \(env.installHint)")
            }
        }
        exit(env.ready ? 0 : 2)
    }

    if vArgs.first == "history" {
        var tFilter = "all"
        var vFilter = "all"
        var limit = 20
        var vi = 1
        while vi < vArgs.count {
            switch vArgs[vi] {
            case "--target", "-t":
                if vi + 1 < vArgs.count { vi += 1; tFilter = vArgs[vi] }
            case "--verdict":
                if vi + 1 < vArgs.count { vi += 1; vFilter = vArgs[vi] }
            case "--limit", "-n":
                if vi + 1 < vArgs.count { vi += 1; limit = max(1, Int(vArgs[vi]) ?? 20) }
            default: break
            }
            vi += 1
        }
        let overview = vStore.buildOverview(env: runner.detectEnvironment(), targetFilter: tFilter, verdictFilter: vFilter)
        if wantJSON {
            if let data = try? vEnc.encode(overview), let s = String(data: data, encoding: .utf8) { print(s) }
        } else {
            let st = overview.stats
            print("=== AgentPulse 模型验真统计面板 ===")
            print(String(
                format: "累计检测: %d 次 (%d 目标) | 一致率: %.1f%% | 一致 %d · 弱置信 %d · 疑似偏移 %d · 未入库 %d · 失败 %d",
                st.totalRuns, st.uniqueTargets, st.matchRatePct,
                st.matchedCount, st.uncertainCount, st.mismatchCount, st.outOfBankCount, st.errorCount
            ))
            if let lm = st.lastMismatchAt {
                print("最近偏移: \(lm) — \(st.lastMismatchDetail ?? "")")
            }
            print("\n[验真时间轴 (最近 \(min(limit, overview.timeline.count)) 条)]")
            for r in overview.timeline.prefix(limit) {
                let prob = r.topProbability.map { String(format: "%.0f%%", $0 * 100.0) } ?? "-"
                let pred = r.topPredictionName ?? r.topPrediction ?? "-"
                print("  [\(r.verdict.displayName)] \(r.timestampText) | \(r.targetLabel) | 标称 \(r.claimedModel) → \(pred) (\(prob)) | \(r.durationSec)s")
            }
        }
        exit(0)
    }

    // Run live verification
    var kind: VerifyTargetKind = .api
    var baseUrl: String? = ProcessInfo.processInfo.environment["BASE_URL"]
    var apiKey: String? = ProcessInfo.processInfo.environment["API_KEY"]
    var apiFormat = "responses"
    var claimedModel = ""
    var effort: String? = nil
    var enableTok = false
    var enableImg = false
    var count = 3
    var vi = 0
    while vi < vArgs.count {
        switch vArgs[vi] {
        case "--agent":
            if vi + 1 < vArgs.count {
                vi += 1
                kind = VerifyTargetKind(rawValue: vArgs[vi].lowercased()) ?? .api
            }
        case "-b", "--base-url", "--baseurl":
            if vi + 1 < vArgs.count { vi += 1; baseUrl = vArgs[vi]; kind = .api }
        case "-k", "--api-key", "--apikey":
            if vi + 1 < vArgs.count { vi += 1; apiKey = vArgs[vi] }
        case "-a", "--api":
            if vi + 1 < vArgs.count { vi += 1; apiFormat = vArgs[vi] }
        case "-m", "--model":
            if vi + 1 < vArgs.count { vi += 1; claimedModel = vArgs[vi] }
        case "-e", "--effort":
            if vi + 1 < vArgs.count { vi += 1; effort = vArgs[vi] }
        case "--tokenizer":
            enableTok = true
        case "--image":
            enableImg = true
        case "--count":
            if vi + 1 < vArgs.count { vi += 1; count = max(1, min(3, Int(vArgs[vi]) ?? 3)) }
        default: break
        }
        vi += 1
    }

    if claimedModel.isEmpty {
        fputs("""
        Usage:
          agent-pulse verify --agent <codex|pi|claude|agy> -m <model> [-e <effort>] [--count 3] [--json]
          agent-pulse verify -b <base_url> [-k <api_key>|$API_KEY] -m <model> [-a responses|chatcompletion|message|gemini] [--tokenizer] [--image] [--json]
          agent-pulse verify history [--target <id>] [--verdict <matched|mismatch|uncertain|out_of_bank|error>] [--limit 20] [--json]
          agent-pulse verify env [--json]
        \n
        """, stderr)
        exit(2)
    }

    let req = VerifyRequest(
        targetKind: kind,
        baseUrl: baseUrl,
        apiFormat: apiFormat,
        apiKey: apiKey,
        claimedModel: claimedModel,
        effort: effort,
        enableTokenizer: enableTok,
        enableImageMode: enableImg,
        sampleCount: count
    )
    let record = runner.run(request: req) { ev in
        if !wantJSON {
            fputs("[\(ev.stage)] \(ev.message)\n", stderr)
        }
    }
    if wantJSON {
        if let data = try? vEnc.encode(record), let s = String(data: data, encoding: .utf8) { print(s) }
    } else {
        print("\n=== 模型指纹验真结果 [\(record.verdict.displayName)] ===")
        print("目标    : \(record.targetLabel) | 标称模型: \(record.claimedModel) (归一: \(record.normalizedClaimedModel))")
        print("结论    : \(record.verdictReason)")
        if !record.candidates.isEmpty {
            print("Top 候选:")
            for (idx, c) in record.candidates.enumerated() {
                let p = c.probability.map { String(format: "%.1f%%", $0 * 100.0) } ?? "-"
                print(String(format: "  #%d %-24@ %-10@ 置信 %@  score=%.3f", idx + 1, c.displayName, c.familyName, p, c.score))
            }
        }
        if let tok = record.tokenizer {
            print("分词探针: [\(tok.status)] \(tok.topTokenizer ?? "-") \(tok.summary ?? "")")
        }
        print("耗时    : \(record.durationSec)s | 已保存至验真历史 (\(record.id.prefix(8)))")
    }
    exit(record.verdict == .error ? 1 : 0)
}

var range: TimeRange = .today
var dateStr: String? = nil
var fromStr: String? = nil
var toStr: String? = nil
var sourceFilter = "all"
var hostFilter = "all"
var asJSON = false
var subcommand: String? = nil
var subArg: String? = nil

var i = 0
while i < args.count {
    let a = args[i]
    switch a {
    case "live", "drilldown", "export-csv":
        subcommand = a
        if (a == "drilldown" || a == "export-csv"), i + 1 < args.count, !args[i + 1].hasPrefix("-") {
            i += 1
            subArg = args[i]
        }
    case "-r", "--range":
        if i + 1 < args.count {
            i += 1
            range = TimeRange(rawValue: args[i]) ?? .today
        }
    case "-d", "--date":
        if i + 1 < args.count {
            i += 1
            dateStr = args[i]
        }
    case "--from":
        if i + 1 < args.count {
            i += 1
            fromStr = args[i]
        }
    case "--to":
        if i + 1 < args.count {
            i += 1
            toStr = args[i]
        }
    case "-s", "--source":
        if i + 1 < args.count {
            i += 1
            sourceFilter = args[i]
        }
    case "-H", "--host":
        if i + 1 < args.count {
            i += 1
            hostFilter = args[i]
        }
    case "--json":
        asJSON = true
    default:
        break
    }
    i += 1
}

let store = TelemetryStore()
let cliMinMtime: TimeInterval? = {
    if subcommand == "drilldown" { return nil }
    if subcommand == "live" { return Date().timeIntervalSince1970 - 960 }
    let sevenDayFloor = Date().timeIntervalSince1970 - 7.0 * 86400.0 - 3600.0
    let df = DateFormatter()
    df.dateFormat = "yyyy-MM-dd"
    if let fs = fromStr, let d = df.date(from: fs) { return min(sevenDayFloor, d.timeIntervalSince1970 - 3600) }
    if let ds = dateStr, let d = df.date(from: ds) { return min(sevenDayFloor, d.timeIntervalSince1970 - 3600) }
    let cal = Calendar.current
    let today = cal.startOfDay(for: Date())
    switch range {
    case .fiveHours, .today, .sevenDays: return sevenDayFloor
    case .thirtyDays: return cal.date(byAdding: .day, value: -31, to: today)!.timeIntervalSince1970
    case .all: return nil
    }
}()
_ = store.refreshIncremental(minMtime: cliMinMtime)

let enc = JSONEncoder()
enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]

if subcommand == "live" {
    print("Watching live multi-agent throughput (Ctrl+C to stop)...")
    while true {
        _ = store.refreshIncremental(minMtime: Date().timeIntervalSince1970 - 960)
        let lp = store.livePulse(sourceFilter: sourceFilter, hostFilter: hostFilter)
        let spdStr = lp.liveSpeedTokPerSec > 0 ? "\(formatRatePerSec(lp.liveSpeedTokPerSec)) tok/s (\(lp.liveSpeedWindow))" : "-"
        let ttftStr = lp.liveTtftSec > 0 ? String(format: "TTFT %.1fs", lp.liveTtftSec) : "TTFT -"
        print(
            "[\(lp.updatedAt)] 生成速率: \(spdStr) | \(ttftStr) | " +
            "负载: \(formatCompact(lp.totalTpm1m)) TPM (有效 \(formatCompact(lp.effectiveTpm1m)) TPM · \(lp.rpm1m) RPM) | Active: \(lp.activeSessionsCount)"
        )
        for s in lp.activeSessions.prefix(3) {
            print("   • [\(s.source)] \(s.displayLabel) | ctx=\(formatCompact(s.activeContextTokens))/\(formatCompact(s.contextWindow)) | hit=\(String(format: "%.1f%%", s.cacheHitPct)) | \(s.lastActiveSecondsAgo)s ago")
        }
        fflush(stdout)
        Thread.sleep(forTimeInterval: 2.0)
    }
}

if subcommand == "drilldown" {
    guard let cid = subArg else {
        fputs("Error: drilldown requires <conversation_id>\n", stderr)
        exit(2)
    }
    guard let detail = store.sessionDrilldown(conversationId: cid) else {
        fputs("Session not found: \(cid)\n", stderr)
        exit(1)
    }
    if asJSON {
        if let data = try? enc.encode(detail), let s = String(data: data, encoding: .utf8) { print(s) }
    } else {
        print("=== Session: \(detail.title) (\(detail.source) / \(detail.project)) ===")
        let reasHeader = detail.overall.reasoning > 0
            ? String(format: " | Reasoning: %@ (%.0f%%)", formatCompact(detail.overall.reasoning), detail.overall.reasoningPct)
            : ""
        print("Model: \(detail.model) | Turns: \(detail.turns.count) | Total: \(formatCompact(detail.overall.total))\(reasHeader) | Hit: \(String(format: "%.1f%%", detail.overall.cacheHitPct)) | Est Cost: $\(String(format: "%.2f", detail.overall.estCostUsd))")
        for t in detail.turns.suffix(20) {
            let cliff = t.cacheCliff ? " [CACHE CLIFF!]" : ""
            let thinkPart = t.reasoning > 0 ? " think=\(formatCompact(t.reasoning))" : ""
            print(String(format: "  #%02d step=%-4d %@ | ctx=%-7@ in=%-7@ out=%-6@%@ hit=%5.1f%%%@",
                         t.turnNumber, t.stepIndex, String(t.timestamp.suffix(8)),
                         formatCompact(t.contextTokens), formatCompact(t.input), formatCompact(t.output),
                         thinkPart, t.cacheHitPct, cliff))
        }
    }
    exit(0)
}

if subcommand == "export-csv" {
    guard let outPath = subArg else {
        fputs("Error: export-csv requires <path>\n", stderr)
        exit(2)
    }
    let csv = store.exportSessionsCSV(range: range, dateString: dateStr, startDate: fromStr, endDate: toStr, sourceFilter: sourceFilter, hostFilter: hostFilter)
    do {
        try csv.write(toFile: outPath, atomically: true, encoding: .utf8)
        print("Exported CSV to \(outPath)")
        exit(0)
    } catch {
        fputs("Failed to write CSV: \(error)\n", stderr)
        exit(1)
    }
}

let snap = store.snapshot(range: range, dateString: dateStr, startDate: fromStr, endDate: toStr, sourceFilter: sourceFilter, hostFilter: hostFilter)
if asJSON {
    if let data = try? enc.encode(snap), let s = String(data: data, encoding: .utf8) {
        print(s)
    }
    exit(0)
}

let ov = snap.overall
let lp = snap.livePulse
print("=== \(AppInfo.name) v\(AppInfo.version) 全渠道吞吐报告 | \(snap.window) (Agent: \(snap.sourceFilter) · 入口: \(snap.hostFilter)) ===")
print(String(
    format: "总吞吐: %@  |  请求: %d reqs  |  缓存命中: %.1f%%  |  等效 API: $%.2f (省 $%.2f)",
    formatCompact(ov.total), ov.reqs, ov.cacheHitPct, ov.estCostUsd, ov.estCacheSavedUsd
))
let reasDetail = ov.reasoning > 0
    ? String(format: "（其中思考 %@ · %.0f%%）", formatCompact(ov.reasoning), ov.reasoningPct)
    : ""
print("明细  : 新输入 \(formatCompact(ov.input)) + 缓存读 \(formatCompact(ov.cacheRead)) + 缓存写 \(formatCompact(ov.cacheWrite)) + 输出 \(formatCompact(ov.output))\(reasDetail)")
let avgSpeedStr = ov.avgOutputTokPerSec > 0 ? "\(formatRatePerSec(ov.avgOutputTokPerSec)) tok/s" : "-"
let avgTtftStr = ov.avgTtftSec > 0 ? String(format: "%.1fs", ov.avgTtftSec) : "-"
let liveSpeedStr = lp.liveSpeedTokPerSec > 0 ? "\(formatRatePerSec(lp.liveSpeedTokPerSec)) tok/s (\(lp.liveSpeedWindow))" : avgSpeedStr
print("速率  : 生成均速 \(avgSpeedStr) | 首字延迟 TTFT \(avgTtftStr)（已测 \(ov.timedReqs) reqs）| 实时 \(liveSpeedStr)")
print("负载  : \(formatCompact(lp.totalTpm1m)) TPM（有效 \(formatCompact(lp.effectiveTpm1m)) TPM · \(lp.rpm1m) RPM）| 活跃会话 \(lp.activeSessionsCount) | 活跃预警 \(snap.alerts.count)（历史 \(snap.historicalAlerts.count)）| 扫描 \(snap.scanMs)ms")
let bw5 = snap.billingWindows.window5h
let bw7 = snap.billingWindows.window7d
let r5 = bw5.stats.reqs > 0 ? " (\(formatCountdown(bw5.resetsInSec)) 后回落)" : " (空窗)"
let r7 = bw7.stats.reqs > 0 ? " (\(formatCountdown(bw7.resetsInSec)) 后回落)" : " (空窗)"
print(String(
    format: "滚动窗: 5h %@ / %d reqs / $%.2f%@ | 7d %@ / %d reqs / $%.2f%@",
    formatCompact(bw5.stats.total), bw5.stats.reqs, bw5.stats.estCostUsd, r5,
    formatCompact(bw7.stats.total), bw7.stats.reqs, bw7.stats.estCostUsd, r7
))

if snap.byHost.count > 1 {
    print("\n[按宿主入口分布]")
    for item in snap.byHost {
        let s = item.stats
        let label = item.name == "orca" ? "Orca" : (item.name == "native" ? "原生端" : item.name)
        let sp = s.avgOutputTokPerSec > 0 ? String(format: "%4.0f t/s", s.avgOutputTokPerSec) : "     -"
        let tt = s.avgTtftSec > 0 ? String(format: "%4.1fs", s.avgTtftSec) : "    -"
        print(String(format: "  %-12@ %6d reqs | %3d 会话 | 总 %-8@ | %@ | TTFT %@ | 命中 %5.1f%% | $%.2f",
                     label, s.reqs, s.sessions, formatCompact(s.total), sp, tt, s.cacheHitPct, s.estCostUsd))
    }
}
if !snap.bySource.isEmpty {
    print("\n[按 Agent / 渠道分布]")
    for item in snap.bySource {
        let s = item.stats
        let sp = s.avgOutputTokPerSec > 0 ? String(format: "%4.0f t/s", s.avgOutputTokPerSec) : "     -"
        let tt = s.avgTtftSec > 0 ? String(format: "%4.1fs", s.avgTtftSec) : "    -"
        print(String(format: "  %-12@ %6d reqs | %3d 会话 | 总 %-8@ | %@ | TTFT %@ | 命中 %5.1f%% | $%.2f",
                     item.name, s.reqs, s.sessions, formatCompact(s.total), sp, tt, s.cacheHitPct, s.estCostUsd))
    }
}
if !snap.byModel.isEmpty {
    print("\n[按模型消耗 Top 8]")
    for item in snap.byModel.prefix(8) {
        let s = item.stats
        let sp = s.avgOutputTokPerSec > 0 ? String(format: "%4.0f t/s", s.avgOutputTokPerSec) : "     -"
        let tt = s.avgTtftSec > 0 ? String(format: "%4.1fs", s.avgTtftSec) : "    -"
        print(String(format: "  %-26@ %6d reqs | 总 %-8@ | %@ | TTFT %@ | 命中 %5.1f%% | $%.2f",
                     String(item.name.prefix(26)), s.reqs, formatCompact(s.total), sp, tt, s.cacheHitPct, s.estCostUsd))
    }
}
if !snap.byProject.isEmpty {
    print("\n[按工程消耗 Top 8]")
    for item in snap.byProject.prefix(8) {
        let s = item.stats
        print(String(format: "  %-28@ %6d reqs | %3d 会话 | 总 %-8@ | 输出 %-7@ | $%.2f",
                     String(item.name.prefix(28)), s.reqs, s.sessions, formatCompact(s.total), formatCompact(s.output), s.estCostUsd))
    }
}
if !snap.alerts.isEmpty {
    print("\n[活跃预警 (\(snap.alerts.count))]")
    for a in snap.alerts.prefix(5) {
        print("  [\(a.severity.uppercased())] [\(a.source)] \(a.displayLabel) — \(a.message)")
    }
}
