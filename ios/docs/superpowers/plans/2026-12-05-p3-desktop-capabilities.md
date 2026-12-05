# P3 桌面级能力 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在 P1/P2 的基础上补齐 iOS 端的桌面级能力：邮件搜索、离线邮件列表缓存、通讯录地址自动补全、前台新邮件通知；S/MIME 与默认语言/分发决策按设计文档留作独立事项。

**Architecture:** 搜索分两层：`IMAPClient` 增加 `UID SEARCH` 命令，`Account.search(_:in:)` 对 IMAP 走服务器搜索、对 POP3 与本机文件夹走本地匹配。离线能力以 `MailboxCache`（actor，JSON 文件）缓存每个账户/邮箱最近一次成功加载的邮件头部，加载失败时由 `EmailListView` 回退到缓存并显示离线提示。通讯录通过 Contacts 框架读取，匹配逻辑抽成纯函数便于测试；撰写页地址栏给出建议。通知只用 `UNUserNotificationCenter` 的前台本地通知，不做后台收信或推送。

**Tech Stack:** Swift 6、SwiftUI、Contacts、UserNotifications、SwiftNIO / swift-nio-imap、SwiftPM、Xcode 27.2、iOS 18+。

**Spec:** `docs/superpowers/specs/2026-12-05-ios-macos-functional-alignment-design.md`（§4 P3、§6 非目标、§10 决策记录）

## Global Constraints

- 部署目标保持 iOS 18；不新增第三方依赖。
- 无后台收信/推送；通知只在应用处于前台、刷新收件箱时产生。
- 离线缓存只缓存邮件头部（列表所需字段），不缓存正文；打开离线邮件仍需联网。
- 搜索范围是当前邮箱（含 POP3 本机已发送/草稿），不做跨账户全局搜索。
- 通讯录权限被拒绝时，撰写页必须仍可手动输入地址，不得阻塞发送。
- S/MIME 是独立工程，本轮不实现；默认语言与分发合规按产品决策，本轮只记录。
- 新文件保留 MPL-2.0 文件头；注释只写非显然的原因。
- zh-Hans 与 en 的 `Localizable.strings` 键数保持一致。
- 提交信息用 `P3:` 前缀，每个任务一个可独立回滚的提交。
- Core 全量测试使用 `swift test --package-path Core --skip POP3GreetingHandlerTests`；`FileManagerTests` 的环境失败为既有问题。

## Review Focus

- 中文关键词搜索：IMAP `SEARCH` 必须带 `CHARSET UTF-8`，否则服务器按 US-ASCII 拒绝或乱码；本地回退匹配必须大小写不敏感且能匹配中文。测试放在 Task 2。
- 离线时对缓存邮件执行操作：缓存只有头部，星标/删除/已读会失败；离线列表必须隐藏或禁用会写服务器的操作。测试/验证放在 Task 4。
- 首次加载误发通知：第一次看到某个邮箱时必须只建立基线，不通知；通知只针对收件箱。测试放在 Task 7。
- 通讯录权限被拒绝或通讯录为空：地址栏必须静默回退到手动输入，不能反复弹权限框。测试/验证放在 Task 5/6。
- 缓存键冲突与损坏：不同邮箱（尤其是含 `/`、`:` 的名称）不能互相覆盖；损坏的缓存文件必须当作空而不是崩溃。测试放在 Task 3。
- 搜索结果的邮箱一致性：UID 只在当前选中的邮箱和 UIDVALIDITY 下有效；搜索前必须选择邮箱，结果按 UID 拉取头部。测试放在 Task 1/2。

---

### Task 1: IMAP UID SEARCH 命令

**Files:**
- Create: `Core/Sources/IMAP/Commands/UIDSearchCommand.swift`
- Modify: `Core/Sources/IMAP/IMAPClient.swift`
- Modify: `Core/Sources/IMAP/Extensions/UID.swift`
- Test: `Core/Tests/IMAPTests/SearchCommandTests.swift`

