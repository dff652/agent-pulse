import Foundation
import SQLite3

private let SQLITE_TRANSIENT_PTR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Persistent, auto-rebuildable local SQLite materialized index (`~/.cache/agent-pulse/index-v1.sqlite`).
/// Eliminates full-corpus re-parsing on cold start (18s -> <100ms) and keeps TelemetryStore RAM O(hot window)
/// instead of O(all historical turns forever). Original agent logs remain the sole source of truth.
final class TelemetryIndexDB {
    static let schemaVersion = "1"

    let dbURL: URL
    private var db: OpaquePointer?

    struct PersistedCursorExtra: Codable {
        var currentModel: String
        var currentContextWindow: Int64?
        var claudeStepCounter: Int
        var codexLastTotalInput: Int64
        var codexLastTotalCached: Int64
        var codexLastTotalOutput: Int64
        var codexPendingTools: [String]
        var codexStepCounter: Int
        var piStepCounter: Int
        var geminiStepCounter: Int
        var lastRequestStartTs: TimeInterval?
        var firstItemStartTs: TimeInterval?
        var trailingBase64: String?
    }

    struct PersistedState {
        var fileCursors: [String: FileCursor] = [:]
        var convDbMtimes: [String: TimeInterval] = [:]
        var convDbMaxIdx: [String: Int] = [:]
        var jsonFileSignatures: [String: (mtime: TimeInterval, size: UInt64)] = [:]
        var dbMtimes: [String: TimeInterval] = [:]
        var dbMeta: [String: (title: String, project: String)] = [:]
        var openCodeDbMtime: TimeInterval = 0
        var orcaDomainDbMtime: TimeInterval = 0
        var piModelsStoreMtime: TimeInterval = 0
        var geminiProjectsMtime: TimeInterval = 0
        var latestCodexRateLimit: CodexRateLimitSnapshot? = nil
    }

    struct HistoricalRollupRow {
        var timestamp: TimeInterval
        var source: AgentSource
        var model: String
        var project: String
        var title: String
        var conversationId: String
        var inputTokens: Int64
        var cacheReadTokens: Int64
        var cacheWriteTokens: Int64
        var outputTokens: Int64
        var reasoningTokens: Int64
    }

    init(dbURL: URL) {
        self.dbURL = dbURL
        openOrRebuild()
    }

    deinit {
        close()
    }

    func close() {
        if let h = db {
            sqlite3_close(h)
            db = nil
        }
    }

    var isOpen: Bool { db != nil }

