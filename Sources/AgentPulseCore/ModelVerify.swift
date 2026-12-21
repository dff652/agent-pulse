import Foundation
import Security

// MARK: - Model Fingerprint Verification Data Models (Dubias / lmfpd Integration)

public enum VerifyVerdict: String, Codable, CaseIterable, Hashable {
    case matched = "matched"
    case uncertain = "uncertain"
    case mismatch = "mismatch"
    case outOfBank = "out_of_bank"
    case error = "error"

    public var displayName: String {
        switch self {
        case .matched: return "一致"
        case .uncertain: return "弱置信"
        case .mismatch: return "疑似偏移"
        case .outOfBank: return "未入库"
        case .error: return "失败"
        }
    }
}

public enum VerifyTargetKind: String, Codable, CaseIterable, Hashable {
    case api = "api"
    case codex = "codex"
    case pi = "pi"
    case claude = "claude"
    case agy = "agy"

    public var displayName: String {
        switch self {
        case .api: return "HTTP API"
        case .codex: return "Codex CLI"
        case .pi: return "Pi CLI"
        case .claude: return "Claude CLI"
        case .agy: return "AGY CLI"
        }
    }
}

public struct VerifyCandidate: Codable, Equatable {
    public var model: String
    public var displayName: String
    public var family: String
    public var familyName: String
    public var probability: Double?
    public var score: Double

    public init(
        model: String,
        displayName: String,
        family: String = "",
        familyName: String = "",
        probability: Double? = nil,
        score: Double = 0
    ) {
        self.model = model
        self.displayName = displayName
        self.family = family
        self.familyName = familyName
        self.probability = probability
        self.score = score
    }

    enum CodingKeys: String, CodingKey {
        case model, family, probability, score
        case displayName = "display_name"
        case familyName = "family_name"
    }
}

public struct VerifySampleSummary: Codable, Equatable {
    public var index: Int
    public var state: String
    public var parsedNumbers: Int
    public var expectedCount: Int
    public var durationSec: Double?
    public var error: String?
    public var toolCallsDetected: Int

    public init(
        index: Int,
        state: String,
        parsedNumbers: Int,
        expectedCount: Int,
        durationSec: Double? = nil,
        error: String? = nil,
        toolCallsDetected: Int = 0
    ) {
        self.index = index
        self.state = state
        self.parsedNumbers = parsedNumbers
        self.expectedCount = expectedCount
        self.durationSec = durationSec
        self.error = error
        self.toolCallsDetected = toolCallsDetected
    }

    enum CodingKeys: String, CodingKey {
        case index, state, error
        case parsedNumbers = "parsed_numbers"
        case expectedCount = "expected_count"
        case durationSec = "duration_sec"
        case toolCallsDetected = "tool_calls_detected"
    }
}

public struct VerifyTokenizerSummary: Codable, Equatable {
    public var enabled: Bool
    public var status: String // "match" | "mismatch" | "inconclusive" | "skipped"
    public var expectedTokenizer: String?
    public var topTokenizer: String?
    public var topProbability: Double?
    public var summary: String?

    public init(
        enabled: Bool,
        status: String,
        expectedTokenizer: String? = nil,
        topTokenizer: String? = nil,
        topProbability: Double? = nil,
        summary: String? = nil
    ) {
        self.enabled = enabled
        self.status = status
        self.expectedTokenizer = expectedTokenizer
        self.topTokenizer = topTokenizer
        self.topProbability = topProbability
        self.summary = summary
    }

    enum CodingKeys: String, CodingKey {
        case enabled, status, summary
        case expectedTokenizer = "expected_tokenizer"
        case topTokenizer = "top_tokenizer"
        case topProbability = "top_probability"
    }
}

public struct VerifyRecord: Codable, Equatable, Identifiable {
    public var id: String
    public var timestamp: TimeInterval
    public var timestampText: String
    public var targetKind: VerifyTargetKind
    public var targetId: String
    public var targetLabel: String
    public var endpointHost: String?
    public var apiFormat: String?
    public var profileId: String?
    public var claimedModel: String
    public var normalizedClaimedModel: String
    public var effort: String?
    public var verdict: VerifyVerdict
    public var verdictReason: String
    public var topPrediction: String?
    public var topPredictionName: String?
    public var topFamilyName: String?
    public var topProbability: Double?
    public var evidenceLabel: String?
    public var evidenceInsufficient: Bool
    public var claimedInBank: Bool
    public var bankModelCount: Int
    public var bankSha256: String?
    public var candidates: [VerifyCandidate]
    public var samples: [VerifySampleSummary]
    public var tokenizer: VerifyTokenizerSummary?
    public var imageMode: Bool
    public var durationSec: Double
    public var probeSessionIds: [String]
    public var errorMessage: String?

