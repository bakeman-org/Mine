// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation

protocol LazyStackRows {
    var rowCount: Int { get }
    func offset(of id: AnyHashable) -> Int?
    func rows(_ range: Range<Int>, inputs: _ViewInputs) -> [LayoutNode]
}

private final class LazyRowMetrics: MountedLocation {
    weak var context: HostingContext?
    var origin: CGFloat = 0
    var average: CGFloat = 24
    var range = 0..<0

    init(_ context: HostingContext) { self.context = context }
    func detach() {}

    func visibleRows(count: Int, spacing: CGFloat, visible: CGRect) -> Range<Int> {
        guard count > 0 else { return 0..<0 }
        // Keep one viewport of overscan. Before AppKit tiles the scroll view its clip is empty.
        let height = visible.height > 0 ? visible.height : 240
        let stride = max(1, average + spacing)
        let top = visible.minY - origin
        func index(_ offset: CGFloat) -> Int {
            let row = (offset / stride).rounded(.down)
            guard row > 0 else { return 0 }
            return row >= CGFloat(count) ? count : Int(row)
        }
        let end = index(top + 2 * height)
        return index(top - height)..<(end < count ? end + 1 : count)
    }
}

final class LazySectionPlacement {
    weak var viewport: MountedScrollView?
    let pins: PinnedScrollableViews
    let alignment: HorizontalAlignment
    let spacing: CGFloat

    init(viewport: MountedScrollView?, pins: PinnedScrollableViews, alignment: HorizontalAlignment, spacing: CGFloat) {
        self.viewport = viewport
        self.pins = pins
        self.alignment = alignment
        self.spacing = spacing
    }

    func section(header: [LayoutNode], content: [LayoutNode], footer: [LayoutNode]) -> LayoutNode {
        func group(_ rows: [LayoutNode]) -> [LayoutNode] {
            rows.isEmpty ? [] : [LayoutNode(.stack(alignment, Double(spacing)), children: rows)]
        }
        let top = group(header).first
        let bottom = group(footer).first
        let natural = [top].compactMap { $0 } + content + [bottom].compactMap { $0 }
        // Keep the pinned regions above the content for both drawing and hit testing.
        let section = LayoutNode(.custom { node, proposal, direction in
            node.children = natural
            let size = node.stackSize(axis: .vertical, spacing: self.spacing, alignment: self.alignment.guide,
                                      width: proposal.width, height: nil, direction: direction)
            node.children = content + [top, bottom].compactMap { $0 }
            return size
        }, children: natural)
        section.placeInDocument = { [weak section, weak viewport] origin in
            guard let section, let visible = viewport?.visible, visible.height > 0 else { return }
            let height = section.frame.height
            if let top, self.pins.contains(.sectionHeaders) {
                top.frame.origin.y = max(0, min(height - top.frame.height, visible.minY - origin.y))
            }
            if let bottom, self.pins.contains(.sectionFooters) {
                let floor = self.pins.contains(.sectionHeaders) ? (top?.frame.maxY ?? 0) : 0
                bottom.frame.origin.y = min(height - bottom.frame.height,
                    max(floor, visible.maxY - origin.y - bottom.frame.height))
            }
        }
        return section
    }
}

public struct LazyVStack<Content: View>: PrimitiveView {
    private let alignment: HorizontalAlignment
    private let spacing: CGFloat?
    private let pinnedViews: PinnedScrollableViews
    private let content: Content

    nonisolated public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil,
                            pinnedViews: PinnedScrollableViews = [], @ViewBuilder content: () -> Content) {
        self.alignment = alignment
        self.spacing = spacing
        self.pinnedViews = pinnedViews
        self.content = content()
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let stack = view.value.value
        let gap = stack.spacing ?? 8
        let context = inputs.context
        let viewport = context.scrollViewport
        let childInputs = _ViewInputs(context: context, path: inputs.path + "/rows")
        let outerSection = context.pinnedSection
        context.pinnedSection = stack.pinnedViews.isEmpty ? nil :
            LazySectionPlacement(viewport: viewport, pins: stack.pinnedViews, alignment: stack.alignment, spacing: gap)
        defer { context.pinnedSection = outerSection }
        guard let viewport, let list = stack.content as? any LazyStackRows else {
            if !stack.pinnedViews.isEmpty { viewport?.tracksViewport = true }
            let rows = Content._makeViewList(view: view[\.content], inputs: .init(base: childInputs)).nodes
            return .init(LayoutNode(.stack(stack.alignment, Double(gap)), children: rows))
        }
        viewport.tracksViewport = true
        context.active.insert(inputs.path)
        let key = inputs.path + "#lazy-rows"
        let metrics: LazyRowMetrics
        if let saved = context.locations[key] as? LazyRowMetrics { metrics = saved }
        else {
            metrics = LazyRowMetrics(context)
            context.locations[key] = metrics
        }
        let count = list.rowCount
        let range = metrics.visibleRows(count: count, spacing: gap, visible: viewport.visible)
        metrics.range = range
        let rows = list.rows(range, inputs: childInputs)
        let node = LayoutNode(.custom { node, proposal, direction in
            let size = node.stackSize(axis: .vertical, spacing: gap, alignment: stack.alignment.guide,
                                      width: proposal.width, height: nil, direction: direction)
            if !range.isEmpty {
                let average = (size.height + gap) / CGFloat(range.count) - gap
                if average.isFinite { metrics.average = max(0, average) }
            }
            let stride = max(0, metrics.average + gap)
            let prefix = CGFloat(range.lowerBound) * stride
            for row in node.children { row.frame.origin.y += prefix }
            let suffix = CGFloat(count - range.upperBound) * stride
            return CGSize(width: size.width, height: max(0, prefix + size.height + suffix))
        }, children: rows)
        node.lazyScrollTarget = { [weak node] id in
            guard let node, let index = list.offset(of: id) else { return nil }
            return CGRect(x: 0, y: CGFloat(index) * max(0, metrics.average + gap),
                          width: node.frame.width, height: metrics.average)
        }
        node.placeInDocument = { [weak viewport] origin in
            guard let viewport else { return }
            metrics.origin = origin.y
            let next = metrics.visibleRows(count: count, spacing: gap, visible: viewport.visible)
            if metrics.range != next {
                metrics.range = next
                metrics.context?.notify?()
            }
        }
        return .init(node)
    }
}
