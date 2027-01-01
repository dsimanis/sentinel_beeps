import AppKit
import Combine
import LocalAuthentication
import ServiceManagement

// The menu bar agent owns this service for the whole login session, independently of its window.
@MainActor
final class SentinelService: ObservableObject {
    @Published private(set) var detector = Detector()
    @Published private(set) var snapshot = Hardware.read()
    @Published private(set) var powerOnly = UserDefaults.standard.bool(forKey: "externalPowerOnly")
    @Published private(set) var replySetup: ReplySetup
    var remoteDisarm: Bool { replySetup.enabled }
    @Published var confirmRemote = false
    @Published var recipient = UserDefaults.standard.string(forKey: "destination") ?? "" {
        didSet {
            if oldValue != recipient {
                cancelReplies()
                feedback = nil
                error = nil
            }
        }
    }
    @Published private(set) var checking = false
    @Published private(set) var authenticating = false
    @Published var confirmSound = false
    @Published private(set) var testing = false
    @Published private(set) var feedback: String?
    @Published private(set) var audioError: String?
    @Published private(set) var error: String?
    @Published private(set) var login = SMAppService.mainApp.status
    @Published private(set) var loginIssue: String?
    var onChange: (() -> Void)?
    private let monitor = Monitor()
    private let audio = AlarmAudio()
    private let inbox = ReplyInbox()
    private var replyTask: Task<Void, Never>?
    private var authContext: LAContext?
    private var activity: NSObjectProtocol?
    private var session = UUID()
    private var testTimer: Timer?
    private var mode: TriggerMode { powerOnly ? .externalPowerOnly : .anyDisconnect }
    var canArm: Bool { snapshot.canArm(in: mode) }
    var connectionPrompt: String {
        powerOnly ? "Connect external power to arm." : "Connect a USB-C device or charger to arm."
    }
    var active: Bool { detector.state != .idle }
    var busy: Bool { checking || testing || authenticating }
    var ringing: Bool {
        if case .alarm = detector.state { return true }
        return false
    }

    init() {
        replySetup = ReplySetup(inbox: inbox)
        monitor.onUpdate = { [weak self] sample in self?.receive(sample) }
        monitor.start(armed: false)
    }

    func refresh() {
        login = SMAppService.mainApp.status
        if login == .enabled || login == .requiresApproval { loginIssue = nil }
        receive(Hardware.read())
        if !active && !busy { refreshReplyAccess() }
    }

    func setPowerOnly(_ enabled: Bool) {
        guard !active, !busy else { return }
        powerOnly = enabled
        UserDefaults.standard.set(enabled, forKey: "externalPowerOnly")
        error = nil
    }

    func setRemoteDisarm(_ enabled: Bool) {
        guard !active, !busy else { return }
        error = nil
        cancelReplies()
        feedback = nil
        replySetup.setEnabled(enabled, inbox: inbox)
    }

    func refreshReplyAccess() {
        replySetup.refresh(inbox: inbox)
    }

    func setLogin(_ enabled: Bool) {
        guard !active else { return }
        loginIssue = nil
        do {
            try LoginItem.setEnabled(enabled)
        } catch {
            loginIssue = "Couldn’t change Open at login. \(error.localizedDescription) If you moved or rebuilt Sentinel, remove its old entry in Login Items and try again from Applications."
        }
        login = SMAppService.mainApp.status
    }

    private func canPlay() -> Bool {
        guard let speaker = Speaker.find(), speaker.controllable, Siren(speaker: speaker) != nil else {
            error = "Built-in speakers or mute controls unavailable. Check Sound settings."
            return false
        }
        return true
    }

