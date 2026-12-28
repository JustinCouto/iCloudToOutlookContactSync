import AppKit
import Contacts
import ContactSyncCore
import Foundation

/// What the setup window shows and does.
final class SetupModel: ObservableObject {
    struct Account: Identifiable, Equatable {
        let id: String
        let name: String
        let contacts: Int
    }

    /// Something that has to be fixed on the Mac before contacts can sync.
    struct Problem: Identifiable, Equatable {
        let id: String
        let title: String
        let text: String
        var actionTitle: String?
        var actionURL: String?
    }

    /// What a sync to the selected account would do.
    struct Preview: Equatable {
        var toSync = 0
        var leftOut = 0
        var adds = 0
        var replaces = 0
        var updates = 0
        var removes = 0
        var unchanged = 0
        var untouched = 0
        /// Names of the Outlook contacts that would be replaced.
        var replaceNames: [String] = []
    }

    enum Phase: Equatable {
        case checking
        case problems
        case choosing
        case working(String, Double?)
        case done(String)
    }

    @Published var phase: Phase = .checking
    @Published var problems: [Problem] = []
    @Published var accounts: [Account] = []
    @Published var selected: String?
    @Published var preview: Preview?
    @Published var previewError: String?
    /// Why the last attempt to sync did not finish, shown above the button until the next attempt.
    @Published var failure: String?
    @Published var exclusions: [String] = []
    @Published var exclusionError: String?
    @Published var showingExclusions = false
    @Published var installed = Installer.isScheduled

    /// True for the sample window drawn for the web page: nothing is read or written.
    var isSample = false
    private let work = DispatchQueue(label: "setup")
    private var previewRequest = 0

    init() {
        do {
            exclusions = try Config.loadExclusions().entries
        } catch {
            exclusionError = describe(error)
        }
    }

    // MARK: Checks

