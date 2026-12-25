import Foundation

public struct ModelPrice: Codable, Equatable {
    /// USD per 1,000,000 tokens
    public var inputPerMillion: Double
    public var cacheReadPerMillion: Double
    public var cacheWritePerMillion: Double
    public var outputPerMillion: Double
    public var contextWindow: Int64

    public init(
        inputPerMillion: Double,
        cacheReadPerMillion: Double,
        cacheWritePerMillion: Double,
        outputPerMillion: Double,
        contextWindow: Int64 = 1_000_000
    ) {
        self.inputPerMillion = inputPerMillion
        self.cacheReadPerMillion = cacheReadPerMillion
        self.cacheWritePerMillion = cacheWritePerMillion
        self.outputPerMillion = outputPerMillion
        self.contextWindow = contextWindow
    }

    enum CodingKeys: String, CodingKey {
        case inputPerMillion = "input_per_million"
        case cacheReadPerMillion = "cache_read_per_million"
        case cacheWritePerMillion = "cache_write_per_million"
        case outputPerMillion = "output_per_million"
        case contextWindow = "context_window"
    }
}

public struct CostResult: Equatable {
    public var costUsd: Double
    public var cacheSavedUsd: Double
}

public final class PricingCatalog {
    public static let defaultConfigPath: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/agent-pulse/pricing.json")
    private static let legacyConfigPath: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/agy-pulse/pricing.json")

    public static let defaultRules: [(prefix: String, price: ModelPrice)] = [
        ("gemini-4-neon", ModelPrice(inputPerMillion: 2.50, cacheReadPerMillion: 0.25, cacheWritePerMillion: 2.50, outputPerMillion: 15.00, contextWindow: 1_000_000)),
        ("gemini-4-carbon", ModelPrice(inputPerMillion: 1.25, cacheReadPerMillion: 0.125, cacheWritePerMillion: 1.25, outputPerMillion: 10.00, contextWindow: 1_000_000)),
        ("gemini-4-hydrogen", ModelPrice(inputPerMillion: 0.30, cacheReadPerMillion: 0.03, cacheWritePerMillion: 0.30, outputPerMillion: 2.50, contextWindow: 1_000_000)),
        ("gemini-4-argon", ModelPrice(inputPerMillion: 2.00, cacheReadPerMillion: 0.20, cacheWritePerMillion: 2.00, outputPerMillion: 12.00, contextWindow: 1_000_000)),
        ("gemini-3.5-flash-lite", ModelPrice(inputPerMillion: 0.10, cacheReadPerMillion: 0.01, cacheWritePerMillion: 0.10, outputPerMillion: 0.40, contextWindow: 1_048_576)),
        ("gemini-3", ModelPrice(inputPerMillion: 1.25, cacheReadPerMillion: 0.125, cacheWritePerMillion: 1.25, outputPerMillion: 10.00, contextWindow: 1_000_000)),
        ("gemini-2.5-pro", ModelPrice(inputPerMillion: 1.25, cacheReadPerMillion: 0.125, cacheWritePerMillion: 1.25, outputPerMillion: 10.00, contextWindow: 1_000_000)),
        ("gemini-2.5-flash-lite", ModelPrice(inputPerMillion: 0.10, cacheReadPerMillion: 0.01, cacheWritePerMillion: 0.10, outputPerMillion: 0.40, contextWindow: 1_048_576)),
        ("gemini-2.5-flash", ModelPrice(inputPerMillion: 0.30, cacheReadPerMillion: 0.03, cacheWritePerMillion: 0.30, outputPerMillion: 2.50, contextWindow: 1_000_000)),
        ("gemini-2.0-flash", ModelPrice(inputPerMillion: 0.10, cacheReadPerMillion: 0.025, cacheWritePerMillion: 0.10, outputPerMillion: 0.40, contextWindow: 1_048_576)),
        ("gemini", ModelPrice(inputPerMillion: 1.25, cacheReadPerMillion: 0.125, cacheWritePerMillion: 1.25, outputPerMillion: 10.00, contextWindow: 1_000_000)),

        ("claude-opus", ModelPrice(inputPerMillion: 15.00, cacheReadPerMillion: 1.50, cacheWritePerMillion: 18.75, outputPerMillion: 75.00, contextWindow: 200_000)),
        ("claude-sonnet", ModelPrice(inputPerMillion: 3.00, cacheReadPerMillion: 0.30, cacheWritePerMillion: 3.75, outputPerMillion: 15.00, contextWindow: 200_000)),
        ("claude-haiku-4-5", ModelPrice(inputPerMillion: 1.00, cacheReadPerMillion: 0.10, cacheWritePerMillion: 1.25, outputPerMillion: 5.00, contextWindow: 200_000)),
        ("claude-haiku", ModelPrice(inputPerMillion: 0.80, cacheReadPerMillion: 0.08, cacheWritePerMillion: 1.00, outputPerMillion: 4.00, contextWindow: 200_000)),
        ("claude", ModelPrice(inputPerMillion: 3.00, cacheReadPerMillion: 0.30, cacheWritePerMillion: 3.75, outputPerMillion: 15.00, contextWindow: 200_000)),

        ("gpt-6", ModelPrice(inputPerMillion: 2.50, cacheReadPerMillion: 0.25, cacheWritePerMillion: 2.50, outputPerMillion: 15.00, contextWindow: 258_400)),
        ("gpt-5", ModelPrice(inputPerMillion: 1.25, cacheReadPerMillion: 0.125, cacheWritePerMillion: 1.25, outputPerMillion: 10.00, contextWindow: 256_000)),
        ("gpt-4.1-mini", ModelPrice(inputPerMillion: 0.40, cacheReadPerMillion: 0.10, cacheWritePerMillion: 0.40, outputPerMillion: 1.60, contextWindow: 1_047_576)),
        ("gpt-4.1", ModelPrice(inputPerMillion: 2.00, cacheReadPerMillion: 0.50, cacheWritePerMillion: 2.00, outputPerMillion: 8.00, contextWindow: 1_047_576)),
        ("gpt-4o", ModelPrice(inputPerMillion: 2.50, cacheReadPerMillion: 1.25, cacheWritePerMillion: 2.50, outputPerMillion: 10.00, contextWindow: 128_000)),
        ("o3", ModelPrice(inputPerMillion: 2.00, cacheReadPerMillion: 0.50, cacheWritePerMillion: 2.00, outputPerMillion: 8.00, contextWindow: 200_000)),
        ("o4-mini", ModelPrice(inputPerMillion: 1.10, cacheReadPerMillion: 0.275, cacheWritePerMillion: 1.10, outputPerMillion: 4.40, contextWindow: 200_000)),
        ("codex", ModelPrice(inputPerMillion: 2.00, cacheReadPerMillion: 0.20, cacheWritePerMillion: 2.00, outputPerMillion: 10.00, contextWindow: 256_000)),

        ("deepseek-r1", ModelPrice(inputPerMillion: 0.55, cacheReadPerMillion: 0.14, cacheWritePerMillion: 0.55, outputPerMillion: 2.19, contextWindow: 128_000)),
        ("deepseek-reasoner", ModelPrice(inputPerMillion: 0.55, cacheReadPerMillion: 0.14, cacheWritePerMillion: 0.55, outputPerMillion: 2.19, contextWindow: 128_000)),
        ("deepseek-chat", ModelPrice(inputPerMillion: 0.27, cacheReadPerMillion: 0.07, cacheWritePerMillion: 0.27, outputPerMillion: 1.10, contextWindow: 128_000)),
        ("deepseek-v3", ModelPrice(inputPerMillion: 0.27, cacheReadPerMillion: 0.07, cacheWritePerMillion: 0.27, outputPerMillion: 1.10, contextWindow: 128_000)),
        ("qwen", ModelPrice(inputPerMillion: 0.30, cacheReadPerMillion: 0.03, cacheWritePerMillion: 0.30, outputPerMillion: 1.20, contextWindow: 131_072)),
        ("grok", ModelPrice(inputPerMillion: 3.00, cacheReadPerMillion: 0.75, cacheWritePerMillion: 3.00, outputPerMillion: 15.00, contextWindow: 131_072)),
    ]

