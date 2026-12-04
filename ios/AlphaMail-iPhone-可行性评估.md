# AlphaMail iPhone 版可行性评估

- 评估日期：2026-12-03
- 评估基础：官方 [thunderbird/thunderbird-ios](https://github.com/thunderbird/thunderbird-ios) 源码 `main` @ `0362cae`（2026-12-02）
- 评估方法：源码结构审阅 + 本机端口/DNS/自动配置探测 + 与 `../AlphaMail-修改说明.md` 的定制清单逐项对照
- 产品决策（2026-12-03）：**不做后台收信/推送；语言跟随系统；最低 iOS 18（与上游一致）；绿盟邮箱必须进入本版本；Gmail/微软邮箱后置到后续版本。**
- 结论：**可行，但不能从桌面代码移植；唯一现实路线是 fork 官方 Swift 客户端并重品牌。工作量集中在绿盟邮箱（POP3）与发信（SMTP 隐式 TLS），而不是界面或品牌。**

---

## 1. 结论摘要

| 维度 | 结论 |
|---|---|
| 技术路线 | 唯一现实基础是官方 `thunderbird-ios`（Swift/SwiftUI，MPL-2.0）。桌面版 comm-central 代码（Gecko/XPCOM）无法用于 iOS；Mozilla 自己也是从零重写 |
| 系统基线 | **iOS 18，与上游一致**；无需修改部署目标，沿用 Xcode 26.4 构建链 |
| 可复用资产 | 品牌资产（`icons/ios/` 现成 7 个尺寸）、12 个服务商配置数据（MVP 使用其中 10 个）、中文文案与产品裁剪决策（日历/OpenPGP/聊天在 iOS 上游本来就没有） |
| 最大缺口 | **POP3**（绿盟内/外网邮箱全部使用 POP3；上游明确不计划支持；IMAPS 实测不可用，POP3 为 MVP 硬性要求） |
| 第二缺口 | **SMTP 隐式 TLS（465）**（绿盟外网及 QQ、网易等多数国内服务商均走 465；上游 Account 层禁用且存在已知缺陷，发信功能本身也未接线） |
| 其他缺口 | 网易 IMAP `ID` 命令、收/发双密码模型、zh-Hans 缺 42 条、无离线数据库（后台收信/推送已确认不需要；Gmail/微软 OAuth 已确认后置） |
| 预估工期 | 1 名 iOS 工程师：**MVP（含绿盟 POP3、不含 Gmail/微软 OAuth）约 13–19 周**；按 20–30% 缓冲约 16–25 周；IMAPS 已实测不可用，无更短路径 |
| 最大风险 | 上游处于 pre-beta（界面含 mockup、无数据库、发信未接线、依赖全部指向 `main` 分支），fork 需要承担部分核心功能开发并持续跟上游；绿盟 POP3 无降级路径 |

### 已确认的产品决策与约束（2026-12-03）

- **收信时机**：不做后台收信与推送；仅在应用启动/回到前台时同步，并提供手动刷新。
- **语言**：跟随系统语言；不强制默认简体中文，也不做应用内语言切换，仅需补全 zh-Hans。
- **系统版本**：最低 iOS 18（与上游一致；不改部署目标，沿用 Xcode 26.4）。
- **绿盟邮箱**：必须在本版本完成（含 POP3、SMTP 465 隐式 TLS、收/发双密码）。
- **绿盟服务器**：不可更改；外网实测 IMAPS 不可用（993/143 无响应），POP3 自研为唯一路径。
- **Gmail/微软邮箱**：后置到后续版本，MVP 不包含 OAuth 流程，账户中心也不展示这两个入口。

---

## 2. 上游 thunderbird-ios 现状

### 2.1 基本信息

| 项目 | 值 |
|---|---|
| 仓库 | `thunderbird/thunderbird-ios`（GitHub） |
| 许可证 | MPL-2.0（代码可用；Thunderbird 名称/商标不可用） |
| 语言/框架 | Swift 6（tools 6.2）、SwiftUI、WebKit、SwiftNIO |
| 平台 | iOS 18+（与上游一致）；工程另含 macOS 15 目标；iPhone + iPad |
| 代码规模 | 202 个 Swift 文件，约 2.0 万行（`Core` + `Bolt` + `Thunderbird`） |
| 构建 | Xcode 26.4（上游 CI）、`xcodebuild` + SwiftPM；Fastlane 发 TestFlight（fork 沿用） |
| 测试 | 95 个测试文件；GitHub Actions 在模拟器上 build/analyze/test |
| 活跃度 | 每日提交；134 个 open issues、55 forks（2026-12-03） |
| 发布状态 | TestFlight 阶段，未上 App Store；README 声明 "not yet functional or ready for production" |
| 贡献政策 | `CONTRIBUTING.md` 仍为 "To be defined" |

官方路线图（[roadmaps.thunderbird.net/en-US/ios](https://roadmaps.thunderbird.net/en-US/ios/)）显示：账户创建与 IMAP 基础框架已完成，JMAP 探索中，完整 JMAP 与加密（OpenPGP/S-MIME）计划在 2027 年。

### 2.2 模块架构

| 模块 | 职责 | 对本项目的重要性 |
|---|---|---|
| `Bolt` | 自有设计系统（颜色、字体、表单、图标） | 重品牌时需替换色板与字体 |
| `Core/Sources/EmailAddress`、`MIME` | 地址与 MIME 解析 | 直接复用 |
| `Core/Sources/IMAP` | 基于 Apple `swift-nio-imap` 的客户端，24 个命令、IDLE、STARTTLS/SSL、PLAIN/XOAUTH2/OAUTHBEARER、Gmail 标签 | 协议层主体；**无 `ID` 命令、无 POP3** |
| `Core/Sources/JMAP` | 原生 JMAP 客户端 | 实验性，可暂不启用 |
| `Core/Sources/SMTP` | NIO 实现的 SMTP 客户端 | STARTTLS 可用；隐式 TLS 有已知缺陷 |
| `Core/Sources/Autoconfiguration` | ISPDB（autoconfig.thunderbird.net）、`autoconfig.<domain>`、`.well-known`、MX 回退 | 服务商自动配置的基础 |
| `Core/Sources/Account` | 账户模型与管理器（账户/邮箱/文件夹/统一收件箱/邮件） | 单凭据模型，需扩展 |
| `Thunderbird`（App） | 欢迎页、账户创建/授权、邮件列表、阅读、撰写、设置、Feature Flags | SwiftUI 界面层 |

关键事实（均已在源码中核实）：

- `ServerProtocol` 只有 `imap` / `jmap` / `smtp` 三种；自动配置模型中的 `pop3` 被显式映射为 `nil`（`Core/Sources/Account/Models/Server.swift`）。
- `docs/Database.md` 明确写明："Tfi doesn't plan to support configuring POP3 accounts for sending or receiving email."
- 账户以 JSON 文件持久化，密码/OAuth token 存 Keychain；邮箱与邮件每次从服务器拉取，仅存内存，无离线缓存（`AccountManager.swift`、`Database.md`）。
- 全仓库没有任何 `BGTask` / `BGAppRefresh` / `UNUserNotification` / 推送注册代码——无后台同步、无新邮件通知。
- `SMTPClient` 只在测试和账户连接测试中使用，App 的撰写界面尚未接入发信（`ComposeView` 无 SMTP 调用）。
- 阅读界面工具栏按钮为 mockup；正文用 `WKWebView.loadHTMLString`，未做远程内容拦截（跟踪像素、外部图片可直接加载）。
- zh-Hans 本地化仅 60 条，en 为 102 条（覆盖率约 59%）。
- 所有 SwiftPM 依赖指向 `branch: "main"`（swift-nio、swift-nio-imap、swift-nio-ssl 等），不是版本固定，构建可随时被上游改动影响。

### 2.3 功能矩阵

| 功能 | 状态 | 说明 |
|---|---|---|
| 账户自动配置 | ✅ | ISPDB / autoconfig 子域 / well-known / MX 回退 |
| 账户手动配置 | ✅ | 手动服务器表单 + 连接测试 |
| 多账户 | ✅ | `AccountManager` |
| IMAP 收信 | ✅ 基础可用 | 文件夹/邮件列表/正文/IDLE（前台） |
| JMAP | 🟡 实验 | Fastmail 路径 |
| SMTP 发信 | 🟡 库可用、App 未接线 | 465 隐式 TLS 被 Account 层拒绝且有已知 bug |
| POP3 | ❌ 明确不计划 | 绿盟邮箱的关键缺口，MVP 必须补齐 |
| 离线缓存/数据库 | ❌ | 规划在 2027（#395、#465） |
| 后台同步/推送 | ❌ | 无 BGTask、无通知（本项目已确认不需要） |
| 搜索 | ❌ | 未实现 |
| 附件 | 🟡 | 模型存在，阅读/撰写界面仍为早期形态 |
| 中文界面 | 🟡 | zh-Hans 60/102 条 |
| OAuth（Gmail/微软/AOL/Yahoo/Fastmail） | ✅ | 使用上游自己的 client ID（MVP 不使用） |
| Feature Flags | ✅ | 远程 JSON（GitHub Pages），可按渠道覆盖 |
| S/MIME、OpenPGP | ❌ | 上游 2027 年计划 |

### 2.4 成熟度判断

适合作为**起点**，不适合直接作为**产品**：

- 撰写/阅读界面存在大量占位实现（mockup 按钮、样例邮件）；
- 无数据库意味着大邮箱（`../AlphaMail-修改说明.md` 记录绿盟内网 Inbox 约 873 MB）无法离线使用，每次打开都要重新拉取；
- 依赖不锁定版本，fork 的构建稳定性需要自己兜底（锁定 commit 或 vendor）。

---

## 3. AlphaMail 定制需求映射

对照 `../AlphaMail-修改说明.md` 的定制清单：

| # | 桌面版定制 | iOS 对应方案 | 差距 | 估时 |
|---|---|---|---|---|
| 1 | 品牌名 AlphaMail、Bundle ID、图标 | 改 target 名、`PRODUCT_BUNDLE_IDENTIFIER`、URL Scheme；接入 `icons/ios/` 现有 7 个尺寸 | 小 | 1–2 天 |
| 2 | 默认简体中文 | **已确认：语言跟随系统**；仅需补全 zh-Hans，系统语言为中文时自动生效 | 补译 | 2–3 天 |
| 3 | 账户中心 12 个服务商入口 | 上游只有自动/手动两种流程；需新增服务商网格入口 + 本地预设（Swift 常量或自建 autoconfig 服务）。**MVP 上 10 个入口（绿盟 + 9 家 IMAP），Gmail/微软隐藏** | 中 | 2–3 周 |
| 4 | QQ / iCloud / 网易 / 移动 / 电信 / 联通 / 新浪 / 搜狐 / 阿里云 | IMAP 基本可用；网易需补 IMAP `ID` 命令；QQ/网易发信走 465 受 SMTP 缺口影响 | 中 | 2–3 周（含联调） |
| 5 | 微软 / Gmail（OAuth2） | **后续版本**：注册自有 Google / Microsoft client ID；Google 邮件域是受限 scope，需 OAuth 验证 | 后置 | 1–4 周（不计入 MVP） |
| 6 | 绿盟内网邮箱 | POP3 995 + SMTP 25 明文 + 完整地址用户名 + 单密码；需 VPN 才能访问 | **MVP 必须** | 4–6 周（协议部分） |
| 7 | 绿盟外网邮箱 | POP3 996/995 动态收件 + SMTP 465 隐式 TLS + 收/发双密码 + 本地部分用户名 | **MVP 必须** | 与 6 合并计 |
| 8 | 移除日历/任务、OpenPGP、聊天 | 上游本来就没有；不移植即可（注意不要跟进上游 2027 的加密模块） | 无 | 0 |
| 9 | 移除 Thundermail、更新/遥测/区域请求 | 删除 Thundermail OAuth provider、捐赠/关于链接改为 AlphaMail；Feature Flags 改为本地或自托管，避免上游远程配置影响 | 小 | 3–5 天 |
| 10 | 性能默认项（启动页、遥测、30 分钟收信） | Gecko pref 不适用；收信改为"应用启动/回到前台 + 手动刷新" | 无 | 0 |
| 11 | 应用图标 | `icons/ios/` 已有 20/60/76/83.5/1024 等标准尺寸，映射进 `Assets.xcassets` | 小 | 1 天 |

### 3.1 与桌面版最大的行为差异

- **系统基线**：最低 iOS 18，与上游一致；无需调整部署目标或构建工具链。
- **语言**：已确认跟随系统语言，不做强制默认中文，也不做应用内语言切换；只需保证 zh-Hans 覆盖完整。
- **同步模型**：已确认不做后台收信与推送；仅在应用启动/回到前台时同步，并支持手动刷新。与桌面版的常驻轮询不同，需要在产品说明中写清楚。
- **离线**：桌面版有完整本地存储；iOS 上游无数据库，阅读依赖实时连接。离线缓存是否纳入 MVP 仍待确认。
- **服务商范围**：MVP 为 10 家（绿盟 + QQ、iCloud、网易、移动、电信、联通、新浪、搜狐、阿里云）；Gmail/微软留待后续版本。

---

## 4. 关键缺口详析

### 4.1 POP3（绿盟邮箱，MVP 必须）

**现状**：上游在协议枚举、账户模型、界面三层都不支持 POP3，且 `docs/Database.md` 明确将其排除在路线图外。绿盟服务器不可更改，外网实测 IMAPS 不可用，因此 POP3 自研是唯一路径。

**探测结果（2026-12-03）**

端口测试（`mail.nsfocus.com` → 117.107.147.139）：

| 端口 | 服务 | 结果 |
|---|---|---|
| 993 / 143 | IMAPS / IMAP | 6 秒内无响应（EAGAIN，数据包被防火墙丢弃，而非连接被拒绝） |
| 220 / 585 | 旧 IMAP 端口 | 无响应 |
| 995 | POP3S | **开放**，TLS banner：`+OK <…@nsfocus.com>` |
| 996 | 动态收件端口 | 无响应（桌面版首选 996，失败回退 995） |
| 465 | SMTPS（隐式 TLS） | **开放**，banner：`220 nsfocus.com ESMTP` |
| 587 | SMTP submission | 无响应 |
| 25 | SMTP | 开放，banner：`220 nsfocus.com ESMTP` |

DNS 与自动配置：

- `imap.nsfocus.com`、`imaps.nsfocus.com`、`imap.mail.nsfocus.com` 均无 A/AAAA 记录；
- `_imaps._tcp.nsfocus.com`、`_imap._tcp.nsfocus.com` 无 SRV 记录；
- `autoconfig.nsfocus.com` 无解析；`https://nsfocus.com/.well-known/autoconfig/mail/config-v1.1.xml` 返回 404；Thunderbird ISPDB 无 `nsfocus.com` 条目；
- 内网 `mail.intra.nsfocus.com` 解析到 192.168.1.13；自当前网络所有测试端口无响应（EAGAIN），需在办公网/VPN 内另行验证。

结论：

- 993/143 无响应表现为防火墙丢弃，无法证明服务器完全不运行 IMAP；但服务器不可更改，**不能把 IMAPS 作为可用路径**；
- 当前唯一可用链路是 **POP3S 995 + SMTPS 465**，与桌面版配置一致。

**方案对比**：

| 方案 | 内容 | 估时 | 评价 |
|---|---|---|---|
| A. 自研 POP3 客户端 | 参照 `Core/Sources/IMAP` 结构新增 `Core/Sources/POP3`（NIO/TLS、USER/PASS、STAT/LIST/UIDL/RETR/TOP/DELE、多连接与重连） | 4–6 周（含测试） | **MVP 唯一可行方案**；长期维护成本在 fork 内 |
| B. 向上游贡献 POP3 | MPL 提交上游 | 周期不可控 | 上游路线图明确排除，被接受概率低 |
| C. 绿盟开启 IMAPS | 服务器不可更改，外网实测不可用 | —— | **不可行** |
| D. 首版不支持绿盟 | —— | —— | **已排除**：绿盟为 MVP 硬性要求 |

建议：按方案 A 立项并预留 4–6 周专门窗口。996 端口若在特定网络可用可优先尝试（失败回退 995），但不改变架构。

### 4.2 SMTP 隐式 TLS（465）与发信接线

**现状**：

- `SMTP.Server` 支持 `.tls`，`SMTPClient` 也有隐式 TLS 路径（`NIOTSClientTLSProvider`），但 `Core/Sources/Account/Models/Server.swift` 在 Account 层直接拒绝 `.tls`；
- `SendHandler.swift` 注释记录了已知缺陷：隐式 TLS 下 `EHLO` 之后出现 `ChannelPipelineError.notFound`；
- App 撰写界面未调用 `SMTPClient`，发信链路整体未实现。

**影响面**（按 `../AlphaMail-修改说明.md` 的服务商配置表）：绿盟外网、网易以及移动/电信/联通/新浪/搜狐/阿里云均配置为 465；QQ 亦通常使用 465；Gmail 同样使用 465，但已后置。iCloud 使用 587 STARTTLS，不受影响。**这是 MVP 的通用基础能力。**

**工作项**：修复/验证隐式 TLS → 解除 Account 层限制 → 撰写界面接入发送与"已发送"归档 → 失败重试与草稿。估时 2–4 周。

### 4.3 收/发双密码与凭据模型

桌面版绿盟外网：收件密码可选、默认不保存；发件密码必填、默认保存。iOS `Account` 以邮箱地址为键在 Keychain 存单一凭据，所有 `Server` 共享。需要改为 per-server 凭据（或账户级 `incomingAuthorization` / `outgoingAuthorization`），并适配授权界面。估时约 1 周。

### 4.4 网易邮箱 IMAP `ID` 命令

163/126/yeah.net 常要求客户端在登录后发送 `ID` 命令，否则返回 "Unsafe Login"。上游 IMAP 命令集中没有 `ID`。需新增命令及测试（3–5 天），并与网易实际联调。

### 4.5 OAuth（Gmail / 微软，后续版本）

- 已确认后置到后续版本；MVP 不注册 Google/Microsoft client，不阻塞工期，账户中心不展示这两个入口；
- 上游内置的 client ID 属于 Mozilla，fork 不能沿用；
- 后续版本需要：自有 Google Cloud 项目与 OAuth 同意屏幕验证（`https://mail.google.com/` 属受限 scope，可能涉及第三方安全评估，周期 1–4 周且不可控）；Microsoft Entra 应用注册，redirect URI 格式为 `msauth.<bundle-id>://auth`。

### 4.6 本地化

- 已确认语言跟随系统，不做强制默认语言，也不需要应用内语言切换；
- 工作内容仅为补全 zh-Hans（现有 60 条、缺 42 条）并覆盖新增文案（服务商入口、绿盟帮助、错误提示）。

### 4.7 收信时机与离线

- **已确认不做后台收信与推送**：仅在应用启动/回到前台时同步，并提供手动刷新；因此上游缺少 `BGTaskScheduler`/推送不构成阻塞；
- 绿盟内网邮箱仍需在打开应用前连接 VPN；
- 无数据库导致无离线阅读；自研缓存（SQLite/GRDB）是数周级工程，建议列为二期，等待上游 #395。离线缓存是否纳入 MVP 仍待确认。

### 4.8 品牌、许可证与合规

- MPL-2.0：可修改、可分发，但需保留许可证与文件头声明；修改过的文件需继续以 MPL 发布；
- Thunderbird 名称与商标不可用于产品名（与桌面版改名 AlphaMail 同理）；
- 安全合规：上游 HTML 阅读未拦截远程内容（跟踪像素），企业场景建议在二期加入远程内容默认拦截与链接保护；S/MIME 上游未实现，若绿盟要求签名/加密邮件，需要单独评估（大工程）。

### 4.9 分发方式

| 方式 | 适用 | 注意 |
|---|---|---|
| TestFlight | 内部试用（最多 100 名内部测试员；外部最多 1 万） | 构建 90 天过期；需 Apple Developer Program |
| Apple Business Manager（Custom Apps） | 企业内部员工分发 | 需公司 Apple 账号与 MDM；适合绿盟内部工具 |
| 中国大陆 App Store | 面向公众发布 | 2023 年起要求 ICP 备案；审核周期长 |
| Apple Developer Enterprise Program | 仅限符合条件的大型企业内部 | 审核严格，不适合作为默认方案 |

建议：内部使用优先 TestFlight → ABM/MDM；不建议走公开 App Store。

### 4.10 系统基线（iOS 18）

- 已确认最低 iOS 版本为 **18**，与上游默认一致；无需修改 `project.pbxproj` 的 `IPHONEOS_DEPLOYMENT_TARGET` 或 `Core` / `Bolt` 的 `.iOS(.v18)`；
- 沿用上游的 Xcode 26.4（iOS 26 SDK）构建链，CI 不需要额外工具链升级；
- 设备侧：按 Apple 官方 iOS 18 支持列表执行；无法升级到 iOS 18 的旧设备不纳入支持范围，存量可由 MDM 统计。

---

## 5. 工作量与里程碑（1 名 iOS 工程师）

| 阶段 | 内容 | 估时 | 产出 |
|---|---|---|---|
| M0 准备 | Apple Developer Program、Xcode 26.4、真机、签名配置 | 1 周 | 可构建环境 |
| M1 Fork + 重品牌 | fork 并锁定上游 commit、改 Bundle ID/名称/URL Scheme、图标、About、移除 Thundermail/远程 Feature Flags | 1–2 周 | AlphaMail.app 真机可运行 |
| M2 基础能力 | zh-Hans 补全、10 个服务商入口（绿盟 + 9 家 IMAP）与本地预设、网易 `ID` 命令 | 3–4 周 | 10 家服务商可登录收信 |
| M3 发信 | 修复隐式 TLS 465、发信接线、已发送/草稿、连接测试 | 2–3 周 | 可完整收发（不含绿盟 POP3） |
| M4 绿盟 POP3（MVP 必须） | POP3 客户端、996/995 探测、双密码模型、绿盟入口与帮助文案 | 4–6 周 | 绿盟内/外网可用 |
| M5 QA 与分发 | 回归、TestFlight/ABM、使用说明 | 2–3 周 | 内测版本 |
| 后续版本 | Gmail/微软 OAuth（自有 client、授权流程） | 1–4 周 | 不计入 MVP |

合计：**MVP（含绿盟 POP3、不含 Gmail/微软 OAuth）约 13–19 周**；按 20–30% 缓冲约 16–25 周。IMAPS 已实测不可用，无更短路径；上游 pre-1.0 变动较大，缓冲不可省略。

---

## 6. 风险清单

| 风险 | 等级 | 缓解措施 |
|---|---|---|
| 上游 API 不稳定、依赖指向 `main` | 高 | fork 后锁定 commit；锁定 SwiftPM 依赖版本或 vendor；按季度 rebase |
| 上游缺失数据库/发信，fork 需自建 | 高 | 明确 MVP 边界；发信自研；离线列二期（后台/推送已确认不做） |
| 绿盟 POP3 为硬性 MVP 要求，无降级路径 | 高 | 立即启动独立 `Core/Sources/POP3` 模块；不再依赖 IMAPS；为模块预留 4–6 周专门窗口 |
| POP3 与上游路线冲突 | 中–高 | 独立模块减少与上游 IMAP 代码耦合；锁定 fork 基线，避免频繁 rebase 影响 POP3 |
| iOS 18 基线排除无法升级的旧设备 | 低 | 统计存量设备；必要时由 MDM 统一升级，无法升级的设备不纳入支持范围 |
| 绿盟内网需 VPN | 中 | 通过 MDM 下发 VPN 配置；或仅支持外网邮箱 |
| 996 端口用途不明 | 中 | 与 IT 确认；实现时保留 996→995 回退逻辑 |
| 无离线缓存导致体验落差（无后台收信已确认） | 中 | 产品说明与培训；二期评估缓存 |
| 商标与 App Store 合规 | 低–中 | 改名 AlphaMail；内部走 TestFlight/ABM；公开上架前做 ICP 备案 |
| S/MIME 需求 | 待确认 | 若必须，需单独立项（上游 2027 才有加密计划） |

---

## 7. 移植清单（Checklist）

### 7.1 工程与品牌

- [ ] fork `thunderbird/thunderbird-ios`，锁定上游 commit（当前 `0362cae`）
- [ ] 锁定 SwiftPM 依赖版本（替换全部 `branch: "main"`）
- [ ] 修改 `PRODUCT_BUNDLE_IDENTIFIER`（如 `org.alphamail.ios`）、`PRODUCT_NAME`、显示名
- [ ] 修改 URL Scheme（现有 `net.thunderbird.ios`、`msauth.net.thunderbird.ios`）
- [ ] 配置自有 `DEVELOPMENT_TEAM`、签名与 Provisioning Profile
- [ ] 接入 `icons/ios/` 图标（含 1024、20/60/76/83.5）
- [ ] 替换 Bolt 色板/字体为 AlphaMail 品牌色（靛蓝 `#1E2464`、橙 `#FF6B2C`、纸白 `#F6F7FB`）
- [ ] 移除/替换 Thundermail OAuth、捐赠链接、关于页文案
- [ ] 关闭或自托管远程 Feature Flags
- [ ] 保留 MPL-2.0 许可证与文件头

### 7.2 账户与协议

- [ ] 新增 10 个服务商入口（绿盟 + 9 家 IMAP；Gmail/微软隐藏）
- [ ] 绿盟内网预设（POP3 995 / SMTP 25 / 完整地址 / 单密码）
- [ ] 绿盟外网预设（POP3 996→995 动态 / SMTP 465 / 本地部分 / 双密码）
- [ ] POP3 客户端（POP3S、UIDL、TOP、DELE、断线重连）
- [ ] 修复 SMTP 隐式 TLS（465）并解除 Account 层限制
- [ ] 撰写界面接入发信、已发送归档、草稿
- [ ] 网易 IMAP `ID` 命令
- [ ] per-server 凭据模型（收/发不同密码）
- [ ] 连接测试覆盖 MVP 的 10 家服务商（含绿盟）
- [ ] （后续版本）自有 Google / Microsoft OAuth client 与 redirect URI

### 7.3 本地化与体验

- [ ] 补全 zh-Hans（当前 60/102）
- [ ] 新增 AlphaMail 文案（服务商名称、绿盟帮助、错误提示）
- [x] 语言策略：跟随系统（2026-12-03 已确认）
- [ ] 决定远程内容拦截策略（企业合规）
- [ ] 明确"前台同步 + 手动刷新、无后台收信"的产品说明（离线缓存待定）

### 7.4 验证与分发

- [ ] 真机验证 MVP 的 10 家服务商登录/收信/发信（含绿盟）
- [ ] 绿盟内网 VPN 环境验证
- [ ] 回归测试（Core 95 个测试文件 + App 测试；iOS 18 基线模拟器与真机）
- [ ] TestFlight 内测
- [ ] MDM/ABM 分发配置（如需）

---

## 8. 待确认问题（需业务/IT 决策）

1. 996 端口的用途与开放条件？只在特定网络/设备可用吗？
2. 是否统一使用 MDM 管理员工设备？（最低版本已定为 iOS 18，与上游一致）
3. 离线阅读（缓存已收邮件）是否纳入 MVP？（后台收信与推送已确认不做）
4. 分发方式：TestFlight、ABM 企业内部应用，还是公开 App Store？
5. 是否需要 S/MIME 签名/加密邮件（上游未实现，需单独立项）？

---

## 附录 A：上游关键文件索引

| 主题 | 路径 |
|---|---|
| 包定义与依赖 | `Core/Package.swift`（全部依赖 `branch: "main"`） |
| 协议枚举（无 POP3） | `Core/Sources/Account/Models/Server.swift` |
| 账户模型（单凭据） | `Core/Sources/Account/Models/Account.swift` |
| 账户持久化（JSON） | `Core/Sources/Account/Managers/AccountManager.swift` |
| IMAP 实现（24 个命令） | `Core/Sources/IMAP/Commands/`、`IMAPClient.swift` |
| IMAP 认证 | `Core/Sources/IMAP/Enums/Authentication.swift` |
| SMTP 隐式 TLS 缺陷 | `Core/Sources/SMTP/Handlers/SendHandler.swift`、`Core/Sources/Account/Models/Server.swift` |
| 自动配置 | `Core/Sources/Autoconfiguration/Extensions/URL.swift`、`URLSession.swift` |
| OAuth provider 与 client ID | `Thunderbird/Thunderbird/Account/Authorization/OAuth2.swift` |
| 阅读界面（WKWebView、mockup） | `Thunderbird/Thunderbird/EmailDisplay/ReadEmailView.swift` |
| 撰写界面（未接发信） | `Thunderbird/Thunderbird/ComposeView/` |
| Feature Flags | `Thunderbird/Thunderbird/FeatureFlags/FeatureFlags.swift` |
| 中文本地化 | `Thunderbird/Thunderbird/Localization/zh-Hans.lproj/Localizable.strings` |
| 数据库/POP3 政策 | `Thunderbird/Thunderbird/Documentation.docc/Database.md` |
| 构建/签名/CI | `Thunderbird/Thunderbird.xcodeproj/project.pbxproj`、`.github/workflows/test.yml`、`shippable-builds.yml` |

## 附录 B：连通性实测方法

```bash
python3 - <<'PY'
import socket, ssl, errno
host = "mail.nsfocus.com"
for port in (993, 143, 220, 585, 995, 996, 465, 587, 25):
    s = socket.socket()
    s.settimeout(6)
    rc = s.connect_ex((host, port))
    s.close()
    print(f"{host}:{port} rc={rc} ({errno.errorcode.get(rc, rc)})")
PY
```

> 注：993/143 返回 EAGAIN 表示连接超时（被防火墙丢弃），而非服务拒绝；995/465 需用 TLS 读取 banner 才能确认服务类型。探测结果受执行网络环境影响；绿盟内网服务器（`mail.intra.nsfocus.com`，192.168.1.13）自外网不可达。
