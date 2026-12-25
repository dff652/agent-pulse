import Foundation

/// Interned, pure-POD in-memory working set for recent telemetry turns (default last 8 days).
/// Zero per-turn heap Strings or `[UInt16]` arrays: flat 96-byte POD struct + shared interned pools
/// (~2.5 MB total for 25K turns with ~10 malloc nodes vs ~100 MB / 400K nodes previously).
final class CompactHotStore {
    struct DedupKeyID: Hashable {
        var a: UInt32 // cidId for agy/codex; 0 for custom
        var b: UInt64 // high 8 bits = kind (0=agy, 1=codex, 2=custom), low 56 bits = step or customId
    }

    struct CompactTurn {
        var cidId: UInt32
        var stepIndex: Int32
        var modelId: UInt16
        var projectId: UInt16
        var toolCount: UInt16
        var sourceIdx: UInt8
        var flags: UInt8          // bit0: ctxWin, bit1: dur, bit2: ttft, bit3: decode, bits4..5: dedupKind (0=agy,1=codex,2=custom)
        var toolOffset: UInt32
        var customDedupId: UInt32
        var timestamp: Double
        var inputTokens: Int64
        var cacheReadTokens: Int64
        var cacheWriteTokens: Int64
        var outputTokens: Int64
        var reasoningTokens: Int64
        var contextWindow: Int64
        var durationSec: Float
        var ttftSec: Float
        var decodeSec: Float
    }

    struct SessionMeta {
        var cid: String
        var title: String
        var isProbeTitle: Bool
    }

    private static let allSources = AgentSource.allCases
    private static let sourceToIdx: [AgentSource: UInt8] = {
        var m: [AgentSource: UInt8] = [:]
        for (i, s) in allSources.enumerated() { m[s] = UInt8(i) }
        return m
    }()

    private var turns: [CompactTurn] = []
    private var keyToIndex: [DedupKeyID: Int] = [:]

    // Flat contiguous tool-ID pool (1 allocation total instead of 22K per-turn `[UInt16]` arrays!)
    private var toolPool: [UInt16] = []

    // Interned string pools (O(sessions + models + projects + tools), ~40-150 KB total)
    private var sessions: [SessionMeta] = []
    private var cidToId: [String: UInt32] = [:]
    private var models: [String] = []
    private var modelToId: [String: UInt16] = [:]
    private var projects: [String] = []
    private var projectIsProbe: [Bool] = []
    private var projectToId: [String: UInt16] = [:]
    private var tools: [String] = []
    private var toolToId: [String: UInt16] = [:]
    // Only non-agy/non-codex custom dedup keys (typically ~3% of turns)
    private var customDedupKeys: [String] = []
    private var customDedupKeyToId: [String: UInt32] = [:]

    private(set) var maxTimestamp: TimeInterval = 0

    var count: Int { turns.count }

    func reserveCapacity(_ expectedTurns: Int) {
        guard expectedTurns > 0 else { return }
        turns.reserveCapacity(expectedTurns)
        keyToIndex.reserveCapacity(expectedTurns)
        toolPool.reserveCapacity(expectedTurns * 2)
    }

    private func internSession(cid: String, title: String) -> UInt32 {
        if let id = cidToId[cid] {
            let idx = Int(id)
            if !title.isEmpty && sessions[idx].title != title {
                sessions[idx].title = title
                sessions[idx].isProbeTitle = Self.isProbeSingle(title)
            }
            return id
        }
        let id = UInt32(sessions.count)
        sessions.append(SessionMeta(
            cid: cid,
            title: title,
            isProbeTitle: Self.isProbeSingle(title)
        ))
        cidToId[cid] = id
        return id
    }

    private func internProject(_ project: String) -> UInt16 {
        if let id = projectToId[project] { return id }
        let id = UInt16(min(projects.count, Int(UInt16.max)))
        if projects.count < Int(UInt16.max) {
            projects.append(project)
            projectIsProbe.append(Self.isProbeSingle(project))
            projectToId[project] = id
        }
        return id
    }

    private func internModel(_ model: String) -> UInt16 {
        if let id = modelToId[model] { return id }
        let id = UInt16(min(models.count, Int(UInt16.max)))
        if models.count < Int(UInt16.max) {
            models.append(model)
            modelToId[model] = id
        }
        return id
    }

