// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation

public protocol ViewModifier {
    associatedtype Body: View
    typealias Content = _ViewModifier_Content<Self>

    @ViewBuilder func body(content: Content) -> Body
    nonisolated static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs
    nonisolated static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs
    nonisolated static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int?
}

@frozen public struct EmptyModifier: ViewModifier {
    public init() {}
    public func body(content: Content) -> Content { content }
    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs { body(_Graph(), inputs) }
    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs { body(_Graph(), inputs) }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

public struct _ViewModifier_Content<Modifier: ViewModifier>: PrimitiveView {
    private let single: (_ViewInputs) -> _ViewOutputs
    private let list: ((_ViewListInputs) -> _ViewListOutputs)?

    package init(single: @escaping (_ViewInputs) -> _ViewOutputs,
                 list: ((_ViewListInputs) -> _ViewListOutputs)? = nil) {
        self.single = single
        self.list = list
    }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        view.value.value.single(inputs)
    }
    nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        let content = view.value.value
        return content.list?(inputs) ?? .init(nodes: [content.single(inputs.base).node])
    }
}

private struct ModifierBody<Modifier: ViewModifier>: View {
    let modifier: Modifier
    let content: _ViewModifier_Content<Modifier>
    var body: Modifier.Body { modifier.body(content: content) }
}

extension ViewModifier {
    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        var value = modifier.value.value
        inputs.context.mount(&value, container: modifier, path: inputs.path + "/modifier-properties")
        let content = Content(single: { body(_Graph(), $0) })
        let valueWithContent = ModifierBody(modifier: value, content: content)
        return ModifierBody._makeView(view: inputs.context.source(valueWithContent, path: inputs.path + "/modifier"),
                                      inputs: inputs)
    }
    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let base = inputs.base
        var value = modifier.value.value
        base.context.mount(&value, container: modifier, path: base.path + "/modifier-properties")
        let content = Content(single: { input in
            let children = body(_Graph(), .init(base: input)).nodes
            return .init(LayoutNode(.stack(.leading, 0), children: children))
        }, list: { body(_Graph(), $0) })
        let valueWithContent = ModifierBody(modifier: value, content: content)
        return ModifierBody._makeViewList(view: base.context.source(valueWithContent, path: base.path + "/modifier-list"),
                                          inputs: inputs)
    }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
                                                 body: (_ViewListCountInputs) -> Int?) -> Int? { nil }
}

extension ViewModifier where Body == Never {
    public func body(content: Content) -> Never { preconditionFailure("A primitive modifier has no body") }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

public protocol EnvironmentalModifier: ViewModifier where Body == Never {
    associatedtype ResolvedModifier: ViewModifier
    func resolve(in environment: EnvironmentValues) -> ResolvedModifier
    static var _requiresMainThread: Bool { get }
    static var _tracksEnvironmentDependencies: Bool { get }
}

extension EnvironmentalModifier {
    public static var _requiresMainThread: Bool { true }
    public static var _tracksEnvironmentDependencies: Bool { true }

    private nonisolated static func resolved(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> _GraphValue<ResolvedModifier> {
        let path = inputs.path + "/environmental-modifier"
        var value = modifier.value.value
        _ = inputs.context.source(value, path: path)
        inputs.context.mount(&value, container: modifier, path: path)
        let resolved = MainActor.assumeIsolated { value.resolve(in: inputs.context.environment) }
        return inputs.context.source(resolved, path: path)
    }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        ResolvedModifier._makeView(modifier: resolved(modifier, inputs: inputs), inputs: inputs, body: body)
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        ResolvedModifier._makeViewList(modifier: resolved(modifier, inputs: inputs.base), inputs: inputs, body: body)
    }
}

public struct ModifiedContent<Content, Modifier> {
    public var content: Content
    public var modifier: Modifier
    public init(content: Content, modifier: Modifier) {
        self.content = content
        self.modifier = modifier
    }
}

extension ModifiedContent: View where Content: View, Modifier: ViewModifier {
    public var body: Never { preconditionFailure("ModifiedContent has no separate body") }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        Modifier._makeView(modifier: view[\.modifier], inputs: inputs) { _, inputs in
            Content._makeView(view: view[\.content], inputs: .init(context: inputs.context,
                path: inputs.path + "/modified-content"))
        }
    }
    nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        Modifier._makeViewList(modifier: view[\.modifier], inputs: inputs) { _, inputs in
            Content._makeViewList(view: view[\.content], inputs: .init(base: .init(
                context: inputs.base.context, path: inputs.base.path + "/modified-content")))
        }
    }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs) -> Int? {
        Modifier._viewListCount(inputs: inputs, body: Content._viewListCount)
    }
}

extension View {
    @inlinable nonisolated public func modifier<T>(_ modifier: T) -> ModifiedContent<Self, T> {
        ModifiedContent(content: self, modifier: modifier)
    }
}
