import Foundation
import CryptoKit

func shortHash(_ data: Data) -> String {
    SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
}

/// A contact read from iCloud that is allowed to sync.
public struct SourceContact: Equatable {
    /// Outlook contacts hold at most three email addresses.
    public static let maxEmails = 3

    public let firstName: String
    public let lastName: String
    public let company: String
    public let emails: [String]
    /// Every email address on the iCloud contact, lowercased (not capped at three).
    public let allEmails: Set<String>
    public let photo: Data?

    /// Returns nil when the contact must not be synced: it has no email address,
    /// or any of its email addresses is on the do-not-sync list.
    public init?(firstName: String, lastName: String, company: String = "",
                 emails: [String], photo: Data? = nil, exclusions: ExclusionList) {
        var seen = Set<String>()
        var kept: [String] = []
        for raw in emails {
            guard let email = EmailAddress.normalize(raw) else { continue }
            if exclusions.isExcluded(email) { return nil }
            if seen.insert(email.lowercased()).inserted { kept.append(email) }
        }
        guard !kept.isEmpty else { return nil }
        self.firstName = firstName.trimmingCharacters(in: .whitespaces)
        self.lastName = lastName.trimmingCharacters(in: .whitespaces)
        self.company = company.trimmingCharacters(in: .whitespaces)
        self.emails = Array(kept.prefix(Self.maxEmails))
        self.allEmails = seen
        self.photo = (photo?.isEmpty ?? true) ? nil : photo
    }

    public var displayName: String {
        let full = [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ")
        if !full.isEmpty { return full }
        if !company.isEmpty { return company }
        return emails[0]
    }

    public var dataHash: String {
        let parts = [firstName, lastName, displayName] + emails.map { $0.lowercased() }
        return shortHash(Data(parts.joined(separator: "\u{1F}").utf8))
    }

    /// Empty when the contact has no photo.
    /// The "-2" suffix marks photos written with a thumbnail; contacts synced before
    /// that fix carry an older form of the hash and get their photo written again once.
    public var photoHash: String { photo.map { shortHash($0) + "-2" } ?? "" }
}

/// What the tool stores on each Outlook contact it manages, as a web address
/// on the contact. This replaces a database: it says "this contact is ours" and
/// what was last written to it.
///
///     contactsync://managed/v1/<data hash>/<photo hash or ->/<nonce>
///
/// The nonce is a random value given to each card when it is written. When two
/// Macs add the same contact at the same moment, every Mac keeps the copy with
/// the smallest nonce, so they all remove the same duplicate.
public struct Marker: Equatable {
    public static let prefix = "contactsync://managed/"

    public var dataHash: String
    public var photoHash: String
    public var nonce: String

    public init(dataHash: String, photoHash: String, nonce: String = "") {
        self.dataHash = dataHash
        self.photoHash = photoHash
        self.nonce = nonce
    }

    public init?(url: String) {
        guard url.hasPrefix(Self.prefix) else { return nil }
        let parts = url.dropFirst(Self.prefix.count).components(separatedBy: "/")
        // Contacts written by the first version have no nonce.
        guard parts.count == 3 || parts.count == 4, parts[0] == "v1", !parts[1].isEmpty else { return nil }
        dataHash = parts[1]
        photoHash = parts[2] == "-" ? "" : parts[2]
        nonce = parts.count == 4 ? parts[3] : ""
    }

    public var url: String {
        let base = "\(Self.prefix)v1/\(dataHash)/\(photoHash.isEmpty ? "-" : photoHash)"
        return nonce.isEmpty ? base : base + "/" + nonce
    }

    public static func newNonce() -> String {
        String(format: "%08x", UInt32.random(in: 0...UInt32.max))
    }
}

/// A contact that already exists in outlook.com.
public struct RemoteContact: Equatable {
    public let id: String
    public let displayName: String
    public let emails: [String]
    /// nil for contacts this tool did not create or take over.
    public let marker: Marker?

    public init(id: String, displayName: String = "", emails: [String], marker: Marker?) {
        self.id = id
        self.displayName = displayName
        self.emails = emails.map { $0.lowercased() }
        self.marker = marker
    }
}

public enum SyncPlanError: Error, Equatable, CustomStringConvertible {
    case noSourceContacts
    case tooManyDeletes(deletes: Int, managed: Int)

