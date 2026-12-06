# AlphaMail 项目修改说明

本文档记录 AlphaMail 相对于上游 Thunderbird 源码所做的全部定制修改，便于后续维护、升级与交接。

主要改动概览：

- 品牌改为 AlphaMail，默认界面为简体中文；
- 重做账户中心：绿盟邮箱、QQ、iCloud、微软、Gmail 及多家国内邮箱共 12 个入口；
- 定制绿盟内网/外网邮箱的服务器、密码与自动检查策略，并实现外网 996/995 动态收件；
- 更换 AlphaMail 应用图标、关于页 logo、账户中心 logo，以及 Linux/Windows/MSIX 图标资源；
- 性能优化：启动只恢复邮件标签页，关闭启动页、自动更新、遥测、区域查询与应用内通知，收信检查间隔调整为 30 分钟；移除 Thundermail 内置附加组件。
- 新建邮箱成功后跳过通讯录/日历自动发现；
- 修复 macOS 原生应用菜单与系统窗口菜单的中文显示；
- 补全 531 条缺失的中文翻译并建立语言包重建/安装流程；
- 移除内置聊天（即时消息）模块及其全部界面入口、账户、偏好、搜索、通知、本地化与测试；
- 移除日历/任务模块、OpenPGP 与账户端到端加密（E2EE）设置，保留 S/MIME 加密/签名；移除 Beta 功能页与附加组件管理器入口。

- 上游版本：Thunderbird `163.0a1`（2026 年源码布局）
- 构建根目录：`/Users/alpha/codespace/AlphaMail`
- 应用名称：AlphaMail
- 默认界面语言：简体中文（zh-CN）
- 图标：使用 AlphaMail 自有图标包（`icons/`，靛蓝底板 + 纸白信纸 + 橙色封口）

---

## 1. 项目结构与构建方式

### 1.1 源码布局

采用 2026 年 Thunderbird 官方构建布局：

```
AlphaMail/                  # Firefox 构建根目录
├── comm/                   # Thunderbird 源码（本项目的定制集中在这里）
├── mozconfig               # 本项目的构建配置
└── obj-aarch64-apple-darwin27.2.0/
    └── dist/AlphaMail.app  # 构建产物
```

### 1.2 mozconfig

```text
ac_add_options --enable-project=comm/mail
ac_add_options --with-branding=comm/mail/branding/alphamail
ac_add_options --with-distribution-id=org.alphamail
ac_add_options --with-l10n-base=/Users/alpha/codespace/.AlphaMail-l10n
```

### 1.3 常用命令

```bash
./mach build                  # 完整构建
./mach build faster           # 仅前端资源（JS/HTML/CSS/XHTML）修改时
./mach build langpack-zh-CN   # 重新生成简体中文语言包
open obj-aarch64-apple-darwin27.2.0/dist/AlphaMail.app
```

语言包产物：

```
obj-aarch64-apple-darwin27.2.0/dist/mac/xpi/alphamail-163.0a1.zh-CN.langpack.xpi
```

重新安装语言包的流程（同版本语言包不会自动覆盖）：

1. 退出 AlphaMail；
2. 复制新 XPI 到 `dist/bin/distribution/extensions/locale-zh-CN/` 与应用包内的 `Contents/Resources/distribution/extensions/locale-zh-CN/`；
3. 删除用户配置中的旧 XPI 和 `extensions.installedDistroAddon.langpack-zh-CN@thunderbird.mozilla.org` 首选项；
4. 重新启动 AlphaMail，由发行版扩展机制重新安装。

用户配置目录：`~/Library/AlphaMail/Profiles/xmoepx9e.default-default/`

---

## 2. 品牌与产品身份

### 2.1 品牌目录

新增品牌目录：`comm/mail/branding/alphamail/`

- `configure.sh`：
  - `MOZ_APP_DISPLAYNAME="AlphaMail"`
  - `MOZ_MACBUNDLE_ID="alphamail"`
- `pref/thunderbird-branding.js`：AlphaMail 默认首选项（见第 3、4 节）
- `content/about-wordmark.svg`：替换为简单的 AlphaMail 文字标识（关于页 wordmark）
- 图标资源：替换为 AlphaMail 图标包（见 2.4）

> 说明：MPL-2.0 授予代码使用权，但不授予 Thunderbird 名称与商标使用权，因此产品名称改为 AlphaMail。

### 2.2 构建身份

修改 `comm/mail/moz.configure`：

```python
imply_option("MOZ_APP_NAME", "alphamail")
imply_option("MOZ_APP_VENDOR", "AlphaMail")
imply_option("MOZ_APP_BASENAME", "AlphaMail", when=~thunderbird_enterprise)
imply_option("MOZ_APP_PROFILE", "AlphaMail", when=(target_is_windows | target_is_osx) & ~thunderbird_enterprise)
imply_option("MOZ_APP_PROFILE", "alphamail", when=~target_is_windows & ~target_is_osx & ~thunderbird_enterprise)
```

实际结果：

- 可执行文件名：`alphamail`
- macOS Bundle ID：`org.alphamail.alphamail`
- 用户配置目录：`~/Library/AlphaMail`
- 应用显示名：AlphaMail
- 发行版 ID：`org.alphamail`

### 2.3 macOS Info.plist

修改 `comm/mail/app/macbuild/Contents/Info.plist.in`：

```xml
<key>CFBundleAllowMixedLocalizations</key>
<true/>
<key>CFBundleLocalizations</key>
<array>
    <string>en</string>
    <string>zh-Hans</string>
</array>
```

作用：让 macOS 注入的系统菜单项（窗口平铺 Fill/Center、Move & Resize、Full Screen Tile、Move to iPad、Remove Window from Set 等）与系统界面按简体中文显示，而不是因为应用只声明英文而回退英文。

### 2.4 图标替换

图标母版位于仓库根目录 `icons/`（独立于 comm 仓库），按平台替换 `comm/mail/branding/alphamail/` 下的资源：

| 目标 | 来源 |
|---|---|
| macOS `thunderbird.icns`、`disk.icns` | `icons/app.icns` |
| Linux `default16/22/24/32/48/64/128/256.png` | `icons/png/rounded/`（22px 由 1024px 母版缩放生成） |
| Linux 符号图标 `TB-symbolic.svg` | `icons/svg/alphamail-monochrome.svg` |
| Windows 窗口图标 `messengerWindow.ico`、`addressbook.ico`、`newmail.ico`、`writeMessage.ico` | `icons/web/favicon.ico`（多尺寸 ICO） |
| Windows 磁贴 `VisualElements_150/70.png` | `icons/png/square/` 缩放；磁贴背景色改为靛蓝 `#1E2464` |
| 关于页 `content/about-logo.svg/png/@2x` | `icons/svg/alphamail-icon-rounded.svg`、`icons/png/rounded/`（@2x 384px 生成） |
| 账户中心/起始页 `content/logo-gradient.svg` | `icons/svg/alphamail-icon-rounded.svg` |
| MSIX `msix/Assets/*.png` | `icons/png/square/` 按原尺寸生成；宽磁贴为靛蓝底居中图标 |

- 主标志配色：靛蓝 700 `#1E2464`、纸白 `#F6F7FB`、活力橙 500 `#FF6B2C`；
- 32px 及以下使用图标包的 small 母版（图形整体放大 12%），保证小尺寸清晰；
- `icons/android/`、`icons/ios/`、`icons/web/` 中的移动端与网页图标未参与当前 `comm/mail` 桌面构建；
- `about.png`、`background.png`、`about-background.png` 为未被界面引用的旧插图资源，保持不变。

验证：

- `./mach build` 成功；
- `AlphaMail.app/Contents/Resources/thunderbird.icns` 与 `icons/app.icns` 的 SHA-256 一致；
- 打包后的 `about-logo.svg`、`logo-gradient.svg` 与品牌目录文件一致。

---

## 3. 默认简体中文

### 3.1 默认语言首选项

`comm/mail/branding/alphamail/pref/thunderbird-branding.js`：

```js
pref("intl.locale.requested", "zh-CN");
```

### 3.2 语言包来源

- 语言包从 `mozilla-l10n/firefox-l10n` 与 `thunderbird/thunderbird-l10n` 的 zh-CN 生成；
- 本地语言包快照目录：`/Users/alpha/codespace/.AlphaMail-l10n/zh-CN`；
- 构建时通过 `--with-l10n-base=/Users/alpha/codespace/.AlphaMail-l10n` 使用该目录；
- `comm/python/l10n/l10n_clone/l10n_clone.py` 修正了导入：

```python
from mozversioncontrol.repo.base import get_tool_path
```

