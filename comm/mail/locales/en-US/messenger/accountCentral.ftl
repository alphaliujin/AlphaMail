# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

account-central-title = Welcome to { -brand-full-name }
account-settings = Account Settings

#   $accounts (Number) - the number of configured accounts
setup-title = { $accounts ->
    [0]      Choose What to Set Up
    *[other] Set Up Another Account
}
about-title = About { -brand-full-name }

release-notes =
    .title = About { -brand-full-name }

email-label = Email
    .aria-label = Connect to your existing email account
email-description = { -brand-short-name } lets you connect to your existing email account, to read your emails conveniently and efficiently from within the application.


filelink-label = Filelink
    .aria-label = Set up Filelink
filelink-description = { -brand-short-name } lets you set up a convenient filelink cloud account to easily send large attachments.

address-book-add-label = Address Book
    .aria-label = Add address book
addressbook-description = { -brand-short-name } lets you organize all your contacts in an address book. You can also connect to a remote address book to keep all your contacts in sync.

feeds-label = Feeds
    .aria-label = Connect to feeds
feeds-description = { -brand-short-name } lets you connect to RSS/Atom feeds to get news and updates from all around.

newsgroups-label = Newsgroups
    .aria-label = Connect to a newsgroup
newsgroups-description = { -brand-short-name } lets you connect to all the newsgroups you want.

import-title = Import from Another Program
import-paragraph2 = { -brand-short-name } lets you import mail messages, address book entries, feed subscriptions, settings, and/or filters from other mail programs and common address book formats.

import-label = Import
    .aria-label = Import data from other programs

about-paragraph = NSFOCUS has always cared deeply about the security of its email system, which makes email configuration fairly complex and many mail clients cumbersome to use. I therefore made a few changes to the open-source Thunderbird project. I originally wanted to keep the name Thunderbird, but MPL-2.0 only grants rights to the code; the "Thunderbird" name and official branding are Mozilla trademarks, so I cannot use them. Calling it NsfocusMail would require permission from NSFOCUS, so I decided not to bother and named it AlphaMail instead.

about-paragraph-consider-donation = This software is based on Thunderbird's source code with only minor modifications. If you can, please consider donating. The best way to ensure Thunderbird remains available is to <a data-l10n-name="donation-link">donate to them</a>.

read = Read messages
compose = Write a new message
search = Search messages
filter = Manage message filters
nntp-subscription = Manage newsgroup subscriptions
rss-subscription = Manage feed subscriptions
