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
        .init(id: "halves", title: "并排", detail: "两个窗口，各占一半", columns: [50, 50], rows: [[], []]),
        .init(id: "focus", title: "主次", detail: "留出更宽的专注区域", columns: [67, 33], rows: [[], []]),
        .init(id: "wide", title: "宽屏", detail: "中间工作，两侧参考", columns: [25, 50, 25], rows: [[], [], []]),
        .init(id: "reference", title: "参考", detail: "左侧主窗口，右侧上下排", columns: [67, 33], rows: [[], [50, 50]]),
        .init(id: "quarters", title: "四格", detail: "四个窗口，一览全局", columns: [50, 50], rows: [[50, 50], [50, 50]])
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
    @Published var notice = ""
    @Published var dragEnabled = false
    @Published var live: [LiveWindow] = []
    @Published var selectedWindows = Set<UInt32>()
    @Published var modes: [WorkLayout] = []
    @Published var rules: [AppZone] = []
    @Published var modeName = ""
    @Published var modePlan: WorkPlan?
    @Published var rulePlan: [AppZonePlanner.Step]?
    @Published var resultLines: [String] = []
    @Published var batchUndo: [WorkUndoItem] = []
    @Published var hotkeyNotice = ""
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
        refreshDisplays()
        trusted = !previewOnly && controller.driver.trusted()
        controller.didMove = { [weak self] in self?.batchUndo = []; self?.undoIdentity = [:]; self?.objectWillChange.send() }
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
    var columns: [Int] { prefs.weights(displayID).map(SplitCustom.percents) ?? [50, 50] }
    var rows: [[Int]] {
        let values = prefs.rowPercents(displayID)
        return values.count == columns.count ? values : Array(repeating: [], count: columns.count)
    }
    var names: [String] { SplitNames.names(columns: columns, rows: rows) }
    var canUndo: Bool { controller.canUndo || !batchUndo.isEmpty }
    var canUndoEdit: Bool { editUndo != nil }
    var target: SplitTarget? { controller.captured ?? controller.tracker.lastExternal }
    var shownNotice: String { notice.isEmpty ? controller.last : notice }
    var previewLines: [String] {
        if let plan = modePlan {
            return plan.steps.map { step in
                switch step {
                case .move(_, let app, let title, let display, _): return "\(app)\(title.isEmpty ? "" : " · " + title) → \(display) · 保存的位置"
                case .skip(let reason): return reason.text(en: false)
                }
            }
        }
        return rulePlan?.map { AppZonePlanner.stepLine($0, en: false) } ?? []
    }

    func refreshDisplays() {
        displays = controller.screens.displays
        for d in displays where prefs.weights(d.uuid) == nil {
            prefs.set(d.visible.width / max(1, d.visible.height) > 2.2 ? .threeCol : .halves, for: d.uuid)
        }
        if !displays.contains(where: { $0.uuid == displayID }) { displayID = displays.first?.uuid ?? "" }
        changed()
    }

    func refreshTarget(capture: Bool = false) {
        if previewOnly { return }
        trusted = controller.driver.trusted()
        if capture { controller.capture() }
        targetName = target?.name ?? "尚未选中窗口"
    }

    func selectDisplay(_ id: String) { displayID = id; selectedZone = 0; changed() }

    func changed() {
        revision += 1
        selectedZone = min(max(0, selectedZone), max(0, names.count - 1))
        // A stale preview must never become an executable plan after an edit.
        modePlan = nil; rulePlan = nil; rulePreviewSource = nil
    }

    func preset(_ preset: LayoutPreset) {
        guard display != nil else { return }
        prefs.setCustom(preset.columns, for: displayID)
        for (i, row) in preset.rows.enumerated() { prefs.setRowPercents(row.isEmpty ? nil : row, column: i, for: displayID) }
        changed(); notice = "已使用「\(preset.title)」布局。选择分区后再移动窗口。"
    }

    func updateColumns(_ values: [Int]) { prefs.setCustom(values, for: displayID); changed() }
    func updateRows(_ values: [Int]?, column: Int) {
        // Presets become custom without losing their current proportions.
        if prefs.custom(displayID) == nil { prefs.setCustom(columns, for: displayID) }
        prefs.setRowPercents(values, column: column, for: displayID); changed()
    }
    func updateGap(_ value: Int) { prefs.setGap(value); changed() }

    func place(_ index: Int? = nil) {
        guard !previewOnly else { return }
        refreshTarget()
        notice = controller.place(index: index ?? selectedZone, on: displayID)
        SplitHUD.show(notice); objectWillChange.send()
    }

    func undoMove() {
        guard !previewOnly, controller.driver.trusted() else { return }
        if !batchUndo.isEmpty {
            let current = windows.liveWindows()
            let eligible = batchUndo.filter { item in
                guard let before = undoIdentity[item.id], let now = current.first(where: { $0.id == item.id }) else { return false }
                return before.pid == now.pid && before.appKey == now.appKey && displays.contains { $0.uuid == before.displayUUID }
            }
            let missing = batchUndo.count - eligible.count
            let result = WorkApply.undo(eligible, mover: windows)
            notice = WorkApply.undoSummary(restored: result.restored, skipped: result.skipped, en: false)
            if missing > 0 { notice += "\(missing) 个原窗口或屏幕不再可用，已跳过。" }
            batchUndo = eligible.filter { item in
                guard let current = windows.currentFrame(id: item.id) else { return false }
                return SplitLayout.classify(target: item.frame, actual: current) != .ok
            }
            if batchUndo.isEmpty { undoIdentity = [:] }
        } else { notice = controller.undoLast() }
        SplitHUD.show(notice); objectWillChange.send()
    }

    func requestPermission() {
        guard !previewOnly else { return }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        trusted = AXIsProcessTrustedWithOptions(options)
        SplitController.openAXSettings()
    }

    func setDrag(_ enabled: Bool) {
        guard !previewOnly else { return }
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
        refreshWindows()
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
        modePlan = nil; notice = "已删除「\(mode.name)」，可以撤销编辑。"
    }

    func previewMode(_ mode: WorkLayout) {
        refreshWindows(); guard trusted else { return }
        rulePlan = nil
        modePlan = WorkPlanner.plan(layout: mode, displays: displays, primaryHeight: controller.screens.primaryHeight, live: live)
        notice = "请核对恢复预览。确认前不会移动窗口。"
    }

    func confirmMode() {
        guard let plan = modePlan, let mode = modes.first(where: { $0.id == plan.layoutID }), trusted else { return }
        refreshWindows()
        let fresh = WorkPlanner.plan(layout: mode, displays: controller.screens.displays, primaryHeight: controller.screens.primaryHeight, live: live)
        guard fresh == plan else { modePlan = fresh; notice = "窗口或屏幕发生变化，已更新预览，请再次核对。"; return }
        let outcome = WorkApply.apply(plan: fresh, mover: windows)
        rememberBatch(outcome.undo)
        resultLines = outcome.moved.map { "\($0.app)：\($0.limited ? "尺寸受限制" : "已恢复")" } + outcome.skipped.map { $0.text(en: false) }
        notice = "已恢复 \(outcome.moved.count) 个窗口，跳过 \(outcome.skipped.count) 项。"
        modePlan = nil
    }

    private func rememberBatch(_ items: [WorkUndoItem]) {
        guard !items.isEmpty else { return }
        controller.clearUndo(); batchUndo = items
        undoIdentity = Dictionary(live.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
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
        rules.removeAll { $0.id == rule.id }; rules.append(rule); AppZoneStore(defaults).write(rules)
        rulePlan = nil; notice = "已指定 \(window.appName) → \(names[zone])。预览后应用。"
    }

    func removeRule(_ rule: AppZone) { editUndo = (modes, rules); rules.removeAll { $0.id == rule.id }; AppZoneStore(defaults).write(rules); rulePlan = nil }

    func previewRules() {
        refreshWindows(); guard trusted else { return }
        modePlan = nil; rulePreviewSource = rules
        rulePlan = AppZonePlanner.planAll(assignments: rules, displays: displays, prefs: prefs,
            primaryHeight: controller.screens.primaryHeight, live: live)
        notice = "请核对应用分区预览。"
    }

    func confirmRules() {
        guard let plan = rulePlan, rulePreviewSource == rules, trusted else { return }
        refreshWindows()
        let fresh = AppZonePlanner.planAll(assignments: rules, displays: controller.screens.displays, prefs: prefs,
            primaryHeight: controller.screens.primaryHeight, live: live)
        guard fresh == plan else { rulePlan = fresh; notice = "窗口或布局发生变化，已更新预览，请再次核对。"; return }
        let outcome = AppZoneApply.apply(steps: fresh, mover: windows, raise: windows.raise)
        rememberBatch(outcome.undo); resultLines = outcome.lines
        notice = "已移动 \(outcome.moved.count) 个窗口，跳过 \(outcome.skipped.count) 项。"; rulePlan = nil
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
        modes = previous.modes; rules = previous.rules
        WorkStore(defaults).write(modes); AppZoneStore(defaults).write(rules); editUndo = nil
        modePlan = nil; rulePlan = nil; notice = "已撤销最近一次编辑。"
    }

    func importOptimizer() {
        let count = PanePreferences.importOptimizer(into: defaults)
        modes = WorkStore(defaults).layouts(); rules = AppZoneStore(defaults).all()
        refreshDisplays(); notice = count == 0 ? "没有找到可导入的分屏设置。" : "已导入布局、工作模式和应用分区（\(count) 类设置）。"
    }
}
