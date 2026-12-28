import AppKit
import Contacts
import ContactSyncCore
import Foundation

let usage = """
    iCloudToOutlookContactSync: copies iCloud contacts (name, email, photo) to an Outlook account, one way.

    Open the app without a command to set it up or change its settings.

    Usage: iCloudToOutlookContactSync <command>

      sync                  Sync now
      sync --dry-run        Show what a sync would change, without changing anything
      sync --dry-run --photos
                            Also list each contact that has a photo and whether Outlook's copy has it
      sync --allow-large-delete
                            Sync even if many contacts would be removed from Outlook
      status                Show when the last sync worked and any current problem
      accounts              List the Outlook accounts on this Mac that contacts can go to

    Outlook account:  \(Config.accountFile.path)
    Do-not-sync list: \(Config.exclusionFile.path)
    Log:              \(Config.logFile.path)
    """

func printDryRun(_ context: SyncContext, photos: Bool) {
    let plan = context.plan
    print(context.overview)
    let withPhoto = context.source.filter { $0.photo != nil }
    let held = (try? MacContacts.emailsWithPhoto(context.store, context.target)) ?? []
    let missing = withPhoto.filter { contact in !contact.emails.contains { held.contains($0.lowercased()) } }
    print("Photos: \(withPhoto.count) of the iCloud contacts to sync have one; "
        + "\(withPhoto.count - missing.count) of those are on the Outlook contact on this Mac.")
    if photos {
        let details = (try? MacContacts.photoDetails(context.store, context.target)) ?? [:]
        for contact in withPhoto {
            let state = missing.contains(contact) ? "MISSING" : "present"
            print("  photo \(state) for \(contact.displayName): "
                + (details[contact.emails[0].lowercased()] ?? "no Outlook contact with that address"))
        }
    }
    print("Dry run, nothing was changed: \(context.planSummary).")
    plan.creates.forEach { print("  add     \($0.displayName) <\($0.emails.joined(separator: ", "))>") }
    for update in plan.updates {
        let what = [update.dataChanged ? "details" : nil, update.photoChanged ? "photo" : nil].compactMap { $0 }
        let takeover = update.remote.marker == nil
            ? ", replacing the existing Outlook contact \"\(update.remote.displayName)\"" : ""
        print("  update  \(update.contact.displayName) (\(what.joined(separator: " + "))\(takeover))")
    }
    plan.deletes.forEach { print("  remove  \($0.displayName) <\($0.emails.joined(separator: ", "))>") }
    if !context.blocked.isEmpty { print("Left out because of the do-not-sync list (\(context.blocked.count)):") }
    context.blocked.forEach { print("  blocked \($0)") }
    if !context.exclusions.ignored.isEmpty {
        print("Do-not-sync entries that were ignored (not an email address or domain): "
            + context.exclusions.ignored.joined(separator: ", "))
    }
    let untouched = context.remote.count - plan.updates.count - plan.deletes.count - plan.unchanged
    if untouched > 0 { print("  \(untouched) other Outlook contacts are not managed by iCloudToOutlookContactSync and stay as they are.") }
}

func status() {
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    print("Last successful sync: \(Health.lastSuccessDate.map(formatter.string(from:)) ?? "never")")
    print("Current problem:      \(Health.lastErrorText ?? "none")")
    print("Outlook account:      \(Config.targetAccount() ?? "not chosen yet")")
    print("Daily schedule:       \(Installer.isScheduled ? "installed" : "not installed")")
    let list = (try? Config.loadExclusions()).map { "\($0.count) entries" } ?? "cannot be read"
    print("Do-not-sync list:     \(list) in \(Config.exclusionFile.path)")
    print("Log:                  \(Config.logFile.path)")
}

/// The `sync` command. Never returns.
func syncCommand(_ flags: Set<String>) -> Never {
    let dryRun = flags.contains("--dry-run")
    let scheduled = flags.contains("--scheduled")

    if dryRun {
        do {
            printDryRun(try SyncEngine.prepare(allowLargeDelete: true), photos: flags.contains("--photos"))
            exit(0)
        } catch {
            print("Dry run failed: \(describe(error))")
            exit(1)
        }
    }

    if scheduled {
        // The job starts every day and at every login; one good sync a day is enough.
        if let last = Health.lastSuccessDate, Date().timeIntervalSince(last) < 20 * 3600 { exit(0) }
        // If earlier runs have been failing for a week, say so even if this run hangs.
        if Health.hasProblem { Health.warnIfStale() }
        // Give iCloud and the Outlook account time to bring this Mac up to date,
        // and keep several Macs from syncing at the same moment.
        sleep(UInt32.random(in: 90...300))
    }

    // Never hang for ever (for example on a permission question nobody answers).
    DispatchQueue.global().asyncAfter(deadline: .now() + 30 * 60) {
        let message = "The sync did not finish within 30 minutes and was stopped. If macOS is asking whether "
            + "iCloudToOutlookContactSync may access your contacts, click Allow."
        Health.recordFailure(message)
        Log.write("Sync failed: \(message)")
        exit(1)
    }

    do {
        let result = try SyncEngine.withLock {
            try SyncEngine.apply(try SyncEngine.prepare(allowLargeDelete: flags.contains("--allow-large-delete")))
        }
        guard let result else {
            Log.write("Another sync is already running on this Mac, so this one did nothing.")
            exit(scheduled ? 0 : 1)
        }
        Health.recordSuccess(result.summary)
        Log.write("Sync finished: \(result.summary).")
        exit(0)
    } catch {
        let message = describe(error)
        Health.recordFailure(message)
        Log.write("Sync failed: \(message)")
        Health.warnIfStale()
        exit(1)
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
let flags = Set(arguments.dropFirst())

/// Stops with an explanation when a flag is not one the command knows. A mistyped
/// "--dry-run" must never turn into a real sync.
func allowOnly(_ known: Set<String>) {
    let unknown = arguments.dropFirst().filter { !known.contains($0) }
    guard unknown.isEmpty else {
        print("Unknown option: \(unknown.joined(separator: " "))\n\n\(usage)")
        exit(2)
    }
}

// macOS may pass its own arguments (such as -NSDocumentRevisionsDebugMode) when it opens an app.
let command = arguments.first.flatMap { $0.hasPrefix("-") && !["--help", "-h"].contains($0) ? nil : $0 }

switch command {
case nil:
    Health.prepare()
    SetupApp.run()
case "sync":
    allowOnly(["--dry-run", "--photos", "--allow-large-delete", "--scheduled"])
    Health.prepare()
    syncCommand(flags)
case "status":
    allowOnly([])
    Health.prepare()
    status()
case "accounts":
    allowOnly([])
    do {
        let store = CNContactStore()
        try MacContacts.requireAccess(store)
        _ = try MacContacts.iCloudContainer(store)
        let accounts = try MacContacts.outlookAccounts(store)
        if accounts.isEmpty { throw Failure(MacContacts.noOutlookAccount) }
        accounts.forEach { print($0.name) }
    } catch {
        print("ERROR: \(describe(error))")
        exit(1)
    }
case "render-setup":
    // For the maintainer: draws the setup window with sample data into a PNG (used on the web page).
    SetupApp.renderSample(to: arguments.dropFirst().first ?? "setup.png",
                          state: arguments.dropFirst(2).first ?? "ready")
case "help", "--help", "-h":
    print(usage)
default:
    print(usage)
    exit(2)
}
