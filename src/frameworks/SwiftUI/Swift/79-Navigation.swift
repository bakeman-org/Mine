// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation
package import OpenAttributeGraphShims

public struct NavigationPath: Equatable {
    fileprivate var entries: [AnyHashable] = []
    public init() {}
    public init<S: Sequence>(_ elements: S) where S.Element: Hashable { entries = elements.map(AnyHashable.init) }
    public var count: Int { entries.count }
    public var isEmpty: Bool { entries.isEmpty }
    public mutating func append<T: Hashable>(_ value: T) { entries.append(AnyHashable(value)) }
    public mutating func removeLast(_ k: Int = 1) { entries.removeLast(k) }
}

private struct NavigationPage {
    let value: AnyView
    let name: String?
}

private final class NavigationState: MountedLocation {
    weak var context: HostingContext?
    var pages: [NavigationPage] = []
    var destinations: [ObjectIdentifier: (AnyHashable) -> AnyView?] = [:]
    var path: Binding<NavigationPath>?

    init(context: HostingContext) { self.context = context }
    func push(_ replacement: AnyView) {
        pages.append(NavigationPage(value: replacement, name: nil))
        context?.notify?()
    }
    func pop() {
        if !pages.isEmpty { pages.removeLast() }
        else if let path, !path.wrappedValue.isEmpty { path.wrappedValue.removeLast() }
        else { return }
        context?.notify?()
    }
    func detach() { context = nil; pages.removeAll(); destinations.removeAll(); path = nil }
}

private enum NavigationStateKey: EnvironmentKey { static let defaultValue: NavigationState? = nil }
private enum NavigationTitleKey: PreferenceKey { static let defaultValue: String? = nil
    static func reduce(value: inout String?, nextValue: () -> String?) { value = nextValue() ?? value }
}

private func navigationRoot<Root: View>(_ root: _GraphValue<Root>, path: Binding<NavigationPath>?,
                                        inputs: _ViewInputs) -> _ViewOutputs {
    let context = inputs.context
    let key = inputs.path + "/navigation"
    context.active.insert(key)
    let stateKey = key + "#state"
    let state: NavigationState
    if let existing = context.locations[stateKey] as? NavigationState { state = existing }
    else { state = NavigationState(context: context); context.locations[stateKey] = state }
    state.path = path
    state.destinations.removeAll(keepingCapacity: true)
    let environment = context.environment
    context.environment[NavigationStateKey.self] = state
    defer { context.environment = environment }
    let first = Root._makeView(view: root, inputs: .init(context: context, path: key + "/root"))
    let selected = state.pages.last?.value ?? path?.wrappedValue.entries.last.flatMap { item in
        state.destinations[ObjectIdentifier(type(of: item.base))]?(item)
    }
    guard let selected else { return first }
    let depth = state.pages.count + (path?.wrappedValue.count ?? 0)
    let destinationPath = key + "/destination/\(depth)"
    context.environment.isPresented = true
    context.environment.dismiss = DismissAction { [weak state] in state?.pop() }
    let output = AnyView._makeView(view: context.source(selected, path: destinationPath),
                                  inputs: .init(context: context, path: destinationPath)).node
    let title = output.preference(for: NavigationTitleKey.self)?.value ?? ""
    let headerPath = key + "/navigation-bar"
    let header = HStack {
        Button("Back") { [weak state] in state?.pop() }
        Text(verbatim: title)
        Spacer()
    }
    let navigationBar = type(of: header)._makeView(view: context.source(header, path: headerPath),
         inputs: .init(context: context, path: headerPath)).node
    return .init(LayoutNode(.stack(.leading, 8), children: [navigationBar, output]))
}

public struct NavigationStack<Data, Root: View>: PrimitiveView {
    private var root: Root
    private var path: Binding<NavigationPath>?

    nonisolated public init(@ViewBuilder root: () -> Root) where Data == NavigationPath {
        self.root = root(); path = nil
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        navigationRoot(view[\.root], path: view.value.value.path, inputs: inputs)
    }
}

extension NavigationStack where Data == NavigationPath {
    nonisolated public init(path: Binding<NavigationPath>, @ViewBuilder root: () -> Root) {
        self.root = root(); self.path = path
    }
}

public struct NavigationView<Content: View>: PrimitiveView {
    var content: Content
    nonisolated public init(@ViewBuilder content: () -> Content) { self.content = content() }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        navigationRoot(view[\.content], path: nil, inputs: inputs)
    }
}

public struct NavigationLink<Label: View, Destination: View>: PrimitiveView {
    var destination: Destination
    var label: Label

    public init(destination: Destination, @ViewBuilder label: () -> Label) {
        self.destination = destination; self.label = label()
    }
    public init(@ViewBuilder destination: () -> Destination, @ViewBuilder label: () -> Label) {
        self.init(destination: destination(), label: label)
    }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let state = inputs.context.environment[NavigationStateKey.self]
        let button = Button(action: { [weak state] in state?.push(AnyView(value.destination)) }, label: { value.label })
        return Button<Label>._makeView(view: inputs.context.source(button, path: inputs.path + "/navigation-link"), inputs: inputs)
    }
}

extension NavigationLink where Label == Text {
    public init(_ title: LocalizedStringKey, destination: Destination) {
        self.init(destination: destination) { Text(title) }
    }
}

private struct NavigationDestinationWriter<Value: Hashable, Destination: View>: ViewModifier {
    let destination: (Value) -> Destination
    func body(content: Content) -> Never { preconditionFailure("Navigation is a graph modifier") }
    nonisolated static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let destination = modifier.value.value.destination
        inputs.context.environment[NavigationStateKey.self]?.destinations[ObjectIdentifier(Value.self)] = { token in
            (token.base as? Value).map { AnyView(destination($0)) }
        }
        return body(_Graph(), inputs)
    }
}

extension View {
    nonisolated public func navigationTitle(_ title: String) -> some View { preference(key: NavigationTitleKey.self, value: title) }
    nonisolated public func navigationDestination<Value: Hashable, Destination: View>(for type: Value.Type,
        @ViewBuilder destination: @escaping (Value) -> Destination) -> some View {
        modifier(NavigationDestinationWriter(destination: destination))
    }
}