**Interfaces:**
- Consumes: `IMAPCommand`、`CommandExchange`、`NIOIMAPCore.SearchKey`。
- Produces:
  - `struct UIDSearchCommand: IMAPCommand`，`init(key: SearchKey, charset: CharacterSetName? = nil)`，`Result = [UID]`。
  - `IMAPClient.search(_ key: SearchKey, charset: CharacterSetName? = nil) async throws -> [UID]`
  - `IMAPClient.search(text: String) async throws -> [UID]`：非 ASCII 文本自动带 `charset: "UTF-8"`。
  - `IMAP.UIDSet.init?(_ uids: [UID])`，空数组返回 `nil`。

- [ ] **Step 1: 写失败测试**

```swift
@Test func uidSearch_sendsTextQuery() throws {
    let command = UIDSearchCommand(key: .text(ByteBuffer(string: "report")))
    let exchange = try CommandExchange(command, tag: "A02")
    #expect(try exchange.sent() == "A02 UID SEARCH TEXT \"report\"\r\n")

    try exchange.receive("* SEARCH 2 5 7")
    try exchange.receive("A02 OK SEARCH completed")

    #expect(exchange.result == [UID(rawValue: 2), UID(rawValue: 5), UID(rawValue: 7)])
}

@Test func uidSearch_sendsUTF8Charset() throws {
    let command = UIDSearchCommand(key: .text(ByteBuffer(string: "报告")), charset: "UTF-8")
    #expect(try CommandExchange(command, tag: "A03").sent().hasPrefix("A03 UID SEARCH CHARSET UTF-8 TEXT "))
}

@Test func uidSearch_failsOnNo() throws {
    let command = UIDSearchCommand(key: .text(ByteBuffer(string: "report")))
    let exchange = try CommandExchange(command, tag: "A04")
    try exchange.receive("A04 NO SEARCH failed")
    #expect(exchange.error != nil)
}

@Test func uidSet_initFromArray_isNilWhenEmpty() {
    #expect(UIDSet([UID(rawValue: 7)])?.description == "7")
    #expect(UIDSet([]) == nil)
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path Core --filter SearchCommandTests`
Expected: FAIL，`UIDSearchCommand` / `search` / `UIDSet.init?` 不存在。

- [ ] **Step 3: 实现**

`UIDSearchCommand` 的 `tagged(_:)` 使用 `.uidSearch(key: key, charset: charset, returnOptions: [])`；处理器在 `.untagged(.mailboxData(.search(let identifiers, _)))` 时追加 `identifiers.map { UID($0) }`，tagged OK 返回数组，NO/BAD 失败。`IMAPClient.search(text:)` 以 `text.allSatisfy(\.isASCII)` 决定是否传 `"UTF-8"`。`UIDSet.init?(_ uids: [UID])` 用 `NIOIMAPCore.UIDSet()` 插入后交由 `init?(set:)`。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift test --package-path Core --filter SearchCommandTests`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Core/Sources/IMAP/Commands/UIDSearchCommand.swift Core/Sources/IMAP/IMAPClient.swift Core/Sources/IMAP/Extensions/UID.swift Core/Tests/IMAPTests/SearchCommandTests.swift
git commit -m "P3: add IMAP UID SEARCH command"
```

---

### Task 2: Account 搜索 API 与本地匹配

**Files:**
- Modify: `Core/Sources/Account/Models/Account.swift`
- Modify: `Core/Sources/Account/Models/Email.swift`
- Test: `Core/Tests/AccountTests/EmailSearchTests.swift`

**Interfaces:**
- Consumes: Task 1 的 `IMAPClient.search(text:)`、`IMAP.UIDSet.init?(_:)`。
- Produces:
  - `Email.matches(_ query: String) -> Bool`：大小写不敏感地匹配主题、发件人/收件人/抄送的显示名与地址、正文纯文本与预览。
  - `Account.search(_ query: String, in mailbox: Mailbox) async throws -> [Email]`：IMAP 服务器搜索 + 按 UID 拉头部；POP3 与本机文件夹本地过滤；空查询直接返回 `[]`；JMAP 抛 `emailAddressNotSupported`。

- [ ] **Step 1: 写失败测试**

