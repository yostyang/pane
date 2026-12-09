// Extracted from yostyang/mac-optimizer @ a4e7fbb (2.19.4). See docs/EXTRACTION.md.
import AppKit
enum SplitCustom {
    static let columns = 2...4
    static let minPct = 10, step = 5
    static func valid(_ p: [Int]) -> Bool { columns.contains(p.count) && p.allSatisfy { $0 >= minPct } && p.reduce(0, +) == 100 }
    static func title(_ p: [Int]) -> String { p.map { "\($0)%" }.joined(separator: " : ") }
    /// 任意比例换成百分比：最大余数法凑满 100，再把低于下限的栏补到 10%（从最宽的栏里扣）
    static func percents(_ w: [CGFloat]) -> [Int] {
        let total = w.reduce(0, +)
        guard columns.contains(w.count), total > 0, w.allSatisfy({ $0 > 0 }) else { return [50, 50] }
        let raw = w.map { Double($0 / total) * 100 }
        var out = raw.map { Int($0.rounded(.down)) }
        // 余数相同按从左到右（sorted 不保证稳定，结果要可重复）
        let order = raw.indices.sorted { a, b in
            let ra = raw[a] - Double(out[a]), rb = raw[b] - Double(out[b])
            return abs(ra - rb) > 1e-9 ? ra > rb : a < b
        }
        for i in order.prefix(100 - out.reduce(0, +)) { out[i] += 1 }
        for i in out.indices where out[i] < minPct {
            let need = minPct - out[i]; out[i] = minPct
            if let j = out.indices.max(by: { out[$0] < out[$1] }) { out[j] -= need }
        }
        return out
    }
    /// 进入自定义时的起点：沿用当前模板的比例，没有就从 50 : 50 开始
    static func seed(from weights: [CGFloat]?) -> [Int] { percents(weights ?? [1, 1]) }
    /// 拖动或键盘调第 i 条分隔线（左边是第 i 栏，右边是第 i+1 栏），两栏合计不变
    /// - snap：按 5% 对齐（键盘每次 5%、拖动吸附）；false 时按 1% 调整
    static func moveDivider(_ p: [Int], _ i: Int, by d: Int, snap: Bool = true) -> [Int] {
        guard p.indices.contains(i), p.indices.contains(i + 1), d != 0 else { return p }
        var left = p[i] + d
        if snap { left = d > 0 ? (p[i] / step + 1) * step : ((p[i] + step - 1) / step - 1) * step }
        return setDivider(p, i, left: left)
    }
    /// 拖动：分隔线放到整块宽度的 fraction（0–1）处
    static func dragDivider(_ p: [Int], _ i: Int, to fraction: CGFloat, snap: Bool = true) -> [Int] {
        guard p.indices.contains(i), p.indices.contains(i + 1) else { return p }
        let before = p[..<i].reduce(0, +)
        var left = Double(fraction) * 100 - Double(before)
        left = snap ? (left / Double(step)).rounded() * Double(step) : left.rounded()
        return setDivider(p, i, left: Int(left))
    }
    private static func setDivider(_ p: [Int], _ i: Int, left: Int) -> [Int] {
        let pair = p[i] + p[i + 1]
        var out = p; out[i] = min(max(left, minPct), pair - minPct); out[i + 1] = pair - out[i]
        return out
    }
    /// 输入框：把第 i 栏设成 v，差额由右边相邻栏补（最后一栏由左边相邻栏补）；放不下就拒绝并说明原因
    enum Input: Equatable { case ok([Int]), rejected(String) }
    static func set(_ p: [Int], column i: Int, to v: Int) -> Input {
        guard p.indices.contains(i), p.count >= 2 else { return .rejected("没有第 \(i + 1) 栏") }
        let j = i + 1 < p.count ? i + 1 : i - 1
        let maxV = p[i] + p[j] - minPct
        guard v >= minPct else { return .rejected("每栏至少 \(minPct)%") }
        guard v <= maxV else { return .rejected("第 \(i + 1) 栏最多 \(maxV)%：第 \(j + 1) 栏至少要留 \(minPct)%") }
        var out = p; out[j] -= v - p[i]; out[i] = v
        return .ok(out)
    }
    /// 加一栏：新栏取平均宽度，其余按原比例让出
    static func addColumn(_ p: [Int]) -> [Int] {
        guard p.count < columns.upperBound else { return p }
        return percents(p.map { CGFloat($0) } + [CGFloat(100) / CGFloat(p.count)])
    }
    /// 减一栏：去掉最后一栏，其余按原比例放大
    static func removeColumn(_ p: [Int]) -> [Int] { p.count > columns.lowerBound ? percents(p.dropLast().map { CGFloat($0) }) : p }
}