### 3.3 中文翻译补全

上游 zh-CN 语言包落后于 en-US，Fluent 对缺失 ID 会逐条回退英文。本项目完成并记录了两类补全：

1. **系统扫描补全**：共 531 条缺失消息，分布在 45 个 FTL 文件中，覆盖设置页、账户设置、日历、账户中心、OpenPGP/S-MIME、策略、邮件界面等；已逐文件合并进本地 zh-CN 快照，并做 Fluent 语法校验（0 错误）。
2. **后续新增界面文案**：
   - 账户管理器：`账户`、`设置`、`垃圾邮件设置`（`accountManager.ftl`；修复“Accounts / Settings / Manage spam”英文回退）；
   - AlphaMail 新增邮箱入口：iCloud、微软、Gmail、网易、移动、电信、联通、新浪、搜狐、阿里云；
   - QQ 入口文案由“QQ 邮箱设置”改为“QQ 邮箱”。

翻译草稿：`mac/artifacts/zh-translations/`；合并前语言包备份：`mac/artifacts/zh-CN-l10n-backup.tar.gz`。

> 注意：本地语言包快照独立于源码仓库；如重新克隆 l10n 快照，这批补译需要重新合并。

---

## 4. 账户中心（Account Hub）改造

### 4.1 入口与布局

- 移除原欢迎页中的 Thundermail/账户登录相关 UI；
- 新增邮箱服务商入口，当前共 **12 个**：
  1. 绿盟邮箱
  2. QQ 邮箱
  3. iCloud 邮箱
  4. 微软邮箱
  5. Gmail
  6. 网易邮箱
  7. 移动邮箱
  8. 电信邮箱
  9. 联通邮箱
  10. 新浪邮箱
  11. 搜狐邮箱
  12. 阿里云邮箱
- 服务商按钮采用 **两排 × 6 列** 布局（`grid-template-columns: repeat(6, auto)`），入口区域宽度放宽至 700px；姓名/邮箱输入字段仍限制 400px 并居中；
- 邮箱地址输入拆分为“用户名 + 后缀下拉框”：选择服务商后显示可用域名；
- 解除邮箱表单的 40vh 高度上限与内部滚动（`.account-hub-form:has(> .email-form-body)`），避免新增入口后邮箱输入框被裁切。

涉及文件：

- `comm/mail/components/accountcreation/content/widgets/email-auto-form.mjs`
- `comm/mail/components/accountcreation/templates/email-auto-form.html`
- `comm/mail/themes/shared/mail/accountHub.css`

### 4.2 绿盟邮箱（合并内网/外网）

原“绿盟内网邮箱设置 / 绿盟外网邮箱设置”两个入口合并为一个“绿盟邮箱”，通过后缀选择区分：

| 后缀 | 行为 |
|---|---|
| `@nsfocus.com` | 原“绿盟外网邮箱”流程 |
| `@intra.nsfocus.com` | 原“绿盟内网邮箱”流程 |

#### 绿盟外网邮箱（`@nsfocus.com`）

- 收件：POP3 `mail.nsfocus.com`，SSL/TLS；
- 发件：SMTP `mail.nsfocus.com:465`，SSL/TLS；
- 用户名：**@ 前的本地部分**（不含 `@nsfocus.com`）；
- 收件密码：可选，默认**不保存**；
- 发件密码：必填，默认**保存**；
- 默认账户名：**绿盟外网邮箱**；
- “每隔 n 分钟自动检查邮箱”默认**不勾选**。

**996/995 动态收件规则（仅限绿盟外网，不适用于其他邮箱）：**

1. 创建账户时先尝试 POP3 `mail.nsfocus.com:996`，SSL/TLS，普通密码；
2. 用户名使用发件用户名，密码使用**发件密码**；
3. 若该配置验证成功，则使用 996 作为收件端口；
4. 若验证失败，则回退到 POP3 `995`，使用动态收件密码。

实现位置：`comm/mail/components/accountcreation/views/email.mjs` 的 `validateAndFinish()` 中，仅当 `setupType === "external"` 时执行。

动态收件密码只用于验证：创建账户时清空 `incoming.password`（一次性动态令牌不写入账号），且外部账号创建后不立即自动收信。

#### 绿盟内网邮箱（`@intra.nsfocus.com`）

- 收件：POP3 `mail.intra.nsfocus.com:995`，SSL/TLS；
- 发件：SMTP `mail.intra.nsfocus.com:465`，SSL/TLS；
- 用户名：**完整邮箱地址**；
- 单一密码流程；
- 默认账户名：**绿盟内网邮箱**；
- 自动检查邮箱：默认开启。

#### 相关首选项

`comm/mail/branding/alphamail/pref/thunderbird-branding.js`：

```js
pref("mail.alphamail.setup.internal.*", ...)
pref("mail.alphamail.setup.external.*", ...)
```

关键点：

- `internal.incoming.port = 995`，`external.incoming.port = 995`（实际 996 由代码动态尝试）；
- `internal.outgoing.port = 465`，`external.outgoing.port = 465`，均为 SSL/TLS（内网服务器同时支持 25/587 的 STARTTLS 和 465 的隐式 TLS）；
- `external.username = "%EMAILLOCALPART%"`；
- `internal.username = "%EMAILADDRESS%"`；
- `external.checkForNewMail = false`，`internal.checkForNewMail = true`；
- 账户名通过 `accountName` 首选项传入。

### 4.3 QQ 邮箱

- 入口名称：**QQ 邮箱**；
- 域名：`qq.com`、`foxmail.com`、`vip.qq.com`（后两者映射到 `qq.com` 自动配置）；
- 配置来源：Thunderbird 自动配置（`https://autoconfig.thunderbird.net/v1.1/qq.com`）；
- 密码页显示“获取 QQ 邮箱授权码的步骤”，提示使用授权码而非 QQ 登录密码；
- 不适用绿盟外网的 996/995 规则。

### 4.4 iCloud 邮箱

- 域名：`icloud.com`、`me.com`；
- 配置来源：自动配置；
  - 收件：IMAP `imap.mail.me.com:993`，SSL/TLS；
  - 发件：SMTP `smtp.mail.me.com:587`，STARTTLS；
  - 收件用户名：`%EMAILLOCALPART%`；发件用户名：`%EMAILADDRESS%`；
- 密码页显示“获取 iCloud 专用密码的步骤”，提示 App 专用密码（非 Apple ID 密码）。

### 4.5 微软、Gmail 与国内邮箱

| 入口 | 域名 | 配置来源 | 服务器 |
|---|---|---|---|
| 微软邮箱 | `outlook.com`、`hotmail.com` | 自动配置（OAuth2） | IMAP `outlook.office365.com:993`；SMTP `smtp-mail.outlook.com:587` |
| Gmail | `gmail.com` | 自动配置（OAuth2） | IMAP `imap.gmail.com:993`；SMTP `smtp.gmail.com:465` |
| 网易邮箱 | `163.com`、`126.com`、`yeah.net` | 自动配置 | IMAP/SMTP `imap.163.com`/`smtp.163.com` 等，993/465 SSL |
| 移动邮箱 | `139.com` | 本地预设 | `imap.139.com:993` / `smtp.139.com:465` |
| 电信邮箱 | `189.cn` | 本地预设 | `imap.189.cn:993` / `smtp.189.cn:465` |
| 联通邮箱 | `wo.cn` | 本地预设 | `imap.wo.cn:993` / `smtp.wo.cn:465` |
| 新浪邮箱 | `sina.com` | 本地预设 | `imap.sina.com:993` / `smtp.sina.com:465` |
| 搜狐邮箱 | `sohu.com` | 本地预设 | `imap.sohu.com:993` / `smtp.sohu.com:465` |
| 阿里云邮箱 | `aliyun.com` | 本地预设 | `imap.aliyun.com:993` / `smtp.aliyun.com:465` |

本地预设写在 `thunderbird-branding.js` 中，命名格式：

```js
pref("mail.alphamail.setup.<类型>.incoming.hostname", ...);
pref("mail.alphamail.setup.<类型>.incoming.type", "imap");
pref("mail.alphamail.setup.<类型>.incoming.port", 993);
...
```

对应 `email.mjs` 的 `#getMailPreset(type)` 会读取这些首选项生成 `AccountConfig`，跳过网络自动发现。

### 4.6 密码页帮助与布局

`comm/mail/components/accountcreation/templates/email-password-form.html` 与
`comm/mail/components/accountcreation/content/widgets/email-password-form.mjs`：

