import XCTest
@testable import ContactSyncCore

final class ExclusionListTests: XCTestCase {
    let list = ExclusionList(text: """
        john@smith.com,
        Example-Family.com,
        another-domain.com, another-email@domain.com
        # a comment line
        @leading-at.com   # trailing comment
        """)

    func testParsesEmailsAndDomains() {
        XCTAssertEqual(list.emails, ["john@smith.com", "another-email@domain.com"])
        XCTAssertEqual(list.domains, ["example-family.com", "another-domain.com", "leading-at.com"])
    }

    func testMatchingIgnoresCase() {
        XCTAssertTrue(list.isExcluded("JOHN@Smith.COM"))
        XCTAssertTrue(list.isExcluded("Someone@EXAMPLE-FAMILY.com"))
        XCTAssertTrue(list.isExcluded("  another-email@domain.com "))
    }

    func testDomainCoversSubdomainsButNotLookalikes() {
        XCTAssertTrue(list.isExcluded("a@mail.example-family.com"))
        XCTAssertFalse(list.isExcluded("a@notexample-family.com"))
        XCTAssertFalse(list.isExcluded("a@example-family.com.example.org"))
    }

    func testExactEmailDoesNotExcludeItsDomain() {
        XCTAssertFalse(list.isExcluded("jane@smith.com"))
        XCTAssertFalse(list.isExcluded("someone@domain.com"))
    }

    func testEntriesThatAreNeitherEmailNorDomainAreReported() {
        let odd = ExclusionList(text: "*@Wild.com, *.sub.org, two words.com, Name <a@b.com>, nodot, ok@fine.com")
        XCTAssertEqual(odd.domains, ["wild.com", "sub.org"])
        XCTAssertEqual(odd.emails, ["ok@fine.com"])
        XCTAssertEqual(odd.ignored, ["two words.com", "Name <a@b.com>", "nodot"])
    }

    func testCleanEntry() {
        XCTAssertEqual(ExclusionList.clean("  @Example.COM "), "example.com")
        XCTAssertEqual(ExclusionList.clean("Jo@Example.com"), "jo@example.com")
        XCTAssertNil(ExclusionList.clean("https://example.com"))
        XCTAssertNil(ExclusionList.clean("a@b@c.com"))
        XCTAssertNil(ExclusionList.clean(""))
    }

    func testByteOrderMarkDoesNotHideTheFirstEntry() {
        XCTAssertTrue(ExclusionList(text: "\u{FEFF}first.com\nsecond.com").isExcluded("a@first.com"))
    }

    func testEmptyList() {
        let empty = ExclusionList(text: "\n , \n# nothing\n")
        XCTAssertEqual(empty.count, 0)
        XCTAssertFalse(empty.isExcluded("a@b.com"))
    }
}

final class SourceContactTests: XCTestCase {
    let exclusions = ExclusionList(text: "example-family.com")

    func testContactWithAnyExcludedEmailIsSkippedEntirely() {
        XCTAssertNil(SourceContact(firstName: "A", lastName: "B",
                                   emails: ["a@work.com", "A@Example-Family.com"], exclusions: exclusions))
        XCTAssertNil(SourceContact(firstName: "A", lastName: "B", emails: ["a@example-family.com"], exclusions: exclusions))
    }

    func testOnlyEmailAddressesAreCheckedAgainstTheList() {
        // The domain appearing in the name or company does not block the contact.
        let c = SourceContact(firstName: "Example-Family.com", lastName: "example-family.com", company: "Example-Family.com",
                              emails: ["a@work.com", "A@WORK.com"], exclusions: exclusions)
        XCTAssertEqual(c?.emails, ["a@work.com"])
    }

    func testContactWithoutAnEmailAddressIsSkipped() {
        XCTAssertNil(SourceContact(firstName: "A", lastName: "B", emails: [], exclusions: exclusions))
        XCTAssertNil(SourceContact(firstName: "A", lastName: "B", emails: ["  ", "not-an-email"], exclusions: exclusions))
    }

    func testThingsThatOnlyLookLikeAnEmailAddressAreNotSynced() {
        XCTAssertNil(SourceContact(firstName: "A", lastName: "B",
                                   emails: ["@handle", "john@", "a b@c.com", "x@nodot"], exclusions: exclusions))
        let c = SourceContact(firstName: "A", lastName: "B",
                              emails: ["Ann <ann@work.com>", "mailto:ann@home.org."], exclusions: exclusions)
        XCTAssertEqual(c?.emails, ["ann@work.com", "ann@home.org"])
    }

    func testDecoratedAddressesAreStillBlocked() {
        XCTAssertNil(SourceContact(firstName: "A", lastName: "B",
                                   emails: ["Ann <ann@Example-Family.com>"], exclusions: exclusions))
        XCTAssertTrue(exclusions.isExcluded("ann@example-family.com."))
    }