    private func appendToolsToPool(_ names: [String]) -> (offset: UInt32, count: UInt16) {
        guard !names.isEmpty else { return (0, 0) }
        let start = UInt32(toolPool.count)
        let capped = min(names.count, Int(UInt16.max))
        for i in 0..<capped {
            let name = names[i]
            if let id = toolToId[name] {
                toolPool.append(id)
            } else if tools.count < Int(UInt16.max) {
                let id = UInt16(tools.count)
                tools.append(name)
                toolToId[name] = id
                toolPool.append(id)
            }
        }
        return (start, UInt16(toolPool.count - Int(start)))
    }

    private static func isProbeSingle(_ text: String) -> Bool {
        text.count >= 9 && text.prefix(9).lowercased() == "ap-probe-"
    }

    /// Zero-allocation check if `dedupKey` matches standard `"agy:<cid>:<step>"` (0) or `"codex:<cid>:<step>"` (1).
    private static func standardDedupKind(_ key: String, cid: String, step: Int32) -> UInt8? {
        guard step >= 0 else { return nil }
        let prefixKind: UInt8
        let prefixLen: Int
        if key.hasPrefix("agy:") {
            prefixKind = 0
            prefixLen = 4
        } else if key.hasPrefix("codex:") {
            prefixKind = 1
            prefixLen = 6
        } else {
            return nil
        }
        let kUtf8 = key.utf8
        let cUtf8 = cid.utf8
        // Minimum length: prefix + cid + ":" + 1 digit
        guard kUtf8.count > prefixLen + cUtf8.count + 1 else { return nil }
        var ki = kUtf8.index(kUtf8.startIndex, offsetBy: prefixLen)
        for cb in cUtf8 {
            if kUtf8[ki] != cb { return nil }
            ki = kUtf8.index(after: ki)
        }
        guard kUtf8[ki] == 58 else { return nil } // ':'
        ki = kUtf8.index(after: ki)
        guard ki < kUtf8.endIndex else { return nil }
        // Parse decimal step without allocation
        var parsed: Int64 = 0
        var digits = 0
        while ki < kUtf8.endIndex {
            let b = kUtf8[ki]
            guard b >= 48 && b <= 57 else { return nil }
            if digits == 1 && parsed == 0 { return nil } // reject leading zero like "01"
            parsed = parsed * 10 + Int64(b - 48)
            if parsed > Int64(Int32.max) { return nil }
            digits += 1
            ki = kUtf8.index(after: ki)
        }
        return (digits > 0 && Int32(parsed) == step) ? prefixKind : nil
    }

    private func makeDedupKeyID(for rec: TurnRecord, cidId: UInt32, step32: Int32) -> (keyId: DedupKeyID, kind: UInt8, customId: UInt32) {
        if let kind = Self.standardDedupKind(rec.dedupKey, cid: rec.conversationId, step: step32) {
            let b = (UInt64(kind) << 56) | UInt64(UInt32(bitPattern: step32))
            return (DedupKeyID(a: cidId, b: b), kind, 0)
        }
        let customId: UInt32
        if let existing = customDedupKeyToId[rec.dedupKey] {
            customId = existing
        } else {
            customId = UInt32(customDedupKeys.count)
            customDedupKeys.append(rec.dedupKey)
            customDedupKeyToId[rec.dedupKey] = customId
        }
        return (DedupKeyID(a: 0, b: (UInt64(2) << 56) | UInt64(customId)), 2, customId)
    }

    private func lookupIndex(forDedupKey key: String) -> Int? {
        if key.hasPrefix("agy:") || key.hasPrefix("codex:") {
            let isAgy = key.hasPrefix("agy:")
            let kind: UInt64 = isAgy ? 0 : 1
            let startIdx = key.index(key.startIndex, offsetBy: isAgy ? 4 : 6)
            if let lastColon = key.lastIndex(of: ":"), lastColon > startIdx {
                let cidStr = String(key[startIdx..<lastColon])
                let stepSlice = key[key.index(after: lastColon)...]
                if let cidId = cidToId[cidStr], let step = Int32(stepSlice), step >= 0 {
                    let kid = DedupKeyID(a: cidId, b: (kind << 56) | UInt64(UInt32(bitPattern: step)))
                    if let idx = keyToIndex[kid] { return idx }
                }
            }
        }
        if let customId = customDedupKeyToId[key] {
            return keyToIndex[DedupKeyID(a: 0, b: (UInt64(2) << 56) | UInt64(customId))]
        }
        return nil
    }

