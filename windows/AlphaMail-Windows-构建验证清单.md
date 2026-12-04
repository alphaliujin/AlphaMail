# AlphaMail Windows 构建与验证清单

目标：使用当前 `comm/mail` 代码，在 Windows 10/11 x64 上产出可安装、可升级的 AlphaMail，并验证邮件、S/MIME、简体中文和打包完整性。

范围：NSIS 安装版与 MSIX 包；不含 Windows on ARM64，MSI 目前没有构建接线，暂不纳入。

---

## 0. 构建前必须处理的阻塞项

当前仓库中的 Windows 专用残留已在 2026-12-02 清理；剩余两项需要在 Windows 侧完成。

- [x] **NSIS 日历注册**：已移除日历客户端与 `.ics`/`webcal`/`webcals` handler 的安装注册；保留受安装路径保护的旧版清理（`RemoveLegacyCalendarRegistration`、卸载器 legacy 清理）。
- [x] **MSIX 日历关联**：已移除 `.ics`、`webcal`、`webcals` 关联与 `Calendar44x44.png`。
- [x] **Windows 安装器品牌**：`branding.nsi` 改为 AlphaMail/NSFOCUS；`defines.nsi.in` 的 AppName、邮件/新闻注册名、Default Apps 客户端名改为 AlphaMail；卸载信息 Publisher 使用 `${CompanyName}`。
- [x] **MSIX 分发身份/配色**：distribution ID 改为 `alphamail-MSIX`，磁贴背景色改为 `#1E2464`，`about` 文案更新。
- [x] **构建文档**：`comm/docs/build/index.md` 已删除 RNP/OpenPGP 配置章节。
- [ ] **resources.pri**：需在 Windows 上用 `makepri.exe` 以 `-IndexName alphamail` 重新生成并验证（macOS 无法生成该文件）。
- [ ] **签名证书**：准备 Windows 代码签名证书；MSIX `--publisher` 必须与证书 Subject 完全一致，否则无法安装。
- [x] **安装器图标**：新增 `branding-setup.ico` 并用于 NSIS 安装/卸载 MUI 图标；`7zstub/thunderbird/setup.ico` 源文件已替换为 AlphaMail 图标。注意预编译的 `7zSD.sfx` 内嵌图标未变，如使用 stub 安装器需在 Windows 侧重新生成该 SFX。
- [x] **维护服务**：`comm/mail/moz.configure` 在 Windows 上默认 `--disable-maintenance-service`，避免未使用的 Mozilla Maintenance Service；如显式启用，其自身品牌仍需单独处理。

---

## 1. 构建机准备

- [ ] Windows 10/11 x64，建议 8 核、16 GB 内存、80 GB 空闲磁盘。
- [ ] 启用长路径：`HKLM\SYSTEM\CurrentControlSet\Control\FileSystem\LongPathsEnabled=1`。
- [ ] 安装最新 MozillaBuild（4.x），并从 MozillaBuild 终端执行所有命令。
- [ ] 安装 Visual Studio 2022（Community/Build Tools），勾选“使用 C++ 的桌面开发”和 Windows 10/11 SDK。
- [ ] 在源码根目录执行 `./mach bootstrap`，选择 Thunderbird Desktop；确认 Rust、Node、Python、NSIS 安装完成。
- [ ] 确认以下命令可用：`cl`、`link`、`rustc`、`cargo`、`node`、`python`、`makensis`。
- [ ] 如使用代理，确认 `HTTP_PROXY`/`HTTPS_PROXY` 仅构建期生效，不进入产物。

---

## 2. mozconfig

在源码根目录创建 `mozconfig`（Windows 路径使用正斜杠）：

```bash
cat > mozconfig <<'EOF'
ac_add_options --enable-project=comm/mail
ac_add_options --with-branding=comm/mail/branding/alphamail
ac_add_options --with-distribution-id=org.alphamail
ac_add_options --with-l10n-base=D:/AlphaMail/l10n
ac_add_options --enable-optimize
ac_add_options --disable-maintenance-service
ac_add_options --disable-bootstrap
ac_add_options --without-wasm-sandboxed-libraries
export MOZ_WINDOWS_APP_SDK_DIR=D:/AlphaMail/tools/winappsdk/winappsdk-x86_64-pc-windows-msvc
export MOZ_WINDOWS_RS_DIR=D:/AlphaMail/tools/windows-rs/windows-0.62.2
EOF
```

