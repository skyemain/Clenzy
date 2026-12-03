import Foundation
import SQLite3

/// Display only URLs or cookie domains. Mutations use a transaction and bound parameters.
enum TraceRows {
    static func query(store: BrowserTraceStore, search: String, remove: String? = nil) throws -> [String] {
        var db: OpaquePointer?
        let status = sqlite3_open_v2(store.url.path, &db, remove == nil ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE, nil)
        defer { sqlite3_close(db) }
        func failure() -> NSError {
            NSError(domain: "Clenzy.Privacy", code: 1, userInfo: [NSLocalizedDescriptionKey: db.map { String(cString: sqlite3_errmsg($0)) } ?? "Database unavailable"])
        }
        guard status == SQLITE_OK else { throw failure() }
        let cookies = store.url.lastPathComponent == "Cookies"
        let safari = store.browser == "com.apple.Safari"
        let table = cookies ? "cookies" : safari ? "history_items" : "urls"
        let col = cookies ? "host_key" : "url"
        func execute(_ sql: String, _ binding: String? = nil) throws -> [String] {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw failure() }
            defer { sqlite3_finalize(stmt) }
            if let binding {
                guard sqlite3_bind_text(stmt, 1, binding, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK else { throw failure() }
            }
            var result: [String] = []
            while true {
                switch sqlite3_step(stmt) {
                case SQLITE_ROW: if let value = sqlite3_column_text(stmt, 0) { result.append(String(cString: value)) }
                case SQLITE_DONE: return result
                default: throw failure()
                }
            }
        }
        if let remove {
            _ = try execute("PRAGMA foreign_keys=ON")
            _ = try execute("BEGIN IMMEDIATE")
            do {
                if !cookies {
                    let visits = safari ? "history_visits" : "visits"
                    let foreignKey = safari ? "history_item" : "url"
                    _ = try execute("DELETE FROM " + visits + " WHERE " + foreignKey + " IN (SELECT id FROM " + table + " WHERE url=?1)", remove)
                }
                _ = try execute("DELETE FROM " + table + " WHERE " + col + "=?1", remove)
                _ = try execute("COMMIT")
            } catch {
                _ = try? execute("ROLLBACK")
                throw error
            }
        }
        return try execute("SELECT DISTINCT " + col + " FROM " + table + " WHERE instr(lower(" + col + "),lower(?1))>0 ORDER BY " + col + " LIMIT 100", search)
    }
}
