# AlphaMail 收取点（RSS / Feeds）移除设计

日期：2026-12-04
状态：待确认
范围：AlphaMail 桌面版（macOS 为主，源码与 Windows 共用）

## 1. 背景与目标

「收取点」是 Thunderbird 简体中文界面对 RSS/Atom 订阅（Feed）的叫法，例如「RSS 收取点」「订阅收取点」「博客和新闻收取点」。用户确认：按聊天、日历/任务、OpenPGP 的方式，**彻底移除**该功能，而不是只隐藏入口。

目标：

- 删除 newsblog 扩展（Feed 解析、下载、订阅管理、账户向导、账户设置页）。
- 删除 `rss` 入站服务器类型及其协议/组件注册。
- 删除所有界面入口：账户中心 RSS 磁贴、文件 > 新建 > 收取点账号、应用菜单、账户中心（Account Central）收取点区块、账户管理器「收取点账户…」、账户设置订阅面板、消息正文「收取点消息正文显示为」、消息「当打开收取点消息时」、文件夹右键订阅/暂停更新、把 URL 拖入收取点账户、外部 `feed:` 链接自动订阅。
- 清理核心代码中的 Feed 特判：RSS 服务器接口、内容策略、垃圾判定、通知、导入器、扩展 API、过滤器、文件夹图标/颜色、主题、默认客户端集成。
- 清理本地化、测试、打包清单、构建配置、仓库文档与 `mots` 元数据。
- 普通邮件（IMAP/POP3/本地）、新闻组（NNTP）、通讯录、账户中心 12 个邮箱入口保持现有行为。

非目标：

- 不删除 NNTP 新闻组（「新闻组」是独立功能，保留）。
- 不迁移或删除用户 profile 中已有的 RSS 账户数据文件（`Feeds` 目录、订阅数据）；移除后不再加载。
- 本次不改动 iOS 仓库。
- 本次不改动 Windows 安装器/NSIS（经核对，安装器没有 feed 协议注册；Windows 专属 shell service 改动会一并做源码清理，但只在 macOS 构建上验证）。

## 2. 现状调研（功能面）

### 2.1 模块与运行时

- `comm/mailnews/extensions/newsblog/`：62 个文件、约 580 KB。
  - `Feed.sys.mjs`、`FeedItem.sys.mjs`、`FeedParser.sys.mjs`、`FeedUtils.sys.mjs`、`NewsBlog.sys.mjs`
  - `feed-subscriptions.{js,xhtml}`（订阅管理窗口）
  - `am-newsblog.{js,xhtml}`（账户设置页）
  - `feedAccountWizard.{js,xhtml}`（旧版收取点账户向导）
  - `newsblogOverlay.js`（`FeedMessageHandler`、`openComposeWindowForRSSArticle`）
  - `components.conf`：注册 `@mozilla.org/newsblog-feed-downloader;1` 与 `@mozilla.org/accountmanager/extension;1?name=newsblog`
- C++：`comm/mailnews/local/src/nsRssIncomingServer.{h,cpp}`、`nsRssService.{h,cpp}`，公开接口 `nsIRssIncomingServer.idl`、`nsIRssService.idl`、`nsINewsBlogFeedDownloader.idl`；`comm/mailnews/local/src/components.conf` 注册 `@mozilla.org/messenger/server;1?type=rss`、`@mozilla.org/messenger/rssservice;1`、`@mozilla.org/messenger/protocol/info;1?type=rss`。
- 构建：`comm/mailnews/extensions/moz.build` 中 `newsblog`（注释写明 “not optional”）；`comm/mail/installer/package-manifest.in` 的 `[newsblog]` 段；`comm/mail/installer/Makefile.in` 中的 `newsblog` 条目。

### 2.2 界面入口

