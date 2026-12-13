// Extracted from yostyang/mac-optimizer @ a4e7fbb (2.19.4). See docs/EXTRACTION.md.
import AppKit
import SwiftUI
import ApplicationServices

// MARK: - 2.6 桌面分区：纯逻辑
enum SplitTemplate: String, CaseIterable, Identifiable {
    case threeCol = "121", halves = "11", twoThirds = "21"
    var id: String { rawValue }
    var title: String { switch self { case .threeCol: return "1:2:1 三栏"; case .halves: return "左右平分"; case .twoThirds: return "2/3 + 1/3" } }
    var weights: [CGFloat] { switch self { case .threeCol: return [1, 2, 1]; case .halves: return [1, 1]; case .twoThirds: return [2, 1] } }
}
enum SplitZone: Int { case left = 0, center = 1, right = 2
    var title: String { ["左区", "中区", "右区"][rawValue] }
}

enum SplitLayout {
    static let gap: CGFloat = 8
    /// 在 visibleFrame（任意坐标系）内按权重切分，外边与区间都留 gap
    static func rects(_ t: SplitTemplate, in r: CGRect, gap g: CGFloat = gap) -> [CGRect] { rects(weights: t.weights, in: r, gap: g) }
    static func rects(weights w: [CGFloat], in r: CGRect, gap g: CGFloat = gap) -> [CGRect] {
        let n = CGFloat(w.count)
        let avail = r.width - g * (n + 1); let total = w.reduce(0, +)
        var x = r.minX + g; var out: [CGRect] = []
        for (i, wi) in w.enumerated() {
            var width = (avail * wi / total).rounded(.down)
            if i == w.count - 1 { width = r.maxX - g - x }
            out.append(CGRect(x: x, y: r.minY + g, width: width, height: r.height - 2 * g))
            x += width + g
        }
        return out
    }
    /// 每栏可再上下平分（rows[i] 为 1 或 2）；区的顺序是从左到右、每栏内从上到下。r 为 AppKit 坐标（y 向上）
    static func rects(weights w: [CGFloat], rows: [Int], in r: CGRect, gap g: CGFloat = gap, flipped: Bool = false) -> [CGRect] {
        rects(weights: w, in: r, gap: g).enumerated().flatMap { i, col -> [CGRect] in
            guard rows.indices.contains(i), rows[i] == 2 else { return [col] }
            let h = ((col.height - g) / 2).rounded(.down)
            let upper = CGRect(x: col.minX, y: col.maxY - h, width: col.width, height: h)
            let lower = CGRect(x: col.minX, y: col.minY, width: col.width, height: col.height - g - h)
            return flipped ? [lower, upper] : [upper, lower]   // flipped：y 向下的坐标系里 minY 才是上面
        }
    }
    /// 2.16：每栏按 [上, 下] 百分比拆分（空 = 不拆分）；50 / 50 时与上面的平分结果一致
    static func rects(weights w: [CGFloat], rowPercents rp: [[Int]], in r: CGRect, gap g: CGFloat = gap, flipped: Bool = false) -> [CGRect] {
        rects(weights: w, in: r, gap: g).enumerated().flatMap { i, col -> [CGRect] in
            guard rp.indices.contains(i), rp[i].count == 2, rp[i][0] + rp[i][1] > 0 else { return [col] }
            let avail = col.height - g
            let top = (avail * CGFloat(rp[i][0]) / CGFloat(rp[i][0] + rp[i][1])).rounded(.down)
            if flipped {   // y 向下：minY 一侧是上面
                return [CGRect(x: col.minX, y: col.minY, width: col.width, height: top),
                        CGRect(x: col.minX, y: col.minY + top + g, width: col.width, height: avail - top)]
            }
            return [CGRect(x: col.minX, y: col.maxY - top, width: col.width, height: top),
                    CGRect(x: col.minX, y: col.minY, width: col.width, height: avail - top)]
        }
    }
    /// 某一栏的第一个区在整个序列里的序号
    static func firstZone(ofColumn c: Int, rows: [Int]) -> Int { rows.prefix(c).reduce(0, +) }
    /// 区 → 矩形；两栏模板里“中区”不存在，右区 = 最后一栏
    static func rect(_ t: SplitTemplate, _ z: SplitZone, in r: CGRect) -> CGRect? {
        let rs = rects(t, in: r)
        switch z { case .left: return rs.first; case .right: return rs.last; case .center: return rs.count == 3 ? rs[1] : nil }
    }
    /// AppKit（左下原点、y 向上，主屏为基准）→ AX（主屏左上原点、y 向下）
    static func toAX(_ r: CGRect, primaryHeight h: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }
    static func fromAX(_ r: CGRect, primaryHeight h: CGFloat) -> CGRect { toAX(r, primaryHeight: h) }

