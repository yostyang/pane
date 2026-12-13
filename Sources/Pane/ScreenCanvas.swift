import SwiftUI
import AppKit

struct ScreenCanvas: View {
    @ObservedObject var model: AppModel
    @State private var draftColumns: [Int]?
    @State private var draftRows: [[Int]]?
    private var columns: [Int] { draftColumns ?? model.editingLayout.columns }
    private var rows: [[Int]] { draftRows ?? model.editingLayout.rows }

    private func zoneDetail(_ index: Int) -> String {
        guard let display = model.display else { return "" }
        let rects = draftColumns == nil && draftRows == nil && !model.hasDraft
            ? model.prefs.zones(display.uuid, in: display.visible) ?? []
            : SplitLayout.rects(weights: columns.map(CGFloat.init), rowPercents: rows, in: display.visible, gap: CGFloat(model.editingLayout.gap))
        guard let rect = rects[safe: index],
              let address = AppZonePlanner.address(index: index, columns: columns.count, rows: rows) else { return "" }
        let split = rows[safe: address.column] ?? []
        let height = split.isEmpty ? 100 : split[address.half == .top ? 0 : 1]
        return "\(columns[address.column])% × \(height)%\n\(Int(rect.width.rounded())) × \(Int(rect.height.rounded())) pt"
    }

    var body: some View {
        GeometryReader { geometry in
            let bounds = CGRect(origin: .zero, size: geometry.size)
            let gap = CGFloat(model.editingLayout.gap) * geometry.size.width / max(model.display?.visible.width ?? 1440, 1)
            let displayID = model.displayID
            let zones = SplitLayout.rects(weights: columns.map(CGFloat.init), rowPercents: rows, in: bounds, gap: gap, flipped: true)
            let previewNames = SplitNames.names(columns: columns, rows: rows)
            let cols = SplitLayout.rects(weights: columns.map(CGFloat.init), in: bounds, gap: gap)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 13).fill(Palette.canvas)
                ForEach(zones.indices, id: \.self) { i in
                    Button {
                        model.selectedZone = i
                        if let event = NSApp.currentEvent, event.type == .leftMouseUp, event.clickCount == 2,
                           model.canPlace { model.place(i) }
                    } label: {
                        VStack(spacing: 5) {
                            Text(String(format: "%02d", i + 1)).font(.system(size: 24, weight: .light, design: .monospaced))
                            Text(previewNames[safe: i] ?? "分区").font(.system(size: 13, weight: .medium)).lineLimit(2)
                            if zones[i].height > 115 && zones[i].width > 96 {
                                Text(zoneDetail(i)).font(.system(size: 12)).monospacedDigit().multilineTextAlignment(.center)
                                    .foregroundStyle(Color.primary.opacity(0.75)).lineLimit(2).minimumScaleFactor(0.86)
                            }
                        }.foregroundStyle(model.selectedZone == i ? Palette.accent : .secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(model.selectedZone == i ? Palette.accent.opacity(0.11) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(model.selectedZone == i ? Palette.accent.opacity(0.65) : Palette.border, lineWidth: model.selectedZone == i ? 1.5 : 1))
                    }.buttonStyle(.plain)
                        .frame(width: max(0, zones[i].width), height: max(0, zones[i].height)).position(x: zones[i].midX, y: zones[i].midY)
                        .accessibilityLabel("选择\(previewNames[safe: i] ?? "分区")")
                        .help(zoneDetail(i)).accessibilityValue(zoneDetail(i))
                        .accessibilityAddTraits(model.selectedZone == i ? .isSelected : [])
                        .accessibilityIdentifier("zone.\(i)")
                }
                ForEach(0..<max(0, cols.count - 1), id: \.self) { i in
                    DividerHandle(vertical: true, label: "调整第 \(i + 1) 条竖分隔线") { direction in
                        let step = NSEvent.modifierFlags.contains(.shift) ? 1 : 5
                        if direction == .left || direction == .right {
                            model.updateColumns(SplitCustom.moveDivider(model.editingLayout.columns, i, by: direction == .left ? -step : step, snap: step == 5), on: displayID)
                        }
                    }.frame(width: 18, height: geometry.size.height * 0.55)
                        .position(x: cols[i].maxX + gap / 2, y: geometry.size.height / 2)
                        .gesture(DragGesture(minimumDistance: 2).onChanged { value in
                            let available = max(1, geometry.size.width - gap * CGFloat(cols.count + 1))
                            let step = NSEvent.modifierFlags.contains(.option) ? 1.0 : 5.0
                            let delta = Int((value.translation.width / available * 100 / step).rounded() * step)
                            draftColumns = SplitCustom.moveDivider(model.editingLayout.columns, i, by: delta, snap: false)
                        }.onEnded { _ in
                            if let draftColumns { model.updateColumns(draftColumns, on: displayID) }; draftColumns = nil
                        })
                }
                ForEach(cols.indices, id: \.self) { i in
                    if rows.indices.contains(i), rows[i].count == 2 {
                        let topHeight = (cols[i].height - gap) * CGFloat(rows[i][0]) / 100
                        DividerHandle(vertical: false, label: "调整第 \(i + 1) 栏上下比例") { direction in
                            let step = NSEvent.modifierFlags.contains(.shift) ? 1 : 5
                            if direction == .up || direction == .down {
                                guard let row = model.editingLayout.rows[safe: i] else { return }
                                model.updateRows(SplitRows.move(row, by: direction == .up ? -step : step, snap: step == 5), column: i, on: displayID)
                            }
                        }.frame(width: max(36, cols[i].width * 0.5), height: 18)
                            .position(x: cols[i].midX, y: gap + topHeight + gap / 2)
                            .gesture(DragGesture(minimumDistance: 2).onChanged { value in
                                let step = NSEvent.modifierFlags.contains(.option) ? 1.0 : 5.0
                                let delta = Int((value.translation.height / max(1, cols[i].height - gap) * 100 / step).rounded() * step)
                                var values = model.editingLayout.rows
                                guard values.indices.contains(i) else { return }
                                values[i] = SplitRows.move(values[i], by: delta, snap: false); draftRows = values
                            }.onEnded { _ in
                                if let value = draftRows?[safe: i] { model.updateRows(value, column: i, on: displayID) }; draftRows = nil
                            })
                    }
                }
            }
        }.padding(10).background(Palette.canvas, in: RoundedRectangle(cornerRadius: 17))
            .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(Palette.border))
            .onChange(of: model.displayID) { _ in draftColumns = nil; draftRows = nil }
    }
}