> 2026-12-03 实测：Windows 版 LLVM 23 发行包不含 `wasm32-unknown-wasip1/libclang_rt.builtins.a`，因此本地构建暂用 `--without-wasm-sandboxed-libraries`。发布构建应改用 Mozilla clang 工具链或补齐 compiler-rt 后移除此项。

- [ ] 将 zh-CN l10n 快照放到 `D:/AlphaMail/l10n`，确认存在 `zh-CN/mail/installer/`（`custom.ftl`、`mui.ftl`、`override.ftl`）。
- [ ] `./mach configure` 成功。
- [ ] `./mach environment` 中确认：`MOZ_APP_NAME=alphamail`、`MOZ_APP_DISPLAYNAME=AlphaMail`、品牌目录为 `comm/mail/branding/alphamail`。
- [ ] 如需额外语言包/调试构建，另建 mozconfig，不要污染发布配置。

---

## 3. 构建与打包

- [ ] `./mach build` 成功；记录首次构建时间、警告数与磁盘占用。
- [ ] `./mach run` 能启动主窗口。
- [ ] `./mach package` 成功；确认 `dist/` 下生成 zip，且 `dist/install/` 下生成 `setup.exe`（`mach package` 会进入 `comm/mail/installer`；未生成时检查 `makensis` 是否在 PATH）。
- [ ] `make -C obj-x86_64-pc-windows-msvc -j8 installers-zh-CN` 成功（Thunderbird 没有浏览器的 `chrome-<locale>` 目标，`mach package-multi-locale` 不适用）；确认 `dist/` 下生成 zh-CN ZIP、安装器和 `dist/win64/xpi/alphamail-*.zh-CN.langpack.xpi`。
- [ ] MSIX（本地验证，Windows 11 可免签名安装）：

```bash
./mach repackage msix \
  --input dist/bin \
  --vendor org.alphamail \
  --identity-name AlphaMail \
  --publisher "CN=AlphaMail, OU=..., O=..., C=CN" \
  --publisher-display-name "AlphaMail" \
  --arch x86_64 \
  --unsigned \
  --output dist/AlphaMail.msix
```

> `--identity-name` 会与 `--vendor` 用 `.` 拼接；传 `AlphaMail` 才得到 `org.alphamail.AlphaMail`，不要重复写 `org.alphamail.AlphaMail`。

- [ ] 生产 MSIX 用组织证书签名（`signtool` 或 `--sign` 仅适合本地自签测试），`--publisher` 与证书 Subject 一致。
- [ ] 如只需安装器，可跳过 MSIX；但发布前两者都应至少各验证一次。

---

## 4. 安装、升级与卸载

- [ ] 全新安装：默认路径、含空格/中文的自定义路径各一次。
- [ ] 分别验证“仅为我安装”和“为所有用户安装”（如启用）。
- [ ] 桌面/开始菜单快捷方式名称、图标、目标均为 AlphaMail，不是 Thunderbird Daily。
- [ ] 从上一个 AlphaMail 版本覆盖升级：用户数据保留，旧 Calendar 注册键被清理。
- [ ] 从包含日历功能的旧版升级：确认 `Software\Clients\Calendar`、`webcal`、`webcals`、`.ics` 不再指向 AlphaMail/Thunderbird。
- [ ] 卸载：程序文件、快捷方式、注册表项清理干净；用户 profile 保留。
- [ ] MSIX：`Add-AppxPackage` 安装/升级/卸载；`alphamail.exe` 别名可用；无日历磁贴/关联。
- [ ] 安装后首次启动不弹更新检查、默认客户端检查或广告页；`app.update.auto=false` 生效。
- [ ] 用 `signtool verify /pa /v setup.exe` 与 MSIX 签名验证；观察 SmartScreen 是否放行。

---

## 5. 功能冒烟

