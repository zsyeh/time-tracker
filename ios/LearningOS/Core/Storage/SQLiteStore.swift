import Foundation
import SQLite3

public struct PendingMutation: Identifiable, Codable, Hashable {
    public let id: Int64
    public let scope: String
    public let method: String
    public let path: String
    public let workspace: String?
    public let idempotencyKey: String
    public let bodyJSON: String
    public let summary: String
    public let createdAt: Double
    public let retryCount: Int
    public let lastError: String?
    public let status: String // "pending" | "conflict"
}

public struct PencilDraftMeta: Codable, Hashable {
    public let scope: String
    public let questionUUID: String
    public var paperStyle: String // "blank" | "ruled" | "grid" | "dot"
    public var pageCount: Int
    public var showOverlay: Bool
    public var updatedAt: Double
}

public actor SQLiteStore {
    public static let shared = SQLiteStore()

    private var db: OpaquePointer?
    private let dbURL: URL

    public init(directoryURL: URL? = nil) {
        let baseDir: URL
        if let custom = directoryURL {
            baseDir = custom
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            baseDir = appSupport.appendingPathComponent("LearningOS", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        self.dbURL = baseDir.appendingPathComponent("cache.sqlite3")
        Task { await openAndMigrate() }
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    private func ensureOpen() -> OpaquePointer? {
        if let db { return db }
        var pointer: OpaquePointer?
        if sqlite3_open_v2(
            dbURL.path,
            &pointer,
            SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX,
            nil
        ) == SQLITE_OK {
            db = pointer
            sqlite3_exec(db, "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;", nil, nil, nil)
            createTables()
        }
        return db
    }

    private func openAndMigrate() {
        _ = ensureOpen()
    }

    private func createTables() {
        let sql = """
        CREATE TABLE IF NOT EXISTS api_cache (
            scope TEXT NOT NULL,
            cache_key TEXT NOT NULL,
            payload BLOB NOT NULL,
            etag TEXT,
            updated_at REAL NOT NULL,
            PRIMARY KEY (scope, cache_key)
        );
        CREATE TABLE IF NOT EXISTS question_cache (
            scope TEXT NOT NULL,
            question_uuid TEXT NOT NULL,
            detail_json BLOB NOT NULL,
            last_accessed_at REAL NOT NULL,
            PRIMARY KEY (scope, question_uuid)
        );
        CREATE TABLE IF NOT EXISTS pending_mutations (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            scope TEXT NOT NULL,
            method TEXT NOT NULL,
            path TEXT NOT NULL,
            workspace TEXT,
            idempotency_key TEXT NOT NULL,
            body_json TEXT NOT NULL,
            summary TEXT NOT NULL,
            created_at REAL NOT NULL,
            retry_count INTEGER NOT NULL DEFAULT 0,
            last_error TEXT,
            status TEXT NOT NULL DEFAULT 'pending'
        );
        CREATE TABLE IF NOT EXISTS draft_metadata (
            scope TEXT NOT NULL,
            question_uuid TEXT NOT NULL,
            paper_style TEXT NOT NULL DEFAULT 'grid',
            page_count INTEGER NOT NULL DEFAULT 1,
            show_overlay INTEGER NOT NULL DEFAULT 1,
            updated_at REAL NOT NULL,
            PRIMARY KEY (scope, question_uuid)
        );
        """
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    // MARK: - API Response Cache

    public func saveCache(scope: String, key: String, data: Data, etag: String? = nil) {
        guard let db = ensureOpen() else { return }
        let sql = """
        INSERT INTO api_cache (scope, cache_key, payload, etag, updated_at)
        VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(scope, cache_key) DO UPDATE SET
            payload = excluded.payload,
            etag = excluded.etag,
            updated_at = excluded.updated_at;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, scope)
        bindText(stmt, 2, key)
        data.withUnsafeBytes { raw in
            _ = sqlite3_bind_blob(stmt, 3, raw.baseAddress, Int32(data.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        if let etag { bindText(stmt, 4, etag) } else { sqlite3_bind_null(stmt, 4) }
        sqlite3_bind_double(stmt, 5, Date().timeIntervalSince1970)
        sqlite3_step(stmt)
    }

    public func loadCache(scope: String, key: String) -> Data? {
        guard let db = ensureOpen() else { return nil }
        let sql = "SELECT payload FROM api_cache WHERE scope = ? AND cache_key = ? LIMIT 1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, scope)
        bindText(stmt, 2, key)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        let bytes = sqlite3_column_blob(stmt, 0)
        let count = Int(sqlite3_column_bytes(stmt, 0))
        guard let bytes, count > 0 else { return nil }
        return Data(bytes: bytes, count: count)
    }

    public func saveCodable<T: Encodable>(_ value: T, scope: String, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            saveCache(scope: scope, key: key, data: data)
        }
    }

    public func loadCodable<T: Decodable>(_ type: T.Type, scope: String, key: String) -> T? {
        guard let data = loadCache(scope: scope, key: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - Strictly Lazy Opened Question Cache

    public func saveOpenedQuestion(scope: String, uuid: String, detailData: Data) {
        guard let db = ensureOpen() else { return }
        let sql = """
        INSERT INTO question_cache (scope, question_uuid, detail_json, last_accessed_at)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(scope, question_uuid) DO UPDATE SET
            detail_json = excluded.detail_json,
            last_accessed_at = excluded.last_accessed_at;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, scope)
        bindText(stmt, 2, uuid)
        detailData.withUnsafeBytes { raw in
            _ = sqlite3_bind_blob(stmt, 3, raw.baseAddress, Int32(detailData.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        sqlite3_bind_double(stmt, 4, Date().timeIntervalSince1970)
        sqlite3_step(stmt)
    }

    public func loadOpenedQuestion(scope: String, uuid: String) -> QuestionDetail? {
        guard let db = ensureOpen() else { return nil }
        let sql = "SELECT detail_json FROM question_cache WHERE scope = ? AND question_uuid = ? LIMIT 1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, scope)
        bindText(stmt, 2, uuid)
        guard sqlite3_step(stmt) == SQLITE_ROW,
              let bytes = sqlite3_column_blob(stmt, 0) else { return nil }
        let count = Int(sqlite3_column_bytes(stmt, 0))
        let data = Data(bytes: bytes, count: count)
        return try? JSONDecoder().decode(QuestionDetail.self, from: data)
    }

    public func cachedQuestionCount(scopePrefix: String) -> Int {
        guard let db = ensureOpen() else { return 0 }
        let sql = "SELECT COUNT(*) FROM question_cache WHERE scope LIKE ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, "\(scopePrefix)%")
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int(stmt, 0))
    }

    public func clearAPICache(scopePrefix: String) {
        guard let db = ensureOpen() else { return }
        for table in ["api_cache", "question_cache"] {
            let sql = "DELETE FROM \(table) WHERE scope LIKE ?;"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                bindText(stmt, 1, "\(scopePrefix)%")
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    // MARK: - Offline Outbox Mutations

    @discardableResult
    public func enqueueMutation(
        scope: String,
        method: String,
        path: String,
        workspace: String?,
        idempotencyKey: String = UUID().uuidString,
        bodyJSON: String,
        summary: String
    ) -> Int64 {
        guard let db = ensureOpen() else { return -1 }
        let sql = """
        INSERT INTO pending_mutations
            (scope, method, path, workspace, idempotency_key, body_json, summary, created_at, retry_count, status)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0, 'pending');
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return -1 }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, scope)
        bindText(stmt, 2, method)
        bindText(stmt, 3, path)
        if let workspace { bindText(stmt, 4, workspace) } else { sqlite3_bind_null(stmt, 4) }
        bindText(stmt, 5, idempotencyKey)
        bindText(stmt, 6, bodyJSON)
        bindText(stmt, 7, summary)
        sqlite3_bind_double(stmt, 8, Date().timeIntervalSince1970)
        sqlite3_step(stmt)
        return sqlite3_last_insert_rowid(db)
    }

    public func listMutations(scopePrefix: String) -> [PendingMutation] {
        guard let db = ensureOpen() else { return [] }
        let sql = """
        SELECT id, scope, method, path, workspace, idempotency_key, body_json, summary, created_at, retry_count, last_error, status
        FROM pending_mutations
        WHERE scope LIKE ?
        ORDER BY id ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, "\(scopePrefix)%")
        var items: [PendingMutation] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            items.append(PendingMutation(
                id: sqlite3_column_int64(stmt, 0),
                scope: colText(stmt, 1) ?? "",
                method: colText(stmt, 2) ?? "POST",
                path: colText(stmt, 3) ?? "",
                workspace: colText(stmt, 4),
                idempotencyKey: colText(stmt, 5) ?? "",
                bodyJSON: colText(stmt, 6) ?? "{}",
                summary: colText(stmt, 7) ?? "",
                createdAt: sqlite3_column_double(stmt, 8),
                retryCount: Int(sqlite3_column_int(stmt, 9)),
                lastError: colText(stmt, 10),
                status: colText(stmt, 11) ?? "pending"
            ))
        }
        return items
    }

    public func removeMutation(id: Int64) {
        guard let db = ensureOpen() else { return }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "DELETE FROM pending_mutations WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_int64(stmt, 1, id)
            sqlite3_step(stmt)
            sqlite3_finalize(stmt)
        }
    }

    public func updateMutationStatus(id: Int64, status: String, retryCount: Int, lastError: String?) {
        guard let db = ensureOpen() else { return }
        let sql = "UPDATE pending_mutations SET status = ?, retry_count = ?, last_error = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, status)
        sqlite3_bind_int(stmt, 2, Int32(retryCount))
        if let lastError { bindText(stmt, 3, lastError) } else { sqlite3_bind_null(stmt, 3) }
        sqlite3_bind_int64(stmt, 4, id)
        sqlite3_step(stmt)
    }

    // MARK: - Apple Pencil Draft Metadata

    public func saveDraftMeta(_ meta: PencilDraftMeta) {
        guard let db = ensureOpen() else { return }
        let sql = """
        INSERT INTO draft_metadata (scope, question_uuid, paper_style, page_count, show_overlay, updated_at)
        VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT(scope, question_uuid) DO UPDATE SET
            paper_style = excluded.paper_style,
            page_count = excluded.page_count,
            show_overlay = excluded.show_overlay,
            updated_at = excluded.updated_at;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, meta.scope)
        bindText(stmt, 2, meta.questionUUID)
        bindText(stmt, 3, meta.paperStyle)
        sqlite3_bind_int(stmt, 4, Int32(meta.pageCount))
        sqlite3_bind_int(stmt, 5, meta.showOverlay ? 1 : 0)
        sqlite3_bind_double(stmt, 6, meta.updatedAt)
        sqlite3_step(stmt)
    }

    public func loadDraftMeta(scope: String, uuid: String) -> PencilDraftMeta? {
        guard let db = ensureOpen() else { return nil }
        let sql = "SELECT paper_style, page_count, show_overlay, updated_at FROM draft_metadata WHERE scope = ? AND question_uuid = ? LIMIT 1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, scope)
        bindText(stmt, 2, uuid)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return PencilDraftMeta(
            scope: scope,
            questionUUID: uuid,
            paperStyle: colText(stmt, 0) ?? "grid",
            pageCount: max(1, Int(sqlite3_column_int(stmt, 1))),
            showOverlay: sqlite3_column_int(stmt, 2) != 0,
            updatedAt: sqlite3_column_double(stmt, 3)
        )
    }

    public func draftCount(scopePrefix: String) -> Int {
        guard let db = ensureOpen() else { return 0 }
        let sql = "SELECT COUNT(*) FROM draft_metadata WHERE scope LIKE ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, "\(scopePrefix)%")
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int(stmt, 0))
    }

    private func bindText(_ stmt: OpaquePointer?, _ idx: Int32, _ value: String) {
        sqlite3_bind_text(stmt, idx, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }

    private func colText(_ stmt: OpaquePointer?, _ idx: Int32) -> String? {
        guard let ptr = sqlite3_column_text(stmt, idx) else { return nil }
        return String(cString: ptr)
    }
}