struct DividerHandle: View {
    let vertical: Bool
    let label: String
    let move: (MoveCommandDirection) -> Void
    @FocusState private var focused: Bool
    @State private var hovered = false
    var body: some View {
        ZStack {
            Rectangle().fill(Color.primary.opacity(0.001))
            Capsule().fill(focused || hovered ? Palette.accent : Color(nsColor: .tertiaryLabelColor))
                .frame(width: vertical ? 4 : 28, height: vertical ? 28 : 4)
                .padding(4).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        }
        .contentShape(Rectangle()).focusable().focused($focused).onMoveCommand(perform: move)
        .onTapGesture { focused = true }
        .onHover { hovered = $0 }
        .accessibilityElement().accessibilityLabel(label)
        .accessibilityHint(vertical ? "左右方向键调整，每次百分之五" : "上下方向键调整，每次百分之五")
    }
}

struct ColumnInspector: View {
    @ObservedObject var model: AppModel
    let column: Int
    let displayID: String
    @State private var input = ""
    @State private var topInput = ""
    @State private var error = ""
    @FocusState private var editing: Bool
    @FocusState private var editingTop: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(SplitNames.columnWord(column, of: model.editingLayout.columns.count)).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                TextField("宽度", text: Binding(get: { editing ? input : String(model.editingLayout.columns[safe: column] ?? 0) }, set: { input = $0 }))
                    .font(.system(size: 19, weight: .medium, design: .monospaced)).textFieldStyle(.plain).focused($editing)
                    .frame(width: 44).onSubmit(commit).accessibilityLabel("第 \(column + 1) 栏宽度百分比")
                    .onChange(of: editing) { focused in
                        if focused { input = String(model.editingLayout.columns[safe: column] ?? 0) }
                        else { commit() }
                    }
                Text("%").font(.system(size: 12)).foregroundStyle(.secondary)
            }.padding(8).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6))
            Toggle("上下拆分", isOn: Binding(get: { model.editingLayout.rows[safe: column]?.count == 2 }, set: { model.updateRows($0 ? [50, 50] : nil, column: column, on: displayID) }))
                .font(.system(size: 12)).toggleStyle(.checkbox)
            if model.editingLayout.rows[safe: column]?.count == 2 {
                HStack(spacing: 4) {
                    Text("上方").font(.system(size: 12)).foregroundStyle(.secondary)
                    TextField("50", text: $topInput).frame(width: 35).textFieldStyle(.roundedBorder).focused($editingTop).onSubmit(commitTop)
                        .onChange(of: editingTop) { focused in if !focused { commitTop() } }
                        .accessibilityLabel("第 \(column + 1) 栏上方高度百分比")
                    Text("%").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .onAppear { topInput = String(model.editingLayout.rows[safe: column]?.first ?? 50) }
                .onChange(of: model.editingLayout.rows) { rows in if let top = rows[safe: column]?.first { topInput = String(top) } }
            }
            if !error.isEmpty { Text(error).font(.system(size: 12)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func commit() {
        guard let value = Int(input.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "")) else { error = "请输入整数"; return }
        switch SplitCustom.set(model.editingLayout.columns, column: column, to: value) {
        case .ok(let values): error = ""; model.updateColumns(values, on: displayID)
        case .rejected(let message): error = message
        }
    }
    private func commitTop() {
        guard displayID == model.displayID, model.editingLayout.rows[safe: column]?.count == 2 else { return }
        switch SplitRows.parse(topInput) {
        case .ok(let values): error = ""; model.updateRows(values, column: column, on: displayID)
        case .rejected(let message): error = message
        }
    }
}
