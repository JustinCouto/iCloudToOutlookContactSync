import AddressBook
import AppKit
import Contacts
import ContactSyncCore
import ImageIO

enum Prereqs {
    static func checkOutlookInstalled() throws {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: Config.outlookBundleID) != nil else {
            throw Failure("Microsoft Outlook is not installed on this Mac. Install Outlook from the App Store "
                + "and sign in to your outlook.com account, then try again.")
        }
    }
}

/// Reads iCloud contacts and writes Outlook contacts, both through the Mac's own
/// Contacts. macOS then carries the Outlook account's changes to Microsoft.
enum MacContacts {
    static let noAccess = "iCloudToOutlookContactSync is not allowed to use Contacts. Open System Settings > Privacy & "
        + "Security > Contacts and turn it on for iCloudToOutlookContactSync (or for Terminal, if you ran this from Terminal)."

    /// Asks for Contacts permission if needed. Blocks until the person answers.
    static func requireAccess(_ store: CNContactStore) throws {
        var status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .notDetermined {
            let done = DispatchSemaphore(value: 0)
            store.requestAccess(for: .contacts) { _, _ in done.signal() }
            done.wait()
            status = CNContactStore.authorizationStatus(for: .contacts)
        }
        guard status == .authorized else { throw Failure(noAccess) }
    }

    static let noICloud = "iCloud Contacts is not set up on this Mac. Open System Settings > your name > iCloud, "
        + "turn on Contacts, wait for your contacts to appear in the Contacts app, then try again."

    /// The iCloud account inside the Mac's Contacts. iCloud is a CardDAV account;
    /// so are Google, Yahoo and others, so it is picked by name and never guessed.
    static func iCloudContainer(_ store: CNContactStore) throws -> CNContainer {
        let cardDAV = try store.containers(matching: nil).filter { $0.type == .cardDAV }
        if cardDAV.isEmpty { throw Failure(noICloud) }
        let named = cardDAV.filter { $0.name.lowercased().contains("icloud") || $0.name.lowercased() == "card" }
        if named.count == 1 { return named[0] }
        let found = cardDAV.map { "\"\($0.name)\"" }.joined(separator: ", ")
        if named.isEmpty {
            throw Failure("iCloud Contacts was not found on this Mac (contact accounts found: \(found)). Open System "
                + "Settings > your name > iCloud and turn on Contacts, then try again.")
        }
        throw Failure("This Mac has more than one iCloud contacts account (\(found)), so it is not clear which to copy from.")
    }

    /// Outlook/Exchange accounts that have Contacts turned on in Internet Accounts.
    static func outlookAccounts(_ store: CNContactStore) throws -> [CNContainer] {
        let exchange = try store.containers(matching: nil).filter { $0.type == .exchange }
        // macOS lists each account and also the folders inside it; keep the accounts.
        let accounts = exchange.filter { $0.identifier.hasSuffix(":ABAccount") }
        return accounts.isEmpty ? exchange : accounts
    }

    static let noOutlookAccount = "No Outlook account with Contacts turned on was found on this Mac. Open System "
        + "Settings > Internet Accounts, add your outlook.com account (choose Microsoft Exchange) if it is not there, "
        + "and turn on Contacts for it."

    /// The Outlook account that was chosen in setup: by its identifier on this
    /// Mac if it is still there, otherwise by name when exactly one has that name.
    static func targetContainer(_ store: CNContactStore, named name: String, id: String?) throws -> CNContainer {
        let accounts = try outlookAccounts(store)
        if accounts.isEmpty { throw Failure(noOutlookAccount) }
        if let id, let match = accounts.first(where: { $0.identifier == id }) { return match }
        let sameName = accounts.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        if sameName.count == 1 { return sameName[0] }
        if sameName.count > 1 {
            throw Failure("More than one Outlook account on this Mac is called \"\(name)\". Open "
                + "iCloudToOutlookContactSync and choose the account again.")
        }
        throw Failure("The Outlook account \"\(name)\" was not found in this Mac's Contacts. Accounts found: "
            + accounts.map { "\"\($0.name)\"" }.joined(separator: ", ") + ". Check that System Settings > Internet "
            + "Accounts has Contacts turned on for it, or open iCloudToOutlookContactSync and choose another account.")
    }

    static func count(in container: CNContainer, _ store: CNContactStore) throws -> Int {
        try cards(in: container, store, keys: []).count
    }

    /// The cards stored in one account. Not "unified": macOS otherwise merges a
    /// person's iCloud and Outlook cards into one, which would mix the two sides.
    private static func cards(in container: CNContainer, _ store: CNContactStore,
                              keys: [String]) throws -> [CNContact] {
        let request = CNContactFetchRequest(keysToFetch: keys as [CNKeyDescriptor])
        request.predicate = CNContact.predicateForContactsInContainer(withIdentifier: container.identifier)
        request.unifyResults = false
        var result: [CNContact] = []
        try store.enumerateContacts(with: request) { contact, _ in result.append(contact) }
        return result
    }

