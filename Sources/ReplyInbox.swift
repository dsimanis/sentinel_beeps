import Foundation
import SQLite3

// User consent survives a Settings round trip or a required app restart.
// A readable database alone never opts the user in.
struct ReplySetup {
    private(set) var enabled: Bool
    private(set) var issue: ReplyInbox.Failure?
    var ready: Bool { enabled && issue == nil }

    init(inbox: ReplyInbox, defaults: UserDefaults = .standard) {
        enabled = defaults.bool(forKey: "remoteDisarm")
        refresh(inbox: inbox)
    }

    mutating func setEnabled(_ value: Bool, inbox: ReplyInbox, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: "remoteDisarm")
        enabled = value
        refresh(inbox: inbox)
    }

    mutating func refresh(inbox: ReplyInbox) {
        issue = enabled ? inbox.checkAccess() : nil
    }
}

/// Reads only candidate replies in the configured direct conversation. No Messages
/// database handle, transaction or message body is retained between polls.
struct ReplyInbox {
    enum Failure: LocalizedError, Equatable {
        case access, missing, schema, busy

        var errorDescription: String? {
            switch self {
            case .access:
                return "In Privacy & Security → Full Disk Access, add Sentinel Beeps. If offered, choose ~/Library/Messages. Then return here or reopen Sentinel."
            case .missing:
                return "Messages database not found. Open Messages, sign in, and retry."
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

    struct Scan {
        var verified: [Reply] = []
        var checked = 0
        var unreadable = 0
        var receivedCommands = 0
        var sentCommands = 0
        var missingSender = 0
        var differentSender = 0
        var rejectedCommands: Int { missingSender + differentSender }

        var summary: String {
            "Checked \(checked) rows. Unreadable or long bodies: \(unreadable). " +
            "Matching received commands: \(receivedCommands). Matching sent commands: \(sentCommands). " +
            "Missing sender: \(missingSender). Different sender: \(differentSender)."
        }
    }

    var url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages/chat.db")

    private func read<T>(_ operation: (OpaquePointer) throws -> T) throws -> T {
        var connection: OpaquePointer?
        let status = sqlite3_open_v2(url.path, &connection, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, nil)
        defer { sqlite3_close(connection) }
        guard status == SQLITE_OK, let connection else {
            // SQLite can report a stale errno when it refuses a symlink.
            var info = stat()
            if lstat(url.path, &info) == -1 && errno == ENOENT { throw Failure.missing }
            throw Failure.access
        }
        sqlite3_busy_timeout(connection, 100)
        return try operation(connection)
    }

    private func statement(_ sql: String, db: OpaquePointer) throws -> OpaquePointer {
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        if result == SQLITE_BUSY || result == SQLITE_LOCKED { throw Failure.busy }
        if result == SQLITE_CANTOPEN || result == SQLITE_PERM || result == SQLITE_READONLY ||
           result == SQLITE_AUTH || result == SQLITE_IOERR {
            throw Failure.access
        }
        guard result == SQLITE_OK, let statement else { throw Failure.schema }
        return statement
    }

    // Compile the reply query without fetching any message rows.
    func checkAccess() -> Failure? {
        do {
            _ = try read { db in sqlite3_finalize(try statement(Self.query, db: db)) }
            return nil
        } catch let failure as Failure {
            return failure
        } catch {
            return .schema
        }
    }

    // Exclude already stored messages, even those with misleading timestamps.
    func baseline() throws -> Int64 {
        try read { db in
            sqlite3_finalize(try statement(Self.query, db: db))
            let cursor = try statement("SELECT COALESCE(MAX(ROWID), 0) FROM message", db: db)
            defer { sqlite3_finalize(cursor) }
            guard sqlite3_step(cursor) == SQLITE_ROW else { throw Failure.busy }
            return sqlite3_column_int64(cursor, 0)
        }
    }

    // A self-message can sync as both a sent row and a received row.
    // For a received row the local address identifies the recipient. Only
    // the iMessage handle identifies its sender. Never substitute one for the other.
    private static let query = """
        SELECT m.ROWID, m.text, m.attributedBody, m.is_from_me,
               CASE WHEN m.is_from_me = 1 THEN NULLIF(m.destination_caller_id, '')
                    WHEN m.is_from_me = 0 AND h.service = 'iMessage' THEN NULLIF(h.id, '')
               END COLLATE NOCASE IN (?4, ?5, ?6) AS sender_matches
        FROM message AS m
        JOIN chat_message_join AS j ON j.message_id = m.ROWID
        JOIN chat AS c ON c.ROWID = j.chat_id
        LEFT JOIN handle AS h ON h.ROWID = m.handle_id AND m.is_from_me = 0
        WHERE m.ROWID > ?1 AND m.date >= ?2 AND m.date <= ?3
          AND c.style = 45 AND c.chat_identifier COLLATE NOCASE IN (?4, ?5, ?6)
          AND m.service = 'iMessage' AND m.item_type = 0 AND m.error = 0
          AND m.associated_message_type = 0 AND m.cache_has_attachments = 0
          AND COALESCE(m.date_edited, 0) = 0 AND COALESCE(m.date_retracted, 0) = 0
          AND (m.is_from_me = 0 OR (m.is_from_me = 1 AND m.is_sent = 1))
        ORDER BY m.ROWID DESC LIMIT 64
        """

    func scan(to recipient: String, after baseline: Int64, since start: Date, now: Date) throws -> Scan {
        try read { db in
            let cursor = try statement(Self.query, db: db)
            defer { sqlite3_finalize(cursor) }
            sqlite3_bind_int64(cursor, 1, baseline)
            sqlite3_bind_int64(cursor, 2, Int64(start.timeIntervalSinceReferenceDate * 1e9))
            sqlite3_bind_int64(cursor, 3, Int64(now.timeIntervalSinceReferenceDate * 1e9))
            sqlite3_bind_text(cursor, 4, recipient, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            let prefix = recipient.contains("@") ? "mailto:" : "tel:"
            sqlite3_bind_text(cursor, 5, prefix + recipient, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            let shortPrefix = recipient.contains("@") ? "E:" : "P:"
            sqlite3_bind_text(cursor, 6, shortPrefix + recipient, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            var scan = Scan()
            while true {
                switch sqlite3_step(cursor) {
                case SQLITE_DONE: return scan
                case SQLITE_BUSY, SQLITE_LOCKED: throw Failure.busy
                case SQLITE_ROW:
                    scan.checked += 1
                    guard let body = Self.body(cursor) else { scan.unreadable += 1; continue }
                    guard ReplyChallenge.isCommand(body) else { continue }
                    guard sqlite3_column_int(cursor, 4) == 1 else {
                        if sqlite3_column_type(cursor, 4) == SQLITE_NULL { scan.missingSender += 1 }
                        else { scan.differentSender += 1 }
                        continue
                    }
                    if sqlite3_column_int(cursor, 3) == 0 { scan.receivedCommands += 1 }
                    else { scan.sentCommands += 1 }
                    scan.verified.append(Reply(id: sqlite3_column_int64(cursor, 0), body: body))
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