    func upsert(_ rec: TurnRecord) {
        let cidId = internSession(cid: rec.conversationId, title: rec.title)
        let modelId = internModel(rec.model)
        let projectId = internProject(rec.project)
        let srcIdx = Self.sourceToIdx[rec.source] ?? 0
        let step32 = Int32(clamping: rec.stepIndex)
        let dkInfo = makeDedupKeyID(for: rec, cidId: cidId, step32: step32)

        var flags: UInt8 = (dkInfo.kind & 3) << 4
        if rec.contextWindow != nil { flags |= 1 }
        if rec.durationSec != nil { flags |= 2 }
        if rec.ttftSec != nil { flags |= 4 }
        if rec.decodeSec != nil { flags |= 8 }
        let (toolOffset, toolCount) = appendToolsToPool(rec.toolNames)

        let ct = CompactTurn(
            cidId: cidId,
            stepIndex: step32,
            modelId: modelId,
            projectId: projectId,
            toolCount: toolCount,
            sourceIdx: srcIdx,
            flags: flags,
            toolOffset: toolOffset,
            customDedupId: dkInfo.customId,
            timestamp: rec.timestamp,
            inputTokens: rec.inputTokens,
            cacheReadTokens: rec.cacheReadTokens,
            cacheWriteTokens: rec.cacheWriteTokens,
            outputTokens: rec.outputTokens,
            reasoningTokens: rec.reasoningTokens,
            contextWindow: rec.contextWindow ?? 0,
            durationSec: Float(rec.durationSec ?? 0),
            ttftSec: Float(rec.ttftSec ?? 0),
            decodeSec: Float(rec.decodeSec ?? 0)
        )
        if rec.timestamp > maxTimestamp { maxTimestamp = rec.timestamp }
        if let existingIdx = keyToIndex[dkInfo.keyId] {
            turns[existingIdx] = ct
        } else {
            keyToIndex[dkInfo.keyId] = turns.count
            turns.append(ct)
        }
    }

    func timestamp(forDedupKey key: String) -> TimeInterval? {
        guard let idx = lookupIndex(forDedupKey: key) else { return nil }
        return turns[idx].timestamp
    }

    @discardableResult
    func updateTiming(dedupKey: String, dur: Double, ttft: Double?, decode: Double?, reasoning: Int64?) -> Bool {
        guard let idx = lookupIndex(forDedupKey: dedupKey) else { return false }
        var ct = turns[idx]
        let fDur = Float(dur)
        let fTtft = Float(ttft ?? 0)
        let fDec = Float(decode ?? 0)
        var newFlags = ct.flags | 2
        if ttft != nil { newFlags |= 4 } else { newFlags &= ~4 }
        if decode != nil { newFlags |= 8 } else { newFlags &= ~8 }
        var changed = (ct.flags != newFlags || ct.durationSec != fDur || ct.ttftSec != fTtft || ct.decodeSec != fDec)
        ct.flags = newFlags
        ct.durationSec = fDur
        ct.ttftSec = fTtft
        ct.decodeSec = fDec
        if let r = reasoning, r > 0, ct.reasoningTokens == 0 {
            ct.reasoningTokens = min(r, max(0, ct.outputTokens))
            changed = true
        }
        if changed {
            turns[idx] = ct
        }
        return changed
    }

    @discardableResult
    func updateReasoningIfMissing(dedupKey: String, reasoning: Int64) -> Bool {
        guard reasoning > 0, let idx = lookupIndex(forDedupKey: dedupKey), turns[idx].reasoningTokens == 0 else { return false }
        turns[idx].reasoningTokens = min(reasoning, max(0, turns[idx].outputTokens))
        return true
    }

    /// Backfills session title and per-turn project for AGY sessions whose workspace metadata arrived later.
    func backfillSessionMeta(cid: String, title: String, project: String) {
        guard let id = cidToId[cid] else { return }
        let idx = Int(id)
        if sessions[idx].title != title {
            sessions[idx].title = title
            sessions[idx].isProbeTitle = Self.isProbeSingle(title)
        }
        let pid = internProject(project)
        for i in turns.indices where turns[i].cidId == id && turns[i].projectId != pid {
            turns[i].projectId = pid
        }
    }

