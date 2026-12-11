# 分寸 · Pane

原生 macOS 分屏工具。选一个区域，放入当前窗口；拖动分隔线，调整桌面布局。

[产品页面](https://yostyang.github.io/pane/) · [English](https://yostyang.github.io/pane/en/) · [下载预览版](https://github.com/yostyang/pane/releases/tag/v0.3.0)

从 [Mac一键优化 2.19.4](https://github.com/yostyang/mac-optimizer/tree/a4e7fbb660bee52ae6aef73a97cfe5973f21e946) 的分屏能力提取并重新设计。macOS 13+，支持 Apple 芯片与 Intel；没有第三方依赖。

## 下载与使用

从 [GitHub Releases](https://github.com/yostyang/pane/releases/tag/v0.3.0) 下载 `Pane-0.3.0.zip` 并解压。0.3.0 是预览版，应用包使用临时签名，尚未公证。查看[实测记录](docs/VALIDATION.md#030)了解当前状态。

1. 打开 `分寸.app`。首次移动窗口前，点击“开启辅助功能”，在系统设置中允许“分寸”，回到应用点“重新检查”。
2. 在“分区”页选择显示器和布局。拖动分隔线、按方向键或输入数字来调整比例，再点「保存布局」。按住 Shift 加方向键可按 1% 微调，拖动时按住 Option 也可微调。
3. 点选要整理的应用，再用菜单栏图标打开快捷面板。分寸内可按 `⌘⌥P` 打开。预览后按 Return，或按 `1–8` 直接归位。Esc 关闭面板。
4. 在主界面选择区域后点“放到选中分区”，可移到指定显示器。“撤销移动”恢复刚才操作；主界面快捷键是 `⌘⌥Z`。
5. 开启“⇧ 拖动分屏”后，按 Shift 拖动窗口标题栏，在高亮区松手。

工作模式：在“工作模式”页刷新窗口，勾选需要保存的窗口，输入名字并保存。恢复时先查看预览，再确认。原窗口找不到、屏幕断开或大小不合适时，会逐项跳过并解释。

应用分区：选择具体窗口、屏幕和分区，添加指定，再预览归位。“允许同区叠放”可将多个窗口放在同一区；用列表中的“切到前面”切换。

原 Mac一键优化用户可在“设置”里主动导入布局、工作模式和应用分区。请只在一个工具中开启 Shift 拖动。

## 开发与构建

需要 Xcode Command Line Tools / Xcode 的 macOS SDK 和 Swift 5.9+。

```sh
./test.sh
./build.sh
open build/分寸.app
```

默认打包通用版应用和 `build/Pane-<版本>.zip`。`HOST_ONLY=1 ./build.sh` 仅构建当前架构。默认使用本地临时签名。设置 `SIGNING_IDENTITY` 可使用本机可用的签名证书。

在「工作模式」点选一个已保存的模式，会列出每扇窗口的目标屏幕、尺寸和跳过原因。取消勾选可排除个别窗口。确认时若窗口或屏幕有变化，分寸会更新预览并等你再次确认。恢复结果旁可撤销这次移动。

```sh
# 界面启动检查，不监听全局事件，不请求辅助功能
build/分寸.app/Contents/MacOS/Pane --smoke

# 查询这个应用进程的权限与屏幕状态（只读 JSON）
build/分寸.app/Contents/MacOS/Pane --status

# 页面、最小窗口和上下拆分的浅色 / 深色截图，使用独立临时设置域
build/分寸.app/Contents/MacOS/Pane --snapshot /private/tmp/pane-snapshots
```

详见 [拆分评估](docs/EXTRACTION.md)和[设计与验收](docs/DESIGN.md)。