- 新增三类中文帮助块：
  1. QQ 授权码步骤（`#qqPasswordHelp`）；
  2. iCloud App 专用密码步骤（`#icloudPasswordHelp`）；
  3. 通用“客户端授权码/独立密码”步骤（`#codePasswordHelp`，用于网易、139、189、联通、新浪、搜狐）；
- `setPasswordHelp(type)` 根据 `setupType` 显示对应帮助；
- 绿盟外网邮箱显示“收件密码 / 发件密码”两个密码框：
  - 收件密码可选，默认不保存；
  - 发件密码必填，默认保存；
- QQ / iCloud / 授权码帮助显示时，密码表单解除 40vh 高度上限、取消内部滚动，帮助块宽度 400px，密码框 400px，勾选框位于密码框下方左侧。

### 4.7 新建邮箱后跳过通讯录/日历发现

原流程创建账户成功后会显示“账户已创建。正在寻找通讯录和日历…”，并进行 CardDAV 通讯录与 CalDAV 日历探测。

本项目改为：

- `email.mjs` 中的 `#fetchSyncAccounts()` 替换为 `#finishAccountSetup()`；
- 账户创建成功后直接进入“账户已添加”成功页；
- 删除 `#getAddressBooks()`、`#getCalendars()` 及不再使用的导入（`RemoteAddressBookUtils`、`abortableTimeout`）；
- 所有创建分支（手动配置、Exchange、收件/发件配置、密码步骤等）均已切换；
- 原有同步账户选择 UI 保留，但新建流程不再进入该步骤。

### 4.8 POP3 保留邮件选项

在自动配置结果页（`email-config-found`）中，仅当收件类型为 POP3 时显示“服务器保留邮件”选项：

- “保留天数”数字输入（最小 1，POP3 且未勾选“永不删除”时必填）；
- “永不删除”勾选框，勾选后禁用天数输入；
- 创建账户时固定开启 `leave_on_server`；未勾选“永不删除”时设置 `delete_by_age_from_server=true` 与 `num_days_to_leave_on_server`，勾选时设置 `delete_by_age_from_server=false`；
- `MailGlue` 初始化账号时读取上述设置，映射到账户的 `leave_on_server`、`delete_by_age_from_server` 与 `num_days_to_leave_on_server`。

涉及文件：

- `comm/mail/components/accountcreation/templates/email-config-found.html`
- `comm/mail/components/accountcreation/content/widgets/email-config-found.mjs`
- `comm/mail/components/accountcreation/modules/CreateInBackend.sys.mjs`
- `comm/mail/components/MailGlue.sys.mjs`
- `comm/mail/themes/shared/mail/accountHubForms.css`
- 文案：`account-hub-leave-on-server-title`、`account-hub-leave-on-server-days-label`、`account-hub-leave-on-server-never-delete`

---

## 5. 账户创建后端与数据模型

### 5.1 `AccountConfig.sys.mjs`

新增字段：

- `accountName`：自定义账户名；
- `rememberIncomingPassword`：是否保存收件密码；
- `rememberOutgoingPassword`：是否保存发件密码；
- `incoming.doBiff`：是否自动检查新邮件。

`replaceVariables()` 新增对 `accountName` 的变量替换。

### 5.2 `CreateInBackend.sys.mjs`

- 收件服务器名称使用 `config.accountName`，并处理重名（自动生成唯一名称）；
- 发件服务器描述使用 `config.displayName || config.accountName`；
- 收件服务器 `doBiff` 读取 `config.incoming.doBiff`，默认 `true`；
- 收件密码保存条件：

```js
const rememberIncomingPassword =
  config.rememberIncomingPassword ?? config.rememberPassword;
```

- 发件密码保存条件：

```js
const rememberOutgoingPassword =
  config.rememberOutgoingPassword ?? config.rememberPassword;
```

外部邮箱设置 `rememberIncomingPassword = false`、`rememberOutgoingPassword` 与“记住密码”一致。

---

## 6. 文案与界面清理

### 6.1 关于页

`comm/mail/locales/en-US/messenger/accountCentral.ftl` 与 zh-CN 对应文件：

- `about-paragraph` 替换为绿盟/AlphaMail 命名由来说明（中英文）；
- `about-paragraph-consider-donation` 替换为：

> 本软件基于 Thunderbird 的源码，我只是稍作修改。如有能力，请考虑捐款。确保 Thunderbird 维持运作的最佳方式是向他们捐款。

- `comm/mailnews/base/content/msgAccountCentral.xhtml` 保留捐赠段落与捐赠链接，使用新的文案。

### 6.2 账户中心页脚

- `account-hub-footer.html` 删除“支持 / 捐赠 / 隐私政策”链接列表及分隔线，仅保留“后退 / 继续”操作按钮；
- `start.html` 移除旧页脚；
- `account-hub-footer.mjs` 移除 release notes 相关逻辑与 `AppConstants` 导入；
- `start.mjs` 移除 release notes 处理。

---

## 7. macOS 平台适配

### 7.1 应用菜单 “Accounts” 中文

问题：macOS 原生应用菜单在 Fluent 应用翻译前创建，且不会自动刷新，导致 “Accounts” 长期显示英文。

修复：`comm/mail/base/content/hiddenWindowMac.js`

```js
document.l10n.ready.then(() => {
  Services.obs.notifyObservers(null, "intl:app-locales-changed");
});
```

本地化就绪后通知菜单栏标记重建，下次打开应用菜单时使用中文标签。

### 7.2 系统窗口菜单中文

见 2.3：在 Info.plist 中声明 `zh-Hans` 与 `CFBundleAllowMixedLocalizations`，使 macOS 注入的窗口管理菜单（填充、居中、移动与调整大小、全屏幕平铺等）显示中文。

---

## 8. 本地化实现细节

- 账户中心入口文案位于 `comm/mail/locales/en-US/messenger/accountcreation/accountHub.ftl` 与 zh-CN 快照；
- 新增文案 ID：
  - `account-hub-icloud-mail-button`
  - `account-hub-microsoft-mail-button`
  - `account-hub-gmail-mail-button`
  - `account-hub-netease-mail-button`
  - `account-hub-cmcc-mail-button`
  - `account-hub-ctc-mail-button`
  - `account-hub-unicom-mail-button`
  - `account-hub-sina-mail-button`
  - `account-hub-sohu-mail-button`
  - `account-hub-aliyun-mail-button`
- 账户管理器三条文案：
  - `account-manager-document-title = 账户`
  - `open-settings-sidebar-button = 设置`
  - `panel-manage-spam = 垃圾邮件设置`

---

## 9. 测试与验证

### 9.1 已更新的自动化测试

- `comm/mail/components/accountcreation/test/browser/browser_accountHubEmailAutoForm.js`
  - 绿盟/QQ 按钮与后缀测试；
  - 新增 iCloud 域名测试；
  - 新增微软、Gmail、网易、移动、电信、联通、新浪、搜狐、阿里云域名与 `setupType` 测试；
- `browser_accountHubEmailPasswordForm.js`：收/发件密码字段与标签；
- `browser_accountHubFooter.js`：移除支持链接相关断言；
- `browser_accountCentral.js`：捐赠链接相关断言。

### 9.2 已执行的验证

- 前端构建与语言包构建成功；
- Fluent 语法解析 0 Junk；
- iCloud/微软/Gmail/网易自动配置响应已实际请求核对；
- 六家本地预设服务商（139/189/联通/新浪/搜狐/阿里云）的 IMAP/SMTP 端口连通性测试通过；
- 通过 macOS 辅助功能接口读取账户中心按钮坐标，确认 12 个入口为两排六列；
- 通过辅助功能接口确认“账户”应用菜单项已中文、窗口菜单项已中文；
- 2026-12-04 发布构建：`mac/artifacts/AlphaMail-163.0a1-macOS-arm64-20261204-3.dmg`（133 MB），app 与 DMG 均完成 Developer ID 签名、公证与装订；镜像内 app 经 `spctl -t exec` 验证为 accepted/Notarized Developer ID；临时 profile 启动 12 秒存活、无崩溃报告，zh-CN distro langpack 激活。

### 9.3 未能执行的验证

- 浏览器测试框架在本机启动阶段出现 Marionette 连接错误（0 个用例执行），未完成端到端自动化测试；
- 真实邮箱创建需要有效账号凭据，未逐家完成实际登录验证。

---

## 10. 已知限制与注意事项

