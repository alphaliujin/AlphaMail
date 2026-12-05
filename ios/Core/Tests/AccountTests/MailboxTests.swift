@testable import Account
import Testing
import Foundation

struct MailboxPathTests {
    @Test func suggestedRole() throws {
        #expect(try IMAP.Mailbox.Path(name: "INBOX").suggestedRole == .inbox)
        #expect(try IMAP.Mailbox.Path(name: "[Gmail]/Inbox", pathSeparator: "/").suggestedRole == .inbox)
        #expect(try IMAP.Mailbox.Path(name: "Sent Mail").suggestedRole == .sent)
        #expect(try IMAP.Mailbox.Path(name: "Deleted Items").suggestedRole == .trash)
        #expect(try IMAP.Mailbox.Path(name: "junk mail").suggestedRole == .junk)
        #expect(try IMAP.Mailbox.Path(name: "Spam").suggestedRole == .junk)
        #expect(try IMAP.Mailbox.Path(name: "Trash").suggestedRole == .trash)
        #expect(try IMAP.Mailbox.Path(name: "drafts").suggestedRole == .drafts)
        #expect(try IMAP.Mailbox.Path(name: "Draft").suggestedRole == .drafts)
    }
}

struct MailboxTests {
    //Expect: Keep the separator the server reported for the mailbox.
    //Case: When the mailbox is made from an IMAP `LIST` entry.
    @Test func init_keepsPathSeparator_whenMailboxIsFromIMAPList() throws {
        // Arrange
        let input: IMAP.Mailbox = IMAP.Mailbox(path: try IMAP.Mailbox.Path(name: "Work.Q1", pathSeparator: "."), extensions: [:])
        let expected: Character? = "."

        // Act
        let actual = Mailbox((input, nil)).pathSeparator

        // Assert
        #expect(actual == expected)
    }

    //Expect: Have no separator.
    //Case: When the mailbox is made from a JMAP mailbox, which has a parent and not a path.
    @Test func init_hasNoPathSeparator_whenMailboxIsFromJMAP() {
        // Arrange
        let input: JMAP.Mailbox = JMAP.Mailbox(name: "Work")
        let expected: Character? = nil

        // Act
        let actual = Mailbox(input).pathSeparator

        // Assert
        #expect(actual == expected)
    }

    //Expect: Use the special-use attribute as the role.
    //Case: When the server reports `\Sent` for a mailbox with a localized name.
    @Test func init_usesSentAttributeForRole() throws {
        // Arrange
        let input: IMAP.Mailbox = IMAP.Mailbox(
            attributes: ["\\Sent"],
            path: try IMAP.Mailbox.Path(name: "Gesendet", pathSeparator: "/"),
            extensions: [:]
        )
        let expected: Mailbox.Role? = .sent

        // Act
        let actual = Mailbox((input, nil)).role

        // Assert
        #expect(actual == expected)
    }

    //Expect: Use the special-use attribute even when the name is in another language.
    //Case: When the server reports `\Trash` for a localized mailbox name.
    @Test func init_usesTrashAttribute_whenNameIsLocalized() throws {
        // Arrange
        let input: IMAP.Mailbox = IMAP.Mailbox(
            attributes: ["\\Trash"],
            path: try IMAP.Mailbox.Path(name: "垃圾桶", pathSeparator: "/"),
            extensions: [:]
        )
        let expected: Mailbox.Role? = .trash

        // Act
        let actual = Mailbox((input, nil)).role

        // Assert
        #expect(actual == expected)
    }

    //Expect: Fall back to the English name when the server reports no special-use attribute.
    //Case: When an older server lists `Sent Mail` without `SPECIAL-USE`.
    @Test func init_fallsBackToName_whenNoSpecialUseAttribute() throws {
        // Arrange
        let input: IMAP.Mailbox = IMAP.Mailbox(
            path: try IMAP.Mailbox.Path(name: "Sent Mail", pathSeparator: "/"),
            extensions: [:]
        )
        let expected: Mailbox.Role? = .sent

        // Act
        let actual = Mailbox((input, nil)).role

        // Assert
        #expect(actual == expected)
    }

    //Expect: The mailbox is selectable.
    //Case: When the server lists it without a `\Noselect` attribute.
    @Test func init_isSelectable_byDefault() throws {
        let input: IMAP.Mailbox = IMAP.Mailbox(
            attributes: ["\\HasChildren"],
            path: try IMAP.Mailbox.Path(name: "INBOX"),
            extensions: [:]
        )

        #expect(Mailbox((input, nil)).isSelectable)
    }

    //Expect: The mailbox is not selectable.
    //Case: When the server lists it with `\Noselect`, like Gmail's `[Gmail]` hierarchy node.
    @Test func init_isNotSelectable_whenNoselectAttribute() throws {
        let input: IMAP.Mailbox = IMAP.Mailbox(
            attributes: ["\\Noselect"],
            path: try IMAP.Mailbox.Path(name: "[Gmail]", pathSeparator: "/"),
            extensions: [:]
        )

        #expect(!Mailbox((input, nil)).isSelectable)
    }

    //Expect: Default sync selection excludes the hierarchy node, keeps every role except trash and junk.
    //Case: When a Gmail account lists `[Gmail]`, Trash, Junk, All Mail and ordinary folders.
    @Test func defaultSelection_excludesNoselectTrashAndJunk() {
        let mailboxes: [Mailbox] = [
            Mailbox("INBOX", role: .inbox),
            Mailbox("[Gmail]", pathSeparator: "/", isSelectable: false),
            Mailbox("All Mail", role: nil),
            Mailbox("Trash", role: .trash),
            Mailbox("Junk", role: .junk),
            Mailbox("Archive", role: .archive)
        ]

        #expect(SyncMailboxes.defaultSelection(mailboxes).map(\.name) == ["INBOX", "All Mail", "Archive"])
    }
}
