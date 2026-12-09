import SwiftUI
import AppKit

struct ModesView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("找回工作的样子。").font(.system(size: 23, weight: .semibold))
                        Text("保存选中窗口的位置与大小，下次先预览，再恢复。").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { model.refreshWindows() } label: { Label("刷新窗口", systemImage: "arrow.clockwise") }
                }
                HStack(alignment: .top, spacing: 28) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("已保存的工作模式").font(.system(size: 13, weight: .semibold))
                        if model.modes.isEmpty {
                            EmptyState(symbol: "rectangle.3.group", title: "保存你的第一个工作模式", detail: "从右侧选几个窗口，给它们起个名字。")
                        }
                        ForEach(model.modes) { mode in
                            HStack(spacing: 12) {
                                Image(systemName: "rectangle.3.group").foregroundStyle(Palette.accent)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(mode.name).font(.system(size: 14, weight: .medium))
                                    Text("\(mode.windows.count) 个窗口 · \(mode.savedAt.formatted(date: .abbreviated, time: .omitted))")
                                        .font(.system(size: 12)).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("预览恢复") { model.previewMode(mode) }.disabled(!model.trusted)
                                Menu { Button("删除工作模式") { model.deleteMode(mode) } } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).frame(width: 20)
                            }.padding(14).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("保存当前窗口").font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Text("已选 \(model.selectedWindows.count)").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        if model.live.isEmpty { EmptyState(symbol: "macwindow", title: "还没有可选窗口", detail: model.trusted ? "打开需要保存的应用，然后刷新窗口。" : "开启辅助功能后，再刷新窗口。") }
                        ForEach(model.live) { window in
                            Toggle(isOn: Binding(get: { model.selectedWindows.contains(window.id) }, set: {
                                if $0 { model.selectedWindows.insert(window.id) } else { model.selectedWindows.remove(window.id) }
                            })) {
                                WindowLabel(window: window)
                            }.toggleStyle(.checkbox).padding(.vertical, 4)
                        }
                        HStack {
                            TextField("例如：写作、开发、查资料", text: $model.modeName).textFieldStyle(.roundedBorder).onSubmit { model.saveMode() }
                            Button("保存") { model.saveMode() }.disabled(model.selectedWindows.isEmpty || !model.trusted)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.fixedSize(horizontal: false, vertical: true)
                if model.modePlan != nil { PlanPreview(model: model, isMode: true) }
                OperationResults(model: model)
                if model.canUndoEdit { Button("撤销最近的编辑") { model.undoEdit() }.font(.system(size: 12)) }
            }.padding(30)
        }
    }
}

