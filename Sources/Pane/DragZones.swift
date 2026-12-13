// Extracted from yostyang/mac-optimizer @ a4e7fbb (2.19.4). See docs/EXTRACTION.md.
// 2.10：按住 ⇧ 拖动窗口时显示分区，松手后把窗口放进所在的区（默认关闭）
//
// 做法：全局监听鼠标按下/拖动/松开。按住 ⇧ 拖动时，取鼠标下方的窗口，连续两次读它的位置：
// 尺寸不变、位置跟着鼠标走，才认定「正在拖窗口」。松手时仍按着 ⇧ 且停在某个区上，才移动窗口。
// 不碰屏幕边缘，避开 macOS 15 的系统平铺；不按 ⇧ 时不做任何辅助功能查询。
import AppKit
import ApplicationServices

struct DragWindow { let handle: AnyObject; let pid: pid_t; let name: String; let frame: CGRect }

/// 可注入：真实实现走辅助功能接口，测试用假实现
protocol DragWindowSource {
    func trusted() -> Bool
    func window(at axPoint: CGPoint) -> DragWindow?
    func frame(of handle: AnyObject) -> CGRect?
}

/// 一次拖动手势的判断（纯逻辑，坐标一律用辅助功能坐标：主屏左上为原点）
struct WindowDragGesture {
    enum Phase: Equatable { case idle, pressed, candidate, dragging, rejected }
    struct Drop { let window: DragWindow; var original: CGRect; let target: CGRect; let zone: Int; let down: CGPoint; let up: CGPoint; var displayID: String?; var capturedAtDown = false }
    /// 拖动时鼠标在窗口里的相对位置不变：用松手后读到的窗口位置反推拖动前的位置（不受读数延迟影响）
    static func originalFrame(down: CGPoint, up: CGPoint, frameAtUp f: CGRect) -> CGRect {
        CGRect(x: down.x - (up.x - f.minX), y: down.y - (up.y - f.minY), width: f.width, height: f.height)
    }

    static let startDistance: CGFloat = 6      // 鼠标至少移动这么远才开始判断
    static let maxQueries = 20                 // 一次手势最多查询这么多次
    static let shiftGrace: TimeInterval = 0.3  // ⇧ 松开后这么久之内松鼠标仍算数（两只手很难严格同时松开）
    static let retryTolerance: CGFloat = 4     // 归位后窗口位置偏离落区超过这么多：被应用自己改回去了，再放一次

    /// 松手时 ⇧ 是否算按着：正按着，或刚松开不超过 shiftGrace
    static func shiftCounts(held: Bool, lastHeld: TimeInterval?, now: TimeInterval) -> Bool {
        held || lastHeld.map { now - $0 >= 0 && now - $0 <= shiftGrace } ?? false
    }
    /// 应用可能在拖动结束后恢复原位置或原尺寸。
    static func needsRetry(target: CGRect, actual: CGRect?) -> Bool {
        guard let a = actual else { return false }
        return abs(a.minX - target.minX) > retryTolerance || abs(a.minY - target.minY) > retryTolerance ||
            abs(a.width - target.width) > retryTolerance || abs(a.height - target.height) > retryTolerance
    }

    private(set) var phase: Phase = .idle
    private(set) var window: DragWindow?
    private(set) var zones: [CGRect] = []
    private(set) var active: Int?
    private(set) var queries = 0               // 本次手势做了几次辅助功能查询
    private var down = CGPoint.zero
    private var seenAt = CGPoint.zero          // 取到候选窗口时的鼠标位置
    private var original: CGRect?              // 推算出的拖动前位置（撤销用）

    func travel(to p: CGPoint) -> CGFloat { hypot(p.x - down.x, p.y - down.y) }

    mutating func mouseDown(_ p: CGPoint, shift: Bool = false, source: DragWindowSource? = nil) {
        self = WindowDragGesture()
        phase = .pressed; down = p
        // Capture before macOS starts moving the window, even for a one-sample drag.
        if shift, let source { findWindow(at: p, source: source) }
    }

    private mutating func findWindow(at p: CGPoint, source: DragWindowSource) {
        queries += 1
        if let w = source.window(at: p) {
            window = w; seenAt = p; phase = .candidate
        } else if queries >= 3 { phase = .rejected }
    }

