import AppKit

let output = CommandLine.arguments[1]
let image = NSImage(size: NSSize(width: 1024, height: 1024))
image.lockFocus()
NSColor(srgbRed: 0.95, green: 0.95, blue: 0.93, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 50, y: 50, width: 924, height: 924), xRadius: 206, yRadius: 206).fill()
for (rect, alpha) in [(NSRect(x: 196, y: 220, width: 220, height: 584), 0.30),
                      (NSRect(x: 452, y: 466, width: 376, height: 338), 1.0),
                      (NSRect(x: 452, y: 220, width: 376, height: 210), 0.65)] {
    NSColor(srgbRed: 0.12, green: 0.43, blue: 0.37, alpha: alpha).setFill()
    NSBezierPath(roundedRect: rect, xRadius: 40, yRadius: 40).fill()
}
image.unlockFocus()
let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
