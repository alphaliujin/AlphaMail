# AlphaMail iOS 全量离线邮件同步设计（方案 C）

- 日期：2026-12-05
- 状态：待评审
- 相关：`2026-12-05-ios-macos-functional-alignment-design.md`（P3 离线缓存的轻量版本）、`AlphaMail-iPhone-M8记录.md` 第 4 节（A/B/C 评估）

## 1. 背景与目标

P3 只缓存邮箱列表元数据：离线能浏览列表，但打开邮件正文、附件仍需网络。本设计把离线能力提升到桌面级：

- 全部历史邮件的**元数据与正文**同步到本地，离线可读
- **最近 30 天的附件**自动下载，离线可看；更早的附件在首次打开时联网下载并缓存
- 离线全文搜索（本地索引）
- 重新联网后增量同步新邮件、旗标变化与删除

已确认的范围决定（2026-12-05）：

- 同步范围：**全部历史**
- 附件策略：**仅最近 30 天自动下载，更早按需**

## 2. 方案取舍

| 方案 | 结论 |
|---|---|
| A. 按需缓存（打开时落盘） | 成本最低，但只有打开过的邮件可离线读，不满足"全部历史" |
| B. 预取最近 N 封 | 覆盖有限，且每封含附件，带宽不可控 |
| **C. 全量本地同步** | **采用**：全部历史正文本地化，附件按 30 天窗口分层；工程量大，但一次性建立本地索引后，列表、阅读、搜索都走本地，体验与桌面一致 |

## 3. 目标与非目标

**目标**

1. 首次启动后后台完成元数据同步；正文按新到旧回填；完成前列表逐步可用
2. 离线打开任意已同步历史邮件可读正文；30 天内附件离线可看
3. 离线搜索覆盖已同步的正文
4. 增量同步：新邮件、旗标（已读/星标）、删除、UIDVALIDITY 变化
5. 存储可控：容量上限、LRU 淘汰正文、设置页显示占用并可清除
6. 退出账户时删除该账户全部本地数据

**非目标（本轮不做）**

- 离线撰写/发送与发件箱队列；离线修改旗标/删除的待同步队列（离线时保持现有"隐藏滑动操作"）
- 后台推送/后台同步；同步只在应用前台触发
- JMAP 账户（当前不支持）
- 未联网打开过的、30 天以前邮件的附件离线查看
- 跨设备已读状态同步（仍以 IMAP 旗标为准）

## 4. 约束

- Swift 6、iOS 18、SwiftPM `Core` 包（同时支持 macOS 15）
- 不新增第三方依赖；SQLite 使用系统 `libsqlite3`（Apple SDK 自带 `SQLite3` 模块）
- 同步在应用前台运行；无后台任务、无推送
- 现有 API 尽量复用：IMAP `select/examine/fetch/search`、`SectionSpecifier` 支持按 part 取正文、`Email(rawMessage:)` 解析原始邮件
- 依赖已支持 `UIDNEXT`、`HIGHESTMODSEQ`、`CHANGEDSINCE` 的语法与解析，可直接使用

## 5. 架构

### 5.1 存储：MailStore（SQLite + 文件）

每账户一个目录：

```
Application Support/AlphaMail/Accounts/<accountID>/
  AlphaMail.sqlite                 元数据、正文索引与全文索引
  Mail/<content-key>.eml           完整原始邮件（30 天内或按需缓存）
  Mail/<content-key>.json          仅正文（更早邮件，无附件）
```

