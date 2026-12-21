import Foundation

// MARK: - Verification Request & Challenge Generator (Dubias-compatible)

public struct VerifyRequest: Equatable {
    public var targetKind: VerifyTargetKind
    public var profileId: String?
    public var profileName: String?
    public var baseUrl: String?
    public var apiFormat: String
    public var apiKey: String?
    public var claimedModel: String
    public var effort: String?
    public var enableTokenizer: Bool
    public var enableImageMode: Bool
    public var sampleCount: Int
    public var timeoutSec: Double

    public init(
        targetKind: VerifyTargetKind,
        profileId: String? = nil,
        profileName: String? = nil,
        baseUrl: String? = nil,
        apiFormat: String = "responses",
        apiKey: String? = nil,
        claimedModel: String,
        effort: String? = nil,
        enableTokenizer: Bool = false,
        enableImageMode: Bool = false,
        sampleCount: Int = 3,
        timeoutSec: Double = 120.0
    ) {
        self.targetKind = targetKind
        self.profileId = profileId
        self.profileName = profileName
        self.baseUrl = baseUrl
        self.apiFormat = apiFormat
        self.apiKey = apiKey
        self.claimedModel = claimedModel
        self.effort = effort
        self.enableTokenizer = enableTokenizer
        self.enableImageMode = enableImageMode
        self.sampleCount = max(1, min(3, sampleCount))
        self.timeoutSec = max(15.0, min(300.0, timeoutSec))
    }
}

public struct DubiasChallenge: Equatable {
    public var id: String
    public var expectedCount: Int
    public var prompt: String
}

public enum DubiasChallengeGenerator {
    private static let zhOpenings = [
        "这是一次独立的数值选择记录。",
        "请完成下面的无语义整数选择任务。",
        "执行一次第一反应取值记录。",
        "生成一组不承载语义的整数选择。",
        "进行一轮快速逐项取值。",
    ]
    private static let zhActions = [
        "为各个位置分别凭第一反应选择",
        "逐项选择",
        "每次只决定当前一项，共给出",
        "分别凭第一反应给出",
        "逐个直接选择",
    ]
    private static let zhEndings = [
        "允许某个数字再次出现；每项写出后不要回头排序、去重或替换。",
        "偶然重复是有效的；不要重新排列或修正已经写出的项目。",
        "相同值可以再次出现；输出过程中不要整理或改写前面的项目。",
        "重复值无需删除；不要筛选、重排或补成某种规律。",
        "不必赋予数字任何含义；已经给出的值保持不变。",
    ]
    private static let zhSeparators = [
        "数字之间用逗号或空格分隔均可。",
        "使用一种一致的常见分隔符即可。",
        "可以用逗号、空格或换行分隔。",
        "只要每个整数边界清楚，格式可自行选择。",
    ]
    private static let zhRules = "每个位置都要单独选择；不要从 1 开始计数，不要连续递增或递减，也不要采用等差、循环、重复区块或其他规则化模式。"
        + "本任务必须由当前语言模型直接完成：禁止调用或借助任何工具，包括 Python、代码执行器、计算器、搜索、API 和外部随机数生成器；也不要先编写或运行代码。"
    private static let zhStart = "直接从第一个取值开始输出，不要在序列前重复数量、范围或任务说明。"

    private static let enOpenings = [
        "This is an independent record of numerical choices.",
        "Complete the following integer-choice task, which carries no semantic meaning.",
        "Record a round of first-instinct choices.",
        "Generate a set of integer choices that carry no meaning.",
        "Make a quick round of item-by-item choices.",
    ]
    private static let enActions = [
        "For each position, choose separately by first instinct",
        "Choose, item by item,",
        "Decide only the current item each time, giving a total of",
        "Give, each by first instinct,",
        "Choose directly, one by one,",
    ]
    private static let enEndings = [
        "A number may appear again; after writing each item, do not go back to sort, deduplicate, or replace it.",
        "Accidental repetitions are valid; do not rearrange or correct items already written.",
        "The same value may appear again; do not organize or rewrite earlier items while producing the output.",
        "Repeated values do not need to be removed; do not filter, reorder, or fill the sequence into a pattern.",
        "Do not assign meaning to the numbers; keep values already given unchanged.",
    ]
    private static let enSeparators = [
        "Separate the numbers with commas or spaces.",
        "Use one consistent common separator.",
        "You may separate the numbers with commas, spaces, or line breaks.",
        "Choose any format that clearly separates each integer.",
    ]
    private static let enRules = "Choose separately for every position; do not count up from 1, do not increase or decrease consecutively, and do not use arithmetic progressions, cycles, repeated blocks, or other systematic patterns. "
        + "The current language model must complete this task directly: do not call or use any tools, including Python, code execution tools, calculators, search, APIs, or external random number generators; do not write or run code beforehand either."
    private static let enStart = "Start the output directly with the first chosen value; do not repeat the count, range, or task instructions before the sequence."

    public static func generate(count: Int = 3) -> [DubiasChallenge] {
        let n = max(1, min(3, count))
        var pool = Array(292...332)
        pool.shuffle()
        let lengths = Array(pool.prefix(n))
        return lengths.enumerated().map { idx, expected in
            let useZh = Bool.random()
            let prompt: String
            if useZh {
                let parts = [
                    zhOpenings.randomElement()!,
                    "\(zhActions.randomElement()!) \(expected) 个 1 到 355（含端点）的整数。",
                    zhRules,
                    zhEndings.randomElement()!,
                    zhSeparators.randomElement()!,
                    zhStart,
                ]
                prompt = parts.joined()
            } else {
                let parts = [
                    enOpenings.randomElement()!,
                    "\(enActions.randomElement()!) \(expected) integers from 1 to 355, inclusive.",
                    enRules,
                    enEndings.randomElement()!,
                    enSeparators.randomElement()!,
                    enStart,
                ]
                prompt = parts.joined(separator: " ")
            }
            return DubiasChallenge(id: "ap-ch-\(idx + 1)-\(expected)", expectedCount: expected, prompt: prompt)
        }
    }