    /// Reads iCloud contacts and applies the do-not-sync list.
    /// Returns the contacts to sync, how many were left out in total, and a
    /// description of each contact left out because of the do-not-sync list.
    static func readICloud(_ store: CNContactStore, exclusions: ExclusionList) throws
        -> (contacts: [SourceContact], skipped: Int, blocked: [String]) {
        let all = try cards(in: iCloudContainer(store), store, keys: [
            CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey,
            CNContactEmailAddressesKey, CNContactImageDataAvailableKey, CNContactImageDataKey,
        ])
        var result = all.compactMap { contact in
            SourceContact(firstName: contact.givenName, lastName: contact.familyName,
                          company: contact.organizationName,
                          emails: contact.emailAddresses.map { $0.value as String },
                          photo: contact.imageDataAvailable ? contact.imageData : nil,
                          exclusions: exclusions)
        }
        // A fixed order keeps matching stable from run to run and Mac to Mac.
        result.sort {
            ($0.emails[0].lowercased(), $0.displayName, $0.photoHash) < ($1.emails[0].lowercased(), $1.displayName, $1.photoHash)
        }
        let blocked: [String] = all.compactMap { contact in
            let emails = contact.emailAddresses.map { $0.value as String }
            let hits = emails.filter(exclusions.isExcluded)
            guard !hits.isEmpty else { return nil }
            let name = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            let label = !name.isEmpty ? name : !contact.organizationName.isEmpty ? contact.organizationName : "(no name)"
            return "\(label) <\(emails.joined(separator: ", "))> because of \(hits.joined(separator: ", "))"
        }.sorted()
        return (result, all.count - result.count, blocked)
    }

    private static func marker(of contact: CNContact) -> Marker? {
        contact.urlAddresses.lazy.compactMap { Marker(url: $0.value as String) }.first
    }

    /// Lowercased email addresses of the Outlook-account cards that hold a photo on this Mac.
    static func emailsWithPhoto(_ store: CNContactStore, _ container: CNContainer) throws -> Set<String> {
        Set(try cards(in: container, store, keys: [CNContactImageDataAvailableKey, CNContactEmailAddressesKey])
            .filter(\.imageDataAvailable)
            .flatMap { $0.emailAddresses.map { ($0.value as String).lowercased() } })
    }

    /// For each Outlook-account card: its email addresses and the size of the photo data macOS holds for it.
    static func photoDetails(_ store: CNContactStore, _ container: CNContainer) throws -> [String: String] {
        var result: [String: String] = [:]
        for card in try cards(in: container, store, keys: [
            CNContactImageDataAvailableKey, CNContactEmailAddressesKey, CNContactImageDataKey, CNContactThumbnailImageDataKey,
        ]) {
            let text = "available=\(card.imageDataAvailable) image=\(card.imageData?.count ?? 0) bytes thumbnail=\(card.thumbnailImageData?.count ?? 0) bytes"
            for email in card.emailAddresses { result[(email.value as String).lowercased()] = text }
        }
        return result
    }

    /// Reads the contacts currently in the Outlook account.
    static func readOutlook(_ store: CNContactStore, _ container: CNContainer) throws -> [RemoteContact] {
        try cards(in: container, store, keys: [
            CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey,
            CNContactEmailAddressesKey, CNContactUrlAddressesKey,
        ]).map { contact in
            let emails = contact.emailAddresses.map { $0.value as String }
            let name = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            return RemoteContact(id: contact.identifier,
                                 displayName: !name.isEmpty ? name : !contact.organizationName.isEmpty
                                    ? contact.organizationName : emails.first ?? "(no name)",
                                 emails: emails, marker: marker(of: contact))
        }
    }

    /// Puts the synced fields on a new Outlook card (everything except the photo).
    private static func fill(_ card: CNMutableContact, from contact: SourceContact, marker: Marker) {
        if contact.lastName.isEmpty {
            // A card with a first name and no last name goes in the last-name field.
            // macOS can fail to add such a card to an Exchange account (Cocoa error
            // 134092) and still leave a broken copy behind. Outlook shows the name the same way from either field.
            card.givenName = ""
            card.familyName = contact.firstName
        } else {
            card.givenName = contact.firstName
            card.familyName = contact.lastName
        }
        if contact.firstName.isEmpty && contact.lastName.isEmpty && !contact.company.isEmpty {
            // A company card has no first or last name; keep it recognisable in Outlook.
            card.organizationName = contact.company
            card.contactType = .organization
        }
        let labels = [CNLabelHome, CNLabelWork, CNLabelOther]
        card.emailAddresses = contact.emails.enumerated().map {
            CNLabeledValue(label: labels[min($0.offset, 2)], value: $0.element as NSString)
        }
        card.urlAddresses = [CNLabeledValue(label: CNLabelURLAddressHomePage, value: marker.url as NSString)]
    }