    public init(
        id: String = UUID().uuidString,
        timestamp: TimeInterval,
        timestampText: String,
        targetKind: VerifyTargetKind,
        targetId: String,
        targetLabel: String,
        endpointHost: String? = nil,
        apiFormat: String? = nil,
        profileId: String? = nil,
        claimedModel: String,
        normalizedClaimedModel: String,
        effort: String? = nil,
        verdict: VerifyVerdict,
        verdictReason: String,
        topPrediction: String? = nil,
        topPredictionName: String? = nil,
        topFamilyName: String? = nil,
        topProbability: Double? = nil,
        evidenceLabel: String? = nil,
        evidenceInsufficient: Bool = false,
        claimedInBank: Bool = false,
        bankModelCount: Int = 0,
        bankSha256: String? = nil,
        candidates: [VerifyCandidate] = [],
        samples: [VerifySampleSummary] = [],
        tokenizer: VerifyTokenizerSummary? = nil,
        imageMode: Bool = false,
        durationSec: Double = 0,
        probeSessionIds: [String] = [],
        errorMessage: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.timestampText = timestampText
        self.targetKind = targetKind
        self.targetId = targetId
        self.targetLabel = targetLabel
        self.endpointHost = endpointHost
        self.apiFormat = apiFormat
        self.profileId = profileId
        self.claimedModel = claimedModel
        self.normalizedClaimedModel = normalizedClaimedModel
        self.effort = effort
        self.verdict = verdict
        self.verdictReason = verdictReason
        self.topPrediction = topPrediction
        self.topPredictionName = topPredictionName
        self.topFamilyName = topFamilyName
        self.topProbability = topProbability
        self.evidenceLabel = evidenceLabel
        self.evidenceInsufficient = evidenceInsufficient
        self.claimedInBank = claimedInBank
        self.bankModelCount = bankModelCount
        self.bankSha256 = bankSha256
        self.candidates = candidates
        self.samples = samples
        self.tokenizer = tokenizer
        self.imageMode = imageMode
        self.durationSec = durationSec
        self.probeSessionIds = probeSessionIds
        self.errorMessage = errorMessage
    }

    enum CodingKeys: String, CodingKey {
        case id, timestamp, effort, verdict, candidates, samples, tokenizer
        case timestampText = "timestamp_text"
        case targetKind = "target_kind"
        case targetId = "target_id"
        case targetLabel = "target_label"
        case endpointHost = "endpoint_host"
        case apiFormat = "api_format"
        case profileId = "profile_id"
        case claimedModel = "claimed_model"
        case normalizedClaimedModel = "normalized_claimed_model"
        case verdictReason = "verdict_reason"
        case topPrediction = "top_prediction"
        case topPredictionName = "top_prediction_name"
        case topFamilyName = "top_family_name"
        case topProbability = "top_probability"
        case evidenceLabel = "evidence_label"
        case evidenceInsufficient = "evidence_insufficient"
        case claimedInBank = "claimed_in_bank"
        case bankModelCount = "bank_model_count"
        case bankSha256 = "bank_sha256"
        case imageMode = "image_mode"
        case durationSec = "duration_sec"
        case probeSessionIds = "probe_session_ids"
        case errorMessage = "error_message"
    }
}

public struct VerifyApiProfile: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var baseUrl: String
    public var apiFormat: String
    public var defaultModel: String
    public var defaultEffort: String
    public var hasKeychainKey: Bool
    public var updatedAt: String

    public init(
        id: String = UUID().uuidString,
        name: String,
        baseUrl: String,
        apiFormat: String = "responses",
        defaultModel: String = "",
        defaultEffort: String = "",
        hasKeychainKey: Bool = false,
        updatedAt: String = ""
    ) {
        self.id = id
        self.name = name
        self.baseUrl = baseUrl
        self.apiFormat = apiFormat
        self.defaultModel = defaultModel
        self.defaultEffort = defaultEffort
        self.hasKeychainKey = hasKeychainKey
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name
        case baseUrl = "base_url"
        case apiFormat = "api_format"
        case defaultModel = "default_model"
        case defaultEffort = "default_effort"
        case hasKeychainKey = "has_keychain_key"
        case updatedAt = "updated_at"
    }
}

public struct VerifyEnvironmentStatus: Codable, Equatable {
    public var fpdBinary: String?
    public var npxAvailable: Bool
    public var bunAvailable: Bool
    public var nodeVersion: String?
    public var runnerMode: String // "fpd" | "bunx" | "npx" | "missing"
    public var codexPath: String?
    public var piPath: String?
    public var claudePath: String?
    public var agyPath: String?
    public var ready: Bool
    public var installHint: String

    public init(
        fpdBinary: String? = nil,
        npxAvailable: Bool = false,
        bunAvailable: Bool = false,
        nodeVersion: String? = nil,
        runnerMode: String = "missing",
        codexPath: String? = nil,
        piPath: String? = nil,
        claudePath: String? = nil,
        agyPath: String? = nil,
        ready: Bool = false,
        installHint: String = "npm install -g lmfpd"
    ) {
        self.fpdBinary = fpdBinary
        self.npxAvailable = npxAvailable
        self.bunAvailable = bunAvailable
        self.nodeVersion = nodeVersion
        self.runnerMode = runnerMode
        self.codexPath = codexPath
        self.piPath = piPath
        self.claudePath = claudePath
        self.agyPath = agyPath
        self.ready = ready
        self.installHint = installHint
    }

    enum CodingKeys: String, CodingKey {
        case ready
        case fpdBinary = "fpd_binary"
        case npxAvailable = "npx_available"
        case bunAvailable = "bun_available"
        case nodeVersion = "node_version"
        case runnerMode = "runner_mode"
        case codexPath = "codex_path"
        case piPath = "pi_path"
        case claudePath = "claude_path"
        case agyPath = "agy_path"
        case installHint = "install_hint"
    }
}

public struct VerifyStatsSummary: Codable, Equatable {
    public var totalRuns: Int
    public var uniqueTargets: Int
    public var matchedCount: Int
    public var uncertainCount: Int
    public var mismatchCount: Int
    public var outOfBankCount: Int
    public var errorCount: Int
    public var matchRatePct: Double
    public var avgConfidencePct: Double
    public var tokenizerRuns: Int
    public var tokenizerMatchCount: Int
    public var tokenizerPassPct: Double
    public var avgDurationSec: Double
    public var lastMismatchAt: String?
    public var lastMismatchDetail: String?

