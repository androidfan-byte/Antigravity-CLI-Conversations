import Foundation
import OSLog
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
private let logger = Logger(subsystem: "com.antigravity.conversations-manager", category: "SQLiteStore")

public struct ConversationSummaryRow: Sendable {
    public let conversationId: String
    public let title: String
    public let preview: String
    public let stepCount: Int
    public let lastModified: Date?
    public let workspacePath: String?
    public let status: String
    public let parentConversationId: String?
    public let nestingDepth: Int
    public let agentName: String
}

public enum SQLiteStore {
    public static func loadSummaries(dbURL: URL) -> [String: ConversationSummaryRow] {
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return [:] }

        // 1. Prefer READWRITE + PRAGMA query_only so SQLite can safely attach to active WAL -shm files.
        if let rows = querySummaries(dbPath: dbURL.path, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, readOnlyPragma: true),
           !rows.isEmpty {
            return rows
        }

        // 2. Fallback to strict READONLY.
        if let rows = querySummaries(dbPath: dbURL.path, flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, readOnlyPragma: false),
           !rows.isEmpty {
            return rows
        }

        // 3. Fallback: snapshot db + wal + shm to a temp directory to bypass any lock contention.
        if let rows = querySummariesViaSnapshot(dbURL: dbURL) {
            return rows
        }

