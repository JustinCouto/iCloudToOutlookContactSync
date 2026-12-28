import ContactSyncCore
import Foundation

enum Config {
    static let bundleID = "app.iCloudToOutlookContactSync"
    static let outlookBundleID = "com.microsoft.Outlook"
    static let staleAfter: TimeInterval = 7 * 24 * 3600

    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let supportDir = home.appendingPathComponent("Library/Application Support/iCloudToOutlookContactSync")
    static let exclusionFile = supportDir.appendingPathComponent("do_not_sync.txt")
    /// Holds the name of the Outlook account that contacts are copied to, as it
    /// appears in System Settings > Internet Accounts.
    static let accountFile = supportDir.appendingPathComponent("outlook_account.txt")
    /// The same account's identifier in this Mac's Contacts. The name alone is not
    /// enough when two accounts are called the same.
    static let accountIDFile = supportDir.appendingPathComponent("outlook_account_id.txt")
    /// Held while a sync runs, so two never run at once on this Mac.
    static let lockFile = supportDir.appendingPathComponent("sync.lock")
    static let logFile = home.appendingPathComponent("Library/Logs/iCloudToOutlookContactSync.log")
    static let launchAgentFile = home.appendingPathComponent("Library/LaunchAgents/\(bundleID).plist")

    private static func firstLine(_ url: URL) -> String? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    /// The name of the Outlook account to sync to, or nil if none has been chosen yet.
    static func targetAccount() -> String? { firstLine(accountFile) }
    static func targetAccountID() -> String? { firstLine(accountIDFile) }

    static func saveTargetAccount(name: String, id: String) throws {
        try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        try (name + "\n").write(to: accountFile, atomically: true, encoding: .utf8)
        try (id + "\n").write(to: accountIDFile, atomically: true, encoding: .utf8)
    }

    static let exclusionHeader = """
        # Do-not-sync list. Contacts are never copied to Outlook for these.
        # One email address or whole domain per line (commas also work).
        # Upper/lower case does not matter. Examples:
        #
        #   someone@example.com
        #   example.org

        """

    /// Reads the do-not-sync list. A missing file is an empty list. A file that is
    /// there but cannot be read stops the sync: treating it as empty would copy
    /// every contact the person asked to keep out.
    static func loadExclusions() throws -> ExclusionList {
        guard FileManager.default.fileExists(atPath: exclusionFile.path) else { return ExclusionList(text: "") }
        guard let data = try? Data(contentsOf: exclusionFile), let text = String(data: data, encoding: .utf8) else {
            throw Failure("The do-not-sync list could not be read, so nothing was synced. Open iCloudToOutlookContactSync "
                + "and save the list again. File: \(exclusionFile.path)")
        }
        return ExclusionList(text: text)
    }

    static func saveExclusions(_ entries: [String]) throws {
        try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        let text = exclusionHeader + entries.map { $0 + "\n" }.joined()
        try text.write(to: exclusionFile, atomically: true, encoding: .utf8)
    }
}

/// An error whose message is meant to be shown to the person using the Mac.
struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func describe(_ error: Error) -> String {
    switch error {
    case let error as Failure: return error.description
    case let error as SyncPlanError: return error.description
    default: return error.localizedDescription
    }
}

enum Log {
    static func write(_ message: String) {
        print(message)
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        let line = "\(formatter.string(from: Date())) \(message)\n"
        let url = Config.logFile
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Keep the log small: start over once it passes 1 MB.
        if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int, size > 1_000_000 {
            try? FileManager.default.removeItem(at: url)
        }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}
