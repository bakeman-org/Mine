// SPDX-License-Identifier: MIT
public import Foundation
public import CoreGraphics

@frozen public struct VerticalAlignment: Equatable, Sendable {
    @usableFromInline let guide: UInt

    public static var top: Self { Self(guide: 3) }
    public static var center: Self { Self(guide: 5) }
    public static var bottom: Self { Self(guide: 7) }
    public static var firstTextBaseline: Self { Self(guide: 9) }
    public static var lastTextBaseline: Self { Self(guide: 11) }
    public init(_ id: any AlignmentID.Type) { guide = alignmentKey(id, horizontal: false) }
    package init(guide: UInt) { self.guide = guide }

    var fraction: CGFloat {
        self == .top ? 0 : guide >= 7 && guide <= 11 ? 1 : 0.5
    }
}

@frozen public struct Alignment: Equatable, Sendable {
    // Frozen stack values carry one integer guide for each axis.
    @usableFromInline var horizontalGuide: UInt
    public var vertical: VerticalAlignment

    public var horizontal: HorizontalAlignment {
        get { HorizontalAlignment(guide: horizontalGuide) }
        set { horizontalGuide = newValue.guide }
    }

    public init(horizontal: HorizontalAlignment, vertical: VerticalAlignment) {
        self.horizontalGuide = horizontal.guide
        self.vertical = vertical
    }

    public static var center: Self { Self(horizontal: .center, vertical: .center) }
    public static var leading: Self { Self(horizontal: .leading, vertical: .center) }
    public static var trailing: Self { Self(horizontal: .trailing, vertical: .center) }
    public static var top: Self { Self(horizontal: .center, vertical: .top) }
    public static var bottom: Self { Self(horizontal: .center, vertical: .bottom) }
    public static var topLeading: Self { Self(horizontal: .leading, vertical: .top) }
    public static var topTrailing: Self { Self(horizontal: .trailing, vertical: .top) }
    public static var bottomLeading: Self { Self(horizontal: .leading, vertical: .bottom) }
    public static var bottomTrailing: Self { Self(horizontal: .trailing, vertical: .bottom) }
}

@frozen public struct _HStackLayout: _VariadicView_Root {
    public var alignment: VerticalAlignment
    public var spacing: CGFloat?

    public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil) {
        self.alignment = alignment
        self.spacing = spacing
    }
}

@frozen public struct HStack<Content: View>: PrimitiveView {
    @usableFromInline var _tree: _VariadicView.Tree<_HStackLayout, Content>

    public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil,
                @ViewBuilder content: () -> Content) {
        _tree = .init(_HStackLayout(alignment: alignment, spacing: spacing), content: content)
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let root = view.value.value._tree.root
        let childInputs = _ViewInputs(context: inputs.context, path: inputs.path + "/children")
        let children = Content._makeViewList(view: view[\._tree.content], inputs: .init(base: childInputs))
        return .init(LayoutNode(.row(root.alignment, root.spacing ?? 8), children: children.nodes))
    }
}

@frozen public struct _ZStackLayout: _VariadicView_Root {
    public var alignment: Alignment
    public init(alignment: Alignment = .center) { self.alignment = alignment }
}

@frozen public struct ZStack<Content: View>: PrimitiveView {
    @usableFromInline var _tree: _VariadicView.Tree<_ZStackLayout, Content>

    public init(alignment: Alignment = .center, @ViewBuilder content: () -> Content) {
        _tree = .init(_ZStackLayout(alignment: alignment), content: content)
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let childInputs = _ViewInputs(context: inputs.context, path: inputs.path + "/children")
        let children = Content._makeViewList(view: view[\._tree.content], inputs: .init(base: childInputs))
        return .init(LayoutNode(.overlay(view.value.value._tree.root.alignment), children: children.nodes))
    }
}

@frozen public struct Spacer: PrimitiveView {
    public var minLength: CGFloat?

    public init(minLength: CGFloat? = nil) { self.minLength = minLength }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        .init(LayoutNode(.spacer(max(0, view.value.value.minLength ?? 8))))
    }
}

@frozen public struct Group<Content> {
    @usableFromInline var content: Content
}

extension Group: PrimitiveView, View where Content: View {
    nonisolated public init(@ViewBuilder content: () -> Content) { self.content = content() }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        Content._makeView(view: view[\.content], inputs: .init(context: inputs.context, path: inputs.path + "/group"))
    }

    nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        let childInputs = _ViewInputs(context: inputs.base.context, path: inputs.base.path + "/group")
        return Content._makeViewList(view: view[\.content], inputs: .init(base: childInputs))
    }

    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs) -> Int? {
        Content._viewListCount(inputs: inputs)
    }
}

package enum StackAxis {
    case horizontal, vertical

    func length(_ size: CGSize) -> CGFloat { self == .horizontal ? size.width : size.height }
    func breadth(_ size: CGSize) -> CGFloat { self == .horizontal ? size.height : size.width }

    func size(length: CGFloat, breadth: CGFloat) -> CGSize {
        self == .horizontal ? CGSize(width: length, height: breadth) : CGSize(width: breadth, height: length)
    }
}

