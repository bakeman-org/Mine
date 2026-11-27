// SPDX-License-Identifier: MIT
@frozen public struct _ValueActionModifier<Value: Equatable>: ViewModifier {
    public var value: Value
    public var action: (Value) -> Void

    @inlinable public init(value: Value, action: @escaping (Value) -> Void) {
        self.value = value; self.action = action
    }

    public func body(content: Content) -> Never { preconditionFailure("Value observation is a graph modifier") }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let value = modifier.value.value
        observeValue(value.value, initial: false, inputs: inputs) { _, new in value.action(new) }
        return body(_Graph(), inputs)
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let value = modifier.value.value
        observeValue(value.value, initial: false, inputs: inputs.base) { _, new in value.action(new) }
        return body(_Graph(), inputs)
    }

    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

private struct _ValueActionModifier2<Value: Equatable>: ViewModifier {
    let value: Value
    let initial: Bool
    let action: (Value, Value) -> Void

    func body(content: Content) -> Never { preconditionFailure("Value observation is a graph modifier") }

    nonisolated static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let value = modifier.value.value
        observeValue(value.value, initial: value.initial, inputs: inputs, action: value.action)
        return body(_Graph(), inputs)
    }

    nonisolated static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let value = modifier.value.value
        observeValue(value.value, initial: value.initial, inputs: inputs.base, action: value.action)
        return body(_Graph(), inputs)
    }

    nonisolated static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

private final class ObservedViewValue<Value>: MountedLocation {
    var value: Value
    init(_ value: Value) { self.value = value }
    func detach() {}
}

private func observeValue<Value: Equatable>(_ value: Value, initial: Bool, inputs: _ViewInputs,
                                            action: @escaping (Value, Value) -> Void) {
    let context = inputs.context
    let path = inputs.path + "/observed-value"
    let key = path + "#value"
    context.active.insert(path)
    if let record = context.locations[key] as? ObservedViewValue<Value> {
        let previous = record.value
        guard previous != value else { return }
        record.value = value
        context.pendingViewActions.append { action(previous, value) }
    } else {
        context.locations[key] = ObservedViewValue(value)
        if initial { context.pendingViewActions.append { action(value, value) } }
    }
}

extension View {
    @inlinable nonisolated public func onChange<Value: Equatable>(of value: Value,
        perform action: @escaping (Value) -> Void) -> some View {
        modifier(_ValueActionModifier(value: value, action: action))
    }

    nonisolated public func onChange<Value: Equatable>(of value: Value, initial: Bool = false,
        _ action: @escaping (Value, Value) -> Void) -> some View {
        modifier(_ValueActionModifier2(value: value, initial: initial, action: action))
    }

    nonisolated public func onChange<Value: Equatable>(of value: Value, initial: Bool = false,
        _ action: @escaping () -> Void) -> some View {
        onChange(of: value, initial: initial) { _, _ in action() }
    }
}
