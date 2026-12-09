// Extracted from yostyang/mac-optimizer @ a4e7fbb (2.19.4). See docs/EXTRACTION.md.
import AppKit
struct SplitLayoutV2: Codable, Equatable {
    var schemaVersion = 2
    var displayID: String
    var columnPercents: [Int]
    /// 每栏 [上, 下]；未拆分为空
    var rowPercentsByColumn: [[Int]]
    func isValid(for uuid: String) -> Bool {
        schemaVersion == 2 && displayID == uuid && SplitCustom.valid(columnPercents)
            && rowPercentsByColumn.count == columnPercents.count && rowPercentsByColumn.allSatisfy(SplitRows.valid)
    }
}

/// 上下比例（D4）：每个子区至少 20%，默认 50 / 50；拖动吸附 5%，键盘每步 5%（⇧ 1%）
enum SplitRows {
    static let minPct = 20, step = 5
    static let defaultSplit = [50, 50]
    static func valid(_ r: [Int]) -> Bool { r.isEmpty || (r.count == 2 && r.allSatisfy { $0 >= minPct } && r.reduce(0, +) == 100) }
    private static func clamp(_ top: Int) -> [Int] { let t = min(max(top, minPct), 100 - minPct); return [t, 100 - t] }
    /// 键盘：正数往下移（上区变大）。snap 时对齐到 5% 刻度
    static func move(_ r: [Int], by d: Int, snap: Bool = true) -> [Int] {
        guard r.count == 2, d != 0 else { return r }
        var top = r[0] + d
        if snap { top = d > 0 ? (r[0] / step + 1) * step : ((r[0] + step - 1) / step - 1) * step }
        return clamp(top)
    }
    /// 拖动：横线放到这一栏高度的 fraction（0 = 顶部）处
    static func drag(to fraction: CGFloat, snap: Bool = true) -> [Int] {
        let v = Double(fraction) * 100
        return clamp(Int(snap ? (v / Double(step)).rounded() * Double(step) : v.rounded()))
    }
    enum Input: Equatable { case ok([Int]), rejected(String) }
    /// 输入框：上区百分比。非整数、越界一律拒绝并说明可用范围
    static func parse(_ raw: String) -> Input {
        let s = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "")
        guard let v = Int(s) else { return .rejected("请输入 \(minPct)–\(100 - minPct) 之间的整数") }
        guard (minPct...(100 - minPct)).contains(v) else { return .rejected("上方可设 \(minPct)%–\(100 - minPct)%：上下两区各至少 \(minPct)%") }
        return .ok([v, 100 - v])
    }
}

/// 区的空间名称：优先「左侧 1/3」「右侧 1/2 上方」，复杂比例用「右侧 30%」，同名时补区号
enum SplitNames {
    static func fraction(_ pct: Int) -> String {
        let known: [(Int, String)] = [(50, "1/2"), (33, "1/3"), (34, "1/3"), (67, "2/3"), (66, "2/3"), (25, "1/4"), (75, "3/4")]
        return known.first { $0.0 == pct }?.1 ?? "\(pct)%"
    }
    static func columnWord(_ i: Int, of n: Int) -> String {
        switch n {
        case 1: return "整屏"
        case 2: return i == 0 ? "左侧" : "右侧"
        case 3: return ["左侧", "中间", "右侧"][i]
        default: return i == 0 ? "左侧" : (i == n - 1 ? "右侧" : (i == 1 ? "左中" : "右中"))
        }
    }
    /// 全部区的名称，顺序与 SplitPrefs.zones 一致（从左到右、每栏从上到下）
    static func names(columns: [Int], rows: [[Int]]) -> [String] {
        var out: [String] = []
        for (i, c) in columns.enumerated() {
            let base = columnWord(i, of: columns.count) + " " + fraction(c)
            if rows.indices.contains(i), rows[i].count == 2 {
                let even = rows[i][0] == rows[i][1]
                out.append(base + " 上方" + (even ? "" : " \(rows[i][0])%"))
                out.append(base + " 下方" + (even ? "" : " \(rows[i][1])%"))
            } else { out.append(base) }
        }
        // 有歧义（同名）时补区号
        return out.enumerated().map { i, n in out.filter { $0 == n }.count > 1 ? n + "（第 \(i + 1) 区）" : n }
    }
    /// 固定模板与自定义统一换成百分比，便于命名
    static func columns(weights: [CGFloat]) -> [Int] { SplitCustom.percents(weights) }
}