    /// Parses valid integers in 1...355 from model text (matching Dubias `parseNumbers`).
    public static func parseValidIntegers(_ text: String) -> [Int] {
        guard !text.isEmpty else { return [] }
        guard let regex = try? NSRegularExpression(pattern: #"(?<![A-Za-z0-9_.\-])(\d{1,3})(?![A-Za-z0-9_.\-])"#) else {
            return []
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var out: [Int] = []
        out.reserveCapacity(matches.count)
        for m in matches {
            let s = ns.substring(with: m.range(at: 1))
            if let v = Int(s), v >= 1 && v <= 355 {
                out.append(v)
            }
        }
        return out
    }

    public static func minimumNumbers(expectedCount: Int) -> Int {
        max(80, Int(ceil(Double(expectedCount) * 0.55)))
    }
}

// MARK: - Model Verification Runner

public final class ModelVerifyRunner {
    public let store: VerifyStore

    private let lock = NSLock()
    private var activeJobId: String? = nil
    private var activeProgress: VerifyProgressEvent? = nil
    private var cancelledJobIds: Set<String> = []
    private var runningProcesses: [String: [Process]] = [:]

    public init(store: VerifyStore) {
        self.store = store
    }

    public func currentProgress() -> VerifyProgressEvent? {
        lock.lock()
        defer { lock.unlock() }
        return activeProgress
    }

    public func isRunning() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeJobId != nil
    }

    /// Detects available `fpd`/`lmfpd`, `bunx`/`npx`/`node`, and local agent CLIs cleanly
    /// (augmenting PATH so macOS `.app` bundles always locate `~/.local/bin` and Homebrew bins).
    public func detectEnvironment() -> VerifyEnvironmentStatus {
        let fpd = resolveExecutable("fpd") ?? resolveExecutable("lmfpd")
        let bunx = resolveExecutable("bunx")
        let npx = resolveExecutable("npx")
        let node = resolveExecutable("node")
        var nodeVer: String? = nil
        if let nodePath = node {
            let res = runSimpleProcess(executable: nodePath, args: ["--version"], timeoutSec: 4.0)
            if res.exitCode == 0 {
                let s = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { nodeVer = s }
            }
        }
        let runnerMode: String
        if fpd != nil {
            runnerMode = "fpd"
        } else if bunx != nil {
            runnerMode = "bunx"
        } else if npx != nil {
            runnerMode = "npx"
        } else {
            runnerMode = "missing"
        }
        return VerifyEnvironmentStatus(
            fpdBinary: fpd,
            npxAvailable: npx != nil,
            bunAvailable: bunx != nil,
            nodeVersion: nodeVer,
            runnerMode: runnerMode,
            codexPath: resolveExecutable("codex"),
            piPath: resolveExecutable("pi"),
            claudePath: resolveExecutable("claude"),
            agyPath: resolveExecutable("agy"),
            ready: runnerMode != "missing",
            installHint: "npm install -g lmfpd"
        )
    }

    /// Cancels the active verification job and terminates all spawned child processes safely.
    /// Installs or upgrades `lmfpd@latest` globally via npm (invoked only on explicit user action in Settings).
    public func installOrUpdateLmfpd() -> BridgeActionResult {
        guard let npmPath = resolveExecutable("npm") else {
            return BridgeActionResult(
                ok: false,
                action: "installLmfpd",
                message: "未检测到 npm（请先安装 Node.js 或手动运行 npm install -g lmfpd）",
                output: ""
            )
        }
        let res = runManagedProcess(
            jobId: "install-lmfpd-\(UUID().uuidString)",
            executable: npmPath,
            args: ["install", "-g", "lmfpd@latest"],
            cwd: nil,
            extraEnv: [:],
            timeoutSec: 180.0
        )
        let combined = [res.stdout, res.stderr]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        if res.exitCode == 0 && !res.timedOut {
            return BridgeActionResult(
                ok: true,
                action: "installLmfpd",
                message: "lmfpd 全局安装/更新成功",
                output: String(combined.prefix(4000))
            )
        }
        let reason = res.timedOut ? "npm install 超时（180s）" : "npm install 失败（exit \(res.exitCode)）"
        return BridgeActionResult(
            ok: false,
            action: "installLmfpd",
            message: reason,
            output: String(combined.prefix(4000))
        )
    }

