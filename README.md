# 桌面黑色遮罩透明度调节（DesktopDarkMask）

调节 iOS 桌面相关界面「背景模糊之后那层把背景压黑的遮罩」的透明度 —— 只改压黑层，不动模糊本身。

- 目标设备：iOS 15.4.1 / iPhone 12 mini / Dopamine（rootless）
- 作者 / 维护者：Roxy99999

## 功能

一个「遮罩透明度」滑块（0–100）：

- **0%** — 遮罩完全黑（不透明）
- **50%** — 系统原生效果（默认值，完全走系统原始逻辑）
- **100%** — 遮罩全透明（不再压黑）

覆盖界面：

| 界面 | 底层控制点 |
| --- | --- |
| 后台切换器（多任务卡片） | `SBFluidSwitcherAnimationSettings` 的 dimming alpha |
| 桌面打开 App / 返回桌面的转场 | 同上（`dimmingAlphaInApplication`） |
| 负一屏 Today View | CoreMaterial `homeScreenOverlay` recipe 的 `tintAlpha` |
| 下拉搜索 Spotlight | CoreMaterial `knowledgeBackground` recipe 的 `tintAlpha` |
| 文件夹展开背景 | CoreMaterial `folderExpandedBackgroundHome` recipe 的 `tintAlpha` |

> App 资源库（App Library）在 iOS 15 上复用主屏那套 backdrop，是否随负一屏一起变化需在真机确认。

## 实现要点

- 50% 时不改写任何系统值，天然精确还原系统默认，不依赖硬编码 alpha。
- 非 50% 时以系统原始值为锚点分段线性映射：0%→全黑(1.0)，100%→全透明(0.0)。
- recipe 只改 `baseMaterial.tinting.tintAlpha` 一个键，`blurRadius` 等模糊参数原样透传。
- 按 recipe 名精确匹配，不碰控制中心 / 通知中心 / Dock / 锁屏。
- CoreMaterial 的两种 init 签名（4 参数 / 3 参数）运行时判断兜底。

## 编译

GitHub Actions 云编译（macos-latest + Theos）。本地需 Theos 与 iOS SDK：

```bash
make THEOS_PACKAGE_SCHEME=rootless
bash assemble.sh
```

产物 `DesktopDarkMask.deb` 为 rootless 包，主 dylib 与设置 bundle 均为 arm64 + arm64e 双架构。

## 使用

安装后在「设置 → DesktopDarkMask / 桌面黑色遮罩透明度调节」调整滑块，修改后重启用户空间生效。
