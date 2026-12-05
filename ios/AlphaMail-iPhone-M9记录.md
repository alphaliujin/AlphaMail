# AlphaMail iPhone 版 M9 记录：全量离线同步

- 日期：2026-12-06
- 代码位置：`ios/`
- 前置提交：`a17b653b4a`（P3 收尾）
- 设计：`docs/superpowers/specs/2026-12-05-ios-full-offline-sync-design.md`（方案 C：全量本地同步）
- 计划：`.superpowers/sdd/2026-12-05-full-offline-sync/`（任务 1–12）

## 1. 交付内容

### 本地存储（MailStore，SQLite + 文件）

- 每账户一个目录（Application Support/AlphaMail/Accounts/<id>/）：`AlphaMail.sqlite` + `Mail/` 内容文件
- 系统 `libsqlite3` 自写薄封装（actor + 预编译语句，`SQLiteDatabase`），无第三方依赖
- Schema：`mailboxes`（UIDVALIDITY / UIDNEXT / HIGHESTMODSEQ / last_sync）、`messages`（元数据 + 旗标位掩码 + has_attachments）、`contents`（content_state 状态机：0 仅元数据 / 1 仅正文 / 2 完整原始邮件）、`messages_fts`（FTS5 trigram，中英文子串搜索，不足 3 字符回退 LIKE）
- 内容去重：按 `content_key`（规范化 Message-ID，缺失时 `mailbox:uid`）一份内容文件，文件名取 SHA-256；Gmail 多标签邮件只占一份空间
- 正文文件：`.eml` 完整原始邮件（30 天内）与 `.json` 仅正文（更早邮件，无附件），与 `Email(rawMessage:)` 解析路径一致
- 容量上限默认 2GB，超出按 `last_accessed` LRU 删除内容文件（元数据保留）；文件写入用 `.completeFileProtectionUntilFirstUserAuthentication`

### 同步引擎（MailSync）

- 每账户一个 `MailSync` actor；UI 经 `AsyncStream<SyncEvent>`（progress / completed / failed）观察
- **独立 IMAP 连接**：不与 UI 的 `Account` 客户端共享，SELECT 互不交错；连接数受限或认证失败时退避重试，不降级共享连接
- 触发：应用启动、下拉刷新、回到前台、前台 30 分钟定时刷新；同一账户同时只有一个同步任务，新触发合并入队
- 邮箱集合：`LIST` 全部邮箱，默认排除 Trash / Junk，包含 All Mail（Gmail 归档邮件）
- 算法：SELECT 取 UIDVALIDITY/UIDNEXT/HIGHESTMODSEQ → UIDVALIDITY 变化即删本地行从头同步 → `UID SEARCH ALL` 差异（新增按 200 一批 FETCH 头部；本地多余删除并回收内容）→ 旗标（CONDSTORE `CHANGEDSINCE`，不支持则全量/最近 30 天回退）→ 正文回填（新到旧、按 content_key 去重、可中断续跑）
- 正文回填：30 天内拉 `.complete` 整封存 `.eml`；更早从 `BODYSTRUCTURE` 找 text/plain 与 text/html 叶子按 part 拉取存 `.json`（无文本 part 时退化为整封）；入库后写 FTS（HTML 取文本）
- POP3：`LIST` + `UIDL` 差异决定新增/删除，新增 `RETR` 整封存 `.eml`；旗标仅本地（已读/星标）

### 读取与列表（离线优先）

- `EmailListView` 先从 `MailStore.messages(in:)` 读本地列表再触发同步；同步完成事件到达后重载；同步中显示进度（`sync_progress`），失败显示可重试横幅
- `Account.email(_:)` 三级回退：内容为 `.eml` → 直接返回；只有 `.json` → 用正文构造 `Email` 返回（附件为空，附件行注明需联网）；内容不存在 → 联网拉取并缓存；UIDVALIDITY 不匹配跳过缓存
- 离线时打开仅正文邮件正常显示正文；附件行在无 `.eml` 时提示需联网（本里程碑验收补上，见第 3 节）

