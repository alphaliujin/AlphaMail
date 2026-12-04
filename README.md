# AlphaMail

AlphaMail 是基于 [Thunderbird](https://www.thunderbird.net/) 桌面版与 [Thunderbird iOS](https://github.com/thunderbird/thunderbird-ios) 定制的邮件客户端，提供 **macOS、Windows、iOS** 三个版本。默认简体中文，并针对绿盟（NSFOCUS）邮箱环境做了专门适配。

- 上游基线：Thunderbird `163.0a1`（2026 年源码布局）、thunderbird-ios `main` @ `0362cae`
- 许可证：MPL-2.0（保留上游文件头与许可）

## 版本状态

| 平台 | 形态 | 状态 |
|---|---|---|
| macOS | arm64 应用 / 签名并公证的 DMG | 已验证，可分发 |
| Windows 10/11 x64 | NSIS 安装包、MSIX | 构建与安装验证通过；正式签名证书与 `resources.pri` 待完成 |
| iOS 18+ | Swift 客户端（thunderbird-ios fork） | MVP：绿盟 POP3 + SMTP 已实现 |

## 主要特性

- **品牌**：AlphaMail 名称、图标（靛蓝底板 + 纸白信纸 + 橙色封口）、关于页与账户中心 logo，覆盖 macOS/Windows/MSIX/iOS 资源。
- **简体中文**：默认界面中文，补全缺失翻译并建立语言包重建/安装流程（`./mach build langpack-zh-CN`）。
- **账户中心**：绿盟内外网、QQ、iCloud、微软、Gmail、网易、移动、电信、联通、新浪、搜狐、阿里云共 12 个入口；新建邮箱后跳过通讯录/日历自动发现。
- **绿盟邮箱**：外网收件 996/995 动态探测，内网/外网服务器与密码策略内置；iOS 端使用「账号 + 域名选择器」（`@nsfocus.com` / `@intra.nsfocus.com`）。
- **精简**：移除聊天模块、日历/任务、OpenPGP；保留 S/MIME 与通用 E2EE 设置。
- **性能**：启动只恢复邮件标签页，关闭启动页、自动更新、遥测、区域查询与应用内通知，收信间隔 30 分钟，移除 Thundermail 内置附加组件。
- **iOS**：IMAP/POP3、SMTP 隐式 TLS（465）、IMAP `ID`（兼容网易 163/126）、绿盟 POP3 预设、zh-Hans 本地化。

## 仓库结构

```
AlphaMail/
├── comm/        Thunderbird 桌面源码，桌面版定制集中在这里
├── ios/         Swift iOS 客户端（thunderbird-ios fork）及 M1–M5 记录
├── mac/         macOS 构建产物与日志（git 忽略）
├── windows/     Windows 构建清单、脚本与日志（产物 git 忽略）
├── icons/       图标与品牌资产
├── mozconfig    桌面版构建配置
├── AlphaMail-修改说明.md  桌面版全部定制说明
└── AlphaMail-待办.md      日历/OpenPGP 移除清单（已实施）
```

`mac/artifacts/`、`windows/artifacts/`、`ios/artifacts/` 中的构建产物、DMG、xcarchive 与日志不进入版本库。

## 构建

### 桌面版（macOS）

```bash
./mach build                    # 完整构建
./mach build faster             # 仅改前端资源时
./mach build langpack-zh-CN     # 重新生成简体中文语言包
open obj-aarch64-apple-darwin*/dist/AlphaMail.app
```

`mozconfig` 关键项：

```text
ac_add_options --enable-project=comm/mail
ac_add_options --with-branding=comm/mail/branding/alphamail
ac_add_options --with-distribution-id=org.alphamail
ac_add_options --with-l10n-base=<本机 l10n 快照路径>
```

打包与签名/公证流程（含语言包放入、helper 签名顺序、`--timestamp=http://timestamp.apple.com/ts01`）见 [AlphaMail-修改说明.md](AlphaMail-修改说明.md)。

### Windows

构建与验证步骤见 [windows/AlphaMail-Windows-构建验证清单.md](windows/AlphaMail-Windows-构建验证清单.md)；所需 `win-*` 脚本与 Windows 版 mozconfig 在 `windows/artifacts/`。

### iOS

```bash
cd ios
xcodebuild build \
  -workspace Thunderbird.xcworkspace \
  -scheme Thunderbird \
  -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  CODE_SIGNING_ALLOWED=NO
```

部署目标为 iOS 18；签名、TestFlight 归档与上传流程见 [ios/ALPHAMAIL.md](ios/ALPHAMAIL.md)。

## 文档

- [AlphaMail-修改说明.md](AlphaMail-修改说明.md) — 桌面版定制、账户中心、本地化、裁剪与验证记录
- [AlphaMail-待办.md](AlphaMail-待办.md) — 日历/OpenPGP 移除实施清单
- [windows/AlphaMail-Windows-构建验证清单.md](windows/AlphaMail-Windows-构建验证清单.md) — Windows 构建、NSIS/MSIX 与验证
- [ios/ALPHAMAIL.md](ios/ALPHAMAIL.md) — iOS fork 的重品牌、构建与 TestFlight
- [ios/AlphaMail-iPhone-可行性评估.md](ios/AlphaMail-iPhone-可行性评估.md) — iOS 版技术路线评估
- iOS 里程碑：[M1](ios/AlphaMail-iPhone-M1记录.md)、[M2](ios/AlphaMail-iPhone-M2记录.md)、[M3](ios/AlphaMail-iPhone-M3记录.md)、[M4](ios/AlphaMail-iPhone-M4记录.md)、[M5](ios/AlphaMail-iPhone-M5记录.md)

## 已知限制

- 桌面版仅覆盖 macOS 与 Windows，Linux 不在构建与验证范围内。
- 桌面版关闭了自动更新、遥测与崩溃报告；zh-CN 依赖发行版语言包，需随构建安装。
- iOS 版无后台收信/推送，仅在启动与手动刷新时收信；TestFlight 上传前需在 App Store Connect 手动创建应用记录。
- 上游 Thunderbird/Firefox 名称与商标归 Mozilla/MZLA 所有，本项目仅保留 MPL-2.0 许可下的代码权利。