    /// zonesAt：给出鼠标所在屏幕的各区（没有模板返回空）
    mutating func mouseDragged(_ p: CGPoint, shift: Bool, source: DragWindowSource, zonesAt: (CGPoint) -> [CGRect]) {
        switch phase {
        case .idle, .rejected: return
        case .pressed:
            guard shift, travel(to: p) >= Self.startDistance else { return }
            findWindow(at: p, source: source)
        case .candidate:
            guard shift, travel(to: p) >= Self.startDistance else { return }
            guard let w = window else { phase = .rejected; return }
            let dm = CGPoint(x: p.x - seenAt.x, y: p.y - seenAt.y)
            guard hypot(dm.x, dm.y) >= 3 else { return }
            queries += 1
            guard let f = source.frame(of: w.handle) else { phase = .rejected; return }
            let sameSize = abs(f.width - w.frame.width) <= 1 && abs(f.height - w.frame.height) <= 1
            let dw = CGPoint(x: f.minX - w.frame.minX, y: f.minY - w.frame.minY)
            // 窗口位置的读数会比鼠标慢一拍（实测 Chrome、Edge、Electron 都如此），所以只要求「动了、且方向与鼠标一致」
            let follows = hypot(dw.x, dw.y) >= 3 && dw.x * dm.x + dw.y * dm.y > 0
            if sameSize && follows {
                // 拖动前的位置 = 取样时的位置 − 取样前鼠标已经走过的距离
                original = w.frame.offsetBy(dx: -(seenAt.x - down.x), dy: -(seenAt.y - down.y))
                phase = .dragging; update(p, shift: shift, zonesAt: zonesAt)
            } else {
                // 快速拖动时位置读数可能滞后，按查询次数限流，不因鼠标移动过远误判
                if !sameSize || queries >= Self.maxQueries { phase = .rejected }
            }
        case .dragging:
            update(p, shift: shift, zonesAt: zonesAt)
        }
    }
    private mutating func update(_ p: CGPoint, shift: Bool, zonesAt: (CGPoint) -> [CGRect]) {
        guard shift else { zones = []; active = nil; return }
        zones = zonesAt(p); active = zones.firstIndex { $0.contains(p) }
    }

    /// 松手：仍按着 ⇧ 且停在某个区上才给出落点
    mutating func mouseUp(_ p: CGPoint, shift: Bool, source: DragWindowSource? = nil, zonesAt: (CGPoint) -> [CGRect]) -> Drop? {
        defer { let q = queries; self = WindowDragGesture(); queries = q }
        if phase == .candidate, let source {
            mouseDragged(p, shift: shift, source: source, zonesAt: zonesAt)
        }
        guard phase == .dragging, let w = window, let o = original else { return nil }
        update(p, shift: shift, zonesAt: zonesAt)
        guard let i = active else { return nil }
        return Drop(window: w, original: o, target: zones[i], zone: i, down: down, up: p, capturedAtDown: seenAt == down)
    }
}

// MARK: - 系统实现
struct AXDragSource: DragWindowSource {
    func trusted() -> Bool { AXIsProcessTrusted() }
    func window(at p: CGPoint) -> DragWindow? {
        guard trusted() else { return nil }
        var el: AXUIElement?
        var win: AXUIElement? = nil
        if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &el) == .success, let e = el {
            var role: CFTypeRef?
            if AXUIElementCopyAttributeValue(e, kAXRoleAttribute as CFString, &role) == .success, (role as? String) == (kAXWindowRole as String) { win = e }
            else {
                var w: CFTypeRef?
                if AXUIElementCopyAttributeValue(e, kAXWindowAttribute as CFString, &w) == .success, let w, CFGetTypeID(w) == AXUIElementGetTypeID() { win = (w as! AXUIElement) }
            }
        }
        // 有些应用（如微信）按坐标取不到元素：改用窗口列表找到鼠标下最上层的窗口，再到该应用里按位置匹配
        if win == nil { win = Self.windowByList(at: p) }
        guard let win, let f = Self.frame(win) else { return nil }
        var pid: pid_t = 0; AXUIElementGetPid(win, &pid)
        guard pid != getpid() else { return nil }
        var sub: CFTypeRef?
        guard AXUIElementCopyAttributeValue(win, kAXSubroleAttribute as CFString, &sub) == .success, (sub as? String) == (kAXStandardWindowSubrole as String) else { return nil }
        var fs: CFTypeRef?
        if AXUIElementCopyAttributeValue(win, "AXFullScreen" as CFString, &fs) == .success, (fs as? Bool) == true { return nil }
        return DragWindow(handle: win, pid: pid, name: NSRunningApplication(processIdentifier: pid)?.localizedName ?? "窗口", frame: f)
    }
    static func windowByList(at p: CGPoint) -> AXUIElement? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0, let b = info[kCGWindowBounds as String] as? [String: CGFloat],
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t else { continue }
            let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            guard r.contains(p) else { continue }
            var ws: CFTypeRef?
            guard pid != getpid(), AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &ws) == .success,
                  let arr = ws as? [AXUIElement] else { return nil }
            return arr.first { w in frame(w).map { abs($0.minX - r.minX) <= 2 && abs($0.minY - r.minY) <= 2 && abs($0.width - r.width) <= 2 } ?? false }
        }
        return nil
    }
    func frame(of handle: AnyObject) -> CGRect? {
        guard CFGetTypeID(handle) == AXUIElementGetTypeID() else { return nil }
        return Self.frame(handle as! AXUIElement)
    }
    static func frame(_ w: AXUIElement) -> CGRect? { WindowSafety.frame(of: w) }
}

