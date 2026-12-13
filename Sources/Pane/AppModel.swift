import AppKit
import SwiftUI
import ApplicationServices

enum WorkspaceTab: String, CaseIterable { case layout = "分区", modes = "工作模式", rules = "应用分区", settings = "设置" }

struct LayoutPreset: Identifiable {
    var id: String
    var title: String
    var detail: String
    var columns: [Int]
    var rows: [[Int]]
    static let all: [LayoutPreset] = [
        .init(id: "halves", title: "并排", detail: "左右各一半", columns: [50, 50], rows: [[], []]),
        .init(id: "focus", title: "主次", detail: "左宽右窄", columns: [67, 33], rows: [[], []]),
        .init(id: "wide", title: "宽屏", detail: "中间宽，两侧窄", columns: [25, 50, 25], rows: [[], [], []]),
        .init(id: "reference", title: "参考", detail: "左一右二", columns: [67, 33], rows: [[], [50, 50]]),
        .init(id: "quarters", title: "四格", detail: "四区等分", columns: [50, 50], rows: [[50, 50], [50, 50]])
    ]
}

final class AppModel: ObservableObject {
    let controller: SplitController
    let defaults: UserDefaults
    let windows: SystemWorkWindows
    let previewOnly: Bool
    @Published var tab: WorkspaceTab = .layout
    @Published var displays: [SplitDisplay] = []
    @Published var displayID = ""
    @Published var selectedZone = 0
    @Published var revision = 0
    @Published var trusted = false
    @Published var targetName = "尚未选中窗口"
    @Published private(set) var targetTitle: String?
    @Published var notice = ""
    @Published var ruleSelections: [String: LiveWindow] = [:]
    @Published var dragStatus = ""
    var dragHint: String {
        if !dragEnabled { return "开启后，按住 Shift 拖动其他应用的标题栏。" }
        if !trusted { return "尚未获得辅助功能权限，拖动分屏暂不可用。" }
        if !DragZones.shared.running { return "监听未启动，请关闭后重新打开拖动分屏。" }
        return dragStatus.isEmpty ? "按住 Shift 拖动标题栏，移入高亮分区后先松鼠标。" : dragStatus
    }
    @Published var dragEnabled = false
    @Published private(set) var stackRailEnabled = false
    @Published var stacks: [ZoneStack] = []
    var stackHint: String {
        if stackRailEnabled && !trusted { return "开启辅助功能后，即可切换叠放窗口。" }
        if !stacks.isEmpty { return "已识别 \(stacks.count) 个叠放区。移到分区左缘，点击图标切换窗口。" }
        return "把两个窗口放到同一区，移到分区左缘即可切换。"
    }
    var onStackChange: (() -> Void)?
    var showStack: ((ZoneStack) -> Void)?
    var selectStackWindow: ((UInt32, ZoneStack) -> Void)?

    @Published var live: [LiveWindow] = []
    @Published var selectedWindows = Set<UInt32>()
    @Published var modes: [WorkLayout] = []
    @Published var rules: [AppZone] = []
    @Published var modeName = ""
    @Published var modePreview: WorkRestorePreview?
    @Published private(set) var modeResultLines: [String] = []
    @Published var rulePlan: [AppZonePlanner.Step]?
    @Published var resultLines: [String] = []
    @Published var batchUndo: [WorkUndoItem] = []
    @Published var hotkeyNotice = ""
    @Published private(set) var drafts: [String: LayoutConfiguration] = [:]
    private var batchIsMode = false
    private var undoIdentity: [UInt32: LiveWindow] = [:]
    private var editUndo: (modes: [WorkLayout], rules: [AppZone])?
    private var rulePreviewSource: [AppZone]?
    private var screenObserver: NSObjectProtocol?
    private var activationObserver: NSObjectProtocol?
    var onDragChange: ((Bool) -> Void)?

