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
        guard handler != nil else { return false }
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