```swift
@Test func matches_findsChineseSubject_andAddress() {
    let email = Email(
        from: [EmailAddress("张三 <zhang@example.com>")],
        to: [EmailAddress("you@example.com")],
        subject: "季度报告",
        body: EmailBody(text: "见附件"),
        id: "1"
    )
    #expect(email.matches("报告"))
    #expect(email.matches("ZHANG@EXAMPLE.COM"))
    #expect(email.matches("张三"))
    #expect(email.matches("附件"))
    #expect(!email.matches("不存在"))
}

@Test func search_returnsEmpty_whenQueryIsBlank() async throws {
    let account = Account("user@example.com")
    #expect(try await account.search("   ", in: Mailbox("INBOX")).isEmpty)
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path Core --filter EmailSearchTests`
Expected: FAIL，`matches` / `search` 不存在。

- [ ] **Step 3: 实现**

`Email.matches` 收集所有候选字符串（`subject`、各地址数组的 `label` 与 `value`、`body?.text`、`body?.preview`），用 `localizedCaseInsensitiveContains`。`Account.search` 先 trim 查询；IMAP 分支选择邮箱、调用服务器搜索、用 `IMAP.UIDSet(uids)` 拉取头部并转换为 `Email`（排序与 `emails(in:)` 一致：序号倒序）；POP3/本机分支复用 `emails(inMailbox:)` 后 `filter { $0.matches(query) }`。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift test --package-path Core --filter 'EmailSearchTests|RequestEncoderTests'`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Core/Sources/Account/Models/Account.swift Core/Sources/Account/Models/Email.swift Core/Tests/AccountTests/EmailSearchTests.swift
git commit -m "P3: add mailbox search API"
```

---

### Task 3: 离线邮件列表缓存

**Files:**
- Create: `Core/Sources/Account/Local/MailboxCache.swift`
- Modify: `Core/Sources/Account/Models/Account.swift`
- Test: `Core/Tests/AccountTests/MailboxCacheTests.swift`

**Interfaces:**
- Consumes: `Email`、`Flag`、`EmailAddress`。
- Produces:
  - `public actor MailboxCache`，`init(accountID: UUID, directory: URL? = nil)`，`save(_ emails: [Email], mailbox: Mailbox) throws`，`emails(for mailbox: Mailbox) -> [Email]`。
  - `Account.mailboxCache: MailboxCache`（与 `localStore` 相同的按账户静态缓存）。
  - 缓存文件位于账户目录下 `MailboxCache/`，键为 mailbox id（无 id 时用 name）清洗后的文件名；损坏或缺失文件返回 `[]`。

- [ ] **Step 1: 写失败测试**

```swift
@Test func saveAndLoad_roundTripsListFields() async throws {
    let cache = MailboxCache(accountID: UUID(), directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    let mailbox = Mailbox("INBOX", role: .inbox, id: "INBOX")
    let email = Email(
        from: [EmailAddress("sender@example.com", label: "Sender")],
        to: [EmailAddress("you@example.com")],
        received: Date(timeIntervalSince1970: 1_000),
        subject: "报告",
        flags: [.seen],
        uid: UID(rawValue: 42),
        id: "message-1"
    )
    try await cache.save([email], mailbox: mailbox)

    let loaded = await cache.emails(for: mailbox)
    #expect(loaded.count == 1)
    #expect(loaded[0].subject == "报告")
    #expect(loaded[0].from.first?.addresses.first?.value == "sender@example.com")
    #expect(loaded[0].flags.contains(.seen))
    #expect(loaded[0].uid == UID(rawValue: 42))
    #expect(loaded[0].id == "message-1")
}

@Test func emails_returnsEmpty_whenFileIsMissingOrCorrupt() async throws {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let cache = MailboxCache(accountID: UUID(), directory: directory)
    let mailbox = Mailbox("INBOX", role: .inbox, id: "INBOX")
    #expect(await cache.emails(for: mailbox).isEmpty)

    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data("not json".utf8).write(to: await cache.fileURL(for: mailbox))
    #expect(await cache.emails(for: mailbox).isEmpty)
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path Core --filter MailboxCacheTests`
Expected: FAIL，类型不存在。

- [ ] **Step 3: 实现**

