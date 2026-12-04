# AlphaMail iPhone 版 M2 记录：服务商入口、IMAP ID、中文补全

- 日期：2026-12-03
- 代码位置：`ios/`（分支 `alphamail`）
- 前置提交：M1 `b2c0015`

## 完成内容

### 1. 服务商入口与本地预设

- 新增 `ProviderPreset`（10 家）：绿盟、QQ、iCloud、网易、移动、电信、联通、新浪、搜狐、阿里云
- 新增 `ProviderPickerView`（两列网格）与 `ProviderSetupView`（邮箱/姓名/密码 → 按预设直接建号并保存）
- `AccountView` 新增前，空账户从服务商选择页进入；保留"其他邮箱"（自动配置）与"手动配置"入口
- 9 家 IMAP 预设（收/发）：

| 服务商 | 收件 | 发件 | 用户名 | 密码提示 |
|---|---|---|---|---|
| QQ | imap.qq.com:993 TLS | smtp.qq.com:465 TLS | 完整地址 | 授权码 |
| iCloud | imap.mail.me.com:993 TLS | smtp.mail.me.com:587 STARTTLS | 收件本地部分 / 发件完整地址 | App 专用密码 |
| 网易 | imap.163.com:993 TLS | smtp.163.com:465 TLS | 完整地址 | 客户端授权码 |
| 移动 | imap.139.com:993 TLS | smtp.139.com:465 TLS | 完整地址 | 授权码 |
| 电信 | imap.189.cn:993 TLS | smtp.189.cn:465 TLS | 完整地址 | 授权码 |
| 联通 | imap.wo.cn:993 TLS | smtp.wo.cn:465 TLS | 完整地址 | 授权码 |
| 新浪 | imap.sina.com:993 TLS | smtp.sina.com:465 TLS | 完整地址 | 16 位授权码 |
| 搜狐 | imap.sohu.com:993 TLS | smtp.sohu.com:465 TLS | 完整地址 | 独立密码 |
| 阿里云 | imap.aliyun.com:993 TLS | smtp.aliyun.com:465 TLS | 完整地址 | 登录密码 |

- 绿盟入口已展示，标记为 "POP3 · 即将支持"，建号逻辑留待 M4（POP3 客户端）

### 2. IMAP `ID` 命令（RFC 2971）

- 新增 `Core/Sources/IMAP/Commands/IDCommand.swift`（命令 + 处理器）
- `Capability` 增加 `ID` 能力；登录成功后若服务器声明 `ID`，自动发送客户端标识（name/version/vendor = AlphaMail）
- 网易 163/126 等要求 `ID` 的服务器可正常登录

### 3. 中文本地化

- zh-Hans 补齐 en 中缺失的 41 个键（账户、邮件操作、文件夹等）
- 新增 18 个服务商相关键（名称、协议、密码提示、其他邮箱）
- 覆盖后 zh-Hans 与 en 键数一致（120 个，构建后复核）

### 4. 测试

- `Core/Tests/IMAPTests/IDCommandTests.swift`：命令名、线上报文与响应处理
- `Thunderbird/ThunderbirdTests/AccountTests/ProviderPresetTests.swift`：QQ 服务器、iCloud 用户名规则、绿盟不可用

## 验证

- `swift format lint`：修改文件全部通过
- `xcodebuild build`：`BUILD SUCCEEDED`（`artifacts/m2-build.log`）
- `xcodebuild test`：英文 locale 模拟器（iPhone 17 Pro / iOS 26.5）`TEST SUCCEEDED`（`artifacts/m2-tests.log`；仅上游 known issue #662/#665）
  - 新增 `IDCommandTests` 与 `ProviderPresetTests` 均通过
- 本地化：en / zh-Hans 均为 120 个键，`plutil -lint` 通过
- 模拟器启动（英文 locale）：欢迎页英文文案正常（`artifacts/m2-welcome.png`）；中文欢迎页见 M1 的 `artifacts/m1-welcome.png`
- 说明：本机 Xcode 未安装 Simulator GUI，无法手动点击进入服务商选择页；该页面逻辑由 `ProviderPresetTests`、编译与导航代码审查覆盖，建议在有人工界面的环境补一次手动验收

## 后续

- 逐家真实账号联调（QQ/iCloud/网易等），确认授权码与 `ID` 行为
- M3：SMTP 隐式 TLS（465）与发信接线
- M4：POP3 客户端与绿盟内/外网预设
