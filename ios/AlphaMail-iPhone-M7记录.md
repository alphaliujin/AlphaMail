# AlphaMail iPhone 版 M7 记录：账户与配置对齐（P2）

- 日期：2026-12-05
- 代码位置：`ios/`
- 前置提交：`a69d10dd34`（P1：收发主链路对齐）
- 计划：`docs/superpowers/plans/2026-12-05-p2-account-config-alignment.md`
- 设计：`docs/superpowers/specs/2026-12-05-ios-macos-functional-alignment-design.md`

## 1. 交付内容

### 账户与配置

- 多域名预设：QQ（`@qq.com` / `@foxmail.com` / `@vip.qq.com`）、iCloud（`@icloud.com` / `@me.com`）、网易（`@163.com` / `@126.com` / `@yeah.net`），共用一个「账号 + 后缀」选择器；粘贴完整地址时自动拆分；每个域名使用各自的服务器主机
- 新增账户偏好页（设置 → 账户）：显示名称、签名、POP3 服务器保留策略、是否保存收件密码
- POP3 保留策略：永不删除或保留 N 天（1–365）；按本机首次见到邮件的 UIDL 时间计算过期，`DELE` 后以 `QUIT` 提交，失败时邮件保留
- 收件密码可选不保存：关闭后仅保存在内存中，退出应用即失效，并删除钥匙串中的旧副本
- 前台每 30 分钟自动刷新邮件列表与统一收件箱；回到前台时也刷新
- Gmail、Microsoft 预设入口：OAuth2 登录，客户端 ID 可通过 `Info.plist` 的 `AlphaMailGoogleClientID` / `AlphaMailMicrosoftClientID` 覆盖；仍使用上游占位 ID 时界面显示注册提示

### 撰写与协议

- 富文本正文编辑器（加粗 / 斜体 / 下划线），HTML 与 `NSAttributedString` 双向转换；打开 HTML 邮件或草稿时预填 HTML，纯文本邮件转义后预填
- 签名：账户偏好页编辑纯文本签名，撰写页只读展示，发送时同时追加到纯文本与 HTML 正文
- 正文使用 `multipart/alternative`（纯文本 + HTML），有附件时外层为 `multipart/mixed`
- SMTP `AUTH XOAUTH2`：OAuth 账户直接以访问令牌登录后进入 `MAIL FROM`
- 修复 Account → SMTP 桥接：此前忽略账户服务器的连接安全与端口（总是 STARTTLS:587），现在原样传递；OAuth 账户不再被拒绝

## 2. 测试与验证

### 提交

- `fb1348075d` 多域名预设
- `687b117ffc` POP3 首次见到日期与保留截止
- `67dfa82fa9` POP3 保留删除 + `QUIT`
- `8346dfa14e` 账户偏好与保留选项
- `dc2ef5aea5` 收件密码不保存
- `fce7993677` 前台 30 分钟刷新
- `a64c306d7c` 签名与 `multipart/alternative`
- `27a016297e` 富文本编辑器与 HTML 转换
- `e727955876` 撰写页接入富文本、签名
- `579fc25b88` SMTP XOAUTH2
- `048e2e1350` Gmail / Microsoft OAuth 入口

### Core 单元测试

- `swift test --package-path Core --skip POP3GreetingHandlerTests`：**515 条测试通过记录（104 个套件，含参数化用例）**，明细 `artifacts/p2-core-tests.log`
- 新增/更新套件：`POP3RetentionTests`、`POP3DeleteSequenceTests`、`LocalMailStoreTests`、`AuthorizationTests`、`RequestEncoderTests`、`SendHandlerTests`、`SMTPServerTests`、`KnownIssueTests`
- 仅剩既有环境失败：`FileManagerTests.documents()`、`isTestEnvironment()`（纯 `swift test` 无 `XCTestSessionIdentifier`；XCTest 环境通过），以及 `KnownIssueTests` 记录的既有已知问题
- `POP3GreetingHandlerTests.errorCaught_failsPromise_andLeavesThePipeline` 仍会在 `swift test` 下永久阻塞，运行全量套件时继续 `--skip POP3GreetingHandlerTests`

### 应用测试与构建

- iOS 27.0 模拟器（iPhone 18 Pro，`0AB4147E-4708-4CDA-9490-984F2FDCBC29`）全量 `xcodebuild test`：**69 个测试 / 12 个套件全部通过**，`TEST SUCCEEDED`（`artifacts/p2-app-tests2.log`）
- `AutoRefreshTests.run_callsActionRepeatedly_untilCancelled` 原先依赖固定 sleep，全量并发下偶发失败；已改为等待首次回调并等待任务结束后再断言
- 本地化键一致性：en 172 / zh-Hans 172，无缺失；QQ 授权码、iCloud App 专用密码、网易客户端授权码、Gmail/微软 OAuth 说明、绿盟内外网提示均中英对应
- `swift format lint --recursive Core/Sources Thunderbird/Thunderbird`：0 警告（`artifacts/p2-format-lint.log`）
- 构建、安装并启动成功：`artifacts/m7-welcome.png`（`artifacts/p2-app-build.log`）

### 无法完成的验收

- Gmail / Microsoft OAuth 登录未能端到端验证：AlphaMail 尚未注册自己的 OAuth 客户端，上游 Thunderbird 客户端 ID 不接受本应用的 redirect URI
- 本轮未运行 GreenMail / idb 端到端收发验收，富文本、签名、保留策略的 UI 流程仅有单元测试与编译验证

## 3. OAuth 客户端注册阻塞

要让 Gmail / Microsoft 登录真正可用，需要：

- Google Cloud 项目：OAuth 客户端类型 iOS，Bundle ID `org.alphamail.ios`；redirect URI 为 `org.alphamail.ios:/oauth2redirect`；把客户端 ID 填入 `Info.plist` 的 `AlphaMailGoogleClientID`
- Microsoft Entra 应用：redirect URI 为 `msauth.org.alphamail.ios://auth`；把客户端 ID 填入 `AlphaMailMicrosoftClientID`
- 未填写时 `ProviderPreset.oauthClientNeedsRegistration` 为真，OAuth 登录页显示 `oauth_client_registration_needed` 警告，但入口不被禁用

## 4. 已知限制

- 富文本仅支持加粗 / 斜体 / 下划线；列表、颜色、内嵌图片等尚未实现
- HTML 通过 `NSAttributedString` 往返转换，复杂邮件排版会被系统规范化
- 签名为纯文本，只读展示并追加到正文末尾，不能在单封邮件中临时编辑
- Gmail 预设的后缀选择器只有 `@gmail.com`；`@googlemail.com` 地址需走手动配置
- 自动刷新只在应用前台运行，无后台收信或推送
- POP3 保留策略依赖本机首次见到邮件的时间；从未同步到的旧邮件不会被计入；修改设备时钟会影响截止判断
- SMTP XOAUTH2 未处理服务器返回 334 错误挑战时的空行确认，失败会表现为通用响应错误
- OAuth 账户的 SMTP 使用账户配置的安全方式与端口（Gmail 465 TLS、Microsoft 587 STARTTLS），不会自动探测

## 5. 待办

- [ ] 注册 AlphaMail 自有的 Google / Microsoft OAuth 客户端并填入 `Info.plist`
- [ ] 在具备 GreenMail / idb 的环境完成多域名账户、富文本、签名与保留策略的端到端验收
- [ ] 为 SMTP XOAUTH2 补充 334 挑战处理
- [ ] 评估附件流式上传与后台刷新
