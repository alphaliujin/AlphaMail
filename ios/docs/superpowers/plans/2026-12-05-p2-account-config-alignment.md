# P2 账户与配置对齐 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在 P1 收发主链路上补齐 macOS 版的账户与配置能力：多域名服务商、POP3 保留策略、收件密码可选不保存、前台自动刷新、富文本与签名，以及 Gmail/微软 OAuth（客户端注册允许时）。

**Architecture:** 账户模型继续以 `Account` 的 Codable 字段表达配置，新增字段一律可选以兼容已有 `Accounts.json`；POP3 保留策略复用现有 `DeletePolicy`，以本机首次见到 UIDL 的时间计算过期邮件，删除仍通过 `DELE` → `QUIT` 提交。App 层新增账户偏好页承载保留策略、签名与密码保存开关；撰写页改用基于 `UITextView` 的富文本编辑器并发送 `multipart/alternative`。OAuth 复用上游授权流程，客户端 ID 可通过 Info.plist 覆盖，SMTP 补 `AUTH XOAUTH2`。

**Tech Stack:** Swift 6、SwiftUI、UIKit（UITextView/NSAttributedString HTML）、SwiftNIO / swift-nio-imap / swift-nio-ssl、MIME、Xcode 27.2、iOS 18+、SwiftPM。

**Spec:** `docs/superpowers/specs/2026-12-05-ios-macos-functional-alignment-design.md`（§4 P2、§3 方案 A）

## Global Constraints

- 部署目标保持 iOS 18；不新增第三方依赖，`Package.resolved` 继续锁定 revision。
- 无后台收信/推送；自动刷新只在应用处于前台且活跃时运行，间隔 30 分钟。
- POP3 保留策略只使用本机首次见到 UIDL 的时间；首次记录视为“现在”，不得在记录当天立即删除。
- POP3 删除仍须 `DELE` 后立即 `QUIT` 提交并断开；`DELE` 失败时不 `QUIT`。
- SMTP 仍按收件人逐条连接发送；任一失败即整次发送失败，不保存已发送副本，不部分重试。
- 附件全内存构建，单文件 10 MB、总计 20 MB，上限不变。
- 新文件保留 MPL-2.0 文件头；注释只写非显然的原因。
- zh-Hans 与 en 的 `Localizable.strings` 键数保持一致。
- Gmail/微软 OAuth 的客户端 ID 属于外部注册项：代码必须支持 Info.plist 覆盖；未配置时不得伪装成可登录，需在文档与界面提示。
- 提交信息用 `P2:` 前缀，每个任务一个可独立回滚的提交。
- Core 全量测试使用 `swift test --package-path Core --skip POP3GreetingHandlerTests`（该套件在 `swift test` 下永久阻塞，属既有缺陷）；`FileManagerTests` 的 3 个环境相关失败为既有问题。

## Review Focus

- 多域名选择错误会连错服务器：126 用 `imap.126.com`、yeah.net 用 `imap.yeah.net`，iCloud 的 `me.com` 仍用 `imap.mail.me.com`；收件用户名规则（地址 vs 本地部分）不得随域名变化。测试放在 Task 1。
- POP3 保留策略误删新邮件：没有首次见到记录的 UIDL 必须记为“现在”，不得在首次同步后立刻删除；`after(days:)` 的边界是严格早于 cutoff。测试放在 Task 2。
- 删除失败不得提交：`DELE` 抛错时不得发送 `QUIT`，否则服务器可能把部分删除当成完整事务。测试放在 Task 3。
- 收件密码不保存后跨启动不可用：关闭保存后密码只留在内存，重启后必须可通过账户偏好页重新输入，且退出登录要清掉内存副本。测试放在 Task 5。
- HTML 邮件缺纯文本回退或在签名里丢中文：每个富文本邮件都要带 `multipart/alternative` 的 `text/plain` 与 `text/html` 两份，签名同时出现在两份里且中文不乱码。测试放在 Task 7/8。
- OAuth 账户误用密码登录：`AUTH LOGIN` 不得发送空密码或 token；Gmail/Outlook 在客户端 ID 未注册时必须明示不可用，而不是创建后收信即失败。测试放在 Task 10/11。

---

### Task 1: 多域名服务商预设与后缀选择器

**Files:**
- Modify: `Thunderbird/Thunderbird/Account/ProviderPreset.swift`
- Modify: `Thunderbird/Thunderbird/Account/ProviderSetupView.swift`
- Modify: `Thunderbird/Thunderbird/Account/ProviderPickerView.swift`（如有入口列表需要新 case）
- Test: `Thunderbird/ThunderbirdTests/AccountTests/ProviderPresetTests.swift`

**Interfaces:**
- Consumes: 现有 `ProviderPreset.makeAccount(email:label:incomingPassword:outgoingPassword:incomingPort:)`、`ServerPreset`。
- Produces:
  - `struct ProviderDomain: Identifiable, Hashable, Sendable { let domain: String; let incomingHost: String; let outgoingHost: String; var id: String { domain } }`
  - `ProviderPreset.domains: [ProviderDomain]?`：NSFOCUS、QQ、iCloud、网易返回非空；其余为 `nil`。
  - `ProviderPreset.makeAccount(...)` 继续接收完整地址，按地址后缀选择 `domains` 中对应主机。

- [ ] **Step 1: 写失败测试**