    private func openOrRebuild() {
        let fm = FileManager.default
        try? fm.createDirectory(at: dbURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if openConnection() && ensureSchemaValid() {
            return
        }
        // Schema mismatch or corrupt cache: wipe and recreate cleanly from source logs
        close()
        try? fm.removeItem(at: dbURL)
        try? fm.removeItem(atPath: dbURL.path + "-wal")
        try? fm.removeItem(atPath: dbURL.path + "-shm")
        if openConnection() {
            _ = ensureSchemaValid()
        }
    }

    private func openConnection() -> Bool {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(dbURL.path, &handle, flags, nil) == SQLITE_OK, let h = handle else {
            if let h = handle { sqlite3_close(h) }
            return false
        }
        db = h
        sqlite3_busy_timeout(h, 1500)
        // Cap SQLite page cache to ~1 MB and disable mmap so virtual/physical footprint stays minimal
        exec("PRAGMA journal_mode = WAL;")
        exec("PRAGMA synchronous = NORMAL;")
        exec("PRAGMA temp_store = MEMORY;")
        exec("PRAGMA cache_size = -1000;")
        exec("PRAGMA mmap_size = 0;")
        return true
    }

    @discardableResult
    private func exec(_ sql: String) -> Bool {
        guard let h = db else { return false }
        return sqlite3_exec(h, sql, nil, nil, nil) == SQLITE_OK
    }

    private func ensureSchemaValid() -> Bool {
        guard let h = db else { return false }
        // Check existing schema version if meta table exists
        var existingVer: String? = nil
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(h, "SELECT val FROM meta WHERE key = 'schema_version';", -1, &stmt, nil) == SQLITE_OK,
           let q = stmt {
            if sqlite3_step(q) == SQLITE_ROW, let ptr = sqlite3_column_text(q, 0) {
                existingVer = String(cString: ptr)
            }
            sqlite3_finalize(q)
        }
        if let v = existingVer, v != Self.schemaVersion {
            return false
        }

        let ddl = """
        CREATE TABLE IF NOT EXISTS meta (
            key TEXT PRIMARY KEY,
            val TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS file_cursors (
            path TEXT PRIMARY KEY,
            source TEXT NOT NULL,
            cid TEXT NOT NULL,
            project TEXT NOT NULL,
            title TEXT NOT NULL,
            inode INTEGER NOT NULL,
            offset INTEGER NOT NULL,
            mtime REAL NOT NULL,
            extra_json TEXT
        );
        CREATE TABLE IF NOT EXISTS conv_db_state (
            db_path TEXT PRIMARY KEY,
            mtime REAL NOT NULL,
            max_idx INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS kv_mtimes (
            key TEXT PRIMARY KEY,
            mtime REAL NOT NULL,
            size INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS db_meta (
            cid TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            project TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS turns (
            dedup_key TEXT PRIMARY KEY,
            cid TEXT NOT NULL,
            step_idx INTEGER NOT NULL,
            ts REAL NOT NULL,
            source TEXT NOT NULL,
            model TEXT NOT NULL,
            project TEXT NOT NULL,
            title TEXT NOT NULL,
            input_tok INTEGER NOT NULL,
            cache_read INTEGER NOT NULL,
            cache_write INTEGER NOT NULL,
            output_tok INTEGER NOT NULL,
            reasoning_tok INTEGER NOT NULL,
            tool_names TEXT NOT NULL,
            ctx_window INTEGER,
            dur_sec REAL,
            ttft_sec REAL,
            decode_sec REAL
        );
        CREATE INDEX IF NOT EXISTS idx_turns_ts ON turns(ts);
        CREATE INDEX IF NOT EXISTS idx_turns_cid ON turns(cid, ts, step_idx);
        """
        guard exec(ddl) else { return false }
        if existingVer == nil {
            setMeta(key: "schema_version", val: Self.schemaVersion)
        }
        return true
    }

    func setMeta(key: String, val: String) {
        guard let h = db else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(h, "INSERT OR REPLACE INTO meta (key, val) VALUES (?, ?);", -1, &stmt, nil) == SQLITE_OK,
              let q = stmt else { return }
        defer { sqlite3_finalize(q) }
        sqlite3_bind_text(q, 1, key, -1, SQLITE_TRANSIENT_PTR)
        sqlite3_bind_text(q, 2, val, -1, SQLITE_TRANSIENT_PTR)
        _ = sqlite3_step(q)
    }

    func getMeta(key: String) -> String? {
        guard let h = db else { return nil }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(h, "SELECT val FROM meta WHERE key = ?;", -1, &stmt, nil) == SQLITE_OK,
              let q = stmt else { return nil }
        defer { sqlite3_finalize(q) }
        sqlite3_bind_text(q, 1, key, -1, SQLITE_TRANSIENT_PTR)
        guard sqlite3_step(q) == SQLITE_ROW, let ptr = sqlite3_column_text(q, 0) else { return nil }
        return String(cString: ptr)
    }

    func beginTransaction() {
        _ = exec("BEGIN IMMEDIATE;")
    }

    func commitTransaction() {
        _ = exec("COMMIT;")
    }

    // MARK: - Load Persisted Cursors & Metadata on Startup

    func loadPersistedState() -> PersistedState {
        var state = PersistedState()
        guard let h = db else { return state }

        // 1. file_cursors
        var stmt: OpaquePointer?
        let dec = JSONDecoder()
        if sqlite3_prepare_v2(h, "SELECT path, source, cid, project, title, inode, offset, mtime, extra_json FROM file_cursors;", -1, &stmt, nil) == SQLITE_OK,
           let q = stmt {
            defer { sqlite3_finalize(q) }
            while sqlite3_step(q) == SQLITE_ROW {
                guard let pPtr = sqlite3_column_text(q, 0),
                      let sPtr = sqlite3_column_text(q, 1),
                      let cPtr = sqlite3_column_text(q, 2),
                      let prPtr = sqlite3_column_text(q, 3),
                      let tPtr = sqlite3_column_text(q, 4) else { continue }
                let path = String(cString: pPtr)
                guard let src = AgentSource(rawValue: String(cString: sPtr)) else { continue }
                let cid = String(cString: cPtr)
                let proj = String(cString: prPtr)
                let title = String(cString: tPtr)
                var cur = FileCursor(path: path, source: src, conversationId: cid, project: proj, title: title)
                cur.inode = UInt64(bitPattern: sqlite3_column_int64(q, 5))
                cur.offset = UInt64(bitPattern: sqlite3_column_int64(q, 6))
                cur.mtime = sqlite3_column_double(q, 7)
                if let ePtr = sqlite3_column_text(q, 8) {
                    let eStr = String(cString: ePtr)
                    if let data = eStr.data(using: .utf8),
                       let extra = try? dec.decode(PersistedCursorExtra.self, from: data) {
                        cur.currentModel = extra.currentModel
                        cur.currentContextWindow = extra.currentContextWindow
                        cur.claudeStepCounter = extra.claudeStepCounter
                        cur.codexLastTotal = CodexTotals(
                            input: extra.codexLastTotalInput,
                            cached: extra.codexLastTotalCached,
                            output: extra.codexLastTotalOutput
                        )
                        cur.codexPendingTools = extra.codexPendingTools
                        cur.codexStepCounter = extra.codexStepCounter
                        cur.piStepCounter = extra.piStepCounter
                        cur.geminiStepCounter = extra.geminiStepCounter
                        cur.lastRequestStartTs = extra.lastRequestStartTs
                        cur.firstItemStartTs = extra.firstItemStartTs
                        if let b64 = extra.trailingBase64, let td = Data(base64Encoded: b64) {
                            cur.trailingFragment = td
                        }
                    }
                }
                state.fileCursors[path] = cur
            }
        }

        // 2. conv_db_state
        stmt = nil
        if sqlite3_prepare_v2(h, "SELECT db_path, mtime, max_idx FROM conv_db_state;", -1, &stmt, nil) == SQLITE_OK,
           let q = stmt {
            defer { sqlite3_finalize(q) }
            while sqlite3_step(q) == SQLITE_ROW {
                guard let pPtr = sqlite3_column_text(q, 0) else { continue }
                let p = String(cString: pPtr)
                state.convDbMtimes[p] = sqlite3_column_double(q, 1)
                state.convDbMaxIdx[p] = Int(sqlite3_column_int64(q, 2))
            }
        }

        // 3. kv_mtimes
        stmt = nil
        if sqlite3_prepare_v2(h, "SELECT key, mtime, size FROM kv_mtimes;", -1, &stmt, nil) == SQLITE_OK,
           let q = stmt {
            defer { sqlite3_finalize(q) }
            while sqlite3_step(q) == SQLITE_ROW {
                guard let kPtr = sqlite3_column_text(q, 0) else { continue }
                let k = String(cString: kPtr)
                let mt = sqlite3_column_double(q, 1)
                let sz = UInt64(bitPattern: sqlite3_column_int64(q, 2))
                if k.hasPrefix("json:") {
                    state.jsonFileSignatures[String(k.dropFirst(5))] = (mt, sz)
                } else if k.hasPrefix("db:") {
                    state.dbMtimes[String(k.dropFirst(3))] = mt
                } else if k == "opencode_db" {
                    state.openCodeDbMtime = mt
                } else if k == "orca_domain_db" {
                    state.orcaDomainDbMtime = mt
                } else if k == "pi_models_store" {
                    state.piModelsStoreMtime = mt
                } else if k == "gemini_projects" {
                    state.geminiProjectsMtime = mt
                }
            }
        }

        // 4. db_meta
        stmt = nil
        if sqlite3_prepare_v2(h, "SELECT cid, title, project FROM db_meta;", -1, &stmt, nil) == SQLITE_OK,
           let q = stmt {
            defer { sqlite3_finalize(q) }
            while sqlite3_step(q) == SQLITE_ROW {
                guard let cPtr = sqlite3_column_text(q, 0),
                      let tPtr = sqlite3_column_text(q, 1),
                      let pPtr = sqlite3_column_text(q, 2) else { continue }
                state.dbMeta[String(cString: cPtr)] = (String(cString: tPtr), String(cString: pPtr))
            }
        }

        // 5. latest_codex_rate_limit
        if let rlStr = getMeta(key: "latest_codex_rate_limit"),
           let data = rlStr.data(using: .utf8),
           let rl = try? dec.decode(CodexRateLimitSnapshot.self, from: data) {
            state.latestCodexRateLimit = rl
        }

        return state
    }

    // MARK: - Writes (always call inside beginTransaction/commitTransaction for batch speed)

    func upsertCursors(_ cursors: [FileCursor]) {
        guard let h = db, !cursors.isEmpty else { return }
        var stmt: OpaquePointer?
        let sql = "INSERT OR REPLACE INTO file_cursors (path, source, cid, project, title, inode, offset, mtime, extra_json) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);"
        guard sqlite3_prepare_v2(h, sql, -1, &stmt, nil) == SQLITE_OK, let q = stmt else { return }
        defer { sqlite3_finalize(q) }
        let enc = JSONEncoder()
        for c in cursors {
            sqlite3_reset(q)
            sqlite3_bind_text(q, 1, c.path, -1, SQLITE_TRANSIENT_PTR)
            sqlite3_bind_text(q, 2, c.source.rawValue, -1, SQLITE_TRANSIENT_PTR)
            sqlite3_bind_text(q, 3, c.conversationId, -1, SQLITE_TRANSIENT_PTR)
            sqlite3_bind_text(q, 4, c.project, -1, SQLITE_TRANSIENT_PTR)
            sqlite3_bind_text(q, 5, c.title, -1, SQLITE_TRANSIENT_PTR)
            sqlite3_bind_int64(q, 6, Int64(bitPattern: c.inode))
            sqlite3_bind_int64(q, 7, Int64(bitPattern: c.offset))
            sqlite3_bind_double(q, 8, c.mtime)
            let needsExtra = (
                c.currentModel != "unknown"
                || c.currentContextWindow != nil
                || c.claudeStepCounter > 0
                || c.codexStepCounter > 0
                || c.codexLastTotal.input >= 0
                || c.piStepCounter > 0
                || c.geminiStepCounter > 0
                || !c.trailingFragment.isEmpty
            )
            if needsExtra {
                let extra = PersistedCursorExtra(
                    currentModel: c.currentModel,
                    currentContextWindow: c.currentContextWindow,
                    claudeStepCounter: c.claudeStepCounter,
                    codexLastTotalInput: c.codexLastTotal.input,
                    codexLastTotalCached: c.codexLastTotal.cached,
                    codexLastTotalOutput: c.codexLastTotal.output,
                    codexPendingTools: c.codexPendingTools,
                    codexStepCounter: c.codexStepCounter,
                    piStepCounter: c.piStepCounter,
                    geminiStepCounter: c.geminiStepCounter,
                    lastRequestStartTs: c.lastRequestStartTs,
                    firstItemStartTs: c.firstItemStartTs,
                    trailingBase64: c.trailingFragment.isEmpty ? nil : c.trailingFragment.base64EncodedString()
                )
                if let d = try? enc.encode(extra), let s = String(data: d, encoding: .utf8) {
                    sqlite3_bind_text(q, 9, s, -1, SQLITE_TRANSIENT_PTR)
                } else {
                    sqlite3_bind_null(q, 9)
                }
            } else {
                sqlite3_bind_null(q, 9)
            }
            _ = sqlite3_step(q)
        }
    }

    func upsertConvDbStates(_ states: [(dbPath: String, mtime: TimeInterval, maxIdx: Int)]) {
        guard let h = db, !states.isEmpty else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(h, "INSERT OR REPLACE INTO conv_db_state (db_path, mtime, max_idx) VALUES (?, ?, ?);", -1, &stmt, nil) == SQLITE_OK,
              let q = stmt else { return }
        defer { sqlite3_finalize(q) }
        for s in states {
            sqlite3_reset(q)
            sqlite3_bind_text(q, 1, s.dbPath, -1, SQLITE_TRANSIENT_PTR)
            sqlite3_bind_double(q, 2, s.mtime)
            sqlite3_bind_int64(q, 3, Int64(s.maxIdx))
            _ = sqlite3_step(q)
        }
    }

    func upsertKvMtimes(_ items: [(key: String, mtime: TimeInterval, size: UInt64)]) {
        guard let h = db, !items.isEmpty else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(h, "INSERT OR REPLACE INTO kv_mtimes (key, mtime, size) VALUES (?, ?, ?);", -1, &stmt, nil) == SQLITE_OK,
              let q = stmt else { return }
        defer { sqlite3_finalize(q) }
        for item in items {
            sqlite3_reset(q)
            sqlite3_bind_text(q, 1, item.key, -1, SQLITE_TRANSIENT_PTR)
            sqlite3_bind_double(q, 2, item.mtime)
            sqlite3_bind_int64(q, 3, Int64(bitPattern: item.size))
            _ = sqlite3_step(q)
        }
    }

    func upsertDbMeta(_ entries: [(cid: String, title: String, project: String)]) {
        guard let h = db, !entries.isEmpty else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(h, "INSERT OR REPLACE INTO db_meta (cid, title, project) VALUES (?, ?, ?);", -1, &stmt, nil) == SQLITE_OK,
              let q = stmt else { return }
        defer { sqlite3_finalize(q) }
        for e in entries {
            sqlite3_reset(q)
            sqlite3_bind_text(q, 1, e.cid, -1, SQLITE_TRANSIENT_PTR)
            sqlite3_bind_text(q, 2, e.title, -1, SQLITE_TRANSIENT_PTR)
            sqlite3_bind_text(q, 3, e.project, -1, SQLITE_TRANSIENT_PTR)
            _ = sqlite3_step(q)
        }
    }

    func upsertTurns(_ turns: [TurnRecord]) {
        guard let h = db, !turns.isEmpty else { return }
        var stmt: OpaquePointer?
        let sql = """
        INSERT OR REPLACE INTO turns (
            dedup_key, cid, step_idx, ts, source, model, project, title,
            input_tok, cache_read, cache_write, output_tok, reasoning_tok,
            tool_names, ctx_window, dur_sec, ttft_sec, decode_sec
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        guard sqlite3_prepare_v2(h, sql, -1, &stmt, nil) == SQLITE_OK, let q = stmt else { return }
        defer { sqlite3_finalize(q) }
        for r in turns {
            sqlite3_reset(q)
            sqlite3_bind_text(q, 1, r.dedupKey, -1, SQLITE_TRANSIENT_PTR)
            sqlite3_bind_text(q, 2, r.conversationId, -1, SQLITE_TRANSIENT_PTR)
            sqlite3_bind_int64(q, 3, Int64(r.stepIndex))
            sqlite3_bind_double(q, 4, r.timestamp)
            sqlite3_bind_text(q, 5, r.source.rawValue, -1, SQLITE_TRANSIENT_PTR)
            sqlite3_bind_text(q, 6, r.model, -1, SQLITE_TRANSIENT_PTR)
            sqlite3_bind_text(q, 7, r.project, -1, SQLITE_TRANSIENT_PTR)
            sqlite3_bind_text(q, 8, r.title, -1, SQLITE_TRANSIENT_PTR)
            sqlite3_bind_int64(q, 9, r.inputTokens)
            sqlite3_bind_int64(q, 10, r.cacheReadTokens)
            sqlite3_bind_int64(q, 11, r.cacheWriteTokens)
            sqlite3_bind_int64(q, 12, r.outputTokens)
            sqlite3_bind_int64(q, 13, r.reasoningTokens)
            let toolsJoined = r.toolNames.isEmpty ? "" : r.toolNames.joined(separator: "\u{1F}")
            sqlite3_bind_text(q, 14, toolsJoined, -1, SQLITE_TRANSIENT_PTR)
            if let cw = r.contextWindow { sqlite3_bind_int64(q, 15, cw) } else { sqlite3_bind_null(q, 15) }
            if let d = r.durationSec { sqlite3_bind_double(q, 16, d) } else { sqlite3_bind_null(q, 16) }
            if let tf = r.ttftSec { sqlite3_bind_double(q, 17, tf) } else { sqlite3_bind_null(q, 17) }
            if let dc = r.decodeSec { sqlite3_bind_double(q, 18, dc) } else { sqlite3_bind_null(q, 18) }
            _ = sqlite3_step(q)
        }
    }

    func updateTiming(dedupKey: String, dur: Double?, ttft: Double?, decode: Double?, reasoning: Int64?) {
        guard let h = db else { return }
        var stmt: OpaquePointer?
        let sql = """
        UPDATE turns SET
            dur_sec = COALESCE(?, dur_sec),
            ttft_sec = COALESCE(?, ttft_sec),
            decode_sec = COALESCE(?, decode_sec),
            reasoning_tok = CASE WHEN ? IS NOT NULL AND reasoning_tok = 0 THEN MIN(?, output_tok) ELSE reasoning_tok END
        WHERE dedup_key = ?;
        """
        guard sqlite3_prepare_v2(h, sql, -1, &stmt, nil) == SQLITE_OK, let q = stmt else { return }
        defer { sqlite3_finalize(q) }
        if let d = dur { sqlite3_bind_double(q, 1, d) } else { sqlite3_bind_null(q, 1) }
        if let tf = ttft { sqlite3_bind_double(q, 2, tf) } else { sqlite3_bind_null(q, 2) }
        if let dc = decode { sqlite3_bind_double(q, 3, dc) } else { sqlite3_bind_null(q, 3) }
        if let r = reasoning, r > 0 {
            sqlite3_bind_int64(q, 4, r)
            sqlite3_bind_int64(q, 5, r)
        } else {
            sqlite3_bind_null(q, 4)
            sqlite3_bind_null(q, 5)
        }
        sqlite3_bind_text(q, 6, dedupKey, -1, SQLITE_TRANSIENT_PTR)
        _ = sqlite3_step(q)
    }

    func overwriteTiming(dedupKey: String, dur: Double, ttft: Double?, decode: Double?, reasoning: Int64?) {
        guard let h = db else { return }
        var stmt: OpaquePointer?
        let sql = """
        UPDATE turns SET
            dur_sec = ?,
            ttft_sec = ?,
            decode_sec = ?,
            reasoning_tok = CASE WHEN ? IS NOT NULL AND reasoning_tok = 0 THEN MIN(?, output_tok) ELSE reasoning_tok END
        WHERE dedup_key = ?;
        """
        guard sqlite3_prepare_v2(h, sql, -1, &stmt, nil) == SQLITE_OK, let q = stmt else { return }
        defer { sqlite3_finalize(q) }
        sqlite3_bind_double(q, 1, dur)
        if let tf = ttft { sqlite3_bind_double(q, 2, tf) } else { sqlite3_bind_null(q, 2) }
        if let dc = decode { sqlite3_bind_double(q, 3, dc) } else { sqlite3_bind_null(q, 3) }
        if let r = reasoning, r > 0 {
            sqlite3_bind_int64(q, 4, r)
            sqlite3_bind_int64(q, 5, r)
        } else {
            sqlite3_bind_null(q, 4)
            sqlite3_bind_null(q, 5)
        }
        sqlite3_bind_text(q, 6, dedupKey, -1, SQLITE_TRANSIENT_PTR)
        _ = sqlite3_step(q)
    }

    func backfillSessionMeta(cid: String, title: String, project: String) {
        guard let h = db else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(h, "UPDATE turns SET title = ?, project = ? WHERE cid = ? AND (title != ? OR project != ?);", -1, &stmt, nil) == SQLITE_OK,
              let q = stmt else { return }
        defer { sqlite3_finalize(q) }
        sqlite3_bind_text(q, 1, title, -1, SQLITE_TRANSIENT_PTR)
        sqlite3_bind_text(q, 2, project, -1, SQLITE_TRANSIENT_PTR)
        sqlite3_bind_text(q, 3, cid, -1, SQLITE_TRANSIENT_PTR)
        sqlite3_bind_text(q, 4, title, -1, SQLITE_TRANSIENT_PTR)
        sqlite3_bind_text(q, 5, project, -1, SQLITE_TRANSIENT_PTR)
        _ = sqlite3_step(q)
    }

    func backfillPiOrcaSource(cids: Set<String>) {
        guard let h = db, !cids.isEmpty else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(h, "UPDATE turns SET source = 'pi-orca' WHERE cid = ? AND source = 'pi';", -1, &stmt, nil) == SQLITE_OK,
              let q = stmt else { return }
        defer { sqlite3_finalize(q) }
        for cid in cids {
            sqlite3_reset(q)
            sqlite3_bind_text(q, 1, cid, -1, SQLITE_TRANSIENT_PTR)
            _ = sqlite3_step(q)
        }
    }

    func saveLatestCodexRateLimit(_ rl: CodexRateLimitSnapshot) {
        if let d = try? JSONEncoder().encode(rl), let s = String(data: d, encoding: .utf8) {
            setMeta(key: "latest_codex_rate_limit", val: s)
        }
    }

    // MARK: - Queries (Zero permanent RAM retention)

    private func decodeTurnRow(_ q: OpaquePointer) -> TurnRecord? {
        guard let dkPtr = sqlite3_column_text(q, 0),
              let cidPtr = sqlite3_column_text(q, 1),
              let srcPtr = sqlite3_column_text(q, 4),
              let mdlPtr = sqlite3_column_text(q, 5),
              let projPtr = sqlite3_column_text(q, 6),
              let titlePtr = sqlite3_column_text(q, 7),
              let src = AgentSource(rawValue: String(cString: srcPtr)) else {
            return nil
        }
        let toolsStr = sqlite3_column_text(q, 13).map { String(cString: $0) } ?? ""
        let tools: [String] = toolsStr.isEmpty ? [] : toolsStr.split(separator: "\u{1F}", omittingEmptySubsequences: true).map(String.init)
        let ctxWin: Int64? = sqlite3_column_type(q, 14) == SQLITE_NULL ? nil : sqlite3_column_int64(q, 14)
        let dur: Double? = sqlite3_column_type(q, 15) == SQLITE_NULL ? nil : sqlite3_column_double(q, 15)
        let ttft: Double? = sqlite3_column_type(q, 16) == SQLITE_NULL ? nil : sqlite3_column_double(q, 16)
        let dec: Double? = sqlite3_column_type(q, 17) == SQLITE_NULL ? nil : sqlite3_column_double(q, 17)
        return TurnRecord(
            dedupKey: String(cString: dkPtr),
            conversationId: String(cString: cidPtr),
            stepIndex: Int(sqlite3_column_int64(q, 2)),
            timestamp: sqlite3_column_double(q, 3),
            source: src,
            model: String(cString: mdlPtr),
            project: String(cString: projPtr),
            title: String(cString: titlePtr),
            inputTokens: sqlite3_column_int64(q, 8),
            cacheReadTokens: sqlite3_column_int64(q, 9),
            cacheWriteTokens: sqlite3_column_int64(q, 10),
            outputTokens: sqlite3_column_int64(q, 11),
            reasoningTokens: sqlite3_column_int64(q, 12),
            toolNames: tools,
            contextWindow: ctxWin,
            durationSec: dur,
            ttftSec: ttft,
            decodeSec: dec
        )
    }

    func countTurns(startTs: TimeInterval?) -> Int {
        guard let h = db else { return 0 }
        let sql = startTs != nil ? "SELECT COUNT(*) FROM turns WHERE ts >= ?;" : "SELECT COUNT(*) FROM turns;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(h, sql, -1, &stmt, nil) == SQLITE_OK, let q = stmt else { return 0 }
        defer { sqlite3_finalize(q) }
        if let s = startTs { sqlite3_bind_double(q, 1, s) }
        return sqlite3_step(q) == SQLITE_ROW ? Int(sqlite3_column_int64(q, 0)) : 0
    }

    func streamTurns(startTs: TimeInterval?, endTs: TimeInterval?, body: (TurnRecord) -> Void) {
        guard let h = db else { return }
        let sql: String
        if startTs != nil && endTs != nil {
            sql = "SELECT dedup_key, cid, step_idx, ts, source, model, project, title, input_tok, cache_read, cache_write, output_tok, reasoning_tok, tool_names, ctx_window, dur_sec, ttft_sec, decode_sec FROM turns WHERE ts >= ? AND ts < ?;"
        } else if startTs != nil {
            sql = "SELECT dedup_key, cid, step_idx, ts, source, model, project, title, input_tok, cache_read, cache_write, output_tok, reasoning_tok, tool_names, ctx_window, dur_sec, ttft_sec, decode_sec FROM turns WHERE ts >= ?;"
        } else if endTs != nil {
            sql = "SELECT dedup_key, cid, step_idx, ts, source, model, project, title, input_tok, cache_read, cache_write, output_tok, reasoning_tok, tool_names, ctx_window, dur_sec, ttft_sec, decode_sec FROM turns WHERE ts < ?;"
        } else {
            sql = "SELECT dedup_key, cid, step_idx, ts, source, model, project, title, input_tok, cache_read, cache_write, output_tok, reasoning_tok, tool_names, ctx_window, dur_sec, ttft_sec, decode_sec FROM turns;"
        }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(h, sql, -1, &stmt, nil) == SQLITE_OK, let q = stmt else { return }
        defer { sqlite3_finalize(q) }
        if let s = startTs, let e = endTs {
            sqlite3_bind_double(q, 1, s)
            sqlite3_bind_double(q, 2, e)
        } else if let s = startTs {
            sqlite3_bind_double(q, 1, s)
        } else if let e = endTs {
            sqlite3_bind_double(q, 1, e)
        }
        var stepCount = 0
        var hasMore = true
        while hasMore {
            autoreleasepool {
                for _ in 0..<256 {
                    if sqlite3_step(q) == SQLITE_ROW {
                        if let r = decodeTurnRow(q) { body(r) }
                        stepCount += 1
                    } else {
                        hasMore = false
                        break
                    }
                }
            }
        }
    }

    func queryTurns(startTs: TimeInterval?, endTs: TimeInterval?) -> [TurnRecord] {
        var out: [TurnRecord] = []
        streamTurns(startTs: startTs, endTs: endTs) { rec in
            out.append(rec)
        }
        return out
    }

    func releaseMemory() {
        guard let h = db else { return }
        sqlite3_db_release_memory(h)
    }

    func queryTurnsForSession(cid: String) -> [TurnRecord] {
        guard let h = db else { return [] }
        let sql = "SELECT dedup_key, cid, step_idx, ts, source, model, project, title, input_tok, cache_read, cache_write, output_tok, reasoning_tok, tool_names, ctx_window, dur_sec, ttft_sec, decode_sec FROM turns WHERE cid = ? ORDER BY ts ASC, step_idx ASC;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(h, sql, -1, &stmt, nil) == SQLITE_OK, let q = stmt else { return [] }
        defer { sqlite3_finalize(q) }
        sqlite3_bind_text(q, 1, cid, -1, SQLITE_TRANSIENT_PTR)
        var out: [TurnRecord] = []
        while sqlite3_step(q) == SQLITE_ROW {
            if let r = decodeTurnRow(q) { out.append(r) }
        }
        return out
    }

    func queryTurnTimestamp(dedupKey: String) -> TimeInterval? {
        guard let h = db else { return nil }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(h, "SELECT ts FROM turns WHERE dedup_key = ?;", -1, &stmt, nil) == SQLITE_OK,
              let q = stmt else { return nil }
        defer { sqlite3_finalize(q) }
        sqlite3_bind_text(q, 1, dedupKey, -1, SQLITE_TRANSIENT_PTR)
        guard sqlite3_step(q) == SQLITE_ROW else { return nil }
        return sqlite3_column_double(q, 0)
    }

    /// Streams lightweight rollup rows for historical heatmap & monthly budget (< hotCutoffTs)
    /// without loading tool_names or retaining TurnRecord objects in RAM.
    func streamHistoricalRows(startTs: TimeInterval, endTs: TimeInterval, body: (HistoricalRollupRow) -> Void) {
        guard let h = db, startTs < endTs else { return }
        let sql = "SELECT ts, source, model, project, title, cid, input_tok, cache_read, cache_write, output_tok, reasoning_tok FROM turns WHERE ts >= ? AND ts < ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(h, sql, -1, &stmt, nil) == SQLITE_OK, let q = stmt else { return }
        defer { sqlite3_finalize(q) }
        sqlite3_bind_double(q, 1, startTs)
        sqlite3_bind_double(q, 2, endTs)
        while sqlite3_step(q) == SQLITE_ROW {
            guard let srcPtr = sqlite3_column_text(q, 1),
                  let mdlPtr = sqlite3_column_text(q, 2),
                  let projPtr = sqlite3_column_text(q, 3),
                  let titlePtr = sqlite3_column_text(q, 4),
                  let cidPtr = sqlite3_column_text(q, 5),
                  let src = AgentSource(rawValue: String(cString: srcPtr)) else { continue }
            body(HistoricalRollupRow(
                timestamp: sqlite3_column_double(q, 0),
                source: src,
                model: String(cString: mdlPtr),
                project: String(cString: projPtr),
                title: String(cString: titlePtr),
                conversationId: String(cString: cidPtr),
                inputTokens: sqlite3_column_int64(q, 6),
                cacheReadTokens: sqlite3_column_int64(q, 7),
                cacheWriteTokens: sqlite3_column_int64(q, 8),
                outputTokens: sqlite3_column_int64(q, 9),
                reasoningTokens: sqlite3_column_int64(q, 10)
            ))
        }
    }

    func queryRecentModelsByVerifyAgent() -> [String: [String]] {
        guard let h = db else { return [:] }
        let sql = "SELECT source, model, MAX(ts), COUNT(*) FROM turns GROUP BY source, model;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(h, sql, -1, &stmt, nil) == SQLITE_OK, let q = stmt else { return [:] }
        defer { sqlite3_finalize(q) }
        var buckets: [String: [String: (lastTs: TimeInterval, count: Int)]] = [:]
        while sqlite3_step(q) == SQLITE_ROW {
            guard let srcPtr = sqlite3_column_text(q, 0),
                  let mdlPtr = sqlite3_column_text(q, 1),
                  let src = AgentSource(rawValue: String(cString: srcPtr)) else { continue }
            let model = String(cString: mdlPtr).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !model.isEmpty, model.lowercased() != "unknown" else { continue }
            let agentKey: String
            switch src {
            case .codex, .codexOrca: agentKey = "codex"
            case .pi, .piOrca: agentKey = "pi"
            case .claudeCode, .claudeOrca: agentKey = "claude"
            case .agyApp, .agyOrca, .agyCli, .agyIde: agentKey = "agy"
            default: continue
            }
            let lastTs = sqlite3_column_double(q, 2)
            let cnt = Int(sqlite3_column_int64(q, 3))
            var mMap = buckets[agentKey] ?? [:]
            if let prev = mMap[model] {
                mMap[model] = (max(prev.lastTs, lastTs), prev.count + cnt)
            } else {
                mMap[model] = (lastTs, cnt)
            }
            buckets[agentKey] = mMap
        }
        var result: [String: [String]] = [:]
        for (k, mMap) in buckets {
            result[k] = mMap.sorted { a, b in
                if a.value.lastTs != b.value.lastTs { return a.value.lastTs > b.value.lastTs }
                if a.value.count != b.value.count { return a.value.count > b.value.count }
                return a.key < b.key
            }.map { $0.key }
        }
        return result
    }
}
