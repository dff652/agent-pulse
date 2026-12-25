import CoreServices
import Darwin
import Foundation
import SQLite3

public struct TelemetryPaths {
    public var agyAppRoot: URL
    public var agyCliRoot: URL
    public var agyIdeRoot: URL
    public var orcaSessionsRoot: URL
    public var orcaDomainDbURL: URL
    public var claudeProjectsRoot: URL
    public var codexSessionsRoot: URL
    public var piAgentRoot: URL
    public var geminiCliTmpRoot: URL
    public var geminiCliProjectsFile: URL
    public var openCodeDataRoot: URL
    public var clineTaskRoots: [URL]

    public static func defaultHome(_ home: URL = FileManager.default.homeDirectoryForCurrentUser) -> TelemetryPaths {
        let isRealHome = home.standardizedFileURL == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let openCodeRoot: URL = {
            if isRealHome,
               let xdg = ProcessInfo.processInfo.environment["XDG_DATA_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !xdg.isEmpty {
                return URL(fileURLWithPath: xdg).appendingPathComponent("opencode")
            }
            return home.appendingPathComponent(".local/share/opencode")
        }()
        let clineRoots: [URL] = [
            home.appendingPathComponent("Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev/tasks"),
            home.appendingPathComponent("Library/Application Support/Code - Insiders/User/globalStorage/saoudrizwan.claude-dev/tasks"),
            home.appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/saoudrizwan.claude-dev/tasks"),
            home.appendingPathComponent("Library/Application Support/Windsurf/User/globalStorage/saoudrizwan.claude-dev/tasks"),
            home.appendingPathComponent("Library/Application Support/Antigravity/User/globalStorage/saoudrizwan.claude-dev/tasks"),
            home.appendingPathComponent(".cline/data/tasks"),
        ]
        return TelemetryPaths(
            agyAppRoot: home.appendingPathComponent(".gemini/antigravity"),
            agyCliRoot: home.appendingPathComponent(".gemini/antigravity-cli"),
            agyIdeRoot: home.appendingPathComponent(".gemini/antigravity-ide"),
            orcaSessionsRoot: home.appendingPathComponent("Library/Application Support/orca/agy-sessions"),
            orcaDomainDbURL: home.appendingPathComponent("Library/Application Support/orca/agent-session-domain.db"),
            claudeProjectsRoot: home.appendingPathComponent(".claude/projects"),
            codexSessionsRoot: home.appendingPathComponent(".codex/sessions"),
            piAgentRoot: home.appendingPathComponent(".pi/agent"),
            geminiCliTmpRoot: home.appendingPathComponent(".gemini/tmp"),
            geminiCliProjectsFile: home.appendingPathComponent(".gemini/projects.json"),
            openCodeDataRoot: openCodeRoot,
            clineTaskRoots: clineRoots
        )
    }

    public func existingWatchDirectories() -> [String] {
        let fm = FileManager.default
        var candidates: [URL] = [
            agyAppRoot.appendingPathComponent("brain"),
            agyAppRoot.appendingPathComponent("conversations"),
            agyCliRoot.appendingPathComponent("brain"),
            agyCliRoot.appendingPathComponent("conversations"),
            agyIdeRoot.appendingPathComponent("brain"),
            agyIdeRoot.appendingPathComponent("conversations"),
            orcaSessionsRoot,
            claudeProjectsRoot,
            codexSessionsRoot,
            piAgentRoot.appendingPathComponent("sessions"),
            geminiCliTmpRoot,
            openCodeDataRoot,
        ]
        candidates.append(contentsOf: clineTaskRoots)
        return candidates.filter { fm.fileExists(atPath: $0.path) }.map { $0.path }
    }
}

/// Thread-safe incremental multi-agent telemetry store with macOS FSEvents live watching.
public final class TelemetryStore {
    public let paths: TelemetryPaths
    public let pricing: PricingCatalog
    public let settingsStore: SettingsStore
    public let bridgeStore: BridgeStore
    public let verifyStore: VerifyStore

    private let lock = NSLock()
    private let indexDB: TelemetryIndexDB
    private let hotStore = CompactHotStore()
    private var hotWindowCutoff: TimeInterval = Date().timeIntervalSince1970 - 8.0 * 86400.0
    public private(set) var hasWarmIndex: Bool = false
    private var historicalWriteRevision: UInt64 = 1

    // Cached historical (< hotWindowCutoff) aggregates for 16-week heatmap & monthly budget
    private struct HistoricalAggCacheKey: Equatable {
        var histRev: UInt64
        var pricingRev: UInt64
        var sourceFilter: String
        var hostFilter: String
        var excludeProbes: Bool
        var excludedIdsCount: Int
        var gridStartDay: String
        var monthStartDay: String
        var upperExclusiveSec: Int64
    }
    private struct HistoricalAggCacheValue {
        var dayTotals: [String: (total: Int64, reqs: Int, cost: Double, reasoning: Int64)]
        var monthCostUsd: Double
    }
    private var histAggCacheKey: HistoricalAggCacheKey? = nil
    private var histAggCacheVal: HistoricalAggCacheValue? = nil

    private var fileCursors: [String: FileCursor] = [:]
    private var dbMeta: [String: (title: String, project: String)] = [:]
    private var dbMtimes: [String: TimeInterval] = [:]
    // Ephemeral unmatched step timings ONLY for steps not yet seen in transcript.jsonl (immediately evicted on match)
    private var unmatchedStepTimings: [String: StepTiming] = [:]
    private var convDbMtimes: [String: TimeInterval] = [:]
    private var convDbMaxIdx: [String: Int] = [:]
    private var convDbPendingIdxs: [String: Set<Int>] = [:]
    private var piModelContextWindows: [String: Int64] = [:]
    private var piModelsStoreMtime: TimeInterval = 0
    private var orcaDomainDbMtime: TimeInterval = 0
    private var orcaPiSessionPaths: Set<String> = []
    private var jsonFileSignatures: [String: (mtime: TimeInterval, size: UInt64)] = [:]
    private var geminiProjectsMtime: TimeInterval = 0
    private var geminiProjectMap: [String: String] = [:]
    private var openCodeDbMtime: TimeInterval = 0
    private var orcaSessionDirCount: Int = 0
    private var lastScanDurationMs: Int = 0
    private var lastBridgeSignature: String = ""
    private var latestCodexRateLimit: CodexRateLimitSnapshot? = nil

    // Live watching (true path-targeted FSEvents + activity-gated decay timer + 60s safety sweep)
    private var fsStream: FSEventStreamRef?
    private let watchQueue = DispatchQueue(label: "io.agentpulse.fsevents", qos: .utility, autoreleaseFrequency: .workItem)
    private var onChangeCallback: (() -> Void)?
    private var decayTimer: DispatchSourceTimer?
    private var reconcileTimer: DispatchSourceTimer?
    private var wasActiveOnLastTick: Bool = false
    private var lastDiscoveryAt: TimeInterval = 0

    public init(
        paths: TelemetryPaths = .defaultHome(),
        pricing: PricingCatalog = PricingCatalog(),
        settingsStore: SettingsStore = SettingsStore(),
        bridgeStore: BridgeStore = BridgeStore(),
        verifyStore: VerifyStore = VerifyStore(),
        indexDbURL: URL? = nil
    ) {
        self.paths = paths
        self.pricing = pricing
        self.settingsStore = settingsStore
        self.bridgeStore = bridgeStore
        self.verifyStore = verifyStore

        let resolvedIndexURL = indexDbURL ?? paths.agyAppRoot
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".cache/agent-pulse/index-v1.sqlite")
        self.indexDB = TelemetryIndexDB(dbURL: resolvedIndexURL)

