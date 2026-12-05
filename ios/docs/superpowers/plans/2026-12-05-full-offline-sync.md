# 全量离线邮件同步实施计划（方案 C）

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把全部历史邮件的元数据与正文同步到本地，最近 30 天附件自动缓存，离线可读、可搜、可增量同步。

**Architecture:** 每账户一个 SQLite（元数据 + FTS5 索引）与按内容寻址的 `.eml`/`.json` 文件；`MailSync` actor 使用独立 IMAP 连接增量同步，UI 本地优先读取；通知由同步事件驱动。

**Tech Stack:** Swift 6、SwiftUI、系统 `libsqlite3` + FTS5、swift-nio-imap、SwiftPM `Core` 包。

**Spec:** `docs/superpowers/specs/2026-12-05-ios-full-offline-sync-design.md`

## Global Constraints

- 平台：iOS 18、macOS 15；Swift 6 严格并发；不新增第三方依赖。
- SQLite 使用系统 `libsqlite3`；新文件带 MPL-2.0 头；注释保持最少。
- 同步只在应用前台运行；每账户同步使用独立 IMAP 连接，不与 UI 连接共享。
- 新 UI 文案 en / zh-Hans 一一对应。
- 验证命令：`swift format lint --recursive Core/Sources Thunderbird/Thunderbird`（0 警告）；`swift test --package-path Core --skip POP3GreetingHandlerTests`；`xcodebuild test -workspace Thunderbird.xcworkspace -scheme Thunderbird -destination 'platform=iOS Simulator,id=0AB4147E-4708-4CDA-9490-984F2FDCBC29'`。
- 每个任务一个小提交，提交信息以 `Sync:` 开头；不推远端、不开 PR，除非用户要求。

## Review Focus

1. **UIDVALIDITY 变化**：服务器重置邮箱后，旧 UID 不得继续提供旧邮件。Task 7 测试覆盖"清空本地并重新同步"。
2. **首次全量同步的通知风暴**：首次同步插入全部历史时不得触发通知。Task 10 测试首次同步静默、增量同步才通知。
3. **Gmail All Mail 重复存储**：同一封邮件在多邮箱出现时只存一份内容。Task 3 测试两行引用一个 content。
4. **超过 30 天的邮件离线打开**：只有正文、无附件，界面须明确"附件需联网"而不是空白。Task 9 测试三级读取回退。
5. **同步与 UI 抢连接**：后台同步切换邮箱不得影响界面按 UID 读取。Task 6 规定 MailSync 只依赖注入的独立客户端；Task 12 E2E 中同时读信与同步验证。

---

### Task 1: SQLite 薄封装

**Files:**
- Create: `Core/Sources/Account/Local/SQLiteDatabase.swift`
- Modify: `Core/Package.swift`（Account target 增加 `linkerSettings: [.linkedLibrary("sqlite3")]`）
- Test: `Core/Tests/AccountTests/SQLiteDatabaseTests.swift`

**Interfaces:**
- Produces:
  - `enum SQLiteValue: Equatable, Sendable { case null, integer(Int64), real(Double), text(String), blob(Data) }`
  - `final class SQLiteDatabase: @unchecked Sendable`：
    - `init(path: URL) throws`
    - `func execute(_ sql: String) throws`
    - `func query(_ sql: String, _ values: [SQLiteValue] = []) throws -> [[SQLiteValue]]`
    - `func runTransaction(_ body: () throws -> Void) throws`
    - `enum SQLiteError: Error { case open(String), prepare(String), step(String) }`

- [ ] **Step 1: 写失败测试**

```swift
@Test func database_roundTripsValues() throws {
    let db: SQLiteDatabase = try SQLiteDatabase(path: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".sqlite"))
    try db.execute("CREATE TABLE t (a INTEGER, b TEXT, c BLOB)")
    try db.execute("INSERT INTO t VALUES (1, 'hello', x'0102')")
    let rows: [[SQLiteValue]] = try db.query("SELECT a, b, c FROM t")
    #expect(rows == [[.integer(1), .text("hello"), .blob(Data([1, 2]))]])
}

@Test func database_transaction_rollsBackOnError() throws { ... }
```