- [ ] 主窗口打开，账户中心显示 12 个邮箱入口，布局无溢出/错位。
- [ ] 简体中文完整：菜单、账户中心、设置、撰写窗口、安装器；无未翻译英文。
- [ ] 无日历/任务空间、菜单、工具栏按钮、偏好页、通知页、账户中心入口。
- [ ] 无 OpenPGP 密钥管理器、加密技术选择、密钥助手；撰写窗口保留 S/MIME“加密”菜单。
- [ ] S/MIME：加密/签名邮件可发送、可解密、签名状态正确；证书导入可用。
- [ ] 账户：IMAP/POP/SMTP 收发、OAuth（Gmail/Outlook）、CardDAV 地址簿、本地文件夹、离线模式。
- [ ] 邮件：阅读、撰写、附件、搜索、过滤器、标签、通知、托盘/Jump List、打印。
- [ ] 文件关联：`.eml`、`mailto:` 正常；`.ics`、`webcal(s)` 不再关联（或按产品决定明确保留）。
- [ ] Windows“默认应用”：Mail 显示 AlphaMail；Calendar 不应出现 AlphaMail 项。
- [ ] 启动日志无 `openpgp`、`calendar`、`CalMetronome`、`BondOpenPGP`、RNP 加载错误。
- [ ] 已知非回归噪声：`Missing chrome or resource URL: moz-src:///browser/...CustomizableUI.sys.mjs`、`gTabmail is undefined`、Remote Settings 网络错误；与本次裁剪无关，记录即可。

---

## 6. 自动化测试

- [ ] xpcshell（与 macOS 验证一致）：

```bash
./mach test comm/mailnews/mime/test/unit comm/mailnews/addrbook/test/unit comm/mailnews/search/test/unit
```

  预期 116 个测试通过（`test_relatedItems.js` 57 个子测试、S/MIME 解密等）。

- [ ] S/MIME 重点用例：`test_smime_decrypt.js`、`test_smime_decrypt_allow_sha1.js`、`test_smime_decrypt_password_prompt.js`、`test_searchBody.js`、`test_searchSmimeBodyBase64.js`。
- [ ] `./mach lint` 检查本次修改文件；`./mach format` 确认格式。
- [ ] 浏览器 chrome 测试：已知会因自动化模式下缺少 `moz-src:///browser/components/customizableui/CustomizableUI.sys.mjs` 在启动阶段崩溃（上游/预存问题），Windows 预计相同；不要把该崩溃当作本次裁剪回归。
- [ ] 如项目已有 Windows CI，补充构建 + xpcshell 任务；否则至少建立一台自托管 Windows runner。

---

## 7. 产物审计

- [ ] 安装目录与 MSIX/zip 中不存在：`librnp*.dll`、`rnp-cli*.exe`、`rnpkeys*.exe`、`chrome/openpgp`、`chrome/calendar`、`calendar.jar`、`openpgp.jar`。
- [ ] 默认 prefs 中不存在 `mail.openpgp.*`、`temp.openpgp.*`、`mail.pgpmime.*`、`calendar.*`。
- [ ] `application.ini`：`Name=AlphaMail`、正确版本与 BuildID；无 Thunderbird Daily 文案。
- [ ] EXE 文件属性：ProductName/CompanyName/图标为 AlphaMail。
- [ ] MSIX `AppxManifest.xml`：Identity/Publisher/DisplayName 正确；无 `.ics`/`webcal`/`webcals`；Assets 无 `Calendar44x44.png` 引用。
- [ ] NSIS 注册表：`Software\Clients\Mail` 正确；无 `Software\Clients\Calendar`、`webcal`、`webcals`、`.ics`。
- [ ] 安装器与语言包中无已删除的日历/OpenPGP 文案残留。

---

## 8. 签名、发布与回滚

- [ ] 对 `setup.exe`、主程序、DLL、MSIX 全部签名，SHA-256 时间戳。
- [ ] 生成 SHA-256 校验和，随发布说明提供。
- [ ] 若暂不搭建更新服务器，保持 `app.update.auto=false`、`app.update.background.scheduling.enabled=false`，避免请求 `aus*`。
- [ ] 指定回滚包（上一版本安装器）并验证可降级/覆盖安装。
- [ ] 发布前在干净的 Windows 虚拟机（无开发环境、无缓存）复测安装与启动。

---

## 9. 验收标准

全部满足才可标记“Windows 构建可用”：

