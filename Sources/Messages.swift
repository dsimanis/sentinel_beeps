import Foundation

enum Messages {
    // Require an explicit destination. Never infer one from Contacts or the signed-in account.
    static func handle(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.wholeMatch(of: /[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}/) != nil {
            return value
        }
        let number = value.filter { !" ()-.".contains($0) }
        return number.wholeMatch(of: /\+[1-9][0-9]{6,14}/) == nil ? nil : number
    }

    static func perform(to handle: String, body: String = "", completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = run(handle, body)
            DispatchQueue.main.async { completion(result) }
        }
    }

    private static func run(_ destination: String, _ message: String) -> String? {
        guard let script = Bundle.main.url(forResource: "Message", withExtension: "applescript") else {
            return "Missing Messages script."
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        // Keep the one-time phrase out of command-line arguments and script source.
        process.arguments = [script.path, destination]
        let input = Pipe()
        process.standardInput = input
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        do { try process.run() } catch { return error.localizedDescription }
        do {
            try input.fileHandleForWriting.write(contentsOf: Data(message.utf8))
            try input.fileHandleForWriting.close()
        } catch {
            try? input.fileHandleForWriting.close()
            return "Couldn’t pass the message to Messages."
        }
        let data = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationStatus == 0 { return nil }
        let detail = String(decoding: data, as: UTF8.self)
        if detail.contains("-1743") {
            return "Allow Sentinel Beeps to control Messages in System Settings → Privacy & Security → Automation."
        }
        if detail.contains("-1728") || detail.contains("Enable iMessage") {
            return "Sign in to iMessage in Messages and check the recipient."
        }
        if detail.contains("-1712") { return "Messages timed out. Check your connection." }
        return "Messages failed. " + String(detail.split(separator: ":").last ?? "").prefix(130)
    }
}
