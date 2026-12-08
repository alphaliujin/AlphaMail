# iOS P1 加固实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 修复调研清单中剩余的全部 P1：性能 6 项、安全 6 项。

**Architecture:** 存储层加索引、WAL 与分页；同步/阅读器减少重复工作；UI 层只做白名单、确认与渲染缓存；OAuth 补 state 与入口门控。

**Tech Stack:** Swift 6、Swift Testing、SwiftUI、SwiftNIO/NIOSSL、SQLite3。

**Spec:** `docs/superpowers/specs/2026-12-08-ios-p1-hardening-design.md`

## Global Constraints

- 不引入新依赖；SQLite schema 之外的持久化格式不变。
- 默认离线、仅「收件」按钮收信的约束不变。
- 注释保持最少；只在非显而易见的约束处添加。
- 未经用户要求不创建 git 提交。
- 测试命令在 `Core/` 下用 `swift test --package-path Core --filter <Name>`；App 测试用 `xcodebuild test -only-testing:ThunderbirdTests/<Suite>`。

## Review Focus

- WAL 切换失败不应阻止数据库打开；已有库的首次切换要能工作。
- 分页不能破坏搜索、全选、新邮件通知与「显示远程内容」。
- 渲染缓存必须随「显示远程内容」切换失效，不能吞掉状态变化。
- 内联边界不能破坏正常 CID 图片邮件的显示。
- TLS 1.2 不能影响 `connectionSecurity == .none` 的本地测试账户。
- OAuth state 不匹配时必须中止换 token。
- 备份排除与文件保护在模拟器/真机上的验证方式不同，不能在 macOS 测试中误判。

---

### Task 1: SQLite 索引与 WAL

**Files:**
- Modify: `Core/Sources/Account/Local/MailStore.swift`
- Modify: `Core/Sources/Account/Local/SQLiteDatabase.swift`
- Test: `Core/Tests/AccountTests/MailStoreTests.swift`

**Interfaces:**
- Produces: `messages_content_key` 索引；数据库默认 `journal_mode=wal`、`synchronous=NORMAL`。

- [ ] **Step 1: 写失败测试** — `store_createsContentKeyIndex()`：建库后查询 `PRAGMA index_list(messages)`，断言存在 `messages_content_key`；`database_usesWriteAheadLog()`：新建 `SQLiteDatabase` 后 `PRAGMA journal_mode` 返回 `wal`、`PRAGMA synchronous` 返回 `1`。
- [ ] **Step 2: 运行确认失败** — `swift test --package-path Core --filter MailStoreTests`。
- [ ] **Step 3: 实现** — schema 数组加 `CREATE INDEX IF NOT EXISTS messages_content_key ON messages(account_id, content_key)`；`SQLiteDatabase.init` 打开后执行两条 PRAGMA（失败只记录不抛出）。
- [ ] **Step 4: 运行确认通过** — 同一命令全绿。

### Task 2: 列表分页与单次加载

**Files:**
- Modify: `Core/Sources/Account/Local/MailStore.swift`
- Modify: `Thunderbird/Thunderbird/EmailDisplay/MailboxSyncModel.swift`
- Modify: `Thunderbird/Thunderbird/EmailDisplay/EmailListView.swift`
- Test: `Core/Tests/AccountTests/MailStoreTests.swift`
- Test: `Thunderbird/ThunderbirdTests/MailboxSyncModelTests.swift`

**Interfaces:**
- Produces: `messages(in:limit:offset:)`（默认 `limit = Int.max, offset = 0`）；`MailboxSyncModel.hasMore`、`loadMore()`；`init(pageSize: Int = 200, ...)`。

- [ ] **Step 1: 写失败测试** — `store_pagesMessagesNewestFirst()`：插入 5 封，`limit: 2, offset: 2` 返回第 3、4 新的邮件；`model_loadsFirstPageAndAppendsMore()`：pageSize 2、3 封邮件，`load` 后 2 封且 `hasMore == true`，`loadMore` 后 3 封且 `hasMore == false`。
- [ ] **Step 2: 运行确认失败** — 上面两条过滤命令。
- [ ] **Step 3: 实现** — store SQL 加 `LIMIT ? OFFSET ?`；模型先 `refreshStoredHeaders()` 再单次读第一页，去掉二次全量读；`loadMore` 按 offset 追加；列表最后一行 `.onAppear` 触发 `loadMore`。
- [ ] **Step 4: 运行确认通过**。

### Task 3: 缓存上限执行

