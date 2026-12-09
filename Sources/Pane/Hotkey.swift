import AppKit
import SwiftUI
import Carbon

extension Notification.Name { static let paneHotkeyChanged = Notification.Name("PaneHotkeyChanged") }

enum HotkeyChoice: String, CaseIterable, Identifiable {
    case controlOptionSpace, controlOptionReturn, off
    var id: String { rawValue }
    var title: String {
        switch self { case .controlOptionSpace: return "⌃⌥ Space"; case .controlOptionReturn: return "⌃⌥ Return"; case .off: return "关闭" }
    }
    var key: UInt32 { self == .controlOptionReturn ? UInt32(kVK_Return) : UInt32(kVK_Space) }
}

final class GlobalHotkey {
    private var hotkey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var perform: (() -> Void)?
    init() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<GlobalHotkey>.fromOpaque(context).takeUnretainedValue()
            owner.perform?(); return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
    func register(_ choice: HotkeyChoice) -> Bool {
        if let hotkey { UnregisterEventHotKey(hotkey); self.hotkey = nil }
        guard choice != .off else { return true }
        let id = EventHotKeyID(signature: 0x50414E45, id: 1)
        return RegisterEventHotKey(choice.key, UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &hotkey) == noErr
    }
    deinit {
        if let hotkey { UnregisterEventHotKey(hotkey) }
        if let handler { RemoveEventHandler(handler) }
    }
}

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

struct QuickPanelView: View {
    @ObservedObject var model: AppModel
    let choose: (Int) -> Void
    let edit: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 9) {
                AppMark(size: 21)
                Text(model.targetName).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Spacer()
                Text("Esc 关闭").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Picker("屏幕", selection: Binding(get: { model.displayID }, set: { model.selectDisplay($0) })) {
                ForEach(model.displays, id: \.uuid) { Text($0.name).tag($0.uuid) }
            }.labelsHidden()
            if !model.trusted {
                Text("需要辅助功能权限，才能移动窗口。").font(.system(size: 12)).foregroundStyle(.secondary)
                Button("开启辅助功能") { model.requestPermission() }
            }
            ForEach(model.names.indices, id: \.self) { index in
                Button { choose(index) } label: {
                    HStack(spacing: 13) {
                        LayoutThumbnail(columns: model.columns, rows: model.rows, highlight: index).frame(width: 43, height: 28)
                        Text(model.names[index]).font(.system(size: 13, weight: .medium))
                        Spacer()
                        Text("\(index + 1)").font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                            .frame(width: 22, height: 22).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 4))
                    }.padding(.vertical, 5).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(!model.trusted || model.target == nil)
            }
            Divider()
            HStack {
                Button("撤销移动") { model.undoMove() }.disabled(!model.canUndo || !model.trusted)
                Spacer()
                Button("编辑布局…", action: edit)
            }.font(.system(size: 12))
        }.padding(20).frame(width: 360).tint(Palette.accent)
    }
}