- **SQLite**：系统 `libsqlite3`，SwiftPM 中给 Account target 加 `.linkedLibrary("sqlite3")`；自写薄封装（actor + 预编译语句），不引第三方库
- **FTS5**：`tokenize='trigram'`（SQLite ≥ 3.34，iOS 18 满足），支持中英文子串搜索；查询不足 3 字符时回退 `LIKE`
- **原始邮件**：`.eml` 与现有 `Email(rawMessage:)` 解析路径一致，保留完整 MIME，附件无需另存
- **仅正文**：`.json` 存 `EmailBody` 的 html/text（由 BODYSTRUCTURE 找到文本 part 后按 part 拉取），供离线显示；附件不下载
- **内容去重**：Gmail 同一封邮件会出现在 Inbox 与 All Mail（以及各标签）中。内容按 `content_key`（有 `Message-ID` 时用其规范化值，否则 `mailbox:uid`）存一份，邮箱行只保存 UID 与旗标；文件名用 `content_key` 的 SHA-256，避免非法字符与路径过长
- 文件写入使用 `.completeFileProtectionUntilFirstUserAuthentication`，与 `LocalMailStore` 一致

Schema：

```sql
CREATE TABLE mailboxes (
  account_id TEXT NOT NULL, name TEXT NOT NULL, role TEXT,
  uid_validity INTEGER NOT NULL DEFAULT 0, uid_next INTEGER,
  highest_modseq INTEGER, last_sync REAL,
  PRIMARY KEY (account_id, name)
);

CREATE TABLE messages (
  account_id TEXT NOT NULL, mailbox TEXT NOT NULL, uid INTEGER NOT NULL,
  content_key TEXT NOT NULL,
  message_id TEXT, thread_id TEXT, in_reply_to TEXT,
  addresses BLOB,              -- from/to/cc/bcc/sender/replyTo 的 JSON
  subject TEXT, sent REAL, received REAL,
  flags INTEGER,               -- 位掩码：seen/flagged/answered/deleted/draft
  size INTEGER, has_attachments INTEGER,
  PRIMARY KEY (account_id, mailbox, uid)
);
CREATE INDEX messages_received ON messages(account_id, mailbox, received DESC);

CREATE TABLE contents (
  account_id TEXT NOT NULL, content_key TEXT NOT NULL,
  content_state INTEGER,       -- 0 仅元数据；1 仅正文；2 完整原始邮件
  content_path TEXT, last_accessed REAL,
  PRIMARY KEY (account_id, content_key)
);

CREATE VIRTUAL TABLE messages_fts USING fts5(subject, body, tokenize='trigram');
```

### 5.2 MailSync（同步引擎）

- 每账户一个 `MailSync` actor；UI 通过 `AsyncStream<SyncEvent>`（进度、完成、错误）观察
- **独立连接**：`MailSync` 为账户单独建立一条 IMAP 连接，不与 UI 的 `Account` 客户端共享。现有 `IMAPClient` 的队列只串行单条命令，不同邮箱的 SELECT 会与 UI 的 EXAMINE/FETCH 交错，导致读到错误邮箱；独立连接让同步与界面读取互不阻塞（每账户最多两条连接）
- 连接数受限或认证失败的服务器：同步任务退避重试，不降级为共享连接（避免正确性问题）
- 触发：应用启动、下拉刷新、回到前台、前台 30 分钟定时刷新
- 同一账户同时只有一个同步任务；新触发合并到进行中的任务；任务可取消
- 邮箱集合：`LIST` 返回的所有邮箱，默认排除 `\Trash`、`\Junk`；**包含 `\All`**（Gmail 中未打标签的归档邮件只存在于 All Mail），跨邮箱内容按 `content_key` 去重
- POP3 账户同样纳入：POP3 无文件夹、无部分拉取，同步服务器保留范围内的全部邮件（`LIST`/`UIDL` + `RETR` 整封），以 `.eml` 存储；30 天附件规则对 POP3 不适用（整封即全部附件）
- 顺序：先元数据（逐步可浏览），再正文回填（新到旧）

### 5.3 同步算法（每个 IMAP 邮箱）