**Files:**
- Modify: `Core/Sources/Account/Local/MailStoreContent.swift`
- Modify: `Thunderbird/Thunderbird/EmailDisplay/MailboxSyncModel.swift`
- Modify: `Core/Sources/Account/Sync/MailContentBackfill.swift`
- Test: `Core/Tests/AccountTests/MailStoreContentTests.swift`

**Interfaces:**
- Produces: `MailStore.defaultContentLimit = 2 * 1024 * 1024 * 1024`；收信与回填后调用 `evictIfNeeded(exceeding:)`。

- [ ] **Step 1: 写失败测试** — `content_defaultLimitIsTwoGiB()` 断言常量；`content_enforcesLimitViaHelper()` 用临时库写入内容后调用新的 `enforceContentLimit()`，断言超限内容被驱逐。
- [ ] **Step 2: 运行确认失败** — `--filter MailStoreContentTests`。
- [ ] **Step 3: 实现** — 加常量与 `enforceContentLimit()`（内部调用 `evictIfNeeded`，吞掉错误）；在 `receive` 成功路径与 `backfillContent` 末尾调用。
- [ ] **Step 4: 运行确认通过**。

### Task 4: 阅读器渲染缓存与 WebView 去重

**Files:**
- Create: `Thunderbird/Thunderbird/EmailDisplay/HTMLRenderCache.swift`
- Modify: `Thunderbird/Thunderbird/EmailDisplay/ReadEmailView.swift`
- Test: `Thunderbird/ThunderbirdTests/HTMLRenderCacheTests.swift`

**Interfaces:**
- Produces: `@MainActor final class HTMLRenderCache`，`document(id:allowRemote:html:text:)` 按（id, allowRemote）缓存。

- [ ] **Step 1: 写失败测试** — `cache_reusesDocumentForSameMessage()`：计数 builder，两次同键只调用一次；`cache_rebuildsWhenRemoteContentChanges()`：allowRemote 变化后再次调用。
- [ ] **Step 2: 运行确认失败**。
- [ ] **Step 3: 实现** — 缓存类；`ReadEmailView` 用 `@State` 缓存实例；`WebView` coordinator 记录上次 HTML，相同则跳过 `loadHTMLString`。
- [ ] **Step 4: 运行确认通过**。

### Task 5: 附件导入后台化

**Files:**
- Create: `Thunderbird/Thunderbird/ComposeView/ComposeAttachmentLoader.swift`
- Modify: `Thunderbird/Thunderbird/ComposeView/ComposeView.swift`
- Test: `Thunderbird/ThunderbirdTests/ComposeAttachmentLoaderTests.swift`

**Interfaces:**
- Produces: `enum ComposeAttachmentLoader { static func load(url:limit:) async throws -> Data }`，先查大小再后台读。

- [ ] **Step 1: 写失败测试** — `load_rejectsOversizedFile`（临时文件 > limit 抛 `ComposeDraftError.attachmentTooLarge`）；`load_readsSmallFile`。
- [ ] **Step 2: 运行确认失败**。
- [ ] **Step 3: 实现** — 大小检查 + `Task.detached` 读文件；`ComposeView.addAttachment` 改 async，fileImporter 用 `Task { await addAttachment(url) }`。
- [ ] **Step 4: 运行确认通过**。

### Task 6: URL scheme 白名单

**Files:**
- Modify: `Thunderbird/Thunderbird/EmailDisplay/EmailHTML.swift`
- Modify: `Thunderbird/Thunderbird/EmailDisplay/ReadEmailView.swift`
- Test: `Thunderbird/ThunderbirdTests/EmailHTMLTests.swift`

**Interfaces:**
- Produces: `EmailHTML.isAllowedLink(_ url: URL) -> Bool`（http/https/mailto）。

- [ ] **Step 1: 写失败测试** — `isAllowedLink_acceptsWebAndMailSchemes()`、`isAllowedLink_rejectsCustomAndFileSchemes()`。
- [ ] **Step 2: 运行确认失败**。
- [ ] **Step 3: 实现** — 白名单函数；`WebViewCoordinator` 的 linkActivated 与 `createWebViewWith` 只在白名单内 `openExternally`。
- [ ] **Step 4: 运行确认通过**。

### Task 7: 附件内联边界

**Files:**
- Modify: `Core/Sources/Account/Extensions/String.swift`
- Test: `Core/Tests/AccountTests/StringTests.swift`（或现有 inlining 测试文件）

**Interfaces:**
- Produces: `inlining(attachment:)` 对 >512 字节链接跳过、每链接最多 1000 次、输出上限 20 MiB。