- 账户中心起始页磁贴：`accountcreation/views/start.mjs` 的 `FEED` 项；`accountHub.js` 的 `FEED: () => this.#viewFeedSetup()`（目前是 `dump("Feed setup")` 占位）。
- 文件 > 新建 > 收取点账号：`mail/base/content/messenger-menubar.inc.xhtml`（`newFeedAccountMenuItem` → `AddFeedAccount()`）。
- 应用菜单：`components/customizableui/content/panelUI.inc.xhtml`（`appmenu_newFeedAccountMenuItem`）。
- 账户管理器：`AccountManager.xhtml`（`accountActionsAddFeedAccount` → `AddFeedAccount`）、`accountUtils.js` 的 `AddFeedAccount()`。
- Account Central：`msgAccountCentral.xhtml` 的 `setupFeeds` 按钮与 `rssSubscriptionButton`；`msgAccountCentral.js` 的 `isRssAccount` 分支。
- 账户设置：`am-newsblog.xhtml`（通过 RSS 服务器的 `GetAccountManagerChrome()` 返回加载）；`AccountManager.js` / `am-server.js` / `am-offline.xhtml` 中的 RSS 特判。
- 订阅窗口与文件夹操作：`feed-subscriptions.xhtml`；`folder-menupopup.js` 的 `feeds()` 与 `IsFeedFolder`；`about3Pane.js` 的订阅/暂停/拖放；`SubscribeCommands.mjs`。
- 消息显示：`newsblogOverlay.js` 的 `FeedMessageHandler`（摘要/网页切换）；`msgHdrView.js`、`mailWindowOverlay.js`、`messenger-menubar.inc.xhtml`、`msgHdrView.inc.xhtml` 的「正文显示为」「打开收取点消息」菜单；`mailCommands.js` 的回复/转发特殊路径；`searchDialog.js` 的 Feed 消息打开逻辑。
- 外部链接：`MessengerContentHandler.sys.mjs` 对 `feed:`/`http(s):` 链接调用 `FeedUtils.subscribeToFeed()`。
- 系统集成：`systemIntegrationDialog.{js,xhtml}` 的 RSS 默认客户端复选框；`nsIShellService.idl` 的 `RSS` 常量；macOS/Windows/GNOME shell service 的 feed 协议注册；`comm/mail/app/macbuild/Contents/Info.plist.in` 的 `feed` URL scheme。

### 2.3 核心特判与偏好

- `nsMsgUtils.cpp`：`IsRSSArticle()`、`rss:` scheme 回退；`nsMsgContentPolicy.cpp` 用 `IsRSSArticle()` 放行 RSS 远程内容。
- `nsLocalMailFolder.cpp`：`GetNewMail` 的 RSS 分支、`rss:` scheme 回退、复制文件夹相关注释。
- `nsLocalUtils.cpp`：`rss:` host 回退。
- `nsMsgDBFolder.cpp`：RSS 不启用垃圾分析。
- `nsMsgDBView.{h,cpp}`：`mIsRss` 与垃圾命令开关。
- `nsMsgLocalStoreUtils.cpp`：提及 Feed 的注释。
- JS：`FolderUtils.sys.mjs`（rss 文件夹图标）、`MailNotificationManager.sys.mjs` / `MailNotificationService.sys.mjs`（RSS 垃圾/声音/未读计数）、`MimeMessageUtils.sys.mjs`（FCC 排除）、`ThunderbirdProfileImporter.sys.mjs`（导入 RSS 数据）、`ExtensionAccounts.sys.mjs` 与扩展 API schema/annotation（`rss` 账户类型）、`RemoteAddressBookUtils.sys.mjs`、`FilterListDialog.js`、`aboutMessage.js`（`rss.show.summary` 观察者）、`mailContext.js`（Feed 消息禁用“复制消息链接”）、`folderProps.js` / `virtualFolderProperties.js`（RSS 颜色）。
- 默认偏好 `comm/mailnews/mailnews.js`：`rss.show.summary`、`rss.show.content-base`、`rss.disable_feeds_on_update_failure`、`feeds.loglevel`、`mail.feed.play_sound*`。

### 2.4 主题与资源

