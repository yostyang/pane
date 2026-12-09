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
              let sizeValue = AXValueCreate(.cgSize, &size),
              let before = frame(of: window) else { return nil }

        // A large window may not move to a smaller screen at its old size.
        // The first resize may in turn be constrained by the original screen.
        if !sameSize(before.size, size) { write(sizeValue, attribute: kAXSizeAttribute, to: window) }
        write(pointValue, attribute: kAXPositionAttribute, to: window)
        guard let placed = frame(of: window) else { return nil }
        if sameSize(placed.size, size) && near(placed.origin.x, position.x) && near(placed.origin.y, position.y) {
            return placed
        }
        if !sameSize(placed.size, size) { write(sizeValue, attribute: kAXSizeAttribute, to: window) }
        write(pointValue, attribute: kAXPositionAttribute, to: window)
        return frame(of: window)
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