    enum Outcome: String { case ok = "已归位", sizeLimited = "尺寸受应用限制", notMovable = "此窗口不可移动" }
    static func classify(target t: CGRect, actual a: CGRect?, tol: CGFloat = 2) -> Outcome {
        guard let a = a else { return .notMovable }
        let posOK = abs(a.minX - t.minX) <= tol && abs(a.minY - t.minY) <= tol
        let sizeOK = abs(a.width - t.width) <= tol && abs(a.height - t.height) <= tol
        if posOK && sizeOK { return .ok }
        if posOK { return .sizeLimited }
        return .notMovable
    }
}

// MARK: - 显示器
struct SplitDisplay: Equatable { let uuid: String; let name: String; let visible: CGRect; let scale: CGFloat }
protocol SplitScreens { var displays: [SplitDisplay] { get }; var primaryHeight: CGFloat { get } }
struct SystemScreens: SplitScreens {
    var displays: [SplitDisplay] {
        NSScreen.screens.compactMap { s in
            guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  let u = CGDisplayCreateUUIDFromDisplayID(n.uint32Value)?.takeRetainedValue() else { return nil }
            return SplitDisplay(uuid: CFUUIDCreateString(nil, u) as String, name: s.localizedName,
                                visible: s.visibleFrame, scale: s.backingScaleFactor)
        }
    }
    var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }
}

// MARK: - 窗口（可注入，测试用假实现）
struct SplitTarget: Equatable { let pid: pid_t; let name: String }
/// 记录最近一次激活的“非本 App”应用（只观察通知，不轮询）
protocol SplitAppTracker { var lastExternal: SplitTarget? { get }; func reactivate(_ t: SplitTarget) }
final class SystemAppTracker: SplitAppTracker {
    private var lastActive: SplitTarget?
    var lastExternal: SplitTarget? {
        NSWorkspace.shared.frontmostApplication.flatMap(Self.target) ?? lastActive
    }
    private var obs: NSObjectProtocol?
    init() {
        if let a = NSWorkspace.shared.frontmostApplication { note(a) }
        obs = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { self?.note(a) }
        }
    }
    private func note(_ a: NSRunningApplication) {
        if let target = Self.target(a) { lastActive = target }
    }
    private static func target(_ a: NSRunningApplication) -> SplitTarget? {
        guard a.processIdentifier != getpid(), a.activationPolicy == .regular,
              a.bundleIdentifier != PanePreferences.domain else { return nil }
        return SplitTarget(pid: a.processIdentifier, name: a.localizedName ?? "前台应用")
    }
    func reactivate(_ t: SplitTarget) { NSRunningApplication(processIdentifier: t.pid)?.activate(options: []) }
}

protocol SplitWindowDriver {
    func trusted() -> Bool
    func focusedFrame(pid: pid_t) -> CGRect?  // AX 坐标；同时把该窗口设为下一次 setFocused 的对象
    var armedWindow: AnyObject? { get }       // 当前选中的具体窗口（撤销用）
    var armedTitle: String? { get }
    func arm(_ window: AnyObject) -> CGRect?  // 重新选中一个具体窗口；窗口已关闭返回 nil
    func setFocused(_ r: CGRect) -> CGRect? // 返回读回
}
extension SplitWindowDriver {
    var armedTitle: String? { nil }
}
final class AXWindowDriver: SplitWindowDriver {
    private var lastWin: AXUIElement?
    func trusted() -> Bool { AXIsProcessTrusted() }
    private func window(_ pid: pid_t) -> AXUIElement? {
        guard trusted(), pid != getpid() else { return nil }
        let a = AXUIElementCreateApplication(pid)
        for attr in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var v: CFTypeRef?
            if AXUIElementCopyAttributeValue(a, attr as CFString, &v) == .success, let w = v, CFGetTypeID(w) == AXUIElementGetTypeID() {
                let element = w as! AXUIElement
                // An ineligible focused window must not redirect the operation to
                // a different window in the same application.
                return WindowSafety.eligible(element) ? element : nil
            }
        }
        return nil
    }
    private func frame(_ w: AXUIElement) -> CGRect? { WindowSafety.frame(of: w) }
    var armedWindow: AnyObject? { lastWin }
    var armedTitle: String? {
        guard let lastWin else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(lastWin, kAXTitleAttribute as CFString, &value) == .success else { return nil }
        let title = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return title?.isEmpty == false ? title : nil
    }
    func arm(_ window: AnyObject) -> CGRect? {
        guard trusted(), CFGetTypeID(window) == AXUIElementGetTypeID() else { lastWin = nil; return nil }
        let w = window as! AXUIElement
        guard WindowSafety.eligible(w), let f = frame(w) else { lastWin = nil; return nil }
        lastWin = w; return f
    }
    func focusedFrame(pid: pid_t) -> CGRect? { lastWin = nil; guard let w = window(pid) else { return nil }; lastWin = w; return frame(w) }
    func setFocused(_ r: CGRect) -> CGRect? {
        guard let w = lastWin else { return nil }
        lastWin = nil
        if let frame = WindowSafety.frame(of: w) {
            SystemWorkWindows.shared.remember(w, before: frame)
        }
        return WindowSafety.place(r, on: w)
    }
}

