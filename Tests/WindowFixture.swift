// Manual integration fixture: creates only its own disposable windows.
// Build separately; never included in the Pane application.
import AppKit

final class Fixture: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var windows: [NSWindow] = []
    // Launch Services may start the fixture without arguments during a manual drag test.
    let output = CommandLine.arguments.dropFirst().first(where: { $0.hasPrefix("/") })
        ?? FileManager.default.temporaryDirectory.appendingPathComponent("pane-fixture-\(getpid()).json").path
    func applicationDidFinishLaunching(_ notification: Notification) {
        let screen = NSScreen.screens.first?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        for (index, title) in ["Pane QA · Window A", "Pane QA · Window B"].enumerated() {
            let frame = NSRect(x: screen.minX + 120 + CGFloat(index) * 700, y: screen.minY + 140, width: 640, height: 420)
            let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = title; window.delegate = self; window.isReleasedWhenClosed = false
            let label = NSTextField(labelWithString: title + "\n\n分寸独立测试窗口，关闭不会影响任何文档。")
            label.font = .systemFont(ofSize: 18); label.frame = NSRect(x: 30, y: 160, width: 560, height: 120)
            window.contentView?.addSubview(label); windows.append(window); window.orderFront(nil)
        }
        windows.first?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); write()
        DispatchQueue.main.asyncAfter(deadline: .now() + 600) { NSApp.terminate(nil) }
    }
    func windowDidBecomeMain(_ notification: Notification) { write() }
    func windowDidResignMain(_ notification: Notification) { write() }
    func applicationDidBecomeActive(_ notification: Notification) { write() }
    func applicationDidResignActive(_ notification: Notification) { write() }
    func windowDidMove(_ notification: Notification) { write() }
    func windowDidResize(_ notification: Notification) { write() }
    func write() {
        let list = windows.map { window -> [String: Any] in
            let r = window.frame
            return ["main": window.isMainWindow, "title": window.title, "id": window.windowNumber, "x": r.minX, "y": r.minY, "width": r.width, "height": r.height]
        }
        if let data = try? JSONSerialization.data(withJSONObject: ["pid": getpid(), "active": NSApp.isActive, "windows": list], options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: output), options: .atomic)
        }
    }
}
let app = NSApplication.shared
let delegate = Fixture(); app.delegate = delegate; app.setActivationPolicy(.regular); app.run()
