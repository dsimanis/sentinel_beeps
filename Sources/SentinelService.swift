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
    @Published var recipient = UserDefaults.standard.string(forKey: "destination") ?? "" {
        didSet {
            if oldValue != recipient {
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
    var onChange: (() -> Void)?
    private let monitor = Monitor()
    private let audio = AlarmAudio()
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
        monitor.onUpdate = { [weak self] sample in self?.receive(sample) }
        monitor.start(armed: false)
    }

    func refresh() {
        login = SMAppService.mainApp.status
        receive(Hardware.read())
    }

    func setPowerOnly(_ enabled: Bool) {
        guard !active, !busy else { return }
        powerOnly = enabled
        UserDefaults.standard.set(enabled, forKey: "externalPowerOnly")
        error = nil
    }

    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            error = nil
        } catch { self.error = error.localizedDescription }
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
        error = nil
        feedback = nil
        guard let handle = Messages.handle(recipient) else {
            error = "Enter an iMessage email or phone number with country code, such as +1 202 555 0123."
            return
        }
        if !sendTest {
            guard canPlay() else { return }
            guard LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
                error = "Set up a Mac password before arming."
                return
            }
        }
        recipient = handle
        UserDefaults.standard.set(handle, forKey: "destination")
        checking = true
        feedback = sendTest ? "Sending test…" : "Checking Messages access…"
        Messages.perform(to: handle, body: sendTest ? "Sentinel Beeps test. No alarm was triggered." : "") { [weak self] failure in
            guard let self else { return }
            self.checking = false
            self.feedback = nil
            if let failure { self.error = failure; return }
            if sendTest {
                self.feedback = "Test submitted to Messages. Check your receiving device."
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
        feedback = "Sending alarm…"
        Messages.perform(to: recipient, body: "Sentinel Beeps alarm on \(name) — \(reason) at \(date).") { [weak self] failure in
            guard let self, self.session == token else { return }
            self.feedback = failure.map { "iMessage failed. \($0)" } ?? "Alarm submitted to Messages."
        }
        onChange?()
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
        Task {
            defer { authenticating = false }
            do {
                let accepted = try await LAContext().evaluatePolicy(.deviceOwnerAuthentication,
                    localizedReason: "Disarm Sentinel Beeps and stop the alarm.")
                guard accepted else { return }
                shutDown()
                monitor.start(armed: false)
                onChange?()
            } catch {
                self.error = "Authentication canceled or unavailable. Sentinel is still active."
            }
        }
    }

    func shutDown() {
        if testing { stopTest() } else { stopAudio() }
        detector.disarm()
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }
}