1. **图标缓存**：应用图标已替换为 AlphaMail 图标；macOS 若仍显示旧图标，需要刷新 Dock/Finder 图标缓存。Linux/Windows/MSIX 图标资源已更新，但当前未在对应平台执行构建验证。
2. **语言包独立于源码**：本地 zh-CN 快照中的补译与新增文案不会随源码仓库提交；重新克隆 l10n 快照后需要重新合并 `mac/artifacts/zh-translations/`。
3. **语言包同版本覆盖**：重新构建语言包后需要按第 1.3 节流程强制重装。
4. **第三方邮箱认证**：网易、139、189、联通、新浪、搜狐通常需要网页端开启 IMAP/SMTP 并生成授权码/独立密码/客户端专用密码；阿里云通常使用登录密码。
5. **996/995 规则仅适用于绿盟外网**：其他邮箱与绿盟内网均不使用该逻辑。
6. **macOS 应用菜单重建**：修复依赖本地化就绪后发送 `intl:app-locales-changed` 通知；应用菜单在下一次打开时刷新。
7. **账户同步发现已禁用**：新建邮箱后不再探测 CardDAV/CalDAV；如需恢复，需还原 `email.mjs` 中的 `#fetchSyncAccounts()` 与相关方法。
8. **语言包补译不在源码仓库**：源码改动已纳入仓库；zh-CN 补译保存在本地 l10n 快照（`--with-l10n-base` 指向的 `~/.AlphaMail-l10n`），重新克隆后需按第 3.2 节流程重建语言包。

---

## 11. 关键文件清单

### 构建与品牌

- `mozconfig`
- `comm/mail/moz.configure`
- `comm/mail/app/macbuild/Contents/Info.plist.in`
- `comm/mail/branding/alphamail/configure.sh`
- `comm/mail/branding/alphamail/pref/thunderbird-branding.js`
- `comm/mail/branding/alphamail/content/about-wordmark.svg`

### 账户中心

- `comm/mail/components/accountcreation/content/widgets/email-auto-form.mjs`
- `comm/mail/components/accountcreation/templates/email-auto-form.html`
- `comm/mail/components/accountcreation/content/widgets/email-password-form.mjs`
- `comm/mail/components/accountcreation/templates/email-password-form.html`
- `comm/mail/components/accountcreation/views/email.mjs`
- `comm/mail/components/accountcreation/views/start.mjs`
- `comm/mail/components/accountcreation/content/widgets/account-hub-footer.mjs`
- `comm/mail/components/accountcreation/templates/account-hub-footer.html`
- `comm/mail/components/accountcreation/templates/start.html`
- `comm/mail/themes/shared/mail/accountHub.css`

### 账户创建后端

- `comm/mail/components/accountcreation/modules/AccountConfig.sys.mjs`
- `comm/mail/components/accountcreation/modules/CreateInBackend.sys.mjs`

### 界面文案

- `comm/mail/locales/en-US/messenger/accountcreation/accountHub.ftl`
- `comm/mail/locales/en-US/messenger/accountCentral.ftl`
- `comm/mailnews/base/content/msgAccountCentral.xhtml`
- `/Users/alpha/codespace/.AlphaMail-l10n/zh-CN/mail/messenger/accountcreation/accountHub.ftl`
- `/Users/alpha/codespace/.AlphaMail-l10n/zh-CN/mail/messenger/accountCentral.ftl`
- `/Users/alpha/codespace/.AlphaMail-l10n/zh-CN/mail/messenger/accountManager.ftl`

### macOS 适配

- `comm/mail/base/content/hiddenWindowMac.js`
- `comm/mail/app/macbuild/Contents/Info.plist.in`

### 本地化工具

- `comm/python/l10n/l10n_clone/l10n_clone.py`

### 测试

- `comm/mail/components/accountcreation/test/browser/browser_accountHubEmailAutoForm.js`
- `comm/mail/components/accountcreation/test/browser/browser_accountHubEmailPasswordForm.js`
- `comm/mail/components/accountcreation/test/browser/browser_accountHubFooter.js`
- `comm/mail/components/accountcreation/test/browser/browser_accountCentral.js`

---

## 12. 账户中心服务商一览（最终状态）

| 序号 | 入口名称 | 域名 | 配置方式 | 认证说明 |
|---:|---|---|---|---|
| 1 | 绿盟邮箱 | nsfocus.com / intra.nsfocus.com | 本地预设 | 内网单密码；外网收/发件密码，996/995 动态收件 |
| 2 | QQ 邮箱 | qq.com / foxmail.com / vip.qq.com | 自动配置 | 授权码 |
| 3 | iCloud 邮箱 | icloud.com / me.com | 自动配置 | App 专用密码 |
| 4 | 微软邮箱 | outlook.com / hotmail.com | 自动配置 | OAuth2 |
| 5 | Gmail | gmail.com | 自动配置 | OAuth2 |
| 6 | 网易邮箱 | 163.com / 126.com / yeah.net | 自动配置 | 授权码 |
| 7 | 移动邮箱 | 139.com | 本地预设 | 授权码/客户端密码 |
| 8 | 电信邮箱 | 189.cn | 本地预设 | 客户端专用密码或登录密码 |
| 9 | 联通邮箱 | wo.cn | 本地预设 | 通常需要授权码/客户端密码（以官网为准） |
| 10 | 新浪邮箱 | sina.com | 本地预设 | 16 位客户端授权码 |
| 11 | 搜狐邮箱 | sohu.com | 本地预设 | 独立密码 |
| 12 | 阿里云邮箱 | aliyun.com | 本地预设 | 通常为登录密码 |

---

## 13. 聊天模块裁剪

按“功能裁剪”要求，彻底移除 Thunderbird 内置聊天（即时消息 / Chat）模块，使产物不再包含聊天核心、协议栈、OTR 加密与聊天界面。

### 13.1 删除的模块与第三方库

| 路径 | 说明 |
|---|---|
| `comm/chat/` | 聊天核心（`imCore`、账户/联系人/会话服务）、协议栈（IRC、XMPP、Matrix、Facebook、GTalk、Twitter、Yahoo、Odnoklassniki 等）、OTR、聊天主题与 `/comm/chat` 本地化，共 595 个文件（含 13MB Matrix SDK） |
| `comm/mail/components/im/` | 聊天标签页、联系人列表、会话窗口、加入聊天、验证会话、聊天账户向导、消息样式、笑脸、通知/索引模块与测试，共 223 个文件 |
| `comm/third_party/libotr/` | OTR 加密依赖的 libotr 4.1.1 源码（128 个文件） |

### 13.2 构建与打包接线

- `mail/app.mozbuild`：移除 `/comm/chat`；
- `mail/components/moz.build`：移除 `im`；
- `mail/installer/package-manifest.in`：移除 `chat-prefs.js`、`chrome/chat.jar`、`chat.manifest`、`all-im.js` 与 OTR 库；
- `mail/actors/moz.build`：移除 `ChatActionChild/Parent` 两个 JSWindowActor，并删除对应文件；
- `mail/moz.configure`、`mail/installer/Makefile.in`、`third_party/moz.build`、`third_party/Makefile.in`：移除 `TB_LIBOTR_PREBUILT` / libotr 构建逻辑；
- 主题 `jar.mn` / `jar.inc.mn`：移除 `chat.css`、`imAccounts.css`、`joinchat.css`、`verifychat.css`、`imMenulist.css`、`imRichlistbox.css` 及聊天/在线状态图标条目，并删除对应文件；
- 本地化 `mail/locales/jar.mn`：移除 `chat.dtd`、`chat.properties`、`addbuddy.dtd`、`joinChat.dtd`、`imAccounts.properties`、`imAccountWizard.dtd`；
- `mail/locales/l10n*.ini`、`l10n.toml`、`filter.py`：移除 `chat` 本地化项目；
- `python/l10n/tb_l10n/l10n_merge.py`、`docs/jsdoc.conf.js`、`eslint.config.mjs`、`eslint-ignores.config.mjs`、`mots.yaml`、`taskcluster/kinds/l10n/kind.yml`：移除聊天模块的路径、忽略规则、文档源与任务配置；
- `mail/components/preferences/jar.mn` 与 `mail/components/about-support/moz.build`：移除 `chat.js`、`messagestyle.js`、`chat.inc.xhtml`、`content/chat.js` 等条目与文件。

### 13.3 界面与功能入口

