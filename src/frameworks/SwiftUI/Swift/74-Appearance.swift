// SPDX-License-Identifier: MIT
@frozen public struct _AppearanceActionModifier: ViewModifier {
    public var appear: (() -> Void)?
    public var disappear: (() -> Void)?

    @inlinable public init(appear: (() -> Void)? = nil, disappear: (() -> Void)? = nil) {
        self.appear = appear
        self.disappear = disappear
    }

    public func body(content: Content) -> Never { preconditionFailure("Appearance is a graph modifier") }

    private static func register(_ modifier: Self, context: HostingContext, path: String) {
        let path = path + "/appearance"
        context.active.insert(path)
        let key = path + "#record"
        if let existing = context.locations[key] as? AppearanceRecord { existing.disappear = modifier.disappear }
        else {
            context.locations[key] = AppearanceRecord(disappear: modifier.disappear)
            if let appear = modifier.appear { context.pendingViewActions.append(appear) }
        }
    }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        register(modifier.value.value, context: inputs.context, path: inputs.path)
        return body(_Graph(), inputs)
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        register(modifier.value.value, context: inputs.base.context, path: inputs.base.path)
        return body(_Graph(), inputs)
    }

    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

final class AppearanceRecord: MountedLocation {
    var disappear: (() -> Void)?
    init(disappear: (() -> Void)?) { self.disappear = disappear }
    func detach() { let action = disappear; disappear = nil; action?() }
}

extension View {
    @inlinable nonisolated public func onAppear(perform action: (() -> Void)? = nil) -> some View {
        modifier(_AppearanceActionModifier(appear: action))
    }
    @inlinable nonisolated public func onDisappear(perform action: (() -> Void)? = nil) -> some View {
        modifier(_AppearanceActionModifier(disappear: action))
    }
}