- [ ] `./mach build`、`./mach package`、zh-CN 语言包构建全部成功。
- [ ] NSIS 与 MSIX 均能全新安装、升级、卸载。
- [ ] 第 5 节功能冒烟全部通过，S/MIME 正常。
- [ ] 无日历/OpenPGP 组件、注册项、关联、文案残留。
- [ ] 第 6 节 xpcshell 通过；浏览器测试的预存崩溃已单独记录。
- [ ] 签名验证通过，SmartScreen 无阻断（生产签名）。
- [ ] 启动日志无本次裁剪相关错误，启动耗时/内存与 macOS 同量级、无异常回退。

---

## 10. 已知限制与后续

- 浏览器 chrome 测试的 `moz-src:///browser/...` 崩溃是预存问题，需单独修复后才能作为 Windows CI 门禁。
- MSIX `--sign` 自签证书仅用于本地测试；生产必须用组织证书，且 `--publisher` 与证书 Subject 一致。
- Windows on ARM64 需单独构建与验证，可复用 MSIX 的 `arm64` 分支。
- MSI（`comm/mail/installer/windows/msi/installer.wxs`）当前没有构建接线；如业务要求 MSI，需要另立任务。
- Windows 专属性能数据（启动、内存、GPU）尚未采集，可参照 macOS 的 profiler 方法补测。

---

## 验证记录模板

| 日期 | 构建 ID | 安装方式 | 安装/升级 | 冒烟 | xpcshell | 签名 | 备注 |
|---|---|---|---|---|---|---|---|
|  |  | NSIS / MSIX |  |  |  |  |  |

---

## 2026-12-03 Windows 实测记录（win-pc）

构建机：Windows 11 x64，4 核；非管理员账户，全程免提权。

### 工具链

- Visual Studio 2022 Build Tools `14.44.35207`，Windows SDK `10.0.26100.0`，通过目录 junction 提供 `VC_PATH`（未修改 VS 安装）。
- LLVM 23.1.7（clang-cl、lld-link、llvm-rc、llvm-lib、llvm-profdata）。
- Rust 1.100.1、Node 22.23.5、NSIS 3.10、NASM 2.16.03、cbindgen 0.29.4、Git 2.56.1。
- MozillaBuild 4.2.1（MSYS2）；该安装不含 GNU make，额外使用 ezwinports GNU Make 4.4.1。
- 7-Zip 以 `7zz.exe` 别名提供（`moz.configure` 只查找 `7zz`）。
- Windows App SDK DLL 取自 Taskcluster `winappsdk-x86_64-pc-windows-msvc`；`windows` crate 0.62.2 取自 crates.io。
- ATL 头文件由 NuGet `AtlInclude` 14.44.35207 提供，`atlmfc/lib/x64` 为空目录；当前 crashreporter 只用到头文件。

### 结果

- `./mach configure`：成功（2905 个 moz.build）。
- `./mach build`：成功，首次 172m49s；仅有警告。
- `./mach package`：成功。en-US 安装器 82,174,849 字节，ZIP 125,174,021 字节。
- `make -j8 installers-zh-CN`：成功。zh-CN 安装器 82,161,099 字节，ZIP 125,168,658 字节，langpack XPI 443,003 字节。
- `alphamail.exe` 属性：`ProductName=AlphaMail`、`FileDescription=AlphaMail`、`CompanyName=NSFOCUS`、`FileVersion=163.0a1`。
- 冒烟：en-US `dist/bin` 与 zh-CN ZIP 均启动 4 个进程，工作集约 260–270 MB，45 秒内稳定，profile 生成 122–123 个文件后正常结束。
- xpcshell：`comm/mailnews/mime/test/unit`、`comm/mailnews/addrbook/test/unit`、`comm/mailnews/search/test/unit` 共 116/116 通过。
- MSIX：`mach repackage msix --identity-name AlphaMail --unsigned` 成功，145,950,519 字节；`Identity Name=org.alphamail.AlphaMail`，`DisplayName/PublisherDisplayName=AlphaMail`，背景色 `#1E2464`；仅 `.eml`、`mailto`、`mid`、`news`/`nntp`/`snews`、`net.thunderbird` 关联，无 `.ics`/`webcal`。
- `Resources.pri` 已用 `makepri new /in alphamail` 重新生成，资源索引名为 `alphamail`，不再引用 `Calendar44x44.png`。