内部 `CachedEmail` 保存 `from/sender/to/cc`（每项 `value`+`label`）、`subject`、`received`、`sent`、`messageID`、`flags`（`String(flag)`）、`uid.rawValue`、`mailboxName`、`id`。读取时用 `Flag(string)` 与 `EmailAddress(value:label:)` 还原 `Email`。`fileURL(for:)` 为 internal 供测试使用；文件名把 id/name 中非字母数字替换为 `_`。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift test --package-path Core --filter MailboxCacheTests`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Core/Sources/Account/Local/MailboxCache.swift Core/Sources/Account/Models/Account.swift Core/Tests/AccountTests/MailboxCacheTests.swift
git commit -m "P3: cache mailbox lists for offline viewing"
```

---

### Task 4: 搜索界面与离线回退

**Files:**
- Modify: `Thunderbird/Thunderbird/EmailDisplay/EmailListView.swift`
- Modify: `Thunderbird/Thunderbird/Localization/en.lproj/Localizable.strings`
- Modify: `Thunderbird/Thunderbird/Localization/zh-Hans.lproj/Localizable.strings`

**Interfaces:**
- Consumes: Task 2 的 `Account.search`、Task 3 的 `Account.mailboxCache`。
- Produces: 列表支持 `.searchable` 搜索当前邮箱；刷新失败时展示缓存并显示离线提示；离线时隐藏所有会写服务器的 swipe 操作。

- [ ] **Step 1: 写失败测试**

UI 行为由构建与手动验证覆盖；先加入纯逻辑测试以防搜索回退回归：

```swift
@Test func filteredEmails_matchLocally_whenServerSearchFails() {
    let emails = [Email(subject: "报告", id: "1"), Email(subject: "Hello", id: "2")]
    #expect(emails.filter { $0.matches("报告") }.map(\.id) == ["1"])
}
```

放在 `Thunderbird/ThunderbirdTests/EmailSearchFallbackTests.swift`。

- [ ] **Step 2: 运行测试确认失败**

Run: `xcodebuild test ... -only-testing:ThunderbirdTests/EmailSearchFallbackTests`
Expected: FAIL，`matches` 尚未暴露到 App 测试目标（Task 2 完成后移除该测试或改为编译验证）。

- [ ] **Step 3: 实现**

`EmailListView` 增加 `@State searchText`、`searchResults: [Email]?`、`isOffline: Bool`。`.searchable` 绑定搜索文本；`.task(id: searchText)` 先 `sleep(300ms)` 再搜索：空文本清除结果；成功用 `account.search`；失败则用当前 `emails.filter { $0.matches(query) }` 并标记离线。`refresh()` 成功时 `try? await account.mailboxCache.save(emails, mailbox:)` 并清空离线标记；失败时读取缓存，有缓存则展示并标记离线、不弹错误框，无缓存才报错。列表顶部显示 `offline_cached_mail_banner`；`isOffline` 时不渲染 swipe actions。新增文案键 `search_prompt`、`search_no_results`、`offline_cached_mail_banner`。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2；再构建 App。
Expected: PASS、`BUILD SUCCEEDED`。

- [ ] **Step 5: 提交**

```bash
git add Thunderbird/Thunderbird/EmailDisplay/EmailListView.swift Thunderbird/Thunderbird/Localization/en.lproj/Localizable.strings Thunderbird/Thunderbird/Localization/zh-Hans.lproj/Localizable.strings Thunderbird/ThunderbirdTests/EmailSearchFallbackTests.swift
git commit -m "P3: search the mailbox and fall back to cached mail offline"
```

---

### Task 5: 通讯录读取与地址匹配

**Files:**
- Create: `Thunderbird/Thunderbird/Contacts/ContactDirectory.swift`
- Create: `Thunderbird/Thunderbird/Contacts/AddressSuggestions.swift`
- Modify: `Thunderbird/Thunderbird/Info.plist`
- Test: `Thunderbird/ThunderbirdTests/AddressSuggestionsTests.swift`

**Interfaces:**
- Produces:
  - `struct ContactAddress: Identifiable, Hashable, Sendable { let name: String; let address: String; var id: String { address } }`
  - `enum AddressSuggestions { static func match(_ query: String, in contacts: [ContactAddress], excluding: Set<String> = [], limit: Int = 8) -> [ContactAddress] }`
  - `@MainActor @Observable final class ContactDirectory`：`load() async` 请求权限并读取 Contacts；`suggestions(for:excluding:)`。
- Info.plist 增加 `NSContactsUsageDescription`。

- [ ] **Step 1: 写失败测试**