    /// Looks at the Mac again: Outlook, Contacts permission, iCloud, Outlook accounts.
    func refresh() {
        guard !isSample else { return }
        if case .working = phase { return }
        if phase != .choosing { phase = .checking }
        work.async { [self] in
            var found: [Problem] = []
            var list: [Account] = []

            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: Config.outlookBundleID) == nil {
                found.append(Problem(
                    id: "outlook-app", title: "Microsoft Outlook is not installed on this Mac",
                    text: "Install Microsoft Outlook from the App Store, open it and sign in to your Outlook.com "
                        + "account. Then come back to this window.",
                    actionTitle: "Open the App Store",
                    actionURL: "macappstore://apps.apple.com/app/microsoft-outlook/id985367838"))
            }

            let store = CNContactStore()
            var status = CNContactStore.authorizationStatus(for: .contacts)
            if status == .notDetermined {
                let asked = DispatchSemaphore(value: 0)
                store.requestAccess(for: .contacts) { _, _ in asked.signal() }
                asked.wait()
                status = CNContactStore.authorizationStatus(for: .contacts)
            }
            if status != .authorized {
                found.append(Problem(
                    id: "contacts-access", title: "This app is not allowed to use your contacts",
                    text: "It needs to read your iCloud contacts and write them to your Outlook account. Open "
                        + "Privacy & Security > Contacts in System Settings and turn on iCloudToOutlookContactSync.",
                    actionTitle: "Open Contacts Privacy Settings",
                    actionURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts"))
            } else {
                do {
                    _ = try MacContacts.iCloudContainer(store)
                } catch {
                    found.append(Problem(
                        id: "icloud", title: "iCloud Contacts is not set up on this Mac",
                        text: "Open System Settings, click your name, then iCloud, click See All if you do not see Contacts, and "
                            + "turn on Contacts. Wait until your contacts show up in the Contacts app. " + Self.detail(error, unless: MacContacts.noICloud),
                        actionTitle: "Open iCloud Settings",
                        actionURL: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings"))
                }
                do {
                    list = try MacContacts.outlookAccounts(store).map {
                        Account(id: $0.identifier, name: $0.name, contacts: (try? MacContacts.count(in: $0, store)) ?? 0)
                    }
                } catch {
                    list = []
                    Log.write("Could not list the Outlook accounts: \(describe(error))")
                }
                if list.isEmpty {
                    found.append(Problem(
                        id: "outlook-account",
                        title: "You have no Outlook.com accounts set up to sync your iCloud Contacts to",
                        text: "Add your personal Outlook.com account in two places. First in Outlook itself. Then in "
                            + "System Settings > Internet Accounts: choose Add Account, then Microsoft Exchange, sign "
                            + "in, and turn on Contacts for that account. That switch is what lets this Mac send "
                            + "contacts to Outlook.com.",
                        actionTitle: "Open Internet Accounts",
                        actionURL: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension"))
                }
            }

            DispatchQueue.main.async { [self] in
                problems = found
                accounts = list
                if found.isEmpty {
                    let saved = Config.targetAccountID()
                    if selected == nil || !list.contains(where: { $0.id == selected }) {
                        selected = list.first(where: { $0.id == saved })?.id
                    }
                    phase = .choosing
                    loadPreview()
                } else {
                    phase = .problems
                }
            }
        }
    }

    private static func detail(_ error: Error, unless standard: String) -> String {
        let text = describe(error)
        return text == standard ? "" : text
    }

    func select(_ account: Account) {
        guard phase == .choosing else { return }
        selected = account.id
        loadPreview()
    }

    /// Works out, without changing anything, what a sync to the selected account would do.
    func loadPreview() {
        guard !isSample else { return }
        preview = nil
        previewError = nil
        previewRequest += 1
        let request = previewRequest
        guard let id = selected else { return }
        work.async { [self] in
            var result: Preview?
            var failure: String?
            do {
                let store = CNContactStore()
                guard let target = try MacContacts.outlookAccounts(store).first(where: { $0.identifier == id }) else {
                    throw Failure("That account is no longer on this Mac.")
                }
                let context = try SyncEngine.prepare(store: store, target: target, allowLargeDelete: true)
                let plan = context.plan
                let replaces = plan.takeovers.count
                result = Preview(
                    toSync: context.source.count, leftOut: context.skipped,
                    adds: plan.creates.count, replaces: replaces, updates: plan.updates.count - replaces,
                    removes: plan.deletes.count, unchanged: plan.unchanged,
                    untouched: context.remote.count - plan.updates.count - plan.deletes.count - plan.unchanged,
                    replaceNames: plan.takeovers.map(\.remote.displayName).sorted())
            } catch {
                failure = describe(error)
            }
            DispatchQueue.main.async { [self] in
                guard request == previewRequest else { return }
                preview = result
                previewError = failure
            }
        }
    }

    // MARK: Do-not-sync list

    /// Adds what the person typed. Returns a message when it is not an email address or domain.
    func addExclusion(_ raw: String) -> String? {
        let pieces = raw.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline || $0 == " " })
            .map(String.init)
        guard !pieces.isEmpty else { return nil }
        var cleaned: [String] = []
        for piece in pieces {
            guard let entry = ExclusionList.clean(piece) else {
                return "\u{201C}\(piece)\u{201D} is not an email address or a domain. "
                    + "Type something like someone@example.com or example.com."
            }
            cleaned.append(entry)
        }
        var all = exclusions
        for entry in cleaned where !all.contains(entry) { all.append(entry) }
        return saveExclusions(all)
    }

    func removeExclusion(_ entry: String) {
        _ = saveExclusions(exclusions.filter { $0 != entry })
    }

    private func saveExclusions(_ entries: [String]) -> String? {
        let sorted = ExclusionList(text: entries.joined(separator: "\n")).entries
        if !isSample {
            do {
                try Config.saveExclusions(sorted)
            } catch {
                return "The list could not be saved: \(error.localizedDescription)"
            }
        }
        exclusions = sorted
        exclusionError = nil
        return nil
    }

    // MARK: Install and sync

    var selectedAccount: Account? { accounts.first { $0.id == selected } }

    /// True when another account in the list has the same name, so the two cannot be told apart.
    func nameIsAmbiguous(_ account: Account) -> Bool {
        accounts.filter { $0.name.caseInsensitiveCompare(account.name) == .orderedSame }.count > 1
    }

    /// What the person agrees to before the sync starts.
    var confirmation: String {
        guard let preview, let account = selectedAccount else { return "" }
        var lines = ["\(Self.count(preview.toSync, "iCloud contact")) with an email address will be kept in "
            + "\u{201C}\(account.name)\u{201D}, and this Mac will sync them once a day."]
        if preview.replaces > 0 {
            let shown = preview.replaceNames.prefix(8).joined(separator: ", ")
            let more = preview.replaceNames.count > 8 ? " and \(preview.replaceNames.count - 8) more" : ""
            lines.append("\(Self.count(preview.replaces, "contact")) already in that account "
                + "\(preview.replaces == 1 ? "matches" : "match") an iCloud contact by email address and will be "
                + "replaced by the iCloud version: \(shown)\(more). The name, email addresses and photo come from "
                + "iCloud. Everything else on \(preview.replaces == 1 ? "that Outlook contact" : "those Outlook contacts"), "
                + "such as phone numbers, addresses and notes, will be removed from Outlook.")
        }
        if preview.removes > 0 {
            lines.append("\(Self.count(preview.removes, "contact")) that this app copied before will be removed from "
                + "that account, because \(preview.removes == 1 ? "it is" : "they are") no longer in iCloud, no "
                + "longer \(preview.removes == 1 ? "has" : "have") an email address, or "
                + "\(preview.removes == 1 ? "is" : "are") on your do-not-sync list.")
        }
        if let old = Config.targetAccount(), let oldID = Config.targetAccountID(), oldID != account.id,
           accounts.contains(where: { $0.id == oldID }) {
            lines.append("Until now this Mac synced to \u{201C}\(old)\u{201D}. The contacts copied there stay there "
                + "and will no longer be updated.")
        }
        lines.append("Nothing in iCloud is changed.")
        return lines.joined(separator: "\n\n")
    }

    static func count(_ number: Int, _ noun: String) -> String {
        "\(number) \(noun)\(number == 1 ? "" : "s")"
    }

    /// Thrown when the account changed between what the person agreed to and the sync itself.
    private struct PlanChanged: Error {}

    func installAndSync() {
        guard phase == .choosing, let account = selectedAccount, let agreed = preview, !isSample else { return }
        failure = nil
        phase = .working("Getting ready\u{2026}", nil)
        work.async { [self] in
            var syncError: Error?
            var summary = ""
            do {
                // Look at the account once more before anything is saved: the person
                // agreed to a certain number of replaced and removed contacts, and
                // must be asked again if that number has grown since.
                let store = CNContactStore()
                guard let target = try MacContacts.outlookAccounts(store).first(where: { $0.identifier == account.id }) else {
                    throw Failure("The account \u{201C}\(account.name)\u{201D} is no longer on this Mac.")
                }
                let check = try SyncEngine.prepare(store: store, target: target, allowLargeDelete: true)
                if check.plan.takeovers.count > agreed.replaces || check.plan.deletes.count > agreed.removes {
                    throw PlanChanged()
                }

                try Config.saveTargetAccount(name: account.name, id: account.id)
                Installer.stopSchedule()
                if Installer.runningApp != nil { try Installer.installApp() }
                report("Reading your contacts\u{2026}", nil)
                do {
                    let outcome: SyncResult? = try SyncEngine.withLock {
                        let context = try SyncEngine.prepare(allowLargeDelete: true)
                        if context.plan.takeovers.count > agreed.replaces || context.plan.deletes.count > agreed.removes {
                            throw PlanChanged()
                        }
                        let result = try SyncEngine.apply(context) { done, total in
                            self.report("Copying contacts to Outlook\u{2026} \(done) of \(total)",
                                        total == 0 ? nil : Double(done) / Double(total))
                        }
                        let plan = context.plan
                        summary = "\(Self.count(context.source.count - result.failed, "iCloud contact")) "
                            + "\(context.source.count - result.failed == 1 ? "is" : "are") now in "
                            + "\u{201C}\(account.name)\u{201D} "
                            + "(\(plan.creates.count) added, \(plan.updates.count) updated, \(plan.deletes.count) removed)."
                        if result.failed > 0 {
                            summary += " \(Self.count(result.failed, "contact")) could not be copied and will be "
                                + "tried again tomorrow."
                        }
                        if result.photoProblems > 0 {
                            summary += " \(Self.count(result.photoProblems, "photo")) could not be saved and will be "
                                + "tried again tomorrow."
                        }
                        return result
                    }
                    guard let outcome else {
                        throw Failure("A sync is already running on this Mac. Wait a few minutes and try again.")
                    }
                    Health.recordSuccess(outcome.summary)
                    Log.write("Sync finished: \(outcome.summary).")
                } catch {
                    syncError = error
                    if !(error is PlanChanged) {
                        Health.recordFailure(describe(error))
                        Log.write("Sync failed: \(describe(error))")
                    }
                }
                // Schedule the daily sync even if this first one had a problem, so it is tried again.
                if Installer.runningApp != nil {
                    report("Scheduling the daily sync\u{2026}", nil)
                    try Installer.startSchedule()
                }
                if let syncError { throw syncError }
                finish(done: summary, failure: nil)
            } catch is PlanChanged {
                finish(done: nil, failure: "The contacts in \u{201C}\(account.name)\u{201D} changed while this window "
                    + "was open, so nothing was synced. Check the numbers below and click the button again.")
            } catch {
                finish(done: nil, failure: describe(error))
            }
        }
    }

    private func report(_ text: String, _ fraction: Double?) {
        DispatchQueue.main.async { self.phase = .working(text, fraction) }
    }

    private func finish(done summary: String?, failure message: String?) {
        DispatchQueue.main.async { [self] in
            installed = Installer.isScheduled
            if let summary {
                phase = .done(summary)
            } else {
                // Back to the choice, with the reason shown and fresh numbers.
                failure = message
                phase = .choosing
                refresh()
            }
        }
    }

    func backToChoosing() {
        phase = .checking
        refresh()
    }

    /// Removes the app and its schedule, then calls `completion` on the main thread.
    func uninstall(completion: @escaping () -> Void) {
        phase = .working("Uninstalling\u{2026}", nil)
        work.async {
            Installer.uninstall()
            DispatchQueue.main.async(execute: completion)
        }
    }

    // MARK: Sample data for the picture on the web page

    static func sample(_ state: String) -> SetupModel {
        let model = SetupModel()
        model.isSample = true
        model.installed = false
        model.exclusions = ["example.org", "old-address@example.com"]
        model.exclusionError = nil
        switch state {
        case "problems":
            model.phase = .problems
            model.problems = [
                Problem(id: "icloud", title: "iCloud Contacts is not set up on this Mac",
                        text: "Open System Settings, click your name, then iCloud, and turn on Contacts. Wait until "
                            + "your contacts show up in the Contacts app.",
                        actionTitle: "Open iCloud Settings", actionURL: nil),
                Problem(id: "outlook-account",
                        title: "You have no Outlook.com accounts set up to sync your iCloud Contacts to",
                        text: "Add your personal Outlook.com account in two places. First in Outlook itself. Then in "
                            + "System Settings > Internet Accounts: choose Add Account, then Microsoft Exchange, sign "
                            + "in, and turn on Contacts for that account. That switch is what lets this Mac send "
                            + "contacts to Outlook.com.",
                        actionTitle: "Open Internet Accounts", actionURL: nil),
            ]
        case "done":
            model.accounts = [Account(id: "1", name: "Outlook.com (Personal)", contacts: 212)]
            model.selected = "1"
            model.phase = .done("212 iCloud contacts are now in \u{201C}Outlook.com (Personal)\u{201D} "
                + "(209 added, 3 updated, 0 removed).")
        default:
            model.accounts = [
                Account(id: "1", name: "Outlook.com (Personal)", contacts: 3),
                Account(id: "2", name: "Family Outlook.com", contacts: 0),
            ]
            model.selected = "1"
            model.preview = Preview(toSync: 212, leftOut: 58, adds: 209, replaces: 3, updates: 0,
                                    removes: 0, unchanged: 0, untouched: 0)
            model.phase = .choosing
        }
        return model
    }
}
