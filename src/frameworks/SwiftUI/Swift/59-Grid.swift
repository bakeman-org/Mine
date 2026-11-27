// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation

private enum GridColumnsKey: LayoutValueKey { static let defaultValue = 1 }
private enum GridUnsizedAxesKey: LayoutValueKey { static let defaultValue: Axis.Set = [] }
private enum GridAlignmentKey: LayoutValueKey { static let defaultValue: UnitPoint? = nil }

public struct _GridCellSizeModifier: ViewModifier {
    package var columns: Int
    public func body(content: Content) -> some View {
        content.layoutValue(key: GridColumnsKey.self, value: columns)
    }
}
public struct _GridUnsizedAxesModifier: ViewModifier {
    package var axes: Axis.Set
    public func body(content: Content) -> some View {
        content.layoutValue(key: GridUnsizedAxesKey.self, value: axes)
    }
}
public struct _GridAlignmentModifier: ViewModifier {
    package var anchor: UnitPoint
    public func body(content: Content) -> some View {
        content.layoutValue(key: GridAlignmentKey.self, value: anchor)
    }
}
extension View {
    public func gridCellColumns(_ count: Int) -> some View {
        modifier(_GridCellSizeModifier(columns: max(1, count)))
    }
    public func gridCellUnsizedAxes(_ axes: Axis.Set) -> some View {
        modifier(_GridUnsizedAxesModifier(axes: axes))
    }
    public func gridCellAnchor(_ anchor: UnitPoint) -> some View {
        modifier(_GridAlignmentModifier(anchor: anchor))
    }
}

public struct GridRow<Content: View>: PrimitiveView {
    package var content: Content
    package var alignment: VerticalAlignment?
    public init(alignment: VerticalAlignment? = nil, @ViewBuilder content: () -> Content) {
        self.alignment = alignment
        self.content = content()
    }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let row = view.value.value
        let children = Content._makeViewList(view: view[\.content], inputs: .init(base: .init(
            context: inputs.context, path: inputs.path + "/cells"))).nodes
        let node = LayoutNode(.row(row.alignment ?? .center, 8), children: children)
        node.gridRow = true
        node.gridVerticalAlignment = row.alignment
        return .init(node)
    }
}

public struct GridLayout: Layout {
    public var alignment: Alignment
    public var horizontalSpacing: CGFloat?
    public var verticalSpacing: CGFloat?

    public init(alignment: Alignment = .center, horizontalSpacing: CGFloat? = nil,
                verticalSpacing: CGFloat? = nil) {
        self.alignment = alignment
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
    }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        gridSize(rows: subviews.map(\.node), proposal: proposal, direction: subviews.layoutDirection,
                 alignment: alignment, columnGap: horizontalSpacing ?? 8, rowGap: verticalSpacing ?? 8)
    }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                              subviews: Subviews, cache: inout Void) {
        if bounds.origin != .zero {
            for view in subviews {
                view.node.frame.origin.x += bounds.minX
                view.node.frame.origin.y += bounds.minY
            }
        }
    }
}

public struct Grid<Content: View>: PrimitiveView {
    package var layout: GridLayout
    package var content: Content
    public init(alignment: Alignment = .center, horizontalSpacing: CGFloat? = nil,
                verticalSpacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        layout = GridLayout(alignment: alignment, horizontalSpacing: horizontalSpacing,
                            verticalSpacing: verticalSpacing)
        self.content = content()
    }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        GridLayout._makeLayoutView(root: view[\.layout], inputs: inputs) { _, childInputs in
            Content._makeViewList(view: view[\.content], inputs: .init(base: childInputs))
        }
    }
}

private struct GridCell {
    let node: LayoutNode
    let column: Int
    let span: Int
    let axes: Axis.Set
    let anchor: UnitPoint?