/// 分区高亮浮层：不接收鼠标、不抢焦点
final class DragOverlay {
    private var panel: NSPanel?
    private var shown: ([CGRect], Int?) = ([], nil)
    /// zones 为 AppKit 坐标
    func show(zones: [CGRect], active: Int?) {
        guard !zones.isEmpty else { hide(); return }
        if shown.0 == zones && shown.1 == active && panel?.isVisible == true { return }
        shown = (zones, active)
        let union = zones.reduce(zones[0]) { $0.union($1) }
        let p = panel ?? {
            let p = NSPanel(contentRect: union, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .floating; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
            let v = NSView(); v.wantsLayer = true; p.contentView = v
            return p
        }()
        panel = p
        p.setFrame(union, display: false)
        let root = p.contentView!.layer!
        root.sublayers?.forEach { $0.removeFromSuperlayer() }
        let tint = NSColor(srgbRed: 0.12, green: 0.48, blue: 0.42, alpha: 1)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, z) in zones.enumerated() {
            let l = CALayer()
            l.frame = z.offsetBy(dx: -union.minX, dy: -union.minY)
            l.cornerRadius = 10; l.borderWidth = i == active ? 2 : 1
            l.borderColor = tint.withAlphaComponent(i == active ? 0.9 : 0.35).cgColor
            l.backgroundColor = tint.withAlphaComponent(i == active ? 0.28 : 0.08).cgColor
            root.addSublayer(l)
        }
        CATransaction.commit()
        p.orderFrontRegardless()
    }
    func hide() { shown = ([], nil); panel?.orderOut(nil) }
}

final class DragZones {
    static let shared = DragZones()
    static let prefKey = "split.dragZones"
    var source: DragWindowSource = AXDragSource()
    private var gesture = WindowDragGesture()
    private var monitor: Any?
    private let overlay = DragOverlay()
    private var lastSample: TimeInterval = 0
    private var lastShift: TimeInterval?          // 本次手势里最后一次看到按着 ⇧ 的时间（事件时间）
    private var sequence = 0
    var status: ((String) -> Void)?
    private var poll: Timer?
    var log: ((String) -> Void)?
    private(set) var handlerSeconds: Double = 0   // 累计处理耗时（验证性能用）
    private(set) var events = 0

