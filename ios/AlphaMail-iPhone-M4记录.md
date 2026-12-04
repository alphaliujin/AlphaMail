# AlphaMail iPhone 版 M4 记录：POP3 与绿盟邮箱

- 日期：2026-12-03
- 代码位置：`ios/`（分支 `alphamail`）
- 前置提交：M3 `6d3279d`

## 完成内容

### 1. POP3 模块

- 新增 `Core/Sources/POP3`：`POP3Client`（POP3S，持久连接、命令串行化）
- 支持 `USER`/`PASS`、`STAT`、`LIST`、`UIDL`、`TOP`、`RETR`、`DELE`、`QUIT`
- 点转义（dot-stuffing）在响应解析时还原；单行/多行应答、错误应答处理
- `POP3Probe.canConnect`：校验端口与凭据，用于 996→995 探测

### 2. Account 接入

- `ServerProtocol` 增加 `POP3`；`Account.EmailProtocol` 增加 `.pop3`，优先级 JMAP → IMAP → POP3
- `Account.pop3Client` 共享连接池；POP3 账户：
  - `mailboxes` 返回单个 `INBOX`（含总数）
  - `emails(in:)` 取最新 50 封的头部（`TOP n 0`），按 UIDL 标识
  - `email(_:)` 按 UIDL 定位并 `RETR` 完整邮件
  - 创建/重命名/删除/订阅邮箱明确拒绝（POP3 不支持）
- `EmailManager`、`TestResult` 支持 POP3
- 新增 RFC 822 解析（头部展开、RFC 2047 解码、地址列表、MIME 正文），中文主题/正文可正确显示

### 3. 绿盟邮箱预设

- 入口启用（原“即将支持”移除）
- 内网 `@intra.nsfocus.com`：POP3 995 TLS + SMTP 25 明文，用户名为完整地址，单密码
- 外网 `@nsfocus.com`：POP3 996→995 自动探测 + SMTP 465 隐式 TLS，用户名为 @ 前部分，收/发双密码
- 新增按服务器凭证：`incoming:` / `outgoing:` Keychain 键；发送与收信分别取用
- 添加账户时外网探测失败会提示；内网需先连 VPN

## 验证

- 构建：`BUILD SUCCEEDED`（`artifacts/m4-build3.log`）
- 测试：`TEST SUCCEEDED`（`artifacts/m4-tests5.log`）
  - App 30、Account 65、Autoconfiguration 68、EmailAddress 6、IMAP 104、JMAP 34、MIME 76、POP3 2、SMTP 11；仅上游 known issue #662/#665
  - `SRVResolverTests` 依赖公网 DNS（本环境无法解析 thundermail.com），已与既有 DNS 套件一样在测试计划中跳过
- 限制：本机无 Simulator GUI，绿盟添加流程未手动点击验收；真实绿盟账号未联调（外网 995/465、内网 995/25 + VPN）

## 后续

- 已发送文件夹与草稿（需 IMAP APPEND）
- POP3 仅取最新 50 封；如需更多，增加分页/本地缓存
- M5：QA、分发与最终验收
