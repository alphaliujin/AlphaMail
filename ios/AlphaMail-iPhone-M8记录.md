# AlphaMail iPhone 版 M8 记录：桌面级能力对齐（P3）

- 日期：2026-12-05
- 代码位置：`ios/`
- 前置提交：`b2b41032f6`（P2 收尾）
- 计划：`docs/superpowers/plans/2026-12-05-p3-desktop-capabilities.md`
- 设计：`docs/superpowers/specs/2026-12-05-ios-macos-functional-alignment-design.md`

## 1. 交付内容

### 搜索

- IMAP `UID SEARCH`（`TEXT` 关键字）；非 ASCII 查询自动带 `CHARSET UTF-8`
- 列表搜索框 300ms 防抖；搜索前选中当前邮箱，结果按 UID 拉取头部并按新到旧排列
- 服务器不支持搜索（JMAP，或 IMAP 搜索失败）时回退为本地过滤已加载列表
- `Email.matches` 匹配主题、发件人 / 收件人地址与姓名、正文 / 摘要，大小写不敏感；无结果时显示 `search_no_results`

### 离线缓存

- 每账户 / 邮箱一份 JSON 缓存（Application Support/AlphaMail/Accounts/<id>/MailboxCache），只存列表元数据（地址、主题、日期、旗标、UID）；缓存键对邮箱名中的非字母数字做转义，不同邮箱互不覆盖；损坏文件按空处理
- 刷新成功即写缓存；刷新失败且存在缓存时显示缓存列表并加 `offline_cached_mail_banner`，同时隐藏滑动操作
- 搜索失败时回退到本地过滤，离线状态仍可搜索已加载邮件

### 通讯录与地址补全

- 撰写页地址栏读取系统通讯录（`CNContactStore`，首次使用请求权限），按地址前缀、姓名前缀、地址包含、姓名包含打分，去重并排除已添加地址，最多 8 条
- 权限被拒绝或通讯录为空时静默回退为手动输入，不重复弹权限框
- `Info.plist` 增加 `NSContactsUsageDescription`

### 前台新邮件通知

- `NewMailTracker` 以账户 + 邮箱为键保存邮件 id 基线：首次观察只建基线；之后返回新增邮件
- `NewMailNotifier` 在每次收件箱刷新成功后观察列表；开关开启且确实有新邮件时立即投递本地通知（标题 / 正文本地化，正文为新邮件主题）
- `UNUserNotificationCenterDelegate.willPresent` 返回 `[.banner, .sound]`，前台也显示横幅
- 设置「通用」新增「新邮件通知」开关，默认关闭；打开时请求系统授权，被拒绝则开关回弹并提示；关闭不撤销系统授权
- 开关关闭时仍更新基线，避免开启后把存量邮件当作新邮件

### 明确不纳入本轮

- S/MIME：上游 Thunderbird iOS 尚未实现，作为独立工程评估
- 默认语言与分发合规：属于产品决策（跟随系统语言；分发渠道与合规要求），待定

## 2. 测试与验证

### 提交

- `3891ceb191` IMAP UID SEARCH 命令
- `899d996504` 邮箱搜索 API
- `9d2ac11d2a` 邮箱列表离线缓存
- `e52a913dc4` 搜索与离线回退接入列表
- `d90ea0dbee` 通讯录地址匹配
- `872f69f346` 撰写页地址补全
- `e030eac377` 新邮件检测
- `6edd562fab` 前台新邮件通知与设置开关

### 单元测试

- Core：`swift test --package-path Core --skip POP3GreetingHandlerTests` 共 533 条测试（8 个测试目标）；除既有环境失败 `FileManagerTests`（纯 `swift test` 无 `XCTestSessionIdentifier`）与 `KnownIssueTests` 记录的已知问题外全部通过，明细 `artifacts/p3-core-tests.log`
- 新增套件：IMAP 搜索命令、`Email.matches` / `Account.search`、`MailboxCache`、`AddressSuggestions`、`NewMailTracker`
- App：iOS 27.0 模拟器（iPhone 18 Pro，`0AB4147E-4708-4CDA-9490-984F2FDCBC29`）全量 `xcodebuild test`：**77 个测试 / 14 个套件全部通过**，`TEST SUCCEEDED`（`artifacts/p3-task8-test.log`）
- `swift format lint --recursive Core/Sources Thunderbird/Thunderbird`：0 警告（`artifacts/p3-format-lint.log`）

### 本地化

- en 与 zh-Hans 各 179 个键，键集合一致；新增搜索、离线、通讯录与通知文案均双语
- 既有缺口：`DrawerView` 的 `dismiss` 无障碍标签没有对应文案（非本里程碑引入）

