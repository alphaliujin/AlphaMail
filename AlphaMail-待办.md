# AlphaMail 待办：整体移除日历与 OpenPGP

状态：**已实施并完成构建、启动与 S/MIME xpcshell 验证（2026-11-30 至 2026-12-01）**

目标：从 AlphaMail 的构建和产品中完整移除日历/任务模块与 OpenPGP 加密功能，减少启动时间、安装包体积和维护面。

评估依据：

- 日历：启动时 `loadCalendarComponent()` 在恢复标签页前被 await，启动墙钟约 **644 ms**（0.413s → 1.057s），CPU 约 **44 ms**，打包体积约 **4 MB**。
- OpenPGP：`BondOpenPGP.init()` 异步执行、不阻塞首屏，启动 CPU 约 **13 ms**，打包约 **10 MB**（含 `librnp.dylib` 4.1 MB、`librnp_experimental.dylib` 4.4 MB、rnp-cli/rnpkeys）。
- 详细 profile 分析见 `AlphaMail-修改说明.md` 第 14.6 节。

---

## 1. 日历/任务整体移除清单

### 1.1 构建与打包

- [ ] `mail/app.mozbuild`：移除 `/comm/calendar`。
- [ ] `mail/moz.configure`：移除 `comm/calendar/metrics.yaml` 的 metrics 合并。
- [ ] `mail/installer/package-manifest.in`：移除 calendar jar/manifest、`calendar.js` 默认 pref、日历闹钟/对话框图标及 `[calendar]` 段。
- [ ] `mail/components/moz.build`：移除 `calendar` 目录。
- [ ] 删除 `comm/calendar/` 整个模块。
- [ ] 删除 `comm/mail/components/calendar/`（事件编辑/保存、附件、邀请、提示对话框等）。
- [ ] `mail/components/unifiedtoolbar/jar.mn`：移除 `add-to-calendar-button.mjs`，并删除对应 item/详情/迁移/模板。
- [ ] `mail/components/about-support/moz.build`、`content/calendars.js`、`aboutSupport.xhtml`：移除日历排障章节。
- [ ] `mail/services/sync/moz.build`：移除 `calendars.sys.mjs` 同步引擎。
- [ ] `mail/components/activity/nsIActivity.idl`：移除日历活动类型。
- [ ] `mail/app/Makefile.in`、`mail/app/macbuild/Contents/Info.plist.in`：移除 calendar 相关文件/注册。
- [ ] 清理 `mots.yaml`、`eslint.config.mjs`、`eslint-ignores.config.mjs`、`docs/jsdoc.conf.js`、`taskcluster/kinds/l10n/kind.yml` 中的 calendar 路径。

### 1.2 界面入口

- [ ] `mail/base/content/messenger.xhtml`：移除 calendar CSS/脚本、calendar tab panels、Today Pane 及 `calendar-tab-panels.inc.xhtml`/`calendar-item-panel.inc.xhtml` 等 include。
- [ ] 空间工具栏：移除 calendarButton、tasksButton、`spacesPopupButtonCalendar/Tasks`、`spacesToolbar.js` 中 calendar/tasks space。
- [ ] 快捷键：移除 `space-calendar`、`space-tasks`（`ShortcutsManager.sys.mjs`、`ShortcutsOverlay.mjs`）。
- [ ] 菜单：移除“事件与任务”、新建事件/任务、转到日历/今天、任务菜单以及 `calendar_*`/`lightning-*` 菜单项。
- [ ] 偏好设置：移除 `paneCalendar`、`category-calendar`、`calendar-preferences.inc.xhtml`、通知页日历设置段及相关 JS 注册。
- [ ] 账户中心：移除 calendar 磁贴、`CALENDAR` 视图、`#viewCalendarSetup`、日历设置脚本。
- [ ] 账户中心起始页：移除 `setupCalendar` 按钮与日历卡片。
- [ ] `systemIntegrationDialog`、`customizeToolbar.xhtml`、`about3Pane.xhtml`、`aboutMessage.xhtml`、`messageWindow.xhtml`、`tabmail.js`：移除日历 tab/工具栏/上下文引用。
- [ ] 统一工具栏：移除 calendar/tasks 空间、自定义项、迁移映射及相关模板。