    @discardableResult
    func backfillPiOrcaSource(cids: Set<String>) -> Int {
        guard !cids.isEmpty,
              let piIdx = Self.sourceToIdx[.pi],
              let piOrcaIdx = Self.sourceToIdx[.piOrca] else { return 0 }
        var targetIds: Set<UInt32> = []
        for cid in cids {
            if let id = cidToId[cid] { targetIds.insert(id) }
        }
        guard !targetIds.isEmpty else { return 0 }
        var updated = 0
        for i in turns.indices where turns[i].sourceIdx == piIdx && targetIds.contains(turns[i].cidId) {
            turns[i].sourceIdx = piOrcaIdx
            updated += 1
        }
        return updated
    }

    func materialize(_ ct: CompactTurn, includeDedupKey: Bool = true) -> TurnRecord {
        let sess = sessions[Int(ct.cidId)]
        let src = Self.allSources[Int(ct.sourceIdx)]
        let mdl = models[Int(ct.modelId)]
        let proj = projects[Int(ct.projectId)]
        var tNames: [String] = []
        if ct.toolCount > 0 {
            let start = Int(ct.toolOffset)
            let end = min(toolPool.count, start + Int(ct.toolCount))
            if end > start {
                tNames.reserveCapacity(end - start)
                for i in start..<end {
                    tNames.append(tools[Int(toolPool[i])])
                }
            }
        }
        let dk: String
        if includeDedupKey {
            let dkKind = (ct.flags >> 4) & 3
            switch dkKind {
            case 0: dk = "agy:\(sess.cid):\(ct.stepIndex)"
            case 1: dk = "codex:\(sess.cid):\(ct.stepIndex)"
            default: dk = customDedupKeys[Int(ct.customDedupId)]
            }
        } else {
            dk = ""
        }
        return TurnRecord(
            dedupKey: dk,
            conversationId: sess.cid,
            stepIndex: Int(ct.stepIndex),
            timestamp: ct.timestamp,
            source: src,
            model: mdl,
            project: proj,
            title: sess.title,
            inputTokens: ct.inputTokens,
            cacheReadTokens: ct.cacheReadTokens,
            cacheWriteTokens: ct.cacheWriteTokens,
            outputTokens: ct.outputTokens,
            reasoningTokens: ct.reasoningTokens,
            toolNames: tNames,
            contextWindow: (ct.flags & 1) != 0 ? ct.contextWindow : nil,
            durationSec: (ct.flags & 2) != 0 ? Double(ct.durationSec) : nil,
            ttftSec: (ct.flags & 4) != 0 ? Double(ct.ttftSec) : nil,
            decodeSec: (ct.flags & 8) != 0 ? Double(ct.decodeSec) : nil
        )
    }

    /// Zero-allocation iterator over compact POD turns for billing windows, heatmap & monthly budget
    /// without materializing `TurnRecord` structs, `dedupKey` Strings, or `[String]` tool arrays.
    func forEachCompactTurn(
        minTs: TimeInterval? = nil,
        excludeProbes: Bool,
        excludedProbeIds: Set<String>,
        body: (CompactTurn, AgentSource, String, String, String) -> Void
    ) {
        for ct in turns {
            if let m = minTs, ct.timestamp < m { continue }
            let sess = sessions[Int(ct.cidId)]
            if excludeProbes {
                if sess.isProbeTitle || projectIsProbe[Int(ct.projectId)] || excludedProbeIds.contains(sess.cid) { continue }
            }
            body(ct, Self.allSources[Int(ct.sourceIdx)], sess.cid, models[Int(ct.modelId)], projects[Int(ct.projectId)])
        }
    }

    /// Exports materialized turns matching optional time bounds and probe exclusion.
    func exportTurns(
        minTs: TimeInterval? = nil,
        maxTs: TimeInterval? = nil,
        excludeProbes: Bool,
        excludedProbeIds: Set<String>,
        includeDedupKey: Bool = true
    ) -> [TurnRecord] {
        var out: [TurnRecord] = []
        if minTs == nil && maxTs == nil { out.reserveCapacity(turns.count) }
        for ct in turns {
            if let m = minTs, ct.timestamp < m { continue }
            if let mx = maxTs, ct.timestamp >= mx { continue }
            if excludeProbes {
                let sess = sessions[Int(ct.cidId)]
                if sess.isProbeTitle || projectIsProbe[Int(ct.projectId)] || excludedProbeIds.contains(sess.cid) { continue }
            }
            out.append(materialize(ct, includeDedupKey: includeDedupKey))
        }
        return out
    }