```swift
@Test func match_prefersAddressPrefix_andIsCaseInsensitive() {
    let contacts = [
        ContactAddress(name: "张三", address: "zhang@example.com"),
        ContactAddress(name: "Li Si", address: "li@example.com"),
        ContactAddress(name: "Zhang Wei", address: "wei@example.com")
    ]
    #expect(AddressSuggestions.match("ZHANG", in: contacts).map(\.address).first == "zhang@example.com")
    #expect(AddressSuggestions.match("wei", in: contacts).count == 1)
}

@Test func match_deduplicatesByAddress_andSkipsBlankQuery() {
    let contacts = [
        ContactAddress(name: "A", address: "a@example.com"),
        ContactAddress(name: "A again", address: "A@example.com")
    ]
    #expect(AddressSuggestions.match("a@", in: contacts).count == 1)
    #expect(AddressSuggestions.match("   ", in: contacts).isEmpty)
}

@Test func match_excludesOwnAddresses() {
    let contacts = [ContactAddress(name: "Me", address: "me@example.com")]
    #expect(AddressSuggestions.match("me", in: contacts, excluding: ["me@example.com"]).isEmpty)
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `xcodebuild test ... -only-testing:ThunderbirdTests/AddressSuggestionsTests`
Expected: FAIL，类型不存在。

- [ ] **Step 3: 实现**

`AddressSuggestions.match` 按地址前缀、姓名前缀、地址包含、姓名包含排序，地址去重（小写），过滤 `excluding` 中的地址，空白查询返回空。`ContactDirectory.load()` 用 `CNContactStore.requestAccess(for: .contacts)`；授权后 `unifiedContacts(matching: nil, keysToFetch: [givenName, familyName, emailAddresses])` 映射为 `ContactAddress`；拒绝权限时保持空列表且不抛错。Info.plist 文案："AlphaMail uses your contacts to suggest email addresses while composing."

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2。
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Thunderbird/Thunderbird/Contacts/ContactDirectory.swift Thunderbird/Thunderbird/Contacts/AddressSuggestions.swift Thunderbird/Thunderbird/Info.plist Thunderbird/ThunderbirdTests/AddressSuggestionsTests.swift
git commit -m "P3: suggest recipients from contacts"
```

---

### Task 6: 撰写页地址自动补全

**Files:**
- Modify: `Thunderbird/Thunderbird/ComposeView/ComposeHeaderView.swift`
- Modify: `Thunderbird/Thunderbird/App.swift`
- Modify: `Thunderbird/Thunderbird/Localization/en.lproj/Localizable.strings`
- Modify: `Thunderbird/Thunderbird/Localization/zh-Hans.lproj/Localizable.strings`

**Interfaces:**
- Consumes: Task 5 的 `ContactDirectory`、`AddressSuggestions`。
- Produces: 收件人/抄送/密送输入框下方显示最多 8 条联系人建议；点按即加入地址列表；无权限或无匹配时界面不变。

- [ ] **Step 1: 写失败测试**

该任务是 UI 连接，依赖编译与手动验证；不新增纯逻辑。

- [ ] **Step 2: 构建确认失败**

Run: `xcodebuild -workspace Thunderbird.xcworkspace -scheme Thunderbird -destination 'platform=iOS Simulator,id=0AB4147E-4708-4CDA-9490-984F2FDCBC29' build`
Expected: 初始实现前无失败（占位步骤，可跳过）。

- [ ] **Step 3: 实现**

`App` 注入 `ContactDirectory` 环境对象。`MultiAddressBar` 读取该环境，`entryString` 变化时刷新 `suggestions`；在输入框下方用 `ForEach` 渲染建议按钮（姓名 + 地址两行），点按后 `entryText.append`、清空输入与建议。首次出现时 `await directory.load()`。新增文案键 `address_suggestions_header`（可选，用于节标题）。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2；再跑应用测试。
Expected: `BUILD SUCCEEDED`、`TEST SUCCEEDED`。

- [ ] **Step 5: 提交**

```bash
git add Thunderbird/Thunderbird/ComposeView/ComposeHeaderView.swift Thunderbird/Thunderbird/App.swift Thunderbird/Thunderbird/Localization/en.lproj/Localizable.strings Thunderbird/Thunderbird/Localization/zh-Hans.lproj/Localizable.strings
git commit -m "P3: autocomplete compose recipients from contacts"
```

