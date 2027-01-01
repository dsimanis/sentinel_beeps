import ServiceManagement
import SwiftUI

struct Panel: View {
    @ObservedObject var service: SentinelService

    private var tint: Color {
        service.ringing ? .red : (service.active ? .green : .blue)
    }

    private var title: String {
        switch service.detector.state {
        case .idle: return "Disarmed"
        case .armed: return "Armed"
        case .alarm: return "Alarm active"
        }
    }

    private var detail: String {
        switch service.detector.state {
        case .idle:
            guard service.canArm else { return service.connectionPrompt }
            return service.powerOnly ? "Ready to watch external power." : "Ready to watch connected cables."
        case .armed:
            return service.powerOnly ? "Watching for loss of external power." : "Watching for cable or power loss."
        case .alarm(let reason): return reason
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: service.ringing ? "bell.and.waves.left.and.right.fill" :
                    (service.active ? "checkmark.shield.fill" : "shield"))
                .font(.system(size: 29, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 58, height: 58)
                .background(tint.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 24, weight: .semibold, design: .rounded))
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
    }

    private var ports: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Connections").font(.headline)
                Spacer()
                Label(service.snapshot.externalPower.map { $0 ? "External power" : "On battery" }
                      ?? "Power unknown", systemImage: "bolt.fill")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if service.snapshot.ports.isEmpty {
                Text("Per-port readings unavailable. Only changes in external power can trigger the alarm.")
                    .foregroundStyle(.orange)
            } else {
                HStack(spacing: 8) {
                    ForEach(service.snapshot.ports, id: \.name) { port in
                        VStack(spacing: 6) {
                            Image(systemName: port.name.hasPrefix("USB") ? "cable.connector" : "bolt.horizontal.fill")
                                .font(.title2).frame(height: 24)
                            Text(port.name).fontWeight(.medium)
                            HStack(spacing: 5) {
                                Circle().fill(port.connected ? Color.green : Color.secondary.opacity(0.45))
                                    .frame(width: 6, height: 6)
                                Text(port.connected ? "Connected" : "Empty").font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 12).frame(maxWidth: .infinity)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
        }
    }

    private var trigger: some View {
        Toggle(isOn: Binding(get: { service.powerOnly }, set: service.setPowerOnly)) {
            VStack(alignment: .leading, spacing: 4) {
                Text("External power only").font(.headline)
                Text(service.powerOnly
                     ? "Ignore cable disconnects while external power remains."
                     : "Alert on any USB-C or MagSafe disconnect or power loss.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .disabled(service.active || service.busy)
    }

    private func openReplySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    private func enableReplies() {
        service.setRemoteDisarm(true)
        if service.replySetup.issue == .access { openReplySettings() }
    }

    @ViewBuilder private var remote: some View {
        Toggle(isOn: Binding(get: { service.replySetup.ready }, set: { enabled in
            if !enabled { service.setRemoteDisarm(false) }
            else if service.remoteDisarm { enableReplies() }
            else { service.confirmRemote = true }
        })) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Disarm by iMessage").fontWeight(.medium)
                Text(service.replySetup.issue != nil ? "Setup incomplete. Restore access or cancel setup to arm." :
                     service.remoteDisarm && !service.active ? "Messages readable. Use Send test to verify replies." :
                     "Reply from your iPhone with the four words in the alert.")
                    .foregroundStyle(.secondary).font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .disabled(service.active || service.busy)
        .alert("Allow disarming by iMessage?", isPresented: $service.confirmRemote) {
            Button("Cancel", role: .cancel) {}
            Button("Enable") { enableReplies() }
        } message: {
            Text("Use your own iMessage address on the same Apple Account. Anyone able to read and reply from your account can disarm the alarm for 10 minutes. Lock your Mac when away.\n\nSentinel needs access to ~/Library/Messages to check replies during alarms and tests. If access is missing, Enable opens Full Disk Access in System Settings.")
        }
        if let issue = service.replySetup.issue {
            Text(issue.localizedDescription).foregroundStyle(.orange).font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if issue == .access {
                    Button("Open Full Disk Access…", action: openReplySettings)
                }
                Button("Retry") { service.refreshReplyAccess() }
                Button("Cancel Setup") { service.setRemoteDisarm(false) }
            }
            .disabled(service.active || service.busy)
        }
    }

    private var alerts: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("iMessage recipient", systemImage: "message").font(.headline)
            HStack {
                TextField("Phone with country code or Apple Account email", text: $service.recipient)
                    .textFieldStyle(.roundedBorder)
                Button("Send test") { service.prepare(sendTest: true) }
                    .disabled(Messages.handle(service.recipient) == nil)
            }
            .disabled(service.active || service.busy)
            remote
            if let feedback = service.feedback {
                Text(feedback).foregroundStyle(.secondary).font(.callout).textSelection(.enabled)
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Built-in speakers", systemImage: "speaker.wave.3").font(.headline)
                    Text("Overrides mute and raises volume to at least 85%.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(service.testing ? "Stop test" : "Test siren…") {
                    if service.testing { service.testAudio() } else { service.confirmSound = true }
                }
                .disabled(service.active || service.checking)
                .alert("Play a loud siren for 3 seconds?", isPresented: $service.confirmSound) {
                    Button("Cancel", role: .cancel) {}
                    Button("Play siren") { service.testAudio() }
                } message: {
                    Text("The test unmutes the built-in speakers and raises their volume. Your settings will be restored afterward.")
                }
            }
        }
        .padding(16).background(.background, in: RoundedRectangle(cornerRadius: 14))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            ports
            trigger
            alerts
            HStack {
                if service.login == .requiresApproval {
                    Button("Approve in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                } else {
                    Toggle("Open at login", isOn: Binding(get: { service.login == .enabled }, set: service.setLogin))
                        .disabled(service.active)
                    if service.loginIssue != nil {
                        Button("Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                Spacer()
                Button("Quit Sentinel Beeps") { NSApp.terminate(nil) }
                    .buttonStyle(.link).disabled(service.active || service.busy)
            }
            if let issue = service.loginIssue {
                Text(issue).font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let warning = service.audioError ?? service.error {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 9) {
                if service.active {
                    Button { service.disarm() } label: {
                        Label(service.ringing ? "Stop alarm and disarm" : "Disarm", systemImage: "lock.open")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(service.authenticating)
                } else {
                    Button { service.prepare(sendTest: false) } label: {
                        Label("Arm Sentinel", systemImage: "shield.fill").frame(maxWidth: .infinity)
                    }
                    .disabled(service.busy || !service.canArm || service.recipient.isEmpty || service.replySetup.issue != nil)
                }
                Text(service.active ? "Use Touch ID or your Mac password to disarm." :
                     "While armed, your Mac stays awake with the lid open.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).tint(tint)
        }
        .padding(24).frame(width: 490)
    }
}
