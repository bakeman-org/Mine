// SPDX-License-Identifier: MIT
public import _Concurrency

private final class MountedViewTask<ID: Equatable>: MountedLocation {
    let id: ID
    private var attached = true
    private var task: Task<Void, Never>?
    init(id: ID) { self.id = id }
    func start(priority: TaskPriority, action: @escaping @Sendable () async -> Void) {
        guard attached else { return }
        task = Task(priority: priority) { await action() }
    }
    func detach() {
        attached = false
        task?.cancel()
        task = nil
    }
}

private func registerViewTask<ID: Equatable>(_ id: ID, priority: TaskPriority,
    action: @escaping @Sendable () async -> Void, inputs: _ViewInputs) {
    let context = inputs.context
    let path = inputs.path + "/view-task"
    context.active.insert(path)
    let key = path + "#record"
    if let mounted = context.locations[key] as? MountedViewTask<ID>, mounted.id == id { return }
    context.locations[key]?.detach()
    let mounted = MountedViewTask(id: id)
    context.locations[key] = mounted
    context.pendingViewActions.append { [weak mounted] in mounted?.start(priority: priority, action: action) }
}

@frozen public struct _TaskModifier: ViewModifier {
    public var action: @Sendable () async -> Void
    public var priority: TaskPriority
    public init(priority: TaskPriority, action: @escaping @Sendable () async -> Void) {
        self.action = action
        self.priority = priority
    }
    public func body(content: Content) -> Never { preconditionFailure("Task is a graph modifier") }
    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let value = modifier.value.value
        registerViewTask(true, priority: value.priority, action: value.action, inputs: inputs)
        return body(_Graph(), inputs)
    }
    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let value = modifier.value.value
        registerViewTask(true, priority: value.priority, action: value.action, inputs: inputs.base)
        return body(_Graph(), inputs)
    }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

@frozen public struct _TaskValueModifier<Value: Equatable>: ViewModifier {
    public var action: @Sendable () async -> Void
    public var priority: TaskPriority
    public var value: Value
    public init(value: Value, priority: TaskPriority, action: @escaping @Sendable () async -> Void) {
        self.action = action
        self.priority = priority
        self.value = value
    }
    public func body(content: Content) -> Never { preconditionFailure("Task is a graph modifier") }
    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let value = modifier.value.value
        registerViewTask(value.value, priority: value.priority, action: value.action, inputs: inputs)
        return body(_Graph(), inputs)
    }
    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let value = modifier.value.value
        registerViewTask(value.value, priority: value.priority, action: value.action, inputs: inputs.base)
        return body(_Graph(), inputs)
    }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

extension View {
    nonisolated public func task(priority: TaskPriority = .userInitiated,
        @_inheritActorContext _ action: @escaping @Sendable () async -> Void) -> some View {
        modifier(_TaskModifier(priority: priority, action: action))
    }
    nonisolated public func task<ID: Equatable>(id: ID, priority: TaskPriority = .userInitiated,
        @_inheritActorContext _ action: @escaping @Sendable () async -> Void) -> some View {
        modifier(_TaskValueModifier(value: id, priority: priority, action: action))
    }
}