    init(controller: SplitController = .shared, defaults: UserDefaults = PanePreferences.defaults, previewOnly: Bool = false) {
        self.controller = controller; self.defaults = defaults; self.previewOnly = previewOnly
        self.windows = SystemWorkWindows.shared
        controller.prefs = SplitPrefs(defaults)
        modes = WorkStore(defaults).layouts(); rules = AppZoneStore(defaults).all()
        dragEnabled = defaults.bool(forKey: DragZones.prefKey)
        stackRailEnabled = defaults.bool(forKey: "split.stackRail")
        refreshDisplays()
        trusted = !previewOnly && controller.driver.trusted()
        controller.didMove = { [weak self] in self?.batchUndo = []; self?.undoIdentity = [:]; self?.onStackChange?(); self?.objectWillChange.send() }
        if !previewOnly {
            _ = controller.tracker
            screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.refreshDisplays() }
            activationObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async { self?.refreshTarget(capture: !NSApp.isActive) }
            }
        }
    }

    deinit {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
    }

    var prefs: SplitPrefs { controller.prefs }
    var display: SplitDisplay? { displays.first { $0.uuid == displayID } }
    var savedLayout: LayoutConfiguration { prefs.layout(for: displayID) }
    var columns: [Int] { savedLayout.columns }
    var rows: [[Int]] { savedLayout.rows }
    var names: [String] { savedLayout.names }
    var editingLayout: LayoutConfiguration { drafts[displayID] ?? savedLayout }
    var hasDraft: Bool { drafts[displayID] != nil }
    var canPlace: Bool { trusted && display != nil && controller.capturedWindow != nil && !hasDraft }
    var canUndo: Bool { controller.canUndo || !batchUndo.isEmpty }
    var canUndoMode: Bool { batchIsMode && !batchUndo.isEmpty }
    var canUndoEdit: Bool { editUndo != nil }
    var target: SplitTarget? { controller.captured ?? controller.tracker.lastExternal }
    var shownNotice: String { notice.isEmpty ? controller.last : notice }

    func refreshDisplays() {
        let connected = controller.screens.displays
        let unconfigured = connected.filter { prefs.weights($0.uuid) == nil }
        guard connected != displays || !unconfigured.isEmpty else { return }
        displays = connected
        for d in unconfigured {
            prefs.set(d.visible.width / max(1, d.visible.height) > 2.2 ? .threeCol : .halves, for: d.uuid)
        }
        if !displays.contains(where: { $0.uuid == displayID }) { displayID = displays.first?.uuid ?? "" }
        changed()
    }

    func refreshTarget(capture: Bool = false) {
        if previewOnly { return }
        let wasTrusted = trusted
        trusted = controller.driver.trusted()
        if trusted && !wasTrusted { notice = "已获得辅助功能权限。" }
        if trusted != wasTrusted {
            dragStatus = ""
            onStackChange?()
            if dragEnabled { onDragChange?(false); onDragChange?(true) }
        }
        if capture || (trusted && !wasTrusted) { controller.capture() }
        targetName = target?.name ?? "尚未选中窗口"
        targetTitle = controller.capturedWindow?.title
    }

    func selectDisplay(_ id: String) { displayID = id; selectedZone = 0; changed() }

    func changed() {
        revision += 1
        clampSelectedZone()
        // A stale preview must never become an executable plan after an edit.
        rulePlan = nil; rulePreviewSource = nil
        onStackChange?()
    }

    func preset(_ preset: LayoutPreset) {
        editLayout(LayoutConfiguration(columns: preset.columns, rows: preset.rows, gap: editingLayout.gap))
    }

    func updateColumns(_ values: [Int], on displayID: String? = nil) {
        guard displayID == nil || displayID == self.displayID else { return }
        var draft = editingLayout
        draft.columns = values
        draft.rows = values.indices.map { draft.rows[safe: $0] ?? [] }
        editLayout(draft)
    }
    func updateRows(_ values: [Int]?, column: Int, on displayID: String? = nil) {
        guard displayID == nil || displayID == self.displayID else { return }
        var draft = editingLayout
        guard draft.rows.indices.contains(column) else { return }
        draft.rows[column] = values ?? []
        editLayout(draft)
    }
    func updateGap(_ value: Int) {
        var draft = editingLayout
        draft.gap = value
        editLayout(draft)
    }
    func resetLayout() {
        var standard = LayoutConfiguration.standard
        standard.gap = editingLayout.gap
        editLayout(standard)
    }

    private func editLayout(_ draft: LayoutConfiguration) {
        guard display != nil, draft.isValid else { return }
        drafts[displayID] = draft == savedLayout ? nil : draft
        clampSelectedZone()
    }

    private func clampSelectedZone() {
        selectedZone = min(max(0, selectedZone), max(0, editingLayout.names.count - 1))
    }

    func saveLayout() {
        guard let draft = drafts[displayID] else { return }
        guard controller.screens.displays.contains(where: { $0.uuid == displayID }),
              prefs.save(draft, for: displayID) else {
            notice = "无法保存，请确认显示器仍已连接。"
            return
        }
        drafts[displayID] = nil
        changed()
        notice = "布局已保存。窗口保持原位。"
    }

    func discardLayout() {
        drafts[displayID] = nil
        clampSelectedZone()
        notice = "已放弃此屏幕的草稿。"
    }

    func place(_ index: Int? = nil) {
        guard !previewOnly else { return }
        guard !hasDraft else { notice = "先保存或放弃草稿，再移动窗口。"; return }
        refreshTarget()
        notice = controller.place(index: index ?? selectedZone, on: displayID)
        SplitHUD.show(notice, undoable: controller.lastMoveVersion == controller.operationVersion); objectWillChange.send()
    }

    func undoMove() {
        guard !previewOnly, controller.driver.trusted() else { return }
        if !batchUndo.isEmpty {
            refreshDisplays()
            let current = windows.liveWindows()
            let eligible = batchUndo.compactMap { item in
                item.destination(identity: undoIdentity[item.id], current: current, displays: displays, primaryHeight: controller.screens.primaryHeight)
            }
            let unavailable = batchUndo.filter { item in !eligible.contains { $0.id == item.id } }
            let result = WorkApply.undo(eligible, mover: windows)
            notice = WorkApply.undoSummary(restored: result.restored, skipped: result.skipped, en: false)
            if !unavailable.isEmpty { notice += "\(unavailable.count) 个原窗口或屏幕暂不可用，恢复后可重试。" }
            if batchIsMode {
                modeResultLines = result.restored.map { "\($0) · 已撤销恢复" }
                    + result.skipped.map { $0.text(en: false) }
                    + unavailable.map { "\(windowName($0.app, $0.title)) · 原窗口或屏幕不再可用" }
            }
            batchUndo.removeAll { result.completed.contains($0.id) }
            if batchUndo.isEmpty { undoIdentity = [:] }
        } else { notice = controller.undoLast() }
        onStackChange?()
        SplitHUD.show(notice); objectWillChange.send()
    }

    func recheckPermission() {
        refreshTarget(capture: true)
        notice = trusted ? "已获得辅助功能权限。" : "仍未授权。请在系统设置中移除旧的分寸，再添加当前应用。"
    }

    func requestPermission() {
        guard !previewOnly else { return }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refreshTarget()
        SplitController.openAXSettings()
    }

    func setStackRail(_ enabled: Bool) {
        guard !previewOnly else { return }
        stackRailEnabled = enabled
        defaults.set(enabled, forKey: "split.stackRail")
        onStackChange?()
    }

    func setDrag(_ enabled: Bool) {
        guard !previewOnly else { return }
        dragStatus = ""
        dragEnabled = enabled; defaults.set(enabled, forKey: DragZones.prefKey); onDragChange?(enabled)
    }

    func refreshWindows() {
        guard !previewOnly else { return }
        refreshTarget()
        guard trusted else { live = []; notice = "开启辅助功能后，可以选择具体窗口。"; return }
        live = windows.liveWindows()
        selectedWindows.formIntersection(Set(live.map(\.id)))
    }

    func saveMode() {
        guard !previewOnly else { return }
        refreshWindows(); guard trusted else { return }
        let captured = WorkPlanner.capture(name: modeName, selected: selectedWindows, live: live, displays: displays,
            primaryHeight: controller.screens.primaryHeight, now: Date(), existingNames: modes.map(\.name))
        switch captured {
        case .failure(let error): notice = error.text(en: false)
        case .success(let mode):
            editUndo = (modes, rules); modes.append(mode); WorkStore(defaults).write(modes)
            modeName = ""; notice = "已保存「\(mode.name)」，包含 \(mode.windows.count) 个窗口。"
        }
    }

    func deleteMode(_ mode: WorkLayout) {
        editUndo = (modes, rules); modes.removeAll { $0.id == mode.id }; WorkStore(defaults).write(modes)
        if modePreview?.layout.id == mode.id { modePreview = nil }
        notice = "已删除「\(mode.name)」，可以撤销编辑。"
    }

    func previewMode(_ mode: WorkLayout) {
        refreshWindows(); guard trusted else { return }
        refreshDisplays()
        rulePlan = nil
        let plan = WorkPlanner.plan(layout: mode, displays: displays, primaryHeight: controller.screens.primaryHeight, live: live)
        modePreview = WorkRestorePreview(layout: mode, plan: plan, excluded: modePreview?.layout == mode ? modePreview?.excluded ?? [] : [])
        notice = "确认前，窗口保持原位。"
    }

    func cancelModePreview() {
        notice = modePreview == nil ? "" : "已取消恢复预览。"
        modePreview = nil
    }

    func confirmMode() {
        guard !previewOnly, var preview = modePreview, modes.contains(preview.layout), !preview.selected.isEmpty else { return }
        refreshWindows(); guard trusted else { return }
        refreshDisplays()
        let fresh = WorkPlanner.plan(layout: preview.layout, displays: displays, primaryHeight: controller.screens.primaryHeight, live: live)
        guard fresh == preview.plan else {
            preview.plan = fresh; modePreview = preview
            notice = "窗口或屏幕已有变化。已更新预览，请再确认一次。"
            return
        }
        let outcome = WorkApply.apply(plan: fresh, including: preview.selected, mover: windows)
        rememberBatch(outcome.undo, fromMode: true)
        modeResultLines = outcome.moved.map { "\(windowName($0.app, $0.title)) · \($0.limited ? "已移动，尺寸受限" : "已恢复")" }
            + outcome.skipped.map { $0.text(en: false) }
        notice = "已恢复 \(outcome.moved.filter { !$0.limited }.count) 个窗口，尺寸受限 \(outcome.moved.filter(\.limited).count) 个，跳过 \(outcome.skipped.count) 项。"
        if preview.uncheckedCount > 0 { notice += "\(preview.uncheckedCount) 项未选。" }
        modePreview = nil
    }

    private func windowName(_ app: String, _ title: String) -> String { title.isEmpty ? app : "\(app) · \(title)" }

    private func rememberBatch(_ items: [WorkUndoItem], fromMode: Bool = false) {
        guard !items.isEmpty else { return }
        controller.clearUndo(); batchIsMode = fromMode
        onStackChange?()
        undoIdentity = Dictionary(live.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        batchUndo = items.map { item in
            var entry = item
            if let screen = displays.first(where: { $0.uuid == undoIdentity[item.id]?.displayUUID }) {
                entry.displayOrigin = WorkPlanner.axVisible(screen, primaryHeight: controller.screens.primaryHeight).origin
            }
            return entry
        }
    }

    func assign(_ window: LiveWindow, zone: Int, stacking: Bool) {
        guard let d = display, let address = AppZonePlanner.address(index: zone, columns: columns.count, rows: rows) else { return }
        let same = live.filter { $0.appKey == window.appKey }
        let ordinal = same.firstIndex(where: { $0.id == window.id }) ?? 0
        let uniqueTitle = !window.title.isEmpty && same.filter { $0.title == window.title }.count == 1
        let role: WindowRole = uniqueTitle ? .title(window.title) : .ordinal(ordinal)
        let rule = AppZone(appKey: window.appKey, appName: window.appName, displayUUID: d.uuid, displayName: d.name,
            column: address.column, half: address.half, role: role, joinsStack: stacking)
        editUndo = (modes, rules)
        ruleSelections[rule.id] = window
        rules.removeAll { $0.id == rule.id }; rules.append(rule); AppZoneStore(defaults).write(rules)
        rulePlan = nil; notice = "已指定 \(window.appName) → \(names[zone])。预览后应用。"
    }

    func selectWindow(_ window: LiveWindow, for rule: AppZone) {
        ruleSelections[rule.id] = window
        rulePlan = nil; rulePreviewSource = nil
        notice = "窗口已选定，请重新预览。"
    }

    func removeRule(_ rule: AppZone) { ruleSelections[rule.id] = nil; editUndo = (modes, rules); rules.removeAll { $0.id == rule.id }; AppZoneStore(defaults).write(rules); rulePlan = nil }

    func previewRules() {
        refreshWindows(); guard trusted else { return }
        rulePreviewSource = rules
        rulePlan = AppZonePlanner.planAll(assignments: rules, displays: displays, prefs: prefs,
            primaryHeight: controller.screens.primaryHeight, live: live, selections: ruleSelections)
        notice = "请核对应用分区预览。"
    }

    func confirmRules() {
        guard let plan = rulePlan, rulePreviewSource == rules, trusted else { return }
        refreshWindows(); guard trusted else { return }
        let fresh = AppZonePlanner.planAll(assignments: rules, displays: controller.screens.displays, prefs: prefs,
            primaryHeight: controller.screens.primaryHeight, live: live, selections: ruleSelections)
        guard fresh == plan else { rulePlan = fresh; notice = "窗口或布局发生变化，已更新预览，请再次核对。"; return }
        let outcome = AppZoneApply.apply(steps: fresh, mover: windows, raise: windows.raise)
        rememberBatch(outcome.undo); resultLines = outcome.lines
        notice = "已移动 \(outcome.moved.filter { !$0.limited }.count) 个窗口，尺寸受限 \(outcome.moved.filter(\.limited).count) 个，跳过 \(outcome.skipped.count) 项。"; rulePlan = nil
    }

    func bringForward(_ window: LiveWindow) {
        guard trusted else { return }
        // Refresh and verify identity before acting on a previously listed window.
        let current = windows.liveWindows()
        guard let found = current.first(where: { $0.id == window.id && $0.pid == window.pid && $0.appKey == window.appKey }) else {
            notice = "这扇窗口已关闭，请刷新列表。"; return
        }
        _ = ZoneFrontSequence.bring(id: found.id, pid: found.pid, raise: windows.raise, activate: windows.activate)
    }

    func undoEdit() {
        guard let previous = editUndo else { return }
        ruleSelections.removeAll()
        modes = previous.modes; rules = previous.rules
        WorkStore(defaults).write(modes); AppZoneStore(defaults).write(rules); editUndo = nil
        modePreview = nil; rulePlan = nil; notice = "已撤销最近一次编辑。"
    }

    func importOptimizer() {
        let count = PanePreferences.importOptimizer(into: defaults)
        if count > 0 {
            ruleSelections.removeAll()
            drafts.removeAll()
            modePreview = nil; rulePlan = nil; rulePreviewSource = nil
        }
        modes = WorkStore(defaults).layouts(); rules = AppZoneStore(defaults).all()
        refreshDisplays(); onStackChange?(); notice = count == 0 ? "没有找到可导入的分屏设置。" : "已导入布局、工作模式和应用分区（\(count) 类设置）。"
    }
}
