import SwiftUI
import AppKit

enum Palette {
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.51, green: 0.78, blue: 0.69, alpha: 1)
            : NSColor(srgbRed: 0.12, green: 0.43, blue: 0.37, alpha: 1)
    })
    static let button = Color(red: 0.12, green: 0.43, blue: 0.37)
    static let secondary = Color(nsColor: .secondaryLabelColor)
    static let border = Color.primary.opacity(0.10)
    static let canvas = Color(nsColor: .controlBackgroundColor)
}

struct AppMark: View {
    var size: CGFloat = 28
    var body: some View {
        HStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 3).fill(Palette.accent.opacity(0.35)).frame(width: size * 0.28)
            VStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 3).fill(Palette.accent)
                RoundedRectangle(cornerRadius: 3).fill(Palette.accent.opacity(0.6))
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct WorkspaceView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var controller: SplitController
    @State private var importAlert = false
    @State private var detailsExpanded = false

    init(model: AppModel) { self.model = model; self.controller = model.controller }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                AppMark(size: 24)
                Text("分寸").font(.system(size: 15, weight: .semibold))
                Text("PANE").font(.system(size: 10, weight: .medium, design: .monospaced)).tracking(2).foregroundStyle(.secondary)
                Spacer()
                ForEach(WorkspaceTab.allCases, id: \.self) { tab in
                    Button { model.tab = tab; if tab == .modes || tab == .rules { model.refreshWindows() } } label: {
                        Text(tab.rawValue).font(.system(size: 13, weight: model.tab == tab ? .semibold : .regular))
                            .padding(.horizontal, 15).padding(.vertical, 8)
                            .background(model.tab == tab ? Palette.accent.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(model.tab == tab ? Palette.accent : .primary)
                    }.buttonStyle(.plain).accessibilityIdentifier("tab.\(tab)")
                }
            }.padding(.horizontal, 24).padding(.vertical, 14).fixedSize(horizontal: false, vertical: true)
            Divider()
            if !model.trusted { permissionBanner }
            switch model.tab {
            case .layout: layout
            case .modes: ModesView(model: model)
            case .rules: RulesView(model: model)
            case .settings: settings
            }
            Divider()
            if model.tab == .modes { modeFooter } else { footer }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(Palette.accent)
        .frame(minWidth: 920, minHeight: 660)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refreshTarget(capture: true) }
        .alert("导入 Mac一键优化的分屏设置？", isPresented: $importAlert) {
            Button("取消", role: .cancel) {}
            Button("导入设置") { model.importOptimizer() }
        } message: { Text("将覆盖分寸中已有的屏幕布局、工作模式和应用分区。Mac一键优化中的原设置保持不变。") }
    }

    private var permissionBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.raised").foregroundStyle(Palette.accent)
            Text("辅助功能未授权").font(.system(size: 12, weight: .semibold))
            Text("若开关已打开，请移除旧条目，重新添加当前「分寸.app」。").font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer()
            Button("开启辅助功能") { model.requestPermission() }.accessibilityIdentifier("permission.open")
            Button("重新检查") { model.recheckPermission() }.buttonStyle(.plain).font(.system(size: 12))
        }.padding(.horizontal, 24).padding(.vertical, 11).background(Palette.accent.opacity(0.06)).fixedSize(horizontal: false, vertical: true)
    }

    private var layout: some View {
        HStack(spacing: 0) {
            ScrollView {
              VStack(alignment: .leading, spacing: 0) {
                sectionLabel("显示器").padding(.bottom, 10)
                ForEach(model.displays, id: \.uuid) { display in
                    Button { model.selectDisplay(display.uuid) } label: {
                        HStack(spacing: 9) {
                            Image(systemName: "display").font(.system(size: 15))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(display.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Text(verbatim: "\(Int(display.visible.width)) × \(Int(display.visible.height)) pt")
                                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                                    .lineLimit(1).minimumScaleFactor(0.9)
                            }
                            Spacer(minLength: 0)
                            if model.drafts[display.uuid] != nil {
                                Circle().fill(Palette.accent).frame(width: 5, height: 5)
                                    .accessibilityLabel("有未保存的草稿")
                            }
                            if model.displayID == display.uuid { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)) }
                        }.foregroundStyle(model.displayID == display.uuid ? Palette.accent : .primary)
                            .padding(10).background(model.displayID == display.uuid ? Palette.accent.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain).help(display.name)
                }
                Divider().padding(.vertical, 15)
                sectionLabel("从一个布局开始").padding(.bottom, 9)
                ForEach(LayoutPreset.all) { preset in
                    Button { model.preset(preset) } label: {
                        let selected = model.editingLayout.columns == preset.columns && model.editingLayout.rows == preset.rows
                        HStack(spacing: 8) {
                            LayoutThumbnail(columns: preset.columns, rows: preset.rows).frame(width: 48, height: 31)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(preset.title).font(.system(size: 13, weight: .medium))
                                Text(preset.detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).help(preset.detail)
                            }
                            Spacer(minLength: 0)
                            if selected { Image(systemName: "checkmark").font(.system(size: 11)).foregroundStyle(Palette.accent) }
                        }.padding(8).background(selected ? Palette.accent.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain).accessibilityIdentifier("preset.\(preset.id)")
                }
                Text("只调整布局时，窗口保持原位。").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 24)
              }.padding(20)
            }.frame(width: 252).background(Color.primary.opacity(0.018))
            Divider()
            GeometryReader { space in
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        if let display = model.display {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 7) {
                                    Text(display.name).font(.system(size: 23, weight: .semibold))
                                    Text("\(Int(display.visible.width)) × \(Int(display.visible.height)) pt · \(model.editingLayout.names.count) 个分区")
                                        .font(.system(size: 12)).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(model.hasDraft ? "未保存" : "已保存").font(.system(size: 12, weight: .medium))
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(Palette.accent.opacity(model.hasDraft ? 0.16 : 0.06), in: Capsule())
                                    .accessibilityIdentifier("layout.saveStatus")
                            }
                            ScreenCanvas(model: model)
                                .id(display.uuid)
                                .frame(height: max(200, min(space.size.height - 274, (space.size.width - 48) * display.visible.height / max(display.visible.width, 1))))
                            HStack {
                                Label(model.editingLayout.names[safe: model.selectedZone] ?? "请选择分区", systemImage: "rectangle.inset.filled")
                                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.accent)
                                Spacer()
                                Text(model.hasDraft ? "保存后可双击放置" : "单击选区 · 双击放置").font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                            HStack(spacing: 12) {
                                Toggle("⇧ 拖动分屏", isOn: Binding(get: { model.dragEnabled }, set: model.setDrag))
                                    .toggleStyle(.switch).controlSize(.small).font(.system(size: 12)).accessibilityIdentifier("layout.drag")
                                Text(model.dragHint).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                            }
                            HStack(spacing: 12) {
                                Toggle("叠放切换条", isOn: Binding(get: { model.stackRailEnabled }, set: model.setStackRail))
                                    .toggleStyle(.switch).controlSize(.small).font(.system(size: 12)).accessibilityIdentifier("layout.stacks")
                                Text(model.stackHint).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                                if !model.hasDraft, let stack = model.stacks.first(where: { $0.displayUUID == display.uuid && $0.zoneIndex == model.selectedZone }) {
                                    Button("显示切换条") { model.showStack?(stack) }.controlSize(.small)
                                }
                            }
                            Divider()
                            DisclosureGroup(isExpanded: $detailsExpanded) {
                                ratioEditor.padding(.top, 12).id(display.uuid)
                            } label: {
                                Text("精确比例、栏数和间距").font(.system(size: 13, weight: .semibold))
                                Text("方向键调整 5% · ⇧ 精调 1%").font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                            .accessibilityIdentifier("layout.details")
                        } else {
                            EmptyState(symbol: "display", title: "没有检测到显示器", detail: "连接显示器后，布局会出现在这里。")
                        }
                    }.padding(24)
                }
            }
        }
    }

    private var ratioEditor: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("微调布局").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button { model.updateColumns(SplitCustom.removeColumn(model.editingLayout.columns)) } label: { Image(systemName: "minus") }
                    .disabled(model.editingLayout.columns.count <= 2).help("减少一栏")
                Text("\(model.editingLayout.columns.count) 栏").font(.system(size: 12)).monospacedDigit()
                Button { model.updateColumns(SplitCustom.addColumn(model.editingLayout.columns)) } label: { Image(systemName: "plus") }
                    .disabled(model.editingLayout.columns.count >= 4).help("增加一栏")
                Button("重置", action: model.resetLayout).padding(.leading, 12)
            }
            HStack(alignment: .top, spacing: 18) {
                ForEach(model.editingLayout.columns.indices, id: \.self) { i in
                    ColumnInspector(model: model, column: i, displayID: model.displayID)
                    if i < model.editingLayout.columns.count - 1 { Divider() }
                }
            }.fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Text("此屏窗口间距").font(.system(size: 12))
                Slider(value: Binding(get: { Double(model.editingLayout.gap) }, set: { model.updateGap(Int($0)) }), in: 0...24, step: 1).frame(maxWidth: 180)
                Text("\(model.editingLayout.gap) pt").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
                Spacer()
            }.padding(.top, 2)
        }
    }

    private var footer: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Circle().fill(model.trusted ? Palette.accent : Color.secondary).frame(width: 5, height: 5)
                    Text("当前窗口 · \(model.targetName)").font(.system(size: 12, weight: .medium))
                    if let title = model.targetTitle {
                        Text(title).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Text(model.tab == .layout && model.hasDraft ? "先保存布局，窗口位置不会改变。" : model.shownNotice)
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
            }
            Spacer(minLength: 12)
            Button { model.undoMove() } label: { Label("撤销移动", systemImage: "arrow.uturn.backward") }
                .disabled(!model.canUndo || !model.trusted).keyboardShortcut("z", modifiers: [.command, .option])
            if model.tab == .layout && model.hasDraft {
                Button("放弃草稿", action: model.discardLayout).accessibilityIdentifier("layout.discard")
                Button("保存布局", action: model.saveLayout)
                    .buttonStyle(.borderedProminent).tint(Palette.button).foregroundStyle(.white)
                    .accessibilityIdentifier("layout.save")
            } else {
                Button(action: primaryAction) { Text(primaryTitle).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 7).padding(.vertical, 3) }
                    .buttonStyle(.borderedProminent).tint(Palette.button).foregroundStyle(.white).disabled(primaryDisabled)
                    .accessibilityIdentifier("window.place")
            }
        }.padding(.horizontal, 24).padding(.vertical, 15).fixedSize(horizontal: false, vertical: true)
    }

    private var modeFooter: some View {
        HStack(spacing: 12) {
            Text(model.notice.isEmpty && model.modePreview != nil ? "确认前，窗口保持原位。" : model.notice)
                .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
            Spacer(minLength: 8)
            if model.canUndoMode {
                Button { model.undoMove() } label: { Label("撤销恢复", systemImage: "arrow.uturn.backward") }
                    .disabled(!model.trusted).keyboardShortcut("z", modifiers: [.command, .option])
                    .accessibilityIdentifier("mode.undo")
            }
            if let preview = model.modePreview {
                Button("取消预览", action: model.cancelModePreview)
                Button(preview.selected.isEmpty ? "确认恢复" : "恢复 \(preview.selected.count) 个窗口", action: model.confirmMode)
                    .buttonStyle(.borderedProminent).tint(Palette.button)
                    .foregroundStyle(model.trusted && !preview.selected.isEmpty ? Color.white : Color.secondary)
                    .disabled(!model.trusted || preview.selected.isEmpty).accessibilityIdentifier("mode.confirm")
            }
        }.padding(.horizontal, 24).padding(.vertical, 15).frame(minHeight: 54)
    }

    private var primaryTitle: String {
        switch model.tab {
        case .layout: return "放到选中分区"
        case .modes: return "刷新窗口"
        case .rules: return model.rulePlan == nil ? "预览窗口归位" : "应用这些分区"
        case .settings: return "回到分区"
        }
    }
    private var primaryDisabled: Bool {
        switch model.tab {
        case .layout: return !model.canPlace
        case .modes: return !model.trusted
        case .rules: return !model.trusted || model.rules.isEmpty || (model.rulePlan.map { !$0.contains(where: \.isMove) } ?? false)
        case .settings: return false
        }
    }
    private func primaryAction() {
        switch model.tab {
        case .layout: model.place()
        case .modes: model.refreshWindows()
        case .rules: if model.rulePlan == nil { model.previewRules() } else { model.confirmRules() }
        case .settings: model.tab = .layout
        }
    }

    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text("按你的习惯工作").font(.system(size: 23, weight: .semibold))
                settingsRow("键盘唤起", detail: "方向键预览，Return 放置，数字键直接放置，Esc 关闭。") {
                    Picker("快捷键", selection: Binding(get: { HotkeyChoice(rawValue: model.defaults.string(forKey: "hotkey") ?? "controlOptionSpace") ?? .controlOptionSpace }, set: {
                        model.defaults.set($0.rawValue, forKey: "hotkey"); NotificationCenter.default.post(name: .paneHotkeyChanged, object: nil); model.objectWillChange.send()
                    })) { ForEach(HotkeyChoice.allCases) { Text($0.title).tag($0) } }.labelsHidden().frame(width: 170)
                }
                if !model.hotkeyNotice.isEmpty { Text(model.hotkeyNotice).font(.system(size: 12)).foregroundStyle(.orange) }
                Divider()
                settingsRow("拖动分屏", detail: model.dragHint) {
                    Toggle("拖动分屏", isOn: Binding(get: { model.dragEnabled }, set: model.setDrag)).labelsHidden().toggleStyle(.switch)
                }
                Divider()
                settingsRow("叠放切换条", detail: model.stackHint) {
                    Toggle("叠放切换条", isOn: Binding(get: { model.stackRailEnabled }, set: model.setStackRail))
                        .labelsHidden().toggleStyle(.switch).accessibilityIdentifier("settings.stacks")
                }
                Divider()
                settingsRow("辅助功能", detail: model.trusted ? "已允许分寸控制窗口的位置和大小。" : "若开关已打开，请移除旧条目并重新添加当前分寸。") {
                    Button("重新检查", action: model.recheckPermission)
                    Button(model.trusted ? "打开系统设置" : "开启权限") { model.requestPermission() }
                }
                Divider()
                settingsRow("带上原来的布局", detail: "导入 Mac一键优化的屏幕布局、工作模式和应用分区。") {
                    Button("导入设置…") { importAlert = true }
                }
                Text("同时运行两个分屏工具时，请只在其中一个开启 Shift 拖动，避免重复处理同一次拖动。").font(.system(size: 12)).foregroundStyle(.secondary)
                Divider()
                HStack(spacing: 12) {
                    AppMark(size: 34)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("分寸 \(PaneApp.version)").font(.system(size: 13, weight: .semibold))
                        Text("macOS 原生窗口工具 · 所有设置保存在本机").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
            }.padding(36).frame(maxWidth: 840, alignment: .leading).frame(maxWidth: .infinity)
        }
    }

    private func settingsRow<V: View>(_ title: String, detail: String, @ViewBuilder control: () -> V) -> some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(); control()
        }
    }
    private func sectionLabel(_ text: String) -> some View { Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary) }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

struct EmptyState: View {
    let symbol: String
    let title: String
    let detail: String
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 28, weight: .light)).foregroundStyle(.secondary)
            Text(title).font(.system(size: 15, weight: .medium))
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity).padding(30)
    }
}

struct LayoutThumbnail: View {
    let columns: [Int]
    let rows: [[Int]]
    var highlight: Int? = nil
    var body: some View {
        GeometryReader { geometry in
            let zones = SplitLayout.rects(weights: columns.map(CGFloat.init), rowPercents: rows,
                in: CGRect(origin: .zero, size: geometry.size), gap: 2, flipped: true)
            ForEach(zones.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2).fill(Palette.accent.opacity(highlight == i ? 0.95 : 0.24))
                    .frame(width: max(0, zones[i].width), height: max(0, zones[i].height)).position(x: zones[i].midX, y: zones[i].midY)
            }
        }.background(Palette.accent.opacity(0.05), in: RoundedRectangle(cornerRadius: 4)).accessibilityHidden(true)
    }
}
