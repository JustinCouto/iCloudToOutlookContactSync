import AppKit
import Foundation

/// Remembers when the last sync worked, in small text files, and warns the
/// person when it has been too long.
enum Health {
    private static let lastSuccess = Config.supportDir.appendingPathComponent("last_success")
    private static let lastError = Config.supportDir.appendingPathComponent("last_error")
    private static let installedAt = Config.supportDir.appendingPathComponent("installed_at")
    private static let lastAlert = Config.supportDir.appendingPathComponent("last_alert")
    /// Written at the end of every sync run so the installer can show the outcome.
    static let lastRun = Config.supportDir.appendingPathComponent("last_run")

    private static func readDate(_ url: URL) -> Date? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return ISO8601DateFormatter().date(from: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func writeDate(_ url: URL, _ date: Date = Date()) {
        try? ISO8601DateFormatter().string(from: date).write(to: url, atomically: true, encoding: .utf8)
    }

    static func prepare() {
        try? FileManager.default.createDirectory(at: Config.supportDir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: installedAt.path) { writeDate(installedAt) }
        if !FileManager.default.fileExists(atPath: Config.exclusionFile.path) {
            try? Config.saveExclusions([])
        }
    }

    static var lastSuccessDate: Date? { readDate(lastSuccess) }
    static var lastErrorText: String? {
        (try? String(contentsOf: lastError, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True when the last run ended in a failure that has not been cleared by a success.
    static var hasProblem: Bool { FileManager.default.fileExists(atPath: lastError.path) }

    /// Present while a sync is running. If a run dies without saying why (a crash,
    /// or the Mac shutting down), the next run finds it and records that as a problem.
    private static let running = Config.supportDir.appendingPathComponent("running")
    /// Written by the daily job each time it starts and is allowed to use Contacts.
    /// The setup window waits for it, to know the job really runs.
    static let agentAlive = Config.supportDir.appendingPathComponent("agent_alive")

    static func agentIsAlive() { writeDate(agentAlive) }

    static func runStarted() {
        if FileManager.default.fileExists(atPath: running.path), !hasProblem {
            try? "The previous sync stopped unexpectedly before it finished."
                .write(to: lastError, atomically: true, encoding: .utf8)
        }
        writeDate(running)
    }

    static func recordSuccess(_ summary: String) {
        try? FileManager.default.removeItem(at: running)
        writeDate(lastSuccess)
        try? FileManager.default.removeItem(at: lastError)
        try? "OK: \(summary)".write(to: lastRun, atomically: true, encoding: .utf8)
    }

    static func recordFailure(_ message: String) {
        try? FileManager.default.removeItem(at: running)
        try? message.write(to: lastError, atomically: true, encoding: .utf8)
        try? "FAILED: \(message)".write(to: lastRun, atomically: true, encoding: .utf8)
    }

    /// Shows an alert when there has been no successful sync for 7 days.
    /// At most one alert a day, so extra runs do not nag.
    static func warnIfStale(now: Date = Date()) {
        guard let reference = lastSuccessDate ?? readDate(installedAt),
              now.timeIntervalSince(reference) > Config.staleAfter else { return }
        if let alerted = readDate(lastAlert), now.timeIntervalSince(alerted) < 20 * 3600 { return }
        writeDate(lastAlert, now)

        let days = Int(now.timeIntervalSince(reference) / 86400)
        let since = lastSuccessDate == nil ? "since it was installed \(days) days ago" : "for \(days) days"
        Log.write("Warning shown: no successful sync \(since).")

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "iCloud to Outlook contact sync has not finished without a problem \(since)"
        alert.informativeText = "Your iCloud contacts may not be reaching Outlook.\n\n"
            + "Last problem: \(lastErrorText ?? "unknown")\n\n"
            + "To fix it, open iCloudToOutlookContactSync from the Applications folder in your home folder."
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Open Log")
        app.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.open(Config.logFile)
        }
    }
}