### 搜索、通知与设置

- 已同步邮箱：本地 FTS5 查询（当前选中邮箱，300ms 防抖，按 received 排序）；未同步账户/邮箱保留服务器搜索回退（本里程碑验收接入，见第 3 节）
- 新邮件通知改由 `MailSync` 在收件箱同步完成后把列表交给 `NewMailNotifier`；首次观察只建基线，历史邮件不误报
- 设置：账户偏好页新增「离线邮件」区（已用空间、清除离线数据）；退出账户删除整个 `Accounts/<id>` 目录（含 SQLite、Mail、旧 MailboxCache / LocalMailStore），关闭池化客户端与同步引擎连接

## 2. 提交

- `0ac26141e5` Sync: add SQLite wrapper
- `9951ac66b0` Sync: add mail metadata store
- `338b202dd4` Sync: expose MailStore internals for sync extensions
- `4ae0899e63` Sync: cache message content with dedup and eviction
- `e3996dbf6d` Sync: hydrate cached bodies from the supplied email
- `be9c51bfe0` Sync: add local full-text search
- `dcb6bb8167` Sync: fetch raw body sections and changed-since flags
- `d8f0409a62` Sync: sync mailbox metadata with diff planning
- `4cec7e244a` Sync: backfill message bodies for offline reading
- `f7bcff01fe` Sync: retry partial body fetches and index html-only bodies
- `a07b878a7d` Sync: sync all mailboxes with a dedicated connection
- `5d90174c08` Sync: backfill content even when a mailbox fails
- `5f921e79ba` Sync: download POP3 mail for offline use
- `7030e17cfc` Sync: key POP3 mail by UIDL mapping instead of hashed UIDs
- `9ec2cae6a8` Sync: read mail from the local store first
- `fec47d7217` Sync: load lists from the store and sync in the background
- `421c41d637` Sync: keep POP3 lists actionable and reuse one sync connection
- `369cbaa917` Sync: manage offline storage and clean up on sign-out
- `a4479debbd` Sync: discard a deleted account's sync engine and connection
- （本次提交）Sync: verify and document full offline sync（含第 3 节验收修复与本记录）

## 3. 验收修复（任务 12）

端到端验收发现两处设计规定的行为缺失，按裁定做了最小修复并补测试：

### 3.1 超 30 天邮件的「附件需联网」提示

设计 §5.4 要求「附件行在无 `.eml` 时提示需联网」，但 `has_attachments` 列从未写入，仅正文缓存的邮件在阅读页完全没有附件行。

- `Core/Sources/Account/Models/Email.swift`：新增 `Email.hasUncachedAttachments`（默认 false）
- `Core/Sources/Account/Local/MailStoreContent.swift`：`setHasAttachments(_:for:)` 写入 messages 表；`emailContent(for:)` 的 `.body` 分支按行标记返回
- `Core/Sources/Account/Sync/MailContentBackfill.swift`：`MailSync.hasAttachments(in: BodyStructure)`（非文本叶子或 attachment disposition）；正文回填与整封回填路径都落标记
- `Thunderbird/Thunderbird/EmailDisplay/ReadEmailView.swift`：附件为空但 `hasUncachedAttachments` 时显示 `UncachedAttachmentRow`（`attachment_needs_network`，en / zh-Hans 双语）
- 测试：`MailStoreContentTests.content_bodyRoundTrip_marksUncachedAttachments`、`content_completeRoundTrip_neverMarksUncachedAttachments`；`MailContentBackfillTests.backfill_bodyWithAttachment_marksAttachmentNeedingNetwork`、`bodyStructure_detectsAttachmentDisposition`

### 3.2 离线搜索接入本地索引

设计 §5.5 要求已同步邮箱走本地 FTS5，但 `EmailListView` 仍调用服务器优先的 `Account.search`，离线时退回内存过滤（列表行无正文）导致「No Results」。

