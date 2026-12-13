// Adapted from yostyang/mac-optimizer, Split/ZoneOccupancy.swift and ZoneRail.swift.
import Foundation

struct ZoneTile: Equatable {
    var displayUUID: String
    var index: Int
    var name: String
    var rect: CGRect   // AX
}

enum ZoneTiles {
    /// 每块已启用分区的屏幕一份格子。没有布局的屏幕不产生格子，避免把随便重叠的窗口当成叠放。
    static func current(displays: [SplitDisplay], prefs: SplitPrefs, primaryHeight: CGFloat) -> [ZoneTile] {
        var out: [ZoneTile] = []
        for display in displays {
            guard let weights = prefs.weights(display.uuid),
                  let zones = prefs.zones(display.uuid, in: display.visible) else { continue }
            let names = SplitNames.names(columns: SplitNames.columns(weights: weights), rows: prefs.rowPercents(display.uuid))
            guard names.count == zones.count else { continue }
            for index in zones.indices {
                out.append(ZoneTile(displayUUID: display.uuid, index: index, name: names[index],
                                    rect: SplitLayout.toAX(zones[index], primaryHeight: primaryHeight)))
            }
        }
        return out
    }
}

enum ZoneOccupancy {
    /// 窗口面积和格子面积都要有这么大的比例落在交集里。低于这个比例只算擦到边上。
    static let minimumCover: CGFloat = 0.75

    static func tile(for frame: CGRect, displayUUID: String, in tiles: [ZoneTile]) -> ZoneTile? {
        guard frame.width > 40, frame.height > 40 else { return nil }
        let windowArea = frame.width * frame.height
        guard windowArea > 1 else { return nil }
        var best: (ZoneTile, CGFloat)?
        for tile in tiles where tile.displayUUID == displayUUID {
            let inter = frame.intersection(tile.rect)
            guard !inter.isNull, inter.width > 0, inter.height > 0 else { continue }
            let tileArea = tile.rect.width * tile.rect.height
            guard tileArea > 1 else { continue }
            let shared = inter.width * inter.height
            let coverWindow = shared / windowArea
            let coverTile = shared / tileArea
            guard coverWindow >= minimumCover, coverTile >= minimumCover else { continue }
            let score = min(coverWindow, coverTile)
            if best == nil || score > best!.1 { best = (tile, score) }
        }
        return best?.0
    }

    /// 窗口中心落在哪块屏幕，就只用那块屏幕的格子。列表顺序是从前到后，第一扇当作当前最前面的。
    static func stacks(windows: [LiveWindow], displays: [SplitDisplay], tiles: [ZoneTile], primaryHeight: CGFloat) -> [ZoneStack] {
        struct Group { var tile: ZoneTile; var windows: [LiveWindow] }
        var groups: [String: Group] = [:]
        var order: [String] = []
        var seen = Set<UInt32>()
        for window in windows where window.canMove && seen.insert(window.id).inserted {
            let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
            guard let display = displays.first(where: { SplitLayout.toAX($0.visible, primaryHeight: primaryHeight).contains(center) }),
                  let tile = tile(for: window.frame, displayUUID: display.uuid, in: tiles) else { continue }
            let key = tile.displayUUID + "#" + String(tile.index)
            if var group = groups[key] {
                group.windows.append(window)
                groups[key] = group
            } else {
                order.append(key)
                groups[key] = Group(tile: tile, windows: [window])
            }
        }
        var out: [ZoneStack] = []
        for key in order {
            guard let group = groups[key], group.windows.count >= 2 else { continue }
            let tabs = group.windows.map { window in
                ZoneTab(windowID: window.id, appKey: window.appKey, app: window.appName, title: window.title,
                        role: window.title.isEmpty ? .front : .title(window.title), pid: window.pid)
            }
            guard let selected = tabs.first?.windowID else { continue }
            out.append(ZoneStack(displayUUID: group.tile.displayUUID, zoneIndex: group.tile.index, zoneName: group.tile.name,
                                  rect: group.tile.rect, tabs: tabs, selectedID: selected))
        }
        return out
    }
}

enum ZoneRailLayout {
    static let icon: CGFloat = 24
    static let hit: CGFloat = 36
    static let width: CGFloat = 44
    /// 左上角红黄绿按钮大约占标题栏这一截。居中的图标条若压到它，就只下移到刚好避开。
    static let trafficWidth: CGFloat = 78
    static let trafficHeight: CGFloat = 32
    /// 程序坞藏在左边时，最左一格的热区再往里让，避免和屏幕边缘抢指针。热区本身仍然够宽。
    static let dockClearance: CGFloat = 16
    /// 铺满格子的整条左缘，大约一枚图标那么宽，快速划过也不会漏掉。
    static let hotThickness: CGFloat = 44
    /// 第一次进入就出现。藏起来仍稍等，避免指针刚离开就闪掉。
    static let hideDelay: TimeInterval = 0.45
    static let edgeInset: CGFloat = 4
    static let iconSpacing: CGFloat = 4

