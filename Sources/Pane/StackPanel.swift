// Vertical, non-activating stack switcher adapted from MacOptimizer's ZoneTabBar.
import AppKit
import SwiftUI

struct StackRailView: View {
    let stack: ZoneStack
    let height: CGFloat
    let select: (UInt32) -> Void

    var body: some View {
        Group {
            if ZoneRailLayout.contentHeight(tabCount: stack.tabs.count) > height {
                ScrollView(.vertical, showsIndicators: false) { icons }
            } else { icons }
        }
        .frame(width: ZoneRailLayout.width, height: height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Palette.border))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(stack.zoneName + "叠放窗口")
        .accessibilityIdentifier("stack.rail." + stack.id)
    }

    private var icons: some View {
        VStack(spacing: ZoneRailLayout.iconSpacing) {
            ForEach(stack.tabs) { tab in
                StackIconButton(tab: tab, stack: stack, select: select)
            }
        }.padding(ZoneRailLayout.edgeInset)
    }
}

struct StackIconButton: View {
    let tab: ZoneTab
    let stack: ZoneStack
    let select: (UInt32) -> Void

    private var icon: NSImage? {
        if tab.pid > 0 { return NSRunningApplication(processIdentifier: tab.pid)?.icon }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: tab.appKey)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    var body: some View {
        let selected = tab.windowID == stack.selectedID
        let siblings = stack.tabs.filter { $0.appKey == tab.appKey }
        let index = (siblings.firstIndex(of: tab) ?? 0) + 1
        let label = tab.label(en: false) + (siblings.count > 1 ? " · \(index)" : "")
        Button { select(tab.windowID) } label: {
            Image(nsImage: icon
                  ?? NSImage(named: NSImage.applicationIconName) ?? NSImage())
                .resizable().frame(width: ZoneRailLayout.icon, height: ZoneRailLayout.icon)
                .frame(width: ZoneRailLayout.hit, height: ZoneRailLayout.hit)
                .background(selected ? Palette.accent.opacity(0.20) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                .overlay(alignment: .leading) {
                    if selected { Capsule().fill(Palette.accent).frame(width: 3, height: 14) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if siblings.count > 1 {
                        Text("\(index)").font(.system(size: 10, weight: .bold)).monospacedDigit()
                            .foregroundStyle(.white).frame(minWidth: 15, minHeight: 15).background(Palette.button, in: Capsule())
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("stack.window.\(tab.windowID)")
    }
}

private final class RailHostingView: NSHostingView<StackRailView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class StackPanel {
    private var panel: NSPanel?

    func hide() { panel?.orderOut(nil); panel = nil }

    func show(_ stack: ZoneStack, select: @escaping (UInt32) -> Void) {
        let rail = ZoneRailLayout.rail(in: stack.rect, tabCount: stack.tabs.count)
        guard rail.height >= ZoneRailLayout.hit, rail.width >= ZoneRailLayout.hit else { hide(); return }
        let frame = SplitLayout.fromAX(rail, primaryHeight: SplitController.shared.screens.primaryHeight)
        let view = StackRailView(stack: stack, height: rail.height, select: select)
        if let panel, let host = panel.contentView as? RailHostingView {
            host.rootView = view
            panel.setFrame(frame, display: true)
            return
        }
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.title = "分寸 · 叠放切换条"
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.transient, .ignoresCycle]
        let host = RailHostingView(rootView: view)
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]
        p.contentView = host
        panel = p
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        p.alphaValue = animate ? 0 : 1
        p.setFrame(animate ? frame.offsetBy(dx: -8, dy: 0) : frame, display: true)
        p.orderFrontRegardless()
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.13
                p.animator().alphaValue = 1
                p.animator().setFrame(frame, display: true)
            }
        }
    }
}
