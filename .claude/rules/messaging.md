---
paths:
  - "Sources/{Messages,ReplyInbox,ReplyChallenge}.swift"
  - "Resources/Message.applescript"
---

# iMessage send and reply

## Sending

- The message body goes to `osascript` on stdin, so the reply phrase stays out of process arguments. Don't move it into arguments, script source, a temp file or a log.
- An empty body checks Messages access without sending anything. Arming depends on this.

## Reading replies

- The Messages database is opened read-only. Keep `SQLITE_OPEN_READONLY`.
- The query filters and the phrase's expiry and attempt limits decide who can disarm the alarm. Don't loosen them unless asked.
- `attributedBody` is parsed as bytes. Don't unarchive objects from it.
- Test against the synthetic database in `Tests/ReplyTests.swift`, never the real `chat.db`. A query change usually needs a matching change to that schema.