- `comm/mail/themes/{osx,windows,linux}/jar.mn` 的 `messenger-newsblog` skin 与 `feed-subscriptions.css`；三个平台的 CSS 文件。
- `comm/mail/themes/shared/jar.inc.mn` 的 `rss.svg`、`folder-rss.svg`；`icons.css` 的 `--icon-rss` / `--folder-pane-rss`；`folderSelection.css`、`about3Pane.css`、`serverMenuItems.css`、`folderMenus.css`、`accountHub.css`、`accountManager.css`、`panelUI.css` 中对应的图标规则；storybook 图标示例。

### 2.5 本地化

- en-US：`comm/mail/locales/en-US/chrome/messenger-newsblog/{newsblog.properties,feed-subscriptions.dtd}`；`mail/locales/jar.mn` 的 `messenger-newsblog` locale 块。
- 分散文案：`messenger.dtd`（`newFeedAccountCmd`、`bodyMenuFeed`、`viewFeed*`、`openFeed*`）、`accountSettings.ftl`（`account-settings-rss-*` 与 Feed Account Wizard 两条）、`accountManager.ftl`（`account-tree-add-feed-account`）、`appmenu.ftl`（`appmenu-new-feed`）、`accountCentral.ftl`（`feeds-label`、`feeds-description`、`rss-subscription`）、`msgAccountCentral.dtd`（`feedsSectionHdr`）、`system-integration.ftl`（`checkbox-feeds-label`）、`accountHub.ftl`（`account-hub-feed-setup-button`）。
- zh-CN 快照（`/Users/alpha/codespace/.AlphaMail-l10n/zh-CN`）对应文件与条目；另有已过时的 `feedsAcctType`、MAPI「默认收取点聚合器」等 zh 残留。

### 2.6 测试

- 随模块删除：`comm/mailnews/extensions/newsblog/test/`（browser + xpcshell）。
- 需要删除或改写的 Feed 专属测试：`mail/base/test/browser/browser_feedBodyDisplay.js`、`browser_feedBodyScroll.js`、`browser_messageBodyAs.js`、`browser_tagsMode.js`、测试数据 `files/rss.xml`、`rssScroll.xml`、`composition/data/feed-message.eml`。
- 需要改写断言的测试：`browser_accountCentral.js`、`menus/browser_fileMenu.js`、`menus/browser_folderPaneContext.js`、`widgets/browser_folderMenuPopup.js`、`browser_folderTreeProperties.js`、`menus/browser_headerActions.js`、`menus/browser_messageMenu.js`、`menus/browser_viewMenu.js`、`browser_accountColors.js`、`browser_accountTelemetry.js`、`browser_settingsLocalization.js`、`test_qrExport.js`、`accountcreation/test/xpcshell/test_firstRun.js`、`test_remoteAddressBookUtils.js`、`attachment/browser_attachmentMenus.js`、`content-policy/browser_generalContentPolicy.js`、`content-policy/browser_jsContentPolicy.js`、`notification/browser_sounds.js`、`forwardRFC822Attach` 相关数据、`shared-modules/{AttachmentHelpers,CleanupHelpers}.sys.mjs`。

## 3. 方案比较

1. **完整源码级删除（选定）**：删除模块、服务器类型、UI、本地化、测试与打包接线，并清理核心特判。与聊天/日历/OpenPGP 的既有做法一致，产物中不再包含 RSS 代码，维护面最小。
2. 仅隐藏 UI 入口：保留 newsblog 模块与 `rss` 服务器类型，只删入口。改动小，但保留完整解析器、订阅数据库、C++ 服务器和测试，仍要维护，且与「彻底移除」不符。
3. 保留模块、只精简界面：例如只删账户中心磁贴与旧向导，保留订阅窗口。没有明确的产品收益，入口不一致，排除。
4. 仅 macOS 条件编译移除：桌面版共用一套 `comm` 源码，按平台分叉构建只会增加维护与验证成本；产品上也不存在“Windows 保留 RSS”的理由，排除。

## 4. 设计

### 4.1 模块与构建删除

