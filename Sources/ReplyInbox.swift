import Foundation
import SQLite3

/// Reads only candidate replies in the configured direct conversation. No Messages
/// database handle, transaction or message body is retained between polls.
struct ReplyInbox {
    enum Failure: LocalizedError {
        case access, schema, busy

        var errorDescription: String? {
            switch self {
            case .access:
                return "Can’t read Messages. Check Full Disk Access for Sentinel Beeps and reopen the app."
            case .schema:
                return "This Messages database is incompatible with remote disarm."
            case .busy:
                return "Messages is temporarily busy."
            }
        }
    }

    struct Reply {
        let id: Int64
        let body: String
    }

    var url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages/chat.db")

    private func read<T>(_ operation: (OpaquePointer) throws -> T) throws -> T {
        var connection: OpaquePointer?
        let status = sqlite3_open_v2(url.path, &connection, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, nil)
        defer { sqlite3_close(connection) }
        guard status == SQLITE_OK, let connection else { throw Failure.access }
        sqlite3_busy_timeout(connection, 100)
        return try operation(connection)
    }

    private func statement(_ sql: String, db: OpaquePointer) throws -> OpaquePointer {
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        if result == SQLITE_BUSY || result == SQLITE_LOCKED { throw Failure.busy }
        if result == SQLITE_CANTOPEN || result == SQLITE_PERM || result == SQLITE_READONLY {
            throw Failure.access
        }
        guard result == SQLITE_OK, let statement else { throw Failure.schema }
        return statement
    }

    // Validate the query before offering remote disarm. A high-water mark also
    // excludes already stored messages with a misleading timestamp.
    func baseline() throws -> Int64 {
        try read { db in
            sqlite3_finalize(try statement(Self.query, db: db))
            let cursor = try statement("SELECT COALESCE(MAX(ROWID), 0) FROM message", db: db)
            defer { sqlite3_finalize(cursor) }
            guard sqlite3_step(cursor) == SQLITE_ROW else { throw Failure.busy }
            return sqlite3_column_int64(cursor, 0)
        }
    }

    private static let query = """
        SELECT m.ROWID, m.text, m.attributedBody
        FROM message AS m
        JOIN chat_message_join AS j ON j.message_id = m.ROWID
        JOIN chat AS c ON c.ROWID = j.chat_id
        WHERE m.ROWID > ?1 AND m.date >= ?2 AND m.date <= ?3
          AND c.style = 45 AND c.chat_identifier = ?4 COLLATE NOCASE
          AND m.service = 'iMessage' AND m.item_type = 0 AND m.error = 0
          AND m.associated_message_type = 0 AND m.cache_has_attachments = 0
          AND COALESCE(m.date_edited, 0) = 0 AND COALESCE(m.date_retracted, 0) = 0
          AND m.is_from_me = 1 AND m.is_sent = 1
        ORDER BY m.ROWID ASC LIMIT 64
        """

    func replies(to recipient: String, after baseline: Int64, since start: Date, now: Date) throws -> [Reply] {
        try read { db in
            let cursor = try statement(Self.query, db: db)
            defer { sqlite3_finalize(cursor) }
            sqlite3_bind_int64(cursor, 1, baseline)
            sqlite3_bind_int64(cursor, 2, Int64(start.timeIntervalSinceReferenceDate * 1e9))
            sqlite3_bind_int64(cursor, 3, Int64(now.timeIntervalSinceReferenceDate * 1e9))
            sqlite3_bind_text(cursor, 4, recipient, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            var replies = [Reply]()
            while true {
                switch sqlite3_step(cursor) {
                case SQLITE_DONE: return replies
                case SQLITE_BUSY, SQLITE_LOCKED: throw Failure.busy
                case SQLITE_ROW:
                    if let body = Self.body(cursor) {
                        replies.append(Reply(id: sqlite3_column_int64(cursor, 0), body: body))
                    }
                default: throw Failure.access
                }
            }
        }
    }

    private static func body(_ cursor: OpaquePointer) -> String? {
        if let text = sqlite3_column_text(cursor, 1), sqlite3_column_bytes(cursor, 1) > 0 {
            let length = Int(sqlite3_column_bytes(cursor, 1))
            guard length <= 96 else { return nil }
            return String(bytes: UnsafeBufferPointer(start: text, count: length), encoding: .utf8)
        }
        let count = Int(sqlite3_column_bytes(cursor, 2))
        guard count > 0, count <= 65_536, let bytes = sqlite3_column_blob(cursor, 2) else { return nil }
        return typedText(Data(bytes: bytes, count: count))
    }

    // Newer Messages versions can store text only in an attributed string.
    // Read the short, length-prefixed NSString without unarchiving any objects.
    private static func typedText(_ data: Data) -> String? {
        guard data.starts(with: Data("\u{4}\u{b}streamtyped".utf8)),
              let string = data.range(of: Data("NSString".utf8)),
              let marker = data.range(of: Data([0x84, 0x01, 0x2b]),
                                      in: string.upperBound..<min(data.endIndex, string.upperBound + 16)),
              marker.upperBound < data.endIndex else { return nil }
        let length = Int(data[marker.upperBound])
        let start = marker.upperBound + 1
        let end = start + length
        guard (1...96).contains(length), end < data.endIndex, data[end] == 0x86 else { return nil }
        return String(data: data[start..<end], encoding: .utf8)
    }
}