- [ ] **Step 2: 运行确认失败** — `swift test --package-path Core --filter SQLiteDatabaseTests`；Expected: 类型不存在。
- [ ] **Step 3: 实现** — `sqlite3_open_v2`（READWRITE|CREATE|FULLMUTEX）、`sqlite3_busy_timeout(5_000)`；`Mutex`（`Synchronization`，仓库已用）保护句柄；绑定用 `SQLITE_TRANSIENT`；`query` 逐行读取并按 `sqlite3_column_type` 映射。
- [ ] **Step 4: 运行通过** — 同上；Expected: PASS。
- [ ] **Step 5: 提交** — `git commit -m "Sync: add SQLite wrapper"`

---

### Task 2: MailStore 元数据与内容去重键

**Files:**
- Create: `Core/Sources/Account/Local/MailStore.swift`
- Test: `Core/Tests/AccountTests/MailStoreTests.swift`

**Interfaces:**
- Produces:
  - `struct StoredMailbox: Sendable, Equatable { let name: String; let role: Mailbox.Role?; let uidValidity: UIDValidity?; let uidNext: UID?; let highestModSeq: UInt64?; let lastSync: Date? }`
  - `public actor MailStore`：
    - `init(accountID: UUID, directory: URL? = nil) throws`（默认 `Application Support/AlphaMail/Accounts/<id>`，DB 文件 `AlphaMail.sqlite`）
    - `upsert(mailbox: Mailbox, uidValidity: UIDValidity?, uidNext: UID?, highestModSeq: UInt64?, lastSync: Date?) throws`
    - `mailbox(named: String) throws -> StoredMailbox?`
    - `insert(_ emails: [Email], in mailbox: Mailbox) throws`
    - `deleteMessages(in mailbox: Mailbox, uids: Set<UID>) throws`
    - `deleteMailbox(_ mailbox: Mailbox) throws`
    - `messages(in mailbox: Mailbox) throws -> [Email]`（仅元数据，body 为 nil，按 received 新到旧）
    - `localUIDs(in mailbox: Mailbox) throws -> Set<UID>`
    - `setFlags(_ flags: Set<Flag>, in mailbox: Mailbox, uid: UID) throws`
    - `messageCount() throws -> Int`
  - `enum ContentKey { static func forEmail(_ email: Email) -> String }`：优先规范化 `messageID.last`，否则 `"\(mailboxName ?? ""):\(uid?.rawValue ?? 0)"`

- Schema 按设计文档 5.1 节（`mailboxes`、`messages`、`contents`）。
- 地址以 JSON 存 `messages.addresses`，读回时还原 `EmailAddress`。
- `insert` 用 `INSERT OR REPLACE`，同时确保 `contents` 行存在（state=0）。

- [ ] **Step 1: 写失败测试**

```swift
@Test func store_insertsAndReadsMessages() async throws {
    let store: MailStore = try MailStore(accountID: UUID(), directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
    try store.upsert(mailbox: inbox, uidValidity: UIDValidity(1), uidNext: UID(3), highestModSeq: nil, lastSync: .now)
    try store.insert([Email(subject: "A", uid: UID(1), mailboxName: "INBOX"), Email(subject: "B", uid: UID(2), mailboxName: "INBOX")], in: inbox)
    let messages: [Email] = try store.messages(in: inbox)
    #expect(messages.map(\.subject) == ["B", "A"])
    #expect(try store.localUIDs(in: inbox) == [UID(1), UID(2)])
}

@Test func store_dedupsContentKeys_acrossMailboxes() async throws { /* 同一 messageID 两行 → 一条 contents */ }
@Test func store_deleteMailbox_removesRows() async throws { ... }
```

- [ ] **Step 2: 运行确认失败** — `swift test --package-path Core --filter MailStoreTests`；Expected: 类型不存在。
- [ ] **Step 3: 实现** — 建表与索引在 `init` 中执行（`CREATE TABLE IF NOT EXISTS`）；`content_key` 写入 `messages` 与 `contents`；`UIDValidity`/`UID` 来自 IMAP 模块。
- [ ] **Step 4: 运行通过** — Expected: PASS。
- [ ] **Step 5: 提交** — `git commit -m "Sync: add mail metadata store"`

