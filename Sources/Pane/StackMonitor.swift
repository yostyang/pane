// Adapted from yostyang/mac-optimizer, Split/ZoneOccupancy.swift.
import AppKit
import ApplicationServices

/// 窗口变化时合并成一次列表读取。拖动过程中会连续收到通知，安静下来再读，不做周期轮询。
@MainActor
final class StackMonitor {
    static let shared = StackMonitor()
    static let quiet: TimeInterval = 0.24

    private(set) var started = false
    private(set) var pointerTapActive = false
    private var pending: DispatchWorkItem?
    private var observers: [pid_t: AXObserver] = [:]
    private var workspaceTokens: [NSObjectProtocol] = []
    private var screenToken: NSObjectProtocol?
    private var mouseMonitor: Any?
    private var moveMonitor: Any?
    private var eventTap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var lastPointer: CGPoint?
    private let notes: [CFString] = [
        kAXWindowCreatedNotification as CFString,
        kAXWindowMovedNotification as CFString,
        kAXWindowResizedNotification as CFString,
        kAXFocusedWindowChangedNotification as CFString,
        kAXUIElementDestroyedNotification as CFString,
        kAXWindowMiniaturizedNotification as CFString,
        kAXWindowDeminiaturizedNotification as CFString,
    ]

    var onChange: (([ZoneStack]) -> Void)?
    private var stacks: [ZoneStack] = []
    private var tiles: [ZoneTile] = []
    private var dockOnLeft = false
    private var shown: ZoneStack?
    private var hideItem: DispatchWorkItem?
    private let overlay = StackPanel()

    private func snapshot(resolving pids: Set<pid_t> = []) -> [ZoneStack] {
        let controller = SplitController.shared
        let screens = controller.screens.displays, height = controller.screens.primaryHeight
        tiles = ZoneTiles.current(displays: screens, prefs: controller.prefs, primaryHeight: height)
        let source = SystemWorkWindows.shared
        let windows = pids.isEmpty ? source.visibleWindows() : source.windows(for: pids)
        return ZoneOccupancy.stacks(windows: windows, displays: screens, tiles: tiles, primaryHeight: height)
            .map { $0.keepingOrder(from: stacks) }
    }

    func refresh() {
        guard started else { return }
        guard AXIsProcessTrusted() else { stop(); return }
        let fresh = snapshot()
        if fresh != stacks { stacks = fresh; onChange?(fresh) }
        let dock = UserDefaults(suiteName: "com.apple.dock")
        dockOnLeft = dock?.bool(forKey: "autohide") == true && dock?.string(forKey: "orientation") == "left"
        setPointerTracking(enabled: !stacks.isEmpty)
        if let old = shown {
            guard let updated = stacks.first(where: { $0.id == old.id && $0.rect == old.rect }) else {
                hide(); return
            }
            if updated != old { present(updated) }
        }
    }

    private func hide() {
        hideItem?.cancel(); hideItem = nil
        shown = nil; overlay.hide()
    }

    func preview(_ stack: ZoneStack) {
        guard started, stacks.contains(stack), AXIsProcessTrusted() else { return }
        reveal(stack)
        hideLater(after: 4)
    }

