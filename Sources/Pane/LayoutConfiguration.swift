import Foundation

struct LayoutConfiguration: Equatable {
    var columns: [Int]
    var rows: [[Int]]
    var gap: Int

    static let standard = LayoutConfiguration(columns: [50, 50], rows: [[], []], gap: Int(SplitLayout.gap))

    var isValid: Bool {
        SplitCustom.valid(columns) && rows.count == columns.count && rows.allSatisfy(SplitRows.valid)
            && SplitPrefs.gapRange.contains(gap)
    }

    var names: [String] { SplitNames.names(columns: columns, rows: rows) }
}