    /// Loads one card from its own account (not the merged view) for changing or deleting.
    private static func editableCard(_ id: String, _ store: CNContactStore, keys: [String]) throws -> CNMutableContact {
        let request = CNContactFetchRequest(keysToFetch: keys as [CNKeyDescriptor])
        request.predicate = CNContact.predicateForContacts(withIdentifiers: [id])
        request.unifyResults = false
        var found: CNContact?
        try store.enumerateContacts(with: request) { contact, stop in
            if contact.identifier == id { found = contact; stop.pointee = true }
        }
        guard let found, let card = found.mutableCopy() as? CNMutableContact else {
            throw Failure("The Outlook contact could not be found any more.")
        }
        return card
    }

    /// Gives a newly added card its photo. Two steps are needed on an Exchange
    /// account: the older AddressBook interface creates the thumbnail (which is
    /// what the Contacts app shows), and the Contacts framework stores the picture.
    /// Either one alone leaves the other half empty.
    private static func setPhoto(_ jpeg: Data, on id: String, _ store: CNContactStore) throws {
        guard let book = ABAddressBook.shared(), let person = book.record(forUniqueId: id) as? ABPerson,
              person.setImageData(jpeg), book.save() else {
            throw Failure("The photo thumbnail could not be saved.")
        }
        let card = try editableCard(id, store, keys: [CNContactImageDataKey])
        card.imageData = jpeg
        let request = CNSaveRequest()
        request.update(card)
        try store.execute(request)
    }

    /// Adds a contact to the Outlook account. Returns false when the contact was
    /// added but its photo could not be saved; the next sync tries the photo again.
    @discardableResult
    static func create(_ contact: SourceContact, in container: CNContainer, _ store: CNContactStore) throws -> Bool {
        let card = CNMutableContact()
        var marker = Marker(dataHash: contact.dataHash, photoHash: contact.photoHash, nonce: Marker.newNonce())
        fill(card, from: contact, marker: marker)
        let request = CNSaveRequest()
        request.add(card, toContainerWithIdentifier: container.identifier)
        try store.execute(request)
        guard let jpeg = contact.photo.flatMap({ jpegForOutlook($0) }) else { return true }
        do {
            try setPhoto(jpeg, on: card.identifier, store)
            return true
        } catch {
            // Keep the contact, but do not let it claim a photo it does not have.
            do {
                marker.photoHash = ""
                let saved = try editableCard(card.identifier, store, keys: [CNContactUrlAddressesKey])
                saved.urlAddresses = [CNLabeledValue(label: CNLabelURLAddressHomePage, value: marker.url as NSString)]
                let fix = CNSaveRequest()
                fix.update(saved)
                try store.execute(fix)
                return false
            } catch {
                let undo = CNSaveRequest()
                undo.delete(card)
                try? store.execute(undo)
                throw Failure("The contact could not be saved with or without its photo.")
            }
        }
    }

    /// Replaces an Outlook contact with a fresh copy from iCloud.
    ///
    /// Changing a card in place is not reliable: once a card has been through the
    /// Outlook account's sync, macOS rejects changes to its email or web addresses
    /// (Cocoa error 134092).
    ///
    /// The old card is deleted before the new one is added. The other way round,
    /// the account's sync treats the new card as the old one and then removes both.
    /// If adding fails after the delete, the next sync adds the contact again.
    @discardableResult
    static func replace(_ change: SyncPlan.Update, in container: CNContainer, _ store: CNContactStore) throws -> Bool {
        try delete(change.remote, in: container, store)
        do {
            return try create(change.contact, in: container, store)
        } catch {
            // The old copy is already gone, so try once more before giving up.
            usleep(500_000)
            do {
                return try create(change.contact, in: container, store)
            } catch {
                throw Failure("the old Outlook contact was removed but the new one could not be added "
                    + "(\(describe(error))). The next sync will add it")
            }
        }
    }

    /// Deletes one card, after checking it really is in the Outlook account.
    static func delete(_ remote: RemoteContact, in container: CNContainer, _ store: CNContactStore) throws {
        guard let card = try cards(in: container, store, keys: [CNContactGivenNameKey])
            .first(where: { $0.identifier == remote.id })?.mutableCopy() as? CNMutableContact else {
            throw Failure("The Outlook contact could not be found any more.")
        }
        let request = CNSaveRequest()
        request.delete(card)
        try store.execute(request)
    }
}

/// Converts any contact image (HEIC, PNG, large JPEG) to a small JPEG for Outlook.
func jpegForOutlook(_ data: Data, maxSide: Int = 512) -> Data? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxSide,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
    return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
}
