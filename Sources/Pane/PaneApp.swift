import AppKit
import SwiftUI
import ApplicationServices

@main enum PaneApp {
    static var delegate: AppDelegate?
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版" }
    static func main() {
        let app = NSApplication.shared
        if CommandLine.arguments.contains("--status") {
            let screens = SystemScreens()
            let prefs = SplitPrefs(PanePreferences.defaults)
            let values: [String: Any] = [
                "version": version, "accessibilityTrusted": AXIsProcessTrusted(),
                "displays": screens.displays.map { ["id": $0.uuid, "name": $0.name, "zones": prefs.zones($0.uuid, in: $0.visible)?.count ?? 0] as [String: Any] }
            ]
            if let data = try? JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys]), let text = String(data: data, encoding: .utf8) { print(text) }
            return
        }
        let owner = AppDelegate(); delegate = owner; app.delegate = owner
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var model: AppModel!
    private var window: NSWindow?
    private var panel: KeyPanel?
    private var quickSession: QuickPanelSession?
    private var statusItem: NSStatusItem?
    private var keyMonitor: Any?
    private var hotkeyObserver: NSObjectProtocol?
    private var hotkey: GlobalHotkey?
    private var isPreview = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        isPreview = args.contains("--snapshot") || args.contains("--smoke")
        NSApp.setActivationPolicy(.regular)
        L.forceEnglish = false
        // Bound any unresponsive app's AX request to avoid the default multi-second wait.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.3)
        let defaults = isPreview ? UserDefaults(suiteName: "com.yost.pane.preview.\(getpid())")! : PanePreferences.defaults
        model = AppModel(defaults: defaults, previewOnly: isPreview)
        buildMenu()
        if !isPreview {
            statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            statusItem?.button?.image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: "分寸")
            statusItem?.button?.target = self; statusItem?.button?.action = #selector(togglePanel)
            hotkey = GlobalHotkey()
            hotkey?.perform = { [weak self] in self?.toggleQuickPanel(anchorToMenu: false) }
            registerHotkey()
            hotkeyObserver = NotificationCenter.default.addObserver(forName: .paneHotkeyChanged, object: nil, queue: .main) { [weak self] _ in self?.registerHotkey() }
            let monitor = StackMonitor.shared
            monitor.onChange = { [weak self] stacks in self?.model.stacks = stacks }
            model.showStack = { monitor.preview($0) }
            model.selectStackWindow = { monitor.select($0, in: $1) }
            model.onStackChange = { [weak self] in
                guard let model = self?.model, model.stackRailEnabled, model.trusted else { monitor.stop(); return }
                if monitor.started { monitor.schedule() } else { monitor.start() }
            }
            model.onStackChange?()
            SplitHUD.undoAction = { [weak self] in self?.model.undoMove() }
            DragZones.shared.status = { [weak self] message in self?.model.dragStatus = message }
            model.onDragChange = { value in if value { DragZones.shared.start() } else { DragZones.shared.stop() } }
            if model.dragEnabled { DragZones.shared.start() }
            SplitHUD.notify = { [weak self] text in self?.model.notice = text }
        }
        showMain()
        if let index = args.firstIndex(of: "--snapshot"), args.indices.contains(index + 1) {
            let directory = args[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { self.snapshot(directory: directory) }
        } else if args.contains("--smoke") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                print("Pane smoke: window=\(self.window?.isVisible == true), displays=\(self.model.displays.count), zones=\(self.model.names.count)")
                defaults.removePersistentDomain(forName: "com.yost.pane.preview.\(getpid())")
                NSApp.terminate(nil)
            }
        }
    }

    private func buildMenu() {
        let menu = NSMenu()
        let appItem = NSMenuItem(); menu.addItem(appItem)
        let app = NSMenu(title: "分寸"); appItem.submenu = app
        app.addItem(withTitle: "关于分寸", action: #selector(about), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "设置…", action: #selector(settings), keyEquivalent: ",")
        app.addItem(withTitle: "隐藏分寸", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
        app.addItem(withTitle: "退出分寸", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let editItem = NSMenuItem(); menu.addItem(editItem)
        let edit = NSMenu(title: "编辑"); editItem.submenu = edit
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let windowItem = NSMenuItem(); menu.addItem(windowItem)
        let windows = NSMenu(title: "窗口"); windowItem.submenu = windows
        windows.addItem(withTitle: "编辑布局", action: #selector(openMain), keyEquivalent: "0")
        let quick = windows.addItem(withTitle: "快捷归位…", action: #selector(openQuickPanel), keyEquivalent: "p")
        quick.keyEquivalentModifierMask = [.command, .option]; quick.target = self
        windows.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        for item in app.items where item.action == #selector(settings) || item.action == #selector(about) { item.target = self }
        windows.items.first?.target = self
        NSApp.mainMenu = menu; NSApp.windowsMenu = windows
    }

    @objc private func openMain() { showMain() }
    @objc private func openQuickPanel() { toggleQuickPanel(anchorToMenu: false) }
    @objc private func settings() { model.tab = .settings; showMain() }
    @objc private func about() { NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "分寸", .applicationVersion: PaneApp.version]) }

    private func showMain() {
        hidePanel()
        model.refreshTarget(capture: true)
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "分寸"; w.titlebarAppearsTransparent = true; w.isReleasedWhenClosed = false
            w.contentMinSize = NSSize(width: 920, height: 660); w.delegate = self
            w.contentView = NSHostingView(rootView: WorkspaceView(model: model)); w.center(); window = w
            if !isPreview { w.setFrameAutosaveName("PaneWorkspace") }
        }
        window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func togglePanel() { toggleQuickPanel(anchorToMenu: true) }

    private func toggleQuickPanel(anchorToMenu: Bool) {
        if panel?.isVisible == true { hidePanel(); return }
        model.refreshDisplays()
        let session = QuickPanelSession(controller: model.controller, fallbackDisplayID: model.displayID,
                                        pendingDisplays: Set(model.drafts.keys))
        quickSession = session
        let view = NSHostingView(rootView: QuickPanelView(model: model, session: session,
            apply: { [weak self] index in self?.applyQuick(index) },
            close: { [weak self] in self?.hidePanel() },
            edit: { [weak self] in
                guard let self else { return }
                self.model.tab = .layout
                if self.model.displays.contains(where: { $0.uuid == session.displayID }) {
                    self.model.selectDisplay(session.displayID)
                }
                self.showMain()
            }))
        let size = view.fittingSize
        var style: NSWindow.StyleMask = [.titled, .fullSizeContentView]
        // An in-app menu command already owns focus. Reserve nonactivating behavior for other apps.
        if !NSApp.isActive { style.insert(.nonactivatingPanel) }
        let p = KeyPanel(contentRect: .zero, styleMask: style, backing: .buffered, defer: false)
        p.title = "快捷归位"
        p.titleVisibility = .hidden; p.titlebarAppearsTransparent = true; p.standardWindowButton(.closeButton)?.isHidden = true
        p.level = .floating; p.isReleasedWhenClosed = false; p.delegate = self
        p.collectionBehavior = [.moveToActiveSpace, .transient]; p.contentView = view
        let pointer = NSEvent.mouseLocation
        let menuButton = anchorToMenu ? statusItem?.button : nil
        let buttonRect = menuButton.flatMap { button in button.window?.convertToScreen(button.convert(button.bounds, to: nil)) }
        let screen = menuButton?.window?.screen ?? NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        let top = buttonRect?.minY ?? (visible.midY + size.height / 2)
        let x = min(max(visible.minX + 12, (buttonRect?.midX ?? visible.midX) - size.width / 2), visible.maxX - size.width - 12)
        p.setFrame(NSRect(x: x, y: max(visible.minY + 12, min(visible.maxY, top) - size.height - 8), width: size.width, height: size.height), display: true)
        panel = p; p.makeKeyAndOrderFront(nil)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel, let session = self.quickSession,
                  let key = QuickPanelKey(code: event.keyCode, characters: event.charactersIgnoringModifiers,
                                          modifiers: event.modifierFlags, repeating: event.isARepeat) else { return event }
            switch key {
            case .cancel: self.hidePanel()
            case .offset(let offset): session.step(offset)
            case .apply: self.applyQuick(session.selection)
            case .zone(let index): self.applyQuick(index)
            }
            return nil
        }
    }

    private func applyQuick(_ index: Int) {
        guard let outcome = quickSession?.apply(index) else { return }
        model.notice = outcome.message
        if outcome.reachedZone {
            hidePanel()
            SplitHUD.show(outcome.message, undoable: model.controller.lastMoveVersion == model.controller.operationVersion)
        }
    }

    private func hidePanel() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        quickSession = nil
        let closing = panel
        panel = nil
        closing?.orderOut(nil)
    }
    func windowDidResignKey(_ notification: Notification) { if (notification.object as? NSWindow) === panel { hidePanel() } }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showMain(); return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        hidePanel(); DragZones.shared.stop(); StackMonitor.shared.stop()
        if let hotkeyObserver { NotificationCenter.default.removeObserver(hotkeyObserver) }
    }

    private func registerHotkey() {
        let choice = HotkeyChoice(rawValue: model.defaults.string(forKey: "hotkey") ?? "controlOptionSpace") ?? .controlOptionSpace
        model.hotkeyNotice = hotkey?.register(choice) == false ? "快捷键被其他应用占用，请换一个组合。菜单栏入口仍可使用。" : ""
    }

    private func snapshot(directory: String) {
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        do { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) } catch { print(error); NSApp.terminate(nil); return }
        let cases: [(WorkspaceTab, String)] = [(.layout, "layout"), (.modes, "modes"), (.modes, "modes-preview"), (.rules, "rules"), (.settings, "settings"), (.layout, "layout-minimum"), (.layout, "layout-reference")]
        func next(_ index: Int) {
            guard index < cases.count * 2 else {
                model.defaults.removePersistentDomain(forName: "com.yost.pane.preview.\(getpid())")
                print("Saved \(cases.count * 2) snapshots to \(directory)"); NSApp.terminate(nil); return
            }
            let dark = index >= cases.count
            let item = cases[index % cases.count]
            self.window?.contentMinSize = NSSize(width: 920, height: 660)
            self.window?.setContentSize(item.1 == "layout-minimum" ? NSSize(width: 920, height: 660) : NSSize(width: 1080, height: 760))
            if item.0 == .layout { self.model.preset(LayoutPreset.all[item.1 == "layout-reference" ? 3 : 2]) }
            self.model.notice = ""
            self.model.modePreview = item.1 == "modes-preview" ? self.snapshotModePreview() : nil
            self.model.modes = self.model.modePreview.map { [$0.layout] } ?? []
            window?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            model.tab = item.0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                if let view = self.window?.contentView {
                    view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
                    if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                        view.cacheDisplay(in: view.bounds, to: bitmap)
                        if let data = bitmap.representation(using: .png, properties: [:]) {
                            try? data.write(to: url.appendingPathComponent("\(item.1)-\(dark ? "dark" : "light").png"))
                        }
                    }
                }
                next(index + 1)
            }
        }
        next(0)
    }

    private func snapshotModePreview() -> WorkRestorePreview? {
        guard let display = model.displays.first else { return nil }
        let height = model.controller.screens.primaryHeight
        let area = WorkPlanner.axVisible(display, primaryHeight: height)
        let samples = [("Writer", "产品文档", display.uuid, 0.05),
                       ("Reader", "竞品资料", display.uuid, 0.53),
                       ("Notes", "会议笔记", display.uuid, 0.05),
                       ("Terminal", "开发日志", "preview-disconnected", 0.53)]
        let slots = samples.map { app, title, uuid, x in
            WorkSlot(appKey: app, appName: app, title: title, displayUUID: uuid,
                     displayName: uuid == display.uuid ? display.name : "外接显示器",
                     relX: area.width * x, relY: area.height * 0.08, width: area.width * 0.42, height: area.height * 0.7)
        }
        let layout = WorkLayout(id: UUID(), name: "写作与查资料", savedAt: Date(), displays: [], windows: slots)
        let live: [LiveWindow] = slots.prefix(2).enumerated().map { index, slot in
            LiveWindow(id: UInt32(index + 1), pid: 0, appKey: slot.appKey, appName: slot.appName, title: slot.title,
                       frame: CGRect(x: area.minX, y: area.minY, width: slot.width, height: slot.height), displayUUID: display.uuid)
        }
        let plan = WorkPlanner.plan(layout: layout, displays: model.displays, primaryHeight: height, live: live)
        return WorkRestorePreview(layout: layout, plan: plan, excluded: [1])
    }
}