    var running: Bool { monitor != nil }
    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] e in self?.handle(e) }
        log?("开始监听；辅助功能权限 \(source.trusted() ? "已授予" : "未授予")；系统 \(ProcessInfo.processInfo.operatingSystemVersionString)；系统边缘平铺 \(Self.systemEdgeTiling())")
    }
    func stop() {
        sequence += 1
        if let m = monitor { NSEvent.removeMonitor(m) }
        poll?.invalidate(); poll = nil
        monitor = nil; overlay.hide(); gesture = WindowDragGesture()
        log?("停止监听；共处理 \(events) 个事件，累计耗时 \(String(format: "%.1f", handlerSeconds * 1000)) 毫秒")
    }
    /// macOS 15 起「拖到屏幕边缘平铺」的系统设置；读不到说明系统没有这个功能或用默认值
    static func systemEdgeTiling() -> String {
        guard let v = UserDefaults(suiteName: "com.apple.WindowManager")?.object(forKey: "EnableTilingByEdgeDrag") as? Bool else { return "未设置（默认值）" }
        return v ? "开" : "关"
    }

    private func axPoint() -> CGPoint {
        let m = NSEvent.mouseLocation
        return CGPoint(x: m.x, y: SplitController.shared.screens.primaryHeight - m.y)
    }
    private func zones(at p: CGPoint) -> [CGRect] {
        let c = SplitController.shared, h = c.screens.primaryHeight
        guard let d = c.screens.displays.first(where: { SplitLayout.toAX($0.visible, primaryHeight: h).contains(p) }),
              let zs = c.prefs.zones(d.uuid, in: d.visible) else { return [] }
        return zs.map { SplitLayout.toAX($0, primaryHeight: h) }
    }

    private func handle(_ e: NSEvent) {
        let t0 = CFAbsoluteTimeGetCurrent(); defer { handlerSeconds += CFAbsoluteTimeGetCurrent() - t0; events += 1 }
        let shift = e.modifierFlags.contains(.shift)
        let point = e.cgEvent?.location ?? axPoint()
        switch e.type {
        case .leftMouseDown:
            sequence += 1
            poll?.invalidate(); poll = nil; overlay.hide()
            lastSample = 0; lastShift = nil
            gesture.mouseDown(point, shift: shift, source: source)
            if shift { startPolling() }
        case .leftMouseDragged:
            if shift { startPolling() }
            sample(point, shift: shift, now: e.timestamp)
        case .leftMouseUp:
            finish(point, shift: shift, now: e.timestamp)
        default: break
        }
    }

    // During native title-bar tracking, AppKit can coalesce or omit drag/up events.
    // Poll only for a Shift gesture that began outside Pane.
    private func startPolling() {
        guard poll == nil, gesture.phase != .idle else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let shift = NSEvent.modifierFlags.contains(.shift)
            if NSEvent.pressedMouseButtons & 1 == 0 {
                self.finish(self.axPoint(), shift: shift, now: now)
            } else {
                self.sample(self.axPoint(), shift: shift, now: now)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        poll = timer
    }

    private func sample(_ p: CGPoint, shift: Bool, now: TimeInterval) {
        guard gesture.phase != .idle, shift || gesture.phase == .dragging else { return }
        if shift { lastShift = now }
        guard now - lastSample >= 1.0 / 30 else { return }
        lastSample = now
        let before = gesture.phase
        gesture.mouseDragged(p, shift: shift, source: source, zonesAt: zones(at:))
        if gesture.phase == .dragging, before != .dragging {
            status?("已识别窗口，移到高亮分区后松开鼠标。")
        }
        if before != gesture.phase { log?("手势：\(before) → \(gesture.phase)，查询 \(gesture.queries) 次") }
        let h = SplitController.shared.screens.primaryHeight
        overlay.show(zones: gesture.zones.map { SplitLayout.fromAX($0, primaryHeight: h) }, active: gesture.active)
    }

    private func finish(_ p: CGPoint, shift: Bool, now: TimeInterval) {
        poll?.invalidate(); poll = nil
        guard gesture.phase != .idle else { return }
        let attempted = gesture.travel(to: p) >= WindowDragGesture.startDistance && (lastShift != nil || gesture.queries > 0)
        let counted = WindowDragGesture.shiftCounts(held: shift, lastHeld: lastShift, now: now)
        let hadDrag = gesture.phase == .dragging
        let drop = gesture.mouseUp(p, shift: counted, source: source, zonesAt: zones(at:))
        overlay.hide()
        guard var result = drop else {
            if attempted {
                if !source.trusted() { status?("未获得辅助功能权限，无法识别窗口。") }
                else if !counted { status?("已取消，请保持按住 Shift，先松开鼠标。") }
                else { status?(hadDrag ? "未落入分区，请避开间距和屏幕边缘。" : "未检测到窗口移动，请按住 Shift 拖动标题栏。") }
            }
            return
        }
        let q = gesture.queries
        guard let display = SplitController.shared.display(for: result.target) else {
            status?("屏幕已断开，已取消拖放。"); return
        }
        result.displayID = display.uuid
        let d = result
        // 等应用自己处理完松手，再移动窗口
        let sequence = self.sequence
        let operation = SplitController.shared.operationVersion
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self, self.sequence == sequence, self.running,
                  SplitController.shared.operationVersion == operation else { return }
            guard SplitController.shared.isCurrentDrop(d) else {
                self.status?("屏幕或布局已改变，已取消拖放。"); return
            }
            var d = d
            guard let f = self.source.frame(of: d.window.handle),
                  abs(f.width - d.window.frame.width) <= 1, abs(f.height - d.window.frame.height) <= 1 else {
                self.status?("窗口已关闭或大小发生变化，已取消拖放。"); return
            }
            if !d.capturedAtDown { d.original = WindowDragGesture.originalFrame(down: d.down, up: d.up, frameAtUp: f) }
            let msg = SplitController.shared.placeDragged(d)
            self.log?("松手：\(d.window.name) → 第 \(d.zone + 1) 区，结果「\(msg)」，撤销位置 \(Int(d.original.minX)),\(Int(d.original.minY))（查询 \(q) 次）")
            self.status?(msg)
            let moved = SplitController.shared.operationVersion != operation
            SplitHUD.show(msg, undoable: moved)
            guard moved else { return }
            // 有的应用（如微信）松手后会自己再调一次窗口位置，把刚放好的位置盖掉：稍后复查，偏了就再放一次
            let placedOperation = SplitController.shared.operationVersion
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, self.sequence == sequence, self.running,
                      SplitController.shared.operationVersion == placedOperation,
                      SplitController.shared.isCurrentDrop(d),
                      WindowDragGesture.needsRetry(target: d.target, actual: self.source.frame(of: d.window.handle)) else { return }
                let again = SplitController.shared.replaceDragged(d)
                let updated = again ? SplitController.shared.dragSuccess(d) : "窗口未完全填满分区，请检查应用的尺寸限制。"
                if updated != msg {
                    self.status?(updated)
                    SplitHUD.show(updated, undoable: true)
                }
                self.log?("复查：\(d.window.name) 的位置被改回，已再放一次（\(again ? "成功" : "仍未到位")）")
            }
        }
    }
}

