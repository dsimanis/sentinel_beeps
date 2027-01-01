import Foundation
import SQLite3

enum ReplyTests {
    static func run(_ check: (Bool, String) -> Void) throws {
        let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("build").appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = ReplyInbox(url: url)
        let suite = "SentinelTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var setup = ReplySetup(inbox: inbox, defaults: defaults)
        check(!setup.enabled && setup.issue == nil, "replies default to off")
        setup.setEnabled(true, inbox: inbox, defaults: defaults)
        check(setup.enabled && !setup.ready && setup.issue == .missing, "missing database leaves setup pending")
        setup = ReplySetup(inbox: inbox, defaults: defaults)
        check(setup.enabled && setup.issue == .missing, "pending setup survives relaunch")
        do {
            _ = try inbox.baseline()
            check(false, "missing database denied")
        } catch ReplyInbox.Failure.missing {
            check(!FileManager.default.fileExists(atPath: url.path), "missing database never created")
        }
        var db: OpaquePointer?
        precondition(sqlite3_open(url.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        func sql(_ statement: String) {
            precondition(sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK,
                         String(cString: sqlite3_errmsg(db)))
        }
        do {
            _ = try inbox.baseline()
            check(false, "unexpected schema denied")
        } catch ReplyInbox.Failure.schema { check(true, "unexpected schema denied") }
        setup.refresh(inbox: inbox)
        check(setup.issue == .schema, "schema error is distinct from missing access")
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let recipient = "alex@example.org"
        sql("""
            CREATE TABLE message (text TEXT, attributedBody BLOB, date INTEGER DEFAULT 800000001000000000,
            service TEXT DEFAULT 'iMessage', is_from_me INTEGER DEFAULT 1, is_sent INTEGER DEFAULT 1,
            item_type INTEGER DEFAULT 0, error INTEGER DEFAULT 0,
            associated_message_type INTEGER DEFAULT 0, cache_has_attachments INTEGER DEFAULT 0,
            date_edited INTEGER DEFAULT 0, date_retracted INTEGER DEFAULT 0);
            CREATE TABLE chat (style INTEGER, chat_identifier TEXT);
            CREATE TABLE chat_message_join (message_id INTEGER, chat_id INTEGER);
            INSERT INTO chat VALUES (45, 'alex@example.org'), (43, 'alex@example.org'), (45, 'other@example.org');
            INSERT INTO message(text) VALUES ('already stored');
            INSERT INTO chat_message_join VALUES (1,1);
            """)
        setup.refresh(inbox: inbox)
        check(setup.ready, "setup completes on returning to app")
        let link = url.appendingPathExtension("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        defer { try? FileManager.default.removeItem(at: link) }
        setup.refresh(inbox: ReplyInbox(url: link))
        check(setup.enabled && !setup.ready && setup.issue == .access, "revocation switches off without losing consent")
        setup.setEnabled(true, inbox: ReplyInbox(url: link), defaults: defaults)
        check(!setup.ready && setup.issue == .access, "enabling again while denied keeps the switch off")
        setup.refresh(inbox: inbox)
        check(setup.ready, "restoring read access turns on the pending switch")
        setup = ReplySetup(inbox: inbox, defaults: defaults)
        check(setup.enabled && setup.issue == nil, "relaunch rechecks restored database access")
        setup.refresh(inbox: ReplyInbox(url: link))
        setup.setEnabled(false, inbox: inbox, defaults: defaults)
        check(!setup.ready && !setup.enabled && setup.issue == nil, "cancel setup clears the pending request")
        setup = ReplySetup(inbox: inbox, defaults: defaults)
        check(!setup.enabled && setup.issue == nil, "read access alone never enables disarm")
        let baseline = try inbox.baseline()
        check(baseline == 1, "baseline uses most recent stored row")
        let typed = Data("\u{4}\u{b}streamtyped\u{0}NSString".utf8) +
            Data([1, 0x94, 0x84, 1, 0x2b, 18]) + Data("mint oak sun apple".utf8) + Data([0x86, 0x84])
        let hex = typed.map { String(format: "%02x", $0) }.joined()
        sql("""
            INSERT INTO message(text) VALUES ('plain'), ('group'), ('different chat');
            INSERT INTO message(text, is_from_me) VALUES ('incoming',0);
            INSERT INTO message(text, service) VALUES ('SMS','SMS'), ('RCS','RCS');
            INSERT INTO message(text, date) VALUES ('old',799999999000000000), ('future',800000100000000000);
            INSERT INTO message(text, is_from_me, is_sent) VALUES ('outgoing',1,1), ('sending',1,0);
            INSERT INTO message(text, associated_message_type) VALUES ('tapback',2000);
            INSERT INTO message(text, date_edited) VALUES ('edited',1);
            INSERT INTO message(text, date_retracted) VALUES ('withdrawn',1);
            INSERT INTO message(text, cache_has_attachments) VALUES ('attachment',1);
            INSERT INTO message(attributedBody) VALUES (X'\(hex)'), (X'\(hex.dropLast(4))');
            INSERT INTO chat_message_join SELECT ROWID, CASE ROWID WHEN 3 THEN 2 WHEN 4 THEN 3 ELSE 1 END
                FROM message WHERE ROWID > 1;
            """)
        let replies = try inbox.replies(to: recipient, after: baseline, since: start, now: start.addingTimeInterval(5))
        check(replies.map(\.body) == ["plain", "outgoing", "mint oak sun apple"],
              "only new direct sent iMessages, including attributed text")
        let words = ReplyChallenge.vocabulary
        check(Set(words).count == words.count && words.count >= 256, "distinct word list")
        func alarm() -> ReplyChallenge {
            ReplyChallenge(recipient: recipient, baseline: baseline, isTest: false, started: start)
        }
        var challenge = alarm()
        let phrase = challenge.phrase
        let now = start.addingTimeInterval(10)
        check(Set(phrase.split(separator: " ")).count == 4, "four different random words")
        check(challenge.evaluate([.init(id: baseline, body: phrase)], now: now) == .waiting, "old row rejected")
        check(challenge.evaluate([.init(id: 2, body: challenge.instructions)], now: now) == .waiting,
              "outgoing alert cannot disarm itself")
        check(challenge.evaluate([.init(id: 3, body: "confirm " + phrase)], now: now) == .waiting,
              "extra text rejected")
        let wrong = ReplyInbox.Reply(id: 4, body: "not the right phrase")
        check(challenge.evaluate(Array(repeating: wrong, count: 6), now: now) == .waiting,
              "repeat polling does not double count guesses")
        check(challenge.evaluate([.init(id: 4, body: phrase)], now: now) == .waiting,
              "an edited guess cannot be reused")
        let formatted = "  " + phrase.uppercased().replacingOccurrences(of: " ", with: "  ") + ".\n"
        check(challenge.evaluate([.init(id: 5, body: formatted)], now: now) == .accepted,
              "tolerate keyboard capitalization, spaces and final period")
        var locked = alarm()
        let guesses = (2...6).map { ReplyInbox.Reply(id: Int64($0), body: wrong.body) }
        check(locked.evaluate(guesses, now: now) == .locked &&
              locked.evaluate([.init(id: 7, body: locked.phrase)], now: now) == .locked,
              "five incorrect guesses close remote disarm")
        var late = alarm()
        check(late.evaluate([.init(id: 2, body: late.phrase)], now: start.addingTimeInterval(600)) == .expired,
              "ten minute deadline enforced")
        var test = ReplyChallenge(recipient: recipient, baseline: baseline, isTest: true, started: start)
        check(test.evaluate([], now: start.addingTimeInterval(120)) == .expired, "test expires after two minutes")
        var rollback = alarm()
        check(rollback.evaluate([], now: start.addingTimeInterval(-1)) == .expired, "clock rollback fails closed")

        var fresh = ReplyChallenge(recipient: recipient, baseline: try inbox.baseline(), isTest: false, started: start)
        sql("""
            INSERT INTO message(text) VALUES ('\(fresh.phrase)');
            INSERT INTO chat_message_join VALUES (last_insert_rowid(),1);
            """)
        let sent = try inbox.replies(to: recipient, after: fresh.baseline, since: start, now: now)
        check(fresh.evaluate(sent, now: now) == .accepted, "new same-account SQLite reply verifies")
    }
}