- `Core/Sources/Account/Models/Account.swift`：`search(_:in:)` 对存在已同步 mailbox 行的邮箱改用 `searchLocal`（本地 FTS），未同步邮箱保留服务器搜索
- 测试：`AccountLocalReadTests.search_usesLocalIndex_whenMailboxSynced`（含打开结果正文断言）、`search_fallsBackToServer_whenMailboxNotSynced`

## 4. 测试与验证

### 单元测试

- Core：`swift test --package-path Core --skip POP3GreetingHandlerTests` 共 **176 条测试 / 38 套件**；仅既有环境失败（`FileManagerTests.documents` ×2、`ProcessInfoTests.isTestEnvironment`、`URLTests`，纯 `swift test` 无 `XCTestSessionIdentifier`）与 4 条 `KnownIssueTests` 已知问题，无新增失败（`artifacts/task12-core-full.log`）
- `XCTestSessionIdentifier=check` 下重跑：**178 条测试 / 38 套件全部通过**（4 条已知问题除外，exit 0）（`artifacts/task12-core-check.log`）
- App：iPhone 18 Pro iOS 27.0 模拟器（`0AB4147E-4708-4CDA-9490-984F2FDCBC29`）全量 `xcodebuild test`：**84 个测试 / 15 套件全部通过**，`TEST SUCCEEDED`（`artifacts/task12-apptests.log`）
- `swift format lint --recursive Core/Sources Thunderbird/Thunderbird`：0 警告（`artifacts/task12-format.log`）

### 端到端验收（GreenMail + idb，2026-12-06）

环境：GreenMail 2.1.15 standalone（OpenJDK 27，SMTP 3025 / IMAP 3143 / REST 8080，内存存储，jar 取自 Maven Central 并重启于本机）、iPhone 18 Pro iOS 27.0 模拟器、idb 1.7.7。卸载重装（`org.alphamail.ios`）后按 `register.py` 流程注册 `alice@localhost`。

种子（`/tmp/m9-seeds/seed.py`，本轮私有脚本不入库）：

- 超 30 天邮件：IMAP `APPEND` 显式 internaldate 2026-09-15（GreenMail 把 SMTP 投递时间当 INTERNALDATE，伪造 Date 头无效），中文正文含「项目进度报告」，附 PDF
- 30 天内邮件：internaldate 2026-12-04，附 PDF
- 新邮件：SMTP 当天投递

| 验收点 | 结果 | 证据 |
|---|---|---|
| 注册后首次同步拉全元数据 + 回填 | 通过 | 3 封种子全部入列；SQLite：旧邮件 content_state=1（`.json`）+ has_attachments=1，其余 state=2（`.eml`）（`m9-e2e-initial-list.png`） |
| 首次同步不触发通知 | 通过 | 同步完成无横幅（`m9-e2e-initial-list.png`） |
| 停服重开应用，列表显示缓存邮件 | 通过 | `Offline: showing cached messages` + 3 封缓存邮件（`m9-e2e-offline-list.png`） |
| 离线打开超 30 天邮件正文 | 通过 | 中文正文完整渲染（`m9-e2e-offline-old-body.png`） |
| 超 30 天邮件附件行提示需联网 | 通过（3.1 修复） | `Attachment needs a network connection` 行（`m9-e2e-offline-old-body.png`） |
| 30 天内附件离线可看 | 通过 | 附件行 `notes.pdf`，点开 QuickLook 渲染 PDF 内容（`m9-e2e-offline-recent-attachment.png`、`m9-e2e-offline-attachment-preview.png`） |
| 离线搜索中文关键词 | 通过（3.2 修复） | 搜索「项目进度报告」仅返回旧邮件（`m9-e2e-offline-search-zh.png`） |
| 恢复服务器后增量：新邮件出现 | 通过 | `Late delivery report` / `Banner test message` 入列（`m9-e2e-incremental-new.png`） |
| 增量：服务端删除消失 | 通过 | `Welcome to AlphaMail` 从列表与 messages 表移除（`m9-e2e-incremental-deleted.png`、`m9-e2e-db-final.log`） |
| 增量：服务端旗标（已读）传播 | 通过 | `Weekly sync notes` flags=1，列表不再加粗（`m9-e2e-incremental-new.png`、`m9-e2e-db-final.log`） |
| 增量同步有新邮件时前台横幅 | 通过 | 横幅「New Mail / Banner test message」（`m9-e2e-incremental-notification.png`） |
| 首启通知授权 + 设置开关 | 通过 | 设置页「New Mail Notifications」开启（AX value 1），系统弹窗点 Allow |