### 1.3 邮件侧集成（移除前重点审计）

- [ ] `msgHdrView.js` / `msgHdrView.inc.xhtml`：移除 `calendarDeactivator`、会议邀请栏、日历事件解析。
- [ ] `mailContext.js` / `mailContext.inc.xhtml`：移除“添加到日历”等菜单项。
- [ ] `CalendarAttachmentUtils.sys.mjs`：移除 `.ics` 附件/事件编辑入口。
- [ ] `email.mjs`/账户发现：确认日历发现已不再使用；移除残余 calendar 引用。
- [ ] `MailGlue.sys.mjs`、`messenger.js`：移除 `loadCalendarComponent()`、`calendar-startup-done`、日历迁移和日历相关 observer。
- [ ] `MailMigrator.sys.mjs`：移除 calendar 工具栏迁移（`migrateToolbarForSpace("calendar"/"tasks")`）及相关迁移步骤。
- [ ] `mail/metrics.yaml`、企业策略、`policies.yaml`：移除 calendar pref/策略条目（注意保留通用 `calendar.` 允许前缀的策略语义，若不再需要则同步更新测试）。
- [ ] WebExtension：移除 `tabs.json` 的 `calendar`/`calendarEvent`/`calendarTask`/`tasks` 类型、`ExtensionSpaces` 的 calendar/tasks 空间、`browserAction` 允许空间、annotations/theme 示例。
- [ ] 检查 `mailnews`、`mail/modules` 是否还有 iTIP/邀请/ICS 依赖；保留与纯邮件附件/打印相关的能力，删除日历专属路径。

### 1.4 本地化

- [ ] `mail/locales/l10n.ini`、`l10n-central.ini`、`l10n-beta.ini`：移除 `calendar` dirs 项。
- [ ] `mail/locales/l10n.toml`：移除 `calendar/locales/l10n.toml` 路径。
- [ ] `mail/locales/filter.py`、`python/l10n/tb_l10n/l10n_merge.py`、taskcluster l10n 配置：移除 calendar 模块。
- [ ] 删除 `comm/calendar/locales/`（随模块删除）。
- [ ] 清理 mail en-US/zh-CN 中仅日历使用的 Fluent/DTP/properties：accountCentral、accountHub、preferences、notifications、unifiedToolbar、appmenu、policies、import/export、tabmail 等。
- [ ] 更新本地 zh-CN 快照并重建语言包（按既有流程）。

### 1.5 测试

- [ ] 删除 `comm/calendar` 自带测试。
- [ ] 更新/删除 mail 测试中的日历断言：spacesToolbar、menus、accountCentral、accountHub、preferences/notifications、unifiedToolbar、tabmail、about3Pane、message header（邀请栏）、startup performance 等。
- [ ] 检查 `browser_startup.js` 中 calendar 模块 denylist。
- [ ] 删除或调整 test manifests 中的 calendar 条目。

### 1.6 验证

- [ ] `./mach build` 成功。
- [ ] 启动无日历/任务按钮、菜单、偏好页、账户中心入口。
- [ ] 启动 profile 对比：确认 `loadCalendarComponent`/`calendar-startup-done` 消失，启动墙钟约减少 0.6s。
- [ ] 邮件收发、搜索、附件、地址簿、账户中心 12 个邮箱入口不受影响。
- [ ] `.ics` 附件/会议邀请的行为明确：若保留解析能力需单独实现，不依赖日历模块。

---

## 2. OpenPGP 整体移除清单

### 2.1 构建与原生依赖