- 空间工具栏：删除 Chat 按钮、固定菜单项、`spacesToolbar.js` 中的 `chat` space、`space-chat` 快捷键（`ShortcutsManager.sys.mjs`、`ShortcutsOverlay.mjs`）；
- 菜单与命令：删除“转到 > 聊天”“工具 > 聊天状态 / 加入聊天”“文件 > 新建聊天账户 / 聊天联系人”、应用菜单聊天项、消息窗口聊天按钮，以及 `cmd_chat`、`cmd_joinChat`、`cmd_addChatBuddy`、`cmd_chatStatus` 命令；
- 偏好设置：删除 Chat 面板、通知页的聊天设置入口、聊天消息样式面板；
- 账户：删除账户管理器“添加聊天账户”、账户中心“设置聊天”、账户中心起始页聊天磁贴、聊天账户签名/图标/删除流程；
- 搜索：删除 gloda 全局搜索中的 `GlodaIMSearcher` 集成与聊天结果分支；
- 通讯录：删除 `aboutAddressBook.js` 对 `IMServices.sys.mjs` 的依赖，IMPP 迁移中的 IRC 主机探测改为固定回退值；
- 日历：删除 `calendar-modes.js`、`calendar-tabs.js`、`calendar-today-pane.inc.xhtml`、`calendar-status-bar.inc.xhtml` 中的 `chat` 模式，以及日历偏好页 `insertbefore="paneChat"` 的插入位置引用；
- 工具栏与扩展 API：删除统一工具栏的 chat 空间/自定义项/迁移映射，以及 WebExtension `tabs`、`browserAction.allowed_spaces`、`spaces` 中的 `chat` 类型；
- 其他：删除 `-chat` 命令行参数、`toChat()`、聊天日志面板依赖、`about:support` 聊天章节与 OTR 库状态行、聊天遥测条目、企业策略 `DisableChat`、`MailMigrator` 的 OTR 迁移、系统托盘未读聊天计数。

### 13.4 保留项与兼容处理

- 地址簿 vCard 的 IMPP（聊天账号）字段保留：它属于联系人数据，不依赖聊天模块；
- `icons/new/compact/chat.svg` 与 `--icon-chat` 变量保留：用于“提交反馈”菜单项的图标；
- 账户管理器中保留 `server.type == "im"` 的跳过逻辑：已有配置文件中的历史聊天账户不会显示或导致错误；
- 聊天相关的上游测试同步删除或调整：`mail/test/browser/im/`、`browser_imAccountSettings.js`、`browser_chat.js`、`test_migrateOTREnabled.js`、`browser_accountTelemetry.js`（移除 IM 账户与 `im_irc` 断言），以及空间工具栏、菜单、账户中心、通知、统一工具栏等测试中的聊天断言。

### 13.5 验证

- 全量构建成功：`./mach build` 退出码 0（日志：`mac/artifacts/chat-removal-build.log`、`mac/artifacts/chat-removal-build-final.log`）；
- zh-CN 语言包构建成功：`./mach build langpack-zh-CN` 退出码 0（日志：`mac/artifacts/chat-removal-langpack.log`），语言包 XPI 中已无聊天相关本地化文件；
- 受影响单元测试全部通过：`test_MailNotificationManager.js`、`test_preferences.js`、`test_simple_pref_policies.js` 共 3 项 PASS（日志：`mac/artifacts/chat-removal-tests.log`）；
- 产物检查：`AlphaMail.app` 与 `dist/bin` 中不再包含 `chat.jar`、`chat.manifest`、`chat-prefs.js`、`all-im.js` 及 libotr 库；`messenger.jar` 中不再包含 `am-im`、聊天样式或聊天界面资源；打包后的 `dist/bin/chrome/messenger` 中已无 `IMServices`、`paneChat` 或 `chat` 模式引用；
- 启动验证：AlphaMail 主窗口正常打开；递归扫描全菜单无“聊天/Chat”项；空间工具栏仅保留邮件、通讯录、日历、任务、设置；设置页分类与通知页无聊天项；启动日志无 `IMServices` 或聊天资源加载错误；
- 本次验证过程中发现并修复了初次构建遗漏的 `aboutAddressBook.js` → `IMServices.sys.mjs` 引用，以及日历模块中的 `chat` 模式残留。
- 未执行浏览器 UI 自动化测试（沿用第 9.3 节的 Marionette 启动限制）；
- 注意：`dist/Thunderbird Daily.app` 是重新品牌化之前的旧产物（2026-11-29），仍残留聊天文件；发布与测试请使用 `AlphaMail.app`，旧产物可删除。

---

## 14. 性能优化（P0）

### 14.1 已落地的改动

- **会话恢复只保留邮件页**：新增偏好 `mail.sessionstore.restore_only_mail_tabs`（AlphaMail 默认 `true`），`mail/base/content/messenger.js` 的 `atStartupRestoreTabs()` 在恢复前过滤掉 `preferencesTab`、`contentTab`、`addressBookTab` 等标签，只保留 `mail3PaneTab`。
- **品牌性能默认值**（`comm/mail/branding/alphamail/pref/thunderbird-branding.js`）：
  - `mailnews.start_page.enabled = false`，`mailnews.start_page.url = "about:blank"`；
  - `app.update.auto = false`、`app.update.background.scheduling.enabled = false`；
  - `browser.region.network.url = ""`；
  - `datareporting.healthreport.uploadEnabled = false`、`toolkit.telemetry.enabled = false`；
  - `app.shield.optoutstudies.enabled = false`、`nimbus.rollouts.enabled = false`；
  - `mail.inappnotifications.enabled = false`；
  - `mail.server.default.check_time = 30`（内网 POP3 由默认 10 分钟改为 30 分钟）。
- **移除 Thundermail 内置附加组件**：`comm/mail/extensions/builtin-addons/moz.build` 不再构建 `thundermail`，打包清单中不再包含 `tbpro-system-add-on@thunderbird.net`；删除 `browser_thundermailSetup.js` 并调整 `browser_accountHub.js` 中的 Thundermail 按钮断言。账户中心的 Thundermail 登录按钮与 Thunderbird Send 云附件随组件一起移除；组件源码目录保留在仓库中但不再打包。

### 14.2 复测结果（启动 profile 对比）

| 指标 | 优化前 | P0（会话+偏好） | 再移除 Thundermail |
|---|---:|---:|---:|
| 启动主进程累计 CPU（约 20 s） | 4.46 s | 3.25 s | 未同条件采样 |
| 启动主进程 RSS | 555–561 MB | 436–463 MB | 436–451 MB |
| 主进程 footprint（稳定后） | 340 MB | 281 MB | 273 MB |
| 启动 0–2.9 s 活跃样本 | 2129 | 1742 | 1493（累计 -30%） |
| 进程总 RSS（约 70 s） | 777 MB | 781 MB | 586 MB |
| 启动网络请求 | 13 个 | 8 个 | 2 个 |
| 启动进程数 | 5 个 | 4 个 | 2 个 |
| 恢复的标签页 | 5 个 | 1 个（邮件） | 1 个（邮件） |
| 启动页 / 区域 / 更新请求 | 有（启动页 404 也计入） | 0 | 0 |
| 设置/日历偏好初始化 | 有（占启动窗口 20.9% / 13.7%） | 0 | 0 |
| Thundermail 超时 / Sentry 请求 | 有 | 有 | 无 |

- 启动页 404、`location.services.mozilla.com`、`aus*.thunderbird.net`/`aus5.mozilla.org` 请求均已消失。
- 移除 Thundermail 后，WebExtensions 进程消失，启动网络仅剩 2 个证书 OCSP 请求；启动 0–2.9 s 活跃样本进一步从 1742 降至 1493（较原始 2129 降约 30%）。
- 会话文件 `session.json` 复测后只剩 `mail3PaneTab`。
- 进程总 RSS 从约 781 MB 降至 586 MB（约 -195 MB）；主进程 footprint 从 340 MB 降至 273 MB；启动进程数从 5 个降至 2 个（主进程 + GPU Helper）。
- 最终 profile 的主进程累计 CPU 为 2036 ms（P0 profile 为 2346 ms），虽然最终 profile 录制时间更长，累计 CPU 仍下降。

### 14.3 后续优化

- **873 MB 内网 Inbox**：建议归档历史邮件并压缩文件夹，降低磁盘 I/O、备份体积和索引成本。
- **gloda 全局索引**：若不依赖全局搜索，可关闭 `mailnews.database.global.indexer.enabled` 以降低后台 CPU/IO。
- **RDD 媒体进程**：如需进一步省内存，可评估 `media.rdd-process.enabled=false`（约 60 MB，需验证音视频附件）。
- **LTO/PGO**：当前构建为 `opt` 但未启用 PGO；可在构建流水线中评估。

### 14.4 验证