驱动方式：`register.py`（账户注册）+ 本里程碑私有脚本 `/tmp/m9-seeds/m9_drive.py`（describe-all / 点击 / 搜索粘贴 / 截图，不入库）；中文输入经 `LC_ALL=en_US.UTF-8 xcrun simctl pbcopy` 长按粘贴；同步触发用下拉刷新 / 前台切换（`com.apple.Preferences` 来回切）。

### GreenMail 环境注意事项（非应用缺陷）

- GreenMail 2.1.15 的 `AUTHENTICATE` 命令实现有缺陷：内联初始响应的 `AUTHENTICATE PLAIN` 被拒绝（BAD），应用按设计回退 `LOGIN` 后正常同步（日志可见）
- GreenMail 在 SMTP 投递与 EXPUNGE 后会**主动关闭同一邮箱上的其它 IMAP 会话**（实测：广播 `* n EXISTS` 后 EOF，违反 RFC 3501）。因此每次服务端改动后应用现有同步连接会失效，下一次同步显示「Sync failed. Tap to retry」，点重试即重建连接完成增量——应用的重试恢复路径（`brokenAccounts` → 重建 `MailSync`）按设计工作，且「失败可重试横幅」本身是设计 §5.7 的内容
- 为绕过 GreenMail 的 UID 复用（EXPUNGE 后重排 UID），增量验收把「删除」与「新增 + 旗标」拆成两轮同步执行

## 5. 已知限制

- POP3 身份以 UIDL 为准：UIDL 随服务器保留策略变化时本地身份随之变化；POP3 无文件夹、无部分拉取，同步服务器保留范围内的全部整封邮件
- 超 30 天邮件的附件按设计不下载：正文可离线读，附件行提示需联网；打开时不联网升级（非目标）
- 无后台同步/推送：同步只在应用前台触发；离开期间的邮件回到前台后按一次同步统一提示
- 服务器不支持 CONDSTORE 时每次同步全量拉旗标（设计回退策略）；`BODYSTRUCTURE` 部分拉取失败保留 content_state=0 下次重试，重试时重新取 BODYSTRUCTURE
- 大邮箱分批：头部 200 UID / 删除 1000 UID / 旗标分批；首次同步可跨多次前台续跑
- 每账户正文+附件上限 2GB，LRU 淘汰元数据保留；Gmail 多标签按 content_key 去重只占一份
- 本地搜索限定当前选中邮箱；未同步邮箱回退服务器搜索
- `messages_fts` 行在 UIDVALIDITY 全量重同步后不会被删除（删除路径未清索引）：搜索按 content_key 回联 messages 表，陈旧索引行不产生结果，仅占用少量空间（后续可补清理）
- 删除账户时若该账户的 `MailboxSyncModel` 视图仍存活且同步中，其 `MailSync` actor 可能在目录删除前继续使用该目录（任务 11 已按裁定覆盖池化客户端与静态缓存，此边界保留）
- 离线修改旗标/删除、离线撰写发送（非目标）；JMAP 账户不支持；跨设备已读状态仍以 IMAP 旗标为准

## 6. 待办

- [x] 端到端验收：全历史正文、30 天附件、离线搜索、增量（新/删/旗标）、通知基线
- [x] 验收修复：超 30 天附件「需联网」提示、离线搜索接入本地索引（第 3 节）
- [ ] 大邮箱性能验收（10 万封合成元数据，记录耗时，不设硬门槛）
- [ ] `messages_fts` 陈旧行清理（可选小修）
- [ ] S/MIME、默认语言与分发合规沿用 M8 待办