```swift
@Test func domains_qq_hasThreeMailboxes() {
    #expect(ProviderPreset.qq.domains?.map(\.domain) == ["@qq.com", "@foxmail.com", "@vip.qq.com"])
    #expect(ProviderPreset.qq.domains?.allSatisfy { $0.incomingHost == "imap.qq.com" } == true)
}

@Test func domains_netease_usesPerDomainHosts() {
    let domains = ProviderPreset.netease.domains ?? []
    #expect(domains.first { $0.domain == "@126.com" }?.incomingHost == "imap.126.com")
    #expect(domains.first { $0.domain == "@yeah.net" }?.outgoingHost == "smtp.yeah.net")
}

@Test func makeAccount_126_uses126Servers() {
    let account = ProviderPreset.netease.makeAccount(
        email: "user@126.com", label: "User", outgoingPassword: "secret"
    )
    #expect(account?.server(.imap)?.hostname == "imap.126.com")
    #expect(account?.server(.smtp)?.hostname == "smtp.126.com")
    #expect(account?.server(.imap)?.username == "user@126.com")
}

@Test func makeAccount_icloudMe_usesLocalPartForIncoming() {
    let account = ProviderPreset.icloud.makeAccount(
        email: "user@me.com", label: "User", outgoingPassword: "secret"
    )
    #expect(account?.server(.imap)?.hostname == "imap.mail.me.com")
    #expect(account?.server(.imap)?.username == "user")
    #expect(account?.server(.smtp)?.username == "user@me.com")
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `xcodebuild test -workspace Thunderbird.xcworkspace -scheme Thunderbird -destination 'platform=iOS Simulator,id=1E5C4D61-C624-4BE1-A87B-218DCEE9599B' -only-testing:ThunderbirdTests/ProviderPresetTests`
Expected: FAIL，`domains` 不存在或返回 `nil`。

- [ ] **Step 3: 实现**

`ProviderDomain` 与各预设的 `domains`：

| 预设 | 域名 → 收件/发件主机 |
|---|---|
| nsfocus | `@nsfocus.com`、`@intra.nsfocus.com` → `mail.nsfocus.com`（沿用现有端口/安全逻辑） |
| qq | `@qq.com`、`@foxmail.com`、`@vip.qq.com` → `imap.qq.com` / `smtp.qq.com` |
| icloud | `@icloud.com`、`@me.com` → `imap.mail.me.com` / `smtp.mail.me.com` |
| netease | `@163.com` → `imap.163.com` / `smtp.163.com`；`@126.com` → `imap.126.com` / `smtp.126.com`；`@yeah.net` → `imap.yeah.net` / `smtp.yeah.net` |

`makeAccount` 对非 NSFOCUS 预设：若 `domains` 非空，按 `address.value.lowercased().hasSuffix(domain.domain)` 选中主机；用户名规则保持 `.address`（iCloud 收件仍 `.localPart`）。`incoming`/`outgoing` 改为接受选中的 `ProviderDomain`。

`ProviderSetupView`：当 `provider.domains` 非空时，显示本地部分 `TextField` + `Picker`（`NSFOCUSDomain` 枚举改为使用 `ProviderDomain` 或保留 NSFOCUS 专用分支），完整地址 = 本地部分 + 选中域名；粘贴完整地址时按匹配的域名拆分。其余预设保持整地址输入。NSFOCUS 现有 996/995 探测与双密码逻辑不变。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2。
Expected: PASS。另跑 `-only-testing:ThunderbirdTests/ComposeDraftTests` 确认未回归。

- [ ] **Step 5: 提交**

```bash
git add Thunderbird/Thunderbird/Account/ProviderPreset.swift Thunderbird/Thunderbird/Account/ProviderSetupView.swift Thunderbird/ThunderbirdTests/AccountTests/ProviderPresetTests.swift
git commit -m "P2: add multi-domain provider presets"
```

---

### Task 2: POP3 首次见到时间与保留策略计算

**Files:**
- Modify: `Core/Sources/Account/Local/LocalMailStore.swift`
- Create: `Core/Sources/Account/Local/POP3Retention.swift`
- Test: `Core/Tests/AccountTests/LocalMailStoreTests.swift`
- Test: `Core/Tests/AccountTests/POP3RetentionTests.swift`

**Interfaces:**
- Consumes: `DeletePolicy`、`LocalMailStore` 现有目录/原子写模式。
- Produces:
  - `func LocalMailStore.recordSeen(_ uids: [String], at date: Date = .now) async`
  - `func LocalMailStore.seenDates() async -> [String: Date]`
  - `func LocalMailStore.removeSeen(_ uids: Set<String>) async`
  - `enum POP3Retention { static func expiredUIDs(seen: [String: Date], policy: DeletePolicy, now: Date) -> Set<String> }`

- [ ] **Step 1: 写失败测试**

```swift
@Test func recordSeen_keepsOriginalDate_whenUIDIsSeenAgain() async {
    let store = LocalMailStore(directory: uniqueTemporaryDirectory())
    let first = Date(timeIntervalSince1970: 1_000)
    await store.recordSeen(["uid-1"], at: first)
    await store.recordSeen(["uid-1"], at: Date(timeIntervalSince1970: 2_000))
    #expect(await store.seenDates()["uid-1"] == first)
}

@Test func expiredUIDs_returnsOnlyMessagesOlderThanCutoff() {
    let now = Date(timeIntervalSince1970: 10 * 86_400)
    let seen = ["old": now.addingTimeInterval(-8 * 86_400), "new": now.addingTimeInterval(-6 * 86_400)]
    #expect(POP3Retention.expiredUIDs(seen: seen, policy: .after(days: 7), now: now) == ["old"])
}