// MARK: - 偏好（按显示器 UUID，默认关闭）
struct SplitPrefs {
    let d: UserDefaults
    init(_ d: UserDefaults = .standard) { self.d = d }
    private let key = "split.templates"
    func template(_ uuid: String) -> SplitTemplate? {
        (d.dictionary(forKey: key) as? [String: String])?[uuid].flatMap(SplitTemplate.init(rawValue:))
    }
    func set(_ t: SplitTemplate?, for uuid: String) {
        var m = (d.dictionary(forKey: key) as? [String: String]) ?? [:]
        m[uuid] = t?.rawValue; d.set(m, forKey: key)
        for k in [customKey, legacyCustomKey] {
            var c = (d.dictionary(forKey: k) as? [String: [Int]]) ?? [:]
            if c.removeValue(forKey: uuid) != nil { d.set(c, forKey: k) }
        }
        removeV2(uuid)
    }
    // 自定义比例：每块屏幕 2–4 栏，与固定模板二选一。
    // 2.14 起存百分比（split.customPct）；2.10–2.13 的 1–9 权重（split.custom）读取时换算，旧键不删，便于回退旧版。
    private let customKey = "split.customPct", legacyCustomKey = "split.custom"
    func custom(_ uuid: String) -> [Int]? {
        if let v = v2(uuid) { return v.columnPercents }   // 2.16：带版本的新数据优先
        if let p = (d.dictionary(forKey: customKey) as? [String: [Int]])?[uuid], SplitCustom.valid(p) { return p }
        guard let w = (d.dictionary(forKey: legacyCustomKey) as? [String: [Int]])?[uuid],
              SplitCustom.columns.contains(w.count), w.allSatisfy({ (1...9).contains($0) }) else { return nil }
        return SplitCustom.percents(w.map { CGFloat($0) })
    }
    func setCustom(_ p: [Int], for uuid: String) {
        guard SplitCustom.valid(p) else { return }
        // 2.16：已有的上下比例按栏保留，新增的栏不拆分。
        // 必须在改写栏宽之前取旧比例：v2 只在 columnPercents 与 split.customPct 一致时才算数，
        // 先写宽度会让旧 v2 失效，读出来就成了「都不拆分」。
        let old = rowPercents(uuid)
        var m = (d.dictionary(forKey: key) as? [String: String]) ?? [:]
        m[uuid] = nil; d.set(m, forKey: key)
        var c = (d.dictionary(forKey: customKey) as? [String: [Int]]) ?? [:]
        c[uuid] = p; d.set(c, forKey: customKey)
        writeV2(SplitLayoutV2(displayID: uuid, columnPercents: p, rowPercentsByColumn: p.indices.map { old.indices.contains($0) ? old[$0] : [] }))
    }
    /// 这块屏幕当前生效的各栏权重（固定模板或自定义）；未启用返回 nil
    func weights(_ uuid: String) -> [CGFloat]? { template(uuid)?.weights ?? custom(uuid)?.map { CGFloat($0) } }
    // 2.10：自定义模板里每栏是否上下平分；只对自定义比例有效
    private let rowsKey = "split.customRows"
    /// 每栏几个区（1 或 2），由上下比例推出；固定模板一律 1
    func rows(_ uuid: String) -> [Int] {
        guard let n = weights(uuid)?.count else { return [] }
        let rp = rowPercents(uuid)
        return (0..<n).map { rp.indices.contains($0) && rp[$0].count == 2 ? 2 : 1 }
    }
    /// 2.16 N9：每栏上下比例（[上, 下]，未拆分为空）。新数据优先；没有时读 2.10–2.15 的 split.customRows（平分 → [50, 50]）
    func rowPercents(_ uuid: String) -> [[Int]] {
        guard let cols = custom(uuid), template(uuid) == nil else { return [] }
        if let v = v2(uuid) { return v.rowPercentsByColumn }
        guard let r = (d.dictionary(forKey: rowsKey) as? [String: [Int]])?[uuid], r.count == cols.count, r.allSatisfy({ $0 == 1 || $0 == 2 }) else {
            return Array(repeating: [], count: cols.count)
        }
        return r.map { $0 == 2 ? [50, 50] : [] }
    }
    /// 旧接口：按 1 / 2 设置是否拆分。已拆分的栏保留原比例，新拆分的栏默认 50 / 50；栏数对不上按都不拆分
    func setRows(_ r: [Int], for uuid: String) {
        var m = (d.dictionary(forKey: rowsKey) as? [String: [Int]]) ?? [:]
        m[uuid] = r.map { $0 == 2 ? 2 : 1 }; d.set(m, forKey: rowsKey)
        guard let cols = custom(uuid) else { return }
        let old = rowPercents(uuid)
        let rp: [[Int]] = r.count == cols.count
            ? r.indices.map { i in r[i] == 2 ? (old.indices.contains(i) && old[i].count == 2 ? old[i] : [50, 50]) : [] }
            : Array(repeating: [], count: cols.count)
        writeV2(SplitLayoutV2(displayID: uuid, columnPercents: cols, rowPercentsByColumn: rp))
    }
    /// 设置某一栏的上下比例（nil = 不拆分）。比例不合法时不保存并返回 false
    @discardableResult func setRowPercents(_ value: [Int]?, column i: Int, for uuid: String) -> Bool {
        guard let cols = custom(uuid), cols.indices.contains(i) else { return false }
        if let v = value, !SplitRows.valid(v) { return false }
        var rp = rowPercents(uuid); if rp.count != cols.count { rp = Array(repeating: [], count: cols.count) }
        rp[i] = value ?? []
        writeV2(SplitLayoutV2(displayID: uuid, columnPercents: cols, rowPercentsByColumn: rp))
        // 旧版只能表达「平分 / 不分」：旧键只写 1 / 2，不写新比例
        var m = (d.dictionary(forKey: rowsKey) as? [String: [Int]]) ?? [:]
        m[uuid] = rp.map { $0.count == 2 ? 2 : 1 }; d.set(m, forKey: rowsKey)
        return rowPercents(uuid) == rp
    }
    /// D5：「恢复默认比例」只作用于这块屏幕：两栏 50 / 50、不上下拆分，仍保持自定义布局启用；间距与其他屏幕不动，不移动窗口
    func resetCustom(_ uuid: String) {
        setCustom([50, 50], for: uuid)
        writeV2(SplitLayoutV2(displayID: uuid, columnPercents: [50, 50], rowPercentsByColumn: [[], []]))
        var m = (d.dictionary(forKey: rowsKey) as? [String: [Int]]) ?? [:]
        m[uuid] = [1, 1]; d.set(m, forKey: rowsKey)
    }
    // MARK: 2.16 带版本的分区数据（split.layout.v2：[显示器 UUID: JSON]）
    private let v2Key = "split.layout.v2"
    private func v2Raw(_ uuid: String) -> Data? { (d.dictionary(forKey: v2Key) as? [String: Data])?[uuid] }
    private func decodeV2(_ uuid: String) -> SplitLayoutV2? {
        guard let data = v2Raw(uuid), let v = try? JSONDecoder().decode(SplitLayoutV2.self, from: data), v.isValid(for: uuid) else { return nil }
        return v
    }
    /// 新数据只在与 split.customPct 一致时采用：回退旧版改过宽度后再升级，以旧版最后保存的为准（上下比例回到旧键的平分）
    func v2(_ uuid: String) -> SplitLayoutV2? {
        guard let v = decodeV2(uuid) else { return nil }
        if let p = (d.dictionary(forKey: customKey) as? [String: [Int]])?[uuid], p != v.columnPercents { return nil }
        return v
    }
    /// 新数据存在但无法识别（版本不对、比例不合法、不是这块屏幕的）：界面提示并提供恢复默认，不静默覆盖
    func v2Invalid(_ uuid: String) -> Bool { v2Raw(uuid) != nil && decodeV2(uuid) == nil }
    private func writeV2(_ v: SplitLayoutV2) {
        guard v.isValid(for: v.displayID), let data = try? JSONEncoder().encode(v) else { return }
        var m = (d.dictionary(forKey: v2Key) as? [String: Data]) ?? [:]
        m[v.displayID] = data; d.set(m, forKey: v2Key)   // 只改这块屏幕的条目
    }
    private func removeV2(_ uuid: String) {
        var m = (d.dictionary(forKey: v2Key) as? [String: Data]) ?? [:]
        if m.removeValue(forKey: uuid) != nil { d.set(m, forKey: v2Key) }
    }
    // Existing installations keep their old global default until a screen is edited.
    private let gapKey = "split.gap"
    private let displayGapKey = "split.displayGaps"
    static let gapRange = 0...24
    var gap: CGFloat {
        guard let v = d.object(forKey: gapKey) as? Int else { return SplitLayout.gap }
        return CGFloat(min(max(v, Self.gapRange.lowerBound), Self.gapRange.upperBound))
    }
    func setGap(_ v: Int) {
        d.set(min(max(v, Self.gapRange.lowerBound), Self.gapRange.upperBound), forKey: gapKey)
    }
    func gap(for uuid: String) -> CGFloat {
        guard let value = (d.dictionary(forKey: displayGapKey) as? [String: Int])?[uuid],
              Self.gapRange.contains(value) else { return gap }
        return CGFloat(value)
    }
    func layout(for uuid: String) -> LayoutConfiguration {
        let columns = weights(uuid).map(SplitCustom.percents) ?? [50, 50]
        let rows = rowPercents(uuid)
        return LayoutConfiguration(columns: columns,
            rows: rows.count == columns.count ? rows : Array(repeating: [], count: columns.count),
            gap: Int(gap(for: uuid)))
    }

