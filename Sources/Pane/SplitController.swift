import AppKit
import SwiftUI
import ApplicationServices

/// Owns the exact AX window used for an operation. It never launches or terminates apps.
final class SplitController: ObservableObject {
    static let shared = SplitController()
    var screens: SplitScreens = SystemScreens()
    var driver: SplitWindowDriver = AXWindowDriver()
    var prefs = SplitPrefs(PanePreferences.defaults)
    lazy var tracker: SplitAppTracker = SystemAppTracker()
    var captured: SplitTarget?
    private var capturedWindow: AnyObject?
    @Published var last = "选择一个分区，把当前窗口放进去。"
    @Published private(set) var canUndo = false
    private var undo: CGRect?
    private var undoTarget: SplitTarget?
    private var undoWindow: AnyObject?
    private var undoDisplayID: String?
    var didMove: (() -> Void)?
    private(set) var operationVersion = 0

    func capture() {
        captured = tracker.lastExternal
        capturedWindow = nil
        if let target = captured, driver.trusted(), driver.focusedFrame(pid: target.pid) != nil {
            capturedWindow = driver.armedWindow
        }
    }

    func display(for frame: CGRect) -> SplitDisplay? {
        let visible = SplitLayout.fromAX(frame, primaryHeight: screens.primaryHeight)
        // Prefer the largest overlap, including windows straddling two displays.
        return screens.displays.max {
            let a = $0.visible.intersection(visible), b = $1.visible.intersection(visible)
            return (a.isNull ? 0 : a.width * a.height) < (b.isNull ? 0 : b.width * b.height)
        }
    }

    @discardableResult
    func place(index: Int, on displayID: String) -> String {
        operationVersion += 1
        guard driver.trusted() else { return report("请先为分寸开启辅助功能权限。") }
        guard let target = captured ?? tracker.lastExternal else { return report("没有目标窗口。先点选要整理的应用。") }
        let current: CGRect?
        if let window = capturedWindow { current = driver.arm(window) }
        else { current = driver.focusedFrame(pid: target.pid) }
        guard let current else { return report("「\(target.name)」的目标窗口已关闭或不可移动。") }
        let window = driver.armedWindow
        guard let display = screens.displays.first(where: { $0.uuid == displayID }),
              let zones = prefs.zones(displayID, in: display.visible), zones.indices.contains(index),
              let widths = prefs.weights(displayID) else { return report("屏幕或布局已改变，请重新选择。") }
        let names = SplitNames.names(columns: SplitCustom.percents(widths), rows: prefs.rowPercents(displayID))
        let rect = SplitLayout.toAX(zones[index], primaryHeight: screens.primaryHeight)
        let actual = driver.setFocused(rect)
        let result = SplitLayout.classify(target: rect, actual: actual)
        if let actual, actual != current {
            rememberUndo(frame: current, target: target, window: window)
        }
        switch result {
        case .ok:
            tracker.reactivate(target)
            return report("已把 \(target.name) 放到\(names[index])")
        case .sizeLimited:
            tracker.reactivate(target)
            return report("已移动 \(target.name)，但尺寸受应用限制。可撤销。")
        case .notMovable:
            return report("「\(target.name)」未能到达分区。\(actual != current && actual != nil ? "已保留撤销。" : "")")
        }
    }

    func rememberUndo(frame: CGRect, target: SplitTarget, window: AnyObject?) {
        operationVersion += 1
        undo = frame; undoTarget = target; undoWindow = window; canUndo = true
        undoDisplayID = display(for: frame)?.uuid
        didMove?()
    }

    func clearUndo() { operationVersion += 1; undo = nil; undoTarget = nil; undoWindow = nil; undoDisplayID = nil; canUndo = false }

    @discardableResult
    func undoLast() -> String {
        operationVersion += 1
        guard driver.trusted() else { return report("请先为分寸开启辅助功能权限。") }
        if let undoDisplayID, !screens.displays.contains(where: { $0.uuid == undoDisplayID }) {
            return report("原位置所在的屏幕已断开。重新连接后可撤销。")
        }
        guard let original = undo, let target = undoTarget, let window = undoWindow,
              driver.arm(window) != nil else {
            clearUndo()
            return report("原来的窗口已关闭，无法撤销。")
        }
        guard let actual = driver.setFocused(original),
              SplitLayout.classify(target: original, actual: actual) == .ok else {
            return report("窗口没有完全回到原位置，可再次撤销。")
        }
        clearUndo(); tracker.reactivate(target)
        return report("已把 \(target.name) 恢复到移动前的位置")
    }

    @discardableResult func report(_ text: String) -> String { last = text; return text }

    static func openAXSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

enum SplitHUD {
    static var notify: ((String) -> Void)?
    private static var panel: NSPanel?
    private static var pending: DispatchWorkItem?
    static func show(_ text: String) {
        SplitController.shared.report(text); notify?(text)
        pending?.cancel()
        let frame = NSScreen.main?.visibleFrame ?? .zero
        let host = NSHostingView(rootView: Text(text).font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 18).padding(.vertical, 12).background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 12)))
        let size = host.fittingSize
        let p = panel ?? NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.level = .floating; p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .transient]; p.contentView = host
        p.setFrame(CGRect(x: frame.midX - size.width / 2, y: frame.minY + 50, width: size.width, height: size.height), display: true)
        p.orderFrontRegardless(); panel = p
        let work = DispatchWorkItem { p.orderOut(nil) }; pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: work)
    }
}
