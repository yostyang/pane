import ApplicationServices
import Foundation
import CoreGraphics

enum WindowSafety {
    static func frame(of window: AXUIElement) -> CGRect? {
        var position: CFTypeRef?
        var size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size) == .success,
              let position, CFGetTypeID(position) == AXValueGetTypeID(),
              let size, CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: origin, size: dimensions)
    }

    static func place(_ target: CGRect, on window: AXUIElement) -> CGRect? {
        guard target.minX.isFinite, target.minY.isFinite,
              target.width.isFinite, target.height.isFinite,
              target.width > 0, target.height > 0 else { return nil }
        var position = target.origin
        var size = target.size
        guard let pointValue = AXValueCreate(.cgPoint, &position),
              let sizeValue = AXValueCreate(.cgSize, &size) else { return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success else { return nil }
        return place(target, read: { frame(of: window) }, resize: {
            write(sizeValue, attribute: kAXSizeAttribute, to: window)
        }, move: {
            write(pointValue, attribute: kAXPositionAttribute, to: window)
        }, wait: { Thread.sleep(forTimeInterval: 0.018) }, displayed: { visible($0, pid: pid) })
    }

    // AX can report the requested rectangle before the window server presents it.
    // Use the on-screen bounds only to decide whether the fast path is safe.
    // Never select a target from this list: all writes use the original AX handle.
    private static func visible(_ frame: CGRect, pid: pid_t) -> Bool {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return false }
        return windows.contains { entry in
            guard (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (entry[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let actual = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
            return near(actual.minX, frame.minX) && near(actual.minY, frame.minY) && sameSize(actual.size, frame.size)
        }
    }

    // An AX write may return while AppKit is still animating the previous frame.
    // A second write at that point can cancel the first one. Synchronous apps
    // take the immediate path. Stop polling on a stable constraint or timeout.
    static func place(_ target: CGRect, read: () -> CGRect?, resize: () -> Void,
                      move: () -> Void, wait: () -> Void, displayed: (CGRect) -> Bool = { _ in true }) -> CGRect? {
        func atOrigin(_ frame: CGRect) -> Bool {
            near(frame.minX, target.minX) && near(frame.minY, target.minY)
        }
        func settled(_ matches: (CGRect) -> Bool) -> CGRect? {
            guard var previous = read() else { return nil }
            if matches(previous) && displayed(previous) { return previous }
            // AppKit may keep returning identical AX values throughout its
            // quarter-second animation. Four equal reads are not a completion signal.
            let start = ProcessInfo.processInfo.systemUptime
            for sample in 1...26 {
                wait()
                guard let next = read() else { return nil }
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                if matches(next) && (sample % 3 == 0 || !matches(previous)) && displayed(next) { return next }
                if (elapsed >= 0.34 && next == previous) || elapsed >= 0.5 { return next }
                previous = next
            }
            return previous
        }
        guard var current = read() else { return nil }
        // Move into the destination screen before growing. If the old window
        // is too large, correct its origin once it fits the new screen.
        for _ in 0..<2 {
            if !atOrigin(current) {
                move()
                guard let actual = settled(atOrigin) else { return nil }
                current = actual
            }
            if !sameSize(current.size, target.size) {
                resize()
                guard let actual = settled({ sameSize($0.size, target.size) }) else { return nil }
                current = actual
            }
            if atOrigin(current) && sameSize(current.size, target.size) { break }
        }
        return current
    }

    private static func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= 2 }
    private static func sameSize(_ a: CGSize, _ b: CGSize) -> Bool {
        near(a.width, b.width) && near(a.height, b.height)
    }

    private static func write(_ value: AXValue, attribute: String, to window: AXUIElement) {
        let status = AXUIElementSetAttributeValue(window, attribute as CFString, value)
        if status != .success { NSLog("Pane AX %@ write failed: %d", attribute, status.rawValue) }
    }
    static func eligible(_ window: AXUIElement) -> Bool {
        for key in ["AXFullScreen", kAXMinimizedAttribute as String] {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(window, key as CFString, &value) == .success, (value as? Bool) == true { return false }
        }
        return true
    }
}