- `./mach build` 成功（日志：`mac/artifacts/perf-p0-build.log`、`mac/artifacts/thundermail-removal-build.log`）；
- 启动 profile：`mac/artifacts/alphamail-startup-profile.json`（原始）、`mac/artifacts/alphamail-startup-profile-p0.json`（P0）、`mac/artifacts/alphamail-startup-profile-no-tbpro.json`（移除 Thundermail 后）；
- 启动日志：`mac/artifacts/alphamail-p0-launch.log`、`mac/artifacts/alphamail-no-tbpro-launch.log`；
- 打包清单：`AlphaMail.app` 的 `built_in_addons.json` 已无 Thundermail；`extensions.json` 中不再出现 `tbpro-system-add-on@thunderbird.net`；
- 会话恢复、启动页、更新、区域、遥测请求均已通过 profile 和 `session.json` 核对。

### 14.5 GPU 软件渲染测试（不采用）

临时在用户 profile 中设置 `gfx.webrender.software=true`，并追加测试 `layers.acceleration.disabled=true`，测量稳定后的内存：

| 配置 | 主进程 RSS | GPU Helper RSS | 进程总 RSS | 主进程 footprint | GPU Helper footprint |
|---|---:|---:|---:|---:|---:|
| 默认（硬件加速） | 494–504 MB | 96–99 MB | 579–586 MB | 268–273 MB | 246–247 MB |
| 软件 WebRender | 505 MB | 243 MB | 730 MB | 277 MB | 204 MB |
| 软件 WebRender + 关闭硬件加速 | 499 MB | 246 MB | 728 MB | 271 MB | 203 MB |

- 软件渲染没有消除 GPU Helper 进程，反而使进程总 RSS 增加约 145 MB；GPU Helper 的 footprint 虽下降约 43 MB，但整体收益为负。
- 三种配置空闲 CPU 均为 0%；软件渲染的交互性能未做量化，但基于内存结果不推荐启用。
- 测试后已恢复默认硬件加速配置，测试偏好未保留。

### 14.6 日历 / OpenPGP 启动裁剪评估

数据来自 `alphamail-startup-profile-no-tbpro.json`（启动 0–6 秒窗口）及打包文件体积：

| 模块 | 启动路径 | 启动 CPU 样本 | 启动墙钟占用 | 打包体积 |
|---|---|---:|---:|---:|
| 日历 | `loadCalendarComponent()` | 44（约 44 ms） | 约 644 ms（0.413s → `calendar-startup-done` 1.057s） | 约 4 MB |
| OpenPGP | `BondOpenPGP.init()` | 13（约 13 ms） | 异步执行，`messenger.js` 未 await，不阻塞首屏 | 约 10 MB（含 RNP 原生库） |

- **日历**：初始化会加载 Calendar Manager、闹钟服务、Today Pane、unifinder、任务视图和命令控制器，并且在恢复标签页前被 `await`，是本项里唯一明显影响启动墙钟的模块。
- **OpenPGP**：启动时加载 keyRing、mimeVerify、RNP 等模块并异步初始化 RNP；CPU 成本低且不阻塞首屏，但会常驻原生库与密钥环相关内存。
- **裁剪选项**：
  1. **日历延迟加载（推荐）**：把 `loadCalendarComponent()` 从启动流程移到首次打开“日历/任务”空间或恢复日历标签页时；预计启动墙钟减少约 0.6 秒，功能保留。
  2. **日历整体移除**：按聊天模块方式移除日历/任务 UI、构建、本地化与测试；预计节省约 0.6 秒启动时间和约 4 MB 包体，但删除日历功能。
  3. **OpenPGP 延迟初始化**：从 `messenger.js` 启动流程移除 `BondOpenPGP.init()`，改为首次使用密钥管理器/加密邮件/撰写加密时初始化；启动 CPU 收益约 10–20 ms，需审计三处初始化调用点。
  4. **OpenPGP 整体移除**：节省约 10 MB（其中 `librnp_experimental.dylib` 约 4.4 MB 可按构建配置去掉），但删除加密功能；仅在产品明确不需要 OpenPGP 时采用。
- **建议**：优先做日历延迟加载或整体移除；OpenPGP 不建议仅为启动性能移除，若不需要加密可整体裁剪，否则只考虑去掉 experimental RNP 构建产物。

---

*文档生成时间：2026-11-30*

---

## 15. 日历/任务模块移除

### 15.1 构建与打包

- 删除 `comm/calendar/`（713 个文件）与 `comm/mail/components/calendar/`（154 个文件）；
- `mail/app.mozbuild` 不再引用 `/comm/calendar`，`mail/moz.configure` 不再合并 `comm/calendar/metrics.yaml`；
- `mail/components/moz.build`、`mail/installer/package-manifest.in`（`[calendar]`、日历图标）、`mail/app/Makefile.in`（Linux/Windows 日历图标）、`mail/app/macbuild/Contents/MacOS-files.in`、`mail/app/macbuild/Contents/Info.plist.in` 移除日历条目；
- `mots.yaml`、ESLint 配置、jsdoc、docs 配置、taskcluster l10n 触发路径移除日历条目；`tools/lint/l10n.yml` 同步移除日历 include/配置路径，`docs/mots/index.md` 由 `mots export` 重新生成；
- 统一工具栏不再构建 `add-to-calendar-button.mjs`，并移除日历/任务空间、按钮模板、迁移映射；
- 同步引擎注册与默认首选项移除 `services.sync.engine.calendars`；
- Glean 代码移除 `Glean.calendar` 指标与日历偏好遥测。

### 15.2 界面与邮件集成

- `messenger.xhtml` 移除日历样式、脚本、FTL、命令/快捷键、日历上下文菜单、日历面板、Today Pane、邀请面板和状态栏；
- 空间工具栏、固定菜单、应用菜单、文件/查看/转到菜单、快捷键覆盖层移除日历与任务入口；
- 偏好设置移除日历分类、日历面板、通知页日历设置、测试版日历对话框、同步日历选项；
- 账户中心移除日历入口、`CALENDAR` 视图、同步日历表单字段；导入向导（`about:import`）移除日历导入页与 `CalendarFileImporter`；
- 地址簿移除“创建事件”按钮、日历/任务图标与会话；移除 `CalAttendee`/`CalMetronome` 依赖，联系人本地时间改用 `setInterval` 与 `Intl.DateTimeFormat`；
- 移除 `loadCalendarComponent()` 启动调用及相关 observer；
- 删除 `nsIMailChannel` 的 `imipItem`/`imipMethod` 与 MIME iMIP 路由。

### 15.3 共用库保留

- `Ical.sys.mjs`（ical.js，地址簿 vCard 解析、时区）迁移到 `mailnews/addrbook/modules/Ical.sys.mjs`，`VCardUtils.sys.mjs`、`special-date.mjs`、编辑照片测试改用 `resource:///modules/Ical.sys.mjs`；
- `nsIEncryptedMsgURIsService` 保留，供 S/MIME 远程内容保护使用。

### 15.4 本地化与测试

- 删除 `calendar/`、`calendarDialog.ftl`、`aboutSupportCalendar.ftl`，以及 en-US 中仅日历使用的 Fluent/DTP 条目；
- zh-CN 快照同步删除/调整相关文案；
- 删除日历测试，更新空间工具栏、菜单、偏好、账户中心、账户移除、扩展 API、工具栏迁移、会话恢复、命令行等测试中的日历断言；
- `test_relatedItems.js` 移除日历关联断言（`MailUtils.findRelatedItems` 不再返回日历）；`browser_accountHubOAuth.js` 移除日历 provider 检测桩、日历遥测断言与重复的 CalDAV scope 测试；
- 保留 `text/calendar` MIME 解析与 `.ics` 附件行为（作为普通附件处理，不再提供日历事件编辑）。

### 15.5 验证

- `./mach build` 成功（全量构建日志：`mac/artifacts/calendar-removal-build7.log`；打包日志：`mac/artifacts/calendar-removal-build8.log`；启动修复后的快速构建：`mac/artifacts/calendar-removal-build9.log`）；
- `./mach build langpack-zh-CN` 成功，语言包中不再包含日历本地化文件；
- 使用临时 profile 启动 `AlphaMail.app`：无日历/任务/CalMetronome 加载错误；启动日志中不再出现 `loadCalendarComponent` 或日历资源请求；
- xpcshell：`test_relatedItems.js` 57/57 通过（`mac/artifacts/calendar-removal-tests5.log`）；
- `AlphaMail.app` 中无 `calendar.jar`、日历 chrome 资源或日历本地化；`.ics` 附件按普通附件处理。

---

## 16. OpenPGP 移除

### 16.1 构建与原生依赖