extension LayoutNode {
    private func expands(along axis: StackAxis, spacerAxis: StackAxis?) -> Bool {
        switch kind {
        case .spacer:
            return spacerAxis == nil || spacerAxis == axis
        case .row:
            return children.contains { $0.expands(along: axis, spacerAxis: .horizontal) }
        case .stack:
            return children.contains { $0.expands(along: axis, spacerAxis: .vertical) }
        case .button, .overlay, .toggle, .padding, .opacity, .foreground, .slider, .textField, .progress:
            return children.contains { $0.expands(along: axis, spacerAxis: nil) }
        case .gesture, .coordinateSpace, .blur, .clip, .contentShape, .mask, .shadow, .transform, .projective, .colorShader, .hidden,
             .blend, .compositingGroup, .drawingGroup, .matchedGeometry, .aspectRatio, .hover, .hitTesting, .accessibilityRepresentation:
            return children[0].expands(along: axis, spacerAxis: spacerAxis)
        case let .secondaryLayer(_, behind):
            return children[behind ? 1 : 0].expands(along: axis, spacerAxis: spacerAxis)
        case let .frame(width, height, _):
            return (axis == .horizontal ? width : height) == nil && children[0].expands(along: axis, spacerAxis: spacerAxis)
        case let .flexFrame(frame):
            return (axis == .horizontal ? frame.maxWidth : frame.maxHeight) != nil ||
                   children[0].expands(along: axis, spacerAxis: spacerAxis)
        case let .fixedSize(horizontal, vertical):
            return !(axis == .horizontal ? horizontal : vertical) && children[0].expands(along: axis, spacerAxis: spacerAxis)
        case .color, .vectorShape, .geometry, .position, .canvas:
            return true
        case .custom:
            return children.contains { $0.expands(along: axis, spacerAxis: spacerAxis) }
        case let .fitting(_, candidates):
            return candidates.contains { $0.expands(along: axis, spacerAxis: spacerAxis) }
        case .empty, .text, .divider, .image, .platform:
            return false
        }
    }

    func stackSize(axis: StackAxis, spacing: CGFloat, alignment: UInt,
                   width: CGFloat?, height: CGFloat?, direction: LayoutDirection) -> CGSize {
        let proposed = axis == .horizontal ? width : height
        func measure(_ child: LayoutNode, length: CGFloat?) -> CGSize {
            child.measure(width: axis == .horizontal ? length : width,
                          height: axis == .vertical ? length : height, direction: direction, spacerAxis: axis)
        }
        var sizes = children.map { measure($0, length: nil) }
        let gaps = CGFloat(max(0, children.count - 1)) * spacing
        if let proposed {
            let ideals = sizes.map(axis.length)
            let target = max(0, proposed - gaps)
            let extra = target - ideals.reduce(0, +)
            if extra > 0 {
                let expanding = children.indices.filter { children[$0].expands(along: axis, spacerAxis: axis) }
                let highest = expanding.map { children[$0].layoutPriority }.max() ?? 0
                let flexible = expanding.filter { children[$0].layoutPriority == highest }
                for index in flexible {
                    sizes[index] = measure(children[index], length: ideals[index] + extra / CGFloat(flexible.count))
                }
            } else if extra < 0 {
                let minima = children.map { axis.length(measure($0, length: 0)) }
                // Settle short/inflexible children first. The others share the proposal
                // above their minima, without ever proposing a negative dimension.
                var free = max(0, target - minima.reduce(0, +))
                let priorities = Set(children.map(\.layoutPriority)).sorted(by: >)
                for priority in priorities {
                    let order = children.indices.filter { children[$0].layoutPriority == priority }
                        .sorted { ideals[$0] - minima[$0] < ideals[$1] - minima[$1] }
                    for (offset, index) in order.enumerated() {
                        let share = min(max(0, ideals[index] - minima[index]), free / CGFloat(order.count - offset))
                        free -= share
                        sizes[index] = measure(children[index], length: minima[index] + share)
                    }
                }
            }
        }

        let length = max(0, gaps + sizes.map(axis.length).reduce(0, +))
        let guides = children.map { child in
            axis == .horizontal ? child.dimensions[VerticalAlignment(guide: alignment)] :
                                  child.dimensions[HorizontalAlignment(guide: alignment)]
        }
        let line = guides.max() ?? 0
        let otherSide = zip(sizes, guides).map { axis.breadth($0.0) - $0.1 }.max() ?? 0
        let breadth = max(0, line + otherSide)
        var cursor: CGFloat = 0
        for index in children.indices {
            let child = children[index], size = sizes[index]
            let offset = line - guides[index]
            var x = axis == .horizontal ? cursor : offset
            let y = axis == .horizontal ? offset : cursor
            if direction == .rightToLeft {
                x = (axis == .horizontal ? length : breadth) - x - size.width
            }
            child.frame.origin = CGPoint(x: x, y: y)
            cursor += axis.length(size) + spacing
        }
        return axis.size(length: length, breadth: breadth)
    }

    func overlaySize(alignment: Alignment, width: CGFloat?, height: CGFloat?, direction: LayoutDirection) -> CGSize {
        var size = CGSize.zero
        for child in children {
            let childSize = child.measure(width: width, height: height, direction: direction)
            size.width = max(size.width, childSize.width)
            size.height = max(size.height, childSize.height)
        }
        let horizontal = CGFloat(alignment.horizontal.fraction)
        let xFraction = direction == .leftToRight ? horizontal : 1 - horizontal
        for child in children {
            child.frame.origin = CGPoint(x: (size.width - child.frame.width) * xFraction,
                                         y: (size.height - child.frame.height) * alignment.vertical.fraction)
        }
        return size
    }
}

private enum ListSeparatorLeadingID: AlignmentID {
    static func defaultValue(in context: ViewDimensions) -> CGFloat { context[HorizontalAlignment.leading] }
}
private enum ListSeparatorTrailingID: AlignmentID {
    static func defaultValue(in context: ViewDimensions) -> CGFloat { context[HorizontalAlignment.trailing] }
}
extension HorizontalAlignment {
    public static let listRowSeparatorLeading = Self(ListSeparatorLeadingID.self)
    public static let listRowSeparatorTrailing = Self(ListSeparatorTrailingID.self)
}