### 本次修正

- `comm/mail/app/module.ver`、`comm/mailnews/mapi/{mapihook/build,mapiDll}/module.ver`：`CompanyName` 改为 `NSFOCUS`。
- `comm/mail/installer/windows/msix/Resources.pri`：重新生成，索引名改为 `alphamail`，移除日历图标引用。

### NSIS 安装/卸载验证

- 静默安装：`alphamail-163.0a1.en-US.win64.installer.exe /S /D=D:\AlphaMail\install-test`，exit 0；文件、`application.ini`（Name=AlphaMail）、`uninstall\helper.exe` 均正常。
- 启动：`install-test\alphamail.exe` 在 20 秒内出现主窗口标题 `Home - AlphaMail`，4 个进程、约 292 MB，80 秒内稳定。
- 静默卸载：`install-test\uninstall\helper.exe /S` 第一次 exit 0 但文件仍在，第二次执行后安装目录被删除；卸载后残留 `HKCU\Software\Clients\Mail\AlphaMail`（DLLPath 指向已删除文件）和 `HKCU\Software\Mozilla\AlphaMail`。

### MSIX 安装/卸载验证

- 管理员 PowerShell：`Add-AppxPackage -Path D:\AlphaMail\out\AlphaMail.msix -AllowUnsigned` 成功；`Status=Ok`，`PackageFullName=org.alphamail.AlphaMail_163.2612.308.0_x64__cnex9wk75g1zr`。
- 执行别名 `%LOCALAPPDATA%\Microsoft\WindowsApps\alphamail.exe` 存在；启动后主窗口 `Home - AlphaMail`，4 个进程，主进程约 266 MB。
- `Get-AppxPackage -Name org.alphamail.AlphaMail | Remove-AppxPackage` 成功，包目录和执行别名均被删除。
- 非管理员安装会失败：`0x80073D2B`（含可执行内容的未签名包必须为所有用户安装）；开发者模式和管理员权限都需要。

### S/MIME 验证

- 使用 `dist/bin/cmsutil.exe` 和测试证书（Alice/Bob/TestCA）在 Windows 上完成：
  - Alice 签名：`signer0.status=GoodSignature`，解码内容一致（仅换行差异）。
  - Bob 加密后解密：明文内容一致。
  - Alice 签名后再用 Bob 加密：解密得到内层 CMS，再次解码仍为 `GoodSignature`。
- 已运行的 xpcshell 116/116 覆盖 `test_smime_decrypt.js`、`test_smime_decrypt_allow_sha1.js`、`test_smime_decrypt_password_prompt.js`、`test_searchBody.js`、`test_searchSmimeBodyBase64.js`。
- S/MIME UI 资源存在：compose 的 `msgCompSMIMEDTD`/`encryption-options-smime`、`messenger-smime` chrome、`smime.ftl`。
- 默认 prefs 只有 `mail.smime.*`，未发现 `mail.openpgp.*`/`mail.pgpmime.*`；`localization/en-US/messenger/openpgp/msgReadStatus.ftl` 仍被 S/MIME overlay 用于图标 alt 文本，不是 OpenPGP 功能残留。
- 未做真实邮件账号的 S/MIME 收发、证书管理器 UI 和密钥导入交互测试。

### 未完成 / 已知问题

- NSIS 卸载残留的 HKCU 注册项未清理（清理操作被安全策略拦截）；重新安装/覆盖升级前应确认这些键的行为。
- MSIX 未签名；生产签名证书、`--publisher` Subject 与 SmartScreen 验证待办。
- NSIS 安装器外层仍是预编译 `7zSD.sfx`，文件属性显示 7-Zip SFX 18.05 / Thunderbird；如需完全品牌化，需要重新构建 SFX stub。
- `application.ini` 的 `[AppUpdate] URL` 仍指向 `aus.thunderbird.net`；品牌 prefs 已默认 `app.update.auto=false`、`app.update.background.scheduling.enabled=false`，但手动“检查更新”仍会访问 Mozilla 更新源。发布前应改到 AlphaMail 更新服务器或关闭 updater。
- 未运行 S/MIME 端到端收发、OAuth、文件关联、默认应用和安装/升级/卸载测试。
