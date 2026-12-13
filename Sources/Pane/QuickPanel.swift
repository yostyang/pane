import AppKit
import Carbon
import SwiftUI

enum QuickPanelKey: Equatable {
    case cancel, offset(Int), apply, zone(Int)

    init?(code: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags, repeating: Bool) {
        guard modifiers.intersection([.command, .control, .option, .shift]).isEmpty else { return nil }
        switch Int(code) {
        case kVK_Escape: self = .cancel
        case kVK_UpArrow, kVK_LeftArrow: self = .offset(-1)
        case kVK_DownArrow, kVK_RightArrow: self = .offset(1)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            guard !repeating else { return nil }
            self = .apply
        default:
            guard !repeating, let characters, let number = Int(characters), (1...8).contains(number) else { return nil }
            self = .zone(number - 1)
        }
    }
}

/// The panel's captured window, screen and layout live here, independently of the editor.
final class QuickPanelSession: ObservableObject {
    private let controller: SplitController
    let capture: WindowCapture?
    let trusted: Bool
    let targetName: String?
    let pendingDisplays: Set<String>
    let displays: [SplitDisplay]
    @Published private(set) var displayID = ""
    @Published private(set) var layout: PlacementLayout?
    @Published private(set) var selection = 0
    @Published var notice = ""
    @Published private(set) var requiresReopen = false

    init(controller: SplitController, fallbackDisplayID: String, pendingDisplays: Set<String> = []) {
        self.controller = controller
        self.pendingDisplays = pendingDisplays
        trusted = controller.driver.trusted()
        capture = controller.captureForPanel()
        targetName = capture?.target.name ?? controller.tracker.lastExternal?.name
        displays = controller.screens.displays
        let targetDisplayID = capture.flatMap { controller.display(for: $0.frame)?.uuid }
        let defaultID = displays.contains(where: { $0.uuid == fallbackDisplayID }) ? fallbackDisplayID : displays.first?.uuid
        chooseDisplay(targetDisplayID ?? defaultID ?? "")
    }

    var canApply: Bool { trusted && capture != nil && layout != nil && !requiresReopen }
    var hasDraftOnScreen: Bool { pendingDisplays.contains(displayID) }
    var chosenName: String? { layout?.names[safe: selection] }

    func chooseDisplay(_ id: String) {
        displayID = id
        let current = controller.placementLayout(on: id)
        let originalScreen = displays.first(where: { $0.uuid == id })
        layout = current
        selection = 0
        requiresReopen = false
        if originalScreen != current?.display {
            notice = "屏幕已变化。关闭并重新打开面板。"
            requiresReopen = true
        } else if current == nil {
            notice = "没有可用布局。先在主窗口编辑布局。"
        } else if trusted && capture == nil {
            notice = "没有捕捉到可移动的窗口。请先点选目标窗口。"
        } else {
            notice = ""
        }
    }

    func chooseZone(_ index: Int) {
        guard layout?.zones.indices.contains(index) == true else { return }
        selection = index
    }

    func step(_ offset: Int) {
        guard let layout, !layout.zones.isEmpty else { return }
        let count = layout.zones.count
        chooseZone((selection + offset + count) % count)
    }

    func apply(_ index: Int) -> PlacementResult? {
        guard canApply, let layout, let capture, layout.zones.indices.contains(index) else { return nil }
        chooseZone(index)
        let outcome = controller.apply(index: index, layout: layout, capture: capture)
        if !outcome.reachedZone {
            // A failure may have been caused by a stale target. Never silently replace it.
            notice = outcome.message + " 重新打开面板可重新捕捉窗口和布局。"
            requiresReopen = true
        }
        return outcome
    }
}

