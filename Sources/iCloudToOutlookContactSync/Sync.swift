import Contacts
import ContactSyncCore
import Foundation

/// Everything one sync needs, read from the Mac's Contacts, plus the plan of changes.
struct SyncContext {
    let store: CNContactStore
    let target: CNContainer
    let exclusions: ExclusionList
    let source: [SourceContact]
    /// iCloud contacts left out (no email address, or on the do-not-sync list).
    let skipped: Int
    let blocked: [String]
    let remote: [RemoteContact]
    let plan: SyncPlan

    var planSummary: String {
        "\(plan.creates.count) to add, \(plan.updates.count) to update, "
            + "\(plan.deletes.count) to remove, \(plan.unchanged) unchanged"
    }

    var overview: String {
        "iCloud: \(source.count) contacts to sync, \(skipped) left out (no email address, or an address on the "
            + "do-not-sync list of \(exclusions.count) entries). Outlook account \"\(target.name)\": \(remote.count) contacts."
    }
}

struct SyncResult {
    let summary: String
    /// Contacts that could not be copied this time (the rest were).
    let failed: Int
    /// Contacts that were copied without their photo.
    let photoProblems: Int
}

enum SyncEngine {
    /// Reads both sides and works out what would change. Changes nothing.
    static func prepare(allowLargeDelete: Bool) throws -> SyncContext {
        try Prereqs.checkOutlookInstalled()
        guard let accountName = Config.targetAccount() else {
            throw Failure("No Outlook account has been chosen yet. Open iCloudToOutlookContactSync to choose one.")
        }
        let store = CNContactStore()
        try MacContacts.requireAccess(store)
        let target = try MacContacts.targetContainer(store, named: accountName, id: Config.targetAccountID())
        return try prepare(store: store, target: target, allowLargeDelete: allowLargeDelete)
    }

    static func prepare(store: CNContactStore, target: CNContainer, allowLargeDelete: Bool) throws -> SyncContext {
        let exclusions = try Config.loadExclusions()
        let (source, skipped, blocked) = try MacContacts.readICloud(store, exclusions: exclusions)
        let remote = try MacContacts.readOutlook(store, target)
        let plan = try SyncPlan.make(source: source, remote: remote, allowLargeDelete: allowLargeDelete)
        return SyncContext(store: store, target: target, exclusions: exclusions, source: source,
                           skipped: skipped, blocked: blocked, remote: remote, plan: plan)
    }

    /// Carries out the plan. `progress` is called with (done, total) after each contact.
    static func apply(_ context: SyncContext, progress: (Int, Int) -> Void = { _, _ in }) throws -> SyncResult {
        let plan = context.plan
        Log.write(context.overview)
        Log.write("Plan: \(context.planSummary).")
        if !context.exclusions.ignored.isEmpty {
            Log.write("Do-not-sync entries that are neither an email address nor a domain, and were ignored: "
                + context.exclusions.ignored.joined(separator: ", "))
        }
        let total = plan.creates.count + plan.updates.count + plan.deletes.count
        var done = 0
        var failures: [String] = []
        var photoProblems = 0
        func attempt(_ what: String, _ name: String, _ work: () throws -> Bool) {
            do {
                if try work() {
                    Log.write("\(what) \(name)")
                } else {
                    photoProblems += 1
                    Log.write("\(what) \(name), but its photo could not be saved")
                }
            } catch {
                failures.append("\(what) \(name): \(describe(error))")
            }
            done += 1
            progress(done, total)
        }
        for contact in plan.creates {
            attempt("Added", contact.displayName) { try MacContacts.create(contact, in: context.target, context.store) }
        }
        for change in plan.updates {
            let what = change.remote.marker == nil
                ? "Replaced the existing Outlook contact \"\(change.remote.displayName)\" with" : "Updated"
            attempt(what, change.contact.displayName) {
                try MacContacts.replace(change, in: context.target, context.store)
            }
        }
        for old in plan.deletes {
            attempt("Removed", old.displayName) {
                try MacContacts.delete(old, in: context.target, context.store)
                return true
            }
        }
        failures.prefix(20).forEach { Log.write("Failed: \($0)") }
        // One contact that Outlook will not accept must not make every daily sync
        // count as broken. A few failures are reported; many mean something is wrong.
        if failures.count > max(2, context.source.count / 20) {
            throw Failure("\(total - failures.count) of \(total) contact changes were made, but \(failures.count) "
                + "failed. First: \(failures[0])")
        }
        var summary = "\(plan.creates.count) added, \(plan.updates.count) updated, \(plan.deletes.count) removed, "
            + "\(plan.unchanged) unchanged"
        if photoProblems > 0 { summary += " (\(photoProblems) without their photo, to be tried again)" }
        if !failures.isEmpty {
            summary += ". \(failures.count) could not be copied: \(failures[0])"
        }
        return SyncResult(summary: summary, failed: failures.count, photoProblems: photoProblems)
    }

    /// Runs `body` while holding this Mac's sync lock. Returns nil if another sync holds it.
    static func withLock<T>(_ body: () throws -> T) rethrows -> T? {
        try? FileManager.default.createDirectory(at: Config.supportDir, withIntermediateDirectories: true)
        let descriptor = open(Config.lockFile.path, O_CREAT | O_RDWR, 0o644)
        guard descriptor >= 0 else { return try body() }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { return nil }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }
}