    private func hideLater(after delay: TimeInterval = ZoneRailLayout.hideDelay) {
        guard shown != nil, hideItem == nil else { return }
        let item = DispatchWorkItem { [weak self] in self?.hide() }
        hideItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func reveal(_ stack: ZoneStack) {
        hideItem?.cancel(); hideItem = nil
        guard shown?.id != stack.id else { return }
        present(stack)
    }

    private func present(_ stack: ZoneStack) {
        shown = stack
        overlay.show(stack) { [weak self] id in self?.select(id, in: stack) }
    }

    func select(_ id: UInt32, in stack: ZoneStack) {
        guard started, AXIsProcessTrusted() else { stop(); return }
        let windows = SystemWorkWindows.shared
        let current = snapshot(resolving: Set(stack.tabs.map(\.pid)))
        guard let tab = stack.currentTab(id, in: current), windows.currentFrame(id: id) != nil else {
            hide(); refresh()
            SplitHUD.show("叠放窗口已变化或无法区分，请重新选择。")
            return
        }
        let ok = ZoneFrontSequence.bring(id: id, pid: tab.pid, raise: windows.raise, activate: windows.activate)
        if !ok { SplitHUD.show("窗口已不可用。") }
        schedule()
    }

    func start() {
        guard !started, AXIsProcessTrusted() else { return }
        started = true
        let center = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
        ]
        for name in names {
            let relaunch = name == NSWorkspace.didLaunchApplicationNotification || name == NSWorkspace.didTerminateApplicationNotification
            workspaceTokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    if relaunch { self?.resync() }
                    if name == NSWorkspace.activeSpaceDidChangeNotification { self?.hide() }
                    self?.schedule()
                }
            })
        }
        screenToken = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.schedule() }
        }
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { _ in
            Task { @MainActor in StackMonitor.shared.schedule() }
        }
        resync()
        refresh()
    }

    func stop() {
        guard started else { return }
        pending?.cancel()
        pending = nil
        started = false
        for pid in Array(observers.keys) { remove(pid) }
        let center = NSWorkspace.shared.notificationCenter
        for token in workspaceTokens { center.removeObserver(token) }
        workspaceTokens = []
        if let screenToken { NotificationCenter.default.removeObserver(screenToken) }
        screenToken = nil
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        teardownPointerTap()
        hide(); stacks = []; tiles = []
        onChange?([])
    }

    // 只在有叠放区时追踪指针。
    func setPointerTracking(enabled: Bool) {
        guard started else { return }
        if enabled == pointerTapActive { return }
        pointerTapActive = enabled
        if enabled {
            if let eventTap {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            } else if moveMonitor == nil {
                installPointerTap()
            }
        } else {
            lastPointer = nil
            if let eventTap {
                CGEvent.tapEnable(tap: eventTap, enable: false)
            }
            if let moveMonitor {
                NSEvent.removeMonitor(moveMonitor)
                self.moveMonitor = nil
            }
        }
    }

    private func teardownPointerTap() {
        pointerTapActive = false
        if let moveMonitor { NSEvent.removeMonitor(moveMonitor) }
        moveMonitor = nil
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: false) }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        eventTap = nil
        tapSource = nil
        lastPointer = nil
    }

    /// 全局鼠标移动监听收不到连续的 mouseMoved。用只听不拦的事件钩，第一次划过左缘就能判中。
    private func installPointerTap() {
        let mask = 1 << CGEventType.mouseMoved.rawValue
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: CGEventMask(mask), callback: zoneRailEventTap, userInfo: nil) else {
            moveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { _ in
                let screen = NSEvent.mouseLocation
                let height = SplitController.shared.screens.primaryHeight
                StackMonitor.shared.notePointer(at: CGPoint(x: screen.x, y: height - screen.y))
            }
            return
        }
        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        tapSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: pointerTapActive)
    }

    func reenableTap() {
        if pointerTapActive, let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
    }

    /// 指针移动只做热区判断，不重新读窗口列表。坐标与窗口列表相同（主屏左上、y 向下）。
    func notePointer(at point: CGPoint) {
        guard started, pointerTapActive else { return }
        let previous = lastPointer
        lastPointer = point
        let hit = ZoneRailHover.hit(point, from: previous, stacks: stacks, tiles: tiles,
            dockAutoHidesOnLeft: dockOnLeft, shownID: shown?.id)
        if let hit, let stack = stacks.first(where: { $0.id == hit }) {
            reveal(stack)
            // A rapid crossing gets one brief reveal even if the pointer stops beyond the edge.
            if ZoneRailHover.hit(point, stacks: [stack], tiles: tiles, dockAutoHidesOnLeft: dockOnLeft, shownID: hit) == nil {
                hideLater()
            }
        } else { hideLater() }
    }

    func schedule() {
        guard started else { return }
        pending?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.started else { return }
            self.pending = nil
            self.refresh()
        }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.quiet, execute: item)
    }

    private func resync() {
        guard started else { return }
        guard AXIsProcessTrusted() else {
            for pid in Array(observers.keys) { remove(pid) }
            return
        }
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier > 0 && $0.processIdentifier != getpid()
        }
        let live = Set(apps.map(\.processIdentifier))
        for pid in observers.keys where !live.contains(pid) { remove(pid) }
        for app in apps where observers[app.processIdentifier] == nil { watch(app.processIdentifier) }
    }

    private func watch(_ pid: pid_t) {
        var observer: AXObserver?
        guard AXObserverCreate(pid, zoneTabAXCallback, &observer) == .success, let observer else { return }
        let app = AXUIElementCreateApplication(pid)
        var added = false
        for note in notes where AXObserverAddNotification(observer, app, note, nil) == .success { added = true }
        guard added else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        observers[pid] = observer
    }

    private func remove(_ pid: pid_t) {
        guard let observer = observers.removeValue(forKey: pid) else { return }
        let app = AXUIElementCreateApplication(pid)
        for note in notes { _ = AXObserverRemoveNotification(observer, app, note) }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }
}

private func zoneTabAXCallback(_ observer: AXObserver, _ element: AXUIElement, _ notification: CFString, _ refcon: UnsafeMutableRawPointer?) {
    Task { @MainActor in StackMonitor.shared.schedule() }
}

private func zoneRailEventTap(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if Thread.isMainThread {
            MainActor.assumeIsolated { StackMonitor.shared.reenableTap() }
        } else {
            Task { @MainActor in StackMonitor.shared.reenableTap() }
        }
        return Unmanaged.passUnretained(event)
    }
    let point = event.location
    if Thread.isMainThread {
        MainActor.assumeIsolated { StackMonitor.shared.notePointer(at: point) }
    } else {
        Task { @MainActor in StackMonitor.shared.notePointer(at: point) }
    }
    return Unmanaged.passUnretained(event)
}