struct QuickPanelView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var session: QuickPanelSession
    let apply: (Int) -> Void
    let close: () -> Void
    let edit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center, spacing: 10) {
                AppMark(size: 23)
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.targetName ?? "尚未选中窗口").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(session.capture?.title ?? (session.capture == nil ? "没有已锁定的窗口" : "未命名窗口"))
                        .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button("Esc", action: close).controlSize(.small).help("取消")
            }
            HStack {
                Image(systemName: "display").accessibilityHidden(true)
                Picker("目标屏幕", selection: Binding(get: { session.displayID }, set: session.chooseDisplay)) {
                    ForEach(session.displays, id: \.uuid) { Text($0.name).tag($0.uuid) }
                }.labelsHidden().disabled(session.displays.isEmpty)
            }
            if let layout = session.layout {
                QuickLayoutPreview(layout: layout, selection: session.selection, choose: session.chooseZone)
                    .frame(height: 100)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("落点预览：\(session.chosenName ?? "没有分区")")
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 3) {
                            ForEach(layout.names.indices, id: \.self) { index in
                                zoneRow(layout.names[index], index: index).id(index)
                            }
                        }.padding(.vertical, 2)
                    }.frame(height: min(CGFloat(layout.names.count) * 32 + 4, 164))
                    .onChange(of: session.selection) { index in proxy.scrollTo(index, anchor: .center) }
                }
            }
            if session.hasDraftOnScreen {
                Text("此屏幕有未保存草稿。快捷放置使用已保存的布局。")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if !session.trusted {
                HStack {
                    Text("移动窗口需要辅助功能权限。").font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                    Button("开启辅助功能") { close(); model.requestPermission() }
                }
            } else if !session.notice.isEmpty {
                Text(session.notice).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack(spacing: 9) {
                Button("撤销") { close(); model.undoMove() }.disabled(!model.canUndo || !session.trusted)
                Button("编辑布局", action: edit)
                Spacer(minLength: 0)
                Button("放置 ↵") { apply(session.selection) }.buttonStyle(.borderedProminent)
                    .tint(Palette.button).foregroundStyle(.white).disabled(!session.canApply)
                    .accessibilityIdentifier("quick.apply")
            }.font(.system(size: 12))
            Text("方向键预览 · 1–8 直接放置").font(.system(size: 11)).foregroundStyle(.secondary)
        }.padding(17).frame(width: 368).tint(Palette.accent)
    }

    private func zoneRow(_ name: String, index: Int) -> some View {
        Button {
            session.chooseZone(index)
        } label: {
            HStack {
                Text(name).font(.system(size: 13, weight: index == session.selection ? .semibold : .regular))
                Spacer()
                Text("\(index + 1)").font(.system(size: 12, design: .monospaced)).padding(.horizontal, 6)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 3))
            }.padding(.horizontal, 8).frame(height: 29).contentShape(Rectangle())
                .background(index == session.selection ? Palette.accent.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
        }.buttonStyle(.plain)
            .accessibilityAddTraits(index == session.selection ? .isSelected : [])
            .accessibilityIdentifier("quick.zone.\(index)")
    }
}

private struct QuickLayoutPreview: View {
    let layout: PlacementLayout
    let selection: Int
    let choose: (Int) -> Void
    var body: some View {
        GeometryReader { geometry in
            let source = layout.display.visible
            let scale = min(geometry.size.width / max(source.width, 1), geometry.size.height / max(source.height, 1))
            let offsetX = (geometry.size.width - source.width * scale) / 2
            let offsetY = (geometry.size.height - source.height * scale) / 2
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7).fill(Palette.canvas)
                ForEach(layout.zones.indices, id: \.self) { index in
                    let zone = layout.zones[index]
                    let isSelected = index == selection
                    Button { choose(index) } label: {
                        RoundedRectangle(cornerRadius: 4).fill(isSelected ? Palette.accent.opacity(0.26) : Color.secondary.opacity(0.12))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(isSelected ? Palette.accent : Palette.border, lineWidth: isSelected ? 1.5 : 1))
                        .overlay {
                            Text("\(index + 1)").font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(isSelected ? Palette.accent : .secondary)
                        }
                        .frame(width: max(0, zone.width * scale - 2), height: max(0, zone.height * scale - 2))
                    }.buttonStyle(.plain)
                        .accessibilityLabel("预览\(layout.names[index])").accessibilityIdentifier("quick.map.\(index)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .help("选择\(layout.names[index])，按回车放置")
                        .position(x: offsetX + (zone.midX - source.minX) * scale,
                                  y: offsetY + (source.maxY - zone.midY) * scale)
                }
            }
        }
    }
}
