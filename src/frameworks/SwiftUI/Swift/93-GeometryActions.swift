// SPDX-License-Identifier: MIT
public import CoreGraphics

private final class GeometryActionState<Value: Equatable>: MountedLocation {
    var last: Value?
    func detach() {}
}
@frozen public struct _GeometryActionModifier<Value: Equatable & Sendable>: ViewModifier {
    public var value: @Sendable (GeometryProxy) -> Value
    public var action: (Value) -> Void
    public init(value: @escaping @Sendable (GeometryProxy) -> Value, action: @escaping (Value) -> Void) {
        self.value = value
        self.action = action
    }
    public func body(content: Content) -> Never { preconditionFailure("Geometry actions are resolved at layout") }
    private func observe(_ node: LayoutNode, inputs: _ViewInputs, index: Int) {
        let context = inputs.context
        context.active.insert(inputs.path)
        let key = inputs.path + "#geometry-action" + String(index)
        let record: GeometryActionState<Value>
        if let previous = context.locations[key] as? GeometryActionState<Value> { record = previous }
        else { record = GeometryActionState(); context.locations[key] = record }
        let current = node.geometryAction
        node.geometryAction = { [weak context] proxy in
            current?(proxy)
            let next = value(proxy)
            if let last = record.last, last == next { return }
            record.last = .some(next)
            context?.pendingViewActions.append { action(next) }
        }
    }
    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let result = body(_Graph(), inputs)
        modifier.value.value.observe(result.node, inputs: inputs, index: 0)
        return result
    }
    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let result = body(_Graph(), inputs)
        for (index,node) in result.nodes.enumerated() { modifier.value.value.observe(node, inputs: inputs.base, index: index) }
        return result
    }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}
extension View {
    nonisolated public func onGeometryChange<T: Equatable & Sendable>(for type: T.Type,
        of transform: @escaping @Sendable (GeometryProxy) -> T, action: @escaping (T) -> Void) -> some View {
        modifier(_GeometryActionModifier(value: transform, action: action))
    }
}