- 删除 `comm/mail/extensions/openpgp/`（90 个文件）；
- `mail/extensions/moz.build` 移除 `openpgp`；删除 `comm/third_party/openpgp.configure` 并从 `mailnews/moz.configure` 移除引入；
- `comm/third_party/moz.build` 不再构建 `rnp`、`rnp_experimental`、`bzip2`、`json-c`、`zlib`、`botan`；
- 打包清单移除 `librnp*`、`rnp-cli`、`rnpkeys` 与 `chrome/openpgp`；macOS 二进制清单移除 RNP 工具；
- `mots.yaml`、ESLint、jsdoc、l10n 触发配置移除 OpenPGP 条目。

### 16.2 运行时

- 移除 `BondOpenPGP.init()`（主窗口、消息窗口、撰写窗口）与 `about:support` 的 RNP 状态；
- `am-e2e` 账户加密设置页改为仅 S/MIME：移除 OpenPGP 密钥选择、密钥管理器、自动密钥设置和加密技术选择；
- 撰写窗口移除 OpenPGP 密钥助手、附加公钥、加密主题、OpenPGP 密钥状态、加密技术切换与密钥问题提示，保留 S/MIME 加密/签名与 `mail.e2ee` 自动开关；
- 消息头安全面板移除 OpenPGP 状态/密钥 UI，保留 S/MIME；
- 移除解密并复制、查看加密/签名部分、密钥管理器命令与菜单入口（“解密并复制到文件夹”由 OpenPGP 扩展的 `EnigmailPersistentCrypto` 提供，支持 S/MIME 的永久解密也随之移除）；
- MIME：移除 `openpgpSink`、不显眼签名处理、`pgpmime` content-type handler、搜索索引中的 PGP 解密路径；
- `nsIMsgIdentity` 移除 Autocrypt/附加公钥/加密主题属性，保留 `autoEncryptDrafts`；
- 删除 `mail.openpgp.*`、`temp.openpgp.*`、`mail.pgpmime.*` 默认首选项；
- WebExtension：移除 `identity.encryptionCapabilities.OpenPGP`、`attachPublicPGPKey`、OpenPGP 加密技术选项；
- `MimeTree.sys.mjs` 为消息 API 共用库，已迁移到 `mailnews/mime/MimeTree.sys.mjs` 并移除 OpenPGP 解密依赖（加密消息解密调用返回失败）。

### 16.3 本地化与测试

- 删除 OpenPGP 专属 FTL 与 `pgpmime.properties`，保留 `msgReadStatus.ftl` 中 S/MIME 复用的状态图标字符串；
- zh-CN 快照同步调整；
- 删除 OpenPGP 测试套件、`OpenPGPTestUtils` 与仅 OpenPGP 的浏览器/单元测试，更新账户、身份、扩展 API、消息读取、遥测、搜索测试中的 OpenPGP 断言。

### 16.4 验证

- `./mach build` 成功（日志：`mac/artifacts/calendar-removal-build7.log`、`mac/artifacts/calendar-removal-build8.log`）；
- `./mach build langpack-zh-CN` 成功，语言包仅保留 S/MIME 复用的 `msgReadStatus.ftl`；
- 使用临时 profile 启动 `AlphaMail.app`：无 `BondOpenPGP`、RNP、`chrome://openpgp` 或 PGP 密钥加载错误；
- xpcshell 回归（`mac/artifacts/calendar-removal-tests4.log`）：`test_smime_decrypt.js`、`test_smime_decrypt_allow_sha1.js`、`test_smime_decrypt_password_prompt.js`、`test_searchBody.js`、`test_searchSmimeBodyBase64.js` 全部通过；`head_mime.js` 移除对已删除 `openpgpSink` 的赋值，search 测试的 S/MIME 数据路径改为实际的 `mailnews/data` 布局；依赖 `EnigmailPersistentCrypto` 的 `test_smime_perm_decrypt.js` 随“解密并复制到文件夹”功能一并归档；
- 产物检查：`AlphaMail.app` 与 `dist/bin` 不含 `librnp*`、`rnp-cli`、`rnpkeys`、`chrome/openpgp`（旧构建残留文件已从产物中清除；`dist/Thunderbird Daily.app` 为改造前旧产物，不参与发布）；
- `AlphaMail.app` 体积约 375 MB，改造前旧产物约 394 MB。

---

## 17. E2EE 残留与 Beta/附加组件入口移除

### 17.1 账户端到端加密（E2EE）设置移除

在保留 S/MIME 自动加密逻辑的前提下，移除 `am-e2e` 账户加密设置页剩余代码：

- 删除 `mail/extensions/am-e2e` 下的 `AME2E.sys.mjs`、`am-e2e.js`、`am-e2e.xhtml`、`am-e2e.inc.xhtml` 与 `components.conf`；删除 `mail/extensions/jar.mn` 并同步调整 `mail/extensions/moz.build`；
- 保留 `am-e2e/moz.build` 与 `prefs/e2e-prefs.js`，继续提供 `mail.identity.default.*`、`mail.smime.*`、`mail.e2ee.*` 默认首选项；
- 账户管理器不再加载加密设置页；隐私设置页删除 E2EE 相关控件与脚本，`accountManager.ftl`、`preferences.ftl` 同步移除对应文案；
- 撰写窗口保留 S/MIME 自动加密逻辑：`mail.e2ee.auto_enable`、`mail.e2ee.auto_disable`、`mail.e2ee.notify_on_auto_disable` 仍由 `MsgComposeCommands.js` 使用；
- 删除 `am-e2e.properties`、`msgCompSMIMEOverlay.dtd` 等仅 E2EE 使用的本地化文件，zh-CN 快照同步调整；
- 更新 `browser_manageIdentities.js`、`browser_accountCentral.js` 等测试中依赖已删除页面的断言。

### 17.2 Beta 功能页与附加组件管理器入口移除

- 删除 `mail/components/preferences/betaFeatures.inc.xhtml` 及 `browser_betaFeatures.js`、`browser_experimentalFeaturesDisabled.js`，偏好设置页移除 Beta 功能入口；
- 删除 `mail/components/unifiedtoolbar/content/items/addons-button.mjs`，更新可定制项列表（`unifiedToolbarCustomizableItems.inc.xhtml`、`CustomizableItemsDetails.mjs`）与相关样式；
- `ToolbarMigration.sys.mjs` 将 `button-addons` 映射为 `null`，升级迁移时丢弃旧工具栏中的该按钮；
- 移除应用菜单、菜单栏与工具栏中的附加组件管理器入口；`about:addons` 页面与 `openAddonsMgr` 内部机制保留；
- 更新 `browser_toolsMenu.js`、`browser_spacesToolbar.js` 等菜单与工具栏测试。

### 17.3 验证

- `./mach build faster` 后重新打包，产物 `omni.ja` 中不再包含 `betaFeatures` 页面与引用；
- 发布 DMG 的签名、公证与启动验证见第 9.2 节。

---

## 18. 收取点/RSS 模块移除

“收取点”是 Thunderbird 的 RSS/Atom 订阅功能。本次按 `AlphaMail-收取点移除设计.md` 彻底移除该功能；macOS 与 Windows 共用同一套源码，功能行为一致。NNTP 新闻组、普通邮件、S/MIME 与本地文件夹均保留。

### 18.1 模块与服务器类型

- 删除 `comm/mailnews/extensions/newsblog/`（62 个文件，含 `FeedUtils`、Feed/FeedParser、订阅对话框、账户向导、覆盖层脚本、测试与资源）；
- 删除 `nsRssIncomingServer`、`nsRssService` 的 C++ 实现，以及 `nsIRssIncomingServer.idl`、`nsIRssService.idl`、`nsINewsBlogFeedDownloader.idl`；
- 从 `mailnews/local/{public,src}/moz.build`、`mailnews/local/src/components.conf`、`mailnews/extensions/moz.build`、`mail/installer/package-manifest.in`、`mail/installer/Makefile.in` 移除构建与打包接线；
- 移除 `mail/locales/jar.mn` 的 `messenger-newsblog` 语言包注册，删除 en-US 的 newsblog 属性/DTD 与 `messenger/feeds.ftl`；
- 删除主题中的 newsblog 样式与 feed 图标（`feeds.svg`、`feeds-folder.svg`、`rss.svg`、`folder-rss.svg`），同步清理 `shared/jar.inc.mn` 与各平台 `jar.mn`；
- 从 `comm/mots.yaml`、`comm/docs/mots/index.md`、`comm/tools/lint/Generated.txt` 移除 Feeds 元数据与生成文件记录；
- 本次共删除 87 个文件（newsblog 模块 62 个，RSS 服务器/IDL、主题样式与图标、测试及数据 25 个）。

### 18.2 内核与系统集成特判

