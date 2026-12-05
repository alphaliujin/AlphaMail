# P1 收发主链路 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让 iOS 版具备与 macOS 版可比的日常收发能力：多账户/文件夹邮件列表、真实阅读页与消息操作、附件收发、草稿与已发送、POP3 最小本机存储。

**Architecture:** 协议能力补在 `Core`（IMAP SPECIAL-USE、APPEND、STORE/MOVE/COPY、MIME RFC 2231、本机存储），App 层只做选择模型与界面接线。IMAP 以服务器为事实来源；POP3 的已发送/草稿/已读/星标落在按账户隔离的文件式 `LocalMailStore`，后续可换成 SQLite。

**Tech Stack:** Swift 6、SwiftUI、SwiftNIO / swift-nio-imap / swift-nio-ssl、MIME、Xcode 27.2、iOS 18+、SwiftPM。

**Spec:** `ios/docs/superpowers/specs/2026-12-05-ios-macos-functional-alignment-design.md`

## Global Constraints

- 部署目标保持 iOS 18；不新增第三方依赖，`Package.resolved` 继续锁定 revision。
- 无后台收信/推送；只在启动、回到前台、下拉刷新时同步。
- IMAP 列表沿用整文件夹头部拉取；POP3 保持最新 50 封；分页不在 P1。
- 附件全内存构建：单文件上限 10 MB，总计上限 20 MB，超出给本地化错误。
- 角色文件夹：SPECIAL-USE 优先，英文名启发式回退；缺失时隐藏操作或按设计创建/本机回退。
- 新文件保留 MPL-2.0 文件头；注释只写非显然的原因。
- zh-Hans 与 en 的 `Localizable.strings` 键数保持一致。
- 提交信息用 `P1:` 前缀，每个任务一个可独立回滚的提交。

## Review Focus

- 部分收件人发送失败：不得保存“已发送”副本，必须列出失败地址。
- POP3 删除只在 `QUIT` 时提交：删除后立即 `QUIT` 并断开；`QUIT` 前断线允许邮件重现。
- 角色文件夹缺失或名称本地化：操作必须隐藏、创建或回退，不能静默失败。
- 中文附件名：发送与读取都必须保留「报告.pdf」，不能丢文件名。
- 附件超限：必须明确报错，不能崩溃或静默丢附件。
- 远程内容：默认不加载远程图片/样式，用户显式操作后才加载。

---

### Task 1: IMAP SPECIAL-USE 角色识别

**Files:**
- Modify: `Core/Sources/IMAP/Models/Capability.swift`
- Modify: `Core/Sources/IMAP/Commands/ListCommand.swift`
- Modify: `Core/Sources/Account/Models/Mailbox.swift:90-99`
- Test: `Core/Tests/IMAPTests/ListCommandTests.swift`
- Test: `Core/Tests/AccountTests/MailboxTests.swift`

**Interfaces:**
- Consumes: `IMAP.Mailbox.Attribute`（`NIOIMAPCore.MailboxInfo.Attribute`）
- Produces: `Capability.specialUse`；`[ReturnOption].standard` 含 `.specialUse`；`Mailbox.init` 从属性得到 `Mailbox.Role`

- [ ] **Step 1: 写失败测试**

在 `ListCommandTests` 增加：

```swift
@Test func filtered_keepsSpecialUse_whenServerAdvertisesIt() {
    let actual = [ReturnOption].standard.filtered([.listExtended, .specialUse])
    #expect(actual.contains(.specialUse))
}

@Test func list_sendsSpecialUseReturnOption_whenServerAdvertisesIt() throws {
    let command = ListCommand(options: .standard.filtered([.listExtended, .specialUse]), wildcard: .wildcard)
    #expect(try CommandExchange(command).sent() == "A01 LIST \"\" \"*\" RETURN (SPECIAL-USE)\r\n")
}
```

在 `MailboxTests` 增加：

```swift
@Test func init_usesSentAttributeForRole() {
    let mailbox = Mailbox((IMAP.Mailbox(attributes: ["\\Sent"], path: IMAP.Mailbox.Path(name: "Gesendet", pathSeparator: "/")), nil))
    #expect(mailbox.role == .sent)
}

@Test func init_usesTrashAttributeEvenWhenNameIsLocalized() {
    let mailbox = Mailbox((IMAP.Mailbox(attributes: ["\\Trash"], path: IMAP.Mailbox.Path(name: "垃圾桶", pathSeparator: "/")), nil))
    #expect(mailbox.role == .trash)
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path Core --filter ListCommandTests`
Expected: FAIL，`specialUse` 不存在或结果不含该选项。

- [ ] **Step 3: 实现**

- `Capability` 增加 `public static var specialUse: Self { Capability(.specialUse) }`。
- `[ReturnOption].standard` 追加 `.specialUse`；`filtered(_:)` 对 `.specialUse` 检查 `capabilities.contains(.specialUse)`。
- `Mailbox.init(_:id:)` 先用属性映射角色，再回退到 `path.suggestedRole`：

```swift
private static let specialUseRoles: [(MailboxInfo.Attribute, Mailbox.Role)] = [
    ("\\Sent", .sent), ("\\Drafts", .drafts), ("\\Trash", .trash),
    ("\\Archive", .archive), ("\\Junk", .junk), ("\\Inbox", .inbox)
]
```