    public static let fallbackPrice = ModelPrice(
        inputPerMillion: 1.50,
        cacheReadPerMillion: 0.15,
        cacheWritePerMillion: 1.50,
        outputPerMillion: 10.00,
        contextWindow: 200_000
    )

    public let configURL: URL
    private let lock = NSLock()
    private var customOverrides: [String: ModelPrice] = [:]
    private var sortedCustomCache: [(prefixLower: String, price: ModelPrice)] = []
    private var resolvedPriceCache: [String: ModelPrice] = [:]
    private var revisionCounter: UInt64 = 1

    public var revision: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return revisionCounter
    }

    /// Lock-free single-snapshot price resolver with local memoization (0 NSLock overhead in tight loops).
    public struct FastLookup {
        private let sortedCustom: [(prefixLower: String, price: ModelPrice)]
        private var memo: [String: ModelPrice]

        fileprivate init(sortedCustom: [(prefixLower: String, price: ModelPrice)], seed: [String: ModelPrice]) {
            self.sortedCustom = sortedCustom
            self.memo = seed
        }

        public mutating func price(for model: String) -> ModelPrice {
            if let hit = memo[model] { return hit }
            let resolved = PricingCatalog.resolvePrice(model: model, sortedCustom: sortedCustom)
            memo[model] = resolved
            return resolved
        }

        public mutating func estimate(
            model: String,
            input: Int64,
            cacheRead: Int64,
            cacheWrite: Int64,
            output: Int64
        ) -> CostResult {
            let p = price(for: model)
            let invM = 1.0 / 1_000_000.0
            let inCost = Double(max(0, input)) * invM * p.inputPerMillion
            let crCost = Double(max(0, cacheRead)) * invM * p.cacheReadPerMillion
            let cwCost = Double(max(0, cacheWrite)) * invM * p.cacheWritePerMillion
            let outCost = Double(max(0, output)) * invM * p.outputPerMillion
            let saved = Double(max(0, cacheRead)) * invM * max(0.0, p.inputPerMillion - p.cacheReadPerMillion)
            return CostResult(costUsd: inCost + crCost + cwCost + outCost, cacheSavedUsd: saved)
        }
    }

    private func rebuildCachesLocked() {
        sortedCustomCache = customOverrides
            .sorted { $0.key.count > $1.key.count }
            .map { ($0.key.lowercased(), $0.value) }
        resolvedPriceCache.removeAll(keepingCapacity: true)
        revisionCounter &+= 1
    }

    private static func resolvePrice(model: String, sortedCustom: [(prefixLower: String, price: ModelPrice)]) -> ModelPrice {
        let norm = normalizeModelName(model).lowercased()
        for entry in sortedCustom {
            if norm.hasPrefix(entry.prefixLower) || norm.contains(entry.prefixLower) {
                return entry.price
            }
        }
        for (prefix, price) in defaultRules {
            if norm.hasPrefix(prefix) {
                return price
            }
        }
        return fallbackPrice
    }

    public func makeFastLookup() -> FastLookup {
        lock.lock()
        let custom = sortedCustomCache
        let seed = resolvedPriceCache
        lock.unlock()
        return FastLookup(sortedCustom: custom, seed: seed)
    }

    public init(configURL: URL? = nil) {
        let url = configURL ?? Self.defaultConfigPath
        self.configURL = url
        let fm = FileManager.default
        if configURL == nil && !fm.fileExists(atPath: url.path) && fm.fileExists(atPath: Self.legacyConfigPath.path) {
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.copyItem(at: Self.legacyConfigPath, to: url)
        }
        reload()
    }

    public func reload() {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? Data(contentsOf: configURL),
           let decoded = try? JSONDecoder().decode([String: ModelPrice].self, from: data) {
            self.customOverrides = decoded
        } else {
            self.customOverrides = [:]
        }
        rebuildCachesLocked()
    }

    public func allEffectiveRules() -> [PricingRuleRow] {
        lock.lock()
        let overrides = customOverrides
        lock.unlock()

        var seen: Set<String> = []
        var rows: [PricingRuleRow] = []
        for (prefix, defPrice) in Self.defaultRules {
            seen.insert(prefix)
            rows.append(PricingRuleRow(prefix: prefix, price: overrides[prefix] ?? defPrice))
        }
        for (prefix, price) in overrides.sorted(by: { $0.key < $1.key }) where !seen.contains(prefix) {
            rows.append(PricingRuleRow(prefix: prefix, price: price))
        }
        return rows
    }

    public func currentOverrides() -> [String: ModelPrice] {
        lock.lock()
        defer { lock.unlock() }
        return customOverrides
    }

    public func saveOverrides(_ rules: [String: ModelPrice]) {
        lock.lock()
        self.customOverrides = rules
        rebuildCachesLocked()
        lock.unlock()

        let fm = FileManager.default
        try? fm.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(rules) {
            try? data.write(to: configURL, options: .atomic)
        }
    }

    public func resetToDefaults() {
        lock.lock()
        self.customOverrides = [:]
        rebuildCachesLocked()
        lock.unlock()
        try? FileManager.default.removeItem(at: configURL)
    }

    public static func normalizeModelName(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = [
            "openrouter/", "google/models/", "models/", "google-ai-ultra/", "google-ai-pro/",
            "google-vertex/", "google/", "anthropic/", "openai/", "x-ai/", "deepseek/",
            "qwen/", "amazon-bedrock/", "bedrock/", "github-copilot/",
        ]
        var changed = true
        while changed {
            changed = false
            for prefix in prefixes {
                if s.hasPrefix(prefix) {
                    s = String(s.dropFirst(prefix.count))
                    changed = true
                }
            }
        }
        return s.isEmpty ? "unknown" : s
    }

    public func price(for model: String) -> ModelPrice {
        lock.lock()
        if let hit = resolvedPriceCache[model] {
            lock.unlock()
            return hit
        }
        let custom = sortedCustomCache
        lock.unlock()

        let resolved = Self.resolvePrice(model: model, sortedCustom: custom)
        lock.lock()
        if resolvedPriceCache.count < 512 {
            resolvedPriceCache[model] = resolved
        }
        lock.unlock()
        return resolved
    }

    public func estimate(
        model: String,
        input: Int64,
        cacheRead: Int64,
        cacheWrite: Int64,
        output: Int64
    ) -> CostResult {
        let p = price(for: model)
        let m = 1_000_000.0
        let inCost = Double(max(0, input)) / m * p.inputPerMillion
        let crCost = Double(max(0, cacheRead)) / m * p.cacheReadPerMillion
        let cwCost = Double(max(0, cacheWrite)) / m * p.cacheWritePerMillion
        let outCost = Double(max(0, output)) / m * p.outputPerMillion
        let saved = Double(max(0, cacheRead)) / m * max(0.0, p.inputPerMillion - p.cacheReadPerMillion)
        return CostResult(costUsd: inCost + crCost + cwCost + outCost, cacheSavedUsd: saved)
    }
}
