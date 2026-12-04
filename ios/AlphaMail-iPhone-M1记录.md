# AlphaMail iPhone 版 M1 记录：fork 与重品牌

- 日期：2026-12-03
- 代码位置：`ios/`（独立 git 仓库，已在外层仓库 `.git/info/exclude` 中排除）
- 分支：`alphamail`
- 上游基线：`thunderbird/thunderbird-ios` @ `0362cae`（2026-12-02）
- 上游 remote：已保留为 `upstream`

## 已完成

- Fork 并锁定基线 commit，创建 `alphamail` 分支
- Bundle ID：`org.alphamail.ios`；测试 target：`org.alphamail.ios.tests`
- 显示名与 CFBundleName：AlphaMail（`INFOPLIST_KEY_CFBundleDisplayName` / `CFBundleName`）
- 产品名与可执行文件：`PRODUCT_NAME = AlphaMail`（产物为 `AlphaMail.app`；测试宿主 `TEST_HOST` 已同步）
- Swift 模块名固定为 `Thunderbird`（`PRODUCT_MODULE_NAME`），保证既有 `@testable import Thunderbird` 测试不受产品改名影响
- URL Scheme：`org.alphamail.ios`、`msauth.org.alphamail.ios`（Info.plist 与 OAuth 回调一致）
- 签名：`CODE_SIGN_STYLE = Automatic`，`DEVELOPMENT_TEAM = VZ272K534R`（取自本机钥匙串，可更换）
- 应用图标：`App.icon/Assets/App.svg` 替换为 AlphaMail 图标（靛蓝底 + 信纸 + 橙封口）
- 欢迎页 logo：替换为 AlphaMail 图标；欢迎页背景改为纸白 `#F6F7FB` / 深靛蓝
- 强调色 AccentColor：靛蓝 `#1E2464`
- 移除 Thundermail OAuth provider（含 `allCases` 与测试期望）
- 移除设置页捐赠入口
- 修复上游 #626 同类缺陷：`RFC822DateFormatter` 与 IMAP `ServerMessageDateFormatter` 固定 `en_US_POSIX` + 格里高利历，避免中文/其他区域设备写出或无法解析非英文日期（影响 SMTP `Date` 头、附件 Content-Disposition 与 IMAP 服务器日期）
- 远程 Feature Flags 默认关闭
- 本地化：en/en-GB 的 `app_name` 改为 AlphaMail；en 与 zh-Hans 改写欢迎页署名；zh-Hans 补充 `app_name`
- 日志子系统由 `net.thunderbird` 改为 `org.alphamail`（IMAP/JMAP/SMTP）
- `Package.resolved` 纳入版本控制（上游默认忽略），依赖分支均锁定到具体 revision
- 新增 `ios/ALPHAMAIL.md`，记录 fork 基线、构建命令、上游同步方式与后续事项

## 验证

- `plutil -lint Thunderbird/Thunderbird/Info.plist`：通过
- `swift format lint`（修改的 8 个 Swift 文件）：通过
- `xcodebuild -resolvePackageDependencies`：成功，生成并纳入 `Package.resolved`
- 模拟器构建：`BUILD SUCCEEDED`（日志 `artifacts/m1-build.log`、`artifacts/m1-build2.log`）
- 产物 Info.plist：`CFBundleIdentifier=org.alphamail.ios`、`CFBundleDisplayName/CFBundleName=AlphaMail`、`CFBundleExecutable=AlphaMail`、URL Scheme 正确
- 模拟器安装与启动成功（iPhone 17 / iOS 26.5，`org.alphamail.ios`）
- 截图：`artifacts/m1-welcome.png`（欢迎页品牌与中文文案）、`artifacts/m1-home.png`（主屏图标与 AlphaMail 名称）
- App 单元测试：英文 locale 模拟器（iPhone 17 Pro / iOS 26.5）`TEST SUCCEEDED`（日志 `artifacts/m1-tests5.log`；上游已知问题 #662、#665 仍标记为 known issue）
- 中文 locale 模拟器下，上游测试仍有 3 处英文文案假设会失败（SmartDate 的 “1 day ago”、IMAP/JMAP 错误描述的 `localizedDescription`）；产品侧日期格式化缺陷已修复，中文界面另行通过截图验证

## 待办（M1 收尾）

- 设备签名验证（需在 Xcode 中选择团队/设备）
- 正式 AlphaMail 文字标识（欢迎页当前使用方形图标代替 wordmark）
- 图标细节打磨（Icon Composer 图层/半透明效果）
- 提交 M1 改动（尚未提交）