### 手动验证与端到端验收（GreenMail + idb，2026-12-05）

- 环境：GreenMail 2.1.15 standalone（OpenJDK 27，SMTP 3025 / IMAP 3143，内存存储）、iPhone 18 Pro iOS 27.0 模拟器、idb 1.7.7
- 构建、安装并启动成功：`artifacts/m8-launch.png`（Welcome 页，无测试账户）
- 账户注册：Welcome → 手动配置 → `alice@localhost`，收件箱显示种子邮件
- 搜索（英文）：搜索 `Hello` 只返回主题匹配的邮件
- 搜索（中文）：搜索 `项目进度报告` 经 `UID SEARCH CHARSET UTF-8` 命中正文含该词的邮件（`artifacts/m8-e2e-search-zh.png`）
- 离线：停止 GreenMail 后下拉刷新 → 显示 `Offline: showing cached messages` 与 3 封缓存邮件；离线搜索 `Hello` 仍然只返回本地匹配项（`artifacts/m8-e2e-offline.png`）
- 通知（授权）：打开「新邮件通知」并允许系统权限，发送新邮件后下拉刷新 → 前台横幅「New Mail / Notification test」（`artifacts/m8-e2e-notification.png`）
- 通知（拒绝）：卸载重装重置授权后选择 Don't Allow → 开关自动回弹并在设置页弹出「Notifications Unavailable」提示（`artifacts/m8-e2e-notification-denied.png`）
- 验收后重启 GreenMail 并重新投递种子邮件，应用恢复在线
- 驱动脚本：`.agents/skills/local-imap-sim/scripts/register.py` 已更新到 P2 之后的账户中心流程（provider 列表 → Manual Account Setup）；中文输入通过模拟器剪贴板粘贴完成（`idb ui text` 不支持非 ASCII，且 `simctl pbcopy` 需要 UTF-8 locale）

## 3. 已知限制

- 搜索只作用于当前邮箱；IMAP 服务端搜索结果受服务器支持范围限制
- 缓存只有列表元数据：离线时可以浏览邮箱列表，但打开邮件正文、附件仍需网络
- 搜索回退只在已加载 / 已缓存列表内匹配，不覆盖服务器上未加载的邮件
- 通讯录仅按姓名与地址匹配，不支持按组或最近联系人排序
- 前台通知只在应用前台轮询刷新时触发；没有后台收信或推送，离开应用期间的邮件会在回到前台后按一次刷新统一提示
- 通知正文取最新一封新邮件的主题；多封新邮件不合并计数
- S/MIME、默认语言与分发合规不在本轮范围

## 4. 正文与附件缓存评估（2026-12-05）

列表只取头部（IMAP `BODYSTRUCTURE` / POP3 `TOP 0`），正文与附件在 `Account.email(_:)` 中整封拉取（IMAP `BODY.PEEK[]`、POP3 `RETR`），读完即丢。打开一封邮件本来就会下载整封邮件，因此落盘缓存不增加网络成本。

- **方案 A（推荐）：按需缓存。** 每次成功拉取整封邮件时落盘（信封 + 正文 + 附件），网络失败时回退到缓存。零额外带宽，附件自然覆盖，POP3 不再重复下载；只有打开过的邮件可离线读。
- **方案 B：预取最近 N 封。** 刷新后预取最新若干封；带宽与电量随收件量增长，需按 `BODYSTRUCTURE` 大小跳过超大邮件，另加开关。
- **方案 C：全量本地同步。** 桌面级完全离线；需要增量同步与存储管理，属于独立工程。

要点：缓存键为账户 + 邮箱 + `UIDVALIDITY` + UID，失效随之作废；只对网络错误回退，UIDVALIDITY 变化与认证失败仍报错；每账户默认 200MB、单封 25MB 上限，LRU 淘汰；文件保护与 `LocalMailStore` 一致；退出账户时删除整个账户目录（当前 `AccountManager.delete(_:)` 不清理 Application Support，需一并修复）。估计约 2–3 人日。

## 5. 待办

- [x] 在具备 GreenMail / idb 的环境端到端验收搜索、离线和通知（含通知权限拒绝分支）
- [x] 评估缓存邮件正文与附件：结论为按需缓存（方案 A），见第 4 节
- [ ] 按方案 A 实现正文与附件缓存（按需落盘 + 容量上限 + 退出清理）
- [ ] S/MIME 作为独立工程立项
- [ ] 默认语言与分发合规的产品决策