- [ ] 删除 `comm/mail/extensions/openpgp/` 整个扩展。
- [ ] `mail/extensions/moz.build`：移除 `openpgp` 目录。
- [ ] `mail/moz.configure`：移除 `MZLA_LIBRNP`、RNP experimental 相关配置。
- [ ] `comm/third_party/moz.build`：移除 `rnp`/`rnp_experimental`（及必要的 libgcrypt/libgpg-error 构建路径）。
- [ ] `mail/installer/package-manifest.in`、`mail/installer/Makefile.in`：移除 `librnp.dylib`、`librnp_experimental.dylib`、`rnp-cli`、`rnpkeys` 及相关宏。
- [ ] 删除或移除 `third_party/rnp`、`third_party/rnp_experimental` 的构建产物/依赖。
- [ ] 清理 `mots.yaml`、ESLint、jsdoc、taskcluster 中 openpgp/RNP 条目。

### 2.2 运行时代码

- [ ] 移除 `BondOpenPGP.init()` 调用：`mail/base/content/messenger.js`、`mail/base/content/messageWindow.js`、`mail/components/compose/content/MsgComposeCommands.js`。
- [ ] 移除 `mail/extensions/openpgp` 提供的 components、overlays、菜单、工具栏按钮、消息头加密状态、账户设置 OpenPGP 面板、密钥管理器。
- [ ] 清理 `mail/modules`、`mailnews`、compose、message display 中的 OpenPGP/E2EE 专用路径；**保留 S/MIME 与通用 `mail.e2ee` 设置**。
- [ ] 移除 `mail.openpgp.*` 默认 pref；检查 `mail.e2ee.*` 中哪些是 OpenPGP 专属，避免误删 S/MIME 共用项。
- [ ] 移除 OpenPGP 相关 WebExtension/策略/遥测/指标条目（如存在）。

### 2.3 本地化与测试

- [ ] 删除 `mail/locales/en-US/messenger/openpgp/`、`openpgp.ftl`、`am-e2e.ftl` 中 OpenPGP 专属条目（保留 S/MIME 共用项）。
- [ ] 清理 zh-CN 快照对应条目并重建语言包。
- [ ] 删除 OpenPGP 测试；更新 mail/compose/message tests 中的加密按钮/状态断言。
- [ ] 更新 test manifests、策略测试、preferences 测试。

### 2.4 验证

- [ ] `./mach build` 成功。
- [ ] 启动无 `BondOpenPGP`/RNP 初始化，profile 中 openpgp/RNP 模块消失。
- [ ] 邮件收发、阅读、撰写、附件、S/MIME、地址簿、账户中心正常。
- [ ] 应用包中无 `librnp*`、`rnp-cli`、`rnpkeys`。
- [ ] 确认原有 OpenPGP 密钥数据保留在用户 profile 中但不再被加载（如需迁移/备份，另行说明）。

---

## 3. 实施顺序建议

1. 先做日历移除（启动收益明确、依赖面相对清晰），单独构建/验证/提交。
2. 再做 OpenPGP 移除（涉及消息显示/撰写/S-MIME 边界，风险更高），单独构建/验证/提交。
3. 两项都完成后，更新 `AlphaMail-修改说明.md`，删除/调整第 14.6 节评估内容，记录最终结果。

## 4. 风险与注意事项

- 日历邀请/ICS 与邮件显示、附件、撰写有交叉，不能直接删除 `comm/calendar` 后不管，需先审计 `msgHdrView`、`mailContext`、`CalendarAttachmentUtils`、`mail/components/calendar` 的调用关系。
- OpenPGP 与 S/MIME 共用部分 E2EE pref/UI，删除时需区分，避免破坏 S/MIME。
- 现有用户 profile 中的日历、OpenPGP 密钥/配置不会自动清理，产品移除后这些数据会变为孤立数据，建议先在文档中说明备份/迁移策略。
- 完整移除会改变 WebExtension API（calendar/tasks tab 类型、OpenPGP 相关 API），这是 fork 可接受的产品裁剪。