- 删除 `comm/mailnews/extensions/newsblog/` 整个目录（含测试与 jar.mn、components.conf）。
- `comm/mailnews/extensions/moz.build`：移除 `"newsblog"`。
- `comm/mail/installer/package-manifest.in`：删除 `[newsblog]` 段（含 `chrome/newsblog.jar`、`chrome/newsblog.manifest`）。
- `comm/mail/installer/Makefile.in`：移除 `newsblog` 条目。
- 主题：删除三个平台的 `feed-subscriptions.css`，移除各自 `jar.mn` 的 `messenger-newsblog` skin 声明与 CSS 条目；删除共享的 `rss.svg`、`folder-rss.svg` 及 `jar.inc.mn` 条目；移除 `--icon-rss` / `--folder-pane-rss` 变量与所有引用规则（folderSelection、about3Pane、serverMenuItems、folderMenus、accountHub、accountManager、panelUI、storybook）。
- `comm/mots.yaml`：删除 `feeds` 组件（`mailnews/extensions/newsblog/**`），并更新 `comm/docs/mots/index.md`（按既有 `mots export` 流程或等价手工同步）。
- `comm/tools/lint/Generated.txt`：删除 newsblog 测试资源的三条 `generated` 记录。

### 4.2 C++ 与协议

- 删除 `nsRssIncomingServer.{h,cpp}`、`nsRssService.{h,cpp}`、`nsIRssIncomingServer.idl`、`nsIRssService.idl`、`nsINewsBlogFeedDownloader.idl`。
- `comm/mailnews/local/src/moz.build` / `public/moz.build`：移除对应源文件与 IDL；`components.conf`：删除 rssservice、rss protocol info、rss server 三个注册项。
- `nsMsgUtils.{h,cpp}`：删除 `IsRSSArticle()` 与 `rss:` scheme 回退（`GetServerFromURI` 等调用点同步）。
- `nsMsgContentPolicy.cpp`：删除 RSS 远程内容放行分支，保留手动放行、白名单与权限检查。
- `nsLocalMailFolder.cpp`：删除 `GetNewMail` 的 RSS 分支、`rss:` scheme 回退与过时注释；`nsLocalUtils.cpp` 删除 rss host 回退；保留下载/本地文件夹的其他行为。
- `nsMsgDBFolder.cpp`：删除 `serverType == "rss"` 的垃圾过滤豁免。
- `nsMsgDBView.{h,cpp}`：删除 `mIsRss` 字段与相关分支（保留 `mIsNews` 与虚拟文件夹逻辑）。
- `nsMsgLocalStoreUtils.cpp`：删除指向 FeedUtils 的过时注释。
- `nsMsgMessageFlags.idl` 的 `FeedMsg` 常量**保留**：旧 profile 的邮件数据库可能仍带该标志；删除常量只会让旧数据失去名字，且没有收益。相应地删除仍按该标志做 Feed 特判的代码路径（`AttachmentInfo.sys.mjs`、内容策略等）。
- 旧 RSS 账户：`nsMsgAccountManager` 对“扩展卸载后服务器为空”的账户已有容错（见 `GetIncomingServer` 与 null server 注释）。移除 `rss` 组件后，旧账户会以无服务器账户形式存在；实现时用带 RSS 账户的测试 profile 验证：启动、账户管理器、账户设置、账户中心均不崩溃，必要时补显式跳过逻辑。

### 4.3 界面、菜单与账户创建

