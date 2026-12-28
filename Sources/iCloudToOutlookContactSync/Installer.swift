import Foundation

/// Puts the app in the person's Applications folder and schedules the daily sync.
enum Installer {
    static let installedApp = Config.home.appendingPathComponent("Applications/iCloudToOutlookContactSync.app")
    static var installedBinary: URL { installedApp.appendingPathComponent("Contents/MacOS/iCloudToOutlookContactSync") }
    private static var domain: String { "gui/\(getuid())" }

    /// The .app this process was started from, or nil when run as a bare program (during development).
    static var runningApp: URL? {
        let bundle = Bundle.main.bundleURL
        return bundle.pathExtension == "app" ? bundle : nil
    }

    static var isScheduled: Bool { FileManager.default.fileExists(atPath: Config.launchAgentFile.path) }

    @discardableResult
    private static func run(_ tool: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }

    private static var agentLoaded: Bool { run("/bin/launchctl", ["print", "\(domain)/\(Config.bundleID)"]) == 0 }

    /// Stops the scheduled job and waits until it is really gone.
    static func stopSchedule() {
        guard agentLoaded else { return }
        run("/bin/launchctl", ["bootout", "\(domain)/\(Config.bundleID)"])
        for _ in 0..<50 where agentLoaded { usleep(200_000) }
    }

    /// Copies the running app to ~/Applications unless it is already running from there.
    static func installApp() throws {
        guard let running = runningApp else {
            throw Failure("iCloudToOutlookContactSync must be opened as an app to install it.")
        }
        let files = FileManager.default
        if running.resolvingSymlinksInPath().path == installedApp.resolvingSymlinksInPath().path { return }
        do {
            // Copy next to the destination first, then swap, so a failed copy never
            // leaves the Mac with a schedule but no app.
            let folder = installedApp.deletingLastPathComponent()
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            let staged = folder.appendingPathComponent(".iCloudToOutlookContactSync.installing.app")
            try? files.removeItem(at: staged)
            try files.copyItem(at: running, to: staged)
            if files.fileExists(atPath: installedApp.path) {
                _ = try files.replaceItemAt(installedApp, withItemAt: staged)
            } else {
                try files.moveItem(at: staged, to: installedApp)
            }
        } catch {
            throw Failure("The app could not be copied to the Applications folder in your home folder: "
                + error.localizedDescription)
        }
        // A downloaded app carries a "from the internet" flag; the installed copy must
        // not, or macOS can refuse to start it for the daily sync.
        run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", installedApp.path])
    }

    /// Schedules the sync for once a day and at login.
    static func startSchedule() throws {
        let files = FileManager.default
        // Each Mac gets its own minute, so several Macs on one account do not all sync at the same moment.
        let plist: [String: Any] = [
            "Label": Config.bundleID,
            "ProgramArguments": [installedBinary.path, "sync", "--scheduled"],
            "StartCalendarInterval": ["Hour": 9, "Minute": Int.random(in: 0...59)],
            "RunAtLoad": true,
            "ProcessType": "Background",
            "StandardOutPath": "/dev/null",
            "StandardErrorPath": Config.home.appendingPathComponent("Library/Logs/iCloudToOutlookContactSync.launchd.log").path,
        ]
        do {
            try files.createDirectory(at: Config.launchAgentFile.deletingLastPathComponent(),
                                      withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: Config.launchAgentFile, options: .atomic)
        } catch {
            throw Failure("The daily schedule could not be saved: \(error.localizedDescription)")
        }
        stopSchedule()
        try? files.removeItem(at: Health.agentAlive)
        let blocked = "Your contacts were synced, but the daily sync could not be switched on. Open System Settings > "
            + "General > Login Items, turn on iCloudToOutlookContactSync under Allow in the Background, then open "
            + "this app and click the button again."
        var loaded = false
        for attempt in 0..<5 where !loaded {
            loaded = run("/bin/launchctl", ["bootstrap", domain, Config.launchAgentFile.path]) == 0 || agentLoaded
            if !loaded { usleep(UInt32(500_000 * (attempt + 1))) }
        }
        guard loaded else { throw Failure(blocked) }
        // The job starts once straight away and leaves a note when it is able to
        // run and use Contacts. No note means macOS is not letting it run.
        for _ in 0..<40 {
            if files.fileExists(atPath: Health.agentAlive.path) { return }
            usleep(250_000)
        }
        throw Failure(blocked)
    }

    /// Removes the schedule and the installed app. Settings and synced contacts stay.
    static func uninstall() {
        stopSchedule()
        try? FileManager.default.removeItem(at: Config.launchAgentFile)
        try? FileManager.default.removeItem(at: installedApp)
    }
}