---

### Task 3: 内容存储、去重与回收

**Files:**
- Create: `Core/Sources/Account/Local/MailStoreContent.swift`
- Test: `Core/Tests/AccountTests/MailStoreContentTests.swift`

**Interfaces:**
- Produces:
  - `enum ContentState: Int, Sendable { case metadata = 0, body = 1, complete = 2 }`
  - `struct ContentBackfill: Sendable, Equatable { let key: String; let received: Date? }`
  - `MailStore` 扩展：
    - `saveRawMessage(_ data: Data, for email: Email) throws`（写 `Mail/<sha256>.eml`，state=2）
    - `saveBody(html: String?, text: String?, for email: Email) throws`（写 `.json`，state=1）
    - `contentState(for email: Email) throws -> ContentState`
    - `emailContent(for email: Email) throws -> Email?`：`.eml` 用 `Email(rawMessage:uid:mailboxName:)`；`.json` 构造 `Email` 并设置 `body = EmailBody(html:text:attachments: [])`
    - `contentsNeedingBackfill(limit: Int) throws -> [ContentBackfill]`（state < 2，按引用它的最新 received 降序）
    - `markAccessed(_ key: String) throws`
    - `storageUsage() throws -> Int`
    - `evictIfNeeded(exceeding limit: Int) throws`（LRU 删文件、state 归 0）
    - `clearAllContent() throws`
- 文件路径用 `CryptoKit.SHA256` 十六进制摘要；删除邮箱行后，无引用 `contents` 及其文件一并回收。
- Body JSON DTO：`{ "html": String?, "text": String? }`（`EmailBody.html(.none)` / `EmailBody.text`）。

- [ ] **Step 1: 写失败测试**

```swift
@Test func content_roundTripsRawMessage() async throws {
    let store: MailStore = try MailStore(accountID: UUID(), directory: tempDirectory())
    let email: Email = Email(subject: "A", uid: UID(1), mailboxName: "INBOX")
    try store.insert([email], in: Mailbox("INBOX", role: .inbox))
    try store.saveRawMessage(Data("Subject: A\r\n\r\nhello".utf8), for: email)
    let loaded: Email? = try store.emailContent(for: email)
    #expect(loaded?.subject == "A")
    #expect(loaded?.body?.text?.contains("hello") == true)
}

@Test func content_dedupsFile_forTwoMailboxRows() async throws { /* 两个邮箱同一 messageID → 一个 .eml 文件 */ }
@Test func content_evictsLeastRecentlyUsed() async throws { ... }
```

- [ ] **Step 2: 运行确认失败** — `swift test --package-path Core --filter MailStoreContentTests`；Expected: 类型不存在。
- [ ] **Step 3: 实现** — 文件写入 `.atomic` + `.completeFileProtectionUntilFirstUserAuthentication`；`Email(rawMessage:)` 已存在（`Core/Sources/Account/Models/Email.swift`）。
- [ ] **Step 4: 运行通过** — Expected: PASS。
- [ ] **Step 5: 提交** — `git commit -m "Sync: cache message content with dedup and eviction"`

---

### Task 4: FTS5 本地搜索

**Files:**
- Create: `Core/Sources/Account/Local/MailStoreSearch.swift`
- Test: `Core/Tests/AccountTests/MailStoreSearchTests.swift`

**Interfaces:**
- Produces：
  - `indexBody(subject: String?, text: String?, for key: String) throws`
  - `search(_ query: String, in mailbox: Mailbox, limit: Int = 200) throws -> [Email]`
- FTS 表：`messages_fts(content_key UNINDEXED, subject, body, tokenize='trigram')`；查询用 `MATCH` 加双引号短语；`query.count < 3` 时退化为 `subject LIKE '%q%' OR body LIKE '%q%'`。
- 结果 join `messages`（按 content_key + mailbox）并按 received 降序。

- [ ] **Step 1: 写失败测试**

