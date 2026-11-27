// SPDX-License-Identifier: MIT
// Layout proposal/response used by stacks, GeometryReader, and custom layouts.
// Placement writes child frames; it does not invent a size the proposal did not allow.

public import CoreGraphics
public import Foundation
import MineSwiftUIHosting

public struct ProposedViewSize: Equatable, Sendable {
    public var width: CGFloat?
    public var height: CGFloat?

    public init(width: CGFloat?, height: CGFloat?) {
        self.width = width
        self.height = height
    }
    public init(_ size: CGSize) { self.init(width: size.width, height: size.height) }

    public static let unspecified = ProposedViewSize(width: nil, height: nil)
    public static let zero = ProposedViewSize(width: 0, height: 0)
    public static let infinity = ProposedViewSize(width: .infinity, height: .infinity)

    public func replacingUnspecifiedDimensions(by size: CGSize = CGSize(width: 10, height: 10)) -> CGSize {
        CGSize(width: width ?? size.width, height: height ?? size.height)
    }
}

public struct LayoutSubview: Equatable {
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.node === rhs.node }

    package var node: LayoutNode
    package var direction: LayoutDirection
    package var axis: StackAxis? = nil

    public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
        node.measure(width: proposal.width, height: proposal.height, direction: direction, spacerAxis: axis)
    }

    public func place(at position: CGPoint, anchor: UnitPoint, proposal: ProposedViewSize) {
        let size = sizeThatFits(proposal)
        node.frame.size = size
        node.frame.origin = CGPoint(x: position.x - size.width * anchor.x,
                                    y: position.y - size.height * anchor.y)
    }

    public func dimensions(in proposal: ProposedViewSize) -> ViewDimensions {
        _ = sizeThatFits(proposal)
        return node.dimensions
    }
    public var priority: Double { node.layoutPriority }
    public var spacing: ViewSpacing { node.layoutSpacing }
    public subscript<Key: LayoutValueKey>(key: Key.Type) -> Key.Value {
        node.viewTraits[ObjectIdentifier(_LayoutTrait<Key>.self)] as? Key.Value ?? Key.defaultValue
    }
}

public protocol LayoutValueKey {
    associatedtype Value
    static var defaultValue: Value { get }
}

public protocol _ViewTraitKey {
    associatedtype Value
    static var defaultValue: Value { get }
}

public struct _LayoutTrait<Key: LayoutValueKey>: _ViewTraitKey {
    public static var defaultValue: Key.Value { Key.defaultValue }
}

public struct LayoutSubviews: RandomAccessCollection {
    public typealias Index = Int
    public typealias Element = LayoutSubview
    private var storage: [LayoutSubview]
    public let layoutDirection: LayoutDirection
    package init(_ values: [LayoutSubview], direction: LayoutDirection) {
        storage = values
        layoutDirection = direction
    }
    public var startIndex: Int { storage.startIndex }
    public var endIndex: Int { storage.endIndex }
    public subscript(index: Int) -> LayoutSubview { storage[index] }
    public subscript<Indices: Sequence>(indices: Indices) -> Self where Indices.Element == Int {
        Self(indices.map { storage[$0] }, direction: layoutDirection)
    }
}

public enum Axis: Int8, Hashable, Sendable {
    case horizontal, vertical
    public struct Set: OptionSet, Sendable {
        public let rawValue: Int8
        public init(rawValue: Int8) { self.rawValue = rawValue }
        public static var horizontal: Self { Self(rawValue: 1) }
        public static var vertical: Self { Self(rawValue: 2) }
    }
}

public struct ViewSpacing {
    private var values: [Edge: CGFloat]
    public init() { values = [:] }
    public static var zero: Self { Self() }
    public mutating func formUnion(_ other: Self, edges: Edge.Set = .all) {
        for (edge, value) in other.values where edges.contains(Edge.Set(rawValue: 1 << edge.rawValue)) {
            values[edge] = max(values[edge] ?? 0, value)
        }
    }
    public func union(_ other: Self, edges: Edge.Set = .all) -> Self {
        var result = self
        result.formUnion(other, edges: edges)
        return result
    }
    public func distance(to other: Self, along axis: Axis) -> CGFloat {
        axis == .horizontal ? max(values[.trailing] ?? 0, other.values[.leading] ?? 0) :
                              max(values[.bottom] ?? 0, other.values[.top] ?? 0)
    }
    package static func uniform(_ amount: CGFloat) -> Self {
        var result = Self()
        result.values = Dictionary(uniqueKeysWithValues: Edge.allCases.map { ($0, amount) })
        return result
    }
}