`IMAP.Mailbox` 的 `attributes` 是 `[Attribute]`，用 `==` 比较即可（大小写不敏感）。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift test --package-path Core --filter ListCommandTests`
Run: `swift test --package-path Core --filter MailboxTests`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Core/Sources/IMAP/Models/Capability.swift Core/Sources/IMAP/Commands/ListCommand.swift Core/Sources/Account/Models/Mailbox.swift Core/Tests/IMAPTests/ListCommandTests.swift Core/Tests/AccountTests/MailboxTests.swift
git commit -m "P1: detect IMAP special-use mailbox roles"
```

---

### Task 2: IMAP 消息操作（STORE / COPY / MOVE）

**Files:**
- Modify: `Core/Sources/IMAP/IMAPClient.swift`（在 `fetch` 之后新增方法）
- Modify: `Core/Sources/Account/Models/Account.swift`（新增消息操作 extension）
- Test: `Core/Tests/IMAPTests/StoreCopyMoveCommandTests.swift`（新建）
- Test: `Core/Tests/AccountTests/AccountMailboxRoleTests.swift`（新建）

**Interfaces:**
- Produces:
  - `IMAPClient.store(flags: [NIOIMAPCore.Flag], add: Bool, uid: UID, in mailbox: MailboxName) async throws`
  - `IMAPClient.copy(uid: UID, to mailbox: MailboxName) async throws`
  - `IMAPClient.move(uid: UID, to mailbox: MailboxName) async throws`
  - `Account.setRead(_ read: Bool, on email: Email) async throws`
  - `Account.setFlagged(_ flagged: Bool, on email: Email) async throws`
  - `Account.move(_ email: Email, to mailbox: Mailbox) async throws`
  - `Account.delete(_ email: Email) async throws`
  - `Account.archive(_ email: Email) async throws`
  - `Account.mailbox(for role: Mailbox.Role) async throws -> Mailbox?`

- [ ] **Step 1: 写失败测试**

```swift
@Test func uidStore_sendsAddFlags() throws {
    let command = UIDStoreCommand(UIDSet(7), data: .add([.seen]))
    #expect(try CommandExchange(command, tag: "A02").sent() == "A02 UID STORE 7 +FLAGS (\\Seen)\r\n")
}

@Test func uidMove_sendsMove() throws {
    let command = UIDMoveCommand(UIDSet(7), to: "Archive")
    #expect(try CommandExchange(command, tag: "A03").sent() == "A03 UID MOVE 7 \"Archive\"\r\n")
}
```

`AccountMailboxRoleTests` 用 `Mailbox` 数组验证选择逻辑：

```swift
@Test func roleLookup_prefersSpecialUseRole() {
    let mailboxes = [Mailbox("Gesendet", role: .sent), Mailbox("Sent Items")]
    #expect(mailboxes.first(where: { $0.role == .sent })?.name == "Gesendet")
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path Core --filter StoreCopyMoveCommandTests`
Expected: FAIL，找不到 `UIDStoreCommand` 的公开测试入口或命令输出不符。

- [ ] **Step 3: 实现**

- `IMAPClient` 的三个方法先 `select(mailbox:)`，再分别执行既有 `UIDStoreCommand` / `UIDCopyCommand` / `UIDMoveCommand`。
- `Account` 的操作先取 `imapClient`，再按 `email.mailboxName` 选择邮箱，最后执行：
  - `setRead`：`STORE (+|-)FLAGS (\Seen)`
  - `setFlagged`：`STORE (+|-)FLAGS (\Flagged)`
  - `move`：`UID MOVE`
  - `delete`：有 Trash 角色则移动；否则 `STORE \Deleted` + `expunge()`
  - `archive`：有 Archive 角色则移动；否则抛 `IMAPError.capabilityNotSupported("ARCHIVE")`
- POP3 分支：`setRead`/`setFlagged` 留给 Task 7；`move`/`archive` 抛 `POP3Error.unsupported`。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift test --package-path Core --filter StoreCopyMoveCommandTests`
Run: `swift test --package-path Core --filter AccountMailboxRoleTests`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Core/Sources/IMAP/IMAPClient.swift Core/Sources/Account/Models/Account.swift Core/Tests/IMAPTests/StoreCopyMoveCommandTests.swift Core/Tests/AccountTests/AccountMailboxRoleTests.swift
git commit -m "P1: add IMAP message actions"
```

---

### Task 3: IMAP APPEND 流式命令

**Files:**
- Modify: `Core/Sources/IMAP/IMAPClient.swift`
- Test: `Core/Tests/IMAPTests/AppendCommandTests.swift`（新建）
- Test helper: `Core/Tests/IMAPTests/AppendExchange.swift`（新建）

**Interfaces:**
- Produces:
  - `IMAPClient.append(_ message: Data, to mailbox: MailboxName, flags: [NIOIMAPCore.Flag] = [], date: Date = Date()) async throws`
  - `Account.append(_ message: Data, to mailbox: Mailbox, flags: [Flag] = []) async throws`

- [ ] **Step 1: 写失败测试**

