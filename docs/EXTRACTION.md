# 分屏拆分评估与实现记录

评估日期：2026-12-09。来源：[yostyang/mac-optimizer](https://github.com/yostyang/mac-optimizer/tree/a4e7fbb660bee52ae6aef73a97cfe5973f21e946)，提交 `a4e7fbb660bee52ae6aef73a97cfe5973f21e946`，`Info.plist` 版本 `2.19.4 (51)`。本机原 checkout 停留在 2.15.1，本次先读取 GitHub main，再从新提交生成隔离快照，没有在旧代码上推断现状。

## 结论

可以拆分为独立 macOS 应用。当前分屏目录有 13 个 Swift 文件、4,438 行，已包含布局几何、AX 窗口驱动、显示器标识、Shift 拖放、工作模式、应用分区、叠放与切换。它使用 AppKit、SwiftUI、ApplicationServices 和系统框架，没有第三方库，也没有依赖充电助手、root 服务、DNS 或清理能力。

不能直接把 `Split` 目录整体复制成应用。文件名和目录并不等于模块边界：`V213.swift` 混有主程序监控与快捷操作，`V210.swift` 还包含清理恢复，`V26Split.swift` 的 UI 与命令面板依赖外壳。旧应用启动入口负责启动拖动监听；单独复制 UI 不会获得完整运行流程。

## 边界与处理

| 来源 | 可复用内容 | 独立应用的处理 |
| --- | --- | --- |
| `V26Split.swift` | SplitLayout、显示器、AXWindowDriver、SplitPrefs、目标跟踪 | 提取为 SplitCore；重写控制器，去掉 CmdItem、StatusBar、Toast、主程序页面依赖 |
| `V210.swift` | SplitCustom 百分比编辑算法 | 仅提取纯算法，排除清理恢复 |
| `SplitZones.swift` | 数据 schema、上下比例、空间名称 | 提取为 SplitNames；缩略图用新 SwiftUI 组件 |
| `V210Drag.swift` | 拖放状态机、窗口匹配、非激活浮层 | 保留核心，改色，增加过期操作校验和停止后的回调取消 |
| `WorkMode.swift` | 保存、匹配、预览计划、执行与撤销、窗口列举 | 保留模型与业务；UI 由新 AppModel / WorkViews 实现 |
| `AppZones.swift` / `ZoneStack.swift` | 具体窗口角色、分区计划、叠放、激活后 raise | 保留并修复后来加入的窗口导致首个成员未标为叠放的问题 |
| `WorkModeView.swift` / `SplitRatioEditor.swift` | 原有操作流程可作为参考 | 重写界面；不引入原程序设计系统、导航或全局 Shell |
| `ZoneOccupancy.swift` / `ZoneRail.swift` / `ZoneTabBar.swift` | 桌面自动隐藏图标条 | 0.1 使用应用分区列表里的“切到前面”，不运行原版桌面图标条 |

## 已落地的新设计

工作名为「分寸」，工程名 Pane，独立 bundle ID `com.yost.pane`，macOS 13 起，SwiftUI + AppKit，无第三方运行依赖。

主界面围绕任务分成四页：

1. **分区**：左边选显示器和预设，右边是可编辑画布；竖线调栏宽，横线调上下比例；支持方向键每步 5%、Shift 精调 1%、数字输入、2–4 栏和重置。编辑布局不会自动移动窗口。
2. **工作模式**：选择已经打开的具体窗口，保存位置与大小；恢复前显示可移动项和跳过原因，确认时再次核对窗口与屏幕。
3. **应用分区**：将具体窗口绑定到某屏某区，可允许叠放；先预览再移动，列表中可将现有窗口切到前面。
4. **设置**：辅助功能、Shift 拖动、快捷键选择和主动导入原程序设置。

菜单栏与全局快捷键打开一个精简面板。每个动作有高亮目标区的缩略图；按 1–8 放置，Esc 关闭。默认 `⌃⌥ Space`，备选 `⌃⌥ Return`；注册失败会提示冲突。

视觉采用系统字体、低饱和绿色和浅中性表面，跟随系统浅色/深色模式。焦点是屏幕布局与当前窗口，主操作及撤销固定在底栏。

## 数据与权限

新应用只在自己的 `com.yost.pane` 设置域保存数据。主动导入时只复制分区布局、间距、工作模式和应用规则的允许键；不导入充电、DNS、系统控制、旧快捷键或拖动开关，也不修改原程序域。导入会覆盖分寸已有的同类设置，界面先告知并确认。

新应用检查的是自身的辅助功能信任状态，不能以原程序已获授权代替验证。界面使用 `AXIsProcessTrustedWithOptions` 提示授权，并打开系统设置。参考 [Apple AXIsProcessTrustedWithOptions](https://developer.apple.com/documentation/applicationservices/1459186-axisprocesstrustedwithoptions)。

窗口移动不需要原程序的特权助手。系统 API 超时在本进程设置为 0.3 秒，避免单次 AX 调用使用较长默认等待；多窗口批量调用仍可能累计耗时。参考 [Apple AXUIElementSetMessagingTimeout](https://developer.apple.com/documentation/applicationservices/1459345-axuielementsetmessagingtimeout)。

同时运行两个分屏工具时，用户应只在一个工具开启 Shift 拖放，避免二者处理同一次鼠标事件。新应用初始关闭拖放，不自动改变原程序设置。

## 正确性改进

- 打开工具前记录具体 AX 窗口，操作时不重新选同应用的其他窗口；原窗口关闭时跳过。
- 显示器按 UUID 保存布局；用户可将窗口移动到所选显示器，坐标支持左侧、上方及负原点屏幕。
- 使用最大重叠面积判断窗口所属屏幕。
- 全屏及最小化窗口不进入移动入口；读取 AXValue 时检查类型。
- 撤销实际读回后才报告成功。批量撤销检查窗口 ID、进程和应用身份，关闭的原窗口跳过；未完全恢复的窗口保留再试机会。
- Shift 拖放延迟执行前重新检查布局；停止监听、新拖动或其他窗口操作会取消旧回调，避免迟到的重试覆盖撤销。
- 工作模式和应用规则在确认时重新生成计划；变化后要求重新核对，不执行旧预览。
- 非 Shift 拖动不做窗口辅助功能查询。

## 0.5.0 叠放切换条

对照 [Mac一键优化的 Split 目录](https://github.com/yostyang/mac-optimizer/tree/main/Sources/MacOptimizer/Split) 中的 `ZoneOccupancy.swift`、`ZoneRail.swift`、`ZoneTabBar.swift`。分寸分别在 `StackGeometry.swift`、`StackMonitor.swift`、`StackPanel.swift` 实现分区匹配、事件监听和非激活浮窗。复用现有的窗口身份校验及激活流程，沿用分寸自己的设置域。开关 `split.stackRail` 不从原应用导入。

## 验证边界

单元测试使用假窗口驱动与隔离设置域，不移动用户窗口。截图检查与本机启动只能验证界面与进程，不能替代真实辅助功能授权和跨应用拖放。具体结果记录在 `VALIDATION.md`；未完成的检查保留为未验收。

本轮没有修改、移除或发布 Mac一键优化中的分屏功能，也没有新建远端仓库。新工程独立保存在同级 `pane` 目录。后续若保留两个产品，建议以测试约束维护共同几何算法；等独立产品稳定后再决定是否提取共享 Swift Package，避免现在就引入双产品发布依赖。
