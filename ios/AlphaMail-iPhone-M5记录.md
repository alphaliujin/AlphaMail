# AlphaMail iPhone 版 M5 记录：QA 与分发准备

- 日期：2026-12-03
- 代码位置：`ios/`（分支 `alphamail`）
- 前置提交：M4 `1da9bcb`

## 1. 发版前加固

- POP3 连接超时 30 秒；问候应答超时 60 秒（此前连接成功但服务器不响应会无限等待）
- 既有命令超时保持 60 秒

## 2. 服务商连通性矩阵（2026-12-03，本机网络）

| 服务商 | 收件端口 | 发件端口 | 结果 |
|---|---|---|---|
| 绿盟外网 | POP3 995 / 996 | SMTP 465 / 25 | 全部 OPEN |
| QQ | IMAP 993 | SMTP 465 | OPEN |
| iCloud | IMAP 993 | SMTP 587 | OPEN |
| 网易 | IMAP 993 | SMTP 465 | OPEN |
| 移动 | IMAP 993 | SMTP 465 | OPEN |
| 电信 | IMAP 993 | SMTP 465 | OPEN |
| 联通 | IMAP 993 | SMTP 465 | OPEN |
| 新浪 | IMAP 993 | SMTP 465 | OPEN |
| 搜狐 | IMAP 993 | SMTP 465 | OPEN |
| 阿里云 | IMAP 993 | SMTP 465 | OPEN |

- 明细：`artifacts/m5-provider-matrix.txt`
- 注意：绿盟 996 端口在不同时间探测结果不一致（此前 closed、本次 OPEN），说明受网络/防火墙策略影响；添加账户时的 996→995 探测逻辑仍然必要。

## 3. 构建与运行验证

- iOS 26.5 模拟器：全量测试 `TEST SUCCEEDED`（M4 记录，`artifacts/m4-tests5.log`）
- 设备归档（无签名）：`ARCHIVE SUCCEEDED`（`artifacts/m5-archive.log`）；产物 `artifacts/AlphaMail-M5.xcarchive/Products/Applications/AlphaMail.app`（`org.alphamail.ios`，显示名 AlphaMail）
- iOS 27 模拟器（iPhone 18 Pro）：全量测试 `TEST SUCCEEDED`（`artifacts/m5-tests-ios27.log`），安装与启动正常，截图 `artifacts/m5-ios27-welcome.png`
- 真机签名与 TestFlight 上传仍需开发者账号与 App Store Connect 应用记录

### TestFlight 配置状态

- 自动签名归档成功（`-allowProvisioningUpdates`），证书为 Cloud Managed Apple Distribution
- App Store 导出成功：`artifacts/AlphaMail-TestFlight-export/AlphaMail.ipa`（14 MB，`beta-reports-active = true`，版本 1.0 / 构建 1）
- `fastlane beta` 已改为自动签名 + App Store Connect API Key 认证；新增 `fastlane/ExportOptions.plist`，Ruby 语法与 plist 校验通过
- API 认证成功；Bundle ID `org.alphamail.ios` 已存在（资源 ID `K9GSNVPD7V`）
- **阻塞**：App Store Connect 中尚无 `org.alphamail.ios` 的应用记录；API 不支持创建 App（`POST /v1/apps` 返回 403，仅允许 GET/UPDATE），上传时报 `Unable to find Apple ID for Bundle ID`
- 解决：在 App Store Connect → My Apps → **+** → New App 创建：iOS、名称 AlphaMail、Bundle ID `org.alphamail.ios`、SKU `alphamail-001`；创建后即可重试上传
- 完成上传所需：

```bash
export APP_STORE_CONNECT_API_KEY_PATH="$HOME/.appstoreconnect/private_keys/AuthKey_58Q6QDW4RW.p8"
export APP_STORE_CONNECT_API_KEY_ID=58Q6QDW4RW
export APP_STORE_CONNECT_ISSUER_ID=<Users and Access → Integrations 中的 Issuer ID>
xcrun altool --upload-app -f artifacts/AlphaMail-TestFlight-export/AlphaMail.ipa -t ios \
  --apiKey "$APP_STORE_CONNECT_API_KEY_ID" --apiIssuer "$APP_STORE_CONNECT_ISSUER_ID"
```

