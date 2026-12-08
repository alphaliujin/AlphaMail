# AlphaMail iOS P1 加固设计（2026-12-08）

## 目标

修复 2026-12-08 七路调研中剩余的全部 P1：大体量邮箱性能门槛与低成本安全加固。

## 范围

**性能**

1. `messages(account_id, content_key)` 缺索引：同步 join 为 O(N²)，加索引。
2. 数据库未开 WAL、FTS 逐条 autocommit：启用 WAL 与 `synchronous=NORMAL`。
3. 列表整箱加载且每次打开读两遍、无分页：单次加载 + 每页 200 条 + 滚动加载更多。
4. 2GB 缓存上限从未执行：在收信与内容回填后调用 `evictIfNeeded`。
5. 阅读器每次渲染重建 HTML、base64 内联全部附件并重载 WebView：按（邮件, 是否允许远程内容）缓存渲染结果，WebView 内容不变时不重载。
6. 附件导入在主线程整文件读入：先查文件大小，再在后台读取。

**安全**

7. 链接放行任意 URL scheme：WebView 只把 http/https/mailto 交给系统。
8. CID/文件名子串替换可放大到 OOM：限制链接长度、替换次数与内联总量。
9. 手动配置默认明文、IMAP/SMTP 允许 TLS 1.0：新账户默认 TLS，TLS 最低 1.2。
10. OAuth 无 state、入口假可用、compose 拒绝 OAuth：加 state 并校验、未注册客户端时禁用入口、允许 OAuth 账户发信/存草稿。
11. 缓存邮件进入设备备份、数据库无显式文件保护：账户目录排除备份，数据库文件设 `completeUntilFirstUserAuthentication`。
12. 密码框明文 TextField 与 SecureField 同时存在、每次击键写 Keychain：只渲染当前模式，写入防抖并跳过空密码。

## 非目标

- **冷启动把数据库打开移出 MainActor。** 需要把 `Account.mailStore` 改成异步或引入预热队列，牵动全部调用方；单独立项。
- **FTS 批量事务。** 回填循环中穿插网络等待，不能跨 await 持事务；WAL + `synchronous=NORMAL` 已消除主要 fsync 成本，剩余成本在后续批量重构中处理。
- **注册 Gmail / Microsoft OAuth 客户端。** 依赖外部注册与 Info.plist 配置；本轮只保证未注册时入口不可用，注册后流程可完成。
- **POP3 TLS 版本。** 走 Network.framework 的 `NIOTSClientTLSProvider`，系统默认已是现代 TLS；IMAP/SMTP 的 NIOSSL 默认才是 TLS 1.0。

## 关键决定

### 索引与 WAL

- 索引加在 schema 数组中，`CREATE INDEX IF NOT EXISTS messages_content_key ON messages(account_id, content_key)`，既有数据库下次打开自动补建。
- `SQLiteDatabase.init` 打开后执行 `PRAGMA journal_mode=WAL` 与 `PRAGMA synchronous=NORMAL`；已有库首次打开会切换日志模式。

### 列表分页

- `MailStore.messages(in:limit:offset:)` 新增可选参数，默认行为不变；SQL 用 `LIMIT ? OFFSET ?`。
- `MailboxSyncModel` 每页 200 条（可注入以便测试），暴露 `hasMore` 与 `loadMore()`；收信后重置到第一页。
- 列表最后一行出现时触发 `loadMore()`。新邮件只在「收件」时到达，浏览期间列表稳定，offset 分页足够。

### 缓存上限

- `MailStore.defaultContentLimit = 2 GiB`，在收信成功与内容回填后调用 `evictIfNeeded(exceeding:)`；失败不影响收信。

### 阅读器渲染

- `HTMLRenderCache` 以（邮件 id、allowRemote）为键缓存 `EmailHTML.document` 结果，避免 SwiftUI 每次渲染重新做 base64 内联。
- `WebView` 的 coordinator 记录上次加载的 HTML，字符串相同则跳过 `loadHTMLString`。
- 附件导入先读 `fileSize`，超过 `ComposeDraft.attachmentLimitBytes` 直接报错；读取放到 `Task.detached`，回主线程追加。

### URL 白名单

- `EmailHTML.isAllowedLink(_:)`：仅 `http`、`https`、`mailto`。
- WebView 内部渲染仍允许 `about` / `data`；链接激活与 `target=_blank` 只在白名单内交给系统。

### 附件内联边界

- 单个链接超过 512 字节不参与替换；单个链接最多替换 1000 次；一次内联的输出超过 20 MiB 时停止并返回原文。
- 保持现有「子串替换」语义，避免改变真实邮件的 CID 解析；用上限消除放大攻击。

### TLS

- IMAP / SMTP 的 `NIOSSLContext` 配置显式 `minimumTLSVersion = .tlsv12`。
- `ManualServerSetup` 新建账户时收/发件安全开关默认开启；编辑已有账户时沿用其设置。

### OAuth

- `authURL(hint:pkce:state:)` 增加 `state` 查询项；`OAuthButton` 生成随机 state，回调后先比对 `state` 再换 token。
- `ProviderPreset.canStartOAuth` 为 false（客户端仍是占位 ID）时禁用「继续登录」并展示现有说明。
- Compose 的发信与存草稿移除「仅 basic」限制；`smtpClient()` 已能把 `.oauth` 映射为 `AUTH XOAUTH2`。

### 备份与文件保护

- `MailStore` 创建账户目录后设置 `isExcludedFromBackup = true`，并对 `AlphaMail.sqlite` 设 `completeUntilFirstUserAuthentication`。
- 覆盖同一账户目录下的内容文件；本地草稿/已发送目录也排除备份（通过账户目录统一生效）。

## 验证

- Core：`swift test --package-path Core`（已知环境失败仅 `isTestEnvironment` / `documents`）。
- App：`xcodebuild test -only-testing:ThunderbirdTests/<Suite>`。
- 模拟器：用本地 GreenMail 验证收信、分页加载、删除确认、OAuth 入口禁用文案、密码框切换；备份排除用文件属性检查。