    enum CodingKeys: String, CodingKey {
        case totalRuns = "total_runs"
        case uniqueTargets = "unique_targets"
        case matchedCount = "matched_count"
        case uncertainCount = "uncertain_count"
        case mismatchCount = "mismatch_count"
        case outOfBankCount = "out_of_bank_count"
        case errorCount = "error_count"
        case matchRatePct = "match_rate_pct"
        case avgConfidencePct = "avg_confidence_pct"
        case tokenizerRuns = "tokenizer_runs"
        case tokenizerMatchCount = "tokenizer_match_count"
        case tokenizerPassPct = "tokenizer_pass_pct"
        case avgDurationSec = "avg_duration_sec"
        case lastMismatchAt = "last_mismatch_at"
        case lastMismatchDetail = "last_mismatch_detail"
    }
}

public struct VerifyDriftPoint: Codable, Equatable {
    public var recordId: String
    public var timestampText: String
    public var verdict: VerifyVerdict
    public var claimedModel: String
    public var topPrediction: String?
    public var topPredictionName: String?
    public var topProbability: Double?
    public var driftFromPrevious: Bool

    enum CodingKeys: String, CodingKey {
        case verdict
        case recordId = "record_id"
        case timestampText = "timestamp_text"
        case claimedModel = "claimed_model"
        case topPrediction = "top_prediction"
        case topPredictionName = "top_prediction_name"
        case topProbability = "top_probability"
        case driftFromPrevious = "drift_from_previous"
    }
}

public struct VerifyDriftTrack: Codable, Equatable {
    public var trackKey: String
    public var targetId: String
    public var targetLabel: String
    public var targetKind: VerifyTargetKind
    public var claimedModel: String
    public var runsCount: Int
    public var matchedCount: Int
    public var mismatchCount: Int
    public var latestVerdict: VerifyVerdict
    public var latestPrediction: String?
    public var latestPredictionName: String?
    public var latestProbability: Double?
    public var latestAt: String
    public var points: [VerifyDriftPoint]

    enum CodingKeys: String, CodingKey {
        case points
        case trackKey = "track_key"
        case targetId = "target_id"
        case targetLabel = "target_label"
        case targetKind = "target_kind"
        case claimedModel = "claimed_model"
        case runsCount = "runs_count"
        case matchedCount = "matched_count"
        case mismatchCount = "mismatch_count"
        case latestVerdict = "latest_verdict"
        case latestPrediction = "latest_prediction"
        case latestPredictionName = "latest_prediction_name"
        case latestProbability = "latest_probability"
        case latestAt = "latest_at"
    }
}

public struct VerifyProgressEvent: Codable, Equatable {
    public var jobId: String
    public var targetLabel: String
    public var claimedModel: String
    public var stage: String
    public var completedSamples: Int
    public var totalSamples: Int
    public var message: String
    public var running: Bool

    public init(
        jobId: String,
        targetLabel: String,
        claimedModel: String,
        stage: String,
        completedSamples: Int,
        totalSamples: Int,
        message: String,
        running: Bool
    ) {
        self.jobId = jobId
        self.targetLabel = targetLabel
        self.claimedModel = claimedModel
        self.stage = stage
        self.completedSamples = completedSamples
        self.totalSamples = totalSamples
        self.message = message
        self.running = running
    }

    enum CodingKeys: String, CodingKey {
        case stage, message, running
        case jobId = "job_id"
        case targetLabel = "target_label"
        case claimedModel = "claimed_model"
        case completedSamples = "completed_samples"
        case totalSamples = "total_samples"
    }
}

public struct VerifyTargetOption: Codable, Equatable {
    public var id: String
    public var label: String

    public init(id: String, label: String) {
        self.id = id
        self.label = label
    }
}

public struct VerifyAgentModelHint: Codable, Equatable {
    public var defaultModel: String?
    public var defaultEffort: String?
    public var models: [String]

    public init(defaultModel: String? = nil, defaultEffort: String? = nil, models: [String] = []) {
        self.defaultModel = defaultModel
        self.defaultEffort = defaultEffort
        self.models = models
    }

    enum CodingKeys: String, CodingKey {
        case models
        case defaultModel = "default_model"
        case defaultEffort = "default_effort"
    }
}

public struct VerifyStrategyConfig: Codable, Equatable {
    public var excludeProbeSessions: Bool
    public var showVerifyTab: Bool
    public var defaultSamples: Int
    public var timeoutSec: Int
    public var defaultTokenizer: Bool
    public var defaultImageMode: Bool

    public init(
        excludeProbeSessions: Bool = true,
        showVerifyTab: Bool = true,
        defaultSamples: Int = 3,
        timeoutSec: Int = 120,
        defaultTokenizer: Bool = false,
        defaultImageMode: Bool = false
    ) {
        self.excludeProbeSessions = excludeProbeSessions
        self.showVerifyTab = showVerifyTab
        self.defaultSamples = defaultSamples
        self.timeoutSec = timeoutSec
        self.defaultTokenizer = defaultTokenizer
        self.defaultImageMode = defaultImageMode
    }

    public init(settings: AppSettings) {
        self.excludeProbeSessions = settings.excludeVerifyProbeSessions
        self.showVerifyTab = settings.showVerifyTab
        self.defaultSamples = settings.verifyDefaultSamples
        self.timeoutSec = settings.verifyTimeoutSec
        self.defaultTokenizer = settings.verifyDefaultTokenizer
        self.defaultImageMode = settings.verifyDefaultImageMode
    }