struct RulesView: View {
    @ObservedObject var model: AppModel
    @State private var selected: UInt32 = 0
    @State private var zone = 0
    @State private var stacking = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("熟悉的应用，熟悉的位置。").font(.system(size: 23, weight: .semibold))
                        Text("给具体窗口分配区域。同一区可以叠放多个窗口，在下方切换。").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("刷新窗口") { model.refreshWindows() }
                }
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        Picker("窗口", selection: $selected) {
                            Text("选择已打开的窗口").tag(UInt32(0))
                            ForEach(model.live) { w in Text(w.appName + (w.title.isEmpty ? " · 未命名窗口" : " · " + w.title)).tag(w.id) }
                        }.labelsHidden().frame(maxWidth: .infinity)
                        Picker("屏幕", selection: Binding(get: { model.displayID }, set: { model.selectDisplay($0) })) {
                            ForEach(model.displays, id: \.uuid) { Text($0.name).tag($0.uuid) }
                        }.labelsHidden().frame(width: 180)
                        Picker("分区", selection: $zone) {
                            ForEach(model.names.indices, id: \.self) { Text(model.names[$0]).tag($0) }
                        }.labelsHidden().frame(width: 170)
                    }
                    HStack {
                        Toggle("允许同区叠放", isOn: $stacking).font(.system(size: 12))
                        Text("未打开的应用会跳过。").font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer()
                        Button("添加指定") {
                            if let w = model.live.first(where: { $0.id == selected }) { model.assign(w, zone: zone, stacking: stacking) }
                        }.disabled(selected == 0 || !model.trusted)
                    }
                }.padding(18).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
                if model.rules.isEmpty { EmptyState(symbol: "square.stack.3d.up", title: "让窗口记住位置", detail: "选择一个已打开的窗口，再指定它应该去的区域。") }
                ForEach(model.rules) { rule in
                    HStack(spacing: 12) {
                        Image(systemName: rule.joinsStack ? "square.stack" : "macwindow").foregroundStyle(Palette.accent).frame(width: 22)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(rule.appName + " · " + rule.role.text(en: false)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text(ruleDescription(rule)).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let live = WindowRoleMatch.pick(rule.role, appKey: rule.appKey, live: model.live, used: []) {
                            Button("切到前面") { model.bringForward(live) }
                        } else { Text("窗口未取得").font(.system(size: 12)).foregroundStyle(.secondary) }
                        Button { model.removeRule(rule) } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).help("移除指定")
                    }.padding(.vertical, 10)
                    Divider()
                }
                HStack {
                    if model.canUndoEdit { Button("撤销最近的编辑") { model.undoEdit() }.font(.system(size: 12)) }
                    Spacer()
                    Button("预览窗口归位") { model.previewRules() }.disabled(model.rules.isEmpty || !model.trusted)
                }
                if model.rulePlan != nil { PlanPreview(model: model, isMode: false) }
                OperationResults(model: model)
            }.padding(30)
        }.onChange(of: model.names.count) { count in zone = min(zone, max(0, count - 1)) }
    }

    private func ruleDescription(_ rule: AppZone) -> String {
        guard let d = model.displays.first(where: { $0.uuid == rule.displayUUID }) else { return rule.displayName + " · 屏幕未连接" }
        switch AppZonePlanner.resolve(column: rule.column, half: rule.half, prefs: model.prefs, display: d, primaryHeight: model.controller.screens.primaryHeight) {
        case .ok(let target): return d.name + " · " + target.name + (rule.joinsStack ? " · 叠放" : "")
        default: return d.name + " · 布局已改变，请重新指定"
        }
    }
}

struct WindowLabel: View {
    let window: LiveWindow
    var body: some View {
        HStack(spacing: 9) {
            if let app = NSRunningApplication(processIdentifier: window.pid), let image = app.icon {
                Image(nsImage: image).resizable().frame(width: 24, height: 24)
            } else { Image(systemName: "macwindow").frame(width: 24, height: 24).foregroundStyle(.secondary) }
            VStack(alignment: .leading, spacing: 4) {
                Text(window.appName).font(.system(size: 13, weight: .medium))
                Text(window.title.isEmpty ? "未命名窗口" : window.title).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

struct PlanPreview: View {
    @ObservedObject var model: AppModel
    let isMode: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("确认前，看一眼", systemImage: "rectangle.and.text.magnifyingglass").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("取消") { model.modePlan = nil; model.rulePlan = nil }
                Button(isMode ? "恢复这些窗口" : "应用这些分区") { if isMode { model.confirmMode() } else { model.confirmRules() } }
                    .buttonStyle(.borderedProminent).tint(Palette.button).foregroundStyle(.white)
                    .disabled((isMode ? model.modePlan?.movable ?? 0 : model.rulePlan?.filter(\.isMove).count ?? 0) == 0)
            }
            Text(isMode ? model.modePlan?.summary(en: false) ?? "" : AppZonePlanner.summary(model.rulePlan ?? [], en: false)).font(.system(size: 12)).foregroundStyle(.secondary)
            ForEach(Array(model.previewLines.enumerated()), id: \.offset) { _, line in Text(line).font(.system(size: 12)).textSelection(.enabled) }
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct OperationResults: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if !model.resultLines.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("最近的结果").font(.system(size: 13, weight: .semibold))
                ForEach(Array(model.resultLines.enumerated()), id: \.offset) { _, line in Text(line).font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled) }
            }
        }
    }
}