    /// Ultra-fast zero-materialization check whether any turn exists within recent window (e.g. last 5m).
    func hasTurnSince(_ cutoffTs: TimeInterval) -> Bool {
        if maxTimestamp < cutoffTs { return false }
        for ct in turns where ct.timestamp >= cutoffTs {
            return true
        }
        return false
    }

    /// Drops turns older than `cutoff` and compacts `toolPool` to keep RAM strictly O(hot window).
    func pruneOlderThan(_ cutoff: TimeInterval) {
        var staleCount = 0
        for ct in turns where ct.timestamp < cutoff { staleCount += 1 }
        guard staleCount > max(256, turns.count / 5) else { return }

        var kept: [CompactTurn] = []
        kept.reserveCapacity(turns.count - staleCount)
        var newIndex: [DedupKeyID: Int] = [:]
        newIndex.reserveCapacity(turns.count - staleCount)
        var newToolPool: [UInt16] = []
        newToolPool.reserveCapacity(toolPool.count)
        var newMax: TimeInterval = 0
        for var ct in turns where ct.timestamp >= cutoff {
            if ct.toolCount > 0 {
                let oldStart = Int(ct.toolOffset)
                let oldEnd = min(toolPool.count, oldStart + Int(ct.toolCount))
                ct.toolOffset = UInt32(newToolPool.count)
                if oldEnd > oldStart {
                    newToolPool.append(contentsOf: toolPool[oldStart..<oldEnd])
                }
                ct.toolCount = UInt16(newToolPool.count - Int(ct.toolOffset))
            }
            let dkKind = UInt64((ct.flags >> 4) & 3)
            let kid: DedupKeyID
            if dkKind < 2 {
                kid = DedupKeyID(a: ct.cidId, b: (dkKind << 56) | UInt64(UInt32(bitPattern: ct.stepIndex)))
            } else {
                kid = DedupKeyID(a: 0, b: (UInt64(2) << 56) | UInt64(ct.customDedupId))
            }
            newIndex[kid] = kept.count
            kept.append(ct)
            if ct.timestamp > newMax { newMax = ct.timestamp }
        }
        turns = kept
        keyToIndex = newIndex
        toolPool = newToolPool
        maxTimestamp = newMax
    }
}

/// DST-accurate, zero-allocation local-day & local-hour bucketer using precomputed local-midnight boundaries.
/// Eliminates hundreds of thousands of `DateFormatter.string(from:)` ICU calls inside hot aggregation loops.
struct FastDayBucketer {
    private let starts: [TimeInterval]
    private let dayKeys: [String]
    private let endTs: TimeInterval

    init(from startDay: Date, through endDayInclusive: Date, calendar cal: Calendar) {
        var sList: [TimeInterval] = []
        var kList: [String] = []
        var cur = cal.startOfDay(for: startDay)
        let endMidnight = cal.startOfDay(for: endDayInclusive)
        var guardDays = 0
        while cur <= endMidnight && guardDays < 450 {
            let ts = cur.timeIntervalSince1970
            sList.append(ts)
            kList.append(FastTimeFormat.localDate(ts + 1.0))
            guard let next = cal.date(byAdding: .day, value: 1, to: cur) else { break }
            cur = next
            guardDays += 1
        }
        self.starts = sList
        self.dayKeys = kList
        self.endTs = cur.timeIntervalSince1970
    }

    /// Returns `(dayKey, hourIndex 0..23)` via O(log N) binary search with 0 ICU calls.
    func bucket(for ts: TimeInterval) -> (dayKey: String, hour: Int) {
        guard !starts.isEmpty, ts >= starts[0], ts < endTs else {
            return (FastTimeFormat.localDate(ts), FastTimeFormat.localHour(ts))
        }
        var lo = 0
        var hi = starts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) >> 1
            if starts[mid] <= ts {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        let dayLen = (lo + 1 < starts.count ? starts[lo + 1] : endTs) - starts[lo]
        let hour = (dayLen == 86400.0)
            ? min(23, max(0, Int((ts - starts[lo]) / 3600.0)))
            : FastTimeFormat.localHour(ts)
        return (dayKeys[lo], hour)
    }

    func dayKey(for ts: TimeInterval) -> String {
        guard !starts.isEmpty, ts >= starts[0], ts < endTs else {
            return FastTimeFormat.localDate(ts)
        }
        var lo = 0
        var hi = starts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) >> 1
            if starts[mid] <= ts {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        return dayKeys[lo]
    }
}