    enum CodingKeys: String, CodingKey {
        case excludeProbeSessions = "exclude_probe_sessions"
        case showVerifyTab = "show_verify_tab"
        case defaultSamples = "default_samples"
        case timeoutSec = "timeout_sec"
        case defaultTokenizer = "default_tokenizer"
        case defaultImageMode = "default_image_mode"
    }
}

public struct VerifyOverviewPayload: Codable, Equatable {
    public var env: VerifyEnvironmentStatus
    public var stats: VerifyStatsSummary
    public var timeline: [VerifyRecord]
    public var driftTracks: [VerifyDriftTrack]
    public var profiles: [VerifyApiProfile]
    public var availableTargets: [VerifyTargetOption]
    public var agentModelHints: [String: VerifyAgentModelHint]
    public var strategy: VerifyStrategyConfig
    public var excludeProbeSessions: Bool
    public var activeJob: VerifyProgressEvent?

    enum CodingKeys: String, CodingKey {
        case env, stats, timeline, profiles, strategy
        case driftTracks = "drift_tracks"
        case availableTargets = "available_targets"
        case agentModelHints = "agent_model_hints"
        case excludeProbeSessions = "exclude_probe_sessions"
        case activeJob = "active_job"
    }
}

// MARK: - Keychain Secret Storage (API Keys never written to plaintext JSON)

public protocol VerifySecretStore {
    func saveSecret(_ secret: String, account: String) -> Bool
    func readSecret(account: String) -> String?
    func deleteSecret(account: String)
}

public final class VerifyKeychain: VerifySecretStore {
    public let service: String

    public init(service: String = "io.agentpulse.verify.apikey") {
        self.service = service
    }

