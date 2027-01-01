import Foundation

struct ReplyChallenge {
    enum Outcome: Equatable { case waiting, accepted, expired }
    let recipient: String
    let baseline: Int64
    let started: Date
    let isTest: Bool
    private let clockStart = ContinuousClock.now
    private var outcome = Outcome.waiting

    init(recipient: String, baseline: Int64, isTest: Bool, started: Date = Date()) {
        self.recipient = recipient
        self.baseline = baseline
        self.isTest = isTest
        self.started = started
    }

    private var minutes: Int { isTest ? 2 : 10 }

    var instructions: String {
        let action = isTest ? "verify replies" : "disarm if safe"
        return "\nTo \(action), reply with just “disarm” in this chat from \(recipient) within \(minutes) minutes."
    }

    static func isCommand(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "disarm"
    }

    mutating func evaluate(_ replies: [ReplyInbox.Reply], now: Date = Date()) -> Outcome {
        guard outcome == .waiting else { return outcome }
        let seconds = minutes * 60
        guard (0..<Double(seconds)).contains(now.timeIntervalSince(started)),
              clockStart.duration(to: .now) < .seconds(seconds) else {
            outcome = .expired
            return outcome
        }
        if replies.contains(where: { $0.id > baseline && Self.isCommand($0.body) }) {
            outcome = .accepted
        }
        return outcome
    }
}