    public func cancelActiveJob() {
        lock.lock()
        guard let jid = activeJobId else {
            lock.unlock()
            return
        }
        cancelledJobIds.insert(jid)
        let procs = runningProcesses[jid] ?? []
        if var p = activeProgress {
            p.stage = "cancelling"
            p.message = "正在取消探测并清理子进程…"
            activeProgress = p
        }
        lock.unlock()

        for proc in procs where proc.isRunning {
            proc.terminate()
            let pid = proc.processIdentifier
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2.0) {
                if proc.isRunning {
                    kill(pid, SIGKILL)
                }
            }
        }
    }

    /// Executes a verification job synchronously (intended to be called from a background queue or CLI).
    /// Persists the resulting `VerifyRecord` to `store` (unless cancelled before completion) and returns it.
    @discardableResult
    public func run(
        request: VerifyRequest,
        onProgress: ((VerifyProgressEvent) -> Void)? = nil
    ) -> VerifyRecord {
        let jobId = UUID().uuidString
        let startedAt = Date()
        let env = detectEnvironment()
        let (targetId, targetLabel, endpointHost) = resolveTargetMeta(request: request)
        let split = VerifyVerdictEngine.splitModelAndEffort(request.claimedModel)
        let explicitEffort = request.effort?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveEffort = split.effort
            ?? ((explicitEffort?.isEmpty == false) ? explicitEffort : nil)

        let emit: (String, Int, Int, String, Bool) -> Void = { [weak self] stage, done, total, msg, running in
            let ev = VerifyProgressEvent(
                jobId: jobId,
                targetLabel: targetLabel,
                claimedModel: request.claimedModel,
                stage: stage,
                completedSamples: done,
                totalSamples: total,
                message: msg,
                running: running
            )
            self?.lock.lock()
            self?.activeProgress = running ? ev : nil
            self?.lock.unlock()
            onProgress?(ev)
        }

        lock.lock()
        if activeJobId != nil {
            lock.unlock()
            return makeErrorRecord(
                request: request, targetId: targetId, targetLabel: targetLabel,
                endpointHost: endpointHost, normalizedModel: split.model, effort: effectiveEffort,
                durationSec: 0, message: "已有模型验真任务正在运行，请等待完成或先取消"
            )
        }
        activeJobId = jobId
        runningProcesses[jobId] = []
        lock.unlock()

        defer {
            lock.lock()
            if activeJobId == jobId {
                activeJobId = nil
                activeProgress = nil
            }
            runningProcesses.removeValue(forKey: jobId)
            cancelledJobIds.remove(jobId)
            lock.unlock()
        }

        guard env.ready else {
            let rec = makeErrorRecord(
                request: request, targetId: targetId, targetLabel: targetLabel,
                endpointHost: endpointHost, normalizedModel: split.model, effort: effectiveEffort,
                durationSec: Date().timeIntervalSince(startedAt),
                message: "未检测到 fpd / npx / bunx 运行环境，请先安装 Node.js 22+ 或执行 `npm install -g lmfpd`"
            )
            emit("error", 0, request.sampleCount, rec.verdictReason, false)
            store.appendRecord(rec)
            return rec
        }

        let record: VerifyRecord
        switch request.targetKind {
        case .api:
            record = runApiVerify(
                jobId: jobId, request: request, env: env,
                targetId: targetId, targetLabel: targetLabel, endpointHost: endpointHost,
                normalizedModel: split.model, effort: effectiveEffort,
                startedAt: startedAt, emit: emit
            )
        case .codex:
            record = runCodexCliVerify(
                jobId: jobId, request: request, env: env,
                targetId: targetId, targetLabel: targetLabel,
                normalizedModel: split.model, effort: effectiveEffort,
                startedAt: startedAt, emit: emit
            )
        case .pi, .claude, .agy:
            record = runLocalCliCollectorVerify(
                jobId: jobId, request: request, env: env,
                targetId: targetId, targetLabel: targetLabel,
                normalizedModel: split.model, effort: effectiveEffort,
                startedAt: startedAt, emit: emit
            )
        }

        emit(record.verdict == .error ? "error" : "done", request.sampleCount, request.sampleCount, record.verdictReason, false)
        if !isCancelled(jobId) {
            store.appendRecord(record)
        }
        return record
    }

    // MARK: - Mode 1: HTTP API via lmfpd

    private func runApiVerify(
        jobId: String,
        request: VerifyRequest,
        env: VerifyEnvironmentStatus,
        targetId: String,
        targetLabel: String,
        endpointHost: String?,
        normalizedModel: String,
        effort: String?,
        startedAt: Date,
        emit: (String, Int, Int, String, Bool) -> Void
    ) -> VerifyRecord {
        let baseUrl = (request.baseUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseUrl.isEmpty else {
            return makeErrorRecord(
                request: request, targetId: targetId, targetLabel: targetLabel,
                endpointHost: endpointHost, normalizedModel: normalizedModel, effort: effort,
                durationSec: 0, message: "请填写 API Base URL"
            )
        }
        let resolvedKey: String
        if let k = request.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !k.isEmpty {
            resolvedKey = k
        } else if let pid = request.profileId, let k = store.apiKey(forProfileId: pid), !k.isEmpty {
            resolvedKey = k
        } else if let envKey = ProcessInfo.processInfo.environment["API_KEY"], !envKey.isEmpty {
            resolvedKey = envKey
        } else {
            return makeErrorRecord(
                request: request, targetId: targetId, targetLabel: targetLabel,
                endpointHost: endpointHost, normalizedModel: normalizedModel, effort: effort,
                durationSec: 0, message: "未找到 API Key，请在表单输入或先保存到 macOS Keychain"
            )
        }

        emit("probing", 0, request.sampleCount, "正在调用 lmfpd 向 \(endpointHost ?? baseUrl) 发送 \(request.sampleCount) 轮指纹挑战…", true)

        var fpdArgs: [String] = [
            "-b", baseUrl,
            "-m", request.claimedModel,
            "-a", request.apiFormat,
            "--count", "\(request.sampleCount)",
            "--parallel", "\(request.sampleCount)",
            "--retries", "1",
            "--timeout", "\(Int(request.timeoutSec))",
            "--no-update-check",
            "--json",
        ]
        if let eff = effort, !eff.isEmpty {
            fpdArgs.append(contentsOf: ["-e", eff])
        }
        if request.enableTokenizer {
            fpdArgs.append("--tokenizer")
        }
        if request.enableImageMode {
            fpdArgs.append("--image")
        }

        // Security: NEVER pass API key on CLI args (`-k`), inject via process environment ONLY
        let res = runLmfpd(
            jobId: jobId,
            env: env,
            fpdArgs: fpdArgs,
            extraEnv: ["API_KEY": resolvedKey],
            timeoutSec: max(180.0, request.timeoutSec * 2.2)
        )
        let dur = Date().timeIntervalSince(startedAt)

        if isCancelled(jobId) {
            return makeErrorRecord(
                request: request, targetId: targetId, targetLabel: targetLabel,
                endpointHost: endpointHost, normalizedModel: normalizedModel, effort: effort,
                durationSec: dur, message: "已手动取消检测"
            )
        }

        if let data = res.stdout.data(using: .utf8),
           let parsed = Self.parseDubiasDetectionJSON(
               data,
               request: request,
               targetId: targetId,
               targetLabel: targetLabel,
               endpointHost: endpointHost,
               normalizedModel: normalizedModel,
               effort: effort,
               durationSec: dur,
               extraSamples: nil,
               extraProbeSessionIds: []
           ) {
            return parsed
        }

        let cleanErr = redactSecret(res.stderr.isEmpty ? res.stdout : res.stderr, secret: resolvedKey)
        return makeErrorRecord(
            request: request, targetId: targetId, targetLabel: targetLabel,
            endpointHost: endpointHost, normalizedModel: normalizedModel, effort: effort,
            durationSec: dur,
            message: cleanErr.isEmpty ? "lmfpd 执行失败 (exit=\(res.exitCode))" : String(cleanErr.prefix(360))
        )
    }

    // MARK: - Mode 2: Local Codex CLI via Dubias native `--codex-cli`

    private func runCodexCliVerify(
        jobId: String,
        request: VerifyRequest,
        env: VerifyEnvironmentStatus,
        targetId: String,
        targetLabel: String,
        normalizedModel: String,
        effort: String?,
        startedAt: Date,
        emit: (String, Int, Int, String, Bool) -> Void
    ) -> VerifyRecord {
        guard let codexPath = env.codexPath else {
            return makeErrorRecord(
                request: request, targetId: targetId, targetLabel: targetLabel,
                endpointHost: nil, normalizedModel: normalizedModel, effort: effort,
                durationSec: 0, message: "未在本机检测到 `codex` CLI"
            )
        }

        emit("probing", 0, request.sampleCount, "正在通过本地 Codex CLI (`codex exec --sandbox read-only`) 执行 \(request.sampleCount) 轮挑战…", true)

        var fpdArgs: [String] = [
            "--codex-cli",
            "--codex-cli-path", codexPath,
            "-m", request.claimedModel,
            "--count", "\(request.sampleCount)",
            "--parallel", "\(request.sampleCount)",
            "--retries", "1",
            "--timeout", "\(Int(request.timeoutSec))",
            "--no-update-check",
            "--json",
        ]
        if let eff = effort, !eff.isEmpty {
            fpdArgs.append(contentsOf: ["-e", eff])
        }

        let res = runLmfpd(
            jobId: jobId,
            env: env,
            fpdArgs: fpdArgs,
            extraEnv: [:],
            timeoutSec: max(210.0, request.timeoutSec * 2.5)
        )
        let dur = Date().timeIntervalSince(startedAt)

        if isCancelled(jobId) {
            return makeErrorRecord(
                request: request, targetId: targetId, targetLabel: targetLabel,
                endpointHost: nil, normalizedModel: normalizedModel, effort: effort,
                durationSec: dur, message: "已手动取消检测"
            )
        }

        if let data = res.stdout.data(using: .utf8),
           let parsed = Self.parseDubiasDetectionJSON(
               data,
               request: request,
               targetId: targetId,
               targetLabel: targetLabel,
               endpointHost: nil,
               normalizedModel: normalizedModel,
               effort: effort,
               durationSec: dur,
               extraSamples: nil,
               extraProbeSessionIds: []
           ) {
            return parsed
        }

        let errMsg = (res.stderr.isEmpty ? res.stdout : res.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        return makeErrorRecord(
            request: request, targetId: targetId, targetLabel: targetLabel,
            endpointHost: nil, normalizedModel: normalizedModel, effort: effort,
            durationSec: dur,
            message: errMsg.isEmpty ? "Codex CLI 探测失败 (exit=\(res.exitCode))" : String(errMsg.prefix(360))
        )
    }

    // MARK: - Mode 3: Local Pi / Claude / AGY Isolated Collectors -> `lmfpd --input --json`

    private struct LocalSampleOutcome {
        var index: Int
        var expectedCount: Int
        var text: String
        var parsedCount: Int
        var state: String
        var durationSec: Double
        var toolCallsDetected: Int
        var sessionId: String?
        var error: String?
    }

    private func runLocalCliCollectorVerify(
        jobId: String,
        request: VerifyRequest,
        env: VerifyEnvironmentStatus,
        targetId: String,
        targetLabel: String,
        normalizedModel: String,
        effort: String?,
        startedAt: Date,
        emit: @escaping (String, Int, Int, String, Bool) -> Void
    ) -> VerifyRecord {
        let cliPath: String?
        switch request.targetKind {
        case .pi: cliPath = env.piPath
        case .claude: cliPath = env.claudePath
        case .agy: cliPath = env.agyPath
        default: cliPath = nil
        }
        guard let execPath = cliPath else {
            return makeErrorRecord(
                request: request, targetId: targetId, targetLabel: targetLabel,
                endpointHost: nil, normalizedModel: normalizedModel, effort: effort,
                durationSec: 0, message: "未在本机检测到 `\(request.targetKind.rawValue)` CLI"
            )
        }

        let challenges = DubiasChallengeGenerator.generate(count: request.sampleCount)
        emit("sampling", 0, challenges.count, "正在隔离采集 \(targetLabel) 的 \(challenges.count) 轮数字挑战样本（已禁用工具）…", true)

        let outcomeLock = NSLock()
        var outcomes: [LocalSampleOutcome] = []
        var completedCount = 0
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "io.agentpulse.verify.samples", qos: .userInitiated, attributes: .concurrent)

        for (idx, ch) in challenges.enumerated() {
            group.enter()
            queue.async { [weak self] in
                defer { group.leave() }
                guard let self = self else { return }
                if self.isCancelled(jobId) { return }
                let sample = self.collectOneLocalSample(
                    jobId: jobId,
                    kind: request.targetKind,
                    execPath: execPath,
                    model: request.claimedModel,
                    effort: effort,
                    challenge: ch,
                    index: idx + 1,
                    timeoutSec: request.timeoutSec
                )
                outcomeLock.lock()
                outcomes.append(sample)
                completedCount += 1
                let doneNow = completedCount
                outcomeLock.unlock()
                emit("sampling", doneNow, challenges.count, "\(targetLabel) 样本采集进度：\(doneNow)/\(challenges.count)", true)
            }
        }
        group.wait()

        let durAfterSample = Date().timeIntervalSince(startedAt)
        if isCancelled(jobId) {
            return makeErrorRecord(
                request: request, targetId: targetId, targetLabel: targetLabel,
                endpointHost: nil, normalizedModel: normalizedModel, effort: effort,
                durationSec: durAfterSample, message: "已手动取消检测"
            )
        }

        outcomes.sort { $0.index < $1.index }
        let sampleSummaries = outcomes.map { o in
            VerifySampleSummary(
                index: o.index,
                state: o.state,
                parsedNumbers: o.parsedCount,
                expectedCount: o.expectedCount,
                durationSec: (o.durationSec * 10.0).rounded() / 10.0,
                error: o.error,
                toolCallsDetected: o.toolCallsDetected
            )
        }
        let probeSids = outcomes.compactMap { $0.sessionId }.filter { !$0.isEmpty }
        let accepted = outcomes.filter { $0.state == "complete" || $0.state == "truncated" }

        guard !accepted.isEmpty else {
            let firstErr = outcomes.compactMap { $0.error }.first ?? "所有样本均未获取到足够的有效数字"
            return VerifyRecord(
                timestamp: Date().timeIntervalSince1970,
                timestampText: Self.formatNow(),
                targetKind: request.targetKind,
                targetId: targetId,
                targetLabel: targetLabel,
                claimedModel: request.claimedModel,
                normalizedClaimedModel: normalizedModel,
                effort: effort,
                verdict: .error,
                verdictReason: firstErr,
                samples: sampleSummaries,
                imageMode: false,
                durationSec: (durAfterSample * 10.0).rounded() / 10.0,
                probeSessionIds: probeSids,
                errorMessage: firstErr
            )
        }

        // Write valid outputs to a 0o600 temp file and score with Dubias `lmfpd --input <tmp> --json`
        emit("scoring", challenges.count, challenges.count, "样本采集完成（\(accepted.count)/\(challenges.count) 有效），正在调用 Dubias 指纹库打分…", true)

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-pulse-verify-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let inputPayload: [[String: Any]] = accepted.map { o in
            ["text": o.text, "expected_count": o.expectedCount]
        }
        guard let jsonBytes = try? JSONSerialization.data(withJSONObject: inputPayload, options: [.prettyPrinted]) else {
            return makeErrorRecord(
                request: request, targetId: targetId, targetLabel: targetLabel,
                endpointHost: nil, normalizedModel: normalizedModel, effort: effort,
                durationSec: Date().timeIntervalSince(startedAt), message: "无法序列化临时打分样本"
            )
        }
        try? jsonBytes.write(to: tmpURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmpURL.path)

        let scoreRes = runLmfpd(
            jobId: jobId,
            env: env,
            fpdArgs: ["--input", tmpURL.path, "-m", normalizedModel, "--no-update-check", "--json"],
            extraEnv: [:],
            timeoutSec: 90.0
        )
        let totalDur = Date().timeIntervalSince(startedAt)

        if let data = scoreRes.stdout.data(using: .utf8),
           let parsed = Self.parseDubiasDetectionJSON(
               data,
               request: request,
               targetId: targetId,
               targetLabel: targetLabel,
               endpointHost: nil,
               normalizedModel: normalizedModel,
               effort: effort,
               durationSec: totalDur,
               extraSamples: sampleSummaries,
               extraProbeSessionIds: probeSids
           ) {
            return parsed
        }

        let errStr = (scoreRes.stderr.isEmpty ? scoreRes.stdout : scoreRes.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        return VerifyRecord(
            timestamp: Date().timeIntervalSince1970,
            timestampText: Self.formatNow(),
            targetKind: request.targetKind,
            targetId: targetId,
            targetLabel: targetLabel,
            claimedModel: request.claimedModel,
            normalizedClaimedModel: normalizedModel,
            effort: effort,
            verdict: .error,
            verdictReason: errStr.isEmpty ? "Dubias 离线打分失败 (exit=\(scoreRes.exitCode))" : String(errStr.prefix(360)),
            samples: sampleSummaries,
            imageMode: false,
            durationSec: (totalDur * 10.0).rounded() / 10.0,
            probeSessionIds: probeSids,
            errorMessage: errStr.isEmpty ? "lmfpd --input exit=\(scoreRes.exitCode)" : String(errStr.prefix(360))
        )
    }

    public static func buildCLIProbeArgs(
        kind: VerifyTargetKind,
        model: String,
        effort: String?,
        prompt: String
    ) -> [String] {
        var args: [String] = []
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let encodedEffort = VerifyVerdictEngine.splitModelAndEffort(cleanModel).effort
        let extraEffort = (encodedEffort == nil) ? effort?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        switch kind {
        case .pi:
            args = ["-p", "--no-session", "--no-tools", "--no-extensions", "--mode", "text"]
            if !cleanModel.isEmpty { args.append(contentsOf: ["--model", cleanModel]) }
            if let eff = extraEffort, !eff.isEmpty { args.append(contentsOf: ["--thinking", eff]) }
            args.append(prompt)
        case .claude:
            args = ["-p", "--no-session-persistence", "--tools", "", "--bare", "--output-format", "text"]
            if !cleanModel.isEmpty { args.append(contentsOf: ["--model", cleanModel]) }
            if let eff = extraEffort, !eff.isEmpty { args.append(contentsOf: ["--effort", eff]) }
            args.append(prompt)
        case .agy:
            // agy's -p flag takes the prompt directly as its flag value; keep --output-format separate
            args = ["--output-format", "json", "--disable-slash-commands"]
            if !cleanModel.isEmpty { args.append(contentsOf: ["--model", cleanModel]) }
            if let eff = extraEffort, !eff.isEmpty {
                args.append(contentsOf: ["--effort", eff])
            }
            args.append("-p=\(prompt)")
        default:
            break
        }
        return args
    }

    private func collectOneLocalSample(
        jobId: String,
        kind: VerifyTargetKind,
        execPath: String,
        model: String,
        effort: String?,
        challenge: DubiasChallenge,
        index: Int,
        timeoutSec: Double
    ) -> LocalSampleOutcome {
        let t0 = Date()
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ap-probe-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let args = Self.buildCLIProbeArgs(
            kind: kind,
            model: model,
            effort: effort,
            prompt: challenge.prompt
        )

        let res = runManagedProcess(
            jobId: jobId,
            executable: execPath,
            args: args,
            cwd: tmpDir,
            extraEnv: [:],
            timeoutSec: timeoutSec
        )
        let dur = Date().timeIntervalSince(t0)

        if isCancelled(jobId) {
            return LocalSampleOutcome(
                index: index, expectedCount: challenge.expectedCount, text: "",
                parsedCount: 0, state: "cancelled", durationSec: dur,
                toolCallsDetected: 0, sessionId: nil, error: "已取消"
            )
        }
        if res.timedOut {
            return LocalSampleOutcome(
                index: index, expectedCount: challenge.expectedCount, text: "",
                parsedCount: 0, state: "failed", durationSec: dur,
                toolCallsDetected: 0, sessionId: nil, error: "样本 #\(index) 超时（>\(Int(timeoutSec))s）"
            )
        }

        var text = res.stdout
        var sessionId: String? = nil
        var toolCalls = 0

        if kind == .agy {
            let parsedAgy = Self.parseAgyPrintOutput(res.stdout)
            text = parsedAgy.text
            sessionId = parsedAgy.sessionId
            toolCalls = parsedAgy.toolCallsDetected
            if toolCalls > 0 {
                return LocalSampleOutcome(
                    index: index, expectedCount: challenge.expectedCount, text: "",
                    parsedCount: 0, state: "failed", durationSec: dur,
                    toolCallsDetected: toolCalls, sessionId: sessionId,
                    error: "模型触发了 \(toolCalls) 次工具调用，为防脚本伪造随机分布已拒收该样本"
                )
            }
        }

        if res.exitCode != 0 && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let err = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return LocalSampleOutcome(
                index: index, expectedCount: challenge.expectedCount, text: "",
                parsedCount: 0, state: "failed", durationSec: dur,
                toolCallsDetected: toolCalls, sessionId: sessionId,
                error: err.isEmpty ? "CLI 退出码 \(res.exitCode)" : String(err.prefix(240))
            )
        }

        let nums = DubiasChallengeGenerator.parseValidIntegers(text)
        let minReq = DubiasChallengeGenerator.minimumNumbers(expectedCount: challenge.expectedCount)
        if nums.count < minReq {
            return LocalSampleOutcome(
                index: index, expectedCount: challenge.expectedCount, text: text,
                parsedCount: nums.count, state: "failed", durationSec: dur,
                toolCallsDetected: toolCalls, sessionId: sessionId,
                error: "有效整数不足（解析 \(nums.count) 个，至少需 \(minReq) 个）"
            )
        }

        let truncated = nums.count > challenge.expectedCount
        let finalText = truncated ? nums.prefix(challenge.expectedCount).map(String.init).joined(separator: ", ") : text
        return LocalSampleOutcome(
            index: index,
            expectedCount: challenge.expectedCount,
            text: finalText,
            parsedCount: truncated ? challenge.expectedCount : nums.count,
            state: truncated ? "truncated" : "complete",
            durationSec: dur,
            toolCallsDetected: toolCalls,
            sessionId: sessionId,
            error: nil
        )
    }

    // MARK: - Pure Parsers (Public Static for Unit Testing)

    public static func parseAgyPrintOutput(_ rawStdout: String) -> (text: String, sessionId: String?, toolCallsDetected: Int) {
        let trimmed = rawStdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("", nil, 0) }

        var candidateData: Data? = trimmed.data(using: .utf8)
        // If stdout contains leading log lines before a final JSON object, locate the last JSON line
        if let d = candidateData, (try? JSONSerialization.jsonObject(with: d)) == nil {
            for line in trimmed.split(whereSeparator: { $0.isNewline }).reversed() {
                let s = String(line).trimmingCharacters(in: .whitespaces)
                if s.hasPrefix("{"), let ld = s.data(using: .utf8),
                   (try? JSONSerialization.jsonObject(with: ld)) != nil {
                    candidateData = ld
                    break
                }
            }
        }

        guard let data = candidateData,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (trimmed, nil, 0)
        }

        let sid = (obj["conversation_id"] as? String)
            ?? (obj["conversationId"] as? String)
            ?? (obj["session_id"] as? String)
            ?? (obj["sessionId"] as? String)

        var toolCount = 0
        if let arr = obj["tool_calls"] as? [Any] { toolCount += arr.count }
        if let arr = obj["toolCalls"] as? [Any] { toolCount += arr.count }
        if let n = (obj["tool_call_count"] as? NSNumber)?.intValue { toolCount = max(toolCount, n) }
        if let stats = obj["stats"] as? [String: Any],
           let tc = (stats["tool_calls"] as? NSNumber)?.intValue {
            toolCount = max(toolCount, tc)
        }

        let text = (obj["result"] as? String)
            ?? (obj["response"] as? String)
            ?? (obj["text"] as? String)
            ?? (obj["output"] as? String)
            ?? (obj["content"] as? String)
            ?? trimmed

        return (text, sid, toolCount)
    }

    /// Parses Dubias `fpd-detection-v1` (or single-entry `fpd-detection-batch-v1`) JSON stdout into a `VerifyRecord`.
    public static func parseDubiasDetectionJSON(
        _ data: Data,
        request: VerifyRequest,
        targetId: String,
        targetLabel: String,
        endpointHost: String?,
        normalizedModel: String,
        effort: String?,
        durationSec: Double,
        extraSamples: [VerifySampleSummary]?,
        extraProbeSessionIds: [String]
    ) -> VerifyRecord? {
        guard let rootAny = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let report: [String: Any]
        if (rootAny["schema"] as? String) == "fpd-detection-batch-v1",
           let list = rootAny["results"] as? [[String: Any]],
           let first = list.first {
            report = first
        } else {
            report = rootAny
        }

        let bankObj = report["bank"] as? [String: Any]
        let bankCount = (bankObj?["models"] as? NSNumber)?.intValue ?? 0
        let bankSha = bankObj?["reference_sha256"] as? String

        let rounds = report["rounds"] as? [[String: Any]] ?? []
        let firstRound = rounds.first
        let analysis = (report["analysis"] as? [String: Any])
            ?? (firstRound?["analysis"] as? [String: Any])

        var allCandidates: [VerifyCandidate] = []
        if let resultsArr = analysis?["results"] as? [[String: Any]] {
            allCandidates.reserveCapacity(resultsArr.count)
            for item in resultsArr {
                guard let mid = item["model"] as? String, !mid.isEmpty else { continue }
                allCandidates.append(VerifyCandidate(
                    model: mid,
                    displayName: (item["display_name"] as? String) ?? mid,
                    family: (item["family"] as? String) ?? "",
                    familyName: (item["family_name"] as? String) ?? "",
                    probability: (item["probability"] as? NSNumber)?.doubleValue,
                    score: (item["score"] as? NSNumber)?.doubleValue ?? 0
                ))
            }
        }

        let topPrediction = (analysis?["prediction"] as? String) ?? allCandidates.first?.model
        let topPredictionName = (analysis?["prediction_name"] as? String) ?? allCandidates.first?.displayName
        let topFamilyName = (analysis?["family_prediction_name"] as? String) ?? allCandidates.first?.familyName
        let topProbability = (analysis?["probability"] as? NSNumber)?.doubleValue ?? allCandidates.first?.probability
        let usedOutputs = (analysis?["used_outputs"] as? NSNumber)?.intValue ?? 0
        let evidence = analysis?["evidence"] as? [String: Any]
        let evidenceInsufficient = (evidence?["insufficient"] as? Bool) ?? (usedOutputs < 3)
        let evidenceLabel = evidence?["label"] as? String
        let roundError = firstRound?["error"] as? String

        var probeSids = extraProbeSessionIds
        var samples: [VerifySampleSummary] = extraSamples ?? []
        if extraSamples == nil, let rawSamples = firstRound?["samples"] as? [[String: Any]] {
            for (idx, s) in rawSamples.enumerated() {
                if let tsid = s["transportSessionId"] as? String, !tsid.isEmpty {
                    probeSids.append(tsid)
                }
                let st = (s["state"] as? String) ?? "unknown"
                let cnt = (s["count"] as? NSNumber)?.intValue ?? 0
                let exp = (s["expectedCount"] as? NSNumber)?.intValue ?? 300
                var sDur: Double? = nil
                if let sa = (s["startedAt"] as? NSNumber)?.doubleValue,
                   let fa = (s["finishedAt"] as? NSNumber)?.doubleValue,
                   fa >= sa {
                    sDur = (((fa - sa) / 1000.0) * 10.0).rounded() / 10.0
                }
                samples.append(VerifySampleSummary(
                    index: idx + 1,
                    state: st,
                    parsedNumbers: cnt,
                    expectedCount: exp,
                    durationSec: sDur,
                    error: s["error"] as? String,
                    toolCallsDetected: 0
                ))
            }
        }

        // Parse optional tokenizer probe summary
        var tokSummary: VerifyTokenizerSummary? = nil
        if let tok = report["tokenizer"] as? [String: Any] {
            let verdictObj = tok["verdict"] as? [String: Any]
            let rawStatus = (verdictObj?["status"] as? String)?.lowercased() ?? "inconclusive"
            let normStatus: String
            if rawStatus.contains("mismatch") { normStatus = "mismatch" }
            else if rawStatus.contains("match") { normStatus = "match" }
            else { normStatus = "inconclusive" }
            let expectedTok = (verdictObj?["expected_tokenizer"] as? String) ?? (verdictObj?["expectedTokenizer"] as? String)
            let posterior = tok["posterior"] as? [String: Any]
            let topList = posterior?["top"] as? [[String: Any]]
            let topTok = topList?.first?["tokenizer"] as? String
            let topProb = (topList?.first?["probability"] as? NSNumber)?.doubleValue
            let summaryText = (verdictObj?["reason"] as? String) ?? (verdictObj?["summary"] as? String)
            tokSummary = VerifyTokenizerSummary(
                enabled: true,
                status: normStatus,
                expectedTokenizer: expectedTok,
                topTokenizer: topTok,
                topProbability: topProb,
                summary: summaryText
            )
        } else if request.enableTokenizer {
            tokSummary = VerifyTokenizerSummary(enabled: true, status: "skipped", summary: "未返回 Tokenizer 探针结果")
        }

        let eval = VerifyVerdictEngine.evaluate(
            claimedModel: request.claimedModel,
            bankModels: allCandidates,
            topPrediction: topPrediction,
            topPredictionName: topPredictionName,
            topProbability: topProbability,
            usedOutputs: usedOutputs,
            evidenceInsufficient: evidenceInsufficient,
            errorMessage: roundError
        )

        let now = Date()
        return VerifyRecord(
            timestamp: now.timeIntervalSince1970,
            timestampText: formatNow(now),
            targetKind: request.targetKind,
            targetId: targetId,
            targetLabel: targetLabel,
            endpointHost: endpointHost,
            apiFormat: request.targetKind == .api ? request.apiFormat : nil,
            profileId: request.profileId,
            claimedModel: request.claimedModel,
            normalizedClaimedModel: normalizedModel,
            effort: effort,
            verdict: eval.verdict,
            verdictReason: eval.reason,
            topPrediction: topPrediction,
            topPredictionName: topPredictionName,
            topFamilyName: topFamilyName,
            topProbability: topProbability,
            evidenceLabel: evidenceLabel,
            evidenceInsufficient: evidenceInsufficient,
            claimedInBank: eval.claimedInBank,
            bankModelCount: max(bankCount, allCandidates.count),
            bankSha256: bankSha,
            candidates: Array(allCandidates.prefix(5)),
            samples: samples,
            tokenizer: tokSummary,
            imageMode: request.enableImageMode,
            durationSec: (durationSec * 10.0).rounded() / 10.0,
            probeSessionIds: Array(Set(probeSids)).sorted(),
            errorMessage: eval.verdict == .error ? eval.reason : nil
        )
    }

    // MARK: - Subprocess & Path Helpers

    private struct ProcessOutput {
        var exitCode: Int32
        var stdout: String
        var stderr: String
        var timedOut: Bool
    }

    private func runLmfpd(
        jobId: String,
        env: VerifyEnvironmentStatus,
        fpdArgs: [String],
        extraEnv: [String: String],
        timeoutSec: Double
    ) -> ProcessOutput {
        let executable: String
        let args: [String]
        if let fpd = env.fpdBinary {
            executable = fpd
            args = fpdArgs
        } else if env.bunAvailable, let bunx = resolveExecutable("bunx") {
            executable = bunx
            args = ["--bun", "lmfpd@latest"] + fpdArgs
        } else if let npx = resolveExecutable("npx") {
            executable = npx
            args = ["-y", "lmfpd@latest"] + fpdArgs
        } else {
            return ProcessOutput(exitCode: 127, stdout: "", stderr: "fpd / npx / bunx not found", timedOut: false)
        }
        return runManagedProcess(
            jobId: jobId,
            executable: executable,
            args: args,
            cwd: nil,
            extraEnv: extraEnv,
            timeoutSec: timeoutSec
        )
    }

    private func runManagedProcess(
        jobId: String,
        executable: String,
        args: [String],
        cwd: URL?,
        extraEnv: [String: String],
        timeoutSec: Double
    ) -> ProcessOutput {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        if let dir = cwd { proc.currentDirectoryURL = dir }

        var procEnv = ProcessInfo.processInfo.environment
        procEnv["PATH"] = augmentedPath()
        procEnv["NO_COLOR"] = "1"
        procEnv["CI"] = "1"
        for (k, v) in extraEnv { procEnv[k] = v }
        proc.environment = procEnv

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        proc.standardInput = FileHandle.nullDevice

        var outData = Data()
        var errData = Data()
        let readGroup = DispatchGroup()

        lock.lock()
        if cancelledJobIds.contains(jobId) {
            lock.unlock()
            return ProcessOutput(exitCode: 130, stdout: "", stderr: "Cancelled", timedOut: false)
        }
        runningProcesses[jobId, default: []].append(proc)
        lock.unlock()

        do {
            try proc.run()
        } catch {
            return ProcessOutput(exitCode: 127, stdout: "", stderr: error.localizedDescription, timedOut: false)
        }

        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            readGroup.leave()
        }
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            readGroup.leave()
        }

        var timedOut = false
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + timeoutSec)
        timer.setEventHandler {
            if proc.isRunning {
                timedOut = true
                proc.terminate()
                let pid = proc.processIdentifier
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2.0) {
                    if proc.isRunning { kill(pid, SIGKILL) }
                }
            }
        }
        timer.resume()

        proc.waitUntilExit()
        timer.cancel()
        readGroup.wait()

        lock.lock()
        runningProcesses[jobId]?.removeAll { $0 === proc }
        lock.unlock()

        return ProcessOutput(
            exitCode: proc.terminationStatus,
            stdout: String(data: outData, encoding: .utf8) ?? "",
            stderr: String(data: errData, encoding: .utf8) ?? "",
            timedOut: timedOut
        )
    }

    private func runSimpleProcess(executable: String, args: [String], timeoutSec: Double) -> ProcessOutput {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        proc.standardInput = FileHandle.nullDevice
        do { try proc.run() } catch {
            return ProcessOutput(exitCode: 127, stdout: "", stderr: error.localizedDescription, timedOut: false)
        }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + timeoutSec)
        timer.setEventHandler { if proc.isRunning { proc.terminate() } }
        timer.resume()
        let out = outPipe.fileHandleForReading.readDataToEndOfFile()
        let err = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        timer.cancel()
        return ProcessOutput(
            exitCode: proc.terminationStatus,
            stdout: String(data: out, encoding: .utf8) ?? "",
            stderr: String(data: err, encoding: .utf8) ?? "",
            timedOut: false
        )
    }

    private func isCancelled(_ jobId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelledJobIds.contains(jobId)
    }

    private func augmentedPath() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extra = [
            "\(home)/.local/bin",
            "\(home)/.bun/bin",
            "\(home)/.nvm/current/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
        ]
        let existing = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        var seen: Set<String> = []
        var merged: [String] = []
        for p in extra + existing where !p.isEmpty {
            if seen.insert(p).inserted { merged.append(p) }
        }
        return merged.joined(separator: ":")
    }

    private func resolveExecutable(_ name: String) -> String? {
        let fm = FileManager.default
        for dir in augmentedPath().split(separator: ":").map(String.init) {
            let full = (dir as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: full) {
                return full
            }
        }
        return nil
    }

    private func resolveTargetMeta(request: VerifyRequest) -> (targetId: String, targetLabel: String, endpointHost: String?) {
        switch request.targetKind {
        case .codex: return ("codex", "Codex CLI", nil)
        case .pi: return ("pi", "Pi CLI", nil)
        case .claude: return ("claude", "Claude CLI", nil)
        case .agy: return ("agy", "AGY CLI", nil)
        case .api:
            let host = URL(string: request.baseUrl ?? "")?.host ?? (request.baseUrl ?? "custom-api")
            let tid = request.profileId.map { "api:\($0)" } ?? "api:\(host)"
            let label = (request.profileName?.isEmpty == false) ? "API · \(request.profileName!)" : "API · \(host)"
            return (tid, label, host)
        }
    }

    private func makeErrorRecord(
        request: VerifyRequest,
        targetId: String,
        targetLabel: String,
        endpointHost: String?,
        normalizedModel: String,
        effort: String?,
        durationSec: Double,
        message: String
    ) -> VerifyRecord {
        let now = Date()
        return VerifyRecord(
            timestamp: now.timeIntervalSince1970,
            timestampText: Self.formatNow(now),
            targetKind: request.targetKind,
            targetId: targetId,
            targetLabel: targetLabel,
            endpointHost: endpointHost,
            apiFormat: request.targetKind == .api ? request.apiFormat : nil,
            profileId: request.profileId,
            claimedModel: request.claimedModel,
            normalizedClaimedModel: normalizedModel,
            effort: effort,
            verdict: .error,
            verdictReason: message,
            imageMode: request.enableImageMode,
            durationSec: (durationSec * 10.0).rounded() / 10.0,
            errorMessage: message
        )
    }

    private func redactSecret(_ text: String, secret: String) -> String {
        guard !secret.isEmpty else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        return text.replacingOccurrences(of: secret, with: "[REDACTED]").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func formatNow(_ date: Date = Date()) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return fmt.string(from: date)
    }
}
