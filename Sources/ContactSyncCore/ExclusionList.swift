import Foundation

/// The do-not-sync list: exact email addresses and whole domains.
///
/// Entries are separated by commas and/or new lines. Anything after `#` on a
/// line is a comment. Matching ignores upper/lower case. A domain entry also
/// covers its subdomains.
public struct ExclusionList: Equatable {
    public let emails: Set<String>
    public let domains: Set<String>
    /// Entries that are neither an email address nor a domain, and so do nothing.
    public let ignored: [String]

    public init(text: String) {
        var emails = Set<String>()
        var domains = Set<String>()
        var ignored: [String] = []
        // Some editors start a file with an invisible byte-order mark.
        let text = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        for line in text.components(separatedBy: .newlines) {
            let withoutComment = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
                .first.map(String.init) ?? ""
            for raw in withoutComment.split(separator: ",") {
                let trimmed = raw.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty { continue }
                guard let entry = Self.clean(trimmed) else {
                    ignored.append(trimmed)
                    continue
                }
                if entry.contains("@") { emails.insert(entry) } else { domains.insert(entry) }
            }
        }
        self.emails = emails
        self.domains = domains
        self.ignored = ignored
    }

    /// Turns what a person typed into a list entry: a lowercase email address or
    /// domain. Returns nil when it is neither. "@domain.com", "*@domain.com" and
    /// "*.domain.com" all mean the domain.
    public static func clean(_ raw: String) -> String? {
        var entry = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["*@", "*.", "@"] where entry.hasPrefix(prefix) {
            entry.removeFirst(prefix.count)
            break
        }
        let parts = entry.components(separatedBy: "@")
        guard parts.count <= 2, let domain = parts.last, !parts[0].isEmpty else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-")
        let labels = domain.components(separatedBy: ".")
        guard labels.count >= 2, !labels.contains(""),
              domain.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        if parts.count == 2, parts[0].contains(where: { $0.isWhitespace || $0 == "<" || $0 == ">" }) { return nil }
        return entry
    }

    /// All entries, domains first, each group in alphabetical order.
    public var entries: [String] { domains.sorted() + emails.sorted() }

    public var count: Int { emails.count + domains.count }

    public func isExcluded(_ email: String) -> Bool {
        // "Name <a@b.com>" and "a@b.com." must match the same entries as "a@b.com".
        let address = (EmailAddress.normalize(email) ?? email.trimmingCharacters(in: .whitespaces)).lowercased()
        if emails.contains(address) { return true }
        guard let at = address.lastIndex(of: "@") else { return false }
        let domain = String(address[address.index(after: at)...])
        for excluded in domains where domain == excluded || domain.hasSuffix("." + excluded) {
            return true
        }
        return false
    }
}

/// Cleans up what is stored in a contact's email field.
public enum EmailAddress {
    /// Returns the bare address, or nil when the text is not an email address.
    /// "Name <a@b.com>" becomes "a@b.com"; a trailing dot is dropped. Things that
    /// only look like an address ("@handle", "john@", "a b@c.com") are rejected,
    /// so they are never sent to Outlook.
    public static func normalize(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let open = text.lastIndex(of: "<"), let close = text.lastIndex(of: ">"), open < close {
            text = String(text[text.index(after: open)..<close]).trimmingCharacters(in: .whitespaces)
        }
        if text.lowercased().hasPrefix("mailto:") { text.removeFirst(7) }
        while text.hasSuffix(".") { text.removeLast() }
        let parts = text.components(separatedBy: "@")
        guard parts.count == 2, !parts[0].isEmpty else { return nil }
        let forbidden = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "<>,;:\"()[]"))
        guard text.unicodeScalars.allSatisfy({ !forbidden.contains($0) }) else { return nil }
        let labels = parts[1].components(separatedBy: ".")
        guard labels.count >= 2, !labels.contains("") else { return nil }
        return text
    }
}