```swift
@Test func search_matchesChineseSubstring() async throws { /* 正文含 项目进度报告，查询 进度报告 命中 */ }
@Test func search_matchesEnglishSubstring() async throws { /* 查询 report 命中 */ }
@Test func search_scopesToMailbox() async throws { /* 另一邮箱同内容不返回 */ }
@Test func search_shortQueryFallsBackToLike() async throws { /* 2 字查询命中 */ }
```

- [ ] **Step 2: 运行确认失败** — `swift test --package-path Core --filter MailStoreSearchTests`。
- [ ] **Step 3: 实现** — trigram tokenizer（iOS 18 SQLite ≥ 3.34）；短语查询转义内部双引号。
- [ ] **Step 4: 运行通过** — Expected: PASS。
- [ ] **Step 5: 提交** — `git commit -m "Sync: add local full-text search"`

---

### Task 5: IMAP 修饰符与原始 part 数据

**Files:**
- Modify: `Core/Sources/IMAP/Commands/FetchCommand.swift`、`UIDFetchCommand.swift`（增加 `modifiers: [FetchModifier] = []`）
- Modify: `Core/Sources/IMAP/Models/Message.swift`（增加 `public fileprivate(set) var sections: [SectionSpecifier: Data] = [:]`，`merging` 中填充，不再覆盖 `body` 解析逻辑）
- Modify: `Core/Sources/IMAP/IMAPClient.swift`（`fetch(uid:attributes:changedSince:)`、`searchAll()`）
- Test: `Core/Tests/IMAPTests/FetchModifierTests.swift`

**Interfaces:**
- Produces:
  - `IMAPClient.fetch(uid: UID, attributes: [FetchAttribute] = .complete, changedSince: UInt64? = nil) async throws -> Message`
  - `IMAPClient.fetch(uid set: UIDSet, attributes: [FetchAttribute] = .header, changedSince: UInt64? = nil) async throws -> MessageSet`
  - `IMAPClient.searchAll() async throws -> [UID]`
  - `Message.sections: [SectionSpecifier: Data]`（含 `.complete` 时即整封原始字节）

- [ ] **Step 1: 写失败测试**

```swift
@Test func uidFetch_sendsChangedSince() throws {
    let command = UIDFetchCommand(.init(UID(1)..., UID(9)), attributes: [.flags], modifiers: [.changedSince(ChangedSinceModifier(modificationSequence: 42))])
    #expect(try CommandExchange(command, tag: "A02").sent().contains("CHANGEDSINCE 42"))
}

@Test func fetch_completeSection_exposesRawBytes() throws { /* 服务端 BODY[] 响应 → message.sections[.complete] */ }
```

- [ ] **Step 2: 运行确认失败** — `swift test --package-path Core --filter FetchModifierTests`。
- [ ] **Step 3: 实现** — `TaggedCommand(... .uidFetch(.set(identifiers), attributes, modifiers))`；`merging` 对 `.bodyPart(section, data)` 同时写入 `sections`；`searchAll` 用 `.all` 关键字。测试避免同步字面量（EmbeddedChannel 限制）。
- [ ] **Step 4: 运行通过** — Expected: PASS。
- [ ] **Step 5: 提交** — `git commit -m "Sync: fetch raw body sections and changed-since flags"`

---

### Task 6: MailSync 单邮箱元数据同步

**Files:**
- Create: `Core/Sources/Account/Sync/SyncClient.swift`（协议 + IMAPClient 扩展）
- Create: `Core/Sources/Account/Sync/MailSync.swift`（actor + 纯函数 `SyncPlanner`）
- Test: `Core/Tests/AccountTests/MailSyncTests.swift`

