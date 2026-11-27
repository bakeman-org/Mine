// SPDX-License-Identifier: MIT
@frozen public struct _AnimationModifier<Value: Equatable>: ViewModifier {
    public var animation: Animation?
    public var value: Value

    @inlinable public init(animation: Animation?, value: Value) {
        self.animation = animation
        self.value = value
    }

    public func body(content: Content) -> Never { preconditionFailure("Animation is a graph modifier") }

    fileprivate static func apply<T>(_ modifier: Self, inputs: _ViewInputs, _ body: () -> T) -> T {
        let context = inputs.context
        let key = inputs.path + "/animation-value"
        context.active.insert(key)
        let locationKey = key + "#value"
        let record: AnimatedValue<Value>
        let changed: Bool
        if let existing = context.locations[locationKey] as? AnimatedValue<Value> {
            record = existing
            changed = record.value != modifier.value
            record.value = modifier.value
        } else {
            record = AnimatedValue(modifier.value)
            context.locations[locationKey] = record
            changed = false
        }
        guard changed else { return body() }
        let prior = context.animation
        context.animation = modifier.animation
        defer { context.animation = prior }
        return body()
    }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        apply(modifier.value.value, inputs: inputs) { body(_Graph(), inputs) }
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        apply(modifier.value.value, inputs: inputs.base) { body(_Graph(), inputs) }
    }

    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

private final class AnimatedValue<Value>: MountedLocation {
    var value: Value
    init(_ value: Value) { self.value = value }
    func detach() {}
}

extension View {
    @inlinable nonisolated public func animation<Value: Equatable>(_ animation: Animation?, value: Value) -> some View {
        modifier(_AnimationModifier(animation: animation, value: value))
    }
}

@frozen public struct _AnimationView<Content: View & Equatable>: PrimitiveView {
    public var content: Content
    public var animation: Animation?
    public init(content: Content, animation: Animation?) {
        self.content = content
        self.animation = animation
    }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        return _AnimationModifier.apply(.init(animation: value.animation, value: value.content), inputs: inputs) {
            Content._makeView(view: view[\.content], inputs: inputs)
        }
    }
    nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        let value = view.value.value
        return _AnimationModifier.apply(.init(animation: value.animation, value: value.content), inputs: inputs.base) {
            Content._makeViewList(view: view[\.content], inputs: inputs)
        }
    }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs) -> Int? {
        Content._viewListCount(inputs: inputs)
    }
}
extension View where Self: Equatable {
    nonisolated public func animation(_ animation: Animation?) -> some View {
        _AnimationView(content: self, animation: animation)
    }
}
