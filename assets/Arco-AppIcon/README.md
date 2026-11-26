# App 图标 · 方案 8A 深色经典

配色：背景 #2B1C4F → #140D2B；橙色箭头 #FFC08A → #FF7A1A；紫色箭头 #C9B0FF → #7C3AED。

## 目录
| 路径 | 用途 |
|---|---|
| `src/icon-macos.svg` | 母版矢量（macOS 规范，1024 画布内 824 主体 + 留白） |
| `src/icon-rounded.svg` | 满版圆角 logo（网站、文档、宣传图） |
| `src/icon-square.svg` | 满版直角（应用商店/系统会自己裁圆角的场景） |
| `png/` | 常用 PNG：16–1024 各尺寸 |
| `macos/AppIcon.icns` | macOS 图标文件，可直接给 .app 用 |
| `macos/AppIcon.appiconset/` | 拖进 Xcode 的 `Assets.xcassets` 替换 AppIcon |
| `menubar/MenuBarIcon.imageset/` | 菜单栏模板图标（黑色单色，系统自动适配深浅色），拖进 `Assets.xcassets` |
| `menubar/*.png` | 菜单栏图标 PNG 18/36/54 px |
| `harmony/foreground.png` `background.png` `layered_image.json` | HarmonyOS 分层图标 |

## Xcode（macOS）
1. 把 `AppIcon.appiconset` 拖进 `Assets.xcassets`（替换原来的 AppIcon）。
2. 把 `MenuBarIcon.imageset` 也拖进去，SwiftUI 中：
   `MenuBarExtra { … } label: { Image("MenuBarIcon") }`
   （模板图标会随菜单栏自动变黑/白）

## DevEco Studio（HarmonyOS）
1. `foreground.png`、`background.png` 放到 `AppScope/resources/base/media/` 和 `entry/src/main/resources/base/media/`。
2. `layered_image.json` 放到同样的 `media/` 目录。
3. `app.json5` 的 `icon` 和 `module.json5` 中 ability 的 `icon` 设为 `$media:layered_image`。