**Interfaces:**
- Produces:
  ```swift
  public struct MailboxSyncStatus: Sendable, Equatable { let uidValidity: UIDValidity?; let uidNext: UID?; let highestModSeq: UInt64? }

  public protocol SyncIMAPClient: Sendable {
      func select(mailbox: String) async throws -> MailboxSyncStatus
      func searchAll() async throws -> [UID]
      func fetchHeaders(uids: [UID]) async throws -> [Email]
      func fetchFlags(changedSince: UInt64?) async throws -> [(uid: UID, flags: Set<Flag>)]
      func fetchFlagList() async throws -> [(uid: UID, flags: Set<Flag>)]   // 无 CONDSTORE 回退
      func fetchComplete(uid: UID) async throws -> Data
      func fetchSections(uid: UID, sections: [SectionSpecifier]) async throws -> [SectionSpecifier: Data]
  }

  public enum SyncEvent: Sendable { case mailboxStarted(String), mailboxFinished(String), progress(synced: Int, total: Int), completed, failed(String) }

  public actor MailSync {
      public init(accountID: UUID, store: MailStore, client: any SyncIMAPClient)
      public func events() -> AsyncStream<SyncEvent>
      public func sync(mailboxes: [Mailbox]) async
      public func syncMailbox(_ mailbox: Mailbox) async throws
  }

  struct MailboxDiff: Equatable { let added: [UID]; let removed: [UID] }
  enum SyncPlanner { static func diff(server: [UID], local: Set<UID>) -> MailboxDiff }
  ```
- `syncMailbox`：select → 服务器 UID 集合与本地差异 → 新 UID 按 200 分批取头部写入 → 删除本地多余 UID → 旗标（changedSince 或全量）→ 保存 uidNext/highestModSeq/lastSync → 发事件。
- UIDVALIDITY 变化：`deleteMailbox` 后按首次同步处理。
- 测试用 `FakeSyncIMAPClient`（脚本化响应）验证：首次插入、增量新增/删除、UIDVALIDITY 清空、事件序列。

- [ ] **Step 1: 写失败测试**

```swift
@Test func planner_diffsServerAndLocal() {
    #expect(SyncPlanner.diff(server: [UID(2), UID(3)], local: [UID(1), UID(2)]) == MailboxDiff(added: [UID(3)], removed: [UID(1)]))
}

@Test func sync_initialMailbox_insertsHeaders() async throws {
    let store: MailStore = try MailStore(accountID: UUID(), directory: tempDirectory())
    let client: FakeSyncIMAPClient = FakeSyncIMAPClient(status: .init(uidValidity: UIDValidity(1), uidNext: UID(3), highestModSeq: nil), uids: [UID(1), UID(2)])
    let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)
    try await sync.syncMailbox(Mailbox("INBOX", role: .inbox))
    #expect(try store.localUIDs(in: Mailbox("INBOX", role: .inbox)) == [UID(1), UID(2)])
}

@Test func sync_uidValidityChange_wipesMailbox() async throws { ... }
```

- [ ] **Step 2: 运行确认失败** — `swift test --package-path Core --filter MailSyncTests`。
- [ ] **Step 3: 实现** — 按接口实现；事件通过 `AsyncStream` continuation 广播（多个观察者用广播器或单消费者 `AsyncStream` + UI 层持有；实现时选单消费者并在测试中先取 events）。
- [ ] **Step 4: 运行通过** — Expected: PASS。
- [ ] **Step 5: 提交** — `git commit -m "Sync: sync mailbox metadata with diff planning"`

---

### Task 7: 多邮箱、旗标回退与独立连接

**Files:**
- Modify: `Core/Sources/Account/Sync/MailSync.swift`
- Modify: `Core/Sources/Account/Models/Account.swift`（`makeIMAPClient()`，不入共享池）
- Test: `Core/Tests/AccountTests/MailSyncTests.swift`、`Core/Tests/AccountTests/MailboxSelectionTests.swift`

**Interfaces:**
- Produces：
  - `Account.makeIMAPClient() async throws -> IMAPClient`：按账户 incoming server 与授权新建并连接，不复用 `Self.clients`
  - `enum SyncMailboxes { static func defaultSelection(_ mailboxes: [Mailbox]) -> [Mailbox] }`：排除 role `.trash`、`.junk`，保留 `.all`
  - `MailSync.sync(mailboxes:)`：顺序同步；无 CONDSTORE（`highestModSeq == nil`）时用 `fetchFlagList()`；CONDSTORE 则 `fetchFlags(changedSince:)`