1. `SELECT` 取 `UIDVALIDITY`、`UIDNEXT`、`HIGHESTMODSEQ`
2. 若 `UIDVALIDITY` 与本地不同（或首次同步）：删除该邮箱本地行，从头同步；无其他邮箱引用的内容随之回收
3. `UID SEARCH ALL` 得到服务器 UID 集合：
   - 新 UID → 按 200 个一批 `FETCH ... (.header)` 取头部与 `BODYSTRUCTURE`，写元数据与 `content_key`
   - 本地有、服务器没有 → 删除该邮箱的行；内容若不再被任何行引用则回收
4. 旗标：
   - 服务器支持 `CONDSTORE`：`FETCH (FLAGS) CHANGEDSINCE <highest_modseq>` 增量更新，保存新的 HIGHESTMODSEQ
   - 不支持：每次同步拉取最近 30 天 UID 的旗标；每次应用启动做一次全量旗标同步（分批）
5. 正文回填队列（按 `contents` 去重，新到旧）：
   - `received` 在 30 天内：拉 `.complete` 整封 → 存 `.eml`（content_state=2）
   - 更早：从 `BODYSTRUCTURE` 找 `text/plain` 与 `text/html` 叶子 part，只拉这些 part → 存 `.json`（content_state=1）
   - 可中断续跑（content_state 驱动）
6. 搜索索引：正文入库后写入 FTS（subject + plain text；HTML 取文本）

POP3 同步：`LIST` + `UIDL` 差异决定新增/删除；新增邮件 `RETR` 整封写 `.eml`；旗标仅本地（已读/星标），保留策略沿用 P2 的删除与 `QUIT` 提交。

### 5.4 读取与列表（离线优先）

- `EmailListView` 先从 `MailStore.messages(in:)` 读本地列表并显示，再触发同步；同步完成事件到达后重载
- 首次同步完成前，界面显示同步进度（如"正在同步 1,234 / 10,000"）与不完整提示
- `Account.email(_:)` 改为：
  1. 内容为 `.eml` → `Email(rawMessage:)` 直接返回
  2. 内容只有 `.json` → 用正文构造 `Email` 返回（附件为空，列表注明"附件需联网"）；联网时并行拉取整封并升级为 `.eml`
  3. 内容不存在 → 联网拉取并缓存
- 离线时打开仅正文邮件正常显示正文；附件行在无 `.eml` 时提示需联网
- **新邮件通知**：改由 `MailSync` 在每次收件箱同步完成后把最新收件箱列表交给 `NewMailNotifier`，不再由列表读取触发；首次同步通过既有的"首次观察只建基线"规则保持静默，历史邮件不会误报

### 5.5 搜索

- 已同步邮箱：本地 FTS5 查询（**当前选中的邮箱**，与现有交互一致），300ms 防抖，结果按 received 排序；查询通过 `mailbox` 过滤
- 尚未同步完成的账户/邮箱：保留现有服务器搜索作为回退
- 搜索结果直接来自 `messages` 表，按 UID 打开走本地读取路径
- 按账户全局搜索留作后续扩展（结果需要展示所属邮箱）

### 5.6 容量、淘汰与安全

- 每账户正文+附件默认上限 **2GB**（可后续做成设置项）；超限按 `contents.last_accessed` LRU 删除正文文件（`.eml`/`.json`），元数据保留，下次打开重新下载
- 附件不单独设限：30 天窗口内的 `.eml` 计入同一上限
- 内容去重让 Gmail 的多标签邮件只占一份空间
- 删除账户：`AccountManager.delete(_:)` 删除整个 `Accounts/<id>` 目录（含 SQLite、Mail、旧 MailboxCache、LocalMailStore），并关闭连接
- 本地数据不额外加密，依赖 iOS Data Protection；与桌面本地邮件一致

### 5.7 UI 集成

- 同步状态：列表顶部轻量进度/完成提示；失败显示可重试横幅
- 设置：账户偏好页新增"离线邮件"区（已用空间、清除离线数据、同步范围说明）
- 现有 `MailboxCache` 在 C1 后停止写入；本地 store 有数据时优先，未同步账户仍可回退到 `MailboxCache`
- 通知（P3）不变：仍基于前台同步后的新邮件检测（见 5.4）