    @discardableResult
    public func saveSecret(_ secret: String, account: String) -> Bool {
        guard !account.isEmpty else { return false }
        let data = Data(secret.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        var addQuery = query
        for (k, v) in attrs { addQuery[k] = v }
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        return addStatus == errSecSuccess
    }

    public func readSecret(account: String) -> String? {
        guard !account.isEmpty else { return nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func deleteSecret(account: String) {
        guard !account.isEmpty else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

public final class InMemoryVerifySecretStore: VerifySecretStore {
    private let lock = NSLock()
    private var map: [String: String] = [:]

    public init() {}

    @discardableResult
    public func saveSecret(_ secret: String, account: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        map[account] = secret
        return true
    }

    public func readSecret(account: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return map[account]
    }

    public func deleteSecret(account: String) {
        lock.lock(); defer { lock.unlock() }
        map.removeValue(forKey: account)
    }
}

// MARK: - Model Normalization & 5-State Verdict Engine

public enum VerifyVerdictEngine {
    private static let effortSuffixes = ["xhigh", "minimal", "medium", "high", "low", "max", "none"]

    /// Splits a raw model identifier like `"google-ai-ultra/gemini-4-neon-xhigh"` or `"claude-opus-5:high"`
    /// into its normalized Dubias-comparable model ID and optional effort level.
    public static func splitModelAndEffort(_ raw: String) -> (model: String, effort: String?) {
        var s = PricingCatalog.normalizeModelName(raw).lowercased()
        // Strip bracket context suffixes like `[1m]` / `[200k]` (e.g. google/models/gemini-4-helium[1m])
        if let bracketRange = s.range(of: #"\[\d+[km]?\]$"#, options: .regularExpression) {
            s.removeSubrange(bracketRange)
        }
        var extractedEffort: String? = nil

        // Handle colon syntax: model:effort (e.g. pi --model gemini-4-carbon:high)
        if let colonIdx = s.lastIndex(of: ":") {
            let tail = String(s[s.index(after: colonIdx)...])
            if effortSuffixes.contains(tail) {
                extractedEffort = tail
                s = String(s[..<colonIdx])
            }
        }

        // Handle dash effort suffix: gemini-4-neon-xhigh -> (gemini-4-neon, xhigh)
        if extractedEffort == nil {
            for eff in effortSuffixes {
                if s.hasSuffix("-\(eff)") && s.count > eff.count + 2 {
                    extractedEffort = eff
                    s = String(s.dropLast(eff.count + 1))
                    break
                }
            }
        }

        // Strip trailing 8-digit release date (e.g. claude-sonnet-4-20250514 -> claude-sonnet-4)
        if let range = s.range(of: #"-\d{8}$"#, options: .regularExpression) {
            s.removeSubrange(range)
        }

        return (s.trimmingCharacters(in: .whitespacesAndNewlines), extractedEffort)
    }

    /// Canonicalizes minor punctuation variations so `claude-opus-4-6` matches `claude-opus-4.6`.
    public static func canonicalCompareKey(_ modelId: String) -> String {
        let base = splitModelAndEffort(modelId).model
        var out = base
        // Normalize digit-dash-digit version separator to dot: 4-6 -> 4.6
        if let regex = try? NSRegularExpression(pattern: #"(\d)-(\d)"#) {
            let ns = out as NSString
            out = regex.stringByReplacingMatches(in: out, range: NSRange(location: 0, length: ns.length), withTemplate: "$1.$2")
        }
        return out
    }

    public static func modelsMatch(_ a: String, _ b: String) -> Bool {
        let ca = canonicalCompareKey(a)
        let cb = canonicalCompareKey(b)
        guard !ca.isEmpty && !cb.isEmpty else { return false }
        if ca == cb { return true }
        // Handle "-preview" / "-latest" minor suffixes
        let sa = ca.replacingOccurrences(of: "-preview", with: "").replacingOccurrences(of: "-latest", with: "")
        let sb = cb.replacingOccurrences(of: "-preview", with: "").replacingOccurrences(of: "-latest", with: "")
        return sa == sb
    }

    public static func evaluate(
        claimedModel: String,
        bankModels: [VerifyCandidate],
        topPrediction: String?,
        topPredictionName: String?,
        topProbability: Double?,
        usedOutputs: Int,
        evidenceInsufficient: Bool,
        errorMessage: String?
    ) -> (verdict: VerifyVerdict, reason: String, claimedInBank: Bool) {
        let normClaimed = splitModelAndEffort(claimedModel).model
        if let err = errorMessage, !err.isEmpty, topPrediction == nil {
            return (.error, err, false)
        }
        guard let pred = topPrediction, !pred.isEmpty, usedOutputs > 0 else {
            return (.error, errorMessage ?? "未获取到足够的有效数字样本，无法完成指纹打分", false)
        }

        let inBank = bankModels.contains { modelsMatch($0.model, normClaimed) }
        let predDisplay = (topPredictionName?.isEmpty == false) ? topPredictionName! : pred
        let probPctStr = topProbability.map { String(format: "%.1f%%", $0 * 100.0) } ?? "-"

        if !inBank {
            return (
                .outOfBank,
                "标称模型 \(normClaimed) 尚未收录于当前 Dubias 参考库（\(bankModels.count) 个模型），最相近参考指纹为 \(predDisplay)（\(probPctStr)）",
                false
            )
        }

        let isMatch = modelsMatch(pred, normClaimed)
        let prob = topProbability ?? 0.0

        if usedOutputs < 3 || evidenceInsufficient || prob < 0.55 {
            if isMatch {
                let detail: String
                if usedOutputs >= 3 && prob >= 0.55 && evidenceInsufficient {
                    detail = "Top-1 指向 \(predDisplay)（\(probPctStr)），\(usedOutputs)/3 样本有效，但 Dubias 证据分级提示边际区分度有限，建议复测确认"
                } else {
                    detail = "Top-1 指向 \(predDisplay)（\(probPctStr)），但有效样本 \(usedOutputs)/3 或置信度偏低，建议复测确认"
                }
                return (
                    .uncertain,
                    detail,
                    true
                )
            } else {
                return (
                    .uncertain,
                    "Top-1 指向 \(predDisplay)（\(probPctStr)）与标称 \(normClaimed) 不同，但当前证据强度不足，建议复测",
                    true
                )
            }
        }

        if isMatch {
            return (
                .matched,
                "指纹与标称模型 \(predDisplay) 一致（置信度 \(probPctStr)，\(usedOutputs)/3 有效样本）",
                true
            )
        } else {
            return (
                .mismatch,
                "高置信度偏移：标称 \(normClaimed)，实测指纹匹配 \(predDisplay)（置信度 \(probPctStr)）",
                true
            )
        }
    }
}

// MARK: - Per-Agent Local Model Catalog (Read-only Config + Telemetry History)

public enum VerifyModelCatalog {
    private static func appendUnique(_ model: String?, to list: inout [String], seen: inout Set<String>) {
        guard let raw = model?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              raw.lowercased() != "unknown" else { return }
        if seen.insert(raw).inserted {
            list.append(raw)
        }
    }

    private static func parseCodexTopLevelConfig(_ url: URL) -> (model: String?, effort: String?) {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return (nil, nil) }
        var model: String? = nil
        var effort: String? = nil
        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("[") { break } // stop at first TOML section header
            if let eqIdx = line.firstIndex(of: "=") {
                let key = String(line[..<eqIdx]).trimmingCharacters(in: .whitespaces)
                var val = String(line[line.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)
                // Strip inline comment outside quotes if any
                if val.hasPrefix("\""), let endQ = val.dropFirst().firstIndex(of: "\"") {
                    val = String(val[val.index(after: val.startIndex)..<endQ])
                } else if val.hasPrefix("'"), let endQ = val.dropFirst().firstIndex(of: "'") {
                    val = String(val[val.index(after: val.startIndex)..<endQ])
                } else {
                    if let hash = val.firstIndex(of: "#") { val = String(val[..<hash]).trimmingCharacters(in: .whitespaces) }
                }
                if key == "model", !val.isEmpty { model = val }
                if key == "model_reasoning_effort", !val.isEmpty { effort = val.lowercased() }
            }
        }
        return (model, effort)
    }

    private static func parsePiConfig(home: URL) -> (defaultModel: String?, models: [String]) {
        let piRoot = home.appendingPathComponent(".pi/agent")
        var defaultProvider: String? = nil
        var defaultModel: String? = nil
        if let data = try? Data(contentsOf: piRoot.appendingPathComponent("settings.json")),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            defaultProvider = (obj["defaultProvider"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            defaultModel = (obj["defaultModel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var list: [String] = []
        var seen: Set<String> = []
        appendUnique(defaultModel, to: &list, seen: &seen)

        if let data = try? Data(contentsOf: piRoot.appendingPathComponent("models-store.json")),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            var providerKeys = root.keys.sorted()
            if let dp = defaultProvider, let idx = providerKeys.firstIndex(of: dp) {
                providerKeys.remove(at: idx)
                providerKeys.insert(dp, at: 0)
            }
            for pk in providerKeys {
                if let prov = root[pk] as? [String: Any],
                   let modelsArr = prov["models"] as? [[String: Any]] {
                    for m in modelsArr {
                        appendUnique(m["id"] as? String, to: &list, seen: &seen)
                    }
                }
            }
        }
        return (defaultModel, list)
    }

    private static func parseClaudeConfig(home: URL) -> (defaultModel: String?, defaultEffort: String?, models: [String]) {
        let settingsURL = home.appendingPathComponent(".claude/settings.json")
        guard let data = try? Data(contentsOf: settingsURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, nil, [])
        }
        let defaultModel = (obj["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultEffort = (obj["effortLevel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        var list: [String] = []
        var seen: Set<String> = []
        appendUnique(defaultModel, to: &list, seen: &seen)

        if let picker = obj["modelPicker"] as? [String: Any],
           let opts = picker["options"] as? [[String: Any]] {
            for opt in opts {
                appendUnique(opt["model"] as? String, to: &list, seen: &seen)
            }
        }
        if let modelSettings = obj["modelSettings"] as? [String: Any] {
            for key in modelSettings.keys.sorted() {
                appendUnique(key, to: &list, seen: &seen)
            }
        }
        return (defaultModel, defaultEffort, list)
    }

    /// Builds per-agent model hints from each agent's own local config + observed per-agent telemetry history + curated fallback.
    public static func buildHints(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        historyByAgent: [String: [String]] = [:]
    ) -> [String: VerifyAgentModelHint] {
        var out: [String: VerifyAgentModelHint] = [:]

        // 1. Codex
        do {
            let cfg = parseCodexTopLevelConfig(home.appendingPathComponent(".codex/config.toml"))
            var list: [String] = []
            var seen: Set<String> = []
            appendUnique(cfg.model, to: &list, seen: &seen)
            for m in historyByAgent["codex"] ?? [] { appendUnique(m, to: &list, seen: &seen) }
            for m in ["gpt-6.3-astra", "gpt-6.2-astra", "gpt-6-astra", "gpt-5.4", "gpt-5.3-codex", "o4-mini"] {
                appendUnique(m, to: &list, seen: &seen)
            }
            out["codex"] = VerifyAgentModelHint(
                defaultModel: cfg.model ?? list.first,
                defaultEffort: cfg.effort,
                models: Array(list.prefix(30))
            )
        }

        // 2. Pi
        do {
            let cfg = parsePiConfig(home: home)
            var list: [String] = []
            var seen: Set<String> = []
            for m in cfg.models { appendUnique(m, to: &list, seen: &seen) }
            for m in historyByAgent["pi"] ?? [] { appendUnique(m, to: &list, seen: &seen) }
            for m in ["gemini-4-hydrogen", "gemini-4-neon", "gemini-4-carbon", "gemini-3.5-flash-lite"] {
                appendUnique(m, to: &list, seen: &seen)
            }
            out["pi"] = VerifyAgentModelHint(
                defaultModel: cfg.defaultModel ?? list.first,
                defaultEffort: nil,
                models: Array(list.prefix(30))
            )
        }

        // 3. Claude
        do {
            let cfg = parseClaudeConfig(home: home)
            var list: [String] = []
            var seen: Set<String> = []
            for m in cfg.models { appendUnique(m, to: &list, seen: &seen) }
            for m in historyByAgent["claude"] ?? [] { appendUnique(m, to: &list, seen: &seen) }
            for m in ["claude-opus-5-5", "claude-sonnet-5-5", "claude-opus-5", "claude-sonnet-5", "claude-opus-4-6", "claude-sonnet-4-6"] {
                appendUnique(m, to: &list, seen: &seen)
            }
            out["claude"] = VerifyAgentModelHint(
                defaultModel: cfg.defaultModel ?? list.first,
                defaultEffort: cfg.defaultEffort,
                models: Array(list.prefix(30))
            )
        }

        // 4. AGY (strip effort suffix into base models so Model picker and Effort picker never duplicate)
        do {
            var list: [String] = []
            var seen: Set<String> = []
            let hist = historyByAgent["agy"] ?? []
            var extractedDefaultEffort: String? = nil
            for m in hist {
                let sp = VerifyVerdictEngine.splitModelAndEffort(m)
                if extractedDefaultEffort == nil, let e = sp.effort, !e.isEmpty {
                    extractedDefaultEffort = e
                }
                appendUnique(sp.model.isEmpty ? m : sp.model, to: &list, seen: &seen)
            }
            for m in [
                "gemini-4-neon", "gemini-4-carbon", "gemini-4-hydrogen",
                "gemini-helium", "claude-opus-5-5", "claude-sonnet-5-5",
            ] {
                appendUnique(m, to: &list, seen: &seen)
            }
            out["agy"] = VerifyAgentModelHint(
                defaultModel: list.first,
                defaultEffort: extractedDefaultEffort ?? "high",
                models: Array(list.prefix(30))
            )
        }

        return out
    }
}

// MARK: - Verification History, API Profiles & Aggregation Store

public final class VerifyStore {
    public static let defaultHistoryURL: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/agent-pulse/verify-history.json")
    public static let defaultProfilesURL: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/agent-pulse/verify-profiles.json")

    public let historyURL: URL
    public let profilesURL: URL
    public let secretStore: VerifySecretStore
    public let maxRecords: Int

    private let lock = NSLock()
    private var records: [VerifyRecord] = []
    private var profiles: [VerifyApiProfile] = []

    public init(
        historyURL: URL? = nil,
        profilesURL: URL? = nil,
        secretStore: VerifySecretStore = VerifyKeychain(),
        maxRecords: Int = 500
    ) {
        self.historyURL = historyURL ?? Self.defaultHistoryURL
        self.profilesURL = profilesURL ?? Self.defaultProfilesURL
        self.secretStore = secretStore
        self.maxRecords = maxRecords
        reload()
    }

    public func reload() {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? Data(contentsOf: historyURL),
           let decoded = try? JSONDecoder().decode([VerifyRecord].self, from: data) {
            self.records = decoded.sorted { $0.timestamp > $1.timestamp }
        } else {
            self.records = []
        }
        if let data = try? Data(contentsOf: profilesURL),
           let decoded = try? JSONDecoder().decode([VerifyApiProfile].self, from: data) {
            self.profiles = decoded.map { p in
                var copy = p
                copy.hasKeychainKey = (secretStore.readSecret(account: p.id)?.isEmpty == false)
                return copy
            }
        } else {
            self.profiles = []
        }
    }

    public func appendRecord(_ record: VerifyRecord) {
        lock.lock()
        records.insert(record, at: 0)
        records.sort { $0.timestamp > $1.timestamp }
        if records.count > maxRecords {
            records = Array(records.prefix(maxRecords))
        }
        let copy = records
        lock.unlock()
        persistJSON(copy, to: historyURL)
    }

    public func deleteRecord(id: String) {
        lock.lock()
        records.removeAll { $0.id == id }
        let copy = records
        lock.unlock()
        persistJSON(copy, to: historyURL)
    }

    public func clearHistory() {
        lock.lock()
        records.removeAll()
        lock.unlock()
        persistJSON([VerifyRecord](), to: historyURL)
    }

    public func allRecords() -> [VerifyRecord] {
        lock.lock()
        defer { lock.unlock() }
        return records
    }

    public func record(id: String) -> VerifyRecord? {
        lock.lock()
        defer { lock.unlock() }
        return records.first { $0.id == id }
    }

    /// Returns all session/thread IDs generated by AgentPulse's own verification probes
    /// so `TelemetryStore` can exclude them from throughput/heatmap telemetry.
    public func allProbeSessionIds() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        var set: Set<String> = []
        for r in records {
            for sid in r.probeSessionIds where !sid.isEmpty {
                set.insert(sid)
            }
        }
        return set
    }

    // MARK: - API Profiles (Keychain-backed secrets)

    public func allProfiles() -> [VerifyApiProfile] {
        lock.lock()
        defer { lock.unlock() }
        return profiles
    }

    public func profile(id: String) -> VerifyApiProfile? {
        lock.lock()
        defer { lock.unlock() }
        return profiles.first { $0.id == id }
    }

    public func apiKey(forProfileId id: String) -> String? {
        secretStore.readSecret(account: id)
    }

    @discardableResult
    public func saveProfile(_ profile: VerifyApiProfile, apiKey: String?) -> VerifyApiProfile {
        var updated = profile
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        updated.updatedAt = fmt.string(from: Date())

        if let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            let saved = secretStore.saveSecret(key, account: updated.id)
            updated.hasKeychainKey = saved || (secretStore.readSecret(account: updated.id)?.isEmpty == false)
        } else {
            updated.hasKeychainKey = (secretStore.readSecret(account: updated.id)?.isEmpty == false)
        }

        lock.lock()
        if let idx = profiles.firstIndex(where: { $0.id == updated.id }) {
            profiles[idx] = updated
        } else {
            profiles.append(updated)
        }
        let copy = profiles
        lock.unlock()
        persistJSON(copy, to: profilesURL)
        return updated
    }

    public func deleteProfile(id: String) {
        secretStore.deleteSecret(account: id)
        lock.lock()
        profiles.removeAll { $0.id == id }
        let copy = profiles
        lock.unlock()
        persistJSON(copy, to: profilesURL)
    }

    // MARK: - Stats Panel & Dual-View Timeline Aggregation

    public func buildOverview(
        env: VerifyEnvironmentStatus,
        targetFilter: String = "all",
        verdictFilter: String = "all",
        excludeProbeSessions: Bool = true,
        activeJob: VerifyProgressEvent? = nil,
        agentModelHints: [String: VerifyAgentModelHint] = [:],
        strategy: VerifyStrategyConfig? = nil
    ) -> VerifyOverviewPayload {
        lock.lock()
        let allRecs = records
        let profs = profiles
        lock.unlock()

        let filtered = allRecs.filter { r in
            if targetFilter != "all" && !targetFilter.isEmpty {
                if r.targetId != targetFilter && r.targetKind.rawValue != targetFilter {
                    return false
                }
            }
            if verdictFilter != "all" && !verdictFilter.isEmpty {
                if r.verdict.rawValue != verdictFilter { return false }
            }
            return true
        }

        var seenTargets: Set<String> = []
        var availableTargets: [VerifyTargetOption] = []
        for r in allRecs {
            if seenTargets.insert(r.targetId).inserted {
                availableTargets.append(VerifyTargetOption(id: r.targetId, label: r.targetLabel))
            }
        }

        let stats = computeStats(records: filtered)
        let tracks = computeDriftTracks(records: filtered)
        let resolvedStrategy = strategy ?? VerifyStrategyConfig(excludeProbeSessions: excludeProbeSessions)

        return VerifyOverviewPayload(
            env: env,
            stats: stats,
            timeline: filtered,
            driftTracks: tracks,
            profiles: profs,
            availableTargets: availableTargets,
            agentModelHints: agentModelHints,
            strategy: resolvedStrategy,
            excludeProbeSessions: resolvedStrategy.excludeProbeSessions,
            activeJob: activeJob
        )
    }

    public func computeStats(records: [VerifyRecord]) -> VerifyStatsSummary {
        var matched = 0, uncertain = 0, mismatch = 0, outOfBank = 0, errCnt = 0
        var targets: Set<String> = []
        var confSum = 0.0, confCnt = 0
        var tokRuns = 0, tokMatches = 0
        var durSum = 0.0, durCnt = 0
        var lastMismatchAt: String? = nil
        var lastMismatchDetail: String? = nil

        for r in records {
            targets.insert(r.targetId)
            switch r.verdict {
            case .matched: matched += 1
            case .uncertain: uncertain += 1
            case .mismatch:
                mismatch += 1
                if lastMismatchAt == nil {
                    lastMismatchAt = r.timestampText
                    let pred = r.topPredictionName ?? r.topPrediction ?? "unknown"
                    lastMismatchDetail = "\(r.targetLabel) · \(r.claimedModel) → \(pred)"
                }
            case .outOfBank: outOfBank += 1
            case .error: errCnt += 1
            }
            if let p = r.topProbability, p > 0 {
                confSum += p * 100.0
                confCnt += 1
            }
            if let tok = r.tokenizer, tok.enabled, tok.status != "skipped" {
                tokRuns += 1
                if tok.status == "match" { tokMatches += 1 }
            }
            if r.durationSec > 0 {
                durSum += r.durationSec
                durCnt += 1
            }
        }

        let evaluable = matched + uncertain + mismatch
        let matchRate = evaluable > 0 ? ((Double(matched) / Double(evaluable)) * 1000.0).rounded() / 10.0 : 0.0
        let avgConf = confCnt > 0 ? ((confSum / Double(confCnt)) * 10.0).rounded() / 10.0 : 0.0
        let tokPass = tokRuns > 0 ? ((Double(tokMatches) / Double(tokRuns)) * 1000.0).rounded() / 10.0 : 0.0
        let avgDur = durCnt > 0 ? ((durSum / Double(durCnt)) * 10.0).rounded() / 10.0 : 0.0

        return VerifyStatsSummary(
            totalRuns: records.count,
            uniqueTargets: targets.count,
            matchedCount: matched,
            uncertainCount: uncertain,
            mismatchCount: mismatch,
            outOfBankCount: outOfBank,
            errorCount: errCnt,
            matchRatePct: matchRate,
            avgConfidencePct: avgConf,
            tokenizerRuns: tokRuns,
            tokenizerMatchCount: tokMatches,
            tokenizerPassPct: tokPass,
            avgDurationSec: avgDur,
            lastMismatchAt: lastMismatchAt,
            lastMismatchDetail: lastMismatchDetail
        )
    }

    public func computeDriftTracks(records: [VerifyRecord]) -> [VerifyDriftTrack] {
        var grouped: [String: [VerifyRecord]] = [:]
        for r in records {
            let key = "\(r.targetId)|\(r.normalizedClaimedModel)"
            grouped[key, default: []].append(r)
        }

        var tracks: [VerifyDriftTrack] = []
        for (key, group) in grouped {
            // Chronological order (oldest -> newest) for drift visualization
            let sorted = group.sorted { $0.timestamp < $1.timestamp }
            guard let latest = sorted.last else { continue }

            var points: [VerifyDriftPoint] = []
            var prevPred: String? = nil
            var matchedCnt = 0
            var mismatchCnt = 0

            for r in sorted {
                if r.verdict == .matched { matchedCnt += 1 }
                if r.verdict == .mismatch { mismatchCnt += 1 }
                let curPred = r.topPrediction
                let curMatchesClaimed = curPred.map { VerifyVerdictEngine.modelsMatch($0, r.normalizedClaimedModel) } ?? false
                let isStrongVerdict = (r.verdict == .matched || r.verdict == .mismatch)
                let drifted: Bool
                if let p = prevPred, let c = curPred, isStrongVerdict, !VerifyVerdictEngine.modelsMatch(p, c), !curMatchesClaimed {
                    drifted = true
                } else {
                    drifted = false
                }
                if let c = curPred, !c.isEmpty, isStrongVerdict {
                    prevPred = c
                }
                points.append(VerifyDriftPoint(
                    recordId: r.id,
                    timestampText: r.timestampText,
                    verdict: r.verdict,
                    claimedModel: r.claimedModel,
                    topPrediction: r.topPrediction,
                    topPredictionName: r.topPredictionName,
                    topProbability: r.topProbability,
                    driftFromPrevious: drifted
                ))
            }

            tracks.append(VerifyDriftTrack(
                trackKey: key,
                targetId: latest.targetId,
                targetLabel: latest.targetLabel,
                targetKind: latest.targetKind,
                claimedModel: latest.claimedModel,
                runsCount: sorted.count,
                matchedCount: matchedCnt,
                mismatchCount: mismatchCnt,
                latestVerdict: latest.verdict,
                latestPrediction: latest.topPrediction,
                latestPredictionName: latest.topPredictionName,
                latestProbability: latest.topProbability,
                latestAt: latest.timestampText,
                points: Array(points.suffix(24))
            ))
        }

        tracks.sort {
            if $0.mismatchCount != $1.mismatchCount { return $0.mismatchCount > $1.mismatchCount }
            return $0.latestAt > $1.latestAt
        }
        return tracks
    }

    private func persistJSON<T: Encodable>(_ value: T, to url: URL) {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? enc.encode(value) {
            try? data.write(to: url, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }
}
