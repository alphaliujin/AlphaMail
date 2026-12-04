# AlphaMail iPhone 版 M3 记录：SMTP 隐式 TLS 与发信

- 日期：2026-12-03
- 代码位置：`ios/`（分支 `alphamail`）
- 前置提交：M2 `a1a092e`

## 完成内容

### 1. 隐式 TLS（465）修复

- `SendHandler`：`.tls` 由 Network.framework 在底层完成，不再要求管线里存在 `NIOSSLClientHandler`；`AUTH LOGIN` 在 `EHLO` 后直接发送
- `Account/Server.swift`：移除 SMTP `.tls` 的拒绝；autoconfig 的 `.ssl` 不再被强制改成 STARTTLS
- `SMTPClient` / `ConnectionSecurity` 文档同步更新

### 2. 中文邮件编码

- 正文：UTF-8 文本经 base64 编码（每行 76 字符），`Content-Type: text/plain; charset=UTF-8`、`Content-Transfer-Encoding: base64`
- 主题与显示名：非 ASCII 时使用 RFC 2047 `=?UTF-8?B?...?=`；同时去除头部的换行，避免头注入
- 新增 `Cc` 头与 `MIME-Version: 1.0`

### 3. 发信界面

- `ComposeView` 重做：发件账户选择、To/Cc/Bcc、主题、纯文本正文、发送按钮
- `ComposeDraft`：从回复/转发邮件预填主题与地址；构建 `SMTP.Email`（UTF-8/base64 正文）
- 发送通过账户的 SMTP 服务器与已保存密码；成功/失败弹窗，错误信息本地化
- 未实现：已发送文件夹 APPEND、草稿保存、富文本正文（后续）

### 4. 测试

- `SendHandlerTests`：隐式 TLS 下 `EHLO` 后发送 `AUTH LOGIN`
- `SMTPServerTests`：Account 层允许 SMTP `.tls`
- `RequestEncoderTests`：UTF-8 主题/正文编码为 RFC 2047 + base64，输出全 ASCII
- `ComposeDraftTests`：收件人/Cc/Bcc、主题、UTF-8 正文构建与无收件人报错

## 验证

- `swift format lint`：通过
- `xcodebuild build`：`BUILD SUCCEEDED`（`artifacts/m3-build3.log`）
- `xcodebuild test`：`TEST SUCCEEDED`（`artifacts/m3-tests4.log`）
  - App 29 个测试 / 6 个套件（含 `ComposeDraftTests`）
  - SMTP 11 个测试（含隐式 TLS `SendHandlerTests`、UTF-8 编码）
  - Account 测试含 465 隐式 TLS 接受；IMAP 104 个测试；仅上游 known issue #662/#665
- 限制：本机无 Simulator GUI，撰写页未手动点击验证；发送逻辑由 `ComposeDraftTests` 与构建覆盖
- 待办：真实 SMTP 账号联调（QQ/网易/绿盟外网 465），本环境无可用账号凭据

## 后续

- 真实 SMTP 账号联调（QQ/网易/绿盟外网 465）
- 已发送文件夹与草稿（需要 IMAP APPEND）
- 富文本正文与附件
- M4：POP3 客户端与绿盟内/外网
