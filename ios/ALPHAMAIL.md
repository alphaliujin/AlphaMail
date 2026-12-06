# AlphaMail for iOS (fork)

- Upstream: [thunderbird/thunderbird-ios](https://github.com/thunderbird/thunderbird-ios), baseline `0362cae` (2026-12-02)
- Branch: `alphamail`
- License: MPL-2.0. Upstream file headers are retained; Thunderbird names and trademarks are not used.

## Rebrand changes (M1)

- Bundle ID: `org.alphamail.ios`; tests: `org.alphamail.ios.tests`
- Product/display name: AlphaMail (`AlphaMail.app`, executable `AlphaMail`; test host updated)
- `PRODUCT_MODULE_NAME = Thunderbird` keeps the Swift module name stable for the existing `@testable import Thunderbird` in tests
- URL schemes: `org.alphamail.ios`, `msauth.org.alphamail.ios`
- App icon (`App.icon/Assets/App.svg`), welcome logo, accent color (indigo `#1E2464`), welcome background (paper `#F6F7FB`)
- Removed the Thundermail OAuth provider and the donation link
- Fixed upstream #626: the RFC 822 and IMAP server date formatters now use `en_US_POSIX` and the Gregorian calendar, so dates in headers, content disposition, and IMAP server dates are always valid English dates regardless of device locale
- Remote feature flags are off by default
- `Package.resolved` is tracked by this fork (upstream ignores it) to lock SwiftPM revisions

## Build

- Verified with Xcode 27.2 / Swift 6.4 on iOS 26.5 and 27.0 simulators; deployment target remains iOS 18
- Simulator build:

```bash
xcodebuild build \
  -workspace Thunderbird.xcworkspace \
  -scheme Thunderbird \
  -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  CODE_SIGNING_ALLOWED=NO
```

- Device builds: pick a team in Xcode or change `DEVELOPMENT_TEAM` (currently `VZ272K534R`, taken from the local keychain).

## Upstream sync

- `git fetch upstream && git rebase upstream/main`
- Resolve branding conflicts in `project.pbxproj`, `Info.plist`, `OAuth2.swift`, localization strings, and icon assets
- Keep rebrand changes in isolated commits so they can be replayed

## M2 changes

- Provider picker with 10 presets; 9 IMAP providers create accounts directly from local presets, NSFOCUS is shown as "POP3 · coming soon" until M4
- IMAP `ID` command (RFC 2971) sent after login when the server advertises `ID`, so NetEase 163/126 accepts the client
- zh-Hans localization covers every key in en
- Unit tests for provider presets and the `ID` command

## M3 changes

- Implicit TLS (465) works: `SendHandler` no longer waits for an `NIOSSLClientHandler` when Network.framework provides TLS, and the Account layer accepts `.tls` for SMTP
- Compose screen sends plain-text UTF-8 mail: base64 body, RFC 2047 subject and display names, Cc header, `MIME-Version`
- Unit tests for implicit TLS, 465 acceptance, UTF-8 encoding, and compose draft building

## M4 changes

- POP3 module: POP3S, `USER`/`PASS`, `STAT`, `LIST`, `UIDL`, `TOP`, `RETR`, `DELE`, persistent connection with one command at a time
- Account supports POP3: single Inbox mailbox, newest 50 messages listed from headers, message bodies fetched by UIDL; mailbox edits reject POP3
- Per-server credentials stored under `incoming:` and `outgoing:` keychain keys
- NSFOCUS preset enabled: internal (POP3 995 + SMTP 25, full address) and external (996 → 995 probe + SMTP 465, local part, separate incoming/outgoing passwords)

## M5 changes

- POP3 connect timeout (30 s) and greeting timeout (60 s)
- Release and QA preparation: provider connectivity matrix, signing/TestFlight/ABM checklist, functional QA checklist

## M5 fixes

- POP3 greeting race: the greeting handler now joins the pipeline in `channelInitializer`, so a greeting that arrives before `connect()` returns is read instead of timing out; a failed greeting also closes the connection
- POP3 timeouts are init parameters; probes use 15 s connect and 20 s response so a blocked port fails fast
- NSFOCUS setup takes the account name plus a domain picker (`@nsfocus.com` / `@intra.nsfocus.com`); a pasted full address is split into the two
- NSFOCUS external probes 996 and 995 in parallel and reports rejected incoming credentials separately from an unreachable server
- POP3 probe distinguishes `authenticationFailed` from `unreachable` (`POP3Probe.probe`)

## M6 changes (P1: mail core alignment)

- IMAP SPECIAL-USE mailbox roles, UID STORE/COPY/MOVE, streaming APPEND for sent copies
- MIME RFC 2231 attachment filenames; compose sends multipart/mixed with attachments (10 MB each, 20 MB total)
- Local per-account mail store for POP3 sent copies, drafts, read and flagged state; POP3 delete commits with QUIT
- Real mailbox list, message list with swipe actions, reading pane with HTML body, attachments and QuickLook preview
- Drafts: save, resume editing, delete after send; sent copies saved to the server (IMAP) or locally (POP3)
- A failed recipient is named in the send error and no sent copy is saved
- Remote content blocked by default until the reader taps "Show Remote Content"; links open externally
- Details and verification: `AlphaMail-iPhone-M6记录.md`

## M7 changes (P2: account and configuration alignment)

- Multi-domain presets for QQ, iCloud and NetEase with an account-plus-suffix picker and per-domain server hosts
- POP3 retention per account (forever or N days) with first-seen tracking and delete committed by QUIT; the incoming password can be kept in memory only
- Account preferences screen: display name, signature, POP3 retention and save-incoming-password
- Mailbox and unified inbox refresh every 30 minutes while the app is in the foreground
- Rich text compose (bold/italic/underline) with signatures; messages send multipart/alternative, wrapped in multipart/mixed with attachments
- SMTP AUTH XOAUTH2; the Account bridge now passes the server's connection security and port through to SMTP
- Gmail and Microsoft OAuth provider entries with `AlphaMailGoogleClientID` / `AlphaMailMicrosoftClientID` Info.plist overrides; sign-in needs an AlphaMail-registered OAuth client
- Details and verification: `AlphaMail-iPhone-M7记录.md`

## M8 changes (P3: desktop capabilities alignment)

- Mailbox search: IMAP UID SEARCH (UTF-8 charset for non-ASCII queries) from the list's search field; falls back to filtering the loaded list when the server can't search
- Offline viewing: each account/mailbox list is cached as JSON; when a fetch fails the cached list shows with an offline banner and actions are disabled
- Compose autocomplete: contacts from the system address book suggest recipients as you type; the app asks for contacts access when composing
- New mail notifications: an optional switch in Settings posts a foreground banner for messages that arrive in the inbox while the app is open; the first load of a mailbox never notifies
- S/MIME and default-language/distribution compliance stay out of this milestone (upstream S/MIME is unimplemented; language and distribution are product decisions)
- Details and verification: `AlphaMail-iPhone-M8记录.md`

## M9 changes (full offline sync)

- Per-account local store (`MailStore`): SQLite (system `libsqlite3`, no new dependencies) with mailbox metadata, messages, content states and an FTS5 trigram full-text index, plus content files (`Mail/<sha256>.eml` for complete raw messages, `.json` for body-only). Content is deduplicated by normalized Message-ID; storage is capped at 2 GB with LRU eviction of content files
- Full offline sync (`MailSync`, one actor per account on a dedicated IMAP connection): every list load, pull-to-refresh, foreground return and the 30-minute foreground timer syncs the default mailbox set — all selectable LIST mailboxes except Trash, Junk and `\Noselect` hierarchy nodes (e.g. Gmail's `[Gmail]`), All Mail included, plus the mailbox being viewed when it is outside that set. The engine does mailbox metadata with UID diff planning, CONDSTORE/CHANGEDSINCE flag sync with fallbacks, backfill of all history — complete messages within 30 days, text-only bodies (no attachments) for older mail — plus POP3 sync keyed by UIDL that preserves locally stored read/star flags on re-download and isolates per-message download failures
- Local-first reads: the list loads from the store before syncing; opening a cached message returns the local copy; body-only cached mail renders its body offline with an "attachment needs a network connection" row, and opening it upgrades the cache to the complete message on demand (attachments download, the reader re-renders; tapping the row retries)
- Local search: synced mailboxes search the local FTS index (works offline, Chinese included), POP3 inboxes included with UIDL identity on results; unsynced mailboxes keep the server search
- New mail notifications now run from sync completion (the first sync stays silent; non-inbox mailboxes never notify); the list shows sync progress, offline and retry banners
- Settings: per-account offline storage usage, a sync-range explanation (all history offline; attachments from the last 30 days download automatically, older ones on demand) and "Clear Offline Data"; deleting an account removes its whole local directory, pooled clients and sync engine
- Details and verification: `AlphaMail-iPhone-M9记录.md`

## Security fixes

- NSFOCUS internal SMTP now uses implicit TLS on `mail.nsfocus.com:465` instead of plaintext port 25 (the server also supports STARTTLS on 25 and 587); the provider preset and its unit test were updated
- The reader rebuilds every message into its own document, so the Content-Security-Policy can't be suppressed by a decoy `<head>` inside a comment; remote images and styles stay blocked until "Show Remote Content" is tapped
- Email JavaScript is disabled in the reader, and only links the user taps open outside the app (meta refresh, forms and scripts can't navigate)
- Addresses and attachment filenames have CR/LF replaced, so a crafted header can't inject SMTP commands or extra headers when replying or forwarding; ASCII filenames containing quotes or backslashes are written with RFC 2231
- Message bodies are capped at 50 MB in the POP3 response handler and the IMAP parser, and POP3 sync skips oversized messages from `LIST` before downloading them
- An unexpected SMTP reply order now fails the send instead of crashing the app, and message bodies are no longer printed to the console in release builds

Verification: `swift test` in `Core` passes apart from two XCTest-environment tests in `AccountTests` (`isTestEnvironment` checks `XCTestSessionIdentifier`, which the SwiftPM runner doesn't set); the full `ThunderbirdTests` suite has one pre-existing failure, a date test that hard-codes "1 day ago" and runs in a Chinese-locale simulator (it passes with `-testLanguage en`). A blocked POP3 greeting test that never completed was fixed to fire the error from the pipeline head. In the iPhone 18 Pro simulator (iOS 27.0, English) a seeded HTML message with a remote image opens with the text visible and no image, shows "Show Remote Content", and loads the image after the button is tapped.

## TestFlight

Before uploading, create the app record once in App Store Connect (My Apps → + → New App):
platform iOS, name AlphaMail, bundle ID `org.alphamail.ios`, SKU `alphamail-001`. The App Store Connect
API cannot create app records (`POST /v1/apps` returns FORBIDDEN), so this step is manual.

Automatic signing is configured for team `VZ272K534R`. Xcode 27 can produce a TestFlight-ready IPA
without an App Store Connect login:

```bash
xcodebuild archive \
  -workspace Thunderbird.xcworkspace \
  -scheme Thunderbird \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -archivePath artifacts/AlphaMail-TestFlight.xcarchive \
  -allowProvisioningUpdates

xcodebuild -exportArchive \
  -archivePath artifacts/AlphaMail-TestFlight.xcarchive \
  -exportOptionsPlist fastlane/ExportOptions.plist \
  -exportPath artifacts/AlphaMail-TestFlight-export \
  -allowProvisioningUpdates
```

The export is signed with Cloud Managed Apple Distribution and carries `beta-reports-active`.

Uploading requires App Store Connect authentication. With the existing API key:

```bash
export APP_STORE_CONNECT_API_KEY_PATH="$HOME/.appstoreconnect/private_keys/AuthKey_58Q6QDW4RW.p8"
export APP_STORE_CONNECT_API_KEY_ID="58Q6QDW4RW"
export APP_STORE_CONNECT_ISSUER_ID="<App Store Connect → Users and Access → Integrations>"

xcrun altool --upload-app \
  -f artifacts/AlphaMail-TestFlight-export/AlphaMail.ipa \
  -t ios \
  --apiKey "$APP_STORE_CONNECT_API_KEY_ID" \
  --apiIssuer "$APP_STORE_CONNECT_ISSUER_ID"
```

Or use the fastlane lane, which runs the tests, bumps the build number, and uploads:

```bash
cd fastlane
APPLE_TEAM_ID=VZ272K534R \
APP_STORE_CONNECT_API_KEY_PATH="$HOME/.appstoreconnect/private_keys/AuthKey_58Q6QDW4RW.p8" \
APP_STORE_CONNECT_API_KEY_ID=58Q6QDW4RW \
APP_STORE_CONNECT_ISSUER_ID=<issuer> \
bundle exec fastlane beta
```

## Remaining work (post-M1)

- Final icon polish (Icon Composer layers/translucency) and a proper AlphaMail wordmark for the welcome screen
- Pin SwiftPM dependencies to exact versions if lockfile churn becomes a problem
- Complete zh-Hans localization; brand strings in other locales still come from upstream
- M2+: POP3, SMTP implicit TLS (465), 10-provider account hub, zh-Hans completion