public struct LayoutProperties: Sendable {
    public var stackOrientation: Axis?
    public init() { stackOrientation = nil }
}

public protocol AlignmentID {
    static func defaultValue(in context: ViewDimensions) -> CGFloat
    static func _combineExplicit(childValue: CGFloat, _: Int, into: inout CGFloat?)
}

extension AlignmentID {
    public static func _combineExplicit(childValue: CGFloat, _ index: Int, into value: inout CGFloat?) {
        let previous = value ?? childValue
        value = previous + (childValue - previous) / CGFloat(index + 1)
    }
}

private enum AlignmentRegistry {
    static let lock = NSLock()
    static var types: [UInt: any AlignmentID.Type] = [:]
}

package func alignmentKey(_ id: any AlignmentID.Type, horizontal: Bool) -> UInt {
    let key = UInt(bitPattern: ObjectIdentifier(id)) | (horizontal ? 0 : 1)
    AlignmentRegistry.lock.lock()
    AlignmentRegistry.types[key] = id
    AlignmentRegistry.lock.unlock()
    return key
}

public struct ViewDimensions {
    private let size: CGSize
    private let explicitValues: [UInt: CGFloat]
    private let alignment: ((UInt) -> CGFloat?)?
    package init(size: CGSize, explicit: [UInt: CGFloat], alignment: ((UInt) -> CGFloat?)? = nil) {
        self.size = size
        explicitValues = explicit
        self.alignment = alignment
    }
    public var width: CGFloat { size.width }
    public var height: CGFloat { size.height }
    public subscript(guide: HorizontalAlignment) -> CGFloat {
        self[explicit: guide] ?? defaultAlignment(guide.guide, length: width, fraction: CGFloat(guide.fraction))
    }
    public subscript(guide: VerticalAlignment) -> CGFloat {
        self[explicit: guide] ?? defaultAlignment(guide.guide, length: height, fraction: guide.fraction)
    }
    public subscript(explicit guide: HorizontalAlignment) -> CGFloat? {
        explicitValues[guide.guide] ?? alignment?(guide.guide)
    }
    public subscript(explicit guide: VerticalAlignment) -> CGFloat? {
        explicitValues[guide.guide] ?? alignment?(guide.guide)
    }
    private func defaultAlignment(_ key: UInt, length: CGFloat, fraction: CGFloat) -> CGFloat {
        if key < 16 { return length * fraction }
        AlignmentRegistry.lock.lock()
        let type = AlignmentRegistry.types[key]
        AlignmentRegistry.lock.unlock()
        return type?.defaultValue(in: self) ?? length * fraction
    }
}

public protocol Layout: Animatable {
    associatedtype Cache = Void
    typealias Subviews = LayoutSubviews
    static var layoutProperties: LayoutProperties { get }
    func makeCache(subviews: Subviews) -> Cache
    func updateCache(_ cache: inout Cache, subviews: Subviews)
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache)
    func spacing(subviews: Subviews, cache: inout Cache) -> ViewSpacing
    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout Cache) -> CGFloat?
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout Cache) -> CGFloat?
    nonisolated static func _makeLayoutView(root: _GraphValue<Self>, inputs: _ViewInputs,
        body: (_Graph, _ViewInputs) -> _ViewListOutputs) -> _ViewOutputs
}

extension Layout where Cache == Void {
    public func makeCache(subviews: Subviews) -> Void { () }
}

