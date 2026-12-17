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
        ("gemini-2.5-flash", ModelPrice(inputPerMillion: 0.30, cacheReadPerMillion: 0.03, cacheWritePerMillion: 0.30, outputPerMillion: 2.50, contextWindow: 1_000_000)),
        ("gemini", ModelPrice(inputPerMillion: 1.25, cacheReadPerMillion: 0.125, cacheWritePerMillion: 1.25, outputPerMillion: 10.00, contextWindow: 1_000_000)),

        ("claude-opus", ModelPrice(inputPerMillion: 15.00, cacheReadPerMillion: 1.50, cacheWritePerMillion: 18.75, outputPerMillion: 75.00, contextWindow: 200_000)),
        ("claude-sonnet", ModelPrice(inputPerMillion: 3.00, cacheReadPerMillion: 0.30, cacheWritePerMillion: 3.75, outputPerMillion: 15.00, contextWindow: 200_000)),
        ("claude-haiku", ModelPrice(inputPerMillion: 0.80, cacheReadPerMillion: 0.08, cacheWritePerMillion: 1.00, outputPerMillion: 4.00, contextWindow: 200_000)),
        ("claude", ModelPrice(inputPerMillion: 3.00, cacheReadPerMillion: 0.30, cacheWritePerMillion: 3.75, outputPerMillion: 15.00, contextWindow: 200_000)),

        ("gpt-6", ModelPrice(inputPerMillion: 2.50, cacheReadPerMillion: 0.25, cacheWritePerMillion: 2.50, outputPerMillion: 15.00, contextWindow: 258_400)),
        ("gpt-5", ModelPrice(inputPerMillion: 1.25, cacheReadPerMillion: 0.125, cacheWritePerMillion: 1.25, outputPerMillion: 10.00, contextWindow: 256_000)),
        ("o3", ModelPrice(inputPerMillion: 2.00, cacheReadPerMillion: 0.50, cacheWritePerMillion: 2.00, outputPerMillion: 8.00, contextWindow: 200_000)),
        ("o4-mini", ModelPrice(inputPerMillion: 1.10, cacheReadPerMillion: 0.275, cacheWritePerMillion: 1.10, outputPerMillion: 4.40, contextWindow: 200_000)),
        ("codex", ModelPrice(inputPerMillion: 2.00, cacheReadPerMillion: 0.20, cacheWritePerMillion: 2.00, outputPerMillion: 10.00, contextWindow: 256_000)),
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

    public func saveOverrides(_ rules: [String: ModelPrice]) {
        lock.lock()
        self.customOverrides = rules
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
        lock.unlock()
        try? FileManager.default.removeItem(at: configURL)
    }

    public static func normalizeModelName(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["google/models/", "models/", "google-ai-ultra/", "google-ai-pro/", "google/", "anthropic/", "openai/"] {
            if s.hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count))
            }
        }
        return s.isEmpty ? "unknown" : s
    }

    public func price(for model: String) -> ModelPrice {
        let norm = Self.normalizeModelName(model).lowercased()
        lock.lock()
        let overrides = customOverrides
        lock.unlock()

        let sortedCustom = overrides.sorted { $0.key.count > $1.key.count }
        for (prefix, price) in sortedCustom {
            if norm.hasPrefix(prefix.lowercased()) || norm.contains(prefix.lowercased()) {
                return price
            }
        }
        for (prefix, price) in Self.defaultRules {
            if norm.hasPrefix(prefix) {
                return price
            }
        }
        return Self.fallbackPrice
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