- 账户中心：删除 `start.mjs` 的 `FEED` 磁贴项、`accountHub.js` 的 `FEED` 分支与 `#viewFeedSetup()` 占位、`accountHub.ftl` 的 `account-hub-feed-setup-button`。新闻组磁贴保留。
- 旧入口：删除 `AddFeedAccount()`、`AccountManager.xhtml` 的收取点菜单项、`panelUI.inc.xhtml` 的应用菜单项、`messenger-menubar.inc.xhtml` 的文件 > 新建项和 `appmenu.ftl` / `accountManager.ftl` 文案。
- Account Central：删除 `setupFeeds` 按钮、`rssSubscriptionButton`、`feedsSectionHdr` 与相关 JS 分支；保留新闻组、账户信息、搜索等区块。
- 账户设置：删除 `am-newsblog` 页面脚本/标记（随模块删除）；`AccountManager.js`、`am-server.js`、`am-offline.xhtml` 的 `rss` 特判移除；`accountSettings.ftl` 的 RSS 文案移除（保留 `account-settings-special-account-description`，它仍被 `am-serverwithnoidentities.xhtml` 使用）。
- 订阅与文件夹：删除订阅窗口与 `SubscribeCommands.mjs` 的 Feed 分支/`openSubscriptionsDialog()`；删除 `folder-menupopup.js` 的 `feeds()`、`IsFeedFolder` 与 FeedUtils 依赖；删除 `about3Pane.js` 的 Feed 状态、暂停更新、拖放订阅与相关菜单项；`folder-tree-row.mjs` 删除 FeedUtils 依赖与 Feed 行属性。
- 消息显示：删除 `newsblogOverlay.js`；移除五个窗口/页面（`messenger.xhtml`、`aboutMessage.xhtml`、`messageWindow.xhtml`、`searchDialog.xhtml`、`hiddenWindowMac.xhtml`）中的脚本引用；删除 `FeedMessageHandler` 相关菜单、正文菜单、打开方式菜单、回复/转发特判、链接附件特判、Feed 头字段（Author）特判与搜索窗口的 Feed 打开逻辑；`mailContext.js` 删除 Feed 条件。
- 线程窗格：`ThreadPaneColumns.mjs` 删除 FeedUtils 特判，保留新闻组特判。
- 过滤器：`FilterListDialog.js` 删除 `case "rss"`。
- 通知：`MailNotificationManager.sys.mjs` 删除 RSS 垃圾操作排除与 `mail.feed.play_sound` 分支（统一使用 `mail.biff.play_sound`）；`MailNotificationService.sys.mjs` 删除 RSS 跳过/计数特判。
- 导入与扩展 API：`ThunderbirdProfileImporter.sys.mjs` 删除 `rss` 类型；`ExtensionAccounts.sys.mjs`、`schemas/accounts.json`、`annotations/accounts.json` 删除 `rss` 账户类型；`RemoteAddressBookUtils.sys.mjs` 删除 `rss` 跳过项；`MimeMessageUtils.sys.mjs` 删除 RSS FCC 排除。
- 文件夹颜色与图标：`folderProps.js`、`virtualFolderProperties.js` 删除 RSS 颜色映射；`FolderUtils.sys.mjs` 删除 rss 图标分支。
- 偏好：`comm/mailnews/mailnews.js` 删除 `rss.*`、`feeds.loglevel`、`mail.feed.play_sound*` 默认值；`aboutMessage.js` 删除 `rss.show.summary` 观察者。

### 4.4 系统集成

- `MessengerContentHandler.sys.mjs`：删除 `FeedUtils` lazy getter 与 `http/https/feed` 自动订阅分支；保留 `mid:`、邮件/新闻 URL 等处理。
- `nsIShellService.idl`：删除 `RSS` 常量；同步修改 macOS、Windows、GNOME 三个 shell service 与 `test_shellService.js`。
- `systemIntegrationDialog.{js,xhtml}`：删除 RSS 复选框与逻辑；`general.inc.xhtml` 的 `search-l10n-ids` 删除 `checkbox-feeds-label.label`；`system-integration.ftl` 删除 `checkbox-feeds-label`。
- `comm/mail/app/macbuild/Contents/Info.plist.in`：删除 `feed` URL scheme 声明。
- Windows：`nsWindowsShellService.cpp` 删除 `CLS_FEEDURL` 定义与 RSS 默认客户端分支（当前 RSS 分支本身是不做检查的占位）；不改 NSIS。

### 4.5 本地化