- [ ] **Step 1: 写失败测试** — `inlining_capsReplacementCount()`：HTML 含 10 万个 `a`，附件 filename 为 `a`，结果长度有界且不再等于放大值；`inlining_replacesNormalCid()`：正常 `cid:` 链接仍被替换。
- [ ] **Step 2: 运行确认失败**。
- [ ] **Step 3: 实现** — 手写带次数与字节上限的替换循环。
- [ ] **Step 4: 运行确认通过**。

### Task 8: TLS 最低版本与手动默认

**Files:**
- Modify: `Core/Sources/IMAP/IMAPClient.swift`
- Modify: `Core/Sources/SMTP/SMTPClient.swift`
- Modify: `Thunderbird/Thunderbird/Account/Manual/ManualServerSetup.swift`
- Test: `Core/Tests/IMAPTests/IMAPClientTests.swift`、`Core/Tests/SMTPTests/SMTPClientTests.swift`

**Interfaces:**
- Produces: 内部 `tlsConfiguration` 访问器；新账户安全开关默认开。

- [ ] **Step 1: 写失败测试** — `tlsConfiguration_requiresTLS12()`：断言 IMAP/SMTP 的配置 `minimumTLSVersion == .tlsv12`。
- [ ] **Step 2: 运行确认失败**。
- [ ] **Step 3: 实现** — 两个 client 显式设置最低版本；手动设置的新账户 `inSelectedSecurity` / `outSelectedSecurity` 默认 true。
- [ ] **Step 4: 运行确认通过**。

### Task 9: OAuth state、入口门控与发送

**Files:**
- Modify: `Core/Sources/Autoconfiguration/Models/OAuth2.swift`
- Modify: `Thunderbird/Thunderbird/Account/Authorization/OAuthButton.swift`
- Modify: `Thunderbird/Thunderbird/Account/ProviderPreset.swift`
- Modify: `Thunderbird/Thunderbird/Account/ProviderSetupView.swift`
- Modify: `Thunderbird/Thunderbird/ComposeView/ComposeView.swift`
- Test: `Core/Tests/AutoconfigurationTests/KnownIssueTests.swift`（改为正式测试）、`Thunderbird/ThunderbirdTests/ProviderPresetTests.swift`

**Interfaces:**
- Produces: `authURL(hint:pkce:state:)`；`OAuth2.randomState()`；`ProviderPreset.canStartOAuth`；Compose 不再拒绝 OAuth。

- [ ] **Step 1: 写失败测试** — `authURL_includesState`（去掉 known issue 包裹）、`authURL_stateIsRandom`、`provider_oauthClientNotReady_disablesEntry`。
- [ ] **Step 2: 运行确认失败**。
- [ ] **Step 3: 实现** — state 生成/校验；ProviderSetupView 禁用并提示；Compose 移除 `.basic` 守卫。
- [ ] **Step 4: 运行确认通过**。

### Task 10: 备份排除与文件保护

**Files:**
- Modify: `Core/Sources/Account/Local/MailStore.swift`
- Test: `Core/Tests/AccountTests/MailStoreTests.swift`

- [ ] **Step 1: 写失败测试** — `store_excludesAccountDirectoryFromBackup()` 断言目录 `isExcludedFromBackup == true`；`store_protectsDatabaseFile()` 在 iOS 上断言 protection 属性，macOS 上跳过。
- [ ] **Step 2: 运行确认失败**。
- [ ] **Step 3: 实现** — 创建目录后设备份排除；数据库文件设 `completeUntilFirstUserAuthentication`。
- [ ] **Step 4: 运行确认通过**。

### Task 11: 密码框与 Keychain 防抖

**Files:**
- Modify: `Bolt/Sources/BoltUI/PasswordField.swift`
- Modify: `Thunderbird/Thunderbird/Account/Authorization/AuthorizationView.swift`

- [ ] **Step 1: 实现** — 只渲染 `SecureField` 或 `TextField` 其一；`AuthorizationView` 用 `.task(id: password)` 延迟 500ms 写入且跳过空密码。
- [ ] **Step 2: 构建确认** — App 构建通过，模拟器切明文/密文不崩溃。

### Task 12: 验证与终审

- [ ] Core 全量测试仅已知环境失败。
- [ ] App 相关测试全绿；模拟器人工检查（收信、分页、OAuth 入口、密码框、远程内容切换）。
- [ ] 整支改动终审；Critical/Important 一轮修复；Minors 记录。