    func testKeepsAtMostThreeEmails() {
        let c = SourceContact(firstName: "A", lastName: "B",
                              emails: ["1@x.com", "2@x.com", "3@x.com", "4@x.com"], exclusions: exclusions)
        XCTAssertEqual(c?.emails.count, 3)
    }

    func testDisplayNameFallsBackToCompanyThenEmail() {
        XCTAssertEqual(SourceContact(firstName: "", lastName: "", company: "Acme",
                                     emails: ["x@acme.com"], exclusions: exclusions)?.displayName, "Acme")
        XCTAssertEqual(SourceContact(firstName: "", lastName: "",
                                     emails: ["x@acme.com"], exclusions: exclusions)?.displayName, "x@acme.com")
    }

    func testMarkerRoundTrip() {
        let plain = Marker(dataHash: "abc", photoHash: "")
        XCTAssertEqual(plain.url, "contactsync://managed/v1/abc/-")
        XCTAssertEqual(Marker(url: plain.url), plain)
        let full = Marker(dataHash: "abc", photoHash: "ff-2", nonce: "0a1b2c3d")
        XCTAssertEqual(full.url, "contactsync://managed/v1/abc/ff-2/0a1b2c3d")
        XCTAssertEqual(Marker(url: full.url), full)
        XCTAssertNil(Marker(url: "https://example.com/v1/abc/-"))
        XCTAssertNil(Marker(url: "contactsync://managed/v2/abc/-"))
    }
}

final class SyncPlanTests: XCTestCase {
    let none = ExclusionList(text: "")

    func contact(_ first: String, _ emails: [String], photo: Data? = nil) -> SourceContact {
        SourceContact(firstName: first, lastName: "Test", emails: emails, photo: photo, exclusions: none)!
    }

    func managed(_ id: String, for c: SourceContact, photoHash: String? = nil, nonce: String = "") -> RemoteContact {
        RemoteContact(id: id, emails: c.emails,
                      marker: Marker(dataHash: c.dataHash, photoHash: photoHash ?? c.photoHash, nonce: nonce))
    }

    func testCreatesWhenOutlookIsEmpty() throws {
        let plan = try SyncPlan.make(source: [contact("A", ["a@x.com"])], remote: [])
        XCTAssertEqual(plan.creates.count, 1)
        XCTAssertTrue(plan.updates.isEmpty && plan.deletes.isEmpty)
    }

    func testUnchangedContactIsSkipped() throws {
        let a = contact("A", ["a@x.com"], photo: Data([1, 2, 3]))
        let plan = try SyncPlan.make(source: [a], remote: [managed("1", for: a)])
        XCTAssertTrue(plan.isEmpty)
        XCTAssertEqual(plan.unchanged, 1)
    }

    func testRenamedContactIsUpdatedNotRecreated() throws {
        let old = contact("Old", ["A@x.com"])
        let new = contact("New", ["a@X.com"])
        let plan = try SyncPlan.make(source: [new], remote: [managed("1", for: old)])
        XCTAssertEqual(plan.updates.map(\.remote.id), ["1"])
        XCTAssertTrue(plan.updates[0].dataChanged)
        XCTAssertFalse(plan.updates[0].photoChanged)
        XCTAssertTrue(plan.creates.isEmpty && plan.deletes.isEmpty)
    }

    func testPhotoOnlyChange() throws {
        let a = contact("A", ["a@x.com"], photo: Data([9]))
        let plan = try SyncPlan.make(source: [a], remote: [managed("1", for: a, photoHash: "")])
        XCTAssertEqual(plan.updates.count, 1)
        XCTAssertFalse(plan.updates[0].dataChanged)
        XCTAssertTrue(plan.updates[0].photoChanged)
    }

    func testTakesOverExistingOutlookContactWithSameEmail() throws {
        let a = contact("A", ["a@x.com"])
        let existing = RemoteContact(id: "manual", emails: ["A@X.COM"], marker: nil)
        let plan = try SyncPlan.make(source: [a], remote: [existing])
        XCTAssertEqual(plan.updates.map(\.remote.id), ["manual"])
        XCTAssertEqual(plan.takeovers.count, 1)
        XCTAssertTrue(plan.creates.isEmpty)
    }

    func testDoesNotTakeOverAContactThatOnlySharesOneAddress() throws {
        // "Alice" in Outlook shares the family address with "Bob" in iCloud but is someone else.
        let bob = contact("Bob", ["bob@x.com", "family@x.com"])
        let alice = RemoteContact(id: "alice", emails: ["alice@x.com", "family@x.com"], marker: nil)
        let plan = try SyncPlan.make(source: [bob], remote: [alice])
        XCTAssertEqual(plan.creates.count, 1)
        XCTAssertTrue(plan.updates.isEmpty && plan.deletes.isEmpty)
    }