`AppendExchange` 在 `EmbeddedChannel` 上按 `IMAPClientHandler` 的流式发送顺序写 `AppendCommand`，并允许脚本化 continuation 与 tagged 应答。测试：

```swift
@Test func append_sendsStartAndWaitsForContinuation() throws {
    let exchange = try AppendExchange(mailbox: "Sent", flags: [], date: Date(timeIntervalSince1970: 0))
    #expect(try exchange.sent() == "A01 APPEND \"Sent\" () \"01-Jan-1970 00:00:00 +0000\"\r\n")
    try exchange.receive("+ Ready")
    try exchange.send(Data("Hello".utf8))
    try exchange.receive("A01 OK APPEND completed")
    #expect(exchange.error == nil)
}

@Test func append_sendsMessageBytesAfterContinuationOnly() throws {
    let exchange = try AppendExchange(mailbox: "Drafts", flags: [.draft], date: Date(timeIntervalSince1970: 0))
    try exchange.receive("+ Ready")
    try exchange.send(Data("Hello".utf8))
    #expect(try exchange.sent().contains("Hello"))
    try exchange.receive("A01 OK APPEND completed")
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path Core --filter AppendCommandTests`
Expected: FAIL，`AppendExchange` 或 `append` 不存在。

- [ ] **Step 3: 实现**

- 在 `IMAPClient` 增加独立的流式发送路径：加 `IMAPClientHandler`、写 `.part(.append(.start(...)))`、等 continuation 后写 `.beginMessage` + `.messageBytes` + `.endMessage` + `.finish`，最后等 tagged OK。
- 生成 `AppendMessage` 时使用 `flags` 与 `date`；消息字节原样发送。
- 命令标签沿用现有 `UUID().uuidString(1)` 方案；超时沿用 60 秒。
- `Account.append` 先 `select(mailbox:)` 再调用客户端方法。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift test --package-path Core --filter AppendCommandTests`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Core/Sources/IMAP/IMAPClient.swift Core/Tests/IMAPTests/AppendCommandTests.swift Core/Tests/IMAPTests/AppendExchange.swift
git commit -m "P1: add IMAP APPEND"
```

---

### Task 4: MIME RFC 2231 文件名

**Files:**
- Modify: `Core/Sources/MIME/Models/ContentDisposition.swift`
- Test: `Core/Tests/MIMETests/ContentDispositionTests.swift`

**Interfaces:**
- Produces: `ContentDisposition.File.filename` 正确解析/编码 `filename*=UTF-8''...`

- [ ] **Step 1: 写失败测试**

```swift
@Test func file_decodesRFC2231Filename() {
    let file = ContentDisposition.File("attachment; filename*=UTF-8''%E6%8A%A5%E5%91%8A.pdf")
    #expect(file.filename == "报告.pdf")
}

@Test func file_encodesNonASCIIFilenameWithRFC2231() {
    let file = ContentDisposition.File(filename: "报告.pdf")
    #expect(file.rawValue.contains("filename*=UTF-8''%E6%8A%A5%E5%91%8A.pdf"))
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path Core --filter ContentDispositionTests`
Expected: FAIL，中文文件名被丢弃。

- [ ] **Step 3: 实现**

- 解析：先读 `filename*`，按 `charset'lang'value` 拆出 charset 与百分号编码值；UTF-8 时百分号解码，其他 charset 回退 `filename`。
- 编码：ASCII 文件名继续写 `filename="..."`；非 ASCII 写 `filename*=UTF-8''` + 百分号编码。
- 保留现有对引号、分号、空值的防护。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift test --package-path Core --filter ContentDispositionTests`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Core/Sources/MIME/Models/ContentDisposition.swift Core/Tests/MIMETests/ContentDispositionTests.swift
git commit -m "P1: support RFC 2231 attachment filenames"
```

---

### Task 5: 写信附件与 multipart/mixed

**Files:**
- Create: `Thunderbird/Thunderbird/ComposeView/ComposeAttachment.swift`
- Modify: `Thunderbird/Thunderbird/ComposeView/ComposeDraft.swift`
- Test: `Thunderbird/ThunderbirdTests/ComposeDraftTests.swift`

**Interfaces:**
- Consumes: Task 4 的 `ContentDisposition.File`
- Produces:
  - `struct ComposeAttachment { let filename: String; let contentType: MIME.ContentType; let data: Data }`
  - `ComposeDraft.attachments: [ComposeAttachment]`
  - `ComposeDraft.outgoingEmail(account:)` 生成 multipart/mixed

- [ ] **Step 1: 写失败测试**

