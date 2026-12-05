# AlphaMail iPhone 版 M6 记录：收发主链路对齐（P1）

- 日期：2026-12-05
- 代码位置：`ios/`
- 前置提交：`0d9a97a431`（移除 Feed 功能）
- 计划：`docs/superpowers/plans/2026-12-05-p1-mail-core-alignment.md`
- 设计：`docs/superpowers/specs/2026-12-05-ios-macos-functional-alignment-design.md`

## 1. 交付内容

### 协议层（Core）

- IMAP SPECIAL-USE（RFC 6154）：`LIST` 返回的 `\Sent`、`\Drafts`、`\Trash`、`\Junk`、`\Archive`、`\All` 映射为邮箱角色；缺失时用英文名启发式回退
- IMAP 消息操作：`UID STORE`（已读/星标）、`UID COPY`、`UID MOVE`；`MOVE` 不可用时回退 `COPY` + `STORE \Deleted`
- IMAP 流式 `APPEND`：基于 NIOIMAP 的 `AppendCommand`/`AppendStateMachine`，支持已发送副本写入服务器
- MIME RFC 2231：非 ASCII 附件名以 `filename*=UTF-8''...` 编码发送，读取时解码；保留 ASCII `filename` 回退
- SMTP：直接发送原始 MIME 字节（`Email.rawMessage` + 点填充），支持 multipart/mixed 附件
- 本机邮件存储：按账户隔离的文件式 `LocalMailStore`（actor），已发送/草稿分别存 `.eml` 与 JSON 索引，带文件保护
- POP3 本机状态：已读/星标落本机；删除遵循 `DELE` → `QUIT` 提交语义，`QUIT` 前断线邮件会重现

### 应用层

- 账户/文件夹选择模型 `MailboxSelection`，抽屉内点击文件夹切换邮件列表
- 真实邮件列表：所选文件夹、下拉刷新、滑动删除/星标/已读、空文件夹占位
- 真实阅读页：HTML 正文、发件人/收件人/日期头部、附件列表、消息操作工具栏
- 附件：读取、QuickLook 预览、写信添加/移除（单文件 10 MB、总计 20 MB 上限）
- 撰写：发送后保存已发送副本（IMAP `APPEND`，失败回退本机；POP3 直接本机），草稿保存、继续编辑、发送后删除原草稿；部分收件人发送失败时不保存已发送副本，并在错误提示中列出失败地址
- POP3 本机「已发送」「草稿」文件夹入口（`local:sent` / `local:drafts`）
- 远程内容拦截：默认 CSP 阻止远程图片/样式，点击后重新加载；链接用系统浏览器打开

## 2. 测试与验证

### Core 单元测试

- `swift test --package-path Core --skip POP3GreetingHandlerTests`：**491 条测试通过记录（99 个套件，含参数化用例）**；明细 `artifacts/core-tests-final2.log`
- 新增套件全部通过：`AppendCommandTests`、`StoreCopyMoveCommandTests`、`ContentDispositionTests`、`LocalMailStoreTests`、`POP3LocalStateTests`、`POP3LocalMailboxTests`、`POP3DeleteSequenceTests`、`EmailRawMessageTests`、`AccountMailboxRoleTests`、`SMTPErrorTests`
- 已知失败（与本 P1 无关，仓库初始提交即存在）：
  - `FileManagerTests.documents()`、`isTestEnvironment()`：`isTestEnvironment` 依赖 `XCTestSessionIdentifier`，纯 `swift test` 下不存在；xcodebuild/XCTest 环境通过
  - 另有 5 个 `KnownIssueTests` 记录的已知问题
- `POP3GreetingHandlerTests.errorCaught_failsPromise_andLeavesThePipeline` 在 `swift test` 下永久阻塞（`context.fireErrorCaught` 从自身 context 向 head 方向发，不会回调本 handler 的 `errorCaught`，promise 永不完成）；运行全量套件时需 `--skip POP3GreetingHandlerTests`。属仓库初始提交既有测试缺陷，建议单独修复

### 应用测试与构建

- iOS 26.5 模拟器（iPhone 17 Pro，`1E5C4D61-C624-4BE1-A87B-218DCEE9599B`）全量 `xcodebuild test`：47 个测试 / 10 个套件全部通过，`TEST SUCCEEDED`（`artifacts/app-tests-final2.log`）
- 本地化键一致性：en 156 / zh-Hans 156，无缺失
- `swift format lint --recursive Core/Sources Thunderbird/Thunderbird`：0 警告
- 构建产物安装并启动成功（Welcome 界面截图 `artifacts/m6-launch.png`）

### 无法完成的验收

- 本机未安装 Colima（Docker 不可用）且无 Java，无法启动 GreenMail 本地 IMAP/SMTP 服务器
- 未安装 `idb`，无法脚本化点击注册账户与收发流程
- 因此 IMAP/APPEND/附件/草稿等 UI 流程仅由单元测试与编译验证覆盖，未在模拟器内端到端手动验收
- 未进行真机绿盟外网/内网 POP3 收发与删除验收（需要真实账号与设备）

## 3. 已知限制

- 附件全内存构建，不支持超大附件与流式上传
- 无后台收信/推送；仅启动、回前台与下拉刷新时同步
- IMAP 列表仍为整文件夹头部拉取，无分页
- POP3 仅显示最新 50 封；本机存储为文件式，后续可迁移 SQLite
- POP3 本机「已发送」「草稿」不做服务器同步
- 移动/归档仅 IMAP 且服务器具备对应角色文件夹时可用
- SMTP 逐收件人建立连接发送；中途失败会列出失败地址，但不做部分重试
- 复杂 HTML 排版、S/MIME 等留给后续阶段

## 4. 待办

- [ ] 在具备 Xcode 图形界面与 local GreenMail 的环境完成模拟器端到端验收
- [ ] 修复 `POP3GreetingHandlerTests` 错误路径测试的 promise 失败逻辑
- [ ] 提交 P1 改动（计划要求 `P1:` 前缀，每个任务一个可独立回滚提交）
