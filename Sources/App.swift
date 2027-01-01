import AppKit
import ServiceManagement
import SwiftUI

enum LoginItem {
    static var description: String {
        switch SMAppService.mainApp.status {
        case .enabled: return "enabled"
        case .requiresApproval: return "requires approval in Login Items"
        case .notRegistered: return "off"
        case .notFound: return "no matching registration"
        @unknown default: return "unknown"
        }
    }

    static func setEnabled(_ enabled: Bool) throws {
        let item = SMAppService.mainApp
        if enabled {
            guard item.status != .enabled, item.status != .requiresApproval else { return }
            try item.register()
        } else {
            try item.unregister()
        }
    }
}

@main
@MainActor
final class App: NSObject, NSApplicationDelegate {
    private let service = SentinelService()
    private var statusItem: NSStatusItem!
    private var window: NSWindow!

    static func main() {
        // Run from the installed bundle so macOS checks the app's own identity.
        switch CommandLine.arguments.dropFirst().first {
        case "--check-recent-replies":
            guard UserDefaults.standard.bool(forKey: "remoteDisarm"),
                  let recipient = Messages.handle(UserDefaults.standard.string(forKey: "destination") ?? "") else {
                print("Configure a recipient and enable Disarm by iMessage first.")
                return
            }
            // Read-only troubleshooting. No alarm session or message transport.
            let now = Date()
            do {
                let scan = try ReplyInbox().scan(to: recipient, after: 0,
                    since: now.addingTimeInterval(-3600), now: now)
                print("Last hour, up to 64 recent direct iMessages.", scan.summary)
            } catch {
                print(error.localizedDescription)
            }
            return
        case "--check-configuration":
            print("Open at login:", LoginItem.description)
            print("Messages database:", ReplyInbox().checkAccess()?.localizedDescription ?? "readable")
            return
        case "--enable-open-at-login":
            do {
                try LoginItem.setEnabled(true)
                print("Open at login:", LoginItem.description)
            } catch {
                print("Open at login failed:", error.localizedDescription)
                exit(EXIT_FAILURE)
            }
            return
        default: break
        }
        let app = NSApplication.shared
        let delegate = App()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let appMenu = NSMenu(title: "Sentinel Beeps")
        appMenu.addItem(withTitle: "Hide Sentinel Beeps", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Sentinel Beeps", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = appMenu
        let edit = NSMenu(title: "Edit")
        for (title, action, key) in [("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
                                     ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
        let windows = NSMenu(title: "Window")
        windows.addItem(withTitle: "Show Sentinel Beeps", action: #selector(show), keyEquivalent: "1").target = self
        windows.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = windows
        NSApp.mainMenu = menu
        NSApp.windowsMenu = windows

        let panel = NSHostingController(rootView: Panel(service: service))
        panel.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        window = NSWindow(contentViewController: panel)
        window.title = "Sentinel Beeps"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .canJoinAllApplications]
        window.center()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(show)
        service.onChange = { [weak self] in
            self?.updateIcon()
            if self?.service.ringing == true { self?.show() }
        }
        updateIcon()
        show()
    }

    private func updateIcon() {
        let symbol = service.ringing ? "bell.fill" : (service.active ? "checkmark.shield.fill" : "shield")
        let name = service.ringing ? "Alarm" : (service.active ? "Armed" : "Disarmed")
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Sentinel Beeps, \(name)")
        statusItem.button?.toolTip = "Sentinel Beeps — \(name)"
    }

    @objc private func show() {
        guard let window else { return }
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // A menu bar click can arrive while another app still owns activation.
        // Raise once at normal level so the window doesn't stay above other apps.
        window.orderFrontRegardless()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // Switching back with Command-Tab doesn't send a Dock reopen event.
        if let window, !window.isVisible || window.isMiniaturized { show() }
        service.refresh()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard service.active else { return .terminateNow }
        show()
        service.disarm()
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) { service.shutDown() }
}
