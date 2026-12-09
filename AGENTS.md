# Pane 项目事实

- 独立 macOS 应用，中文名“分寸”，bundle ID `com.yost.pane`，macOS 13+。
- 当前开发范围及来源边界见 `docs/EXTRACTION.md`；验收项见 `docs/DESIGN.md`；完成状态以 `docs/VALIDATION.md` 的实际证据为准。
- `Sources/Pane` 是主程序；`Tests/PaneTests` 是 XCTest，不能编入发布包。
- 原生 SwiftUI / AppKit，无第三方依赖；不能为分屏引入原 MacOptimizer 的 ChargeHelper、DNS、清理、Shell 或 UIState。
- `./test.sh` 运行硬件无关测试；`./build.sh` 生成通用版 app 和 ZIP。受限构建环境可设 `DISABLE_COMPILER_SANDBOX=1`，只影响 Swift 编译器插件。
- macOS 新 SDK 不接受自身 bundle ID 作为 UserDefaults suite。打包运行用 `.standard`；测试和预览用独立临时设置域。
- 打包在 `/private/tmp` 中签名后生成不带扩展属性的 ZIP，避免 iCloud 文稿目录重新添加 FinderInfo。签名验收以 ZIP 新解压副本为准。
- 发布包默认本地临时签名；签名、公证和安装行为不能因编译通过而自动记为已验证。
- 窗口移动只能由明确的放置、确认预览或 Shift 拖放触发；编辑比例本身不移动窗口。
- 原窗口关闭、失去权限、屏幕断开时应跳过，不能猜测并改动其他窗口。撤销须绑定具体窗口。
- 全局鼠标监听默认关闭。普通拖动不做窗口 AX 查询，退出时停止监听并取消延迟回调。
- 导入原程序数据仅通过 `PanePreferences.importKeys` 允许表；不能写回 `com.yost.macoptimizer` 域。
- UI 截图不是实际窗口控制验收。需要用户手动授予新应用辅助功能权限，再检查真实移动、撤销与拖放；未完成时标“未验收”。