## 4. 发布检查清单

### 签名与 App Store Connect

- [ ] 确认 Apple Developer Program 团队（当前工程 `DEVELOPMENT_TEAM = VZ272K534R`）
- [ ] 在开发者后台注册 Bundle ID `org.alphamail.ios`（测试 `org.alphamail.ios.tests`）
- [ ] App Store Connect 新建应用记录，选择对应 Bundle ID
- [ ] Xcode 选择团队并启用自动签名，真机安装验证
- [ ] 归档后通过 Organizer 上传 TestFlight（或使用 `fastlane beta`，需证书、描述文件、App Store Connect API Key 等环境变量）

### 测试分发

- [ ] TestFlight 内部测试（最快，最多 100 名内部测试员；构建 90 天有效）
- [ ] 如需外部测试：提交 Beta App Review，外部测试员最多 1 万
- [ ] 企业内部使用：Apple Business Manager 自定义 App + MDM 分发（推荐给绿盟员工）

### 公开上架（可选）

- [ ] 中国大陆 App Store 需 ICP 备案（2023 年起要求）
- [ ] 隐私清单与 App Store 隐私标签（无分析/遥测；凭据存 Keychain）
- [ ] 出口合规：工程已设置 `ITSAppUsesNonExemptEncryption = NO`
- [ ] App 名称不得使用 Thunderbird 商标；已改名 AlphaMail

## 5. 功能 QA 清单（需真实账号）

| 项目 | 步骤 | 预期 |
|---|---|---|
| 绿盟外网 | 添加 `@nsfocus.com`，收/发密码 | 996 优先、995 回退；POP3 收信、SMTP 465 发信 |
| 绿盟内网 | VPN 下添加 `@intra.nsfocus.com` | POP3 995 收信、SMTP 25 发信 |
| QQ | 授权码 | IMAP 993 收信、SMTP 465 发信 |
| iCloud | App 专用密码 | IMAP 993 收信、SMTP 587 发信 |
| 网易/移动/电信/联通/新浪/搜狐/阿里云 | 授权码/密码 | 收信与发信各一次 |
| 中文邮件 | 发送中文主题与正文 | 收件端显示正常，无乱码 |
| 回复/转发 | 从邮件打开撰写页 | 主题与地址预填正确 |
| POP3 大邮箱 | 绿盟外网收件箱 | 列表显示最新 50 封，打开正文正常 |

### 真机 QA 发现与修复（2026-12-04）

- 绿盟配置要求输入完整邮箱地址：已改为「账号 + 域名选择器」（`@nsfocus.com` / `@intra.nsfocus.com`），粘贴完整地址时自动拆分到两项
- 只填发件密码、收件密码留空时，等待较长时间后提示「无法连接邮件服务器」：
  - 主要原因：POP3 问候语竞态。原实现先 `connect()` 返回再把响应 handler 加入 pipeline，服务器在 TLS 握手完成后立即发送的问候语若先到达会被丢弃，只能等 60 秒超时。现在把问候语 handler 装入 `channelInitializer`，连接建立前就位
  - 次要原因：996/995 串行探测，每个最多 30 秒连接 + 60 秒应答超时。现改为两个端口并行探测，并使用 15/20 秒短超时
  - 错误提示拆分：「无法连接邮件服务器，请检查网络」与「无法登录收件服务器，请检查收件密码」
- 回归测试：新增 `POP3GreetingHandlerTests`（问候语读取后自摘除、错误路径）

## 6. 已知限制（发版说明需注明）

- 无后台收信/推送；仅应用启动与手动刷新
- 撰写为纯文本；无已发送归档、草稿、附件
- POP3 仅显示最新 50 封
- Gmail/微软 OAuth 后置；S/MIME 未实现
- 本机无 Simulator GUI，部分界面流程未手动点击验收