extension SplitController {
    func isCurrentDrop(_ drop: WindowDragGesture.Drop) -> Bool {
        screens.displays.contains { display in
            guard drop.displayID == nil || display.uuid == drop.displayID,
                  let layout = placementLayout(on: display.uuid), layout.zones.indices.contains(drop.zone) else { return false }
            return SplitLayout.toAX(layout.zones[drop.zone], primaryHeight: layout.primaryHeight) == drop.target
        }
    }
    /// 复查后再放一次：不改撤销位置。返回是否到位
    func replaceDragged(_ d: WindowDragGesture.Drop) -> Bool {
        guard isCurrentDrop(d), driver.trusted(), driver.arm(d.window.handle) != nil else { return false }
        guard let actual = driver.setFocused(d.target) else { return false }
        return !WindowDragGesture.needsRetry(target: d.target, actual: actual)
    }
    func dragSuccess(_ d: WindowDragGesture.Drop) -> String {
        let zone = prefs.layout(for: d.displayID ?? display(for: d.target)?.uuid ?? "").names[safe: d.zone] ?? "第 \(d.zone + 1) 区"
        return "已把 \(d.window.name) 放到\(zone)"
    }

    /// 把拖动中的窗口放进落区；撤销回到拖动前的位置
    func placeDragged(_ d: WindowDragGesture.Drop) -> String {
        guard isCurrentDrop(d) else { return report("屏幕或布局已变化，已取消这次拖放。") }
        guard driver.trusted() else { return "需要先授予“辅助功能”权限" }
        guard let before = driver.arm(d.window.handle) else { return "「\(d.window.name)」的窗口已关闭" }
        let zone = prefs.layout(for: d.displayID ?? display(for: d.target)?.uuid ?? "").names[safe: d.zone] ?? "第 \(d.zone + 1) 区"
        let alreadyThere = SplitLayout.classify(target: d.target, actual: before) == .ok
        let got = alreadyThere ? before : driver.setFocused(d.target)
        if !alreadyThere && got == before { return "「\(d.window.name)」未能调整到\(zone)" }
        let o = SplitLayout.classify(target: d.target, actual: got)
        if let got, got != d.original {
            rememberUndo(frame: d.original, target: SplitTarget(pid: d.window.pid, name: d.window.name), window: d.window.handle)
        }
        switch o {
        case .ok: return dragSuccess(d)
        case .sizeLimited: return "「\(d.window.name)」已移到\(zone)，尺寸受限，未完全填满分区。"
        case .notMovable: return "「\(d.window.name)」未能到达\(zone)。"
        }
    }
}
