import AppKit
import SwiftUI
import ApplicationServices

struct WindowCapture {
    let target: SplitTarget
    let window: AnyObject
    let frame: CGRect
    let title: String?
}

struct PlacementLayout: Equatable {
    let display: SplitDisplay
    let primaryHeight: CGFloat
    let zones: [CGRect]
    let names: [String]
}

struct PlacementResult {
    let message: String
    let reachedZone: Bool
}

/// Owns the exact AX window used for an operation. It never launches or terminates apps.
final class SplitController: ObservableObject {
    static let shared = SplitController()
    var screens: SplitScreens = SystemScreens()
    var driver: SplitWindowDriver = AXWindowDriver()
    var prefs = SplitPrefs(PanePreferences.defaults)
    lazy var tracker: SplitAppTracker = SystemAppTracker()
    private(set) var captured: SplitTarget?
    private(set) var capturedWindow: WindowCapture?
    private var hasCaptured = false
    @Published var last = "选择一个分区，把当前窗口放进去。"
    @Published private(set) var canUndo = false
    private var undo: CGRect?
    private var undoTarget: SplitTarget?
    private var undoWindow: AnyObject?
    private var undoDisplayID: String?
    private var undoOrigin: CGPoint?
    private(set) var lastMoveVersion = -1
    var didMove: (() -> Void)?
    private(set) var operationVersion = 0

    @discardableResult func capture() -> WindowCapture? {
        hasCaptured = true
        captured = tracker.lastExternal
        capturedWindow = captured.flatMap(captureWindow)
        return capturedWindow
    }

    func captureForPanel() -> WindowCapture? {
        tracker.lastExternal.flatMap(captureWindow)
    }

    private func captureWindow(_ target: SplitTarget) -> WindowCapture? {
        guard driver.trusted(), let frame = driver.focusedFrame(pid: target.pid),
              let window = driver.armedWindow else { return nil }
        return WindowCapture(target: target, window: window, frame: frame, title: driver.armedTitle)
    }

    func placementLayout(on displayID: String) -> PlacementLayout? {
        guard let display = screens.displays.first(where: { $0.uuid == displayID }),
              let zones = prefs.zones(displayID, in: display.visible) else { return nil }
        let names = prefs.layout(for: displayID).names
        guard zones.count == names.count else { return nil }
        return PlacementLayout(display: display, primaryHeight: screens.primaryHeight, zones: zones, names: names)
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
        guard driver.trusted() else { return report("请先为分寸开启辅助功能权限。") }
        guard let layout = placementLayout(on: displayID) else { return report("屏幕或布局已改变，请重新选择。") }
        let capture = hasCaptured ? capturedWindow : captureForPanel()
        guard let capture else { return report("没有可用的目标窗口。先点选要整理的窗口。") }
        return apply(index: index, layout: layout, capture: capture).message
    }

    func apply(index: Int, layout: PlacementLayout, capture: WindowCapture) -> PlacementResult {
        operationVersion += 1
        func result(_ message: String, reachedZone: Bool = false) -> PlacementResult {
            PlacementResult(message: report(message), reachedZone: reachedZone)
        }
        guard driver.trusted() else { return result("请先为分寸开启辅助功能权限。") }
        guard let currentLayout = placementLayout(on: layout.display.uuid) else {
            return result("目标屏幕已断开。重新选择屏幕后再放置。")
        }
        guard currentLayout == layout, layout.zones.indices.contains(index) else {
            return result("屏幕尺寸或布局已变化。重新选择落点后再放置。")
        }
        let target = capture.target
        guard let current = driver.arm(capture.window) else {
            return result("「\(target.name)」的目标窗口已关闭或不可移动。")
        }
        let rect = SplitLayout.toAX(layout.zones[index], primaryHeight: layout.primaryHeight)
        if SplitLayout.classify(target: rect, actual: current) == .ok {
            return result("\(target.name) 已在\(layout.names[index])", reachedZone: true)
        }
        let actual = driver.setFocused(rect)
        if actual == current { return result("「\(target.name)」的位置和大小没有变化。") }
        if let actual, actual != current {
            rememberUndo(frame: current, target: target, window: capture.window)
        }
        switch SplitLayout.classify(target: rect, actual: actual) {
        case .ok:
            tracker.reactivate(target)
            return result("已把 \(target.name) 放到\(layout.names[index])", reachedZone: true)
        case .sizeLimited:
            tracker.reactivate(target)
            let changed = actual != nil && actual != current
            return result("「\(target.name)」的尺寸受应用限制。\(changed ? "可撤销。" : "")", reachedZone: true)
        case .notMovable:
            return result("「\(target.name)」未能到达分区。\(actual != current && actual != nil ? "已保留撤销。" : "")")
        }
    }

    func rememberUndo(frame: CGRect, target: SplitTarget, window: AnyObject?) {
        operationVersion += 1
        undo = frame; undoTarget = target; undoWindow = window; canUndo = true
        lastMoveVersion = operationVersion
        let origin = display(for: frame)
        undoDisplayID = origin?.uuid
        undoOrigin = origin.map { WorkPlanner.axVisible($0, primaryHeight: screens.primaryHeight).origin }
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
        guard var original = undo, let target = undoTarget, let window = undoWindow,
              driver.arm(window) != nil else {
            clearUndo()
            return report("原来的窗口已关闭，无法撤销。")
        }
        if let undoOrigin, let screen = screens.displays.first(where: { $0.uuid == undoDisplayID }) {
            let now = WorkPlanner.axVisible(screen, primaryHeight: screens.primaryHeight)
            original = original.offsetBy(dx: now.minX - undoOrigin.x, dy: now.minY - undoOrigin.y)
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
    static var undoAction: (() -> Void)?
    static func show(_ text: String, undoable: Bool = false) {
        SplitController.shared.report(text); notify?(text)
        pending?.cancel()
        let frame = NSScreen.main?.visibleFrame ?? .zero
        let version = SplitController.shared.operationVersion
        let host = NSHostingView(rootView: HStack(spacing: 12) {
            Text(text).font(.system(size: 13, weight: .medium))
            if undoable {
                Button("撤销") {
                    guard SplitController.shared.operationVersion == version else { panel?.orderOut(nil); return }
                    undoAction?()
                }.controlSize(.small)
            }
        }
            .padding(.horizontal, 18).padding(.vertical, 12).background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 12)))
        let size = host.fittingSize
        let p = panel ?? NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.level = .floating; p.ignoresMouseEvents = !undoable
        p.collectionBehavior = [.canJoinAllSpaces, .transient]; p.contentView = host
        p.setFrame(CGRect(x: frame.midX - size.width / 2, y: frame.minY + 50, width: size.width, height: size.height), display: true)
        p.orderFrontRegardless(); panel = p
        let work = DispatchWorkItem { p.orderOut(nil) }; pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: work)
    }
}