- `nsMsgUtils` 删除 `IsRSSArticle()`；`FindServerForFolderURI` 不再回退到 `rss` 服务器；
- `nsMsgContentPolicy` 删除 RSS 账户自动放行远程内容的分支与 `IsRSSArticle` 调用，普通邮件的手动放行、白名单与权限检查保持不变；
- `nsLocalMailFolder` 删除 `GetNewMessages` 的 RSS 分支与 `GetIncomingServerType` 的 `rss` 回退；`nsLocalUtils` 删除 `nsGetMailboxServer` 的 rss 回退；
- `nsMsgDBFolder` 删除 rss 排除垃圾过滤的特判；`nsMsgDBView` 删除 `mIsRss` 与 rss 垃圾控制判断；
- 贝叶斯过滤器删除仅为 rss 摘要服务的 `iframe_to_div` 开关与转换逻辑；
- macOS `Info.plist.in` 删除 `feed` URL scheme；`nsMacShellService`、`nsWindowsShellService`、`nsGNOMEShellService` 删除 RSS/feed 默认客户端处理与相关常量（Windows 安装器本身未注册 feed 协议，未修改 NSIS）；
- `MessengerContentHandler` 删除外部 http/https/feed 链接自动订阅行为；`systemIntegrationDialog` 删除 RSS 复选框；`nsIShellService` 删除 `RSS` 常量。

### 18.3 界面、主题与本地化

- 文件 > 新建、应用菜单、账户中心起始页、账户管理器“添加账户”菜单删除 Feed 入口；账户中心移除 `setupFeeds` 与 `rssSubscriptionButton`；
- 文件夹窗格移除“暂停更新/暂停所有更新”菜单项、feed 拖放订阅与 `folder-properties-changed` 刷新逻辑；
- 邮件列表、消息头与“其他操作”菜单移除 Feed 专属列、Author 标签、正文显示方式、打开方式与回复按钮逻辑；搜索窗口删除 feed 打开/切换分支；
- `FolderUtils`、`DBViewWrapper`、`ThreadPaneColumns`、`folder-menupopup`、`folderProps`、`virtualFolderProperties` 删除 rss 图标、颜色与属性；
- 删除 `mail.feed.play_sound` 通知声音分支、rss 的垃圾邮件与钓鱼例外，以及 rss 的远程内容、归档、FCC 与扩展 API 特判；
- en-US 与 zh-CN 快照同步删除所有 feed/RSS Fluent、DTD、properties 条目，包括 `feedsAcctType`、MAPI 的“默认收取点聚合器”、`folderContextPause*` 等残留；zh-CN 快照删除 `mail/chrome/messenger-newsblog/` 与 `mail/messenger/feeds.ftl`。

### 18.4 兼容性处理

- 保留 `nsMsgMessageFlags::FeedMsg`（0x40）与 `MorkParser` 的 `isFeedMsg` 映射，旧 feed 消息仍能正确解析；`AttachmentInfo` 继续限制旧 feed 消息的附件为 http(s)；
- 保留 `nsMsgLocalStoreUtils` 对 `feeds.json`、`feeditems.json`、`feeds.rdf` 等旧数据文件的忽略规则；
- 不迁移、不删除旧 RSS 账户或 `Mail/Feeds` 目录；服务器类型不再注册后，`nsMsgAccountManager` 会保留 `type=rss` 的账户项与首选项，`GetAccounts` 会过滤掉没有服务器的账户，因此旧账户不出现在界面中但配置得以保留；账户管理器通过 `FolderUtils.allAccountsSorted` 跳过此类账户；账户重排会把这类隐藏账户追加到列表末尾，不会因空服务器账户而失败；文件夹树、账户中心、Gloda、同步、二维码导出、遥测、迁移与扩展 API 增加空服务器守卫；新增 `test_accountMgrRemovedFeedType.js` 覆盖旧账户保留与重排行为；
- 旧 RSS 账户不再参与默认账户选择；旧 feed 消息不再自动放行远程内容，需按普通邮件规则手动放行；
- `comm/suite`（SeaMonkey）仍引用已删除的 `chrome://messenger-newsblog` 覆盖层，但 AlphaMail 不构建、不发布 SeaMonkey，属于已知残留；
- Windows 与 macOS 共用本次修改；Windows 专属 `nsWindowsShellService.cpp` 的 RSS 分支已同步删除，但本机未编译 Windows 版本。

### 18.5 验证

- 构建：macOS（aarch64）全量 `./mach build` 通过（54 分 26 秒，`BUILD_EXIT=0`）；随后增量构建编译 `nsMsgAccountManager.cpp` 并重新链接 XUL，修改 `aboutMessage.js` 后再次增量构建，均 `BUILD_EXIT=0`；
- 语言包：`./mach build langpack-zh-CN` 生成 `dist/mac/xpi/alphamail-163.0a1.zh-CN.langpack.xpi`（437 KB；移除 newsblog 语言资源后小于旧包 532 KB），已安装到 `dist/bin/distribution/extensions/locale-zh-CN/` 与 `AlphaMail.app/Contents/Resources/distribution/extensions/locale-zh-CN/`；
- 全新 profile 启动：zh-CN 账户中心首启页只列出邮箱服务商，无收取点入口；`about:accountsettings` 账户设置页无 Feed 项；启动日志无 newsblog/RSS/feed 相关错误；
- 旧 RSS profile 启动：`account1`（`server1.type=rss`）不出现在文件夹窗格、账户中心与账户设置侧栏；正常退出后 `mail.accountmanager.accounts` 仍为 `account1,account2`，`mail.server.server1.*` 首选项全部保留，旧账户未被删除；
- 运行时发现并修复移除覆盖层暴露的隐式依赖：`aboutMessage.xhtml` 原先经 `newsblogOverlay.js` 获得全局 `MailE10SUtils`，移除后由 `aboutMessage.js` 自行导入 `resource:///modules/MailE10SUtils.sys.mjs`；修复后启动日志不再出现 `MailE10SUtils is not defined`（剩余 `moz-src:///browser/components/customizableui/CustomizableUI.sys.mjs` 缺失告警为既有问题，与本改动无关）；
- 自动化测试：`./mach test` 运行 10 个相关 xpcshell 用例（含新增 `test_accountMgrRemovedFeedType.js`，以及 `test_accountMgrCustomTypes.js`、`test_firstRun.js`、`test_remoteAddressBookUtils.js`、`test_qrExport.js`、`test_mime_emitter.js`、`test_attachment_size.js`、`test_copyFileMessageFeedFlag.js`、`test_pop3Client.js`、`test_shellService.js`），9 通过、1 跳过（`test_shellService.js` 在 macOS 由清单条件跳过）、0 失败；
- 代码检查：修改的 C++（clang-format）与 JS（eslint）文件均 0 问题；
- 产物检查：`dist/bin` 与 `chrome.manifest` 中无 `newsblog`、`feed-subscriptions`、`rss.svg`、`folder-rss.svg` 资源，`FeedUtils` 等模块不再打包；zh-CN langpack 内无 newsblog/feeds 条目；应用体积 373 MB（安装版旧构建 375 MB，构建状态不同，仅作参考）；
- Windows：本次改动均位于共享源码，Windows 专属 `nsWindowsShellService.cpp` 与打包清单已同步修改，行为与 macOS 一致；本机未编译或运行 Windows 版本。

## 19. 安全加固（2026-12-06）

### 19.1 账户配置验证
- 非交互式配置检查（后台探测）遇到证书错误时不再弹出证书例外对话框，而是直接报登录失败；只有用户正在等待结果的交互式检查才允许添加例外。
- 修复证书例外对话框与用户取消之间的竞态：取消发生在对话框打开之前或打开过程中时，不会再弹出或残留对话框。
- 外网 996 收件探测仅在收件与发件服务器主机名相同时，才复用发件用户名和密码；用户修改收件主机后，发件凭据不会发送到新主机。
- 品牌默认启用 `mailnews.auto_config.fetchFromISP.sslOnly` 和 `mailnews.auto_config.guess.sslOnly`，自动配置不再通过可被降级为明文的通道获取配置或探测服务器。

### 19.2 验证
- 构建：`./mach build faster` 通过（0 个编译警告）。
- 打包检查：`AlphaMail.app/Contents/Resources/defaults/pref/thunderbird-branding.js` 已包含 465/SSL 预置和两个 `sslOnly` 首选项。
- 自动化测试：`./mach test comm/mail/components/accountcreation/test/xpcshell/test_configVerifier.js comm/mail/components/accountcreation/test/xpcshell/test_guessConfig.js`，2 个用例均 PASS。