```swift
@Test func outgoingEmail_buildsMultipartMixedWithAttachment() throws {
    var draft = ComposeDraft()
    draft.to = ["you@example.com"]
    draft.subject = "附件"
    draft.body = "见附件"
    draft.attachments = [ComposeAttachment(filename: "报告.pdf", contentType: .applicationPDF, data: Data("PDF".utf8))]
    let email = try draft.outgoingEmail(account: Account("me@example.com"))
    #expect(email.body.contentType.isMultipart)
    #expect(email.body.rawValue.contains("报告.pdf"))
}

@Test func outgoingEmail_rejectsAttachmentOverLimit() {
    var draft = ComposeDraft()
    draft.to = ["you@example.com"]
    draft.attachments = [ComposeAttachment(filename: "big.bin", contentType: .applicationOctetStream, data: Data(count: 10 * 1024 * 1024 + 1))]
    #expect(throws: ComposeDraftError.attachmentTooLarge) { try draft.outgoingEmail(account: Account("me@example.com")) }
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `xcodebuild test -workspace Thunderbird.xcworkspace -scheme Thunderbird -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:ThunderbirdTests/ComposeDraftTests`
Expected: FAIL，`attachments` 不存在。

- [ ] **Step 3: 实现**

- `ComposeAttachment` 提供 `String` → `MIME.ContentType` 映射（`application/pdf`、`image/*`、`text/plain`，未知用 `application/octet-stream`）。
- `ComposeDraft` 增加 `attachments` 与 `attachmentLimitBytes = 10 * 1024 * 1024`、`totalLimitBytes = 20 * 1024 * 1024`。
- 无附件保持现有单 part；有附件时：

```swift
let text = Part(data: Data(body.utf8).base64EncodedData(options: .lineLength76Characters),
                contentTransferEncoding: .base64, contentType: .text(.plain, .utf8))
let parts = [text] + attachments.map { attachment in
    Part(data: attachment.data.base64EncodedData(options: .lineLength76Characters),
         contentTransferEncoding: .base64,
         contentType: attachment.contentType,
         contentDisposition: .attachment(ContentDisposition.File(filename: attachment.filename, size: attachment.data.count)))
}
return OutgoingEmail(..., body: try Body(part: try Part(parts: parts)))
```

- `ComposeDraftError` 增加 `.attachmentTooLarge` 与本地化文案 key `compose_error_attachment_too_large`。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2。
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Thunderbird/Thunderbird/ComposeView/ComposeAttachment.swift Thunderbird/Thunderbird/ComposeView/ComposeDraft.swift Thunderbird/ThunderbirdTests/ComposeDraftTests.swift
git commit -m "P1: compose attachments as multipart"
```

---

### Task 6: 本机邮件存储

**Files:**
- Create: `Core/Sources/Account/Local/LocalMailStore.swift`
- Create: `Core/Sources/Account/Local/LocalMailboxKind.swift`
- Test: `Core/Tests/AccountTests/LocalMailStoreTests.swift`

**Interfaces:**
- Produces:
  - `enum LocalMailboxKind: String { case sent, drafts }`
  - `struct LocalMessage: Identifiable { let id: String; let kind: LocalMailboxKind; let date: Date; let subject: String; let recipients: [String] }`
  - `actor LocalMailStore`：
    - `init(accountID: UUID, directory: URL? = nil)`
    - `func save(_ data: Data, kind: LocalMailboxKind, subject: String, recipients: [String], date: Date) throws -> LocalMessage`
    - `func messages(_ kind: LocalMailboxKind) throws -> [LocalMessage]`
    - `func message(_ id: String, kind: LocalMailboxKind) throws -> Data`
    - `func delete(_ id: String, kind: LocalMailboxKind) throws`
    - `func flags(for uid: String) -> (read: Bool, flagged: Bool)`
    - `func setRead(_ read: Bool, uid: String) throws`
    - `func setFlagged(_ flagged: Bool, uid: String) throws`

- [ ] **Step 1: 写失败测试**

```swift
@Test func saveSent_persistsAndLists() async throws {
    let store = LocalMailStore(accountID: UUID(), directory: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString))
    let message = try await store.save(Data("raw".utf8), kind: .sent, subject: "你好", recipients: ["a@example.com"], date: Date(timeIntervalSince1970: 0))
    #expect(try await store.messages(.sent).map(\.id) == [message.id])
}

@Test func flags_persistAcrossInstances() async throws {
    let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
    let accountID = UUID()
    let first = LocalMailStore(accountID: accountID, directory: directory)
    try await first.setRead(true, uid: "uid-1")
    let second = LocalMailStore(accountID: accountID, directory: directory)
    #expect(await second.flags(for: "uid-1").read)
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path Core --filter LocalMailStoreTests`
Expected: FAIL，类型不存在。

- [ ] **Step 3: 实现**

- 目录结构：`<directory ?? Application Support/AlphaMail/Accounts/<accountID>>/sent|drafts/`；每封 `<id>.eml`，索引 `sent.json` / `drafts.json`；`flags.json`。
- `id` 用 UUID；写入用 `Data.write(to:options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])`。
- 所有读写串行在 actor 内；损坏索引时返回空并保留文件，不崩溃。
- 不记录正文到日志。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift test --package-path Core --filter LocalMailStoreTests`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Core/Sources/Account/Local/LocalMailStore.swift Core/Sources/Account/Local/LocalMailboxKind.swift Core/Tests/AccountTests/LocalMailStoreTests.swift
git commit -m "P1: add local mail store"
```

---

### Task 7: POP3 本机状态与删除提交

**Files:**
- Modify: `Core/Sources/Account/Models/Account.swift`
- Modify: `Core/Sources/POP3/POP3Client.swift`（如需暴露删除序列）
- Create: `Core/Sources/POP3/POP3DeleteSequence.swift`
- Test: `Core/Tests/AccountTests/POP3LocalStateTests.swift`（新建）
- Test: `Core/Tests/POP3Tests/POP3DeleteSequenceTests.swift`（新建）

**Interfaces:**
- Consumes: Task 6 的 `LocalMailStore`
- Produces:
  - `protocol POP3Deleting { func delete(_ index: Int) async throws; func quit() async throws; func disconnect() }`；`POP3Client` 遵循
  - `POP3DeleteSequence.run(_ client: some POP3Deleting, index: Int) async throws`（delete → quit → disconnect）
  - `Account.localStore: LocalMailStore`（按账户 ID 懒加载）
  - `Account.setRead(_ read: Bool, on email: Email)` / `setFlagged` 的 POP3 分支写本机状态
  - `Account.emails(in:)` 的 POP3 分支把本机已读/星标合入 `Email.flags`

- [ ] **Step 1: 写失败测试**

```swift
@Test func deleteSequence_quitsAndDisconnects() async throws {
    final class Fake: POP3Deleting { var calls: [String] = []; func delete(_ i: Int) async throws { calls.append("delete") }; func quit() async throws { calls.append("quit") }; func disconnect() { calls.append("disconnect") } }
    let fake = Fake()
    try await POP3DeleteSequence.run(fake, index: 3)
    #expect(fake.calls == ["delete", "quit", "disconnect"])
}

@Test func pop3Flags_persistInLocalStore() async throws {
    let account = Account("me@example.com")
    account.servers = [Server(.pop3, connectionSecurity: .tls, authenticationType: .password, username: "me", hostname: "pop3.example.com", port: 995)]
    try await account.setRead(true, on: Email(id: "uid-1"))
    #expect(await account.localStore.flags(for: "uid-1").read)
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path Core --filter POP3DeleteSequenceTests`
Run: `swift test --package-path Core --filter POP3LocalStateTests`
Expected: FAIL，序列与 `localStore` 不存在。

- [ ] **Step 3: 实现**

- `Account` 增加 `nonisolated(unsafe) private static var localStores` 或按需构造的 `localStore`（按账户 ID）；测试用 `Account.localStore` 可注入目录的方式见 Step 1（用临时目录通过 `Account` 内部注入点，或把存储作为 `Account` 初始化参数；优先给 `Account` 增加 `var localStore: LocalMailStore` 存储属性，默认按 ID 构造）。
- POP3 的 `emails(in:)` 读取 `LocalMailStore.flags`，给每封 `Email` 增删 `.seen` / `.flagged`。
- `delete` 的 POP3 分支：UIDL 找到 index → `POP3DeleteSequence.run` → 从本机状态清理该 UIDL。
- IMAP 分支不受影响。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2。
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Core/Sources/Account/Models/Account.swift Core/Sources/POP3/POP3DeleteSequence.swift Core/Sources/POP3/POP3Client.swift Core/Tests/AccountTests/POP3LocalStateTests.swift Core/Tests/POP3Tests/POP3DeleteSequenceTests.swift
git commit -m "P1: persist POP3 read state and commit deletes"
```

---

### Task 8: 账户/文件夹选择与邮件列表

**Files:**
- Create: `Thunderbird/Thunderbird/AccountList/MailboxSelection.swift`
- Modify: `Thunderbird/Thunderbird/EmailDisplay/EmailListView.swift`
- Modify: `Thunderbird/Thunderbird/AccountList/DrawerView.swift`
- Modify: `Thunderbird/Thunderbird/AccountList/AccountFolderDisclosureView.swift`
- Modify: `Thunderbird/Thunderbird/AccountList/MailboxDropdownRowView.swift`
- Modify: `Thunderbird/Thunderbird/ContentView.swift`
- Test: `Thunderbird/ThunderbirdTests/MailboxSelectionTests.swift`

**Interfaces:**
- Consumes: `AccountManager`、`MailboxManager.emails(in:)`
- Produces:
  - `@Observable final class MailboxSelection { var accountID: UUID?; var mailbox: Mailbox?; func initial(accounts: [Account]) }`
  - `EmailListView(selection: MailboxSelection)`；抽屉叶子行调用 `selection.select(account:mailbox:)`

- [ ] **Step 1: 写失败测试**

```swift
@Test func initialSelection_usesFirstAccountInbox() {
    let accounts = [Account("a@example.com"), Account("b@example.com")]
    let selection = MailboxSelection()
    selection.initial(accounts: accounts)
    #expect(selection.accountID == accounts[0].id)
    #expect(selection.mailbox?.role == .inbox)
}

@Test func selectFolder_changesMailbox() {
    let selection = MailboxSelection()
    let mailbox = Mailbox("Archive", role: .archive)
    selection.select(accountID: UUID(), mailbox: mailbox)
    #expect(selection.mailbox == mailbox)
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `xcodebuild test -workspace Thunderbird.xcworkspace -scheme Thunderbird -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:ThunderbirdTests/MailboxSelectionTests`
Expected: FAIL，类型不存在。

- [ ] **Step 3: 实现**

- `EmailListView` 改为 `init(selection:)`，`refresh()` 根据 `selection` 找账户与邮箱，调用 `account.emails(in: mailbox)`；无选中项时回退第一个账户 INBOX。
- `DrawerView`/`AccountFolderDisclosureView` 把账户 ID 与 `Mailbox` 传给叶子行；叶子行点击调用 `selection.select` 并 `showDrawer = false`。
- 列表标题用文件夹名；真实账户下空列表显示空态，不显示 `TempEmail.sampleData`。
- `ContentView` 持有 `MailboxSelection` 并注入。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2。
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Thunderbird/Thunderbird/AccountList/MailboxSelection.swift Thunderbird/Thunderbird/EmailDisplay/EmailListView.swift Thunderbird/Thunderbird/AccountList/DrawerView.swift Thunderbird/Thunderbird/AccountList/AccountFolderDisclosureView.swift Thunderbird/Thunderbird/AccountList/MailboxDropdownRowView.swift Thunderbird/Thunderbird/ContentView.swift Thunderbird/ThunderbirdTests/MailboxSelectionTests.swift
git commit -m "P1: select account mailbox in list"
```

---

### Task 9: 真实阅读页与消息操作

**Files:**
- Modify: `Thunderbird/Thunderbird/EmailDisplay/ReadEmailView.swift`
- Create: `Thunderbird/Thunderbird/EmailDisplay/EmailActionAvailability.swift`
- Modify: `Thunderbird/Thunderbird/EmailDisplay/EmailListView.swift`（滑动操作）
- Test: `Thunderbird/ThunderbirdTests/EmailActionAvailabilityTests.swift`

**Interfaces:**
- Consumes: Task 2 的 `Account.setRead` / `setFlagged` / `move` / `delete` / `archive`
- Produces: `EmailActionAvailability(protocol:roles:)` 决定动作是否可用；阅读页工具栏调用账户操作

- [ ] **Step 1: 写失败测试**

```swift
@Test func availability_hidesArchiveWithoutRole() {
    let availability = EmailActionAvailability(protocol: .imap, roles: [.inbox, .trash])
    #expect(!availability.canArchive)
    #expect(availability.canDelete)
}

@Test func availability_hidesMoveForPOP3() {
    let availability = EmailActionAvailability(protocol: .pop3, roles: [.inbox])
    #expect(!availability.canMove)
    #expect(!availability.canArchive)
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `xcodebuild test ... -only-testing:ThunderbirdTests/EmailActionAvailabilityTests`
Expected: FAIL。

- [ ] **Step 3: 实现**

- 阅读页真实 `Email` 分支显示：主题、发件人、收件人/抄送、日期、HTML 正文、附件区、底部工具栏（已读/星标/归档/删除/移动）。
- 打开即 `setRead(true)`；列表行用 `swipeActions` 提供删除/星标/已读。
- 操作成功更新列表；失败回滚并走现有错误弹窗。
- 移动目标用账户文件夹列表选择。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2。
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Thunderbird/Thunderbird/EmailDisplay/ReadEmailView.swift Thunderbird/Thunderbird/EmailDisplay/EmailActionAvailability.swift Thunderbird/Thunderbird/EmailDisplay/EmailListView.swift Thunderbird/ThunderbirdTests/EmailActionAvailabilityTests.swift
git commit -m "P1: real message reader and actions"
```

---

### Task 10: 附件读取与预览

**Files:**
- Create: `Thunderbird/Thunderbird/EmailDisplay/AttachmentRowView.swift`
- Modify: `Thunderbird/Thunderbird/EmailDisplay/ReadEmailView.swift`
- Test: `Thunderbird/ThunderbirdTests/AttachmentRowTests.swift`

**Interfaces:**
- Consumes: `EmailBody.attachments`、Task 4 的文件名解析
- Produces: `AttachmentRowView`（文件名、大小、类型图标）与临时文件分享/预览

- [ ] **Step 1: 写失败测试**

```swift
@Test func attachmentInfo_usesFilenameAndSize() {
    let attachment = EmailAttachment(data: Data(count: 1024), contentType: .applicationPDF,
                                     contentDisposition: .attachment(.init(filename: "报告.pdf", size: 1024)))
    #expect(AttachmentInfo(attachment).filename == "报告.pdf")
    #expect(AttachmentInfo(attachment).sizeText.contains("1"))
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `xcodebuild test ... -only-testing:ThunderbirdTests/AttachmentRowTests`
Expected: FAIL。

- [ ] **Step 3: 实现**

- 过滤 `contentDisposition` 为 `.attachment` 的条目，显示列表；点击写临时文件，使用 `ShareLink` 与 QuickLook 预览。
- 分享/预览结束后删除临时文件。
- inline 附件继续由 HTML 内联显示，不重复列出。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2。
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Thunderbird/Thunderbird/EmailDisplay/AttachmentRowView.swift Thunderbird/Thunderbird/EmailDisplay/ReadEmailView.swift Thunderbird/ThunderbirdTests/AttachmentRowTests.swift
git commit -m "P1: read and share attachments"
```

---

### Task 11: 发送副本、草稿与继续编辑

**Files:**
- Modify: `Core/Sources/SMTP/Models/Email.swift`（增加 `rawMessage`）
- Modify: `Core/Sources/SMTP/Handlers/RequestEncoder.swift`（复用 `rawMessage`）
- Modify: `Core/Sources/Account/Models/Account.swift`（`saveSentCopy`、`saveDraft`、`deleteDraft`）
- Modify: `Thunderbird/Thunderbird/ComposeView/ComposeDraft.swift`（从 `Email` 初始化、草稿标识）
- Modify: `Thunderbird/Thunderbird/ComposeView/ComposeView.swift`
- Test: `Core/Tests/SMTPTests/EmailRawMessageTests.swift`
- Test: `Thunderbird/ThunderbirdTests/ComposeDraftTests.swift`

**Interfaces:**
- Produces:
  - `SMTP.Email.rawMessage: Data`（头部 + 正文，RFC 5322 格式，不含 SMTP 点转义）
  - `Account.saveSentCopy(_ rawMessage: Data, metadata: LocalMessageMetadata) async throws`
  - `Account.saveDraft(_ rawMessage: Data, replacing: UID?) async throws -> UID?`
  - `ComposeDraft.init(email: Email)` 预填正文/附件；`draftMessageID: String?`

- [ ] **Step 1: 写失败测试**

```swift
@Test func rawMessage_includesHeadersAndBody() throws {
    let email = Email(sender: "me@example.com", recipients: ["you@example.com"], subject: "你好",
                      body: try Body(part: Part(data: Data("正文".utf8).base64EncodedData(), contentTransferEncoding: .base64, contentType: .text(.plain, .utf8))))
    let raw = String(decoding: email.rawMessage, as: UTF8.self)
    #expect(raw.contains("Subject: =?UTF-8?B?5L2g5aW9?="))
    #expect(raw.contains("MIME-Version: 1.0"))
}
```

`ComposeDraftTests` 增加草稿预填与发送副本调用顺序（用 fake `Account` 或提取 `ComposeSendPlan` 纯逻辑）。

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path Core --filter EmailRawMessageTests`
Run: `xcodebuild test ... -only-testing:ThunderbirdTests/ComposeDraftTests`
Expected: FAIL。

- [ ] **Step 3: 实现**

- `SMTP.Email.rawMessage` 输出现有 `RequestEncoder` 使用的头部（From/To/Cc/Date/Message-ID/Subject/MIME-Version + body），`RequestEncoder` 改为调用它再做点转义，避免两套格式。
- `Account.saveSentCopy`：IMAP 找 Sent 角色，缺失则创建 `Sent`，再 `APPEND` 带 `\Seen`；失败或 POP3 写入 `LocalMailStore(.sent)`。
- `Account.saveDraft`：IMAP 找 Drafts 角色，缺失创建，`APPEND` 带 `\Draft`；有旧 UID 时删除旧草稿；失败或 POP3 写本机。
- `ComposeView`：发送成功后调用 `saveSentCopy`；工具栏“保存草稿”；离开时提示；从草稿打开时预填并在发送后删除原草稿。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2。
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Core/Sources/SMTP/Models/Email.swift Core/Sources/SMTP/Handlers/RequestEncoder.swift Core/Sources/Account/Models/Account.swift Thunderbird/Thunderbird/ComposeView/ComposeDraft.swift Thunderbird/Thunderbird/ComposeView/ComposeView.swift Core/Tests/SMTPTests/EmailRawMessageTests.swift Thunderbird/ThunderbirdTests/ComposeDraftTests.swift
git commit -m "P1: save sent copies and drafts"
```

---

### Task 12: POP3 本机已发送/草稿入口

**Files:**
- Modify: `Core/Sources/Account/Models/Account.swift`（`mailboxes`、`emails(inMailbox:)`、`email(_:)` 的 POP3 分支）
- Modify: `Thunderbird/Thunderbird/AccountList/DrawerView.swift`（显示合成文件夹）
- Test: `Core/Tests/AccountTests/POP3LocalMailboxTests.swift`

**Interfaces:**
- Consumes: Task 6/7 的 `LocalMailStore`
- Produces: POP3 账户的 `mailboxes()` 返回 `INBOX` + `local:sent` + `local:drafts`；`emails(inMailbox:)` 对 `local:*` 从本机存储读取

- [ ] **Step 1: 写失败测试**

```swift
@Test func pop3Mailboxes_includeLocalSentAndDrafts() async throws {
    let account = Account("me@example.com")
    account.servers = [Server(.pop3, connectionSecurity: .tls, authenticationType: .password, username: "me", hostname: "pop3.example.com", port: 995)]
    let names = try await account.mailboxes().map(\.name)
    #expect(names.contains("已发送"))
    #expect(names.contains("草稿"))
}

@Test func pop3LocalMailbox_listsStoredSent() async throws {
    // 通过 account.localStore 预存一封，再断言 emails(inMailbox: local:sent) 返回它
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path Core --filter POP3LocalMailboxTests`
Expected: FAIL。

- [ ] **Step 3: 实现**

- `Account.mailboxes()` POP3 分支：`INBOX` + 合成 `Mailbox("已发送", role: .sent, id: "local:sent")` + `Mailbox("草稿", role: .drafts, id: "local:drafts")`（名称用本地化字符串）。
- `emails(inMailbox:)` 对 `local:sent`/`local:drafts` 读本机索引并构造 `Email`（正文来自 `.eml`）。
- `email(_:)` 对 `local:` ID 从本机读取；删除草稿/已发送从本机存储删除。
- 抽屉沿用现有文件夹树渲染；本机文件夹与服务器文件夹同样可点击。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2。
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Core/Sources/Account/Models/Account.swift Thunderbird/Thunderbird/AccountList/DrawerView.swift Core/Tests/AccountTests/POP3LocalMailboxTests.swift
git commit -m "P1: show local sent and drafts for POP3"
```

---

### Task 13: 远程内容拦截与链接处理

**Files:**
- Create: `Thunderbird/Thunderbird/EmailDisplay/EmailHTML.swift`
- Modify: `Thunderbird/Thunderbird/EmailDisplay/ReadEmailView.swift`
- Test: `Thunderbird/ThunderbirdTests/EmailHTMLTests.swift`

**Interfaces:**
- Produces: `EmailHTML.document(_ html: String, allowRemote: Bool) -> String`；阅读页“显示远程内容”按钮

- [ ] **Step 1: 写失败测试**

```swift
@Test func document_blocksRemoteByDefault() {
    let html = EmailHTML.document("<p>x</p><img src=\"https://example.com/a.png\">", allowRemote: false)
    #expect(html.contains("Content-Security-Policy"))
    #expect(!html.contains("https://example.com/a.png"))
}

@Test func document_allowsRemoteWhenRequested() {
    let html = EmailHTML.document("<img src=\"https://example.com/a.png\">", allowRemote: true)
    #expect(html.contains("https://example.com/a.png"))
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `xcodebuild test ... -only-testing:ThunderbirdTests/EmailHTMLTests`
Expected: FAIL。

- [ ] **Step 3: 实现**

- `EmailHTML.document` 包裹原 HTML，注入 `<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; font-src data:">`；`allowRemote` 时去掉 CSP。
- `WKWebView` 设置 `navigationDelegate`，非 `about:blank`/`data:` 的导航交给 `openURL` 并取消。
- 阅读页顶部显示“显示远程内容”按钮，点击后重新加载。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2。
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Thunderbird/Thunderbird/EmailDisplay/EmailHTML.swift Thunderbird/Thunderbird/EmailDisplay/ReadEmailView.swift Thunderbird/ThunderbirdTests/EmailHTMLTests.swift
git commit -m "P1: block remote content by default"
```

---

### Task 14: 本地化、验证与文档

**Files:**
- Modify: `Thunderbird/Thunderbird/Localization/en.lproj/Localizable.strings`
- Modify: `Thunderbird/Thunderbird/Localization/zh-Hans.lproj/Localizable.strings`
- Modify: `ios/ALPHAMAIL.md`
- Create: `ios/AlphaMail-iPhone-M6记录.md`
- Test: 全量 Core 与 App 测试；模拟器验收。

- [ ] **Step 1: 补齐文案**

为新增界面加 en/zh-Hans 键：文件夹操作、附件错误、草稿/已发送、远程内容、POP3 本机文件夹、删除提示。两边键数一致。

- [ ] **Step 2: 运行格式与单元测试**

```bash
swift format lint --recursive Core/Sources Thunderbird/Thunderbird
swift test --package-path Core
xcodebuild test -workspace Thunderbird.xcworkspace -scheme Thunderbird -destination 'platform=iOS Simulator,name=iPhone 17'
```

Expected: 格式通过；Core 与 App 测试 `TEST SUCCEEDED`（上游已知 issue 除外）。

- [ ] **Step 3: 模拟器验收**

用 `local-imap-sim` 起 GreenMail，注册 `alice@localhost`；按设计文档第 7 节 1–11 条逐项操作并截图。用 `validate-ac` 复核关键项。

- [ ] **Step 4: 真机与 POP3 验收**

在真机用绿盟外网 POP3 账号验证收/发/删除/已发送/草稿；内网 VPN 环境验证 POP3 995 + SMTP 25。记录结果。

- [ ] **Step 5: 更新文档并提交**

在 `ALPHAMAIL.md` 增加 P1 说明；新建 M6 记录（完成项、验证日志、已知限制）。提交：

```bash
git add Thunderbird/Thunderbird/Localization/en.lproj/Localizable.strings Thunderbird/Thunderbird/Localization/zh-Hans.lproj/Localizable.strings ios/ALPHAMAIL.md ios/AlphaMail-iPhone-M6记录.md
git commit -m "P1: localize, verify, and document mail core"
```

---

## Self-Review

- **Spec coverage:** 设计文档 5.2→Task 8/12；5.3→Task 1/2/9；5.4→Task 4/5/10；5.5→Task 3/11；5.6→Task 6/7/12；5.7→Task 13；7→Task 14。§6 非目标未安排任务，符合预期。
- **Type consistency:** `LocalMailStore`、`MailboxSelection`、`ComposeAttachment`、`EmailActionAvailability` 在首次定义的任务中给出签名，后续任务只引用。
- **Review Focus:** 部分发送失败→Task 11；POP3 删除提交→Task 7；角色缺失→Task 1/2/11；中文附件名→Task 4/5/10；附件上限→Task 5；远程内容→Task 13。
- **Proportion:** 计划按任务给签名与断言，未展开完整实现体；UI 细节留给实现者按现有 SwiftUI 模式决定。