- IMAPClient 遵循 `SyncIMAPClient`（Account 模块扩展，因为 IMAP 不依赖 Account）。

- [ ] **Step 1: 写失败测试**

```swift
@Test func defaultSelection_excludesTrashAndJunk_keepsAll() { ... }
@Test func sync_withoutCondstore_fetchesFullFlagList() async throws { ... }
@Test func sync_withCondstore_usesChangedSince() async throws { ... }
```

- [ ] **Step 2: 运行确认失败** — `swift test --package-path Core --filter 'MailSyncTests|MailboxSelectionTests'`。
- [ ] **Step 3: 实现**。
- [ ] **Step 4: 运行通过** — Expected: PASS。
- [ ] **Step 5: 提交** — `git commit -m "Sync: sync all mailboxes with a dedicated connection"`

---

### Task 8: POP3 全量同步

**Files:**
- Modify: `Core/Sources/Account/Sync/MailSync.swift`（POP3 分支）
- Create: `Core/Sources/Account/Sync/SyncPOP3Client.swift`
- Test: `Core/Tests/AccountTests/POP3SyncTests.swift`

**Interfaces:**
- Produces:
  ```swift
  public protocol SyncPOP3Client: Sendable {
      func list() async throws -> [(index: Int, size: Int)]
      func uidl() async throws -> [Int: String]
      func retrieve(_ index: Int) async throws -> String
  }
  ```
- POP3 语义：`UIDL` 作为 content key（无 Message-ID 时）；新增邮件 `RETR` 整封存 `.eml`；服务器已删除的 UIDL 删本地行；保留策略仍由 `Account.emails` 的 `POP3DeleteSequence` 负责（同步不删除服务器邮件）。

- [ ] **Step 1: 写失败测试** — `pop3Sync_downloadsNewMessages`、`pop3Sync_removesDeletedMessages`（Fake POP3 客户端）。
- [ ] **Step 2: 运行确认失败** — `swift test --package-path Core --filter POP3SyncTests`。
- [ ] **Step 3: 实现**。
- [ ] **Step 4: 运行通过** — Expected: PASS。
- [ ] **Step 5: 提交** — `git commit -m "Sync: download POP3 mail for offline use"`

---

### Task 9: Account 本地优先读取与本地搜索

**Files:**
- Modify: `Core/Sources/Account/Models/Account.swift`
- Test: `Core/Tests/AccountTests/AccountLocalReadTests.swift`

**Interfaces:**
- Produces:
  - `Account.mailStore: MailStore`（静态 `Mutex` 缓存，模式与 `mailboxCache` 相同）
  - `Account.email(_:)` 三级回退：`.eml` → `Email(rawMessage:)`；仅正文 → 构造 `Email`（附件空）；都没有 → 联网拉取并落盘（IMAP 用 `.complete` 的 `sections`；POP3 用 `RETR`）
  - `Account.searchLocal(_ query: String, in mailbox: Mailbox) -> [Email]`（同步、走 `MailStore.search`）
- 网络失败且无本地内容时保持现有抛错行为；UIDVALIDITY 不匹配仍抛错，不回退缓存。

- [ ] **Step 1: 写失败测试** — `localRead_returnsCachedRawMessage_withoutNetwork`、`localRead_bodyOnly_returnsTextWithoutAttachments`、`searchLocal_usesStoreIndex`。
- [ ] **Step 2: 运行确认失败** — `swift test --package-path Core --filter AccountLocalReadTests`。
- [ ] **Step 3: 实现**。
- [ ] **Step 4: 运行通过** — Expected: PASS。
- [ ] **Step 5: 提交** — `git commit -m "Sync: read mail from the local store first"`

---

### Task 10: 列表本地优先、同步接线与通知

**Files:**
- Modify: `Thunderbird/Thunderbird/EmailDisplay/EmailListView.swift`
- Create: `Thunderbird/Thunderbird/EmailDisplay/MailboxSyncModel.swift`
- Test: `Thunderbird/ThunderbirdTests/MailboxSyncModelTests.swift`