    func prepare(sendTest: Bool) {
        guard !active, !busy else { return }
        cancelReplies()
        error = nil
        feedback = nil
        guard let handle = Messages.handle(recipient) else {
            error = "Enter an iMessage email or phone number with country code, such as +1 202 555 0123."
            return
        }
        refreshReplyAccess()
        guard replySetup.issue == nil else { return }
        if !sendTest {
            guard canPlay() else { return }
            guard LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
                error = "Set up a Mac password before arming."
                return
            }
        }
        recipient = handle
        UserDefaults.standard.set(handle, forKey: "destination")
        let challenge: ReplyChallenge?
        do {
            challenge = sendTest && remoteDisarm
                ? try ReplyChallenge(recipient: handle, baseline: inbox.baseline(), isTest: true) : nil
        } catch {
            self.error = error.localizedDescription
            return
        }
        checking = true
        feedback = sendTest ? "Sending test…" : "Checking Messages access…"
        let body = sendTest ? "Sentinel Beeps test. No alarm was triggered." + (challenge?.instructions ?? "") : ""
        Messages.perform(to: handle, body: body) { [weak self] failure in
            guard let self else { return }
            self.checking = false
            self.feedback = nil
            if let failure { self.error = failure; return }
            if sendTest {
                if let challenge { self.watchReplies(challenge) }
                else { self.feedback = "Test submitted to Messages. Check your receiving device." }
                return
            }
            self.arm()
        }
    }

    private func arm() {
        snapshot = Hardware.read()
        guard detector.arm(snapshot, mode: mode) else {
            error = connectionPrompt
            return
        }
        session = UUID()
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "Monitor connections and power while Sentinel Beeps is armed")
        monitor.start(armed: true)
        onChange?()
    }

    private func receive(_ sample: Snapshot) {
        guard snapshot != sample else { return }
        snapshot = sample
        guard detector.state == .armed, let reason = detector.observe(sample) else { return }
        startAudio()
        let token = session
        let date = Date().formatted(date: .abbreviated, time: .standard)
        let name = Host.current().localizedName ?? "Mac"
        var challenge: ReplyChallenge?
        if remoteDisarm {
            do {
                challenge = try ReplyChallenge(recipient: recipient, baseline: inbox.baseline(), isTest: false)
            } catch {
                self.error = "Remote disarm unavailable. " + error.localizedDescription
            }
        }
        feedback = "Sending alarm…"
        let body = "Sentinel Beeps alarm on \(name) — \(reason) at \(date)." + (challenge?.instructions ?? "")
        Messages.perform(to: recipient, body: body) { [weak self] failure in
            guard let self, self.session == token, self.ringing else { return }
            if let failure { self.feedback = "iMessage failed. \(failure)" }
            else if let challenge { self.watchReplies(challenge) }
            else { self.feedback = "Alarm submitted to Messages." }
        }
        onChange?()
    }

    private func cancelReplies() {
        replyTask?.cancel()
        replyTask = nil
    }

    private func watchReplies(_ challenge: ReplyChallenge) {
        cancelReplies()
        feedback = challenge.isTest ? "Send “disarm” from \(challenge.recipient) within 2 minutes to verify." :
            "Waiting up to 10 minutes for “disarm” from \(challenge.recipient)…"
        let token = session
        replyTask = Task { [weak self, inbox] in
            var current = challenge
            while !Task.isCancelled {
                let scan: ReplyInbox.Scan
                do {
                    scan = try await Task.detached(priority: .utility) {
                        try inbox.scan(to: challenge.recipient, after: challenge.baseline,
                                       since: challenge.started, now: Date())
                    }.value
                } catch ReplyInbox.Failure.busy {
                    scan = ReplyInbox.Scan()
                } catch {
                    guard !Task.isCancelled, self?.session == token else { return }
                    self?.feedback = "Reply check failed. " + error.localizedDescription
                    return
                }
                guard !Task.isCancelled, let self, self.session == token, self.remoteDisarm,
                      self.recipient == challenge.recipient,
                      challenge.isTest ? !self.active : self.ringing else { return }
                switch current.evaluate(scan.verified) {
                case .accepted:
                    if challenge.isTest {
                        self.feedback = "Reply verified. Test complete."
                    } else {
                        self.finishDisarm()
                        self.feedback = "Disarmed by iMessage."
                        Messages.perform(to: challenge.recipient, body: "Sentinel Beeps disarmed on \(Host.current().localizedName ?? "Mac").") { _ in }
                    }
                    return
                case .expired:
                    self.feedback = challenge.isTest ? "Test reply expired." : "Reply expired. Disarm on this Mac."
                    return
                case .waiting:
                    if scan.differentSender > 0 {
                        self.feedback = "Ignored “disarm” from a different address. Check Send & Receive on your iPhone and send from \(challenge.recipient)."
                    } else if scan.missingSender > 0 {
                        self.feedback = "Ignored “disarm” because Messages didn’t identify the sender. Waiting for a verified reply."
                    }
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        }
    }

    private func startAudio() {
        let token = session
        audio.start { [weak self] warning in
            guard let self, self.session == token, self.testing || self.ringing else { return }
            self.audioError = warning
        }
    }

    func testAudio() {
        if testing { stopTest(); return }
        guard !active, !busy else { return }
        error = nil
        guard canPlay() else { return }
        if replyTask != nil { cancelReplies(); feedback = nil }
        testing = true
        session = UUID()
        startAudio()
        let timer = Timer(timeInterval: 3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopTest() }
        }
        RunLoop.main.add(timer, forMode: .common)
        testTimer = timer
    }

    private func stopTest() {
        guard testing else { return }
        testTimer?.invalidate()
        testTimer = nil
        testing = false
        stopAudio()
    }

    private func stopAudio() {
        if !audio.stop() {
            error = "Check Sound settings. Restoring speaker levels failed."
        } else if let audioError {
            error = audioError
        }
        audioError = nil
    }

    func disarm() {
        guard active, !authenticating else { return }
        authenticating = true
        error = nil
        let context = LAContext()
        authContext = context
        let token = session
        Task {
            defer { authenticating = false; authContext = nil }
            do {
                let accepted = try await context.evaluatePolicy(.deviceOwnerAuthentication,
                    localizedReason: "Disarm Sentinel Beeps and stop the alarm.")
                guard accepted, session == token else { return }
                finishDisarm()
            } catch {
                guard session == token else { return }
                self.error = "Authentication canceled or unavailable. Sentinel is still active."
            }
        }
    }

    private func finishDisarm() {
        error = nil
        feedback = nil
        shutDown()
        monitor.start(armed: false)
        onChange?()
    }

    func shutDown() {
        session = UUID()
        cancelReplies()
        authContext?.invalidate()
        if testing { stopTest() } else { stopAudio() }
        detector.disarm()
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }
}