extension Layout {
    public static var layoutProperties: LayoutProperties { LayoutProperties() }
    public func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = makeCache(subviews: subviews) }
    public func spacing(subviews: Subviews, cache: inout Cache) -> ViewSpacing {
        subviews.reduce(.zero) { $0.union($1.spacing) }
    }
    public func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                                  subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }
    public func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                                  subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }

    nonisolated public static func _makeLayoutView(root: _GraphValue<Self>, inputs: _ViewInputs,
        body: (_Graph, _ViewInputs) -> _ViewListOutputs) -> _ViewOutputs {
        let context = inputs.context
        let path = inputs.path + "/custom-layout"
        let animated = context.animatedSource(root, path: path)
        let layout = animated.value.value
        let children = body(_Graph(), .init(context: context, path: path + "/children")).nodes
        let record: LayoutCache<Self> = context.layoutCache(path)
        return .init(LayoutNode(.custom { node, proposal, direction in
            let axis = Self.layoutProperties.stackOrientation.map {
                $0 == .horizontal ? StackAxis.horizontal : .vertical
            }
            let subviews = LayoutSubviews(node.children.map {
                LayoutSubview(node: $0, direction: direction, axis: axis)
            }, direction: direction)
            if record.value == nil {
                record.value = layout.makeCache(subviews: subviews)
            } else if record.node !== node {
                layout.updateCache(&record.value!, subviews: subviews)
            }
            record.node = node
            let size = layout.sizeThatFits(proposal: proposal, subviews: subviews, cache: &record.value!)
            let bounds = CGRect(origin: .zero, size: size)
            layout.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &record.value!)
            node.layoutSpacing = layout.spacing(subviews: subviews, cache: &record.value!)
            node.layoutAlignment = { guide in
                guard record.value != nil else { return nil }
                if guide & 1 == 0 {
                    return layout.explicitAlignment(of: HorizontalAlignment(guide: guide), in: bounds,
                                                    proposal: proposal, subviews: subviews, cache: &record.value!)
                }
                return layout.explicitAlignment(of: VerticalAlignment(guide: guide), in: bounds,
                                                proposal: proposal, subviews: subviews, cache: &record.value!)
            }
            return size
        }, children: children))
    }
}

package final class LayoutCache<L: Layout>: MountedLocation {
    var value: L.Cache?
    weak var node: LayoutNode?
    package func detach() { value = nil; node = nil }
}

public struct _LayoutRoot<L: Layout>: _VariadicView_ViewRoot {
    package var layout: L
    public init(_ layout: L) { self.layout = layout }
    nonisolated public static func _makeView<Content: View>(root: _GraphValue<Self>,
        content: _GraphValue<Content>, inputs: _ViewInputs) -> _ViewOutputs {
        L._makeLayoutView(root: root[\.layout], inputs: inputs) { _, childInputs in
            Content._makeViewList(view: content, inputs: .init(base: childInputs))
        }
    }
}

public struct LayoutView<L: Layout, Content: View>: PrimitiveView {
    package var layout: L
    package var content: Content

    public init(_ layout: L, @ViewBuilder content: () -> Content) {
        self.layout = layout
        self.content = content()
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        L._makeLayoutView(root: view[\.layout], inputs: inputs) { _, childInputs in
            Content._makeViewList(view: view[\.content], inputs: .init(base: childInputs))
        }
    }
}

extension Layout {
    public func callAsFunction<Content: View>(@ViewBuilder content: () -> Content) -> LayoutView<Self, Content> {
        LayoutView(self, content: content)
    }
}

public struct LayoutPriorityTraitKey: _ViewTraitKey {
    public static var defaultValue: Double { 0 }
}
@frozen public struct AlignmentKey: Hashable, Comparable {
    @usableFromInline let bits: UInt
    @usableFromInline init(_ bits: UInt) { self.bits = bits }
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.bits < rhs.bits }
}

@frozen public struct _AlignmentWritingModifier: ViewModifier {
    public let key: AlignmentKey
    @usableFromInline let computeValue: (ViewDimensions) -> CGFloat

    @inlinable init(key: AlignmentKey, computeValue: @escaping (ViewDimensions) -> CGFloat) {
        self.key = key
        self.computeValue = computeValue
    }

    public func body(content: Content) -> Never { preconditionFailure("Alignment is a layout primitive") }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let value = modifier.value.value
        let output = body(_Graph(), inputs)
        output.node.layoutGuideOverrides[value.key.bits] = value.computeValue
        return output
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let value = modifier.value.value
        let output = body(_Graph(), inputs)
        for node in output.nodes { node.layoutGuideOverrides[value.key.bits] = value.computeValue }
        return output
    }

    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}
extension View {
    public func layoutValue<Key: LayoutValueKey>(key: Key.Type, value: Key.Value) -> some View {
        _trait(_LayoutTrait<Key>.self, value)
    }
    public func layoutPriority(_ value: Double) -> some View {
        _trait(LayoutPriorityTraitKey.self, value.isFinite ? value : 0)
    }
    public func alignmentGuide(_ guide: HorizontalAlignment,
                               computeValue: @escaping (ViewDimensions) -> CGFloat) -> some View {
        modifier(_AlignmentWritingModifier(key: AlignmentKey(guide.guide), computeValue: computeValue))
    }
    public func alignmentGuide(_ guide: VerticalAlignment,
                               computeValue: @escaping (ViewDimensions) -> CGFloat) -> some View {
        modifier(_AlignmentWritingModifier(key: AlignmentKey(guide.guide), computeValue: computeValue))
    }
}