    public var description: String {
        switch self {
        case .noSourceContacts:
            return "iCloud returned no contacts to sync, so nothing was changed. "
                + "Check that iCloud Contacts is turned on and has finished syncing."
        case .tooManyDeletes(let deletes, let managed):
            return "This run would remove \(deletes) of the \(managed) synced contacts from Outlook, "
                + "so it stopped to be safe. If that is expected (for example you added a big domain to "
                + "the do-not-sync list), open iCloudToOutlookContactSync and click Save and Sync Now, which shows what "
                + "will be removed and asks first."
        }
    }
}

public struct SyncPlan {
    public struct Update: Equatable {
        public let remote: RemoteContact
        public let contact: SourceContact
        public let dataChanged: Bool
        /// True when the photo must be uploaded, or removed if the contact no longer has one.
        public let photoChanged: Bool
    }

    public var creates: [SourceContact] = []
    public var updates: [Update] = []
    public var deletes: [RemoteContact] = []
    public var unchanged = 0

    /// Updates that replace an Outlook contact the tool did not create.
    public var takeovers: [Update] { updates.filter { $0.remote.marker == nil } }

    public var isEmpty: Bool { creates.isEmpty && updates.isEmpty && deletes.isEmpty }

    /// Works out what has to change in Outlook so it mirrors `source`.
    /// Contacts are matched by email address, ignoring case.
    public static func make(source: [SourceContact], remote: [RemoteContact],
                            allowLargeDelete: Bool = false) throws -> SyncPlan {
        guard !source.isEmpty else { throw SyncPlanError.noSourceContacts }

        var byEmail: [String: [Int]] = [:]
        for (index, contact) in remote.enumerated() {
            for email in Set(contact.emails) { byEmail[email, default: []].append(index) }
        }
        func candidates(_ contact: SourceContact) -> [Int] {
            var seen = Set<Int>()
            return contact.emails.flatMap { byEmail[$0.lowercased()] ?? [] }.filter { seen.insert($0).inserted }
        }

        var claimed = Set<Int>()
        var match = [Int?](repeating: nil, count: source.count)
        // Of several managed copies, every Mac must keep the same one.
        func preferred(_ a: Int, _ b: Int) -> Bool {
            let (x, y) = (remote[a].marker?.nonce ?? "", remote[b].marker?.nonce ?? "")
            return x != y ? x < y : a < b
        }

        // Pass 1: managed contacts that already hold exactly this data: first those
        // whose photo matches too (two iCloud contacts can share a name and address,
        // and the photo tells their copies apart), then on the data alone.
        for exactPhoto in [true, false] {
            for (i, contact) in source.enumerated() where match[i] == nil {
                if let hit = candidates(contact).filter({
                    !claimed.contains($0) && remote[$0].marker?.dataHash == contact.dataHash
                        && (!exactPhoto || remote[$0].marker?.photoHash == contact.photoHash)
                }).min(by: preferred) {
                    match[i] = hit
                    claimed.insert(hit)
                }
            }
        }
        // Pass 2: any other managed contact, then one the tool can take over.
        // An Outlook contact the tool did not create is only taken over when every
        // one of its email addresses belongs to the iCloud contact. Sharing a
        // single address (a family address, say) is not enough: that may be a
        // different person.
        for (i, contact) in source.enumerated() where match[i] == nil {
            let open = candidates(contact).filter { !claimed.contains($0) }
            let takeover = open.first {
                remote[$0].marker == nil && Set(remote[$0].emails).isSubset(of: contact.allEmails)
            }
            if let hit = open.filter({ remote[$0].marker != nil }).min(by: preferred) ?? takeover {
                match[i] = hit
                claimed.insert(hit)
            }
        }

        var plan = SyncPlan()
        for (i, contact) in source.enumerated() {
            guard let index = match[i] else {
                plan.creates.append(contact)
                continue
            }
            let existing = remote[index]
            let dataChanged = existing.marker?.dataHash != contact.dataHash
            let photoChanged: Bool
            if let marker = existing.marker {
                photoChanged = marker.photoHash != contact.photoHash
            } else {
                // A taken-over contact is replaced whole, photo included.
                photoChanged = true
            }
            if dataChanged || photoChanged {
                plan.updates.append(Update(remote: existing, contact: contact,
                                           dataChanged: dataChanged, photoChanged: photoChanged))
            } else {
                plan.unchanged += 1
            }
        }

        // Only contacts carrying our marker are ever deleted.
        let managed = remote.indices.filter { remote[$0].marker != nil }
        let leftover = managed.filter { !claimed.contains($0) }
        plan.deletes = leftover.map { remote[$0] }
        // An extra copy of a contact that is being kept is not a loss, so it does
        // not count towards the safety stop.
        let keptHashes = Set(claimed.compactMap { remote[$0].marker?.dataHash })
        let losses = leftover.filter { !keptHashes.contains(remote[$0].marker?.dataHash ?? "") }.count
        if !allowLargeDelete, losses > 10, losses * 4 > managed.count {
            throw SyncPlanError.tooManyDeletes(deletes: losses, managed: managed.count)
        }
        return plan
    }
}