        return [:]
    }

    public static func countSteps(conversationDBURL: URL) -> Int? {
        guard FileManager.default.fileExists(atPath: conversationDBURL.path) else { return nil }
        var db: OpaquePointer?
        let openRC = sqlite3_open_v2(conversationDBURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        guard openRC == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 1000)

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT count(*) FROM steps;", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return Int(sqlite3_column_int(stmt, 0))
    }

    private static func querySummariesViaSnapshot(dbURL: URL) -> [String: ConversationSummaryRow]? {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("agy-db-snap-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        defer { try? fm.removeItem(at: tempDir) }

        let baseName = dbURL.lastPathComponent
        let destDB = tempDir.appendingPathComponent(baseName)
        do {
            try fm.copyItem(at: dbURL, to: destDB)
            for suffix in ["-wal", "-shm"] {
                let srcSidecar = URL(fileURLWithPath: dbURL.path + suffix)
                if fm.fileExists(atPath: srcSidecar.path) {
                    let dstSidecar = URL(fileURLWithPath: destDB.path + suffix)
                    try? fm.copyItem(at: srcSidecar, to: dstSidecar)
                }
            }
        } catch {
            logger.error("Snapshot copy failed for \(dbURL.path): \(error.localizedDescription)")
            return nil
        }

        return querySummaries(dbPath: destDB.path, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, readOnlyPragma: true)
    }

    private static func querySummaries(dbPath: String, flags: Int32, readOnlyPragma: Bool) -> [String: ConversationSummaryRow]? {
        var db: OpaquePointer?
        let openRC = sqlite3_open_v2(dbPath, &db, flags, nil)
        guard openRC == SQLITE_OK, let db else {
            if let db {
                let msg = String(cString: sqlite3_errmsg(db))
                logger.error("sqlite3_open_v2 failed (\(openRC)): \(msg)")
                sqlite3_close(db)
            }
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 3000)
        if readOnlyPragma {
            sqlite3_exec(db, "PRAGMA query_only = ON;", nil, nil, nil)
        }

        let query = """
            SELECT conversation_id, title, preview, step_count, last_modified_time,
                   workspace_uris, status, parent_conversation_id, nesting_depth, agent_name
            FROM conversation_summaries;
            """
        var stmt: OpaquePointer?
        let prepRC = sqlite3_prepare_v2(db, query, -1, &stmt, nil)
        guard prepRC == SQLITE_OK, let stmt else {
            let msg = String(cString: sqlite3_errmsg(db))
            logger.error("sqlite3_prepare_v2 failed (\(prepRC)): \(msg)")
            return nil
        }
        defer { sqlite3_finalize(stmt) }

        var result: [String: ConversationSummaryRow] = [:]
        while true {
            let stepRC = sqlite3_step(stmt)
            if stepRC == SQLITE_DONE { break }
            if stepRC != SQLITE_ROW {
                let msg = String(cString: sqlite3_errmsg(db))
                logger.error("sqlite3_step failed (\(stepRC)): \(msg)")
                return result.isEmpty ? nil : result
            }
            let id = columnText(stmt, 0)
            guard !id.isEmpty else { continue }
            let title = columnText(stmt, 1)
            let preview = columnText(stmt, 2)
            let stepCount = Int(sqlite3_column_int(stmt, 3))
            let rawDate = columnText(stmt, 4)
            let rawWorkspaces = columnText(stmt, 5)
            let status = columnText(stmt, 6)
            let parentId = columnText(stmt, 7)
            let depth = Int(sqlite3_column_int(stmt, 8))
            let agentName = columnText(stmt, 9)

            result[id] = ConversationSummaryRow(
                conversationId: id,
                title: title,
                preview: preview,
                stepCount: stepCount,
                lastModified: parseSQLiteDate(rawDate),
                workspacePath: parseFirstWorkspacePath(rawWorkspaces),
                status: status,
                parentConversationId: parentId.isEmpty ? nil : parentId,
                nestingDepth: depth,
                agentName: agentName
            )
        }
        return result
    }

    public static func updateTitle(dbURL: URL, conversationId: String, newTitle: String) throws {
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return }

        var db: OpaquePointer?
        let rc = sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, nil)
        guard rc == SQLITE_OK, let db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unable to open database"
            if let db { sqlite3_close(db) }
            throw NSError(domain: "SQLiteStore", code: Int(rc), userInfo: [NSLocalizedDescriptionKey: msg])
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 2000)

        try executeUpdate(
            db: db,
            sql: "UPDATE conversation_summaries SET title = ? WHERE conversation_id = ?;",
            bindings: [newTitle, conversationId]
        )
        // Best effort update on FTS table (ignore if schema differs)
        try? executeUpdate(
            db: db,
            sql: "UPDATE conversations_fts SET title = ? WHERE conversation_id = ?;",
            bindings: [newTitle, conversationId]
        )
    }

    public static func deleteRecords(dbURL: URL, conversationIds: [String]) throws {
        guard !conversationIds.isEmpty, FileManager.default.fileExists(atPath: dbURL.path) else { return }

        var db: OpaquePointer?
        let rc = sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, nil)
        guard rc == SQLITE_OK, let db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unable to open database"
            if let db { sqlite3_close(db) }
            throw NSError(domain: "SQLiteStore", code: Int(rc), userInfo: [NSLocalizedDescriptionKey: msg])
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 2000)

        for id in conversationIds {
            try executeUpdate(
                db: db,
                sql: "DELETE FROM conversation_summaries WHERE conversation_id = ?;",
                bindings: [id]
            )
            try? executeUpdate(
                db: db,
                sql: "DELETE FROM conversations_fts WHERE conversation_id = ?;",
                bindings: [id]
            )
            try? executeUpdate(
                db: db,
                sql: "DELETE FROM conversation_parents WHERE conversation_id = ? OR parent_id = ?;",
                bindings: [id, id]
            )
        }
    }

    private static func executeUpdate(db: OpaquePointer, sql: String, bindings: [String]) throws {
        var stmt: OpaquePointer?
        let prepRc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prepRc == SQLITE_OK, let stmt else {
            let msg = String(cString: sqlite3_errmsg(db))
            throw NSError(domain: "SQLiteStore", code: Int(prepRc), userInfo: [NSLocalizedDescriptionKey: msg])
        }
        defer { sqlite3_finalize(stmt) }

        for (index, value) in bindings.enumerated() {
            sqlite3_bind_text(stmt, Int32(index + 1), value, -1, SQLITE_TRANSIENT)
        }

        let stepRc = sqlite3_step(stmt)
        guard stepRc == SQLITE_DONE else {
            let msg = String(cString: sqlite3_errmsg(db))
            throw NSError(domain: "SQLiteStore", code: Int(stepRc), userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    private static func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cStr)
    }

    public static func parseFirstWorkspacePath(_ rawJSON: String) -> String? {
        let trimmed = rawJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [String],
              let first = arr.first, !first.isEmpty else {
            return nil
        }
        if let url = URL(string: first), url.isFileURL {
            return url.path
        }
        if first.hasPrefix("file://") {
            let stripped = String(first.dropFirst("file://".count))
            return stripped.removingPercentEncoding ?? stripped
        }
        return first
    }

    public static func parseSQLiteDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("0001-") else { return nil }

        // Normalize "YYYY-MM-DD HH:MM:SS.ffffff+00:00" -> ISO8601
        let iso = trimmed.replacingOccurrences(of: " ", with: "T")
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: iso) { return d }

        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        if let d = f2.date(from: iso) { return d }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        for fmt in ["yyyy-MM-dd HH:mm:ss.SSSSSSXXXXX", "yyyy-MM-dd HH:mm:ssXXXXX", "yyyy-MM-dd HH:mm:ss"] {
            df.dateFormat = fmt
            if let d = df.date(from: trimmed) { return d }
        }
        return nil
    }
}