    init(_ node: LayoutNode, column: Int, span: Int, direction: LayoutDirection) {
        self.node = node; self.column = column; self.span = span
        let proxy = LayoutSubview(node: node, direction: direction)
        axes = proxy[GridUnsizedAxesKey.self]
        anchor = proxy[GridAlignmentKey.self]
    }
}

private func gridSize(rows: [LayoutNode], proposal: ProposedViewSize, direction: LayoutDirection,
                      alignment: Alignment, columnGap: CGFloat, rowGap: CGFloat) -> CGSize {
    var count = 1
    func span(_ node: LayoutNode) -> Int {
        min(4096, LayoutSubview(node: node, direction: direction)[GridColumnsKey.self])
    }
    for row in rows where row.gridRow {
        count = max(count, row.children.reduce(0) { $0 + span($1) })
    }
    let cells = rows.map { row -> [GridCell] in
        if !row.gridRow { return [GridCell(row,column:0,span:count,direction:direction)] }
        var column = 0
        return row.children.map { node in
            let cell = GridCell(node,column:column,span:span(node),direction:direction)
            column += cell.span
            return cell
        }
    }
    let flat = cells.flatMap { $0 }.sorted { $0.span < $1.span }
    var widths = [CGFloat](repeating: 0, count: count)
    func spanWidth(_ cell: GridCell) -> CGFloat {
        widths[cell.column..<(cell.column + cell.span)].reduce(0, +) + CGFloat(cell.span - 1) * columnGap
    }
    for cell in flat where !cell.axes.contains(.horizontal) {
        let ideal = cell.node.measure(width: nil, height: nil, direction: direction).width
        let needed = max(0,ideal - spanWidth(cell)) / CGFloat(cell.span)
        for column in cell.column..<(cell.column + cell.span) { widths[column] += needed }
    }
    let totalGaps = CGFloat(count - 1) * columnGap
    let idealWidth = widths.reduce(0, +)
    if let proposed = proposal.width, proposed.isFinite, idealWidth > 0, proposed < idealWidth + totalGaps {
        let fraction = max(0,proposed - totalGaps) / idealWidth
        widths = widths.map { $0 * fraction }
    }
    let totalWidth = widths.reduce(0,+) + totalGaps
    var y: CGFloat = 0
    for (row, items) in zip(rows,cells) {
        let sizes = items.map { $0.node.measure(width: spanWidth($0), height: nil, direction: direction) }
        var rowHeight: CGFloat = 0
        for index in items.indices where !items[index].axes.contains(.vertical) {
            rowHeight = max(rowHeight, sizes[index].height)
        }
        for (index, cell) in items.enumerated() {
            let size = sizes[index], width = spanWidth(cell)
            let x = widths[..<cell.column].reduce(0,+) + CGFloat(cell.column) * columnGap
            let anchor = cell.anchor ?? UnitPoint(x: CGFloat(alignment.horizontal.fraction),
                y: (row.gridVerticalAlignment ?? alignment.vertical).fraction)
            let left = x + (width - size.width) * anchor.x
            let top = (rowHeight - size.height) * anchor.y
            cell.node.frame.origin = CGPoint(x: direction == .rightToLeft ? totalWidth - left - size.width : left,
                                             y: row.gridRow ? top : y + top)
        }
        if row.gridRow { row.frame = CGRect(x: 0,y: y,width: totalWidth,height: rowHeight) }
        y += rowHeight + rowGap
    }
    return CGSize(width: totalWidth, height: rows.isEmpty ? 0 : max(0,y-rowGap))
}

public struct GridItem: Sendable {
    public enum Size: Sendable {
        case fixed(CGFloat)
        case flexible(minimum: CGFloat = 10, maximum: CGFloat = .infinity)
        case adaptive(minimum: CGFloat, maximum: CGFloat = .infinity)
    }
    public var size: Size
    public var spacing: CGFloat?
    public var alignment: Alignment?
    public init(_ size: Size = .flexible(), spacing: CGFloat? = nil, alignment: Alignment? = nil) {
        self.size = size; self.spacing = spacing; self.alignment = alignment
    }
}
public struct PinnedScrollableViews: OptionSet, Sendable {
    public var rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static var sectionHeaders: Self { Self(rawValue: 1) }
    public static var sectionFooters: Self { Self(rawValue: 2) }
}