    @discardableResult func save(_ layout: LayoutConfiguration, for uuid: String) -> Bool {
        guard !uuid.isEmpty, layout.isValid else { return false }
        // Keeping the original template on gap-only edits preserves exact legacy ratios.
        let old = self.layout(for: uuid)
        if old.columns != layout.columns || old.rows != layout.rows {
            var templates = (d.dictionary(forKey: key) as? [String: String]) ?? [:]
            templates[uuid] = nil
            d.set(templates, forKey: key)
            var widths = (d.dictionary(forKey: customKey) as? [String: [Int]]) ?? [:]
            widths[uuid] = layout.columns
            d.set(widths, forKey: customKey)
            writeV2(SplitLayoutV2(displayID: uuid, columnPercents: layout.columns, rowPercentsByColumn: layout.rows))
            var legacyRows = (d.dictionary(forKey: rowsKey) as? [String: [Int]]) ?? [:]
            legacyRows[uuid] = layout.rows.map { $0.count == 2 ? 2 : 1 }
            d.set(legacyRows, forKey: rowsKey)
        }
        if old.gap != layout.gap {
            var gaps = (d.dictionary(forKey: displayGapKey) as? [String: Int]) ?? [:]
            gaps[uuid] = layout.gap
            d.set(gaps, forKey: displayGapKey)
        }
        return self.layout(for: uuid) == layout
    }
    /// 这块屏幕的全部区（AppKit 坐标），唯一入口：模板或自定义比例 + 上下平分 + 间距
    func zones(_ uuid: String, in visible: CGRect) -> [CGRect]? {
        guard let ws = weights(uuid) else { return nil }
        return SplitLayout.rects(weights: ws, rowPercents: rowPercents(uuid), in: visible, gap: gap(for: uuid))
    }
    func title(_ uuid: String) -> String? { template(uuid)?.title ?? custom(uuid).map { "自定义 " + SplitCustom.title($0) } }
    /// 布局签名：命令生成时记下，执行前核对（屏幕断连或布局变化后不执行旧区域）
    func signature(_ uuid: String) -> String? {
        guard let ws = weights(uuid) else { return nil }
        return uuid + "|" + ws.map { String(Int($0 * 1000)) }.joined(separator: ",") + "|" + rowPercents(uuid).map { $0.map(String.init).joined(separator: "/") }.joined(separator: ",")
    }
}