@Test func expiredUIDs_isEmpty_whenPolicyIsNever() {
    let now = Date(timeIntervalSince1970: 10 * 86_400)
    let seen = ["old": Date(timeIntervalSince1970: 0)]
    #expect(POP3Retention.expiredUIDs(seen: seen, policy: .never, now: now).isEmpty)
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path Core --filter LocalMailStoreTests`
Run: `swift test --package-path Core --filter POP3RetentionTests`
Expected: FAIL，方法/类型不存在。

- [ ] **Step 3: 实现**

`LocalMailStore` 新增 `pop3-seen.json`（`[String: Date]`，ISO8601 或 `Date` 的 Codable 默认格式），与 `flags.json` 同目录、同样的原子写与文件保护；读取失败返回空。

`POP3Retention.expiredUIDs`：

```swift
public enum POP3Retention {
    public static func expiredUIDs(seen: [String: Date], policy: DeletePolicy, now: Date) -> Set<String> {
        guard case .after(let days) = policy else { return [] }
        let cutoff: Date = now.addingTimeInterval(-Double(days) * 86_400)
        return Set(seen.filter { $0.value < cutoff }.keys)
    }
}
```

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2。
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Core/Sources/Account/Local/LocalMailStore.swift Core/Sources/Account/Local/POP3Retention.swift Core/Tests/AccountTests/LocalMailStoreTests.swift Core/Tests/AccountTests/POP3RetentionTests.swift
git commit -m "P2: track POP3 first-seen dates and retention cutoffs"
```

---

### Task 3: POP3 保留策略执行与删除提交

**Files:**
- Modify: `Core/Sources/POP3/POP3DeleteSequence.swift`
- Modify: `Core/Sources/Account/Models/Account.swift`
- Test: `Core/Tests/POP3Tests/POP3DeleteSequenceTests.swift`
- Test: `Core/Tests/AccountTests/POP3LocalMailboxTests.swift`

**Interfaces:**
- Consumes: Task 2 的 `recordSeen`、`seenDates`、`removeSeen`、`POP3Retention.expiredUIDs`；现有 `POP3Deleting`。
- Produces:
  - `static func POP3DeleteSequence.run(_ client: some POP3Deleting, indexes: [Int]) async throws`
  - `Account.emails(in:)` 的 POP3 分支在返回前记录 UID 并执行保留清理。

- [ ] **Step 1: 写失败测试**

```swift
@Test func run_deletesInGivenOrder_thenQuits() async throws {
    let client = FakePOP3Deleting()
    try await POP3DeleteSequence.run(client, indexes: [5, 3, 1])
    #expect(await client.deleted == [5, 3, 1])
    #expect(await client.didQuit)
}

@Test func run_disconnectsWithoutQuit_whenDeleteFails() async {
    let client = FakePOP3Deleting(failAt: 3)
    await #expect(throws: FakeError.self) {
        try await POP3DeleteSequence.run(client, indexes: [5, 3])
    }
    #expect(await client.didQuit == false)
    #expect(await client.didDisconnect)
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path Core --filter POP3DeleteSequenceTests`
Expected: FAIL，`run(_:indexes:)` 不存在。

- [ ] **Step 3: 实现**

`POP3DeleteSequence.run(_:indexes:)`：`defer { client.disconnect() }`；按给定顺序 `delete`；全部成功后 `quit`。空数组直接返回，不连接、不 `QUIT`。

`Account.emails(in:)` POP3 分支：

1. `list()`、`uidl()` 后 `await localStore.recordSeen(Array(identifiers.values))`。
2. `let expired = POP3Retention.expiredUIDs(seen: await localStore.seenDates(), policy: deletePolicy, now: .now)`。
3. 若 `expired` 非空：取 `identifiers.filter { expired.contains($0.value) }` 的 index，降序排序，`try await POP3DeleteSequence.run(client, indexes:)`；成功后 `await localStore.removeSeen(expired)`；从后续构造 `emails` 的候选中排除这些 index。
4. 保留清理失败不阻断列表展示：捕获错误并继续返回列表（删除会在下次同步重试）。只在 `deletePolicy` 为 `.after` 时执行；`.never` 不触发连接断开。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2；再跑 `swift test --package-path Core --filter POP3LocalMailboxTests`。
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Core/Sources/POP3/POP3DeleteSequence.swift Core/Sources/Account/Models/Account.swift Core/Tests/POP3Tests/POP3DeleteSequenceTests.swift Core/Tests/AccountTests/POP3LocalMailboxTests.swift
git commit -m "P2: enforce POP3 retention with QUIT commit"
```

---

### Task 4: 账户偏好页与 POP3 保留选项

**Files:**
- Create: `Thunderbird/Thunderbird/Settings/AccountPreferencesView.swift`
- Modify: `Thunderbird/Thunderbird/Settings/GeneralSettingsView.swift`
- Modify: `Thunderbird/Thunderbird/Account/ProviderSetupView.swift`
- Modify: `Thunderbird/Thunderbird/Localization/en.lproj/Localizable.strings`
- Modify: `Thunderbird/Thunderbird/Localization/zh-Hans.lproj/Localizable.strings`
- Test: `Thunderbird/ThunderbirdTests/AccountTests/ProviderPresetTests.swift`（预设保留字段）

**Interfaces:**
- Consumes: `Account.deletePolicy`、`AccountManager.set(_:)`。
- Produces:
  - `AccountPreferencesView(accountID: UUID)`：编辑 `name`、`signature`（Task 7 使用）、POP3 `deletePolicy`，保存后 `accountManager.set`。
  - `ProviderPreset.makeAccount(..., deletePolicy: DeletePolicy = .never)`：把策略写入新账户。

- [ ] **Step 1: 写失败测试**

```swift
@Test func makeAccount_storesRetentionPolicy() {
    let account = ProviderPreset.nsfocus.makeAccount(
        email: "user@nsfocus.com", label: "User", outgoingPassword: "secret",
        deletePolicy: .after(days: 14)
    )
    #expect(account?.deletePolicy == .after(days: 14))
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `xcodebuild test -workspace Thunderbird.xcworkspace -scheme Thunderbird -destination 'platform=iOS Simulator,id=1E5C4D61-C624-4BE1-A87B-218DCEE9599B' -only-testing:ThunderbirdTests/ProviderPresetTests`
Expected: FAIL，`deletePolicy` 参数不存在。

- [ ] **Step 3: 实现**

`makeAccount` 增加 `deletePolicy` 参数并写入 `Account(..., deletePolicy:)`（NSFOCUS 与普通分支都要传）。

`ProviderSetupView`：POP3 预设（NSFOCUS 外网）新增“服务器保留邮件”区块：`Picker` 两种模式（`provider_retention_forever` / `provider_retention_days`），天数用 `Stepper(1...365)`；默认永不删除。保存时写 `deletePolicy`。内网 POP3 同样显示。

`AccountPreferencesView`：Form；POP3 账户显示保留策略 Picker 与天数 Stepper；签名 `TextEditor`（Task 7）；保存按钮写入账户。`GeneralSettingsView` 每个账户行改为 `NavigationLink` 到该页，保留现有退出登录菜单。

新增文案键（中英各一份）：`account_preferences_title`、`provider_retention_label`、`provider_retention_forever`、`provider_retention_days`、`signature_label`、`save_incoming_password_label`。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2；再构建一次 App。
Expected: PASS、`BUILD SUCCEEDED`。

- [ ] **Step 5: 提交**

```bash
git add Thunderbird/Thunderbird/Settings/AccountPreferencesView.swift Thunderbird/Thunderbird/Settings/GeneralSettingsView.swift Thunderbird/Thunderbird/Account/ProviderSetupView.swift Thunderbird/Thunderbird/Localization/en.lproj/Localizable.strings Thunderbird/Thunderbird/Localization/zh-Hans.lproj/Localizable.strings Thunderbird/ThunderbirdTests/AccountTests/ProviderPresetTests.swift
git commit -m "P2: add account preferences and POP3 retention options"
```

---

### Task 5: 收件密码可选不保存

**Files:**
- Modify: `Core/Sources/Account/Models/Account.swift`
- Modify: `Core/Sources/Account/Extensions/Account+Credentials.swift`
- Modify: `Thunderbird/Thunderbird/Account/ProviderSetupView.swift`
- Modify: `Thunderbird/Thunderbird/Settings/AccountPreferencesView.swift`
- Test: `Core/Tests/AccountTests/AuthorizationTests.swift`

**Interfaces:**
- Consumes: 现有 `incomingAuthorization` getter/setter、`deleteAuthorization()`。
- Produces:
  - `Account.savesIncomingPassword: Bool?`（`nil` 视为 `true`，保证旧 `Accounts.json` 可解码）
  - `Account.incomingPasswordIsSaved: Bool { savesIncomingPassword ?? true }`（便利读取）
  - 内存副本 `IncomingPasswordCache`（`Mutex<[UUID: Authorization]>`），仅进程内有效。

- [ ] **Step 1: 写失败测试**

```swift
@Test func incomingAuthorization_isKeptInMemory_whenSavingIsDisabled() {
    var account = Account("user@example.com")
    account.savesIncomingPassword = false
    account.incomingAuthorization = .basic(user: "user@example.com", password: "incoming-secret")
    #expect(account.incomingAuthorization.password == "incoming-secret")
}

@Test func incomingAuthorization_clearsMemoryCopy_whenAccountIsDeleted() {
    var account = Account("user@example.com")
    account.savesIncomingPassword = false
    account.incomingAuthorization = .basic(user: "user@example.com", password: "incoming-secret")
    account.deleteAuthorization()
    #expect(account.incomingAuthorization.password.isEmpty)
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path Core --filter AuthorizationTests`
Expected: FAIL，属性不存在或行为不符。

- [ ] **Step 3: 实现**

`Account` 增加 `public var savesIncomingPassword: Bool?`（Codable 自动兼容缺少字段的旧 JSON）。

`Account+Credentials.swift`：

- `storedAuthorization(for: "incoming")` 先查内存缓存（按 `id`），再查 Keychain，最后回退 `authorization`。
- `set(storedAuthorization:for:)`：kind 为 `"incoming"` 且 `!incomingPasswordIsSaved` 时，只写内存缓存，不写 Keychain；密码为空时清空两者。
- `Account.deleteAuthorization()` 同时清内存缓存。

`ProviderSetupView`：NSFOCUS 外网密码区新增 `Toggle("save_incoming_password_label", ...)`，默认开；关闭时设置 `account.savesIncomingPassword = false`。`AccountPreferencesView` 对含独立收件密码的账户显示同一开关，保存时更新账户。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2；再跑 `swift test --package-path Core --filter URLCredentialStorageTests`。
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Core/Sources/Account/Models/Account.swift Core/Sources/Account/Extensions/Account+Credentials.swift Core/Tests/AccountTests/AuthorizationTests.swift Thunderbird/Thunderbird/Account/ProviderSetupView.swift Thunderbird/Thunderbird/Settings/AccountPreferencesView.swift
git commit -m "P2: allow skipping incoming password persistence"
```

---

### Task 6: 前台 30 分钟自动刷新

**Files:**
- Create: `Thunderbird/Thunderbird/Util/AutoRefresh.swift`
- Modify: `Thunderbird/Thunderbird/EmailDisplay/EmailListView.swift`
- Test: `Thunderbird/ThunderbirdTests/AutoRefreshTests.swift`

**Interfaces:**
- Consumes: `EmailListView.refresh()`、`UnifiedMailboxManager.refreshMailboxes()`、`scenePhase`。
- Produces:
  - `struct AutoRefresh: Sendable { init(interval: Duration = .seconds(1800)); func run(_ action: @escaping @Sendable () async -> Void) async }`

- [ ] **Step 1: 写失败测试**

```swift
@Test func run_callsAction_repeatedly_untilCancelled() async throws {
    let counter = Counter()
    let task = Task {
        await AutoRefresh(interval: .milliseconds(10)).run {
            await counter.increment()
        }
    }
    try await Task.sleep(for: .milliseconds(35))
    task.cancel()
    let first = await counter.value
    try await Task.sleep(for: .milliseconds(30))
    #expect(first >= 1)
    #expect(await counter.value == first)
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `xcodebuild test -workspace Thunderbird.xcworkspace -scheme Thunderbird -destination 'platform=iOS Simulator,id=1E5C4D61-C624-4BE1-A87B-218DCEE9599B' -only-testing:ThunderbirdTests/AutoRefreshTests`
Expected: FAIL，类型不存在。

- [ ] **Step 3: 实现**

```swift
struct AutoRefresh: Sendable {
    let interval: Duration
    init(interval: Duration = .seconds(1800)) { self.interval = interval }

    func run(_ action: @escaping @Sendable () async -> Void) async {
        while !Task.isCancelled {
            do { try await Task.sleep(for: interval) } catch { return }
            guard !Task.isCancelled else { return }
            await action()
        }
    }
}
```

`EmailListView` 增加 `@Environment(\.scenePhase)` 与 `.task { await AutoRefresh().run { if scenePhase == .active { await refresh(); await unifiedMailboxManager.refreshMailboxes() } } }`；`.onChange(of: scenePhase)` 在变为 `.active` 时立即 `Task { await refresh() }`。自动刷新失败沿用现有 `error` 展示与列表保留行为。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2。
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Thunderbird/Thunderbird/Util/AutoRefresh.swift Thunderbird/Thunderbird/EmailDisplay/EmailListView.swift Thunderbird/ThunderbirdTests/AutoRefreshTests.swift
git commit -m "P2: refresh the mailbox every 30 minutes in the foreground"
```

---

### Task 7: 签名与 HTML/纯文本双版本邮件

**Files:**
- Modify: `Core/Sources/Account/Models/Account.swift`
- Modify: `Thunderbird/Thunderbird/ComposeView/ComposeDraft.swift`
- Modify: `Thunderbird/ThunderbirdTests/AccountTests/ComposeDraftTests.swift`
- Test: `Core/Tests/AccountTests/AccountTests.swift`（签名 Codable 兼容）

**Interfaces:**
- Consumes: `MIME.Part(parts:contentType:)`、`ContentType.multipart(.alternative)`、`String.htmlTagsStripped()`（Account 内已有）。
- Produces:
  - `Account.signature: String?`（纯文本，Codable 可选字段）
  - `ComposeDraft.bodyHTML: String?`、`ComposeDraft.signature: String = ""`
  - `ComposeDraft.outgoingEmail(account:)` 在存在 `bodyHTML` 或签名时生成 `multipart/alternative`（plain 在前、html 在后），附件存在时外层 `multipart/mixed`。

- [ ] **Step 1: 写失败测试**

```swift
@Test func outgoingEmail_includesPlainAndHTML_whenBodyHTMLIsSet() throws {
    let draft = ComposeDraft()
    draft.to = ["you@example.com"]
    draft.body = "你好"
    draft.bodyHTML = "<p>你好</p>"
    let email = try draft.outgoingEmail(account: Account("me@example.com"))
    let raw = String(decoding: email.rawMessage, as: UTF8.self)
    #expect(raw.contains("multipart/alternative"))
    #expect(raw.contains("text/plain"))
    #expect(raw.contains("text/html"))
}

@Test func outgoingEmail_appendsSignature_toBothVersions() throws {
    let draft = ComposeDraft()
    draft.to = ["you@example.com"]
    draft.body = "正文"
    draft.bodyHTML = "<p>正文</p>"
    draft.signature = "张三\nAlphaMail"
    let raw = String(decoding: try draft.outgoingEmail(account: Account("me@example.com")).rawMessage, as: UTF8.self)
    #expect(raw.contains("张三"))
    #expect(raw.contains("AlphaMail"))
}

@Test func account_decodesWithoutSignatureField() throws {
    let data = Data(#"{"id":"A51D5B17-CA61-4FF1-A4A8-C717289B8F9E","name":"","deletePolicy":"never","identities":[],"servers":[],"avatarColor":""}"#.utf8)
    #expect(try JSONDecoder().decode(Account.self, from: data).signature == nil)
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path Core --filter AccountTests`
Run: `xcodebuild test ... -only-testing:ThunderbirdTests/ComposeDraftTests`
Expected: FAIL，字段不存在或邮件结构不含 alternative。

- [ ] **Step 3: 实现**

`Account` 增加 `public var signature: String?`（放在 `avatarColor` 附近，Codable 可选自动兼容旧数据）。

`ComposeDraft`：

- `init(_ email:)`：`bodyHTML = email.body?.html(.none)`；`body` 仍取 `text` 或 `html(.stripped)`。
- `outgoingEmail`：
  - 纯文本 = `body` + 签名（`"\n\n-- \n" + signature`，签名非空时）。
  - HTML = `bodyHTML` 或把 `body` 按段落转义/换行；签名作为 `<p>--<br>签名转义</p>` 追加。
  - 有 HTML 时构造 `Part(parts: [plain, html], contentType: .multipart(.alternative))`；无 HTML 且无签名时保持 P1 的单 `text/plain` 行为。
  - 有附件时外层 `multipart/mixed`。
- HTML 转义只处理 `& < > "` 与换行；不引入第三方库。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2。
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Core/Sources/Account/Models/Account.swift Thunderbird/Thunderbird/ComposeView/ComposeDraft.swift Thunderbird/ThunderbirdTests/AccountTests/ComposeDraftTests.swift Core/Tests/AccountTests/AccountTests.swift
git commit -m "P2: add signatures and multipart alternative bodies"
```

---

### Task 8: 富文本编辑器与 HTML 转换

**Files:**
- Create: `Thunderbird/Thunderbird/ComposeView/RichTextEditor.swift`
- Create: `Thunderbird/Thunderbird/ComposeView/RichTextHTML.swift`
- Test: `Thunderbird/ThunderbirdTests/RichTextHTMLTests.swift`

**Interfaces:**
- Consumes: UIKit `UITextView`、Foundation `NSAttributedString` HTML 读写。
- Produces:
  - `enum RichTextHTML { static func document(_ body: String) -> String; static func attributedString(fromHTML: String) -> NSAttributedString?; static func html(from: NSAttributedString) -> String }`
  - `final class RichTextController: ObservableObject { func toggleBold(); func toggleItalic(); func toggleUnderline() }`
  - `struct RichTextEditor: UIViewRepresentable { @Binding var html: String; let controller: RichTextController }`

- [ ] **Step 1: 写失败测试**

```swift
@Test func html_containsBoldText_whenAttributedStringIsBold() throws {
    let attributed = NSMutableAttributedString(string: "粗体")
    attributed.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 17), range: NSRange(location: 0, length: 2))
    let html = RichTextHTML.html(from: attributed)
    #expect(html.contains("粗体"))
    #expect(html.lowercased().contains("bold") || html.lowercased().contains("font-weight"))
}

@Test func attributedString_roundTripsChineseText() throws {
    let html = RichTextHTML.document("<p>你好，AlphaMail</p>")
    let attributed = try #require(RichTextHTML.attributedString(fromHTML: html))
    #expect(attributed.string.contains("你好，AlphaMail"))
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `xcodebuild test ... -only-testing:ThunderbirdTests/RichTextHTMLTests`
Expected: FAIL，类型不存在。

- [ ] **Step 3: 实现**

`RichTextHTML.document` 包裹 `<!DOCTYPE html><html><head><meta charset="utf-8"></head><body>…</body></html>`。

`attributedString(fromHTML:)` 使用 `NSAttributedString(data:options:[.documentType: .html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)`，失败返回 `nil`。

`html(from:)` 使用 `try? data(from: documentAttributes: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue])`，返回 UTF-8 字符串；失败时回退为转义后的 `attributed.string`。

`RichTextEditor`：`UITextView`，`isEditable = true`、`allowsEditingTextAttributes = true`、`textContainerInset`、字体 17；`makeUIView` 载入 HTML；`updateUIView` 只在外部 HTML 与上次导出的 HTML 不同时重载（避免打字时重置光标）。`Coordinator` 实现 `textViewDidChange`，导出 HTML 写回 binding。`RichTextController` 持有 `weak var textView`，三个方法在 `textView` 为第一响应者时调用 `toggleBoldface/toggleItalics/toggleUnderline`。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2。
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Thunderbird/Thunderbird/ComposeView/RichTextEditor.swift Thunderbird/Thunderbird/ComposeView/RichTextHTML.swift Thunderbird/ThunderbirdTests/RichTextHTMLTests.swift
git commit -m "P2: add rich text editor and HTML conversion"
```

---

### Task 9: 撰写页接入富文本、签名与草稿

**Files:**
- Modify: `Thunderbird/Thunderbird/ComposeView/ComposeView.swift`
- Modify: `Thunderbird/Thunderbird/ComposeView/ComposeDraft.swift`
- Modify: `Thunderbird/Thunderbird/Settings/AccountPreferencesView.swift`
- Test: `Thunderbird/ThunderbirdTests/AccountTests/ComposeDraftTests.swift`

**Interfaces:**
- Consumes: Task 7 的 `bodyHTML`/`signature`；Task 8 的 `RichTextEditor`、`RichTextController`；Task 4 的账户偏好页。
- Produces: 撰写页正文区为富文本编辑器；打开邮件/草稿时预填 HTML 或纯文本；新邮件带入账户签名。

- [ ] **Step 1: 写失败测试**

```swift
@Test func initFromEmail_prefillsHTMLBody() {
    let email = Email(/* 构造含 HTML 正文的邮件，见现有测试工具 */)
    let draft = ComposeDraft(email)
    #expect(draft.bodyHTML?.contains("<p>") == true)
    #expect(draft.body.contains("正文"))
}

@Test func initFromPlainEmail_escapesHTML() {
    let draft = ComposeDraft(Email(/* 纯文本正文 */))
    #expect(draft.bodyHTML?.contains("&lt;") == false)
    #expect(draft.bodyHTML?.contains("正文") == true)
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `xcodebuild test ... -only-testing:ThunderbirdTests/ComposeDraftTests`
Expected: FAIL，预填 HTML 或转义不符。

- [ ] **Step 3: 实现**

`ComposeView`：将 `TextEditor(text: $draft.body)` 替换为 `RichTextEditor(html: $draft.bodyHTML, controller: controller)` 加一行格式工具栏（B/I/U 按钮，`accessibilityLabel` 使用新文案键）。`bodyHTML` 为 `nil` 时在 `onAppear` 用 `RichTextHTML.document(escaped(body))` 初始化；`body` 在 HTML 变化时用 `NSAttributedString` 的 `string` 更新（通过绑定回调或 `onChange`）。新邮件且账户有签名时设置 `draft.signature`（可编辑的签名区或直接写入正文；选择：签名作为正文末尾只读区块，发送时仍由 `outgoingEmail` 追加，避免用户误删）。

`ComposeDraft.init(_ email:)`：HTML 草稿优先 `bodyHTML = email.body?.html(.none)`，纯文本则转义为 HTML；`body` 为 stripped 文本。

`AccountPreferencesView`：签名 `TextEditor` 绑定账户 `signature`。

新增文案键：`compose_rich_text_hint`、`bold_button`、`italic_button`、`underline_button`。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2；再构建 App。
Expected: PASS、`BUILD SUCCEEDED`。

- [ ] **Step 5: 提交**

```bash
git add Thunderbird/Thunderbird/ComposeView/ComposeView.swift Thunderbird/Thunderbird/ComposeView/ComposeDraft.swift Thunderbird/Thunderbird/Settings/AccountPreferencesView.swift Thunderbird/Thunderbird/Localization/en.lproj/Localizable.strings Thunderbird/Thunderbird/Localization/zh-Hans.lproj/Localizable.strings Thunderbird/ThunderbirdTests/AccountTests/ComposeDraftTests.swift
git commit -m "P2: compose rich text with signatures and drafts"
```

---

### Task 10: SMTP XOAUTH2 支持

**Files:**
- Modify: `Core/Sources/SMTP/Models/Server.swift`
- Modify: `Core/Sources/SMTP/Handlers/RequestEncoder.swift`
- Modify: `Core/Sources/SMTP/Handlers/SendHandler.swift`
- Modify: `Core/Sources/Account/Models/Server.swift`
- Modify: `Core/Sources/Account/Extensions/Account+SMTP.swift`
- Test: `Core/Tests/SMTPTests/RequestEncoderTests.swift`
- Test: `Core/Tests/SMTPTests/SendHandlerTests.swift`
- Test: `Core/Tests/AccountTests/KnownIssueTests.swift`

**Interfaces:**
- Consumes: `Authorization.oauth(user:token:refresh:)`。
- Produces:
  - `SMTP.Server.oauthToken: String?`，新初始化 `init(_ connectionSecurity:..., hostname: String, username: String, password: String, oauthToken: String? = nil, port: Int = 587)`；`password` 对 OAuth 账户为空。
  - `Request.authXOAUTH2(user: String, token: String)`，编码为 `AUTH XOAUTH2 <base64("user=<user>\u{01}auth=Bearer <token>\u{01}\u{01}")>`。
  - `SMTP.Server.init(_:authorization:)` 对 `.oauth` 传入 token，不再抛 `serverProtocolMismatch`。

- [ ] **Step 1: 写失败测试**

```swift
@Test func encodeTransferData_writesXOAUTH2() throws {
    var buffer = ByteBufferAllocator().buffer(capacity: 0)
    try RequestEncoder().encode(
        data: .authXOAUTH2(user: "user@example.com", token: "ACCESS"),
        out: &buffer
    )
    let expected = Data("user=user@example.com\u{01}auth=Bearer ACCESS\u{01}\u{01}".utf8).base64EncodedString()
    #expect(buffer.getString(at: 0, length: buffer.readableBytes) == "AUTH XOAUTH2 \(expected)\r\n")
}

@Test func smtpServerInit_carriesToken_whenAccountUsesOAuth() throws {
    let server = Server(.smtp, connectionSecurity: .startTLS, authenticationType: .oauth2, username: "user@example.com", hostname: "smtp.example.com")
    let authorization: Authorization = .oauth(user: "user@example.com", token: .bearer("ACCESS", .distantFuture), refresh: .refresh("REFRESH"))
    let smtp = try SMTP.Server(server, authorization: authorization)
    #expect(smtp.oauthToken == "ACCESS")
    #expect(smtp.password.isEmpty)
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path Core --filter RequestEncoderTests`
Run: `swift test --package-path Core --filter KnownIssueTests`
Expected: FAIL，`authXOAUTH2`/`oauthToken` 不存在或仍抛错。

- [ ] **Step 3: 实现**

`SMTP.Server` 增加 `oauthToken` 与带默认值的初始化（现有四参调用保持可用）。`Request` 增加 `.authXOAUTH2`，编码见 Interfaces。`SendHandler`：`sendAuthLogin()` 改为 `sendAuth()`；当 `server.oauthToken != nil` 时发送 `.authXOAUTH2`，成功后直接 `MAIL FROM`（不再发用户名/密码）；否则保持现有 `AUTH LOGIN` 两步。

`Account.Server` 的 `SMTP.Server` 初始化：`authorization` 为 `.oauth(let user, let token, _)` 时 `oauthToken = token.value`、`password = ""`；`.basic` 时保持现有。移除 `authenticationType == .oauth2` 的抛错。`KnownIssueTests.smtpServerInit_doesNotThrow_whenAccountUsesOAuth` 从 `withKnownIssue` 改为普通断言（此 bug 已修复）。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2；再跑 `swift test --package-path Core --filter SendHandlerTests`。
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add Core/Sources/SMTP/Models/Server.swift Core/Sources/SMTP/Handlers/RequestEncoder.swift Core/Sources/SMTP/Handlers/SendHandler.swift Core/Sources/Account/Models/Server.swift Core/Sources/Account/Extensions/Account+SMTP.swift Core/Tests/SMTPTests/RequestEncoderTests.swift Core/Tests/SMTPTests/SendHandlerTests.swift Core/Tests/AccountTests/KnownIssueTests.swift
git commit -m "P2: support SMTP AUTH XOAUTH2"
```

---

### Task 11: Gmail 与微软 OAuth 入口

**Files:**
- Modify: `Thunderbird/Thunderbird/Account/Authorization/OAuth2.swift`
- Modify: `Thunderbird/Thunderbird/Account/ProviderPreset.swift`
- Modify: `Thunderbird/Thunderbird/Account/ProviderSetupView.swift`
- Create: `Thunderbird/Thunderbird/Account/OAuthProviderSetupView.swift`
- Modify: `Thunderbird/Thunderbird/Info.plist`（可选客户端 ID 键，留空）
- Test: `Thunderbird/ThunderbirdTests/AccountTests/ProviderPresetTests.swift`
- Test: `Thunderbird/ThunderbirdTests/AccountTests/OAuth2ConfigurationTests.swift`

**Interfaces:**
- Consumes: `OAuthButton`、`OAuth2.Configuration`、Task 10 的 SMTP OAuth。
- Produces:
  - `ProviderPreset.gmail`、`ProviderPreset.microsoft`，`isAvailable` 为 `true`。
  - `ProviderPreset.requiresOAuth: Bool`。
  - `OAuth2.Configuration.google/.microsoft` 的 `clientID` 优先读取 Info.plist 键 `AlphaMailGoogleClientID` / `AlphaMailMicrosoftClientID`（非空时），否则保留现有上游 ID。
  - `OAuthProviderSetupView(provider:isPresented:)`：建立 OAuth 账户、展示 `OAuthButton`、登录成功后保存并关闭。

- [ ] **Step 1: 写失败测试**

```swift
@Test func gmailPreset_usesOAuthServers() throws {
    let account = try #require(ProviderPreset.gmail.makeAccount(
        email: "user@gmail.com", label: "User", outgoingPassword: ""
    ))
    #expect(account.authenticationType == .oauth2)
    #expect(account.server(.imap)?.hostname == "imap.gmail.com")
    #expect(account.server(.smtp)?.hostname == "smtp.gmail.com")
    #expect(account.authorization.password.isEmpty)
}

@Test func microsoftPreset_hasOutlookAndHotmailDomains() {
    #expect(ProviderPreset.microsoft.domains?.map(\.domain) == ["@outlook.com", "@hotmail.com"])
}

@Test func googleClientID_usesOverride_whenProvided() {
    let configuration = OAuth2.Configuration.google(clientID: "custom-client")
    #expect(configuration.clientID == "custom-client")
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `xcodebuild test ... -only-testing:ThunderbirdTests/ProviderPresetTests -only-testing:ThunderbirdTests/OAuth2ConfigurationTests`
Expected: FAIL，预设/初始化不存在。

- [ ] **Step 3: 实现**

`OAuth2.Configuration` 增加 `static func google(clientID: String) -> Self` 与 `static var google`（从 `Bundle.main` 读 `AlphaMailGoogleClientID`，空则用上游 ID）；微软同理。`allCases` 保持五项。

`ProviderPreset` 新增 `.gmail`（`gmail.com`，IMAP `imap.gmail.com:993` TLS、SMTP `smtp.gmail.com:465` TLS）与 `.microsoft`（`outlook.com`、`hotmail.com`，IMAP `outlook.office365.com:993` TLS、SMTP `smtp-mail.outlook.com:587` STARTTLS）。两者 `makeAccount` 设置 `.oauth2` 认证、不写 basic authorization；`requiresOAuth = true`。`passwordHintKey` 返回 OAuth 说明键。

`ProviderSetupView`：OAuth 预设不显示密码字段，显示说明文案与“登录”入口；输入地址/姓名有效后推入 `OAuthProviderSetupView`（内部用 `@State var account`、`OAuthButton($account, error:)`，`action` 里 `accountManager.set(account)` 并关闭）。若客户端 ID 仍是上游占位值，显示 `oauth_client_registration_needed` 警告，但不阻止流程（用户可替换 Info.plist 后重试）。

`Info.plist` 增加两个空字符串键，便于本地填入自有 client ID；文档说明 Google 项目的 redirect URI 为 `org.alphamail.ios:/oauth2redirect`、微软为 `msauth.org.alphamail.ios://auth`。

- [ ] **Step 4: 运行测试确认通过**

Run: 同 Step 2；再构建 App。
Expected: PASS、`BUILD SUCCEEDED`。

- [ ] **Step 5: 提交**

```bash
git add Thunderbird/Thunderbird/Account/Authorization/OAuth2.swift Thunderbird/Thunderbird/Account/ProviderPreset.swift Thunderbird/Thunderbird/Account/ProviderSetupView.swift Thunderbird/Thunderbird/Account/OAuthProviderSetupView.swift Thunderbird/Thunderbird/Info.plist Thunderbird/ThunderbirdTests/AccountTests/ProviderPresetTests.swift Thunderbird/ThunderbirdTests/AccountTests/OAuth2ConfigurationTests.swift
git commit -m "P2: add Gmail and Microsoft OAuth providers"
```

---

### Task 12: 本地化、全量验证与文档

**Files:**
- Modify: `Thunderbird/Thunderbird/Localization/en.lproj/Localizable.strings`
- Modify: `Thunderbird/Thunderbird/Localization/zh-Hans.lproj/Localizable.strings`
- Modify: `ios/ALPHAMAIL.md`
- Create: `ios/AlphaMail-iPhone-M7记录.md`
- Test: 全量 Core 与 App 测试；模拟器构建。

**Interfaces:**
- Consumes: 前 11 个任务的全部界面与模型。
- Produces: M7 记录（完成项、验证日志、OAuth 注册阻塞、已知限制）。

- [ ] **Step 1: 补齐文案**

扫描前 11 个任务新增的键，确保 en 与 zh-Hans 一一对应；密码帮助文案按 macOS 说明对齐（QQ 授权码、iCloud App 专用密码、网易客户端授权码、Gmail/微软 OAuth 说明、绿盟内外网）。检查无英文回退（品牌名除外）。

- [ ] **Step 2: 运行格式与单元测试**

```bash
swift format lint --recursive Core/Sources Thunderbird/Thunderbird
swift test --package-path Core --skip POP3GreetingHandlerTests
xcodebuild test -workspace Thunderbird.xcworkspace -scheme Thunderbird -destination 'platform=iOS Simulator,id=1E5C4D61-C624-4BE1-A87B-218DCEE9599B'
```

Expected: 格式 0 警告；Core 除 3 个既有 `FileManagerTests` 环境失败与 5 个已知问题外全部通过；App `TEST SUCCEEDED`。

- [ ] **Step 3: 模拟器构建与启动**

```bash
xcodebuild -workspace Thunderbird.xcworkspace -scheme Thunderbird -destination 'platform=iOS Simulator,id=1E5C4D61-C624-4BE1-A87B-218DCEE9599B' build
xcrun simctl install 1E5C4D61-C624-4BE1-A87B-218DCEE9599B <built app>
xcrun simctl launch 1E5C4D61-C624-4BE1-A87B-218DCEE9599B org.alphamail.ios
```

截图保存到 `artifacts/m7-welcome.png`。GreenMail/idb 不可用时记录限制。

- [ ] **Step 4: 更新文档**

`ALPHAMAIL.md` 增加 M7 changes 小节；`AlphaMail-iPhone-M7记录.md` 记录：多域名、保留策略、密码不保存、自动刷新、富文本/签名、SMTP XOAUTH2、Gmail/微软入口与客户端注册阻塞、验证日志、已知限制。

- [ ] **Step 5: 提交**

```bash
git add Thunderbird/Thunderbird/Localization/en.lproj/Localizable.strings Thunderbird/Thunderbird/Localization/zh-Hans.lproj/Localizable.strings ALPHAMAIL.md AlphaMail-iPhone-M7记录.md
git commit -m "P2: localize, verify, and document account alignment"
```

---

## Self-Review

- **Spec coverage:** §4 P2 五项分别对应：Gmail/微软 OAuth → Task 10/11；QQ/iCloud/网易多域名与后缀选择器 → Task 1；POP3 保留策略与收件密码不保存 → Task 2/3/4/5；前台 30 分钟刷新 → Task 6；富文本与签名 → Task 7/8/9。密码帮助文案 → Task 12。OAuth 外部注册阻塞在 Task 11 与文档中明示。
- **Step scan:** 每个任务有失败测试、失败确认、实现、通过确认、提交；没有 TBD 或“自行处理”步骤。
- **Type consistency:** `ProviderDomain`、`POP3Retention.expiredUIDs`、`POP3DeleteSequence.run(_:indexes:)`、`Account.savesIncomingPassword`、`AutoRefresh.run`、`RichTextHTML`、`SMTP.Server.oauthToken` 在首次定义后只引用。
- **Review Focus:** 多域名主机 → Task 1；保留边界 → Task 2；删除失败不 QUIT → Task 3；密码不保存跨启动 → Task 5；HTML 双语正文与中文签名 → Task 7/8；OAuth 误用密码 → Task 10/11。
- **Proportion:** 计划按任务给签名、断言与关键值，未展开完整实现体；UI 细节留给实现者按现有 SwiftUI 模式决定。
- **外部依赖:** Gmail/微软 OAuth 需要 AlphaMail 自有的 Google Cloud / Microsoft Entra 客户端注册；计划以 Info.plist 覆盖 + 上游回退实现代码，注册完成前 Task 12 文档标注为阻塞项。