public struct LazyVGrid<Content: View>: PrimitiveView {
    package var columns: [GridItem]
    package var alignment: HorizontalAlignment
    package var spacing: CGFloat?
    package var pinnedViews: PinnedScrollableViews
    package var content: Content
    public init(columns: [GridItem], alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil,
                pinnedViews: PinnedScrollableViews = [], @ViewBuilder content: () -> Content) {
        self.columns = columns; self.alignment = alignment; self.spacing = spacing
        self.pinnedViews = pinnedViews; self.content = content()
    }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let grid = view.value.value
        let children = Content._makeViewList(view: view[\.content], inputs: .init(base: .init(
            context: inputs.context, path: inputs.path + "/grid-items"))).nodes
        return .init(LayoutNode(.custom { node, proposal, direction in
            lazyGridSize(children: node.children, columns: grid.columns, proposal: proposal,
                         direction: direction, alignment: grid.alignment, rowGap: grid.spacing ?? 8)
        }, children: children))
    }
}

private func lazyGridSize(children: [LayoutNode], columns requested: [GridItem], proposal: ProposedViewSize,
                         direction: LayoutDirection, alignment: HorizontalAlignment, rowGap: CGFloat) -> CGSize {
    guard !children.isEmpty, !requested.isEmpty else { return .zero }
    var columns = requested
    let available = proposal.width.flatMap { $0.isFinite ? max(0,$0) : nil }
    if requested.count == 1, case let .adaptive(minimum,maximum) = requested[0].size, let available {
        let gap = requested[0].spacing ?? 8
        let count = max(1,min(children.count,Int(min(Double(children.count),Double((available+gap)/max(1,minimum+gap))))))
        columns = Array(repeating: GridItem(.flexible(minimum: minimum,maximum: maximum),
            spacing: requested[0].spacing,alignment: requested[0].alignment),count:count)
    }
    let gaps = columns.dropLast().reduce(CGFloat.zero) { $0 + ($1.spacing ?? 8) }
    let fixed = columns.reduce(CGFloat.zero) { total, item in
        if case let .fixed(width) = item.size { return total + width }
        return total
    }
    let flexible = columns.filter { if case .fixed = $0.size { return false }; return true }.count
    let widths = columns.enumerated().map { index, item -> CGFloat in
        switch item.size {
        case let .fixed(value): return max(0,value)
        case let .flexible(minimum,maximum), let .adaptive(minimum,maximum):
            let ideal = available.map { max(0,$0 - gaps - fixed) / CGFloat(max(1,flexible)) } ??
                stride(from: index,to: children.count,by: columns.count).map {
                    children[$0].measure(width:nil,height:nil,direction:direction).width
                }.max() ?? minimum
            return max(minimum,min(maximum,ideal))
        }
    }
    let width = widths.reduce(0,+) + gaps
    var y: CGFloat = 0
    for start in stride(from: 0,to: children.count,by: columns.count) {
        var x: CGFloat = 0, height: CGFloat = 0
        for index in 0..<min(columns.count, children.count - start) {
            let child = children[start+index]
            let size = child.measure(width:widths[index],height:nil,direction:direction)
            let anchor = columns[index].alignment ?? Alignment(horizontal: alignment,vertical:.top)
            let left = x + (widths[index] - size.width) * CGFloat(anchor.horizontal.fraction)
            child.frame.origin = CGPoint(x: direction == .rightToLeft ? width-left-size.width : left,y:y)
            height = max(height,size.height)
            x += widths[index] + (columns[index].spacing ?? 8)
        }
        y += height + rowGap
    }
    return CGSize(width: width,height: max(0,y-rowGap))
}
