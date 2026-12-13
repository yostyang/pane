import SwiftUI
import AppKit

struct ModesView: View {
    @ObservedObject var model: AppModel
    @State private var saving = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                Text("工作模式").font(.system(size: 19, weight: .semibold))
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if model.modes.isEmpty {
                            Text("还没有保存的模式").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        ForEach(model.modes) { mode in
                            modeRow(mode)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if model.canUndoEdit {
                    Button("撤销最近的编辑", action: model.undoEdit).font(.system(size: 12))
                }
                Button {
                    model.cancelModePreview(); model.refreshWindows(); saving = true
                } label: {
                    Label("保存当前窗口", systemImage: "plus").frame(maxWidth: .infinity)
                }.accessibilityIdentifier("mode.capture")
            }.padding(20).frame(width: 248).background(Palette.canvas.opacity(0.45))
            Divider()
            if let preview = model.modePreview {
                WorkRestoreView(model: model, preview: preview)
            } else if !saving && !model.modeResultLines.isEmpty {
                result
            } else {
                capture
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func modeRow(_ mode: WorkLayout) -> some View {
        let selected = model.modePreview?.layout.id == mode.id
        return HStack(spacing: 6) {
            Button {
                saving = false; model.previewMode(mode)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(mode.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text("\(mode.windows.count) 个窗口").font(.system(size: 12)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!model.trusted).help(mode.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("mode.preview.\(mode.id.uuidString)")
            Menu {
                Button("删除工作模式", role: .destructive) { model.deleteMode(mode) }
            } label: { Image(systemName: "ellipsis").accessibilityLabel("管理\(mode.name)") }
                .menuStyle(.borderlessButton).frame(width: 20)
        }.padding(10).background(selected ? Palette.accent.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
    }

    private var capture: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("保存当前窗口").font(.system(size: 23, weight: .semibold))
                    Text("选择要记住位置和大小的窗口。").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Button { model.refreshWindows() } label: { Label("刷新窗口", systemImage: "arrow.clockwise") }
                    .disabled(!model.trusted)
            }
            if model.live.isEmpty {
                EmptyState(symbol: "macwindow", title: "还没有可选窗口",
                           detail: model.trusted ? "打开需要保存的应用，然后刷新窗口。" : "开启辅助功能后，再刷新窗口。")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(model.live) { window in
                        Toggle(isOn: Binding(get: { model.selectedWindows.contains(window.id) }, set: {
                            if $0 { model.selectedWindows.insert(window.id) } else { model.selectedWindows.remove(window.id) }
                        })) {
                            WindowLabel(window: window)
                        }.toggleStyle(.checkbox).padding(.vertical, 4)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack(spacing: 12) {
                Text("已选 \(model.selectedWindows.count) 项").font(.system(size: 12)).foregroundStyle(.secondary)
                TextField("工作模式名称", text: $model.modeName).textFieldStyle(.roundedBorder).onSubmit { model.saveMode() }
                Button("保存模式", action: model.saveMode).disabled(model.selectedWindows.isEmpty || !model.trusted)
            }
        }.padding(24)
    }

    private var result: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("恢复结果").font(.system(size: 23, weight: .semibold))
            ScrollView {
                OperationResults(lines: model.modeResultLines)
            }
        }.padding(24)
    }
}

private struct WorkRestoreView: View {
    @ObservedObject var model: AppModel
    let preview: WorkRestorePreview

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(preview.layout.name).font(.system(size: 23, weight: .semibold)).lineLimit(1)
                    Text("恢复预览").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Button { model.previewMode(preview.layout) } label: { Label("更新预览", systemImage: "arrow.clockwise") }
                    .disabled(!model.trusted)
            }
            HStack(spacing: 16) {
                Label("将恢复 \(preview.selected.count) 项", systemImage: "checkmark.circle")
                    .foregroundStyle(Palette.accent)
                Text("跳过 \(preview.skipCount) 项")
                if preview.uncheckedCount > 0 { Text("未选 \(preview.uncheckedCount) 项") }
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                .background(Palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                .accessibilityIdentifier("mode.summary")
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(preview.plan.steps.indices, id: \.self) { index in
                        let slot = preview.layout.windows[index]
                        HStack(spacing: 12) {
                            switch preview.plan.steps[index] {
                            case .move(_, _, let title, let display, let rect):
                                Toggle(isOn: Binding(get: { model.modePreview?.selected.contains(index) ?? false }, set: {
                                    model.modePreview?.setSelected(index, $0)
                                })) {
                                    windowDetail(slot, title: title, detail: "\(display) · \(Int(rect.width.rounded())) × \(Int(rect.height.rounded())) pt")
                                }.toggleStyle(.checkbox).accessibilityIdentifier("mode.window.\(index)")
                                Spacer(minLength: 4)
                                if let area = preview.plan.targetAreas[slot.displayUUID] {
                                    ModePlacementThumbnail(area: area, target: rect)
                                        .opacity(preview.selected.contains(index) ? 1 : 0.45)
                                }
                            case .skip(let reason):
                                Image(systemName: "minus.circle").foregroundStyle(.secondary).accessibilityHidden(true)
                                windowDetail(slot, title: slot.title, detail: skipDetail(reason, display: slot.displayName))
                                Spacer(minLength: 4)
                            }
                        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func windowDetail(_ slot: WorkSlot, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.isEmpty ? slot.appName : "\(slot.appName) · \(title)")
                .font(.system(size: 13, weight: .semibold)).lineLimit(1).help(title)
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func skipDetail(_ reason: WorkSkip, display: String) -> String {
        switch reason {
        case .displayMissing: return "\(display) · 屏幕未连接"
        case .noAvailableWindow: return "\(display) · 当前无可用窗口"
        case .alreadyPlaced: return "\(display) · 位置和尺寸已一致"
        default: return reason.text(en: false)
        }
    }
}

private struct ModePlacementThumbnail: View {
    let area: CGRect
    let target: CGRect

    var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / max(area.width, 1), geometry.size.height / max(area.height, 1))
            let width = area.width * scale, height = area.height * scale
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3).fill(Palette.canvas).overlay {
                    RoundedRectangle(cornerRadius: 3).strokeBorder(Palette.border)
                }
                RoundedRectangle(cornerRadius: 2).fill(Palette.accent.opacity(0.5))
                    .frame(width: target.width * scale, height: target.height * scale)
                    .offset(x: (target.minX - area.minX) * scale, y: (target.minY - area.minY) * scale)
            }.frame(width: width, height: height).clipped()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(width: 68, height: 36).accessibilityHidden(true)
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
                        Text("指定到同一区时，勾选「允许同区叠放」。也可直接把多个窗口拖进同一区。").font(.system(size: 12)).foregroundStyle(.secondary)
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
                HStack {
                    Toggle("叠放切换条", isOn: Binding(get: { model.stackRailEnabled }, set: model.setStackRail))
                        .toggleStyle(.switch).controlSize(.small)
                    Text(model.stackHint).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                ForEach(model.stacks) { stack in
                    HStack(spacing: 10) {
                        Image(systemName: "square.stack.3d.up").foregroundStyle(Palette.accent)
                        Text(model.displays.first { $0.uuid == stack.displayUUID }?.name ?? "显示器")
                        Text(stack.zoneName + " · \(stack.tabs.count) 个窗口").foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 4) {
                                ForEach(stack.tabs) { tab in
                                    StackIconButton(tab: tab, stack: stack) { model.selectStackWindow?($0, stack) }
                                }
                            }
                        }
                        Button("显示切换条") { model.showStack?(stack) }.accessibilityIdentifier("stack.show.\(stack.id)")
                    }
                }
                if model.rules.isEmpty && model.stacks.isEmpty { EmptyState(symbol: "square.stack.3d.up", title: "让窗口记住位置", detail: "选择一个已打开的窗口，再指定它应该去的区域。") }
                ForEach(model.rules) { rule in
                    HStack(spacing: 12) {
                        Image(systemName: rule.joinsStack ? "square.stack" : "macwindow").foregroundStyle(Palette.accent).frame(width: 22)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(rule.appName + " · " + rule.role.text(en: false)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text(ruleDescription(rule)).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        let candidates = WindowRoleMatch.candidates(rule.role, appKey: rule.appKey, live: model.live)
                        let match = WindowRoleMatch.pick(rule.role, appKey: rule.appKey, live: model.live, used: [], selection: model.ruleSelections[rule.id])
                        if !candidates.isEmpty && (candidates.count > 1 || match == nil) {
                            Menu(match == nil ? "选择窗口" : "重新选择") {
                                ForEach(candidates) { item in
                                    let screen = model.displays.first { $0.uuid == item.displayUUID }?.name ?? "屏幕"
                                    Button("\(item.title.isEmpty ? item.appName : item.title) · \(screen) · \(Int(item.frame.minX)), \(Int(item.frame.minY)) · #\(item.id)") {
                                        model.selectWindow(item, for: rule)
                                    }
                                }
                            }.fixedSize()
                        }
                        if let live = match {
                            Button("切到前面") { model.bringForward(live) }
                        } else if candidates.isEmpty { Text("窗口未取得").font(.system(size: 12)).foregroundStyle(.secondary) }
                        Button { model.removeRule(rule) } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).help("移除指定")
                    }.padding(.vertical, 10)
                    Divider()
                }
                HStack {
                    if model.canUndoEdit { Button("撤销最近的编辑") { model.undoEdit() }.font(.system(size: 12)) }
                    Spacer()
                    Button("预览窗口归位") { model.previewRules() }.disabled(model.rules.isEmpty || !model.trusted)
                }
                if model.rulePlan != nil { RulePlanPreview(model: model) }
                OperationResults(lines: model.resultLines)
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

private struct RulePlanPreview: View {
    @ObservedObject var model: AppModel
    var body: some View {
        let steps = model.rulePlan ?? []
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("确认前，看一眼", systemImage: "rectangle.and.text.magnifyingglass").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("取消") { model.rulePlan = nil }
                Button("应用这些分区", action: model.confirmRules)
                    .buttonStyle(.borderedProminent).tint(Palette.button).foregroundStyle(.white)
                    .disabled(!steps.contains(where: \.isMove))
            }
            Text(AppZonePlanner.summary(steps, en: false)).font(.system(size: 12)).foregroundStyle(.secondary)
            ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                Text(AppZonePlanner.stepLine(step, en: false)).font(.system(size: 12)).textSelection(.enabled)
            }
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct OperationResults: View {
    let lines: [String]
    var body: some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
