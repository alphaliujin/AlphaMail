# AlphaMail 图标包 · B 信件

主标志：靛蓝圆角底板 + 纸白信纸 + 橙色封口。本目录里所有图标都由同一份母版生成，尺寸不同只改分辨率与光学补偿，形状不改。

## 目录

```
alphamail-icons/
├─ svg/         矢量母版（所有位图都由它们导出）
├─ png/rounded/ 圆角版：网页、macOS、头像、通用位图
├─ png/square/  满版方形：iOS、Android 旧版、App Store
├─ ios/         AppIcon 命名的 iOS 尺寸
├─ android/     自适应图标前景/背景、密度图、通知栏单色图标
├─ web/         favicon、apple-touch-icon、PWA 图标、manifest
├─ app.icns     macOS 应用图标（16–1024）
└─ app.icns
```

## 颜色

| 名称 | 值 | 用在哪 |
| --- | --- | --- |
| 靛蓝 700 | `#1E2464` | 底板、主色 |
| 靛蓝 900 | `#141847` | 深色底、阴影替代 |
| 活力橙 500 | `#FF6B2C` | 封口，唯一的强调色 |
| 纸白 | `#F6F7FB` | 信纸 |

底色与封口不要换成第二种颜色。图标里只有这三块颜色，多一块就散。

## 几何

- 画布 120×120，底板圆角 27（= iOS 图标比例 22.5%）。
- 信纸 80×48，居中；封口 84×36，比信纸两侧各宽 2。
- 满版方形版没有任何圆角与留边，由系统自行裁形状。

## 光学补偿

32px 及以下使用 `svg/alphamail-icon-small-16-32.svg`：图形整体放大 12%，抵消边缘像素被吃掉的部分。16px 时封口与信纸的交界仍然清楚；再小（<16px）不建议使用本标志。

## 各平台对应

| 场景 | 用哪个文件 |
| --- | --- |
| iOS App Store | `ios/AppIcon-1024@1x.png`（满版、无透明） |
| iOS 桌面 | `ios/AppIcon-60@2x.png` / `60@3x` 等 |
| macOS | `app.icns` |
| Android 自适应 | `android/ic_launcher_foreground.png` + `background.png` |
| Android 通知栏 | `android/ic_stat_mono-24.png`（单色，系统染色） |
| 浏览器 | `web/favicon.ico` 或 `favicon-16/32.png` |
| PWA | `web/icon-192.png`、`icon-512.png`、`maskable-512.png` |
| 网页 / 文档 / 头像 | `png/rounded/` 里挑尺寸 |

## 不要做

- 不要拉伸成非正方形，也不要自己改圆角。
- 不要把图标放进另一个圆圈或方块里再使用。
- 不要给封口换色，也不要在图标上加文字。
- 深色界面上直接用母版即可，不需要另做反白版——信纸本身就是亮的。