        // Hydrate cursors & last-8-days compact hot set via streaming SQLite read (zero 35MB [TurnRecord] burst!)
        autoreleasepool {
            let persisted = self.indexDB.loadPersistedState()
            self.fileCursors = persisted.fileCursors
            self.convDbMtimes = persisted.convDbMtimes
            self.convDbMaxIdx = persisted.convDbMaxIdx
            self.jsonFileSignatures = persisted.jsonFileSignatures
            self.dbMtimes = persisted.dbMtimes
            self.dbMeta = persisted.dbMeta
            self.openCodeDbMtime = persisted.openCodeDbMtime
            self.orcaDomainDbMtime = persisted.orcaDomainDbMtime
            self.piModelsStoreMtime = persisted.piModelsStoreMtime
            self.geminiProjectsMtime = persisted.geminiProjectsMtime
            self.latestCodexRateLimit = persisted.latestCodexRateLimit

            let expectedHot = self.indexDB.countTurns(startTs: self.hotWindowCutoff)
            self.hotStore.reserveCapacity(expectedHot)
            self.indexDB.streamTurns(startTs: self.hotWindowCutoff, endTs: nil) { rec in
                self.hotStore.upsert(rec)
            }
            self.hasWarmIndex = !self.fileCursors.isEmpty || expectedHot > 0
            self.indexDB.releaseMemory()
        }
    }

    /// Returns idle SQLite page caches and empty macOS malloc magazines back to the OS kernel.
    public func releaseTransientMemory() {
        lock.lock()
        indexDB.releaseMemory()
        lock.unlock()
        malloc_zone_pressure_relief(nil, 0)
    }

    deinit {
        stopWatching()
    }

    // MARK: - Incremental Scan

    @discardableResult
    public func refreshIncremental(minMtime: TimeInterval? = nil) -> Int {
        return autoreleasepool {
            refreshIncrementalBody(minMtime: minMtime)
        }
    }

    private func refreshIncrementalBody(minMtime: TimeInterval? = nil) -> Int {
        let t0 = Date()
        var newlyDiscoveredFiles: [(path: String, source: AgentSource, cid: String, convDbPath: String?)] = []
        var dbsToCheck: [URL] = []
        var orcaDirs = 0

        let fm = FileManager.default

        // 1. Discover Antigravity standard roots
        for (source, root) in [
            (AgentSource.agyApp, paths.agyAppRoot),
            (AgentSource.agyCli, paths.agyCliRoot),
            (AgentSource.agyIde, paths.agyIdeRoot),
        ] {
            let db = root.appendingPathComponent("conversation_summaries.db")
            if fm.fileExists(atPath: db.path) { dbsToCheck.append(db) }
            let brain = root.appendingPathComponent("brain")
            let convsDir = root.appendingPathComponent("conversations")
            if let children = try? fm.contentsOfDirectory(at: brain, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                for convDir in children {
                    let cid = convDir.lastPathComponent
                    let tpath = convDir.appendingPathComponent(".system_generated/logs/transcript.jsonl").path
                    if fm.fileExists(atPath: tpath) {
                        let cdb = convsDir.appendingPathComponent("\(cid).db").path
                        let convDb = fm.fileExists(atPath: cdb) ? cdb : nil
                        newlyDiscoveredFiles.append((tpath, source, cid, convDb))
                    }
                }
            }
        }

        // 2. Discover Orca isolated agy-sessions
        if let sessions = try? fm.contentsOfDirectory(at: paths.orcaSessionsRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for sess in sessions {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: sess.path, isDirectory: &isDir), isDir.boolValue else { continue }
                orcaDirs += 1
                let db = sess.appendingPathComponent("conversation_summaries.db")
                if fm.fileExists(atPath: db.path) { dbsToCheck.append(db) }
                let brain = sess.appendingPathComponent("brain")
                let convsDir = sess.appendingPathComponent("conversations")
                if let children = try? fm.contentsOfDirectory(at: brain, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for convDir in children {
                        let cid = convDir.lastPathComponent
                        let tpath = convDir.appendingPathComponent(".system_generated/logs/transcript.jsonl").path
                        if fm.fileExists(atPath: tpath) {
                            let cdb = convsDir.appendingPathComponent("\(cid).db").path
                            let convDb = fm.fileExists(atPath: cdb) ? cdb : nil
                            newlyDiscoveredFiles.append((tpath, .agyOrca, cid, convDb))
                        }
                    }
                }
            }
        }

        // 3. Discover Claude Code JSONL files
        if fm.fileExists(atPath: paths.claudeProjectsRoot.path),
           let enumerator = fm.enumerator(at: paths.claudeProjectsRoot, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let fileURL as URL in enumerator {
                if fileURL.pathExtension == "jsonl" {
                    let cid = fileURL.deletingPathExtension().lastPathComponent
                    let isOrcaPath = fileURL.path.contains("-orca-workspaces-")
                    newlyDiscoveredFiles.append((fileURL.path, isOrcaPath ? .claudeOrca : .claudeCode, cid, nil))
                }
            }
        }

        // 4. Discover Codex JSONL files
        if fm.fileExists(atPath: paths.codexSessionsRoot.path),
           let enumerator = fm.enumerator(at: paths.codexSessionsRoot, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let fileURL as URL in enumerator {
                if fileURL.pathExtension == "jsonl" {
                    let cid = fileURL.deletingPathExtension().lastPathComponent
                    newlyDiscoveredFiles.append((fileURL.path, .codex, cid, nil))
                }
            }
        }

        // 5. Discover Pi JSONL files (~/.pi/agent/sessions/**/*.jsonl, covers both CLI and Orca Pi)
        let piSessionsRoot = paths.piAgentRoot.appendingPathComponent("sessions")
        if fm.fileExists(atPath: piSessionsRoot.path),
           let enumerator = fm.enumerator(at: piSessionsRoot, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let fileURL as URL in enumerator {
                if fileURL.pathExtension == "jsonl" {
                    let stem = fileURL.deletingPathExtension().lastPathComponent
                    let cid: String
                    if let idx = stem.firstIndex(of: "_") {
                        let tail = String(stem[stem.index(after: idx)...])
                        cid = tail.isEmpty ? stem : tail
                    } else {
                        cid = stem
                    }
                    newlyDiscoveredFiles.append((fileURL.path, .pi, cid, nil))
                }
            }
        }

        // 6. Discover Gemini CLI sessions (~/.gemini/tmp/<projectHash>/chats/session-*.{json,jsonl})
        var geminiJsonFiles: [(path: String, fallbackCid: String, projHash: String)] = []
        if let projDirs = try? fm.contentsOfDirectory(at: paths.geminiCliTmpRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for projDir in projDirs {
                let projHash = projDir.lastPathComponent
                let chatsDir = projDir.appendingPathComponent("chats")
                if let chatFiles = try? fm.contentsOfDirectory(at: chatsDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
                    for f in chatFiles {
                        let name = f.lastPathComponent
                        guard name.hasPrefix("session-") else { continue }
                        let cid = f.deletingPathExtension().lastPathComponent
                        if f.pathExtension == "json" {
                            geminiJsonFiles.append((f.path, cid, projHash))
                        } else if f.pathExtension == "jsonl" {
                            newlyDiscoveredFiles.append((f.path, .geminiCli, cid, nil))
                        }
                    }
                }
            }
        }

        // 7. Discover OpenCode legacy JSON messages (~/.local/share/opencode/storage/message/<sessionId>/<msgId>.json)
        var openCodeLegacyFiles: [(path: String, sessionId: String, msgId: String)] = []
        let ocMsgRoot = paths.openCodeDataRoot.appendingPathComponent("storage/message")
        if fm.fileExists(atPath: ocMsgRoot.path),
           let enumerator = fm.enumerator(at: ocMsgRoot, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let fileURL as URL in enumerator {
                if fileURL.pathExtension == "json" {
                    let msgId = fileURL.deletingPathExtension().lastPathComponent
                    let sessionId = fileURL.deletingLastPathComponent().lastPathComponent
                    openCodeLegacyFiles.append((fileURL.path, sessionId, msgId))
                }
            }
        }

        // 8. Discover Cline task directories (VS Code / Cursor / Windsurf / Antigravity / ~/.cline)
        var clineTasks: [(taskId: String, uiPath: String, metaPath: String?)] = []
        for root in paths.clineTaskRoots {
            guard let taskDirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
                continue
            }
            for taskDir in taskDirs {
                let uiPath = taskDir.appendingPathComponent("ui_messages.json").path
                guard fm.fileExists(atPath: uiPath) else { continue }
                let metaCandidate = taskDir.appendingPathComponent("task_metadata.json").path
                let metaPath = fm.fileExists(atPath: metaCandidate) ? metaCandidate : nil
                clineTasks.append((taskDir.lastPathComponent, uiPath, metaPath))
            }
        }

        lock.lock()
        defer { lock.unlock() }

        self.orcaSessionDirCount = orcaDirs
        self.lastDiscoveryAt = Date().timeIntervalSince1970

        var dirtyTurns: [TurnRecord] = []
        var dirtyCursors: [FileCursor] = []
        var dirtyConvDbStates: [(dbPath: String, mtime: TimeInterval, maxIdx: Int)] = []
        var dirtyKvMtimes: [(key: String, mtime: TimeInterval, size: UInt64)] = []
        var dirtyDbMeta: [(cid: String, title: String, project: String)] = []
        var codexRateLimitChanged = false

        // Refresh Gemini CLI projects.json hash -> workspace path mapping when changed
        if fm.fileExists(atPath: paths.geminiCliProjectsFile.path) {
            let mtime = (try? fm.attributesOfItem(atPath: paths.geminiCliProjectsFile.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            if geminiProjectsMtime != mtime {
                geminiProjectsMtime = mtime
                loadGeminiProjectsLocked(url: paths.geminiCliProjectsFile)
                dirtyKvMtimes.append(("gemini_projects", mtime, 0))
            }
        }

        // Refresh Pi models-store.json context windows when changed
        let piModelsURL = paths.piAgentRoot.appendingPathComponent("models-store.json")
        if fm.fileExists(atPath: piModelsURL.path) {
            let mtime = (try? fm.attributesOfItem(atPath: piModelsURL.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            if piModelsStoreMtime != mtime {
                piModelsStoreMtime = mtime
                loadPiModelsStoreLocked(url: piModelsURL)
                dirtyKvMtimes.append(("pi_models_store", mtime, 0))
            }
        }

        // Refresh Orca agent-session-domain.db Pi path attribution strictly read-only when changed
        var orcaAttributionUpdated = false
        let orcaDbPath = paths.orcaDomainDbURL.path
        if fm.fileExists(atPath: orcaDbPath) {
            let dbMtime = (try? fm.attributesOfItem(atPath: orcaDbPath)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let walMtime = (try? fm.attributesOfItem(atPath: orcaDbPath + "-wal")[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let effectiveMtime = max(dbMtime, walMtime)
            if orcaDomainDbMtime != effectiveMtime {
                orcaDomainDbMtime = effectiveMtime
                let prevCount = orcaPiSessionPaths.count
                loadOrcaDomainAttributionLocked(dbPath: orcaDbPath)
                dirtyKvMtimes.append(("orca_domain_db", effectiveMtime, 0))
                if orcaPiSessionPaths.count != prevCount {
                    orcaAttributionUpdated = true
                }
            }
        }

        // Load SQLite metadata only when DB mtime changed
        var changedMetaCids: [(cid: String, title: String, project: String)] = []
        for dbURL in dbsToCheck {
            let mtime = (try? fm.attributesOfItem(atPath: dbURL.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            if dbMtimes[dbURL.path] != mtime {
                dbMtimes[dbURL.path] = mtime
                let changed = loadSQLiteMetadataLocked(dbURL: dbURL)
                changedMetaCids.append(contentsOf: changed)
                dirtyDbMeta.append(contentsOf: changed)
                dirtyKvMtimes.append(("db:\(dbURL.path)", mtime, 0))
            }
        }

        var updatedTurns = 0
        for item in newlyDiscoveredFiles {
            if let cutoff = minMtime, fileCursors[item.path] == nil {
                let mtime = (try? fm.attributesOfItem(atPath: item.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                if mtime < cutoff { continue }
            }
            updatedTurns += ingestSingleLogFileLocked(
                path: item.path,
                source: item.source,
                cid: item.cid,
                convDbPath: item.convDbPath,
                dirtyTurns: &dirtyTurns,
                dirtyCursors: &dirtyCursors,
                dirtyConvDbStates: &dirtyConvDbStates,
                codexRateLimitChanged: &codexRateLimitChanged
            )
            // Flush SQLite batch every 4,000 turns during initial bulk cold ingest to keep peak RAM tiny (<20 MB)
            if dirtyTurns.count >= 4000 {
                flushDirtyStateLocked(
                    dirtyTurns: &dirtyTurns,
                    dirtyCursors: &dirtyCursors,
                    dirtyConvDbStates: &dirtyConvDbStates,
                    dirtyKvMtimes: &dirtyKvMtimes,
                    dirtyDbMeta: &dirtyDbMeta,
                    codexRateLimitChanged: &codexRateLimitChanged
                )
            }
        }

        // Backfill project/title ONLY for sessions whose metadata actually changed (O(changed) instead of O(75K))
        if !changedMetaCids.isEmpty {
            indexDB.beginTransaction()
            for m in changedMetaCids {
                hotStore.backfillSessionMeta(cid: m.cid, title: m.title, project: m.project)
                indexDB.backfillSessionMeta(cid: m.cid, title: m.title, project: m.project)
            }
            indexDB.commitTransaction()
            historicalWriteRevision &+= 1
        }

        // Backfill Pi -> Pi Orca source attribution when Orca domain DB records arrive after initial file scan
        if orcaAttributionUpdated {
            var orcaPiCids: Set<String> = []
            for (_, cursor) in fileCursors where cursor.source == .piOrca {
                orcaPiCids.insert(cursor.conversationId)
            }
            if !orcaPiCids.isEmpty {
                updatedTurns += hotStore.backfillPiOrcaSource(cids: orcaPiCids)
                indexDB.beginTransaction()
                indexDB.backfillPiOrcaSource(cids: orcaPiCids)
                indexDB.commitTransaction()
                historicalWriteRevision &+= 1
            }
        }

        // Process Gemini CLI monolithic session-*.json files (mtime/size cached)
        for gItem in geminiJsonFiles {
            guard let attrs = try? fm.attributesOfItem(atPath: gItem.path) else { continue }
            let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
            if let cutoff = minMtime, jsonFileSignatures[gItem.path] == nil, mtime < cutoff { continue }
            if let prev = jsonFileSignatures[gItem.path], prev.mtime == mtime && prev.size == size { continue }
            jsonFileSignatures[gItem.path] = (mtime, size)
            dirtyKvMtimes.append(("json:\(gItem.path)", mtime, size))
            autoreleasepool {
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: gItem.path)) else { return }
                let defaultProj = geminiProjectMap[gItem.projHash].map { extractProjectName(from: $0) } ?? "(无工作区)"
                let recs = LogParsers.parseGeminiCliSessionJSON(
                    data,
                    fallbackSessionId: gItem.fallbackCid,
                    projectMap: geminiProjectMap,
                    defaultProject: defaultProj
                )
                for rec in recs {
                    recordTurnLocked(rec, dirtyTurns: &dirtyTurns)
                    updatedTurns += 1
                }
            }
        }

        // Process OpenCode legacy JSON files (mtime/size cached) BEFORE opencode.db so SQLite is authoritative on overlap
        if !openCodeLegacyFiles.isEmpty {
            let ocSessionMeta = loadOpenCodeLegacySessionsLocked()
            for ocItem in openCodeLegacyFiles {
                guard let attrs = try? fm.attributesOfItem(atPath: ocItem.path) else { continue }
                let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
                if let cutoff = minMtime, jsonFileSignatures[ocItem.path] == nil, mtime < cutoff { continue }
                if let prev = jsonFileSignatures[ocItem.path], prev.mtime == mtime && prev.size == size { continue }
                jsonFileSignatures[ocItem.path] = (mtime, size)
                dirtyKvMtimes.append(("json:\(ocItem.path)", mtime, size))
                autoreleasepool {
                    guard let data = try? Data(contentsOf: URL(fileURLWithPath: ocItem.path)),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
                    let sMeta = ocSessionMeta[ocItem.sessionId]
                    let tools = loadOpenCodeLegacyPartsToolsLocked(msgId: ocItem.msgId)
                    if let rec = LogParsers.parseOpenCodeMessageJSON(
                        obj,
                        fallbackSessionId: ocItem.sessionId,
                        fallbackMsgId: ocItem.msgId,
                        project: sMeta?.project ?? "(无工作区)",
                        title: sMeta?.title ?? String(ocItem.sessionId.prefix(8)),
                        toolNames: tools,
                        fallbackTimestampSec: mtime > 0 ? mtime : nil
                    ) {
                        recordTurnLocked(rec, dirtyTurns: &dirtyTurns)
                        updatedTurns += 1
                    }
                }
            }
        }

        // Process OpenCode primary SQLite database (~/.local/share/opencode/opencode.db, strictly read-only)
        let ocDbPath = paths.openCodeDataRoot.appendingPathComponent("opencode.db").path
        if fm.fileExists(atPath: ocDbPath) {
            let dbMtime = (try? fm.attributesOfItem(atPath: ocDbPath)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let walMtime = (try? fm.attributesOfItem(atPath: ocDbPath + "-wal")[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let effectiveMtime = max(dbMtime, walMtime)
            if openCodeDbMtime != effectiveMtime {
                let loaded = loadOpenCodeDatabaseLocked(dbPath: ocDbPath, dirtyTurns: &dirtyTurns)
                openCodeDbMtime = effectiveMtime
                dirtyKvMtimes.append(("opencode_db", effectiveMtime, 0))
                updatedTurns += loaded
            }
        }

        // Process Cline task directories (ui_messages.json + task_metadata.json, mtime/size cached)
        for task in clineTasks {
            guard let uiAttrs = try? fm.attributesOfItem(atPath: task.uiPath) else { continue }
            let uiMtime = (uiAttrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let uiSize = (uiAttrs[.size] as? NSNumber)?.uint64Value ?? 0
            var metaMtime: TimeInterval = 0
            var metaSize: UInt64 = 0
            if let mp = task.metaPath, let mAttrs = try? fm.attributesOfItem(atPath: mp) {
                metaMtime = (mAttrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                metaSize = (mAttrs[.size] as? NSNumber)?.uint64Value ?? 0
            }
            let combinedMtime = max(uiMtime, metaMtime)
            let combinedSize = uiSize &+ metaSize
            if let cutoff = minMtime, jsonFileSignatures[task.uiPath] == nil, combinedMtime < cutoff { continue }
            if let prev = jsonFileSignatures[task.uiPath], prev.mtime == combinedMtime && prev.size == combinedSize { continue }
            jsonFileSignatures[task.uiPath] = (combinedMtime, combinedSize)
            dirtyKvMtimes.append(("json:\(task.uiPath)", combinedMtime, combinedSize))
            autoreleasepool {
                guard let uiData = try? Data(contentsOf: URL(fileURLWithPath: task.uiPath)) else { return }
                let metaData = task.metaPath.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
                let recs = LogParsers.parseClineTask(taskId: task.taskId, uiMessagesData: uiData, taskMetadataData: metaData)
                for rec in recs {
                    recordTurnLocked(rec, dirtyTurns: &dirtyTurns)
                    updatedTurns += 1
                }
            }
        }

        flushDirtyStateLocked(
            dirtyTurns: &dirtyTurns,
            dirtyCursors: &dirtyCursors,
            dirtyConvDbStates: &dirtyConvDbStates,
            dirtyKvMtimes: &dirtyKvMtimes,
            dirtyDbMeta: &dirtyDbMeta,
            codexRateLimitChanged: &codexRateLimitChanged
        )

        // Evict any stale unmatched step timings so memory never grows unbounded
        if unmatchedStepTimings.count > 256 {
            unmatchedStepTimings.removeAll(keepingCapacity: false)
        }

        self.lastScanDurationMs = max(1, Int((Date().timeIntervalSince(t0) * 1000.0).rounded()))
        return updatedTurns
    }

    private func recordTurnLocked(_ rec: TurnRecord, dirtyTurns: inout [TurnRecord]) {
        dirtyTurns.append(rec)
        if rec.timestamp >= hotWindowCutoff {
            hotStore.upsert(rec)
        } else {
            historicalWriteRevision &+= 1
        }
    }

    private func flushDirtyStateLocked(
        dirtyTurns: inout [TurnRecord],
        dirtyCursors: inout [FileCursor],
        dirtyConvDbStates: inout [(dbPath: String, mtime: TimeInterval, maxIdx: Int)],
        dirtyKvMtimes: inout [(key: String, mtime: TimeInterval, size: UInt64)],
        dirtyDbMeta: inout [(cid: String, title: String, project: String)],
        codexRateLimitChanged: inout Bool
    ) {
        let hasWork = !dirtyTurns.isEmpty || !dirtyCursors.isEmpty || !dirtyConvDbStates.isEmpty || !dirtyKvMtimes.isEmpty || !dirtyDbMeta.isEmpty || codexRateLimitChanged
        guard hasWork else { return }
        indexDB.beginTransaction()
        if !dirtyTurns.isEmpty {
            indexDB.upsertTurns(dirtyTurns)
            dirtyTurns.removeAll(keepingCapacity: true)
        }
        if !dirtyCursors.isEmpty {
            indexDB.upsertCursors(dirtyCursors)
            dirtyCursors.removeAll(keepingCapacity: true)
        }
        if !dirtyConvDbStates.isEmpty {
            indexDB.upsertConvDbStates(dirtyConvDbStates)
            dirtyConvDbStates.removeAll(keepingCapacity: true)
        }
        if !dirtyKvMtimes.isEmpty {
            indexDB.upsertKvMtimes(dirtyKvMtimes)
            dirtyKvMtimes.removeAll(keepingCapacity: true)
        }
        if !dirtyDbMeta.isEmpty {
            indexDB.upsertDbMeta(dirtyDbMeta)
            dirtyDbMeta.removeAll(keepingCapacity: true)
        }
        if codexRateLimitChanged, let rl = latestCodexRateLimit {
            indexDB.saveLatestCodexRateLimit(rl)
            codexRateLimitChanged = false
        }
        indexDB.commitTransaction()
    }

    private func ingestSingleLogFileLocked(
        path: String,
        source: AgentSource,
        cid: String,
        convDbPath: String?,
        dirtyTurns: inout [TurnRecord],
        dirtyCursors: inout [FileCursor],
        dirtyConvDbStates: inout [(dbPath: String, mtime: TimeInterval, maxIdx: Int)],
        codexRateLimitChanged: inout Bool
    ) -> Int {
        let fm = FileManager.default
        var cursor: FileCursor
        var cursorMetaChanged = false
        if let existing = fileCursors[path] {
            cursor = existing
            if source.family == "antigravity", let m = dbMeta[cid] {
                if cursor.title != m.title || cursor.project != m.project {
                    cursor.title = m.title
                    cursor.project = m.project
                    cursorMetaChanged = true
                }
            }
            if cursor.source == .pi && isOrcaPiSessionPath(path) {
                cursor.source = .piOrca
                cursorMetaChanged = true
            }
            if cursor.source == .geminiCli && cursor.project == "(无工作区)" {
                let projHash = URL(fileURLWithPath: path).deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
                if let mapped = geminiProjectMap[projHash], !mapped.isEmpty {
                    cursor.project = extractProjectName(from: mapped)
                    cursorMetaChanged = true
                }
            }
        } else {
            let m = dbMeta[cid]
            let defaultProj: String
            if source.family == "claude" {
                defaultProj = inferClaudeProjectFromPath(path)
            } else if source == .geminiCli {
                let projHash = URL(fileURLWithPath: path).deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
                defaultProj = geminiProjectMap[projHash].map { extractProjectName(from: $0) } ?? "(无工作区)"
            } else {
                defaultProj = "(无工作区)"
            }
            var initialSource = source
            if initialSource == .pi && isOrcaPiSessionPath(path) {
                initialSource = .piOrca
            }
            cursor = FileCursor(
                path: path,
                source: initialSource,
                conversationId: cid,
                project: m?.project ?? defaultProj,
                title: m?.title ?? String(cid.prefix(8))
            )
            cursorMetaChanged = true
        }

        let prevOffset = cursor.offset
        let prevInode = cursor.inode
        var updatedTurns = 0

        LogParsers.streamAppendedLines(cursor: &cursor) { lines, cur in
            let parsed: [TurnRecord]
            switch source.family {
            case "antigravity":
                parsed = LogParsers.parseAntigravityLines(lines, cursor: &cur)
            case "claude":
                parsed = LogParsers.parseClaudeLines(lines, cursor: &cur)
            case "codex":
                parsed = LogParsers.parseCodexLines(lines, cursor: &cur)
                if let rl = cur.latestCodexRateLimit {
                    if self.latestCodexRateLimit == nil || rl.observedAt >= (self.latestCodexRateLimit?.observedAt ?? 0) {
                        self.latestCodexRateLimit = rl
                        codexRateLimitChanged = true
                    }
                }
            case "pi":
                parsed = LogParsers.parsePiLines(lines, cursor: &cur, modelContextWindows: piModelContextWindows)
            case "gemini-cli":
                parsed = LogParsers.parseGeminiCliLines(lines, cursor: &cur, projectMap: geminiProjectMap)
            default:
                parsed = []
            }
            for var rec in parsed {
                let prevTs = hotStore.timestamp(forDedupKey: rec.dedupKey)
                let isRewrittenTurn = (prevTs != nil && abs(prevTs! - rec.timestamp) > 2.0)
                if isRewrittenTurn {
                    unmatchedStepTimings.removeValue(forKey: rec.dedupKey)
                }
                if let t = unmatchedStepTimings[rec.dedupKey] {
                    let tsMatches = (t.startTimestamp == nil || abs(t.startTimestamp! - rec.timestamp) <= 15.0)
                    if tsMatches {
                        if rec.durationSec == nil, let d = t.durationSec {
                            rec.durationSec = d
                            rec.ttftSec = t.ttftSec
                            rec.decodeSec = t.decodeSec
                        }
                        if rec.reasoningTokens == 0, let r = t.reasoningTokens, r > 0 {
                            rec.reasoningTokens = min(r, rec.outputTokens)
                        }
                    }
                    // Immediately evict once consumed/checked so unmatchedStepTimings stays near-zero RAM
                    unmatchedStepTimings.removeValue(forKey: rec.dedupKey)
                }
                if let convDb = convDbPath,
                   rec.durationSec == nil || isRewrittenTurn {
                    let maxRead = convDbMaxIdx[convDb] ?? -1
                    if rec.stepIndex <= maxRead || isRewrittenTurn {
                        convDbPendingIdxs[convDb, default: []].insert(rec.stepIndex)
                    }
                }
                recordTurnLocked(rec, dirtyTurns: &dirtyTurns)
                updatedTurns += 1
            }
        }

        if cursorMetaChanged || cursor.offset != prevOffset || cursor.inode != prevInode {
            fileCursors[path] = cursor
            dirtyCursors.append(cursor)
        }

        // Incrementally enrich Antigravity / Orca turns with nanosecond timing from conversations/<cid>.db
        if let convDb = convDbPath {
            let dbMtime = (try? fm.attributesOfItem(atPath: convDb)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let walMtime = (try? fm.attributesOfItem(atPath: convDb + "-wal")[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let effectiveMtime = max(dbMtime, walMtime)
            let hasPending = !(convDbPendingIdxs[convDb]?.isEmpty ?? true)
            if convDbMtimes[convDb] != effectiveMtime || hasPending {
                // Flush pending turns first so DB timing updates can also update indexDB rows
                if !dirtyTurns.isEmpty {
                    indexDB.beginTransaction()
                    indexDB.upsertTurns(dirtyTurns)
                    dirtyTurns.removeAll(keepingCapacity: true)
                    indexDB.commitTransaction()
                }
                let enriched = loadConversationTimingsLocked(dbPath: convDb, cid: cid)
                convDbMtimes[convDb] = effectiveMtime
                dirtyConvDbStates.append((convDb, effectiveMtime, convDbMaxIdx[convDb] ?? -1))
                updatedTurns += enriched
            }
        }

        return updatedTurns
    }

    /// O(changed files) targeted FSEvents handler: inspects ONLY the 1-5 paths reported by macOS FSEvents
    /// instead of walking all 3,000+ historical files and directories.
    @discardableResult
    public func refreshForChangedPaths(_ rawPaths: [String]) -> (updatedTurns: Int, bridgeChanged: Bool, needsDiscovery: Bool) {
        return autoreleasepool {
            let fm = FileManager.default
            let bridgeRoot = bridgeStore.paths.rootURL.path
            let agyAppPrefix = paths.agyAppRoot.path + "/"
            let agyCliPrefix = paths.agyCliRoot.path + "/"
            let agyIdePrefix = paths.agyIdeRoot.path + "/"
            let orcaPrefix = paths.orcaSessionsRoot.path + "/"
            let claudePrefix = paths.claudeProjectsRoot.path + "/"
            let codexPrefix = paths.codexSessionsRoot.path + "/"
            let piPrefix = paths.piAgentRoot.appendingPathComponent("sessions").path + "/"
            let geminiPrefix = paths.geminiCliTmpRoot.path + "/"
            let openCodePrefix = paths.openCodeDataRoot.path + "/"

            var bridgeTouched = false
            var needsDiscovery = false
            var seenPaths: Set<String> = []
            var updatedTurns = 0

            do {
                lock.lock()
                defer { lock.unlock() }

                var dirtyTurns: [TurnRecord] = []
            var dirtyCursors: [FileCursor] = []
            var dirtyConvDbStates: [(dbPath: String, mtime: TimeInterval, maxIdx: Int)] = []
            var dirtyKvMtimes: [(key: String, mtime: TimeInterval, size: UInt64)] = []
            var dirtyDbMeta: [(cid: String, title: String, project: String)] = []
            var codexRateLimitChanged = false

            for raw in rawPaths {
                let p = raw.hasSuffix("/") ? String(raw.dropLast()) : raw
                guard !p.isEmpty, seenPaths.insert(p).inserted else { continue }

                if bridgeStore.paths.isInstalled && (p == bridgeRoot || p.hasPrefix(bridgeRoot + "/")) {
                    bridgeTouched = true
                    continue
                }

                // 1. Antigravity / Orca transcript.jsonl
                if p.hasSuffix("/.system_generated/logs/transcript.jsonl") {
                    let src: AgentSource
                    if p.hasPrefix(agyAppPrefix) { src = .agyApp }
                    else if p.hasPrefix(agyCliPrefix) { src = .agyCli }
                    else if p.hasPrefix(agyIdePrefix) { src = .agyIde }
                    else if p.hasPrefix(orcaPrefix) { src = .agyOrca }
                    else { continue }
                    let u = URL(fileURLWithPath: p)
                    let convDir = u.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                    let cid = convDir.lastPathComponent
                    let rootDir = convDir.deletingLastPathComponent().deletingLastPathComponent()
                    let cdb = rootDir.appendingPathComponent("conversations/\(cid).db").path
                    let convDb = fm.fileExists(atPath: cdb) ? cdb : nil
                    updatedTurns += ingestSingleLogFileLocked(
                        path: p,
                        source: src,
                        cid: cid,
                        convDbPath: convDb,
                        dirtyTurns: &dirtyTurns,
                        dirtyCursors: &dirtyCursors,
                        dirtyConvDbStates: &dirtyConvDbStates,
                        codexRateLimitChanged: &codexRateLimitChanged
                    )
                    continue
                }

                // 2. Antigravity / Orca per-conversation SQLite timing DB (.db / .db-wal)
                if p.contains("/conversations/") && (p.hasSuffix(".db") || p.hasSuffix(".db-wal")) {
                    let baseDb = p.hasSuffix("-wal") ? String(p.dropLast(4)) : p
                    guard fm.fileExists(atPath: baseDb) else { continue }
                    let cid = URL(fileURLWithPath: baseDb).deletingPathExtension().lastPathComponent
                    let dbMtime = (try? fm.attributesOfItem(atPath: baseDb)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                    let walMtime = (try? fm.attributesOfItem(atPath: baseDb + "-wal")[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                    let effectiveMtime = max(dbMtime, walMtime)
                    let hasPending = !(convDbPendingIdxs[baseDb]?.isEmpty ?? true)
                    if convDbMtimes[baseDb] != effectiveMtime || hasPending {
                        if !dirtyTurns.isEmpty {
                            indexDB.beginTransaction()
                            indexDB.upsertTurns(dirtyTurns)
                            dirtyTurns.removeAll(keepingCapacity: true)
                            indexDB.commitTransaction()
                        }
                        let enriched = loadConversationTimingsLocked(dbPath: baseDb, cid: cid)
                        convDbMtimes[baseDb] = effectiveMtime
                        dirtyConvDbStates.append((baseDb, effectiveMtime, convDbMaxIdx[baseDb] ?? -1))
                        updatedTurns += enriched
                    }
                    continue
                }

                // 3. conversation_summaries.db
                if p.hasSuffix("/conversation_summaries.db") || p.hasSuffix("/conversation_summaries.db-wal") {
                    let baseDb = p.hasSuffix("-wal") ? String(p.dropLast(4)) : p
                    let dbURL = URL(fileURLWithPath: baseDb)
                    let mtime = (try? fm.attributesOfItem(atPath: baseDb)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                    if dbMtimes[baseDb] != mtime {
                        dbMtimes[baseDb] = mtime
                        let changed = loadSQLiteMetadataLocked(dbURL: dbURL)
                        dirtyDbMeta.append(contentsOf: changed)
                        dirtyKvMtimes.append(("db:\(baseDb)", mtime, 0))
                        if !changed.isEmpty {
                            indexDB.beginTransaction()
                            for m in changed {
                                hotStore.backfillSessionMeta(cid: m.cid, title: m.title, project: m.project)
                                indexDB.backfillSessionMeta(cid: m.cid, title: m.title, project: m.project)
                            }
                            indexDB.commitTransaction()
                            historicalWriteRevision &+= 1
                            updatedTurns += changed.count
                        }
                    }
                    continue
                }

                // 4. Claude / Codex / Pi / Gemini CLI JSONL files
                if p.hasSuffix(".jsonl") && fm.fileExists(atPath: p) {
                    let u = URL(fileURLWithPath: p)
                    let stem = u.deletingPathExtension().lastPathComponent
                    if p.hasPrefix(claudePrefix) {
                        let isOrca = p.contains("-orca-workspaces-")
                        updatedTurns += ingestSingleLogFileLocked(
                            path: p,
                            source: isOrca ? .claudeOrca : .claudeCode,
                            cid: stem,
                            convDbPath: nil,
                            dirtyTurns: &dirtyTurns,
                            dirtyCursors: &dirtyCursors,
                            dirtyConvDbStates: &dirtyConvDbStates,
                            codexRateLimitChanged: &codexRateLimitChanged
                        )
                        continue
                    } else if p.hasPrefix(codexPrefix) {
                        updatedTurns += ingestSingleLogFileLocked(
                            path: p,
                            source: .codex,
                            cid: stem,
                            convDbPath: nil,
                            dirtyTurns: &dirtyTurns,
                            dirtyCursors: &dirtyCursors,
                            dirtyConvDbStates: &dirtyConvDbStates,
                            codexRateLimitChanged: &codexRateLimitChanged
                        )
                        continue
                    } else if p.hasPrefix(piPrefix) {
                        let cid: String
                        if let idx = stem.firstIndex(of: "_") {
                            let tail = String(stem[stem.index(after: idx)...])
                            cid = tail.isEmpty ? stem : tail
                        } else {
                            cid = stem
                        }
                        updatedTurns += ingestSingleLogFileLocked(
                            path: p,
                            source: .pi,
                            cid: cid,
                            convDbPath: nil,
                            dirtyTurns: &dirtyTurns,
                            dirtyCursors: &dirtyCursors,
                            dirtyConvDbStates: &dirtyConvDbStates,
                            codexRateLimitChanged: &codexRateLimitChanged
                        )
                        continue
                    } else if p.hasPrefix(geminiPrefix) && stem.hasPrefix("session-") {
                        updatedTurns += ingestSingleLogFileLocked(
                            path: p,
                            source: .geminiCli,
                            cid: stem,
                            convDbPath: nil,
                            dirtyTurns: &dirtyTurns,
                            dirtyCursors: &dirtyCursors,
                            dirtyConvDbStates: &dirtyConvDbStates,
                            codexRateLimitChanged: &codexRateLimitChanged
                        )
                        continue
                    }
                }

                // 5. OpenCode SQLite DB
                if p.hasPrefix(openCodePrefix) && (p.hasSuffix("/opencode.db") || p.hasSuffix("/opencode.db-wal")) {
                    let baseDb = p.hasSuffix("-wal") ? String(p.dropLast(4)) : p
                    let dbMtime = (try? fm.attributesOfItem(atPath: baseDb)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                    let walMtime = (try? fm.attributesOfItem(atPath: baseDb + "-wal")[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                    let effectiveMtime = max(dbMtime, walMtime)
                    if openCodeDbMtime != effectiveMtime {
                        let loaded = loadOpenCodeDatabaseLocked(dbPath: baseDb, dirtyTurns: &dirtyTurns)
                        openCodeDbMtime = effectiveMtime
                        dirtyKvMtimes.append(("opencode_db", effectiveMtime, 0))
                        updatedTurns += loaded
                    }
                    continue
                }

                // 6. Gemini JSON / Cline JSON / Orca domain DB -> mark discovery throttled
                if p.hasSuffix("ui_messages.json") || p.hasSuffix("task_metadata.json") ||
                   (p.hasPrefix(geminiPrefix) && p.hasSuffix(".json")) ||
                   p.hasPrefix(paths.orcaDomainDbURL.path) {
                    needsDiscovery = true
                }
            }

                flushDirtyStateLocked(
                    dirtyTurns: &dirtyTurns,
                    dirtyCursors: &dirtyCursors,
                    dirtyConvDbStates: &dirtyConvDbStates,
                    dirtyKvMtimes: &dirtyKvMtimes,
                    dirtyDbMeta: &dirtyDbMeta,
                    codexRateLimitChanged: &codexRateLimitChanged
                )
            }

            // Must run OUTSIDE `lock` because checkBridgeSignatureChanged() acquires `lock` briefly
            let bridgeChanged = bridgeTouched ? checkBridgeSignatureChanged() : false
            return (updatedTurns, bridgeChanged, needsDiscovery)
        }
    }

    private func inferClaudeProjectFromPath(_ path: String) -> String {
        let dirName = URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent
        let parts = dirName.split(separator: "-")
        if let last = parts.last, !last.isEmpty {
            return String(last)
        }
        return "(无工作区)"
    }

    private func loadPiModelsStoreLocked(url: URL) {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        var windows: [String: Int64] = [:]
        for (_, provVal) in root {
            guard let provDict = provVal as? [String: Any],
                  let models = provDict["models"] as? [[String: Any]] else {
                continue
            }
            for m in models {
                guard let id = m["id"] as? String, !id.isEmpty,
                      let ctx = (m["contextWindow"] as? NSNumber)?.int64Value, ctx > 0 else {
                    continue
                }
                let norm = PricingCatalog.normalizeModelName(id)
                windows[id] = ctx
                windows[norm] = ctx
            }
        }
        if !windows.isEmpty {
            self.piModelContextWindows = windows
        }
    }

    private func loadGeminiProjectsLocked(url: URL) {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        var map: [String: String] = [:]
        let table = (root["projects"] as? [String: Any]) ?? root
        for (k, v) in table {
            if let s = v as? String, !s.isEmpty {
                if k.hasPrefix("/") && !s.hasPrefix("/") {
                    map[s] = k
                } else {
                    map[k] = s
                }
            }
        }
        if !map.isEmpty {
            self.geminiProjectMap = map
        }
    }

    private func loadOpenCodeLegacySessionsLocked() -> [String: (project: String, title: String)] {
        let fm = FileManager.default
        let sessRoot = paths.openCodeDataRoot.appendingPathComponent("storage/session")
        guard fm.fileExists(atPath: sessRoot.path),
              let enumerator = fm.enumerator(at: sessRoot, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
            return [:]
        }
        var out: [String: (project: String, title: String)] = [:]
        for case let fileURL as URL in enumerator where fileURL.pathExtension == "json" {
            guard let data = try? Data(contentsOf: fileURL),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let sid = (obj["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fileURL.deletingPathExtension().lastPathComponent
            let proj = extractProjectName(from: obj["directory"] as? String)
            let rawTitle = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            out[sid] = (proj, rawTitle.isEmpty ? String(sid.prefix(8)) : rawTitle)
        }
        return out
    }

    private func loadOpenCodeLegacyPartsToolsLocked(msgId: String) -> [String] {
        let fm = FileManager.default
        let partDir = paths.openCodeDataRoot.appendingPathComponent("storage/part").appendingPathComponent(msgId)
        guard let files = try? fm.contentsOfDirectory(at: partDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return []
        }
        var tools: [String] = []
        for f in files where f.pathExtension == "json" {
            guard let data = try? Data(contentsOf: f),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (obj["type"] as? String) == "tool",
                  let name = obj["tool"] as? String, !name.isEmpty else { continue }
            tools.append(name)
        }
        return tools
    }

    /// Reads OpenCode's `opencode.db` strictly read-only (`?mode=ro`, fallback `?mode=ro&immutable=1`).
    private func loadOpenCodeDatabaseLocked(dbPath: String, dirtyTurns: inout [TurnRecord]) -> Int {
        guard let encoded = dbPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return 0
        }
        let uris = [
            "file:\(encoded)?mode=ro",
            "file:\(encoded)?mode=ro&immutable=1",
        ]
        for uri in uris {
            var db: OpaquePointer?
            guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK,
                  let handle = db else {
                if let handle = db { sqlite3_close(handle) }
                continue
            }
            defer { sqlite3_close(handle) }
            sqlite3_busy_timeout(handle, 120)

            // 1. Load session directory & title metadata
            var sessMeta: [String: (project: String, title: String)] = [:]
            var sStmt: OpaquePointer?
            if sqlite3_prepare_v2(handle, "SELECT id, COALESCE(directory, ''), COALESCE(title, '') FROM session", -1, &sStmt, nil) == SQLITE_OK,
               let q = sStmt {
                defer { sqlite3_finalize(q) }
                while sqlite3_step(q) == SQLITE_ROW {
                    guard let idPtr = sqlite3_column_text(q, 0) else { continue }
                    let sid = String(cString: idPtr)
                    let dir = sqlite3_column_text(q, 1).map { String(cString: $0) } ?? ""
                    let title = sqlite3_column_text(q, 2).map { String(cString: $0) } ?? ""
                    sessMeta[sid] = (extractProjectName(from: dir), title.isEmpty ? String(sid.prefix(8)) : title)
                }
            }

            // 2. Load tool call names per message from `part` table
            var toolsByMsg: [String: [String]] = [:]
            var pStmt: OpaquePointer?
            if sqlite3_prepare_v2(handle, "SELECT message_id, data FROM part WHERE data LIKE '%\"tool\"%'", -1, &pStmt, nil) == SQLITE_OK,
               let q = pStmt {
                defer { sqlite3_finalize(q) }
                while sqlite3_step(q) == SQLITE_ROW {
                    guard let midPtr = sqlite3_column_text(q, 0),
                          let dataPtr = sqlite3_column_text(q, 1) else { continue }
                    let mid = String(cString: midPtr)
                    let raw = String(cString: dataPtr)
                    guard let d = raw.data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                          (obj["type"] as? String) == "tool",
                          let toolName = obj["tool"] as? String, !toolName.isEmpty else { continue }
                    toolsByMsg[mid, default: []].append(toolName)
                }
            }

            // 3. Load assistant messages from `message` table
            var mStmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "SELECT id, session_id, time_created, data FROM message ORDER BY time_created ASC", -1, &mStmt, nil) == SQLITE_OK,
                  let mQuery = mStmt else {
                continue
            }
            defer { sqlite3_finalize(mQuery) }

            var stepBySess: [String: Int] = [:]
            var loaded = 0
            var stepRc: Int32 = SQLITE_ROW
            while true {
                stepRc = sqlite3_step(mQuery)
                if stepRc != SQLITE_ROW { break }
                guard let midPtr = sqlite3_column_text(mQuery, 0),
                      let sidPtr = sqlite3_column_text(mQuery, 1),
                      let dataPtr = sqlite3_column_text(mQuery, 3) else { continue }
                let mid = String(cString: midPtr)
                let sid = String(cString: sidPtr)
                let rawTime = sqlite3_column_int64(mQuery, 2)
                let fallbackTs: TimeInterval? = rawTime > 0 ? (rawTime > 1_000_000_000_000 ? Double(rawTime) / 1000.0 : Double(rawTime)) : nil
                let rawJson = String(cString: dataPtr)
                guard let d = rawJson.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                let step = (stepBySess[sid] ?? 0) + 1
                let meta = sessMeta[sid]
                if let rec = LogParsers.parseOpenCodeMessageJSON(
                    obj,
                    fallbackSessionId: sid,
                    fallbackMsgId: mid,
                    project: meta?.project ?? "(无工作区)",
                    title: meta?.title ?? String(sid.prefix(8)),
                    toolNames: toolsByMsg[mid] ?? [],
                    stepIndex: step,
                    fallbackTimestampSec: fallbackTs
                ) {
                    stepBySess[sid] = step
                    recordTurnLocked(rec, dirtyTurns: &dirtyTurns)
                    loaded += 1
                }
            }
            if stepRc == SQLITE_DONE {
                return loaded
            }
        }
        return 0
    }

    /// Reads Orca's `agent-session-domain.db` strictly read-only to identify Pi session JSONL files launched by Orca.
    private func loadOrcaDomainAttributionLocked(dbPath: String) {
        guard let encoded = dbPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return
        }
        let uris = [
            "file:\(encoded)?mode=ro",
            "file:\(encoded)?mode=ro&immutable=1",
        ]
        for uri in uris {
            var db: OpaquePointer?
            guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK,
                  let handle = db else {
                if let handle = db { sqlite3_close(handle) }
                continue
            }
            defer { sqlite3_close(handle) }
            sqlite3_busy_timeout(handle, 120)

            let sql = "SELECT record_json FROM agent_session_records WHERE record_json LIKE '%\"provider\":\"pi\"%' OR record_json LIKE '%\"provider\": \"pi\"%'"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let query = stmt else {
                continue
            }
            defer { sqlite3_finalize(query) }

            var foundPaths: Set<String> = []
            var stepRc: Int32 = SQLITE_ROW
            while true {
                stepRc = sqlite3_step(query)
                if stepRc != SQLITE_ROW { break }
                guard let ptr = sqlite3_column_text(query, 0) else { continue }
                let raw = String(cString: ptr)
                guard let data = raw.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      (obj["provider"] as? String) == "pi",
                      let chain = obj["providerHandleChain"] as? [[String: Any]] else {
                    continue
                }
                for link in chain {
                    if let h = link["handle"] as? [String: Any],
                       let nativeId = h["nativeId"] as? String,
                       nativeId.hasSuffix(".jsonl") {
                        let resolved = URL(fileURLWithPath: nativeId).resolvingSymlinksInPath().path
                        foundPaths.insert(nativeId)
                        foundPaths.insert(resolved)
                    }
                }
            }
            if stepRc == SQLITE_DONE {
                self.orcaPiSessionPaths.formUnion(foundPaths)
                return
            }
        }
    }

    private func isOrcaPiSessionPath(_ path: String) -> Bool {
        if path.contains("-orca-workspaces-") { return true }
        if orcaPiSessionPaths.contains(path) { return true }
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        return orcaPiSessionPaths.contains(resolved)
    }

    private func loadSQLiteMetadataLocked(dbURL: URL) -> [(cid: String, title: String, project: String)] {
        guard let encoded = dbURL.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return []
        }
        let uri = "file:\(encoded)?mode=ro&immutable=1"
        var db: OpaquePointer?
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK,
              let handle = db else {
            if let handle = db { sqlite3_close(handle) }
            return []
        }
        defer { sqlite3_close(handle) }

        let sql = "SELECT conversation_id, COALESCE(title, ''), COALESCE(workspace_uris, '') FROM conversation_summaries"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let query = stmt else {
            return []
        }
        defer { sqlite3_finalize(query) }

        var changed: [(cid: String, title: String, project: String)] = []
        while sqlite3_step(query) == SQLITE_ROW {
            guard let cidPtr = sqlite3_column_text(query, 0) else { continue }
            let cid = String(cString: cidPtr)
            guard !cid.isEmpty else { continue }
            let title = sqlite3_column_text(query, 1).map { String(cString: $0) } ?? ""
            let ws = sqlite3_column_text(query, 2).map { String(cString: $0) } ?? ""
            let proj = extractProjectName(from: ws)

            if let prev = dbMeta[cid] {
                let bestTitle = (!title.isEmpty) ? title : prev.title
                let bestProj = (prev.project == "(无工作区)" && proj != "(无工作区)") ? proj : prev.project
                if bestTitle != prev.title || bestProj != prev.project {
                    dbMeta[cid] = (bestTitle, bestProj)
                    changed.append((cid, bestTitle, bestProj))
                }
            } else {
                let finalTitle = title.isEmpty ? String(cid.prefix(8)) : title
                dbMeta[cid] = (finalTitle, proj)
                changed.append((cid, finalTitle, proj))
            }
        }
        return changed
    }

    /// Reads newly appended (and any previously in-progress/rewound) `steps.metadata` protobuf blobs
    /// from `<root>/conversations/<cid>.db` strictly read-only.
    /// Prefers `?mode=ro` (reads live WAL rows up to the latest second), falling back to `?mode=ro&immutable=1`.
    private func loadConversationTimingsLocked(dbPath: String, cid: String) -> Int {
        guard let encoded = dbPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return 0
        }
        let lastIdx = convDbMaxIdx[dbPath] ?? -1
        var pending = convDbPendingIdxs[dbPath] ?? []
        let uris = [
            "file:\(encoded)?mode=ro",
            "file:\(encoded)?mode=ro&immutable=1",
        ]

        for uri in uris {
            var db: OpaquePointer?
            guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK,
                  let handle = db else {
                if let handle = db { sqlite3_close(handle) }
                continue
            }
            defer { sqlite3_close(handle) }
            sqlite3_busy_timeout(handle, 120)

            let sortedPending = pending.sorted()
            let whereClause: String
            if sortedPending.isEmpty {
                whereClause = "idx > ? AND metadata IS NOT NULL"
            } else {
                let inList = sortedPending.map(String.init).joined(separator: ",")
                whereClause = "(idx > ? OR idx IN (\(inList))) AND metadata IS NOT NULL"
            }
            let sqlWithType = "SELECT idx, step_type, metadata FROM steps WHERE \(whereClause)"
            let sqlFallback = "SELECT idx, 0, metadata FROM steps WHERE \(whereClause)"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(handle, sqlWithType, -1, &stmt, nil) != SQLITE_OK {
                stmt = nil
                guard sqlite3_prepare_v2(handle, sqlFallback, -1, &stmt, nil) == SQLITE_OK else {
                    continue
                }
            }
            guard let query = stmt else { continue }
            defer { sqlite3_finalize(query) }
            sqlite3_bind_int64(query, 1, Int64(lastIdx))

            var maxIdx = lastIdx
            var enriched = 0
            var stepRc: Int32 = SQLITE_ROW
            var seenInQuery: Set<Int> = []
            var dbTimingUpdates: [(dedupKey: String, dur: Double, ttft: Double?, decode: Double?, reasoning: Int64?)] = []
            var dbReasoningOnly: [(dedupKey: String, reasoning: Int64)] = []
            while true {
                stepRc = sqlite3_step(query)
                if stepRc != SQLITE_ROW { break }
                let idx = Int(sqlite3_column_int64(query, 0))
                let stepType = Int(sqlite3_column_int64(query, 1))
                seenInQuery.insert(idx)
                if idx > maxIdx { maxIdx = idx }
                guard let ptr = sqlite3_column_blob(query, 2) else { continue }
                let len = Int(sqlite3_column_bytes(query, 2))
                guard len > 0 else { continue }
                let data = Data(bytes: ptr, count: len)
                let timing = LogParsers.parseAntigravityStepMetadataTiming(data)

                // Non-model steps (e.g. tool calls) have step_type != 15 and no token usage (field 9).
                // Skip them so tool-call durations never overwrite or pollute PLANNER_RESPONSE speed.
                if stepType != 0 && stepType != 15 && !(timing?.hasTokenUsage ?? false) {
                    pending.remove(idx)
                    continue
                }

                // Still streaming (tDone not flushed yet): track in pending so next WAL update enriches it.
                guard let timing = timing, let dur = timing.durationSec else {
                    pending.insert(idx)
                    if let r = timing?.reasoningTokens, r > 0 {
                        let dedupKey = "agy:\(cid):\(idx)"
                        if hotStore.updateReasoningIfMissing(dedupKey: dedupKey, reasoning: r) {
                            enriched += 1
                        }
                        dbReasoningOnly.append((dedupKey, r))
                    }
                    continue
                }

                let dedupKey = "agy:\(cid):\(idx)"
                let knownTs = hotStore.timestamp(forDedupKey: dedupKey) ?? indexDB.queryTurnTimestamp(dedupKey: dedupKey)
                if let recTs = knownTs {
                    // Guard against stale SQLite row right after a conversation rewind/retry
                    if let startTs = timing.startTimestamp, abs(startTs - recTs) > 15.0 {
                        pending.insert(idx)
                        continue
                    }
                    pending.remove(idx)
                    unmatchedStepTimings.removeValue(forKey: dedupKey)
                    let hotChanged = hotStore.updateTiming(
                        dedupKey: dedupKey,
                        dur: dur,
                        ttft: timing.ttftSec,
                        decode: timing.decodeSec,
                        reasoning: timing.reasoningTokens
                    )
                    dbTimingUpdates.append((dedupKey, dur, timing.ttftSec, timing.decodeSec, timing.reasoningTokens))
                    if hotChanged || recTs < hotWindowCutoff {
                        enriched += 1
                    }
                } else {
                    pending.remove(idx)
                    // Keep only tiny ephemeral buffer for turns not yet flushed to transcript.jsonl
                    if unmatchedStepTimings.count < 256 {
                        unmatchedStepTimings[dedupKey] = timing
                    }
                }
            }
            if stepRc == SQLITE_DONE {
                if !dbTimingUpdates.isEmpty || !dbReasoningOnly.isEmpty {
                    indexDB.beginTransaction()
                    for u in dbTimingUpdates {
                        indexDB.overwriteTiming(dedupKey: u.dedupKey, dur: u.dur, ttft: u.ttft, decode: u.decode, reasoning: u.reasoning)
                    }
                    for r in dbReasoningOnly {
                        indexDB.updateTiming(dedupKey: r.dedupKey, dur: nil, ttft: nil, decode: nil, reasoning: r.reasoning)
                    }
                    indexDB.commitTransaction()
                }
                convDbMaxIdx[dbPath] = maxIdx
                // Drop stale pending indices that disappeared or fell far behind maxIdx (abandoned/cancelled steps)
                let minKeep = maxIdx - 60
                pending = pending.filter { $0 >= minKeep && (seenInQuery.contains($0) || $0 > lastIdx) }
                if pending.isEmpty {
                    convDbPendingIdxs.removeValue(forKey: dbPath)
                } else {
                    convDbPendingIdxs[dbPath] = pending
                }
                return enriched
            }
        }
        return 0
    }

    // MARK: - Live FSEvents Watching

    public func startWatching(onChange: @escaping () -> Void) {
        stopWatching()
        self.onChangeCallback = onChange
        var dirs = paths.existingWatchDirectories()
        for bdir in bridgeStore.watchDirectories() where !dirs.contains(bdir) {
            dirs.append(bdir)
        }
        guard !dirs.isEmpty else { return }

        var ctx = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let cfPaths = dirs as CFArray
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagUseCFTypes
        )
        let callback: FSEventStreamCallback = { _, info, _, eventPaths, _, _ in
            guard let info = info else { return }
            let store = Unmanaged<TelemetryStore>.fromOpaque(info).takeUnretainedValue()
            let pathsArr = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
            var res = store.refreshForChangedPaths(pathsArr)
            if res.needsDiscovery {
                let nowTs = Date().timeIntervalSince1970
                store.lock.lock()
                let sinceLast = nowTs - store.lastDiscoveryAt
                store.lock.unlock()
                if sinceLast >= 5.0 {
                    res.updatedTurns += store.refreshIncremental()
                }
            }
            if res.updatedTurns > 0 || res.bridgeChanged {
                store.wasActiveOnLastTick = true
                store.onChangeCallback?()
            }
        }

        if let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &ctx,
            cfPaths,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.8,
            flags
        ) {
            FSEventStreamSetDispatchQueue(stream, watchQueue)
            FSEventStreamStart(stream)
            self.fsStream = stream
        }

        // Activity-gated 2-second pure-memory decay timer (0 disk I/O; goes silent when completely idle!)
        let dTimer = DispatchSource.makeTimerSource(queue: watchQueue)
        dTimer.schedule(deadline: .now() + 2.0, repeating: 2.0, leeway: .milliseconds(250))
        dTimer.setEventHandler { [weak self] in
            guard let self = self else { return }
            autoreleasepool {
                let activeNow = self.hasActiveDecayWork()
                if activeNow || self.wasActiveOnLastTick {
                    self.wasActiveOnLastTick = activeNow
                    self.onChangeCallback?()
                }
            }
        }
        dTimer.resume()
        self.decayTimer = dTimer

        // Low-power 60-second reconciliation sweep: catches any newly created directories FSEvents missed
        // and prunes hotStore past the 8-day rolling boundary to keep RAM strictly bounded.
        let rTimer = DispatchSource.makeTimerSource(queue: watchQueue)
        rTimer.schedule(deadline: .now() + 60.0, repeating: 60.0, leeway: .seconds(5))
        rTimer.setEventHandler { [weak self] in
            guard let self = self else { return }
            autoreleasepool {
                let updated = self.refreshIncremental()
                let bridgeChanged = self.checkBridgeSignatureChanged()
                self.pruneHotWindowIfNeeded()
                if updated > 0 || bridgeChanged {
                    self.wasActiveOnLastTick = true
                    self.onChangeCallback?()
                }
            }
        }
        rTimer.resume()
        self.reconcileTimer = rTimer
    }

    public func stopWatching() {
        decayTimer?.cancel()
        decayTimer = nil
        reconcileTimer?.cancel()
        reconcileTimer = nil
        if let stream = fsStream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            fsStream = nil
        }
        onChangeCallback = nil
    }

    private func hasActiveDecayWork() -> Bool {
        let nowTs = Date().timeIntervalSince1970
        lock.lock()
        let recentTurn = hotStore.hasTurnSince(nowTs - 310.0)
        lock.unlock()
        if recentTurn { return true }
        return bridgeStore.hasActiveWork()
    }

    private func pruneHotWindowIfNeeded() {
        let targetCutoff = Date().timeIntervalSince1970 - 8.0 * 86400.0
        lock.lock()
        if targetCutoff - hotWindowCutoff >= 3600.0 {
            hotWindowCutoff = targetCutoff
            hotStore.pruneOlderThan(targetCutoff)
            histAggCacheKey = nil
            histAggCacheVal = nil
        }
        lock.unlock()
    }

    private func checkBridgeSignatureChanged() -> Bool {
        guard bridgeStore.paths.isInstalled else { return false }
        let root = bridgeStore.paths.rootURL
        let fm = FileManager.default
        let watched = [".daemon_health.json", ".usage_quota.json", "ledger.json", "pairs.json", "bridge_config.json"]
        let sig = watched.map { name -> String in
            let p = root.appendingPathComponent(name).path
            let mt = (try? fm.attributesOfItem(atPath: p)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(name):\(Int(mt * 1000))"
        }.joined(separator: "|")
        lock.lock()
        let changed = sig != lastBridgeSignature
        lastBridgeSignature = sig
        lock.unlock()
        return changed
    }

    // MARK: - Query & Aggregation

    public func snapshot(
        range: TimeRange = .today,
        dateString: String? = nil,
        startDate: String? = nil,
        endDate: String? = nil,
        sourceFilter: String = "all",
        hostFilter: String = "all",
        launchAtLogin: Bool = false,
        now: Date = Date(),
        includeHeatmap: Bool = true,
        includeBillingAndBudget: Bool = true,
        cachedBridgeSnap: BridgeSnapshot? = nil
    ) -> DashboardPayload {
        return autoreleasepool {
            snapshotBody(
                range: range,
                dateString: dateString,
                startDate: startDate,
                endDate: endDate,
                sourceFilter: sourceFilter,
                hostFilter: hostFilter,
                launchAtLogin: launchAtLogin,
                now: now,
                includeHeatmap: includeHeatmap,
                includeBillingAndBudget: includeBillingAndBudget,
                cachedBridgeSnap: cachedBridgeSnap
            )
        }
    }

    private func snapshotBody(
        range: TimeRange,
        dateString: String?,
        startDate: String?,
        endDate: String?,
        sourceFilter: String,
        hostFilter: String,
        launchAtLogin: Bool,
        now: Date,
        includeHeatmap: Bool,
        includeBillingAndBudget: Bool,
        cachedBridgeSnap: BridgeSnapshot?
    ) -> DashboardPayload {
        let settings = settingsStore.get()
        let excludeProbes = settings.excludeVerifyProbeSessions
        let excludedProbeIds = excludeProbes ? verifyStore.allProbeSessionIds() : []
        let mutedSet = Set(settings.mutedAlertIds)

        let cal = Calendar.current
        let resolved = resolveWindow(
            range: range,
            dateString: dateString,
            startDate: startDate,
            endDate: endDate,
            now: now,
            cal: cal
        )
        let startTs = resolved.startTs
        let endTs = resolved.endTs
        let windowLabel = resolved.label
        let isSingleDay = resolved.isSingleDay
        let nowTs = now.timeIntervalSince1970

        // Determine whether this query can be answered 100% from our compact 8-day in-memory hotStore
        // (TRUE for 5h, today, 7d, menuBar, Popover; falls back to indexed SQLite for 30d / all / old dates).
        let minNeededForWindowAndBilling: TimeInterval? = {
            guard let s = startTs else { return nil }
            let billingFloor = includeBillingAndBudget ? (nowTs - 7.0 * 86400.0) : (nowTs - 900.0)
            return min(s, billingFloor)
        }()

        var priceLookup = pricing.makeFastLookup()

        // Precompute calendar boundaries for heatmap & budget before locking so zero-alloc hot pass runs once
        let todayStart = cal.startOfDay(for: now)
        let startOfTodayTs = todayStart.timeIntervalSince1970
        let monthComps = cal.dateComponents([.year, .month], from: now)
        let startOfMonthDate = cal.date(from: monthComps) ?? todayStart
        let startOfMonthTs = startOfMonthDate.timeIntervalSince1970
        let weekday = cal.component(.weekday, from: todayStart)
        let mondayOffset = (weekday + 5) % 7
        let thisMonday = cal.date(byAdding: .day, value: -mondayOffset, to: todayStart)!
        let gridStart = cal.date(byAdding: .day, value: -15 * 7, to: thisMonday)!
        let tomorrowStart = cal.date(byAdding: .day, value: 1, to: todayStart)!
        let gridStartTs = gridStart.timeIntervalSince1970
        let tomorrowTs = tomorrowStart.timeIntervalSince1970

        lock.lock()
        let tracked = fileCursors.count + jsonFileSignatures.count + (openCodeDbMtime > 0 ? 1 : 0)
        let orcaDirs = orcaSessionDirCount
        let scanMs = lastScanDurationMs
        let codexRL = latestCodexRateLimit
        let currentHotCutoff = hotWindowCutoff
        let useHotOnly = (minNeededForWindowAndBilling != nil && minNeededForWindowAndBilling! >= currentHotCutoff)
        let exportMinTs: TimeInterval? = useHotOnly ? currentHotCutoff : minNeededForWindowAndBilling

        let allTurns: [TurnRecord]
        var precomputedBilling: BillingWindowsPayload? = nil
        var precomputedHotHeatmapDays: [String: (total: Int64, reqs: Int, cost: Double, reasoning: Int64)]? = nil
        var precomputedHotTodayCost = 0.0
        var precomputedHotMonthCost = 0.0

        if useHotOnly {
            // Export ONLY turns needed for the requested window + 15m live pulse (e.g. today=7K instead of 25K!)
            // with dedupKey skipped (never read in snapshot) -> eliminates ~20 MB transient peak burst!
            let windowExportMin = min(startTs ?? currentHotCutoff, nowTs - 900.0)
            let windowExportMax: TimeInterval? = {
                guard let e = endTs else { return nil }
                return max(e, nowTs + 5.0)
            }()
            allTurns = hotStore.exportTurns(
                minTs: windowExportMin,
                maxTs: windowExportMax,
                excludeProbes: excludeProbes,
                excludedProbeIds: excludedProbeIds,
                includeDedupKey: false
            )

            // Zero-allocation POD pass over 8-day hotStore for billing windows, heatmap & monthly budget!
            if includeBillingAndBudget || includeHeatmap {
                let win5hSec: TimeInterval = 5.0 * 3600.0
                let win7dSec: TimeInterval = 7.0 * 86400.0
                let cutoff5h = nowTs - win5hSec
                let cutoff7d = nowTs - win7dSec
                let upperBound = nowTs + 5.0

                var acc5h = BucketAcc()
                var acc7d = BucketAcc()
                var oldest5h: TimeInterval? = nil
                var oldest7d: TimeInterval? = nil
                var hourlyBuckets = [Int64](repeating: 0, count: 5)
                var dailyBuckets = [Int64](repeating: 0, count: 7)

                let hotBucketer = includeHeatmap
                    ? FastDayBucketer(from: min(gridStart, startOfMonthDate), through: todayStart, calendar: cal)
                    : nil
                let hmLower = max(gridStartTs, currentHotCutoff)
                var hotDayTotals: [String: (total: Int64, reqs: Int, cost: Double, reasoning: Int64)] = [:]

                hotStore.forEachCompactTurn(
                    minTs: currentHotCutoff,
                    excludeProbes: excludeProbes,
                    excludedProbeIds: excludedProbeIds
                ) { ct, src, cid, mdl, proj in
                    if !matchesFilters(src, sourceFilter: sourceFilter, hostFilter: hostFilter) { return }
                    let cost = priceLookup.estimate(
                        model: mdl,
                        input: ct.inputTokens,
                        cacheRead: ct.cacheReadTokens,
                        cacheWrite: ct.cacheWriteTokens,
                        output: ct.outputTokens
                    )
                    let totalTok = ct.inputTokens + ct.cacheReadTokens + ct.cacheWriteTokens + ct.outputTokens

                    if includeBillingAndBudget {
                        if ct.timestamp >= cutoff7d && ct.timestamp <= upperBound {
                            let ageSec = max(0.0, nowTs - ct.timestamp)
                            acc7d.addCompact(ct, source: src, cid: cid, project: proj, cost: cost)
                            if let o7 = oldest7d {
                                if ct.timestamp < o7 { oldest7d = ct.timestamp }
                            } else {
                                oldest7d = ct.timestamp
                            }
                            dailyBuckets[6 - min(6, Int(ageSec / 86400.0))] += totalTok

                            if ct.timestamp >= cutoff5h {
                                acc5h.addCompact(ct, source: src, cid: cid, project: proj, cost: cost)
                                if let o5 = oldest5h {
                                    if ct.timestamp < o5 { oldest5h = ct.timestamp }
                                } else {
                                    oldest5h = ct.timestamp
                                }
                                hourlyBuckets[4 - min(4, Int(ageSec / 3600.0))] += totalTok
                            }
                        }
                        if ct.timestamp >= startOfMonthTs {
                            precomputedHotMonthCost += cost.costUsd
                            if ct.timestamp >= startOfTodayTs {
                                precomputedHotTodayCost += cost.costUsd
                            }
                        }
                    }

                    if includeHeatmap, let hb = hotBucketer, ct.timestamp >= hmLower && ct.timestamp < tomorrowTs {
                        let dk = hb.dayKey(for: ct.timestamp)
                        let reas = min(max(0, ct.reasoningTokens), max(0, ct.outputTokens))
                        let cur = hotDayTotals[dk] ?? (0, 0, 0.0, 0)
                        hotDayTotals[dk] = (cur.total + totalTok, cur.reqs + 1, cur.cost + cost.costUsd, cur.reasoning + reas)
                    }
                }

                if includeBillingAndBudget {
                    let resets5h: Int
                    let oldest5hStr: String?
                    if let o5 = oldest5h {
                        resets5h = min(Int(win5hSec), max(0, Int((o5 + win5hSec) - nowTs)))
                        oldest5hStr = FastTimeFormat.localDateTime(o5)
                    } else {
                        resets5h = 0; oldest5hStr = nil
                    }
                    let resets7d: Int
                    let oldest7dStr: String?
                    if let o7 = oldest7d {
                        resets7d = min(Int(win7dSec), max(0, Int((o7 + win7dSec) - nowTs)))
                        oldest7dStr = FastTimeFormat.localDateTime(o7)
                    } else {
                        resets7d = 0; oldest7dStr = nil
                    }
                    precomputedBilling = BillingWindowsPayload(
                        window5h: RollingWindow5h(stats: acc5h.finalize(), oldestTurnAt: oldest5hStr, resetsInSec: resets5h, hourlyBuckets: hourlyBuckets),
                        window7d: RollingWindow7d(stats: acc7d.finalize(), oldestTurnAt: oldest7dStr, resetsInSec: resets7d, dailyBuckets: dailyBuckets)
                    )
                }
                if includeHeatmap {
                    precomputedHotHeatmapDays = hotDayTotals
                }
            }
        } else {
            let raw = indexDB.queryTurns(startTs: minNeededForWindowAndBilling, endTs: nil)
            allTurns = excludeProbes
                ? raw.filter { !Self.isVerifyProbeTurn($0, excludedIds: excludedProbeIds) }
                : raw
        }
        lock.unlock()

        // Precompute DST-accurate local-day bucketer for window aggregation (0 ICU DateFormatter calls in hot loop)
        let bucketStartDay: Date = {
            if let s = startTs { return Date(timeIntervalSince1970: s) }
            if let minT = allTurns.min(by: { $0.timestamp < $1.timestamp })?.timestamp {
                return Date(timeIntervalSince1970: minT)
            }
            return cal.startOfDay(for: now)
        }()
        let bucketEndDay: Date = endTs.map { Date(timeIntervalSince1970: $0) } ?? now
        let windowBucketer = FastDayBucketer(from: bucketStartDay, through: bucketEndDay, calendar: cal)

        var overallAcc = BucketAcc()
        var bySourceAcc: [String: BucketAcc] = [:]
        var byHostAcc: [String: BucketAcc] = [:]
        var byModelAcc: [String: BucketAcc] = [:]
        var byProjectAcc: [String: BucketAcc] = [:]
        var byDayAcc: [String: BucketAcc] = [:]
        var byHourAcc: [String: BucketAcc] = [:]
        for h in 0..<24 {
            byHourAcc[String(format: "%02d", h)] = BucketAcc()
        }
        var toolCounts: [String: Int] = [:]
        var turnsBySession: [String: [TurnRecord]] = [:]
        let hourKeys: [String] = (0..<24).map { String(format: "%02d", $0) }

        for rec in allTurns {
            if !matchesFilters(rec.source, sourceFilter: sourceFilter, hostFilter: hostFilter) { continue }
            if let s = startTs, rec.timestamp < s { continue }
            if let e = endTs, rec.timestamp >= e { continue }

            let cost = priceLookup.estimate(
                model: rec.model,
                input: rec.inputTokens,
                cacheRead: rec.cacheReadTokens,
                cacheWrite: rec.cacheWriteTokens,
                output: rec.outputTokens
            )
            let b = windowBucketer.bucket(for: rec.timestamp)
            let dayKey = b.dayKey
            let hourKey = hourKeys[b.hour]

            overallAcc.add(rec, cost: cost)
            bySourceAcc[rec.source.rawValue, default: BucketAcc()].add(rec, cost: cost)
            byHostAcc[rec.source.host.rawValue, default: BucketAcc()].add(rec, cost: cost)
            byModelAcc[rec.model, default: BucketAcc()].add(rec, cost: cost)
            byProjectAcc[rec.project, default: BucketAcc()].add(rec, cost: cost)
            byDayAcc[dayKey, default: BucketAcc()].add(rec, cost: cost)
            byHourAcc[hourKey, default: BucketAcc()].add(rec, cost: cost)

            for tn in rec.toolNames {
                toolCounts[tn, default: 0] += 1
            }
            turnsBySession[rec.conversationId, default: []].append(rec)
        }

        // Compute alerts (split into active vs historical, respecting muted IDs) + session summary rows
        var activeAlerts: [AlertItem] = []
        var historicalAlerts: [AlertItem] = []
        var mutedCount = 0
        var sessionRows: [SessionSummaryRow] = []

        for (cid, rawTurns) in turnsBySession {
            let sorted = rawTurns.sorted {
                if $0.timestamp != $1.timestamp { return $0.timestamp < $1.timestamp }
                return $0.stepIndex < $1.stepIndex
            }
            guard let latest = sorted.last else { continue }
            let sessAlertsRaw = detectAlertsForSession(turns: sorted, settings: settings, nowTs: nowTs, priceLookup: &priceLookup)
            var unmutedSessAlerts = 0
            for a in sessAlertsRaw {
                if mutedSet.contains(a.id) {
                    mutedCount += 1
                    continue
                }
                unmutedSessAlerts += 1
                if a.isActive {
                    activeAlerts.append(a)
                } else {
                    historicalAlerts.append(a)
                }
            }

            var acc = BucketAcc()
            var modelCounts: [String: Int] = [:]
            for t in sorted {
                let c = priceLookup.estimate(
                    model: t.model,
                    input: t.inputTokens,
                    cacheRead: t.cacheReadTokens,
                    cacheWrite: t.cacheWriteTokens,
                    output: t.outputTokens
                )
                acc.add(t, cost: c)
                modelCounts[t.model, default: 0] += 1
            }
            let finalized = acc.finalize()
            let primaryModel = modelCounts.max(by: { $0.value < $1.value })?.key ?? latest.model
            let ctxWindow = latest.contextWindow ?? priceLookup.price(for: primaryModel).contextWindow
            let isLive = (nowTs - latest.timestamp) <= 120.0

            sessionRows.append(SessionSummaryRow(
                conversationId: cid,
                title: latest.title,
                project: latest.project,
                displayLabel: latest.displayLabel,
                source: latest.source.rawValue,
                model: primaryModel,
                lastActive: FastTimeFormat.localDateTime(latest.timestamp),
                isLive: isLive,
                reqs: finalized.reqs,
                input: finalized.input,
                cacheRead: finalized.cacheRead,
                cacheWrite: finalized.cacheWrite,
                output: finalized.output,
                reasoning: finalized.reasoning,
                total: finalized.total,
                activeContextTokens: latest.totalInputTokens,
                contextWindow: ctxWindow,
                cacheHitPct: finalized.cacheHitPct,
                toolCalls: finalized.toolCalls,
                estCostUsd: finalized.estCostUsd,
                alertCount: unmutedSessAlerts
            ))
        }

        let bridgeSnap = cachedBridgeSnap ?? bridgeStore.snapshot(now: now)
        if settings.enableBridgeModule && bridgeSnap.installed {
            let allBridgeAlerts = bridgeStore.activeAlerts(from: bridgeSnap, mutedIds: [])
            for ba in allBridgeAlerts {
                if mutedSet.contains(ba.id) {
                    mutedCount += 1
                } else {
                    activeAlerts.append(ba)
                }
            }
        }

        sessionRows.sort { $0.lastActive > $1.lastActive }
        let sortAlerts: (AlertItem, AlertItem) -> Bool = {
            if $0.severity != $1.severity { return $0.severity == "critical" }
            return $0.timestamp > $1.timestamp
        }
        activeAlerts.sort(by: sortAlerts)
        historicalAlerts.sort(by: sortAlerts)

        // Fill continuous day range for 7d/30d and custom multi-day ranges
        var dayItems: [NamedBucketItem] = []
        if !isSingleDay, let sTs = startTs {
            var cur = cal.startOfDay(for: Date(timeIntervalSince1970: sTs))
            let endDay: Date
            if let eTs = endTs {
                endDay = cal.startOfDay(for: Date(timeIntervalSince1970: eTs - 1))
            } else {
                endDay = cal.startOfDay(for: now)
            }
            var guardDays = 0
            while cur <= endDay && guardDays < 400 {
                let dk = FastTimeFormat.localDate(cur.timeIntervalSince1970 + 1.0)
                dayItems.append(NamedBucketItem(name: dk, stats: (byDayAcc[dk] ?? BucketAcc()).finalize()))
                guard let next = cal.date(byAdding: .day, value: 1, to: cur) else { break }
                cur = next
                guardDays += 1
            }
        } else {
            dayItems = byDayAcc.keys.sorted().map { NamedBucketItem(name: $0, stats: byDayAcc[$0]!.finalize()) }
        }

        let hourItems = (0..<24).map { h -> NamedBucketItem in
            let k = hourKeys[h]
            return NamedBucketItem(name: k, stats: (byHourAcc[k] ?? BucketAcc()).finalize())
        }

        let livePulse = computeLivePulse(allTurns: allTurns, sourceFilter: sourceFilter, hostFilter: hostFilter, now: now, priceLookup: &priceLookup)

        let billingWindows: BillingWindowsPayload
        if includeBillingAndBudget {
            billingWindows = precomputedBilling ?? computeBillingWindows(allTurns: allTurns, sourceFilter: sourceFilter, hostFilter: hostFilter, now: now, priceLookup: &priceLookup)
        } else {
            billingWindows = BillingWindowsPayload(
                window5h: RollingWindow5h(stats: BucketStats(), oldestTurnAt: nil, resetsInSec: 0, hourlyBuckets: [0, 0, 0, 0, 0]),
                window7d: RollingWindow7d(stats: BucketStats(), oldestTurnAt: nil, resetsInSec: 0, dailyBuckets: [0, 0, 0, 0, 0, 0, 0])
            )
        }

        // Compute 16-week heatmap + offline daily/monthly budget using cached historical SQLite rollups + zero-alloc hot pass
        let heatmap: HeatmapPayload
        var todayBudgetCost = 0.0
        var monthBudgetCost = 0.0

        if includeHeatmap || includeBillingAndBudget {
            let histUpperTs: TimeInterval? = exportMinTs
            let histBucketer = FastDayBucketer(from: min(gridStart, startOfMonthDate), through: todayStart, calendar: cal)

            var historicalDayTotals: [String: (total: Int64, reqs: Int, cost: Double, reasoning: Int64)] = [:]
            if let upperTs = histUpperTs, (gridStartTs < upperTs || startOfMonthTs < upperTs) {
                let histCache = loadHistoricalAggregates(
                    gridStartTs: gridStartTs,
                    monthStartTs: startOfMonthTs,
                    upperExclusiveTs: upperTs,
                    bucketer: histBucketer,
                    sourceFilter: sourceFilter,
                    hostFilter: hostFilter,
                    excludeProbes: excludeProbes,
                    excludedProbeIds: excludedProbeIds
                )
                historicalDayTotals = histCache.dayTotals
                monthBudgetCost += histCache.monthCostUsd
            }

            if includeHeatmap {
                if let hotDays = precomputedHotHeatmapDays {
                    for (dk, v) in hotDays {
                        let cur = historicalDayTotals[dk] ?? (0, 0, 0.0, 0)
                        historicalDayTotals[dk] = (cur.total + v.total, cur.reqs + v.reqs, cur.cost + v.cost, cur.reasoning + v.reasoning)
                    }
                    heatmap = computeHeatmap(
                        allTurns: [],
                        historicalDayTotals: historicalDayTotals,
                        hotLowerBoundTs: nil,
                        sourceFilter: sourceFilter,
                        hostFilter: hostFilter,
                        gridStart: gridStart,
                        todayStart: todayStart,
                        tomorrowTs: tomorrowTs,
                        cal: cal,
                        bucketer: histBucketer,
                        priceLookup: &priceLookup
                    )
                } else {
                    heatmap = computeHeatmap(
                        allTurns: allTurns,
                        historicalDayTotals: historicalDayTotals,
                        hotLowerBoundTs: histUpperTs,
                        sourceFilter: sourceFilter,
                        hostFilter: hostFilter,
                        gridStart: gridStart,
                        todayStart: todayStart,
                        tomorrowTs: tomorrowTs,
                        cal: cal,
                        bucketer: histBucketer,
                        priceLookup: &priceLookup
                    )
                }
            } else {
                heatmap = HeatmapPayload(days: [], activeDays: 0, currentStreakDays: 0, longestStreakDays: 0, peakDate: nil, peakTotal: 0, totalTokens: 0)
            }

            if useHotOnly {
                monthBudgetCost += precomputedHotMonthCost
                todayBudgetCost += precomputedHotTodayCost
            } else {
                for rec in allTurns {
                    if !matchesFilters(rec.source, sourceFilter: sourceFilter, hostFilter: hostFilter) { continue }
                    if let upperTs = histUpperTs, rec.timestamp < upperTs { continue }
                    guard rec.timestamp >= startOfMonthTs else { continue }
                    let c = priceLookup.estimate(
                        model: rec.model,
                        input: rec.inputTokens,
                        cacheRead: rec.cacheReadTokens,
                        cacheWrite: rec.cacheWriteTokens,
                        output: rec.outputTokens
                    )
                    monthBudgetCost += c.costUsd
                    if rec.timestamp >= startOfTodayTs {
                        todayBudgetCost += c.costUsd
                    }
                }
            }
        } else {
            heatmap = HeatmapPayload(days: [], activeDays: 0, currentStreakDays: 0, longestStreakDays: 0, peakDate: nil, peakTotal: 0, totalTokens: 0)
        }

        let budgetSnap = BudgetUsageSnapshot(
            todayCostUsd: (todayBudgetCost * 10000.0).rounded() / 10000.0,
            monthCostUsd: (monthBudgetCost * 10000.0).rounded() / 10000.0,
            dailyBudgetUsd: settings.dailyBudgetUsd,
            monthlyBudgetUsd: settings.monthlyBudgetUsd
        )

        return DashboardPayload(
            appName: AppInfo.name,
            appVersion: AppInfo.version,
            repoUrl: AppInfo.repoURL,
            window: windowLabel,
            range: range.rawValue,
            date: dateString,
            startDate: resolved.normStart,
            endDate: resolved.normEnd,
            isSingleDay: isSingleDay,
            sourceFilter: sourceFilter,
            hostFilter: hostFilter,
            generatedAt: FastTimeFormat.localDateTime(nowTs),
            scanMs: scanMs,
            trackedFiles: tracked,
            orcaSessionDirs: orcaDirs,
            overall: overallAcc.finalize(),
            livePulse: livePulse,
            billingWindows: billingWindows,
            heatmap: heatmap,
            alerts: Array(activeAlerts.prefix(30)),
            historicalAlerts: Array(historicalAlerts.prefix(40)),
            mutedAlertsCount: mutedCount,
            bySource: sortNamedBuckets(bySourceAcc),
            byHost: sortNamedBuckets(byHostAcc),
            byModel: sortNamedBuckets(byModelAcc),
            byProject: sortNamedBuckets(byProjectAcc),
            byDay: dayItems,
            byHour: hourItems,
            sessionsList: Array(sessionRows.prefix(150)),
            topTools: toolCounts.sorted { $0.value > $1.value }.prefix(20).map { ToolCountItem(name: $0.key, count: $0.value) },
            settings: settings,
            launchAtLogin: launchAtLogin,
            pricingRules: pricing.allEffectiveRules(),
            geminiBridge: bridgeSnap,
            codexRateLimit: codexRL,
            budgetUsage: budgetSnap
        )
    }

    private func loadHistoricalAggregates(
        gridStartTs: TimeInterval,
        monthStartTs: TimeInterval,
        upperExclusiveTs: TimeInterval,
        bucketer: FastDayBucketer,
        sourceFilter: String,
        hostFilter: String,
        excludeProbes: Bool,
        excludedProbeIds: Set<String>
    ) -> HistoricalAggCacheValue {
        let key = HistoricalAggCacheKey(
            histRev: historicalWriteRevision,
            pricingRev: pricing.revision,
            sourceFilter: sourceFilter,
            hostFilter: hostFilter,
            excludeProbes: excludeProbes,
            excludedIdsCount: excludedProbeIds.count,
            gridStartDay: FastTimeFormat.localDate(gridStartTs + 1.0),
            monthStartDay: FastTimeFormat.localDate(monthStartTs + 1.0),
            upperExclusiveSec: Int64(upperExclusiveTs)
        )
        lock.lock()
        if histAggCacheKey == key, let cached = histAggCacheVal {
            lock.unlock()
            return cached
        }
        var dayTotals: [String: (total: Int64, reqs: Int, cost: Double, reasoning: Int64)] = [:]
        var monthCost = 0.0
        var priceLookup = pricing.makeFastLookup()
        let queryStart = min(gridStartTs, monthStartTs)
        indexDB.streamHistoricalRows(startTs: queryStart, endTs: upperExclusiveTs) { row in
            if !matchesFilters(row.source, sourceFilter: sourceFilter, hostFilter: hostFilter) { return }
            if excludeProbes {
                if excludedProbeIds.contains(row.conversationId) { return }
                if row.project.count >= 9 && row.project.prefix(9).lowercased() == "ap-probe-" { return }
                if row.title.count >= 9 && row.title.prefix(9).lowercased() == "ap-probe-" { return }
            }
            let cost = priceLookup.estimate(
                model: row.model,
                input: row.inputTokens,
                cacheRead: row.cacheReadTokens,
                cacheWrite: row.cacheWriteTokens,
                output: row.outputTokens
            ).costUsd
            if row.timestamp >= monthStartTs {
                monthCost += cost
            }
            if row.timestamp >= gridStartTs {
                let dk = bucketer.dayKey(for: row.timestamp)
                let total = row.inputTokens + row.cacheReadTokens + row.cacheWriteTokens + row.outputTokens
                let reas = min(max(0, row.reasoningTokens), max(0, row.outputTokens))
                let cur = dayTotals[dk] ?? (0, 0, 0.0, 0)
                dayTotals[dk] = (cur.total + total, cur.reqs + 1, cur.cost + cost, cur.reasoning + reas)
            }
        }
        let val = HistoricalAggCacheValue(dayTotals: dayTotals, monthCostUsd: monthCost)
        histAggCacheKey = key
        histAggCacheVal = val
        lock.unlock()
        return val
    }

    public static func isVerifyProbeTurn(_ rec: TurnRecord, excludedIds: Set<String>) -> Bool {
        if excludedIds.contains(rec.conversationId) { return true }
        if rec.project.count >= 9 && rec.project.prefix(9).lowercased() == "ap-probe-" { return true }
        if rec.title.count >= 9 && rec.title.prefix(9).lowercased() == "ap-probe-" { return true }
        return false
    }

    public func livePulse(sourceFilter: String = "all", hostFilter: String = "all", now: Date = Date()) -> LivePulseSnapshot {
        let settings = settingsStore.get()
        let excludeProbes = settings.excludeVerifyProbeSessions
        let excludedProbeIds = excludeProbes ? verifyStore.allProbeSessionIds() : []
        let nowTs = now.timeIntervalSince1970
        let win15m = nowTs - 900.0
        lock.lock()
        let allTurns: [TurnRecord]
        if win15m >= hotWindowCutoff {
            allTurns = hotStore.exportTurns(minTs: win15m, excludeProbes: excludeProbes, excludedProbeIds: excludedProbeIds)
        } else {
            let raw = indexDB.queryTurns(startTs: win15m, endTs: nowTs + 5.0)
            allTurns = excludeProbes ? raw.filter { !Self.isVerifyProbeTurn($0, excludedIds: excludedProbeIds) } : raw
        }
        lock.unlock()
        var priceLookup = pricing.makeFastLookup()
        return computeLivePulse(allTurns: allTurns, sourceFilter: sourceFilter, hostFilter: hostFilter, now: now, priceLookup: &priceLookup)
    }

    public func sessionDrilldown(conversationId: String) -> SessionDrilldownPayload? {
        lock.lock()
        let sorted = indexDB.queryTurnsForSession(cid: conversationId)
        lock.unlock()
        guard let latest = sorted.last else { return nil }

        let settings = settingsStore.get()
        var priceLookup = pricing.makeFastLookup()

        var acc = BucketAcc()
        var detailRows: [TurnDetailRow] = []
        var prevHit: Double? = nil

        for (idx, t) in sorted.enumerated() {
            let c = priceLookup.estimate(
                model: t.model,
                input: t.inputTokens,
                cacheRead: t.cacheReadTokens,
                cacheWrite: t.cacheWriteTokens,
                output: t.outputTokens
            )
            acc.add(t, cost: c)

            let hit = t.cacheHitPct
            let isCliff: Bool
            if let ph = prevHit, ph >= 70.0, t.totalInputTokens >= 20_000, (ph - hit) >= settings.cacheCliffDropPct {
                isCliff = true
            } else {
                isCliff = false
            }
            if t.totalInputTokens >= 10_000 {
                prevHit = hit
            }

            detailRows.append(TurnDetailRow(
                turnNumber: idx + 1,
                stepIndex: t.stepIndex,
                timestamp: FastTimeFormat.localDateTime(t.timestamp),
                model: t.model,
                input: t.inputTokens,
                cacheRead: t.cacheReadTokens,
                cacheWrite: t.cacheWriteTokens,
                output: t.outputTokens,
                reasoning: t.reasoningTokens,
                contextTokens: t.totalInputTokens,
                cacheHitPct: (hit * 10.0).rounded() / 10.0,
                estCostUsd: (c.costUsd * 10000.0).rounded() / 10000.0,
                toolCalls: t.toolNames,
                cacheCliff: isCliff,
                outputTokPerSec: t.outputTokPerSec.map { ($0 * 10.0).rounded() / 10.0 },
                ttftSec: t.ttftSec.map { ($0 * 100.0).rounded() / 100.0 },
                durationSec: t.durationSec.map { ($0 * 100.0).rounded() / 100.0 }
            ))
        }

        let alerts = detectAlertsForSession(turns: sorted, settings: settings, nowTs: Date().timeIntervalSince1970, priceLookup: &priceLookup)
        let ctxWin = latest.contextWindow ?? priceLookup.price(for: latest.model).contextWindow
        return SessionDrilldownPayload(
            conversationId: conversationId,
            title: latest.title,
            project: latest.project,
            source: latest.source.rawValue,
            model: latest.model,
            contextWindow: ctxWin,
            overall: acc.finalize(),
            alerts: alerts,
            turns: detailRows
        )
    }

    public func exportSessionsCSV(
        range: TimeRange,
        dateString: String?,
        startDate: String? = nil,
        endDate: String? = nil,
        sourceFilter: String,
        hostFilter: String = "all"
    ) -> String {
        let snap = snapshot(
            range: range,
            dateString: dateString,
            startDate: startDate,
            endDate: endDate,
            sourceFilter: sourceFilter,
            hostFilter: hostFilter
        )
        var lines: [String] = []
        lines.append("last_active,source,project,title,conversation_id,model,reqs,total_tokens,input_tokens,cache_read_tokens,cache_write_tokens,output_tokens,reasoning_tokens,active_context_tokens,cache_hit_pct,tool_calls,est_cost_usd,alerts")
        for s in snap.sessionsList {
            let row: [String] = [
                csvEscape(s.lastActive),
                csvEscape(s.source),
                csvEscape(s.project),
                csvEscape(s.title),
                csvEscape(s.conversationId),
                csvEscape(s.model),
                "\(s.reqs)",
                "\(s.total)",
                "\(s.input)",
                "\(s.cacheRead)",
                "\(s.cacheWrite)",
                "\(s.output)",
                "\(s.reasoning)",
                "\(s.activeContextTokens)",
                String(format: "%.1f", s.cacheHitPct),
                "\(s.toolCalls)",
                String(format: "%.4f", s.estCostUsd),
                "\(s.alertCount)",
            ]
            lines.append(row.joined(separator: ","))
        }
        return "\u{FEFF}" + lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Helpers

    /// Guards against corrupt sub-250ms durations producing impossible 2000+ tok/s spikes.
    public static func isSaneTimedTurn(outputTokens: Int64, durationSec: Double) -> Bool {
        guard outputTokens > 0, durationSec >= 0.05, durationSec <= 600.0 else { return false }
        if durationSec < 0.25 && (Double(outputTokens) / durationSec) > 2000.0 {
            return false
        }
        return true
    }

    private func computeLivePulse(
        allTurns: [TurnRecord],
        sourceFilter: String,
        hostFilter: String,
        now: Date,
        priceLookup: inout PricingCatalog.FastLookup
    ) -> LivePulseSnapshot {
        let nowTs = now.timeIntervalSince1970
        let win1m = nowTs - 60.0
        let win5m = nowTs - 300.0
        let win15m = nowTs - 900.0
        let activeCutoff = nowTs - 120.0

        var tok1m: Int64 = 0
        var eff1m: Int64 = 0
        var out1m: Int64 = 0
        var reqs1m = 0
        var tok5m: Int64 = 0
        var eff5m: Int64 = 0
        var out5m: Int64 = 0
        var reqs5m = 0
        var buckets15 = [Int64](repeating: 0, count: 15)

        // Real weighted output generation speed, pure decode speed & TTFT over nested recent windows (2m -> 5m -> 15m)
        var timedOut2m: Int64 = 0, timedDur2m: Double = 0, timedReqs2m = 0
        var decOut2m: Int64 = 0, decDur2m: Double = 0, ttftSum2m: Double = 0, ttftCnt2m = 0
        var timedOut5m: Int64 = 0, timedDur5m: Double = 0, timedReqs5m = 0
        var decOut5m: Int64 = 0, decDur5m: Double = 0, ttftSum5m: Double = 0, ttftCnt5m = 0
        var timedOut15m: Int64 = 0, timedDur15m: Double = 0, timedReqs15m = 0
        var decOut15m: Int64 = 0, decDur15m: Double = 0, ttftSum15m: Double = 0, ttftCnt15m = 0

        struct SourceLiveAcc {
            var activeSessions: Set<String> = []
            var rpm1m: Int = 0
            var tpm1m: Int64 = 0
            var out2m: Int64 = 0, dur2m: Double = 0
            var decOut2m: Int64 = 0, decDur2m: Double = 0
            var ttftSum2m: Double = 0, ttftCnt2m: Int = 0
            var out5m: Int64 = 0, dur5m: Double = 0
            var decOut5m: Int64 = 0, decDur5m: Double = 0
            var ttftSum5m: Double = 0, ttftCnt5m: Int = 0
        }
        var perSourceAcc: [String: SourceLiveAcc] = [:]

        var activeMap: [String: (latest: TurnRecord, cost: Double)] = [:]

        for rec in allTurns {
            if !matchesFilters(rec.source, sourceFilter: sourceFilter, hostFilter: hostFilter) { continue }
            let chId = rec.source.channelId
            if rec.timestamp >= win15m && rec.timestamp <= nowTs + 5.0 {
                let ageSec = max(0.0, nowTs - rec.timestamp)
                let minAgo = min(14, Int(ageSec / 60.0))
                buckets15[14 - minAgo] += rec.totalTokens

                if let dur = rec.durationSec, Self.isSaneTimedTurn(outputTokens: rec.outputTokens, durationSec: dur) {
                    let saneDecode: Double? = {
                        guard let dec = rec.decodeSec, Self.isSaneTimedTurn(outputTokens: rec.outputTokens, durationSec: dec) else {
                            return nil
                        }
                        return dec
                    }()
                    timedOut15m += rec.outputTokens
                    timedDur15m += dur
                    timedReqs15m += 1
                    if let dec = saneDecode {
                        decOut15m += rec.outputTokens
                        decDur15m += dec
                    }
                    if let ttft = rec.ttftSec, ttft >= 0.01, ttft <= 300.0 {
                        ttftSum15m += ttft; ttftCnt15m += 1
                    }
                    if rec.timestamp >= win5m {
                        timedOut5m += rec.outputTokens
                        timedDur5m += dur
                        timedReqs5m += 1
                        if let dec = saneDecode {
                            decOut5m += rec.outputTokens
                            decDur5m += dec
                        }
                        if let ttft = rec.ttftSec, ttft >= 0.01, ttft <= 300.0 {
                            ttftSum5m += ttft; ttftCnt5m += 1
                        }
                        var sAcc = perSourceAcc[chId] ?? SourceLiveAcc()
                        sAcc.out5m += rec.outputTokens
                        sAcc.dur5m += dur
                        if let dec = saneDecode {
                            sAcc.decOut5m += rec.outputTokens
                            sAcc.decDur5m += dec
                        }
                        if let ttft = rec.ttftSec, ttft >= 0.01, ttft <= 300.0 {
                            sAcc.ttftSum5m += ttft; sAcc.ttftCnt5m += 1
                        }
                        perSourceAcc[chId] = sAcc
                    }
                    if rec.timestamp >= activeCutoff {
                        timedOut2m += rec.outputTokens
                        timedDur2m += dur
                        timedReqs2m += 1
                        if let dec = saneDecode {
                            decOut2m += rec.outputTokens
                            decDur2m += dec
                        }
                        if let ttft = rec.ttftSec, ttft >= 0.01, ttft <= 300.0 {
                            ttftSum2m += ttft; ttftCnt2m += 1
                        }
                        var sAcc = perSourceAcc[chId] ?? SourceLiveAcc()
                        sAcc.out2m += rec.outputTokens
                        sAcc.dur2m += dur
                        if let dec = saneDecode {
                            sAcc.decOut2m += rec.outputTokens
                            sAcc.decDur2m += dec
                        }
                        if let ttft = rec.ttftSec, ttft >= 0.01, ttft <= 300.0 {
                            sAcc.ttftSum2m += ttft; sAcc.ttftCnt2m += 1
                        }
                        perSourceAcc[chId] = sAcc
                    }
                }
            }
            if rec.timestamp >= win5m {
                tok5m += rec.totalTokens
                eff5m += rec.effectiveTokens
                out5m += rec.outputTokens
                reqs5m += 1
                if rec.timestamp >= win1m {
                    tok1m += rec.totalTokens
                    eff1m += rec.effectiveTokens
                    out1m += rec.outputTokens
                    reqs1m += 1
                    var sAcc = perSourceAcc[chId] ?? SourceLiveAcc()
                    sAcc.rpm1m += 1
                    sAcc.tpm1m += rec.totalTokens
                    perSourceAcc[chId] = sAcc
                }
            }
            if rec.timestamp >= activeCutoff {
                var sAcc = perSourceAcc[chId] ?? SourceLiveAcc()
                sAcc.activeSessions.insert(rec.conversationId)
                perSourceAcc[chId] = sAcc
                let c = priceLookup.estimate(
                    model: rec.model,
                    input: rec.inputTokens,
                    cacheRead: rec.cacheReadTokens,
                    cacheWrite: rec.cacheWriteTokens,
                    output: rec.outputTokens
                ).costUsd
                if let prev = activeMap[rec.conversationId] {
                    let newer = rec.timestamp >= prev.latest.timestamp ? rec : prev.latest
                    activeMap[rec.conversationId] = (newer, prev.cost + c)
                } else {
                    activeMap[rec.conversationId] = (rec, c)
                }
            }
        }

        let activeBySource: [ActiveSourcePulse] = perSourceAcc.compactMap { (chId, acc) in
            guard !acc.activeSessions.isEmpty || acc.rpm1m > 0 else { return nil }
            let spd: Double
            let decSpd: Double
            let ttft: Double
            if acc.dur2m > 0 {
                spd = ((Double(acc.out2m) / acc.dur2m) * 10.0).rounded() / 10.0
                decSpd = acc.decDur2m > 0 ? ((Double(acc.decOut2m) / acc.decDur2m) * 10.0).rounded() / 10.0 : 0
                ttft = acc.ttftCnt2m > 0 ? ((acc.ttftSum2m / Double(acc.ttftCnt2m)) * 100.0).rounded() / 100.0 : 0
            } else if acc.dur5m > 0 {
                spd = ((Double(acc.out5m) / acc.dur5m) * 10.0).rounded() / 10.0
                decSpd = acc.decDur5m > 0 ? ((Double(acc.decOut5m) / acc.decDur5m) * 10.0).rounded() / 10.0 : 0
                ttft = acc.ttftCnt5m > 0 ? ((acc.ttftSum5m / Double(acc.ttftCnt5m)) * 100.0).rounded() / 100.0 : 0
            } else {
                spd = 0; decSpd = 0; ttft = 0
            }
            return ActiveSourcePulse(
                channelId: chId,
                activeSessionsCount: acc.activeSessions.count,
                liveSpeedTokPerSec: spd,
                liveDecodeTokPerSec: decSpd,
                liveTtftSec: ttft,
                rpm1m: acc.rpm1m,
                totalTpm1m: acc.tpm1m
            )
        }.sorted { lhs, rhs in
            if lhs.activeSessionsCount != rhs.activeSessionsCount {
                return lhs.activeSessionsCount > rhs.activeSessionsCount
            }
            return lhs.totalTpm1m > rhs.totalTpm1m
        }

        let activeList = activeMap.values
            .sorted { $0.latest.timestamp > $1.latest.timestamp }
            .prefix(8)
            .map { entry -> ActiveSessionPulse in
                let r = entry.latest
                let ctxWin = r.contextWindow ?? priceLookup.price(for: r.model).contextWindow
                return ActiveSessionPulse(
                    conversationId: r.conversationId,
                    title: r.title,
                    project: r.project,
                    displayLabel: r.displayLabel,
                    source: r.source.rawValue,
                    model: r.model,
                    activeContextTokens: r.totalInputTokens,
                    contextWindow: ctxWin,
                    cacheHitPct: (r.cacheHitPct * 10.0).rounded() / 10.0,
                    lastActiveSecondsAgo: max(0, Int((nowTs - r.timestamp).rounded())),
                    estCostUsd: (entry.cost * 1000.0).rounded() / 1000.0
                )
            }

        let liveSpeed: Double
        let liveDecodeSpeed: Double
        let liveTimedReqs: Int
        let liveWindow: String
        let liveTtft: Double
        if timedDur2m > 0 {
            liveSpeed = ((Double(timedOut2m) / timedDur2m) * 10.0).rounded() / 10.0
            liveDecodeSpeed = decDur2m > 0 ? ((Double(decOut2m) / decDur2m) * 10.0).rounded() / 10.0 : 0
            liveTimedReqs = timedReqs2m
            liveWindow = "2m"
            liveTtft = ttftCnt2m > 0 ? ((ttftSum2m / Double(ttftCnt2m)) * 100.0).rounded() / 100.0 : 0
        } else if timedDur5m > 0 {
            liveSpeed = ((Double(timedOut5m) / timedDur5m) * 10.0).rounded() / 10.0
            liveDecodeSpeed = decDur5m > 0 ? ((Double(decOut5m) / decDur5m) * 10.0).rounded() / 10.0 : 0
            liveTimedReqs = timedReqs5m
            liveWindow = "5m"
            liveTtft = ttftCnt5m > 0 ? ((ttftSum5m / Double(ttftCnt5m)) * 100.0).rounded() / 100.0 : 0
        } else if timedDur15m > 0 {
            liveSpeed = ((Double(timedOut15m) / timedDur15m) * 10.0).rounded() / 10.0
            liveDecodeSpeed = decDur15m > 0 ? ((Double(decOut15m) / decDur15m) * 10.0).rounded() / 10.0 : 0
            liveTimedReqs = timedReqs15m
            liveWindow = "15m"
            liveTtft = ttftCnt15m > 0 ? ((ttftSum15m / Double(ttftCnt15m)) * 100.0).rounded() / 100.0 : 0
        } else {
            liveSpeed = 0
            liveDecodeSpeed = 0
            liveTimedReqs = 0
            liveWindow = "idle"
            liveTtft = 0
        }

        return LivePulseSnapshot(
            liveSpeedTokPerSec: liveSpeed,
            liveDecodeTokPerSec: liveDecodeSpeed,
            liveTimedReqs: liveTimedReqs,
            liveSpeedWindow: liveWindow,
            liveTtftSec: liveTtft,
            totalTokPerSec1m: ((Double(tok1m) / 60.0) * 10.0).rounded() / 10.0,
            totalTokPerSec5m: ((Double(tok5m) / 300.0) * 10.0).rounded() / 10.0,
            totalTpm1m: tok1m,
            totalTpm5m: tok5m / 5,
            effectiveTokPerSec1m: ((Double(eff1m) / 60.0) * 10.0).rounded() / 10.0,
            effectiveTokPerSec5m: ((Double(eff5m) / 300.0) * 10.0).rounded() / 10.0,
            effectiveTpm1m: eff1m,
            effectiveTpm5m: eff5m / 5,
            outputTokPerSec1m: ((Double(out1m) / 60.0) * 10.0).rounded() / 10.0,
            outputTokPerSec5m: ((Double(out5m) / 300.0) * 10.0).rounded() / 10.0,
            outputTpm1m: out1m,
            outputTpm5m: out5m / 5,
            rpm1m: reqs1m,
            rpm5m: ((Double(reqs5m) / 5.0) * 10.0).rounded() / 10.0,
            reqs5m: reqs5m,
            activeSessionsCount: activeMap.count,
            activeSessions: activeList,
            activeBySource: activeBySource,
            recentMinutes15: buckets15,
            updatedAt: FastTimeFormat.localDateTime(nowTs)
        )
    }

    private func computeBillingWindows(
        allTurns: [TurnRecord],
        sourceFilter: String,
        hostFilter: String,
        now: Date,
        priceLookup: inout PricingCatalog.FastLookup
    ) -> BillingWindowsPayload {
        let nowTs = now.timeIntervalSince1970
        let win5hSec: TimeInterval = 5.0 * 3600.0
        let win7dSec: TimeInterval = 7.0 * 86400.0
        let cutoff5h = nowTs - win5hSec
        let cutoff7d = nowTs - win7dSec
        let upperBound = nowTs + 5.0

        var acc5h = BucketAcc()
        var acc7d = BucketAcc()
        var oldest5h: TimeInterval? = nil
        var oldest7d: TimeInterval? = nil
        var hourlyBuckets = [Int64](repeating: 0, count: 5)
        var dailyBuckets = [Int64](repeating: 0, count: 7)

        for rec in allTurns {
            if !matchesFilters(rec.source, sourceFilter: sourceFilter, hostFilter: hostFilter) { continue }
            if rec.timestamp < cutoff7d || rec.timestamp > upperBound { continue }

            let cost = priceLookup.estimate(
                model: rec.model,
                input: rec.inputTokens,
                cacheRead: rec.cacheReadTokens,
                cacheWrite: rec.cacheWriteTokens,
                output: rec.outputTokens
            )
            let ageSec = max(0.0, nowTs - rec.timestamp)

            acc7d.add(rec, cost: cost)
            if let o7 = oldest7d {
                if rec.timestamp < o7 { oldest7d = rec.timestamp }
            } else {
                oldest7d = rec.timestamp
            }
            let dayAgo = min(6, Int(ageSec / 86400.0))
            dailyBuckets[6 - dayAgo] += rec.totalTokens

            if rec.timestamp >= cutoff5h {
                acc5h.add(rec, cost: cost)
                if let o5 = oldest5h {
                    if rec.timestamp < o5 { oldest5h = rec.timestamp }
                } else {
                    oldest5h = rec.timestamp
                }
                let hourAgo = min(4, Int(ageSec / 3600.0))
                hourlyBuckets[4 - hourAgo] += rec.totalTokens
            }
        }

        let resets5h: Int
        let oldest5hStr: String?
        if let o5 = oldest5h {
            resets5h = min(Int(win5hSec), max(0, Int((o5 + win5hSec) - nowTs)))
            oldest5hStr = FastTimeFormat.localDateTime(o5)
        } else {
            resets5h = 0
            oldest5hStr = nil
        }

        let resets7d: Int
        let oldest7dStr: String?
        if let o7 = oldest7d {
            resets7d = min(Int(win7dSec), max(0, Int((o7 + win7dSec) - nowTs)))
            oldest7dStr = FastTimeFormat.localDateTime(o7)
        } else {
            resets7d = 0
            oldest7dStr = nil
        }

        return BillingWindowsPayload(
            window5h: RollingWindow5h(
                stats: acc5h.finalize(),
                oldestTurnAt: oldest5hStr,
                resetsInSec: resets5h,
                hourlyBuckets: hourlyBuckets
            ),
            window7d: RollingWindow7d(
                stats: acc7d.finalize(),
                oldestTurnAt: oldest7dStr,
                resetsInSec: resets7d,
                dailyBuckets: dailyBuckets
            )
        )
    }

    /// Computes a 16-week calendar-aligned (Monday..Sunday) daily consumption heatmap ending on `now`'s local date,
    /// combining cached historical SQLite rollups with hot in-memory turns.
    private func computeHeatmap(
        allTurns: [TurnRecord],
        historicalDayTotals: [String: (total: Int64, reqs: Int, cost: Double, reasoning: Int64)],
        hotLowerBoundTs: TimeInterval?,
        sourceFilter: String,
        hostFilter: String,
        gridStart: Date,
        todayStart: Date,
        tomorrowTs: TimeInterval,
        cal: Calendar,
        bucketer: FastDayBucketer,
        priceLookup: inout PricingCatalog.FastLookup
    ) -> HeatmapPayload {
        let gridStartTs = gridStart.timeIntervalSince1970
        let effectiveLower = max(gridStartTs, hotLowerBoundTs ?? gridStartTs)

        var dayTotals = historicalDayTotals
        for rec in allTurns {
            if !matchesFilters(rec.source, sourceFilter: sourceFilter, hostFilter: hostFilter) { continue }
            if rec.timestamp < effectiveLower || rec.timestamp >= tomorrowTs { continue }
            let dk = bucketer.dayKey(for: rec.timestamp)
            let cost = priceLookup.estimate(
                model: rec.model,
                input: rec.inputTokens,
                cacheRead: rec.cacheReadTokens,
                cacheWrite: rec.cacheWriteTokens,
                output: rec.outputTokens
            ).costUsd
            let cur = dayTotals[dk] ?? (0, 0, 0.0, 0)
            let reas = min(max(0, rec.reasoningTokens), max(0, rec.outputTokens))
            dayTotals[dk] = (cur.total + rec.totalTokens, cur.reqs + 1, cur.cost + cost, cur.reasoning + reas)
        }

        // Build ordered continuous day list from gridStart (Monday) through todayStart (inclusive)
        var rawCells: [HeatmapDayCell] = []
        var nonZeroTotals: [Int64] = []
        var peakDate: String? = nil
        var peakTotal: Int64 = 0
        var totalTokens: Int64 = 0
        var activeDays = 0

        var cur = gridStart
        var guardDays = 0
        while cur <= todayStart && guardDays < 120 {
            let dk = FastTimeFormat.localDate(cur.timeIntervalSince1970 + 1.0)
            let entry = dayTotals[dk] ?? (0, 0, 0.0, 0)
            let roundedCost = (entry.cost * 1000.0).rounded() / 1000.0
            rawCells.append(HeatmapDayCell(
                date: dk,
                total: entry.total,
                reqs: entry.reqs,
                estCostUsd: roundedCost,
                reasoning: entry.reasoning,
                level: 0
            ))
            if entry.total > 0 {
                activeDays += 1
                totalTokens += entry.total
                nonZeroTotals.append(entry.total)
                if entry.total >= peakTotal {
                    peakTotal = entry.total
                    peakDate = dk
                }
            }
            guard let next = cal.date(byAdding: .day, value: 1, to: cur) else { break }
            cur = next
            guardDays += 1
        }

        // Quantize non-zero totals into levels 1..4 (quartiles when well-spread, else sqrt/power scale)
        nonZeroTotals.sort()
        let nzCount = nonZeroTotals.count
        var useQuartiles = false
        var p25: Int64 = 0
        var p50: Int64 = 0
        var p75: Int64 = 0
        if nzCount >= 4 {
            p25 = nonZeroTotals[Int(Double(nzCount - 1) * 0.25)]
            p50 = nonZeroTotals[Int(Double(nzCount - 1) * 0.50)]
            p75 = nonZeroTotals[Int(Double(nzCount - 1) * 0.75)]
            if p25 > 0 && p50 > p25 && p75 > p50 {
                useQuartiles = true
            }
        }

        for idx in rawCells.indices {
            let v = rawCells[idx].total
            guard v > 0 else {
                rawCells[idx].level = 0
                continue
            }
            if useQuartiles {
                if v <= p25 { rawCells[idx].level = 1 }
                else if v <= p50 { rawCells[idx].level = 2 }
                else if v <= p75 { rawCells[idx].level = 3 }
                else { rawCells[idx].level = 4 }
            } else {
                let ratio = peakTotal > 0 ? pow(Double(v) / Double(peakTotal), 0.5) : 0.0
                if ratio > 0.75 { rawCells[idx].level = 4 }
                else if ratio > 0.50 { rawCells[idx].level = 3 }
                else if ratio > 0.25 { rawCells[idx].level = 2 }
                else { rawCells[idx].level = 1 }
            }
        }

        // Longest streak across the window
        var longestStreak = 0
        var running = 0
        for cell in rawCells {
            if cell.total > 0 {
                running += 1
                if running > longestStreak { longestStreak = running }
            } else {
                running = 0
            }
        }

        // Current streak (counting backwards from today, or yesterday if today has 0 activity yet)
        var currentStreak = 0
        if !rawCells.isEmpty {
            var idx = rawCells.count - 1
            if rawCells[idx].total == 0 && idx > 0 && rawCells[idx - 1].total > 0 {
                idx -= 1
            }
            while idx >= 0 && rawCells[idx].total > 0 {
                currentStreak += 1
                idx -= 1
            }
        }

        return HeatmapPayload(
            days: rawCells,
            activeDays: activeDays,
            currentStreakDays: currentStreak,
            longestStreakDays: longestStreak,
            peakDate: peakDate,
            peakTotal: peakTotal,
            totalTokens: totalTokens
        )
    }

    private func detectAlertsForSession(
        turns: [TurnRecord],
        settings: AppSettings,
        nowTs: TimeInterval,
        priceLookup: inout PricingCatalog.FastLookup
    ) -> [AlertItem] {
        guard let latest = turns.last else { return [] }
        var alerts: [AlertItem] = []
        let activeCutoff = nowTs - Double(settings.activeAlertWindowMinutes * 60)
        let sessionIsActive = latest.timestamp >= activeCutoff

        // 1. Context Watermark Alert
        let ctx = latest.totalInputTokens
        let ctxWin = latest.contextWindow ?? priceLookup.price(for: latest.model).contextWindow
        let ratio = ctxWin > 0 ? Double(ctx) / Double(ctxWin) : 0.0
        if ctx >= settings.contextCriticalThreshold || ratio >= 0.75 {
            alerts.append(AlertItem(
                id: "ctx:\(latest.conversationId)",
                severity: "critical",
                kind: "context_watermark",
                isActive: sessionIsActive,
                conversationId: latest.conversationId,
                title: latest.title,
                project: latest.project,
                displayLabel: latest.displayLabel,
                source: latest.source.rawValue,
                message: "高上下文水位 \(formatCompact(ctx))（建议 /compact 或开新会话）",
                detail: "当前输入上下文占窗口 \(Int((ratio * 100).rounded()))%（阈值 \(formatCompact(settings.contextCriticalThreshold)) / 窗口 \(formatCompact(ctxWin))）。",
                timestamp: FastTimeFormat.localDateTime(latest.timestamp)
            ))
        } else if ctx >= settings.contextWarnThreshold || ratio >= 0.60 {
            alerts.append(AlertItem(
                id: "ctx:\(latest.conversationId)",
                severity: "warning",
                kind: "context_watermark",
                isActive: sessionIsActive,
                conversationId: latest.conversationId,
                title: latest.title,
                project: latest.project,
                displayLabel: latest.displayLabel,
                source: latest.source.rawValue,
                message: "上下文水位偏高 \(formatCompact(ctx))",
                detail: "超过 \(formatCompact(settings.contextWarnThreshold)) 警戒线（窗口占比 \(Int((ratio * 100).rounded()))%），注意控制大图读取或适时压缩。",
                timestamp: FastTimeFormat.localDateTime(latest.timestamp)
            ))
        }

        // 2. Cache-Hit Cliff Alert (check last 12 turns for sudden cache invalidation)
        var prevHit: Double? = nil
        let recentSlice = turns.suffix(12)
        for t in recentSlice {
            let hit = t.cacheHitPct
            if let ph = prevHit, ph >= 70.0, t.totalInputTokens >= 20_000, (ph - hit) >= settings.cacheCliffDropPct {
                alerts.append(AlertItem(
                    id: "cliff:\(t.conversationId):\(t.stepIndex)",
                    severity: "warning",
                    kind: "cache_cliff",
                    isActive: t.timestamp >= activeCutoff,
                    conversationId: t.conversationId,
                    title: t.title,
                    project: t.project,
                    displayLabel: t.displayLabel,
                    source: t.source.rawValue,
                    message: "缓存命中率断崖：\(String(format: "%.0f%% → %.0f%%", ph, hit))",
                    detail: "Step #\(t.stepIndex) 重新输入 \(formatCompact(t.inputTokens))（可能因切换模型、会话超时或读入大图导致 Prompt Cache 失效）。",
                    timestamp: FastTimeFormat.localDateTime(t.timestamp)
                ))
            }
            if t.totalInputTokens >= 10_000 {
                prevHit = hit
            }
        }

        return alerts
    }

    private func matchesFilters(_ src: AgentSource, sourceFilter: String, hostFilter: String) -> Bool {
        let agentOk: Bool
        switch sourceFilter {
        case "all", "": agentOk = true
        case "antigravity", "agy": agentOk = (src.family == "antigravity")
        case "claude": agentOk = (src.family == "claude")
        case "codex": agentOk = (src.family == "codex")
        case "pi": agentOk = (src.family == "pi")
        case "gemini", "gemini-cli": agentOk = (src == .geminiCli)
        case "opencode": agentOk = (src == .openCode)
        case "cline": agentOk = (src == .cline)
        case "orca": agentOk = (src.host == .orca)
        case "native": agentOk = (src.host == .native)
        case "app", "agy-app": agentOk = (src == .agyApp)
        case "agy-orca": agentOk = (src == .agyOrca)
        case "cli", "agy-cli": agentOk = (src == .agyCli)
        case "ide", "agy-ide": agentOk = (src == .agyIde)
        default: agentOk = (src.rawValue == sourceFilter)
        }
        guard agentOk else { return false }

        switch hostFilter {
        case "all", "": return true
        case "native": return src.host == .native
        case "orca": return src.host == .orca
        default: return true
        }
    }

    private func resolveWindow(
        range: TimeRange,
        dateString: String?,
        startDate: String?,
        endDate: String?,
        now: Date,
        cal: Calendar
    ) -> (startTs: TimeInterval?, endTs: TimeInterval?, label: String, isSingleDay: Bool, normStart: String?, normEnd: String?) {
        let rawS = startDate?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawE = endDate?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasCustomDate = (rawS?.isEmpty == false) || (rawE?.isEmpty == false) || (dateString?.isEmpty == false)

        if hasCustomDate {
            let dayFmt = DateFormatter()
            dayFmt.dateFormat = "yyyy-MM-dd"
            dayFmt.timeZone = cal.timeZone

            let parsedS = (rawS?.isEmpty == false) ? dayFmt.date(from: rawS!) : nil
            let parsedE = (rawE?.isEmpty == false) ? dayFmt.date(from: rawE!) : nil
            if parsedS != nil || parsedE != nil {
                var d1 = cal.startOfDay(for: parsedS ?? parsedE!)
                var d2 = cal.startOfDay(for: parsedE ?? parsedS!)
                if d1 > d2 { swap(&d1, &d2) }
                let endExcl = cal.date(byAdding: .day, value: 1, to: d2)!
                let sStr = FastTimeFormat.localDate(d1.timeIntervalSince1970 + 1.0)
                let eStr = FastTimeFormat.localDate(d2.timeIntervalSince1970 + 1.0)
                let single = (sStr == eStr)
                let label = single ? sStr : "\(sStr) ~ \(eStr)"
                return (d1.timeIntervalSince1970, endExcl.timeIntervalSince1970, label, single, sStr, eStr)
            }

            if let ds = dateString, !ds.isEmpty, let parsedDate = dayFmt.date(from: ds) {
                let start = cal.startOfDay(for: parsedDate)
                let end = cal.date(byAdding: .day, value: 1, to: start)!
                return (start.timeIntervalSince1970, end.timeIntervalSince1970, ds, true, ds, ds)
            }
        }

        let todayStart = cal.startOfDay(for: now)
        let todayStr = FastTimeFormat.localDate(todayStart.timeIntervalSince1970 + 1.0)
        switch range {
        case .fiveHours:
            let start = now.addingTimeInterval(-5.0 * 3600.0)
            let label = "近 5 小时 (\(FastTimeFormat.localHourMinute(start.timeIntervalSince1970)) ~ \(FastTimeFormat.localHourMinute(now.timeIntervalSince1970)))"
            return (start.timeIntervalSince1970, nil, label, true, nil, nil)
        case .today:
            return (todayStart.timeIntervalSince1970, nil, "今天 (\(todayStr))", true, todayStr, todayStr)
        case .sevenDays:
            let start = cal.date(byAdding: .day, value: -6, to: todayStart)!
            let sStr = FastTimeFormat.localDate(start.timeIntervalSince1970 + 1.0)
            return (start.timeIntervalSince1970, nil, "近 7 天 (\(sStr) ~ \(todayStr))", false, sStr, todayStr)
        case .thirtyDays:
            let start = cal.date(byAdding: .day, value: -29, to: todayStart)!
            let sStr = FastTimeFormat.localDate(start.timeIntervalSince1970 + 1.0)
            return (start.timeIntervalSince1970, nil, "近 30 天 (\(sStr) ~ \(todayStr))", false, sStr, todayStr)
        case .all:
            return (nil, nil, "全部历史", false, nil, nil)
        }
    }

    private func sortNamedBuckets(_ map: [String: BucketAcc]) -> [NamedBucketItem] {
        map.map { NamedBucketItem(name: $0.key, stats: $0.value.finalize()) }
            .sorted { $0.stats.total > $1.stats.total }
    }

    private func csvEscape(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    /// Returns distinct models observed in telemetry grouped by verify agent key (`codex`, `pi`, `claude`, `agy`),
    /// sorted by most-recently-used then request count descending.
    public func recentModelsByVerifyAgent() -> [String: [String]] {
        lock.lock()
        let result = indexDB.queryRecentModelsByVerifyAgent()
        lock.unlock()
        return result
    }
}

private struct BucketAcc {
    var reqs: Int = 0
    var input: Int64 = 0
    var cacheRead: Int64 = 0
    var cacheWrite: Int64 = 0
    var output: Int64 = 0
    var reasoning: Int64 = 0
    var toolCalls: Int = 0
    var sessions: Set<String> = []
    var projects: Set<String> = []
    var sources: Set<String> = []
    var costUsd: Double = 0
    var cacheSavedUsd: Double = 0
    var timedReqs: Int = 0
    var timedOutputTokens: Int64 = 0
    var timedDurationSec: Double = 0
    var ttftCount: Int = 0
    var ttftSumSec: Double = 0

    mutating func addCompact(_ ct: CompactHotStore.CompactTurn, source: AgentSource, cid: String, project: String, cost: CostResult) {
        reqs += 1
        input += ct.inputTokens
        cacheRead += ct.cacheReadTokens
        cacheWrite += ct.cacheWriteTokens
        output += ct.outputTokens
        reasoning += min(max(0, ct.reasoningTokens), max(0, ct.outputTokens))
        toolCalls += Int(ct.toolCount)
        sessions.insert(cid)
        if project != "(无工作区)" { projects.insert(project) }
        sources.insert(source.rawValue)
        costUsd += cost.costUsd
        cacheSavedUsd += cost.cacheSavedUsd
        if (ct.flags & 2) != 0 {
            let dur = Double(ct.durationSec)
            if TelemetryStore.isSaneTimedTurn(outputTokens: ct.outputTokens, durationSec: dur) {
                timedReqs += 1
                timedOutputTokens += ct.outputTokens
                timedDurationSec += dur
            }
        }
        if (ct.flags & 4) != 0 {
            let ttft = Double(ct.ttftSec)
            if ttft >= 0.01, ttft <= 300.0 {
                ttftCount += 1
                ttftSumSec += ttft
            }
        }
    }

    mutating func add(_ rec: TurnRecord, cost: CostResult) {
        reqs += 1
        input += rec.inputTokens
        cacheRead += rec.cacheReadTokens
        cacheWrite += rec.cacheWriteTokens
        output += rec.outputTokens
        reasoning += min(max(0, rec.reasoningTokens), max(0, rec.outputTokens))
        toolCalls += rec.toolNames.count
        sessions.insert(rec.conversationId)
        if rec.project != "(无工作区)" { projects.insert(rec.project) }
        sources.insert(rec.source.rawValue)
        costUsd += cost.costUsd
        cacheSavedUsd += cost.cacheSavedUsd
        if let dur = rec.durationSec, TelemetryStore.isSaneTimedTurn(outputTokens: rec.outputTokens, durationSec: dur) {
            timedReqs += 1
            timedOutputTokens += rec.outputTokens
            timedDurationSec += dur
        }
        if let ttft = rec.ttftSec, ttft >= 0.01, ttft <= 300.0 {
            ttftCount += 1
            ttftSumSec += ttft
        }
    }

    func finalize() -> BucketStats {
        let totalIn = input + cacheRead + cacheWrite
        let total = totalIn + output
        let hitDenom = input + cacheRead
        let hit = hitDenom > 0 ? (Double(cacheRead) / Double(hitDenom)) * 100.0 : 0.0
        let clampedReasoning = min(reasoning, output)
        let reasPct = output > 0 ? (Double(clampedReasoning) / Double(output)) * 100.0 : 0.0
        let avgSpeed = timedDurationSec > 0 ? ((Double(timedOutputTokens) / timedDurationSec) * 10.0).rounded() / 10.0 : 0.0
        let avgTtft = ttftCount > 0 ? ((ttftSumSec / Double(ttftCount)) * 100.0).rounded() / 100.0 : 0.0
        return BucketStats(
            reqs: reqs,
            input: input,
            cacheRead: cacheRead,
            cacheWrite: cacheWrite,
            output: output,
            reasoning: clampedReasoning,
            reasoningPct: (reasPct * 10.0).rounded() / 10.0,
            total: total,
            cacheHitPct: (hit * 10.0).rounded() / 10.0,
            toolCalls: toolCalls,
            sessions: sessions.count,
            projects: projects.count,
            sources: sources.sorted(),
            avgContext: reqs > 0 ? totalIn / Int64(reqs) : 0,
            avgOutput: reqs > 0 ? output / Int64(reqs) : 0,
            estCostUsd: (costUsd * 1000.0).rounded() / 1000.0,
            estCacheSavedUsd: (cacheSavedUsd * 1000.0).rounded() / 1000.0,
            avgOutputTokPerSec: avgSpeed,
            avgTtftSec: avgTtft,
            timedReqs: timedReqs
        )
    }
}

public func formatCompact(_ n: Int64) -> String {
    let absN = abs(n)
    if absN >= 1_000_000_000 { return String(format: "%.2fB", Double(n) / 1e9) }
    if absN >= 1_000_000 { return String(format: "%.2fM", Double(n) / 1e6) }
    if absN >= 1_000 { return String(format: "%.1fK", Double(n) / 1e3) }
    return "\(n)"
}

public func formatRatePerSec(_ v: Double) -> String {
    let a = abs(v)
    if a >= 1_000_000 { return String(format: "%.2fM", v / 1e6) }
    if a >= 100_000 { return String(format: "%.0fK", v / 1e3) }
    if a >= 1_000 { return String(format: "%.1fK", v / 1e3) }
    if a >= 10 { return String(format: "%.0f", v) }
    if a > 0 { return String(format: "%.1f", v) }
    return "0"
}

public func formatCountdown(_ sec: Int) -> String {
    let s = max(0, sec)
    if s == 0 { return "0m" }
    let days = s / 86_400
    let hours = (s % 86_400) / 3_600
    let mins = (s % 3_600) / 60
    if days > 0 {
        return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
    }
    if hours > 0 {
        return mins > 0 ? "\(hours)h \(mins)m" : "\(hours)h"
    }
    if mins > 0 {
        return "\(mins)m"
    }
    return "<1m"
}