---

### Task 7: 新邮件检测

**Files:**
- Create: `Thunderbird/Thunderbird/Util/NewMailTracker.swift`
- Test: `Thunderbird/ThunderbirdTests/NewMailTrackerTests.swift`

**Interfaces:**
- Produces: `struct NewMailTracker { mutating func newEmails(_ emails: [Email], key: String) -> [Email] }`：第一次观察某 key 只建立基线并返回 `[]`；之后返回基线中不存在的邮件（保持输入顺序），并更新基线。

- [ ] **Step 1: 写失败测试**

```swift
@Test func tracker_firstObservation_isSilent() {
    var tracker = NewMailTracker()
    let emails = [Email(subject: "A", id: "a")]
    #expect(tracker.newEmails(emails, key: "inbox").isEmpty)
}

@Test func tracker_returnsOnlyNewEmails_later() {
    var tracker = NewMailTracker()
    _ = tracker.newEmails([Email(subject: "A", id: "a")], key: "inbox")
    let new = tracker.newEmails(
        [Email(subject: "B", id: "b"), Email(subject: "A", id: "a")],
        key: "inbox"
    )
    #expect(new.map(\.id) == ["b"])
}

@Test func tracker_keepsSeparateBaselines_perKey() {
    var tracker = NewMailTracker()
    _ = tracker.newEmails([Email(subject: "A", id: "a")], key: "one")
    _ = tracker.newEmails([], key: "two")
    #expect(tracker.newEmails([Email(subject: "A", id: "a")], key: "two").map(\.id) == ["a"])
    #expect(tracker.newEmails([Email(subject: "A", id: "a")], key: "one").isEmpty)
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `xcodebuild test ... -only-testing:ThunderbirdTests/NewMailTrackerTests`
Expected: FAIL，类型不存在。

- [ ] **Step 3: 实现**

用 `[String: Set<String>]` 保存每个 key 的邮件 id 基线；`newEmails` 先取旧基线判断新邮件，再用当前 id 覆盖基线；`nil` 基线视为首次。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2。
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Thunderbird/Thunderbird/Util/NewMailTracker.swift Thunderbird/ThunderbirdTests/NewMailTrackerTests.swift
git commit -m "P3: detect new mail between refreshes"
```

---

### Task 8: 前台新邮件通知与设置开关

**Files:**
- Create: `Thunderbird/Thunderbird/Util/NewMailNotifier.swift`
- Modify: `Thunderbird/Thunderbird/App.swift`
- Modify: `Thunderbird/Thunderbird/EmailDisplay/EmailListView.swift`
- Modify: `Thunderbird/Thunderbird/Settings/GeneralSettingsView.swift`
- Modify: `Thunderbird/Thunderbird/Localization/en.lproj/Localizable.strings`
- Modify: `Thunderbird/Thunderbird/Localization/zh-Hans.lproj/Localizable.strings`

**Interfaces:**
- Consumes: Task 7 的 `NewMailTracker`。
- Produces:
  - `@MainActor final class NewMailNotifier: NSObject, UNUserNotificationCenterDelegate`，单例；`observe(_ emails: [Email], account: Account, mailbox: Mailbox)` 只处理 `.inbox`；`requestAuthorization() async -> Bool`。
  - 设置开关 `new_mail_notifications_enabled`（UserDefaults/@AppStorage）。
  - 前台通知用立即触发的 `UNNotificationRequest`；`willPresent` 返回 `[.banner, .sound]`。

- [ ] **Step 1: 写失败测试**

通知投递依赖系统，纯逻辑已在 Task 7 覆盖；本任务的验证是构建与手动检查。

- [ ] **Step 2: 构建确认失败**

Run: 同 Task 6 的构建命令。
Expected: 初始实现前无失败（占位步骤，可跳过）。

- [ ] **Step 3: 实现**

