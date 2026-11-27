// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation

private final class AnchorGeometryBox<Value> {
    let resolve: (CGPoint) -> Value
    init(_ resolve: @escaping (CGPoint) -> Value) { self.resolve = resolve }
}
private final class AnchorSourceBox<Value> {
    let resolve: (CGRect, CGPoint) -> Value
    init(_ resolve: @escaping (CGRect, CGPoint) -> Value) { self.resolve = resolve }
}

public struct Anchor<Value> {
    private let geometry: AnchorGeometryBox<Value>
    fileprivate init(_ source: Source, frame: CGRect) {
        geometry = .init { origin in source.geometry.resolve(frame, origin) }
    }
    fileprivate func resolve(in proxy: GeometryProxy) -> Value {
        geometry.resolve(proxy.frame(in: .global).origin)
    }
    public struct Source {
        fileprivate let geometry: AnchorSourceBox<Value>
        func resolve(in frame: CGRect) -> Value { geometry.resolve(frame, .zero) }
        fileprivate init(_ resolve: @escaping (CGRect, CGPoint) -> Value) { geometry = .init(resolve) }
    }
}

extension Anchor: Equatable where Value: Equatable {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.geometry === rhs.geometry || lhs.geometry.resolve(.zero) == rhs.geometry.resolve(.zero)
    }
}

extension Anchor.Source where Value == CGRect {
    public static func rect(_ rect: CGRect) -> Self {
        Self { frame, origin in CGRectOffset(rect, frame.minX - origin.x, frame.minY - origin.y) }
    }
    public static var bounds: Self {
        Self { frame, origin in CGRectOffset(frame, -origin.x, -origin.y) }
    }
    public static func unitPoint(_ point: UnitPoint) -> Self {
        Self { frame, origin in
            CGRect(x: frame.minX + frame.width * point.x - origin.x,
                   y: frame.minY + frame.height * point.y - origin.y, width: 0, height: 0)
        }
    }
}
extension Anchor.Source where Value == CGPoint {
    public static func point(_ point: CGPoint) -> Self {
        Self { frame, origin in CGPoint(x: frame.minX + point.x - origin.x, y: frame.minY + point.y - origin.y) }
    }
    public static func unitPoint(_ point: UnitPoint) -> Self {
        Self { frame, origin in CGPoint(x: frame.minX + frame.width * point.x - origin.x,
                                        y: frame.minY + frame.height * point.y - origin.y) }
    }
    public static var topLeading: Self { .unitPoint(.topLeading) }
    public static var top: Self { .unitPoint(.top) }
    public static var topTrailing: Self { .unitPoint(.topTrailing) }
    public static var leading: Self { .unitPoint(.leading) }
    public static var center: Self { .unitPoint(.center) }
    public static var trailing: Self { .unitPoint(.trailing) }
    public static var bottomLeading: Self { .unitPoint(.bottomLeading) }
    public static var bottom: Self { .unitPoint(.bottom) }
    public static var bottomTrailing: Self { .unitPoint(UnitPoint(x: 1, y: 1)) }
}

extension GeometryProxy {
    public subscript<T>(anchor: Anchor<T>) -> T { anchor.resolve(in: self) }
}

public struct _AnchorWritingModifier<Value, Key: PreferenceKey>: ViewModifier {
    fileprivate var source: Anchor<Value>.Source
    fileprivate var transform: (Anchor<Value>) -> Key.Value

    public func body(content: Content) -> Never { preconditionFailure("Anchor preferences are resolved at placement") }

    private static func install(_ value: Self, on node: LayoutNode) {
        let existing = node.placeInDocument
        node.placeInDocument = { [weak node] origin in
            existing?(origin)
            guard let node else { return }
            let anchor = Anchor(value.source, frame: CGRect(origin: origin, size: node.frame.size))
            node.preferenceValues[ObjectIdentifier(Key.self)] = PreferenceValue(value.transform(anchor))
        }
    }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let result = body(_Graph(), inputs)
        install(modifier.value.value, on: result.node)
        return result
    }
    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let result = body(_Graph(), inputs)
        for node in result.nodes { install(modifier.value.value, on: node) }
        return result
    }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

extension View {
    nonisolated public func anchorPreference<A, K: PreferenceKey>(key: K.Type = K.self, value: Anchor<A>.Source,
        transform: @escaping (Anchor<A>) -> K.Value) -> some View {
        modifier(_AnchorWritingModifier<A, K>(source: value, transform: transform))
    }
}
