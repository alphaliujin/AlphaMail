# AlphaMail iOS P0 修复设计（2026-12-08）

## 目标

修复 2026-12-08 调研中列出的 P0 缺陷：会导致丢邮件、崩溃、卡死或不可逆误删的六项问题。

## 范围

1. IMAP 共享连接上 `SELECT`/`EXAMINE` 与后续 UID 命令的序列交错。
2. POP3 连接断开后 `connect()` 不重建，收信持续失败到重启。
3. SMTP 无回复超时、每次发送泄漏一个 event loop group。
4. MIME 递归无深度上限、无 part 数上限；非 ASCII `Content-Type` 在重建头部时 `try!` 崩溃。
5. 不可逆删除（POP3、无回收站的 IMAP）无确认；退出登录无确认；"删除全部账户"不清理本地缓存。
6. （非目标）Message-ID 内容键冲突：需要改内容存储模型，单独设计，见下。

## 关键决定

### IMAP 序列锁

在 `IMAPClient` 内加一个 actor 实现的异步互斥，公开：

```swift
public func withSelectedMailbox<T>(
    _ name: Mailbox.Name,
    examine: Bool = false,
    _ body: (Mailbox.Status) async throws -> T
) async throws -> T
```

锁在 `SELECT`/`EXAMINE` 之前取得、在闭包结束后（含抛错）释放，保证"选箱 + 后续命令"是一个不被打断的序列。`Account` 中所有 SELECT/EXAMINE 后跟命令的调用点改用它：`emails(in:)`、`email(_:)`、`search(_:in:)`、`move`、`delete`、`saveDraft`、`deleteDraft`、`set(_:add:on:)`。

不选"每邮箱一条池化连接"（Android 的做法）：连接生命周期、认证、取消与上限都要重做，改动面远大于接线；同步引擎已经通过 `makeIMAPClient()` 使用独占连接，不受影响。

### POP3 重连

`connect()` 入口检查现有 channel：活跃则直接返回；已断开则 `disconnect()` 清空后重建。保持 `isConnected` 语义不变。

### SMTP 超时与资源

- 事件循环组从 `SMTPClient` 属性改为每次 `send(_:to:)` 内创建，结束时 `shutdownGracefully`，不再泄漏线程。
- 新增 `init(_ server:, logger: Logger? = nil, timeout: TimeAmount = .seconds(60))`。
- 发送会话调度超时任务，超时以新增的 `SMTPError.timedOut` 失败 `done`；成功/失败/超时都取消该任务。

### MIME 上限与安全头部

- `Part.components` 增加 `depth`，超过 32 层抛 `MIMEError.maximumDepthExceeded`。
- `Part.parts` 在切分后检查子部件数，超过 1000 抛 `MIMEError.tooManyParts`。
- `Part.headers` 不再使用 `try!`：`try?` 构造；`Content-Type` 值非 ASCII 时回退为 `application/octet-stream`，其余非法头部省略。

### 删除保护与账户清理

- `EmailActionAvailability` 新增 `isDeletePermanent`：POP3 为真；IMAP 在角色集合没有 `.trash` 时为真；JMAP 为假。
- 列表滑动删除、阅读页垃圾桶、设置页退出登录：仅在不可逆时弹 `confirmationDialog`；可逆删除保持一步完成。
- `AccountManager.deleteAccounts()` 对每个账户执行与 `delete(_:)` 相同的清理（授权、池化客户端、本地目录），再清空账户文件。

### 非目标：Message-ID 内容键

把内容键从 Message-ID 改为 per-message（例如 account+mailbox+UIDVALIDITY+UID）会破坏 Gmail 的跨文件夹去重（现有测试 `content_dedupsFile_forTwoMailboxRows` 明确固定了该行为），并需要内容状态、FTS 行与现有缓存的迁移。仅加"头部指纹"不能防伪造。需要单独决定：per-message 键 + 内容文件按字节哈希去重，或接受现有信任模型。本批不改。

## 验证

- `cd Core && swift test` 全绿（已知两个 XCTest 环境测试与一个 zh 日期测试除外）。
- 模拟器构建通过；不可逆删除弹确认、可逆删除不弹。
