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
            destination_caller_id TEXT DEFAULT 'alex@example.org', handle_id INTEGER,
            service TEXT DEFAULT 'iMessage', is_from_me INTEGER DEFAULT 1, is_sent INTEGER DEFAULT 1,
            item_type INTEGER DEFAULT 0, error INTEGER DEFAULT 0,
            associated_message_type INTEGER DEFAULT 0, cache_has_attachments INTEGER DEFAULT 0,
            date_edited INTEGER DEFAULT 0, date_retracted INTEGER DEFAULT 0);
            CREATE TABLE chat (style INTEGER, chat_identifier TEXT);
            CREATE TABLE chat_message_join (message_id INTEGER, chat_id INTEGER);
            CREATE TABLE handle (id TEXT, service TEXT);
            INSERT INTO handle VALUES ('Alex@Example.org', 'iMessage'), ('other@example.org', 'iMessage'),
                ('alex@example.org', 'SMS'), ('+12025550123', 'iMessage');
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
            Data([1, 0x94, 0x84, 1, 0x2b, 6]) + Data("disarm".utf8) + Data([0x86, 0x84])
        let hex = typed.map { String(format: "%02x", $0) }.joined()
        sql("""
            INSERT INTO message(text) VALUES ('plain'), ('disarm'), ('disarm');
            INSERT INTO message(text, is_from_me) VALUES ('disarm',0);
            INSERT INTO message(text, service) VALUES ('disarm','SMS'), ('disarm','RCS');
            INSERT INTO message(text, date) VALUES ('disarm',799999999000000000), ('disarm',800000100000000000);
            INSERT INTO message(text, is_from_me, is_sent) VALUES ('Disarm',1,1), ('disarm',1,0);
            INSERT INTO message(text, associated_message_type) VALUES ('disarm',2000);
            INSERT INTO message(text, date_edited) VALUES ('disarm',1);
            INSERT INTO message(text, date_retracted) VALUES ('disarm',1);
            INSERT INTO message(text, cache_has_attachments) VALUES ('disarm',1);
            INSERT INTO message(attributedBody) VALUES (X'\(hex)'), (X'\(hex.dropLast(4))');
            INSERT INTO chat_message_join SELECT ROWID, CASE ROWID WHEN 3 THEN 2 WHEN 4 THEN 3 ELSE 1 END
                FROM message WHERE ROWID > 1;
            """)
        let initial = try inbox.scan(to: recipient, after: baseline, since: start, now: start.addingTimeInterval(5))
        check(initial.verified.map(\.body) == ["disarm", "Disarm"] && initial.rejectedCommands == 1,
              "only new direct verified iMessage commands, including attributed text")
        func alarm() -> ReplyChallenge {
            ReplyChallenge(recipient: recipient, baseline: baseline, isTest: false, started: start)
        }
        var challenge = alarm()
        let now = start.addingTimeInterval(10)
        check(challenge.instructions.contains("“disarm”") && challenge.instructions.contains(recipient),
              "alert describes command and required sender")
        check(challenge.evaluate([.init(id: baseline, body: "disarm")], now: now) == .waiting, "old row rejected")
        check(challenge.evaluate([.init(id: 2, body: challenge.instructions)], now: now) == .waiting,
              "outgoing alert cannot disarm itself")
        let unrelated = ["do not disarm", "disarm now", "disarm.", "disarmed", "dis arm", "disarm\nplease", "mint oak sun apple"]
        check(challenge.evaluate(unrelated.map { .init(id: 3, body: $0) }, now: now) == .waiting,
              "extra text, punctuation and old phrases ignored")
        check(challenge.evaluate([.init(id: 4, body: "  Disarm\n")], now: now) == .accepted,
              "keyboard capitalization and surrounding whitespace accepted")
        var late = alarm()
        check(late.evaluate([.init(id: 2, body: "disarm")], now: start.addingTimeInterval(600)) == .expired,
              "ten minute deadline enforced")
        var test = ReplyChallenge(recipient: recipient, baseline: baseline, isTest: true, started: start)
        check(test.evaluate([], now: start.addingTimeInterval(120)) == .expired, "test expires after two minutes")
        var rollback = alarm()
        check(rollback.evaluate([], now: start.addingTimeInterval(-1)) == .expired, "clock rollback fails closed")

        var fresh = ReplyChallenge(recipient: recipient, baseline: try inbox.baseline(), isTest: false, started: start)
        sql("""
            INSERT INTO message(text, destination_caller_id) VALUES
                ('disarm', 'other@example.org'), ('disarm', 'mailto:alex@example.org.evil'),
                ('disarm', 'alex+alias@example.org'), ('disarm', 'tel:+12025550123'),
                ('disarm', 'tel:alex@example.org'), ('disarm', NULL), ('disarm', '');
            INSERT INTO message(text, is_from_me) VALUES ('disarm', 0);
            INSERT INTO message(text,is_from_me,handle_id) VALUES ('disarm',0,2),('disarm',0,3),
                ('disarm',0,4),('disarm',0,999);
            INSERT INTO message(text,handle_id,destination_caller_id) VALUES ('disarm',1,'other@example.org');
            INSERT INTO message(text, date) VALUES ('disarm', 799999999000000000);
            INSERT INTO message(text, date_edited) VALUES ('disarm', 1);
            INSERT INTO chat_message_join SELECT ROWID, 1 FROM message WHERE ROWID > \(fresh.baseline);
            INSERT INTO message(text) VALUES ('disarm');
            INSERT INTO chat_message_join VALUES (last_insert_rowid(), 2);
            INSERT INTO message(text) VALUES ('disarm');
            INSERT INTO chat_message_join VALUES (last_insert_rowid(), 3);
            """)
        func candidates(_ address: String) throws -> ReplyInbox.Scan {
            try inbox.scan(to: address, after: fresh.baseline, since: start, now: now)
        }
        let rejected = try candidates(recipient)
        check(rejected.verified.isEmpty && fresh.evaluate(rejected.verified, now: now) == .waiting,
              "reject wrong or unknown sender, stale, edited, group and other-chat commands")
        check(rejected.rejectedCommands == 13, "diagnose sender mismatch without trusting the recipient address")
        sql("""
            INSERT INTO message(text, destination_caller_id) VALUES ('disarm', 'mailto:ALEX@EXAMPLE.ORG');
            INSERT INTO chat_message_join VALUES (last_insert_rowid(), 1);
            """)
        let sent = try candidates(recipient)
        check(sent.sentCommands == 1 && fresh.evaluate(sent.verified, now: now) == .accepted,
              "matching email sender and chat allow disarm")
        let previous = try inbox.baseline()
        sql("""
            INSERT INTO message(attributedBody,is_from_me,is_sent,handle_id,destination_caller_id)
                VALUES (X'\(hex)',0,0,1,NULL);
            INSERT INTO chat_message_join VALUES (last_insert_rowid(),1);
            """)
        var echo = ReplyChallenge(recipient: recipient, baseline: previous, isTest: false, started: start)
        let received = try inbox.scan(to: recipient, after: previous, since: start, now: now)
        check(received.receivedCommands == 1 && echo.evaluate(received.verified, now: now) == .accepted,
              "received iMessage verifies by exact sender even when the local address is absent")
        let both = try candidates(recipient)
        check(both.sentCommands == 1 && both.receivedCommands == 1 && both.verified.count == 2,
              "both copies recognized in a self-chat")
        check(!both.summary.contains(recipient) && !both.summary.contains("disarm"), "diagnostic exposes only counts")
        sql("""
            INSERT INTO chat VALUES (45, '+12025550123');
            INSERT INTO message(text) VALUES ('disarm');
            INSERT INTO chat_message_join VALUES (last_insert_rowid(), 4);
            INSERT INTO message(text, destination_caller_id) VALUES ('disarm', 'tel:+12025550123');
            INSERT INTO chat_message_join VALUES (last_insert_rowid(), 4);
            """)
        let phone = try candidates("+12025550123")
        let latest = try inbox.baseline()
        check(phone.verified.count == 1 && phone.verified.first?.id == latest,
              "phone recipient requires matching phone sender")
        sql("ALTER TABLE message DROP COLUMN destination_caller_id")
        check(inbox.checkAccess() == .schema, "missing sender metadata fails closed")
    }
}