**Interfaces:**
- Produces:
  - `@MainActor @Observable final class MailboxSyncModel`：
    - `private(set) var emails: [Email]`
    - `private(set) var progress: (synced: Int, total: Int)?`
    - `private(set) var syncError: Error?`
    - `func load(mailbox: Mailbox, account: Account) async`（先读 store，再触发同步，完成后重载）
  - `EmailListView` 使用 model；同步进度显示在列表顶部，失败显示可重试横幅
  - `NewMailNotifier` 只在同步完成后调用：`observe(store 中的收件箱列表, account:, mailbox:)`；首次同步静默由 `NewMailTracker` 基线保证

- [ ] **Step 1: 写失败测试** — `model_firstSync_doesNotNotify`（tracker 基线）、`model_incrementalSync_notifiesNewMail`。
- [ ] **Step 2: 运行确认失败** — `xcodebuild test ... -only-testing:ThunderbirdTests/MailboxSyncModelTests`。
- [ ] **Step 3: 实现**。
- [ ] **Step 4: 运行通过** — Expected: `TEST SUCCEEDED`。
- [ ] **Step 5: 提交** — `git commit -m "Sync: load lists from the store and sync in the background"`

---

### Task 11: 设置页存储管理与账户删除清理

**Files:**
- Modify: `Thunderbird/Thunderbird/Settings/AccountPreferencesView.swift`
- Modify: `Core/Sources/Account/Managers/AccountManager.swift`
- Modify: 本地化 en / zh-Hans
- Test: `Core/Tests/AccountTests/AccountDeletionTests.swift`

**Interfaces:**
- Produces:
  - `AccountManager.delete(_:)` 删除 `Accounts/<id>` 整个目录（SQLite、Mail、MailboxCache、LocalMailStore）
  - 账户偏好页新增"离线邮件"区：已用空间（`ByteCountFormatter`）、"清除离线数据"按钮
  - 文案键：`offline_mail_heading`、`offline_storage_usage`、`clear_offline_data_button`、`clear_offline_data_confirm_title/message`

- [ ] **Step 1: 写失败测试** — `deleteAccount_removesAccountDirectory`。
- [ ] **Step 2: 运行确认失败**。
- [ ] **Step 3: 实现**。
- [ ] **Step 4: 运行通过** — Core + App 测试。
- [ ] **Step 5: 提交** — `git commit -m "Sync: manage offline storage and clean up on sign-out"`

---

### Task 12: 端到端验收与文档

**Files:**
- Modify: `ios/AlphaMail-iPhone-M8记录.md`（新增"全量离线同步"章节）或新建 `AlphaMail-iPhone-M9记录.md`
- Modify: `ios/ALPHAMAIL.md`
- Test: GreenMail + idb 手工验收

- [ ] **Step 1: 端到端验收** — 沿用 `.agents/skills/local-imap-sim`：
  - 种子：>30 天邮件（伪造 Date，正文含中文关键词）、30 天内带附件邮件、新邮件
  - 验证：首次同步后停服，打开历史邮件正文；打开 30 天内附件；>30 天附件显示"需联网"；离线搜索中文关键词；恢复服务器后新增/删除/旗标增量正确；首次同步无通知，增量同步有横幅
- [ ] **Step 2: 全量测试与格式** — 三条验证命令。
- [ ] **Step 3: 文档** — 记录完成项、验证日志、已知限制。
- [ ] **Step 4: 提交** — `git commit -m "Sync: verify and document full offline sync"`

---

## Self-Review

- **Spec coverage**：存储（Task 1–3）→ 搜索（Task 4）→ IMAP 能力（Task 5）→ 同步引擎（Task 6–8）→ 读取（Task 9）→ UI/通知（Task 10）→ 设置与清理（Task 11）→ 验收（Task 12）。
- **类型一致性**：`MailStore`、`ContentKey`、`SyncIMAPClient`、`SyncPOP3Client`、`MailSync`、`MailboxSyncModel` 只在首次定义的任务中声明，后续只引用。
- **Review Focus 对应**：UIDVALIDITY（Task 6/7）、通知基线（Task 10）、Gmail 去重（Task 3/7）、超 30 天离线读（Task 9）、连接隔离（Task 6/12）。