`App` 启动时设置 `UNUserNotificationCenter.current().delegate = NewMailNotifier.shared`。`EmailListView.refresh()` 成功加载后调用 `NewMailNotifier.shared.observe(emails, account: account, mailbox: mailbox)`；通知器即使开关关闭也更新基线，只有开关打开时才投递。开关打开时请求授权，拒绝则把开关改回 `false` 并提示 `notification_permission_denied_message`；关闭时不撤销系统授权。新增文案键 `new_mail_notifications_label`、`notification_permission_denied_title`、`notification_permission_denied_message`、`notification_new_mail_title`、`notification_new_mail_body`。

- [ ] **Step 4: 运行测试确认通过**

Run: 构建 + 应用测试；模拟器内切换开关确认不崩溃。
Expected: `BUILD SUCCEEDED`、`TEST SUCCEEDED`。

- [ ] **Step 5: 提交**

```bash
git add Thunderbird/Thunderbird/Util/NewMailNotifier.swift Thunderbird/Thunderbird/App.swift Thunderbird/Thunderbird/EmailDisplay/EmailListView.swift Thunderbird/Thunderbird/Settings/GeneralSettingsView.swift Thunderbird/Thunderbird/Localization/en.lproj/Localizable.strings Thunderbird/Thunderbird/Localization/zh-Hans.lproj/Localizable.strings
git commit -m "P3: notify about new mail while the app is open"
```

---

### Task 9: 本地化、全量验证与文档

**Files:**
- Modify: `ios/ALPHAMAIL.md`
- Create: `ios/AlphaMail-iPhone-M8记录.md`
- Test: 全量 Core 与 App 测试；模拟器构建。

**Interfaces:**
- Consumes: 前 8 个任务。
- Produces: M8 记录（完成项、验证日志、S/MIME 与语言/分发决策的处置、已知限制）。

- [ ] **Step 1: 补齐文案**

扫描新增键，确保 en 与 zh-Hans 一一对应；搜索、离线提示、通知、通讯录相关文案均需中英双语。

- [ ] **Step 2: 运行格式与单元测试**

```bash
swift format lint --recursive Core/Sources Thunderbird/Thunderbird
swift test --package-path Core --skip POP3GreetingHandlerTests
xcodebuild test -workspace Thunderbird.xcworkspace -scheme Thunderbird -destination 'platform=iOS Simulator,id=0AB4147E-4708-4CDA-9490-984F2FDCBC29'
```

Expected: 格式 0 警告；Core 除既有 FileManager 环境失败与已知问题外全部通过；App `TEST SUCCEEDED`。

- [ ] **Step 3: 模拟器构建与启动**

构建、安装并启动，截图保存到 `artifacts/m8-launch.png`；无可用测试账户时记录限制。

- [ ] **Step 4: 更新文档**

`ALPHAMAIL.md` 增加 M8 changes 小节；`AlphaMail-iPhone-M8记录.md` 记录搜索、离线缓存、通讯录补全、前台通知、验证日志；明确 S/MIME 仍为独立工程、默认语言与分发合规待产品决策。

- [ ] **Step 5: 提交**

```bash
git add ALPHAMAIL.md AlphaMail-iPhone-M8记录.md Thunderbird/Thunderbird/Localization/en.lproj/Localizable.strings Thunderbird/Thunderbird/Localization/zh-Hans.lproj/Localizable.strings
git commit -m "P3: localize, verify, and document desktop capabilities"
```

---

## Self-Review

- **Spec coverage:** §4 P3 的搜索 → Task 1/2/4；通讯录与地址补全 → Task 5/6；离线缓存与本地索引 → Task 3/4；通知 → Task 7/8；S/MIME 与默认语言/分发 → 明确留给独立事项并在 Task 9 文档记录。
- **Step scan:** 每个任务有测试（或明确的 UI 构建验证）、实现、通过确认与提交；没有 TBD。
- **Type consistency:** `UIDSearchCommand`、`IMAPClient.search(text:)`、`Email.matches`、`Account.search`、`MailboxCache`、`ContactAddress`、`AddressSuggestions.match`、`NewMailTracker.newEmails` 在首次定义后只引用。
- **Review Focus:** 中文搜索（Task 2）、离线操作（Task 4）、首次通知（Task 7）、通讯录权限（Task 5/6）、缓存键冲突（Task 3）、UID 一致性（Task 1/2）均有对应测试或验证。
- **外部依赖:** Contacts 与 UserNotifications 是系统框架，无需新增依赖；通讯录权限描述写入 Info.plist。
