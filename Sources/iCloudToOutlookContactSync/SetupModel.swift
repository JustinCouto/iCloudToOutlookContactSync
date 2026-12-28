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
    }

    enum Phase: Equatable {
        case checking
        case problems
        case choosing
        case working(String, Double?)
        case done(String)
        case failed(String)
    }

    @Published var phase: Phase = .checking
    @Published var problems: [Problem] = []
    @Published var accounts: [Account] = []
    @Published var selected: String?
    @Published var preview: Preview?
    @Published var previewError: String?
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
        phase = .checking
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
                        text: "Open System Settings, click your name, then iCloud, and turn on Contacts. Wait until "
                            + "your contacts show up in the Contacts app. " + Self.detail(error, unless: MacContacts.noICloud),
                        actionTitle: "Open iCloud Settings",
                        actionURL: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings"))
                }
                do {
                    list = try MacContacts.outlookAccounts(store).map {
                        Account(id: $0.identifier, name: $0.name, contacts: (try? MacContacts.count(in: $0, store)) ?? 0)
                    }
                } catch {
                    list = []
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
                    untouched: context.remote.count - plan.updates.count - plan.deletes.count - plan.unchanged)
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

    /// The question to ask before anything already in the Outlook account is replaced or removed.
    var confirmation: String? {
        guard let preview, let account = selectedAccount else { return nil }
        var lines: [String] = []
        if preview.replaces > 0 {
            lines.append("\(Self.count(preview.replaces, "contact")) already in \u{201C}\(account.name)\u{201D} "
                + "\(preview.replaces == 1 ? "has" : "have") the same email address as an iCloud contact and will be "
                + "replaced by the iCloud version. Only the name, email addresses and photo are kept. Anything else "
                + "on \(preview.replaces == 1 ? "that Outlook contact" : "those Outlook contacts"), such as phone "
                + "numbers, addresses and notes, will be removed from Outlook.")
        }
        if preview.removes > 0 {
            lines.append("\(Self.count(preview.removes, "contact")) that this app copied before will be removed from "
                + "\u{201C}\(account.name)\u{201D}, because \(preview.removes == 1 ? "it is" : "they are") no longer "
                + "in iCloud, no longer \(preview.removes == 1 ? "has" : "have") an email address, or "
                + "\(preview.removes == 1 ? "is" : "are") on your do-not-sync list.")
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n\n")
    }

    static func count(_ number: Int, _ noun: String) -> String {
        "\(number) \(noun)\(number == 1 ? "" : "s")"
    }

    func installAndSync() {
        guard phase == .choosing || isFailed, let account = selectedAccount, !isSample else { return }
        phase = .working("Getting ready\u{2026}", nil)
        work.async { [self] in
            var syncError: Error?
            var summary = ""
            do {
                try Config.saveTargetAccount(name: account.name, id: account.id)
                Installer.stopSchedule()
                if Installer.runningApp != nil { try Installer.installApp() }
                report("Reading your contacts\u{2026}", nil)
                do {
                    let outcome: SyncResult? = try SyncEngine.withLock {
                        let context = try SyncEngine.prepare(allowLargeDelete: true)
                        let result = try SyncEngine.apply(context) { done, total in
                            self.report("Copying contacts to Outlook\u{2026} \(done) of \(total)",
                                        total == 0 ? nil : Double(done) / Double(total))
                        }
                        let plan = context.plan
                        summary = "\(Self.count(context.source.count, "iCloud contact")) "
                            + "\(context.source.count == 1 ? "is" : "are") now in \u{201C}\(account.name)\u{201D} "
                            + "(\(plan.creates.count) added, \(plan.updates.count) updated, \(plan.deletes.count) removed)."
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
                    Health.recordFailure(describe(error))
                    Log.write("Sync failed: \(describe(error))")
                }
                // Schedule the daily sync even if this first one had a problem, so it is tried again.
                if Installer.runningApp != nil {
                    report("Scheduling the daily sync\u{2026}", nil)
                    try Installer.startSchedule()
                }
                if let syncError { throw syncError }
                finish(.done(summary))
            } catch {
                finish(.failed(describe(error)))
            }
        }
    }

    var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    private func report(_ text: String, _ fraction: Double?) {
        DispatchQueue.main.async { self.phase = .working(text, fraction) }
    }

    private func finish(_ phase: Phase) {
        DispatchQueue.main.async {
            self.phase = phase
            self.installed = Installer.isScheduled
        }
    }

    func backToChoosing() {
        phase = .checking
        refresh()
    }

    func uninstall() {
        Installer.uninstall()
        installed = false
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