- en-US：删除 `chrome/messenger-newsblog/` 与 `jar.mn` 中的 locale 块；删除 2.5 节列出的分散条目。
- zh-CN 快照：删除 `mail/chrome/messenger-newsblog/`；同步删除上列分散条目；顺带清理已过时的 `messenger.properties` `feedsAcctType` 与 MAPI 收取点文案（仅在快照中，en-US 已无）。
- 按既有流程重建语言包：`./mach build langpack-zh-CN`，替换 `dist/bin` 与应用包内 langpack，退出应用、删除 profile 内旧 XPI 与 distro addon 首选项后重启验证。
- `comm/python/l10n/tb_fluent_migrations/completed/` 中的历史迁移脚本保留（记录历史，不再执行）。

### 4.6 测试

- 删除随模块删除的测试目录与 2.6 节“删除”清单。
- 改写 2.6 节“改写”清单中的断言：不再创建 RSS 账户；涉及账户类型的测试改用 IMAP/本地账户；Feed 专属用例与数据文件删除。
- 本机限制：浏览器测试框架在此环境有既有启动崩溃，无法端到端运行；本次以源码一致性检查、相关 xpcshell 用例、实际启动验证为主，并在文档中注明。

### 4.7 文档

- 在 `AlphaMail-修改说明.md` 新增章节「收取点/RSS 模块移除」，记录范围、涉及文件、验证结果与残留说明（旧 profile 数据、`FeedMsg` 标志）。
- 若 `README.md` 或 `AlphaMail-待办.md` 提到 RSS/收取点，同步更新。

## 5. 验证计划

1. `./mach build` 全量构建（C++ 变更），日志写入 `mac/artifacts/feeds-removal-build.log`。
2. `./mach build langpack-zh-CN`，按既有流程重装语言包。
3. 使用临时 profile 启动 `AlphaMail.app`：
   - 文件 > 新建、应用菜单、账户中心、账户管理器、账户设置中无收取点入口；
   - 账户中心 12 个邮箱入口、新闻组入口、通讯录入口正常；
   - 打开普通邮件、撰写、回复、搜索、文件夹右键菜单正常；
   - 启动日志无 `FeedUtils`、`newsblog`、`nsRss`、feed 资源加载错误。
4. 使用带有历史 RSS 账户的测试 profile（预置 `mail.account.*`/`mail.server.*`）启动，确认账户管理器/设置不崩溃；旧账户不显示或安全跳过。
5. xpcshell：运行受影响的账户创建、导入、通知、QR 导出等用例（至少 `test_firstRun.js`、`test_remoteAddressBookUtils.js`、`test_qrExport.js` 及 mailnews 相关用例）。
6. 检查产物：`AlphaMail.app` 中无 `newsblog.jar`/`newsblog.manifest`、无 `messenger-newsblog` 资源、无 `feed-subscriptions.*`；应用包体积记录对比。
7. Windows 构建与运行验证不在本次范围内；Windows 专属源码改动（shell service）待后续在 win-pc 上编译验证。

## 6. 风险与缓解

- **旧 RSS 账户**：服务器类型不再存在，账户管理器可能出现空服务器账户。缓解：用预置 profile 验证；必要时在账户管理 UI 显式跳过 `rss`/空服务器账户，保持与聊天模块移除同样的容错方式。
- **公开接口删除**：`nsIRssIncomingServer`、`nsIRssService`、`nsINewsBlogFeedDownloader` 不再存在；第三方加载项若使用会失效，属于可接受的产品裁剪。
- **旧 Feed 消息行为变化**：`FeedMsg` 标志保留，但 RSS 远程内容放行与链接附件特判移除；旧 profile 中的 Feed 消息按普通邮件处理。可接受并写入修改说明。
- **Windows/Linux 专属代码未在本机编译**：macOS 构建不会编译 `nsWindowsShellService.cpp` / `nsGNOMEShellService.cpp`；改动保持最小并与现有分支结构一致，后续在对应平台构建验证。
- **本地化快照独立**：zh-CN 修改不在源码仓库，重新克隆快照会丢失；按既有流程记录在修改说明中。

## 7. 涉及文件量级

预计删除约 100 个文件（newsblog 模块 62 个、RSS C++/IDL 8 个、主题 CSS/图标 8 个、测试与数据若干），修改约 50 个文件。属于中等规模的功能裁剪，与日历/OpenPGP 移除同一量级。