    func testTakeOverLooksAtEveryICloudAddressNotJustTheFirstThree() throws {
        let many = contact("M", ["1@x.com", "2@x.com", "3@x.com", "4@x.com"])
        let existing = RemoteContact(id: "manual", emails: ["1@x.com", "4@x.com"], marker: nil)
        XCTAssertEqual(try SyncPlan.make(source: [many], remote: [existing]).takeovers.count, 1)
    }

    func testTwinsThatDifferOnlyByPhotoStayStable() throws {
        let plain = contact("Twin", ["twin@x.com"])
        let pictured = contact("Twin", ["twin@x.com"], photo: Data([7]))
        // The copy without a photo has the smaller nonce, in either order.
        let remote = [managed("p", for: pictured, nonce: "9"), managed("n", for: plain, nonce: "1")]
        for source in [[plain, pictured], [pictured, plain]] {
            let plan = try SyncPlan.make(source: source, remote: remote)
            XCTAssertTrue(plan.isEmpty)
            XCTAssertEqual(plan.unchanged, 2)
        }
    }

    func testOldCopyWithoutNonceIsKeptOverANewDuplicate() throws {
        let a = contact("A", ["a@x.com"])
        let plan = try SyncPlan.make(source: [a], remote: [managed("new", for: a, nonce: "00000001"), managed("old", for: a)])
        XCTAssertEqual(plan.deletes.map(\.id), ["new"])
    }

    func testEveryMacKeepsTheSameDuplicate() throws {
        let a = contact("A", ["a@x.com"])
        let low = managed("low", for: a, nonce: "11111111")
        let high = managed("high", for: a, nonce: "99999999")
        for remote in [[low, high], [high, low]] {
            let plan = try SyncPlan.make(source: [a], remote: remote)
            XCTAssertEqual(plan.unchanged, 1)
            XCTAssertEqual(plan.deletes.map(\.id), ["high"])
        }
    }

    func testDuplicatesDoNotTripTheSafetyStop() throws {
        // A second Mac added every contact again before it had downloaded the first copies.
        let people = (0..<40).map { contact("P\($0)", ["p\($0)@x.com"]) }
        let remote = people.enumerated().flatMap { i, c in
            [managed("a\(i)", for: c, nonce: "1"), managed("b\(i)", for: c, nonce: "2")]
        }
        let plan = try SyncPlan.make(source: people, remote: remote)
        XCTAssertEqual(plan.deletes.count, 40)
        XCTAssertEqual(plan.unchanged, 40)
    }

    func testDeletesManagedButNeverUnmanagedContacts() throws {
        let a = contact("A", ["a@x.com"])
        let gone = contact("Gone", ["gone@x.com"])
        let manual = RemoteContact(id: "manual", emails: ["someone@else.com"], marker: nil)
        let plan = try SyncPlan.make(source: [a], remote: [managed("1", for: a), managed("2", for: gone), manual])
        XCTAssertEqual(plan.deletes.map(\.id), ["2"])
    }

    func testDuplicateManagedCopiesAreRemoved() throws {
        let a = contact("A", ["a@x.com"])
        let plan = try SyncPlan.make(source: [a], remote: [managed("1", for: a), managed("2", for: a)])
        XCTAssertEqual(plan.unchanged, 1)
        XCTAssertEqual(plan.deletes.map(\.id), ["2"])
    }

    func testTwoPeopleSharingAnEmailStayStable() throws {
        let a = contact("A", ["family@x.com"])
        let b = contact("B", ["family@x.com"])
        // Remote order is reversed on purpose.
        let plan = try SyncPlan.make(source: [a, b], remote: [managed("b", for: b), managed("a", for: a)])
        XCTAssertTrue(plan.isEmpty)
        XCTAssertEqual(plan.unchanged, 2)
    }

    func testStopsWhenICloudReturnsNothing() {
        XCTAssertThrowsError(try SyncPlan.make(source: [], remote: [])) {
            XCTAssertEqual($0 as? SyncPlanError, .noSourceContacts)
        }
    }

    func testStopsOnLargeDeleteUnlessAllowed() throws {
        let keep = contact("Keep", ["keep@x.com"])
        var remote = [managed("keep", for: keep)]
        for i in 0..<20 { remote.append(managed("r\(i)", for: contact("R\(i)", ["r\(i)@x.com"]))) }
        XCTAssertThrowsError(try SyncPlan.make(source: [keep], remote: remote)) {
            XCTAssertEqual($0 as? SyncPlanError, .tooManyDeletes(deletes: 20, managed: 21))
        }
        let forced = try SyncPlan.make(source: [keep], remote: remote, allowLargeDelete: true)
        XCTAssertEqual(forced.deletes.count, 20)
    }

    func testSmallDeletesAreAllowed() throws {
        let keep = contact("Keep", ["keep@x.com"])
        var remote = [managed("keep", for: keep)]
        for i in 0..<5 { remote.append(managed("r\(i)", for: contact("R\(i)", ["r\(i)@x.com"]))) }
        XCTAssertEqual(try SyncPlan.make(source: [keep], remote: remote).deletes.count, 5)
    }
}