    static func trafficLights(in zone: CGRect) -> CGRect {
        CGRect(x: zone.minX, y: zone.minY, width: min(trafficWidth, zone.width), height: min(trafficHeight, zone.height))
    }

    /// 图标条本身的高度：只包住图标，不拉满整条边。只跟窗口个数有关，跟谁在前面无关。
    static func contentHeight(tabCount: Int) -> CGFloat {
        let n = CGFloat(max(1, tabCount))
        return edgeInset * 2 + n * hit + max(0, n - 1) * iconSpacing
    }

    /// 竖条贴在区的左缘，并在格子里垂直居中。若会盖住红黄绿按钮，就下移到刚好避开，然后停在那里。
    /// 坐标与分区矩形相同（AX：y 向下）。
    static func rail(in zone: CGRect, tabCount: Int = 2) -> CGRect {
        let natural = contentHeight(tabCount: tabCount)
        let bottom = zone.maxY - edgeInset
        let top = trafficLights(in: zone).maxY
        let h = min(natural, max(0, bottom - top))
        let y = max(top, min(zone.midY - h / 2, bottom - h))
        let w = min(width, max(0, zone.width - edgeInset * 2))
        return CGRect(x: zone.minX + edgeInset, y: y, width: w, height: max(0, h))
    }

    static func isLeftmost(_ zone: CGRect, among tiles: [ZoneTile], displayUUID: String) -> Bool {
        !tiles.contains { $0.displayUUID == displayUUID && $0.rect.minX < zone.minX - 1 }
    }

    static func hotEdge(in zone: CGRect, leftmost: Bool, dockAutoHidesOnLeft: Bool) -> CGRect {
        let inset: CGFloat = (leftmost && dockAutoHidesOnLeft) ? dockClearance : 0
        return CGRect(x: zone.minX + inset, y: zone.minY, width: hotThickness, height: zone.height)
    }
}

enum ZoneRailOrder {
    /// 已有的图标保持原来的位置，新窗口加在末尾。不用窗口的前后关系重排。
    static func merge(previous: [ZoneTab], fresh: [ZoneTab]) -> [ZoneTab] {
        var byID = Dictionary(uniqueKeysWithValues: fresh.map { ($0.windowID, $0) })
        var out: [ZoneTab] = []
        for old in previous {
            if let tab = byID.removeValue(forKey: old.windowID) { out.append(tab) }
        }
        for tab in fresh where byID[tab.windowID] != nil {
            out.append(tab)
            byID[tab.windowID] = nil
        }
        return out
    }
}

enum ZoneRailHover {
    /// 从区外划到区内、采样点本身没落在热区里，也算第一次经过。离开时终点在外面则不算还停在热区上。
    static func crosses(_ rect: CGRect, from a: CGPoint, to b: CGPoint) -> Bool {
        if rect.contains(a) || rect.contains(b) { return true }
        let corners = [
            (CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY)),
            (CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY)),
            (CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)),
            (CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.minY)),
        ]
        return corners.contains { segmentsCross(a, b, $0.0, $0.1) }
    }

    private static func segmentsCross(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> Bool {
        func cross(_ p: CGPoint, _ q: CGPoint, _ r: CGPoint) -> CGFloat {
            (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
        }
        let c1 = cross(a, b, c), c2 = cross(a, b, d), c3 = cross(c, d, a), c4 = cross(c, d, b)
        return c1 * c2 < 0 && c3 * c4 < 0
    }

    static func hit(_ point: CGPoint, from previous: CGPoint? = nil, stacks: [ZoneStack], tiles: [ZoneTile], dockAutoHidesOnLeft: Bool, shownID: String?) -> String? {
        for stack in stacks where stack.tabs.count >= 2 {
            let leftmost = ZoneRailLayout.isLeftmost(stack.rect, among: tiles, displayUUID: stack.displayUUID)
            let hot = ZoneRailLayout.hotEdge(in: stack.rect, leftmost: leftmost, dockAutoHidesOnLeft: dockAutoHidesOnLeft)
            let rail = ZoneRailLayout.rail(in: stack.rect, tabCount: stack.tabs.count)
            guard rail.height >= ZoneRailLayout.hit, rail.width >= ZoneRailLayout.hit else { continue }
            if hot.contains(point) || (shownID == stack.id && rail.contains(point)) { return stack.id }
            if let previous, stack.rect.contains(point), previous.x < hot.minX, crosses(hot, from: previous, to: point) { return stack.id }
        }
        return nil
    }
}

extension ZoneStack {
    func keepingOrder(from previous: [ZoneStack]) -> ZoneStack {
        guard let old = previous.first(where: { $0.id == id && $0.rect == rect }) else { return self }
        var result = self
        result.tabs = ZoneRailOrder.merge(previous: old.tabs, fresh: tabs)
        return result
    }

    func currentTab(_ id: UInt32, in updated: [ZoneStack]) -> ZoneTab? {
        guard let old = tabs.first(where: { $0.windowID == id }),
              let stack = updated.first(where: { $0.id == self.id && $0.rect == rect }) else { return nil }
        return stack.tabs.first { $0.windowID == id && $0.pid == old.pid && $0.appKey == old.appKey }
    }
}