## 6. 错误与边界

- 服务器不支持 `CONDSTORE`：走回退旗标策略（第 5.3 节）
- `BODYSTRUCTURE` 缺失或解析失败：退化为整封拉取（content_state=2）
- 部分 part 拉取失败：保留 content_state=0，下次重试；不阻塞其他邮件
- 同步中断：`SEARCH ALL` + `content_state` 幂等，重跑安全
- 空邮箱 / 仅删除：正常更新，不触发全量
- 网络切换/Wi-Fi 限制：本轮不做仅 Wi-Fi 开关
- 大邮箱（10 万封）：元数据分批 200 UID；旗标分批 1000 UID；首次同步可跨多次前台运行续跑
- 服务器拒绝第二条 IMAP 连接：同步退避重试并提示，不使用共享连接

## 7. 分期实施

| 阶段 | 交付 | 预估 |
|---|---|---|
| C1 存储与本地列表 | SQLite 封装、schema、MailStore CRUD（含 contents 去重）、列表读本地、INBOX 元数据同步、进度事件 | 4 天 |
| C2 增量与多邮箱 | SEARCH ALL 差异、旗标（CONDSTORE + 回退）、删除与内容回收、UIDVALIDITY、邮箱集合、POP3 同步、同步状态 UI | 4 天 |
| C3 正文与附件 | 文本 part 拉取与 `.json`、30 天内 `.eml`、读取路径三级回退、附件可用性提示、通知改由同步触发 | 4–5 天 |
| C4 搜索与设置 | FTS5 trigram、按邮箱离线搜索、存储占用/清除、账户删除清理、LRU 淘汰 | 2–3 天 |
| C5 验收与文档 | GreenMail 端到端（全历史正文、30 天附件、离线搜索、增量）、大邮箱性能、文档 | 2 天 |

合计约 3 周。

## 8. 测试策略

- 单元：SQLite 封装、MailStore CRUD 与内容去重、差异计划（新/删/旗标）、content_state 状态机、LRU 淘汰、FTS 查询（中英文、短查询回退）
- IMAP 线上格式（CommandExchange）：按 part 的 `FETCH BODY.PEEK[...]`、`SEARCH ALL`、`CHANGEDSINCE`
- 应用测试：列表离线加载、读取三级回退、搜索走本地、首次同步不触发通知
- 端到端：沿用 `.agents/skills/local-imap-sim`（GreenMail）：全历史种子（>30 天用伪造 Date 的邮件）、30 天内附件、停服后打开正文与附件、离线搜索、恢复后新增/删除/旗标增量
- 性能：10 万封合成元数据的首次同步与搜索响应（记录耗时，不设硬门槛）

## 9. 设计裁定（2026-12-05，builder 审查后）

- **连接模型**：同步使用独立的 IMAP 连接；不共享 UI 连接、不加全局邮箱锁
- **POP3**：纳入全量同步，语义简化为"服务器保留范围内全部整封邮件"
- **Gmail All Mail**：包含 `\All`，按 `content_key` 去重，避免归档邮件丢失与重复存储
- **搜索范围**：本地搜索限定当前选中邮箱，与现有交互一致
- **通知基线**：通知由同步事件驱动，首次同步静默

## 10. 留给 builder 的决定

- SQLite 封装的具体 API 形状（语句缓存、错误映射）
- FTS 正文入库时机（解析完成即写 vs 批量事务）
- 同步进度的刷新节流（避免每封邮件触发 UI 更新）
- `content_key` 规范化细节（`Message-ID` 缺失时用 `mailbox:uid`）

## 11. 需要确认的事项

- 默认排除 `\Trash`、`\Junk`、包含 `\All` 的邮箱集合是否符合预期
- 每账户 2GB 正文+附件上限是否合适（后续可做成设置项）
