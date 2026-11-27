// SPDX-License-Identifier: MIT
@frozen public struct _PreferenceWritingModifier<Key: PreferenceKey>: ViewModifier {
    public var value: Key.Value
    @inlinable public init(key: Key.Type = Key.self, value: Key.Value) { self.value = value }
    public func body(content: Content) -> Never { preconditionFailure("Preference writing is a graph modifier") }

    private static func write(_ value: Key.Value, to node: LayoutNode) {
        node.preferenceValues[ObjectIdentifier(Key.self)] = PreferenceValue(value)
        if Key.self == PreferredColorSchemeKey.self, let scheme = value as? ColorScheme { node.preferredColorScheme = scheme }
    }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let output = body(_Graph(), inputs)
        write(modifier.value.value.value, to: output.node)
        return output
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let output = body(_Graph(), inputs)
        let value = modifier.value.value.value
        for node in output.nodes { write(value, to: node) }
        return output
    }

    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

@frozen public struct _PreferenceActionModifier<Key: PreferenceKey>: ViewModifier where Key.Value: Equatable {
    public var action: (Key.Value) -> Void
    @inlinable public init(action: @escaping (Key.Value) -> Void) { self.action = action }
    public func body(content: Content) -> Never { preconditionFailure("Preference observation is a graph modifier") }

    private static func observe(_ node: LayoutNode, context: HostingContext, path: String,
                                action: @escaping (Key.Value) -> Void) {
        let path = path + "/preference:\(String(reflecting: Key.self))"
        let key = path + "#observed"
        context.active.insert(path)
        let record: ObservedPreference<Key.Value>
        if let existing = context.locations[key] as? ObservedPreference<Key.Value> { record = existing }
        else { record = ObservedPreference(Key.defaultValue); context.locations[key] = record }
        node.preferenceObservers.append { node in
            let updated = node.preference(for: Key.self)?.value ?? Key.defaultValue
            guard record.value != updated else { return }
            record.value = updated
            action(updated)
        }
        context.hasPreferenceObservers = true
    }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let output = body(_Graph(), inputs)
        observe(output.node, context: inputs.context, path: inputs.path, action: modifier.value.value.action)
        return output
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let output = body(_Graph(), inputs)
        let action = modifier.value.value.action
        for (index, node) in output.nodes.enumerated() {
            observe(node, context: inputs.base.context, path: inputs.base.path + "/\(index)", action: action)
        }
        return output
    }

    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

struct PreferenceValue<Value> { let value: Value; init(_ value: Value) { self.value = value } }
private final class ObservedPreference<Value>: MountedLocation {
    var value: Value
    init(_ value: Value) { self.value = value }
    func detach() {}
}

extension LayoutNode {
    func preference<Key: PreferenceKey>(for key: Key.Type) -> PreferenceValue<Key.Value>? {
        if let own = preferenceValues[ObjectIdentifier(key)] as? PreferenceValue<Key.Value> { return own }
        var combined: PreferenceValue<Key.Value>?
        for child in children {
            guard let childValue = child.preference(for: key) else { continue }
            if let previous = combined {
                var value = previous.value
                Key.reduce(value: &value) { childValue.value }
                combined = PreferenceValue(value)
            } else { combined = childValue }
        }
        return combined
    }

    func notifyPreferenceObservers() {
        for child in children { child.notifyPreferenceObservers() }
        for notify in preferenceObservers { notify(self) }
    }
}

extension View {
    @inlinable nonisolated public func preference<Key: PreferenceKey>(key: Key.Type = Key.self,
        value: Key.Value) -> some View { modifier(_PreferenceWritingModifier(key: key, value: value)) }

    @inlinable nonisolated public func onPreferenceChange<Key: PreferenceKey>(_ key: Key.Type = Key.self,
        perform action: @escaping (Key.Value) -> Void) -> some View where Key.Value: Equatable {
        modifier(_PreferenceActionModifier<Key>(action: action))
    }
}
